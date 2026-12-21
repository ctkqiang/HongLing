# frozen_string_literal: true

require "digest"
require "json"
require "uri"
require "yaml"

module HongLing
  module Collectors
    # 声明式收集器：运维人员只需把 YAML 或 JSON 文件放进 collectors 目录，
    # 就能对公开 JSON API 或纯文本/HTML 页面做发现型查询，而不需要修改 Ruby 代码。
    #
    # 配置格式见 configs/collectors.d/example.yaml，核心字段：
    # name/category/inputs/url/method/headers/response.format/items_path/mappings/
    # title_template/profile_url_template/found_if/must_contain_any/dorks。
    class DeclarativeCollector < Base
      ALLOWED_INPUTS = %i[username domain email phone ic org asn].freeze
      METHODS = %w[GET HEAD].freeze
      FORMATS = %w[json text].freeze

      attr_reader :spec, :origin

      def initialize(spec, origin: "<inline>")
        @spec = spec.transform_keys(&:to_s)
        @origin = origin
        validate_spec!
        super(
          name: @spec["name"],
          category: @spec["category"],
          inputs: @spec["inputs"],
          source: @spec["source"] || "declarative:#{@spec['name']}",
          description_en: localized(@spec["description"], "en"),
          description_zh: localized(@spec["description"], "zh"),
          platform: @spec["platform"] || @spec["name"]
        )
        @kind = @spec["kind"] || "discovery"
        @confidence = (@spec["confidence"] || 0.75).to_f.clamp(0.0, 1.0)
        @max_results = [(@spec["max_results"] || 10).to_i, 1].max
      end

      def self.load_dir(dir)
        return [] if dir.nil? || dir.to_s.empty? || !Dir.exist?(dir.to_s)

        Dir.glob(File.join(dir.to_s, "*.{yml,yaml,json}")).sort.flat_map { |path| load_file(path) }
      end

      def self.load_file(path)
        raw = File.read(path)
        parsed = if File.extname(path).downcase == ".json"
                   JSON.parse(raw)
                 else
                   YAML.safe_load(raw, permitted_classes: [Date, Time], aliases: true)
                 end
        specs = if parsed.is_a?(Hash) && parsed.key?("collectors")
                  Array(parsed["collectors"])
                elsif parsed.is_a?(Array)
                  parsed
                elsif parsed.is_a?(Hash)
                  [parsed]
                else
                  raise ManifestError, "declarative collector file must contain a mapping or list: #{path}"
                end
        specs.filter_map do |spec|
          next if spec.is_a?(Hash) && spec["enabled"] == false

          new(spec, origin: path)
        end
      rescue JSON::ParserError, Psych::SyntaxError => e
        raise ManifestError, "cannot parse declarative collector #{path}: #{e.message}"
      rescue Errno::ENOENT, Errno::EACCES => e
        raise ManifestError, "cannot read declarative collector #{path}: #{e.message}"
      end

      def collect(env, target, emit)
        context = build_context(target)
        url = interpolate_url(@spec["url"], context)
        headers = (@spec["headers"] || {}).transform_values { |value| interpolate_raw(value.to_s, context) }
        response = env.http.request(@spec["method"] || "GET", url, headers: headers, cache_ttl: cache_ttl)
        meta = response.meta

        case response.status.to_i
        when 200..299
          if response_format == "json"
            collect_json(target, response, context, meta, emit)
          else
            collect_text(target, response, context, meta, emit)
          end
        when 404, 410
          emit.call(build_result(target, status: "NOT_FOUND", kind: @kind, title: "#{name} not found", confidence: 0.0,
                                 evidence: { "http_status" => response.status }, raw_meta: meta, tags: ["declarative"]))
        when 401, 403, 429, 451
          emit.call(gated_result(target, kind: @kind, title: "#{name} requires manual verification", url: url,
                                 reason: "http_#{response.status}", dorks: rendered_dorks(context), raw_meta: meta,
                                 evidence: { "http_status" => response.status }, tags: ["declarative"]))
        else
          emit.call(build_result(target, status: "ERROR", kind: @kind, title: "#{name} error", confidence: 0.0,
                                 evidence: { "http_status" => response.status }, raw_meta: meta, tags: ["declarative"]))
        end
      rescue HttpError, ScopeError, JSON::ParserError => e
        code = e.respond_to?(:code) ? e.code.to_s : nil
        emit.call(error_result(target, e, kind: @kind, title: "#{name} error",
                               evidence: (code ? { "scope_code" => code } : {}), probe_performed: true))
      end

      private

      def validate_spec!
        %w[name category inputs url].each do |key|
          raise ManifestError, "declarative collector in #{@origin} is missing '#{key}'" if @spec[key].nil? || @spec[key].to_s.strip.empty?
        end
        raise ManifestError, "declarative collector #{@spec['name']} has unknown category #{@spec['category']}" unless CATEGORIES.include?(@spec["category"].to_s)
        raise ManifestError, "declarative collector #{@spec['name']} must be passive (passive: false is not supported)" if @spec["passive"] == false

        inputs = Array(@spec["inputs"]).map(&:to_sym)
        bad = inputs - ALLOWED_INPUTS
        raise ManifestError, "declarative collector #{@spec['name']} has unsupported inputs: #{bad.join(', ')}" unless bad.empty?

        method = (@spec["method"] || "GET").to_s.upcase
        raise ManifestError, "declarative collector #{@spec['name']} only supports GET or HEAD" unless METHODS.include?(method)

        format = response_format
        raise ManifestError, "declarative collector #{@spec['name']} has unsupported response.format: #{format}" unless FORMATS.include?(format)

        uri = URI.parse(interpolate_url(@spec["url"], sample_context))
        unless uri.is_a?(URI::HTTP) && uri.host
          raise ManifestError, "declarative collector #{@spec['name']} url must be http or https"
        end
      rescue URI::InvalidURIError
        raise ManifestError, "declarative collector #{@spec['name']} has an invalid url template"
      end

      def response_format
        (@spec.dig("response", "format") || "json").to_s.downcase
      end

      def cache_ttl
        @spec.key?("cache_ttl") ? @spec["cache_ttl"].to_f : nil
      end

      def localized(value, locale)
        return value.to_s unless value.is_a?(Hash)

        (value[locale] || value["en"] || value.values.first).to_s
      end

      def build_context(target)
        value = target[:value].to_s
        {
          "username" => target[:type].to_s == "username" ? value : target[:username].to_s,
          "domain" => target[:type].to_s == "domain" ? value : target[:domain].to_s,
          "email" => target[:type].to_s == "email" ? value : target[:email].to_s,
          "phone" => target[:type].to_s == "phone" ? value : target[:phone].to_s,
          "org" => target[:type].to_s == "org" ? value : target[:org].to_s,
          "asn" => target[:type].to_s == "asn" ? value : target[:asn].to_s,
          "target" => value
        }
      end

      def interpolate_url(template, context)
        text = template.to_s
        head, _, query = text.partition("?")
        head = head.gsub(/\{\{\s*([a-z_]+)\s*\}\}/) do
          value = context[Regexp.last_match(1)].to_s
          value.empty? ? "" : URI.encode_www_form_component(value).gsub("+", "%20")
        end
        query = query.gsub(/\{\{\s*([a-z_]+)\s*\}\}/) do
          value = context[Regexp.last_match(1)].to_s
          value.empty? ? "" : URI.encode_www_form_component(value)
        end
        query.empty? ? head : "#{head}?#{query}"
      end

      def interpolate_raw(template, context)
        template.to_s.gsub(/\{\{\s*([a-z_]+)\s*\}\}/) { context[Regexp.last_match(1)].to_s }
      end

      def collect_json(target, response, context, meta, emit)
        document = JSON.parse(response.body)
        settings = @spec["response"] || {}
        items = extract_items(document, settings["items_path"])
        mappings = settings["mappings"] || {}
        found_items = items.select { |item| matches_found_if?(item, settings["found_if"]) }
        if found_items.empty?
          emit.call(build_result(target, status: "NOT_FOUND", kind: @kind, title: "#{name} not found", confidence: 0.0,
                                 evidence: { "items_returned" => items.length }, raw_meta: meta, tags: ["declarative"]))
          return
        end

        found_items.first(@max_results).each do |item|
          fields = mappings.each_with_object({}) { |(key, path), copy| copy[key.to_s] = raw_lookup(item, path) }
          title = render_item_template(settings["title_template"] || fields["title"] || "#{name} result", item, fields)
          # profile_url 优先指向条目自身公开的链接（fields.url/profile_url）；
          # url 保留条目在来源站点上的固定链接（profile_url_template），例如讨论帖或详情页。
          primary = [fields["profile_url"], fields["url"]].find { |value| !value.to_s.empty? }
          template_link = render_item_template(settings["profile_url_template"].to_s, item, fields)
          profile_url = primary ? render_item_template(primary, item, fields) : template_link
          url = template_link.empty? ? profile_url : template_link
          evidence = {
            "config_collector" => name,
            "fields" => fields.reject { |_key, value| value.nil? || value.to_s.empty? },
            "description" => fields["evidence"] || fields["description"] || fields["snippet"]
          }.compact
          slug = [target[:value], profile_url, url, title].find { |value| !value.to_s.empty? }.to_s
          emit.call(build_result(
            target, status: "FOUND", kind: @kind, title: title, url: url, profile_url: profile_url,
            confidence: @confidence, slug: slug, evidence: evidence, raw_meta: meta, tags: ["declarative"]
          ))
        end
      end

      def collect_text(target, response, context, meta, emit)
        settings = @spec["response"] || {}
        needles = Array(settings["must_contain_any"]).map(&:to_s).reject(&:empty?)
        matched = needles.select { |needle| response.body.include?(needle) }
        if matched.empty?
          emit.call(build_result(target, status: "NOT_FOUND", kind: @kind, title: "#{name} not found", confidence: 0.0,
                                 evidence: { "needles" => needles.length }, raw_meta: meta, tags: ["declarative"]))
          return
        end

        template_fields = context.transform_keys(&:to_s)
        title = render_item_template(settings["title_template"] || "#{name} match", {}, template_fields)
        profile_url = render_item_template(settings["profile_url_template"] || "", {}, template_fields)
        emit.call(build_result(
          target, status: "FOUND", kind: @kind, title: title, url: profile_url, profile_url: profile_url,
          confidence: @confidence, slug: matched.first.to_s[0, 80], evidence: { "matched" => matched }, raw_meta: meta,
          tags: ["declarative"]
        ))
      end

      def extract_items(document, items_path)
        return document if items_path.nil? || items_path.to_s.empty?

        value = raw_lookup(document, items_path)
        value.is_a?(Array) ? value : (value.nil? ? [] : [value])
      end

      def matches_found_if?(item, condition)
        return true if condition.nil?
        return false unless item.is_a?(Hash) || item.is_a?(Array)

        condition = condition.transform_keys(&:to_s)
        value = raw_lookup(item, condition["field"])
        if condition.key?("exists")
          condition["exists"] ? !value.nil? : value.nil?
        elsif condition.key?("equals")
          value.to_s == condition["equals"].to_s
        elsif condition.key?("contains")
          !value.nil? && value.to_s.include?(condition["contains"].to_s)
        else
          true
        end
      end

      # 点路径查询：支持哈希键、数组下标与 nil 终止，例如 "items.0.title"。
      def raw_lookup(object, path)
        return object if path.nil? || path.to_s.empty?

        path.to_s.split(".").reduce(object) do |current, part|
          case current
          when Hash
            current.key?(part) ? current[part] : current[part.to_sym]
          when Array
            part.match?(/\A\d+\z/) ? current[part.to_i] : nil
          end
        end
      end

      def render_item_template(template, item, fields)
        text = template.to_s
        return text if text.empty?

        text = interpolate_raw(text, fields.transform_keys(&:to_s))
        text.gsub(/\{\{\s*([A-Za-z0-9_.]+)\s*\}\}/) do
          token = Regexp.last_match(1)
          value = fields[token] || raw_lookup(item, token)
          value.to_s
        end
      end

      def rendered_dorks(context)
        Array(@spec["dorks"]).filter_map do |dork|
          next unless dork.is_a?(Hash)

          url = interpolate_raw(dork["url"].to_s, context)
          next if url.empty?

          Dorks.raw(dork["engine"] || "web", dork["label"] || dork["engine"] || "Web", url)
        end
      end

      def sample_context
        { "username" => "demo", "domain" => "example.com", "email" => "demo@example.com", "phone" => "+8613800138000", "org" => "demo", "asn" => "AS15169", "target" => "demo" }
      end
    end
  end
end
