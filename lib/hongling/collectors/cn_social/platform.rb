# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module CnSocial
      # 中国平台处理器与 YAML 声明式自定义平台的公共基类。
      #
      # 所有平台元数据（显示名、说明、处理策略、账号形式）以及 URL 模板、搜索链接、门禁/不存在标记、
      # dork 模板都来自 data/platforms.yaml（可被用户 ~/.config/hongling/platforms.yaml 覆盖）。
      # 子类只保留平台特有的解析与状态判断逻辑；内置 19 个平台各自对应一个 handler，
      # 用户新增的 cn_social/custom 平台如果没有专用 handler，会由 GenericPlatform 按 YAML 策略执行。
      #
      # 每个处理器只负责实现 run_check，并返回一条 Models::Result：
      # * FOUND：公开 API 或公开页面给出了明确的正向证据；
      # * NOT_FOUND：公开来源明确表示账号不存在（404 或平台特定的“用户不存在”文案）；
      # * GATED_MANUAL：登录墙、验证码、反爬挑战或仅支持人工搜索，附带可直接打开的链接；
      # * ERROR：网络异常、上游 5xx 或无法解析的响应。
      class Platform < Base
        BROWSER_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
                             "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
        BROWSER_ACCEPT_LANGUAGE = "zh-CN,zh;q=0.9,en;q=0.6"
        BROWSER_ACCEPT = "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8"

        attr_reader :key, :display, :strategy, :handle_note, :definition, :group

        def initialize(key:, definition: nil)
          @key = key.to_s
          @definition = definition || Platforms::Manifest.bundled_entry(@key)
          raise ManifestError, "platform definition not found in platforms.yaml: #{@key}" if @definition.nil?

          @definition = Platforms::Manifest.deep_dup(@definition)
          @group = (@definition["group"] || "cn_social").to_s
          @display = (@definition["display_name"] || @definition["name"] || @key).to_s
          @strategy = (@definition["strategy"] || _default_strategy).to_s
          @handle_note = (@definition["handle_note"] || _default_handle_note).to_s
          name_prefix = @group == "cn_social" ? "cn" : @group
          super(
            name: "#{name_prefix}_#{@key}",
            category: "username",
            inputs: [:username],
            source: "platform",
            subcategory: "platform",
            platform: (@definition["platform"] || @key).to_s,
            description_en: (@definition["description_en"] || @display).to_s,
            description_zh: (@definition["description_zh"] || @definition["description_en"] || @display).to_s
          )
        end

        # 子类返回单条结果；公共异常转换在这里统一处理，保证平台模块不会把未捕获异常抛给工作线程。
        def collect(env, target, emit)
          emit.call(run_check(env, target))
        rescue HttpError => e
          emit.call(make_error(
            target, message: e.message, raw_meta: { "probe_performed" => true },
                         evidence: { "offline_cache_miss" => (e.is_a?(OfflineCacheMissError) ? true : nil) }.compact
          ))
        rescue ScopeError => e
          emit.call(make_error(target, message: e.message, evidence: { "scope_code" => e.code.to_s }))
        rescue JSON::ParserError => e
          emit.call(make_error(target, message: "invalid JSON from upstream: #{e.message}", raw_meta: { "probe_performed" => true }))
        rescue ManifestError => e
          emit.call(make_error(target, message: e.message))
        end

        # 引擎仍需识别内置中国平台以响应 --cn-social 开关；对外结果字段统一为 platform。
        def cn_social?
          @group == "cn_social"
        end

        def platform_tags(extra = [])
          ["social", @group == "cn_social" ? "platform" : @group, @key] + Array(extra)
        end

        protected

        def _default_strategy
          "custom platform (§YAML)"
        end

        def _default_handle_note
          "username"
        end

        def browser_headers(extra = {})
          {
            "User-Agent" => BROWSER_USER_AGENT,
            "Accept-Language" => BROWSER_ACCEPT_LANGUAGE,
            "Accept" => BROWSER_ACCEPT
          }.merge(extra)
        end

        def found_result(target, profile_url:, url: nil, confidence: 0.9, evidence: {}, raw_meta: {}, kind: "profile", extra_tags: [])
          build_result(
            target, status: "FOUND", kind: kind, title: @display, url: url, profile_url: profile_url,
            confidence: confidence, evidence: evidence, raw_meta: raw_meta, tags: platform_tags(extra_tags)
          )
        end

        def not_found_result(target, url: nil, evidence: {}, raw_meta: {})
          build_result(
            target, status: "NOT_FOUND", kind: "profile", title: @display, url: url, confidence: 0.0,
            evidence: evidence, raw_meta: raw_meta, tags: platform_tags
          )
        end

        def gated_manual(target, reason:, url: nil, profile_url: nil, dorks: [], evidence: {}, raw_meta: {},
                         confidence: 0.3)
          gated_result(
            target, kind: "manual", title: @display, url: url, profile_url: profile_url, confidence: confidence,
            reason: reason, evidence: evidence, dorks: dorks, tags: platform_tags, raw_meta: raw_meta
          )
        end

        def error_from_response(target, response, meta: nil, message: nil, evidence: {})
          status = response.status.to_i
          make_error(
            target, message: message || "upstream HTTP #{status}",
            evidence: { "http_status" => status }.merge(evidence),
            raw_meta: meta || response.meta
          )
        end

        def make_error(target, message:, evidence: {}, raw_meta: {})
          build_result(
            target, status: "ERROR", kind: "profile", title: @display, confidence: 0.0,
            evidence: { "error" => message }.merge(evidence), raw_meta: raw_meta, tags: platform_tags
          )
        end

        def server_error?(response)
          response.status.to_i >= 500
        end

        def strip_at(value)
          value.to_s.strip.sub(/\A@/, "")
        end

        def encode(value)
          URI.encode_www_form_component(value.to_s)
        end

        def encode_path(value)
          URI.encode_www_form_component(value.to_s).gsub("+", "%20")
        end

        # 读取 YAML 平台定义中的嵌套字段，例如 setting("http", "gate_statuses", default: [])。
        def setting(*path, default: nil)
          value = path.map(&:to_s).reduce(@definition) do |current, part|
            break nil unless current.is_a?(Hash)

            current[part]
          end
          value.nil? ? default : value
        end

        def markers(name)
          Array(setting("markers", name, default: [])).map(&:to_s).reject(&:empty?)
        end

        # 构造模板变量：handle 为去掉 @ 的原始输入，handle_enc/query 为 URL 编码，handle_path 为路径编码。
        def vars_for(handle, extra = {})
          text = strip_at(handle)
          {
            "handle" => text,
            "username" => text,
            "handle_enc" => encode(text),
            "query" => encode(text),
            "handle_path" => encode_path(text)
          }.merge(extra.transform_keys(&:to_s))
        end

        # 渲染模板中的 {placeholder}；未知占位符替换为空字符串，避免把花括号泄漏进 URL。
        def render_template(template, vars)
          template.to_s.gsub(/\{([a-zA-Z0-9_]+)\}/) do
            name = Regexp.last_match(1)
            vars.key?(name) ? vars[name].to_s : ""
          end
        end

        # 读取 urls.<name> 并渲染；缺失配置时给出明确错误，便于用户修正 platforms.yaml。
        def url(name, vars = {})
          template = setting("urls", name)
          if template.nil? || template.to_s.empty?
            raise ManifestError, "platform '#{@key}' is missing urls.#{name} in platforms.yaml"
          end

          render_template(template, vars)
        end

        # 与 url 相同，但缺失 urls.<name> 时返回 nil，供可选链接（例如 search）使用。
        def optional_url(name, vars = {})
          template = setting("urls", name)
          return nil if template.nil? || template.to_s.empty?

          render_template(template, vars)
        end

        # 按 YAML dorks 列表生成链接：url 字段直接渲染成站内搜索；query 字段按 engine 自动编码。
        def render_dorks(vars)
          Array(setting("dorks", default: [])).filter_map do |dork|
            next unless dork.is_a?(Hash)

            engine = (dork["engine"] || "web").to_s
            label = dork["label"]
            if dork["url"]
              rendered = render_template(dork["url"], vars)
              next if rendered.empty? || rendered.include?("{")

              Dorks.raw(engine, label || Dorks::ENGINE_LABELS[engine] || engine, rendered)
            elsif dork["query"]
              rendered = render_template(dork["query"], vars)
              next if rendered.empty? || rendered.include?("{")

              Dorks.web(engine, rendered, label: label)
            end
          end
        end

        # 兼容旧调用：按给定引擎顺序与 site 生成通用站点 dork（GenericPlatform 与回退逻辑使用）。
        def web_dorks(query, site:, extra: [])
          Dorks.site_dorks(query, site: site, engines: Dorks::CN_ENGINE_ORDER, extra: extra)
        end

        def html_title(body)
          match = body.to_s.match(%r{<title[^>]*>(.*?)</title>}im)
          return nil unless match

          match[1].gsub(/\s+/, " ").strip
        end

        def parse_html_text(text)
          text.to_s.gsub(/<[^>]+>/, "").gsub("&amp;", "&").gsub("&quot;", '"').gsub("&#39;", "'").gsub("&lt;", "<").gsub("&gt;", ">").strip
        end
      end
    end
  end
end
