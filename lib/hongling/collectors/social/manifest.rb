# frozen_string_literal: true

require "json"

module HongLing
  module Collectors
    module Social
      # 单个全球社交站点的声明式规则，字段与 Sherlock 的 sites.json/data.json 保持兼容：
      # url、urlProbe、urlMain、errorType、errorMsg、errorCode、errorUrl、regexCheck、
      # request_method、request_payload、headers、isNSFW。
      Site = Struct.new(
        :name, :url, :url_main, :error_types, :error_msgs, :error_codes, :error_url,
        :regex_check, :regex, :regex_error, :url_probe, :request_method, :request_payload,
        :headers, :is_nsfw, :claimed_username, :search_url, :manual_gated, :dorks, keyword_init: true
      ) do
        def to_h
          {
            "name" => name, "url" => url, "urlMain" => url_main, "errorType" => error_types,
            "errorMsg" => error_msgs, "errorCode" => error_codes, "regexCheck" => regex_check,
            "urlProbe" => url_probe, "request_method" => request_method, "isNSFW" => is_nsfw,
            "search_url" => search_url, "manual_gated" => manual_gated, "dorks" => dorks
          }
        end
      end

      # 加载并校验站点清单。支持直接以站点名为键的 Sherlock 格式，也支持外层包一层 sites 的格式；
      # 以 $ 开头的元数据键（例如 $schema）会被忽略。
      class Manifest
        attr_reader :sites, :source, :retrieved_at

        def initialize(sites, source: "embedded", retrieved_at: nil)
          @sites = {}
          sites.each { |site| @sites[site.name] = site }
          @source = source
          @retrieved_at = retrieved_at
        end

        # 默认读取 gem 内置的 data/platforms.yaml（所有平台的统一声明式清单）。
        def self.default_path
          Collectors::Platforms::Manifest::BUNDLED_PATH
        end

        # 统一加载入口：
        # * path 非空：加载自定义 sites_file（JSON 或 YAML，保持 Sherlock 兼容）；
        # * config.sites_file 非空：同上；
        # * 否则从 data/platforms.yaml + 用户平台覆盖文件读取 group=global 的平台。
        def self.load_default(path: nil, config: nil, env: ENV)
          if path && !path.to_s.empty?
            load_file(File.expand_path(path.to_s))
          elsif config && config.sites_file
            load_file(config.sites_file)
          else
            platforms = Collectors::Platforms::Manifest.load(config: config, env: env)
            sites = platforms.global_entries.map do |entry|
              build_site(Collectors::Platforms::Manifest.entry_name(entry), Collectors::Platforms::Manifest.entry_to_sherlock(entry))
            end
            raise ManifestError, "platforms manifest has no enabled global sites" if sites.empty?

            sources = platforms.sources
            source_label = sources.length > 1 ? "#{sources.first} (+#{sources.length - 1} override)" : sources.first
            retrieved = File.file?(sources.first) ? File.mtime(sources.first).utc.iso8601 : nil
            new(sites, source: source_label, retrieved_at: retrieved)
          end
        end

        # 携带配置的加载入口：自动合并用户配置目录下的 platforms.yaml 与显式 platforms_file。
        def self.load_for(config:, env: ENV)
          load_default(path: nil, config: config, env: env)
        end

        # 加载 Sherlock 兼容的 JSON（或 YAML）站点清单；YAML 既支持 {platforms: [...]} 也支持直接以站点名为键的映射。
        def self.load_file(path)
          parsed = if File.extname(path.to_s).downcase.match?(/\A\.ya?ml\z/)
                     Collectors::Platforms::Manifest.parse_file(path)
                   else
                     JSON.parse(File.read(path))
                   end
          sites = if parsed.is_a?(Hash) && parsed["platforms"].is_a?(Array)
                    Collectors::Platforms::Manifest.load_file(path).entries.filter_map do |entry|
                      next unless entry["enabled"] != false && entry["group"] == "global"

                      build_site(Collectors::Platforms::Manifest.entry_name(entry), Collectors::Platforms::Manifest.entry_to_sherlock(entry))
                    end
                  else
                    raw_sites = parsed.is_a?(Hash) && parsed["sites"].is_a?(Hash) ? parsed["sites"] : parsed
                    raise ManifestError, "site manifest must be a JSON/YAML object: #{path}" unless raw_sites.is_a?(Hash)

                    raw_sites.filter_map do |name, definition|
                      next if name.to_s.start_with?("$") || !definition.is_a?(Hash)

                      build_site(name.to_s, definition)
                    end
                  end
          raise ManifestError, "site manifest has no valid sites: #{path}" if sites.empty?

          new(sites, source: path, retrieved_at: File.mtime(path).utc.iso8601)
        rescue Errno::ENOENT, Errno::EACCES => e
          raise ManifestError, "cannot read site manifest #{path}: #{e.message}"
        rescue JSON::ParserError, Psych::SyntaxError => e
          raise ManifestError, "invalid site manifest #{path}: #{e.message}"
        end

        def self.build_site(name, definition)
          regex_check = definition["regexCheck"]
          regex = nil
          regex_error = nil
          if regex_check && !regex_check.to_s.empty?
            begin
              # 上游清单里少量正则在字符类中把连字符放在非首尾位置，Ruby 会打印警告但语义仍然有效；
              # 这里只在编译期间关闭 $VERBOSE，避免启动 CLI 时污染终端输出。
              verbose = $VERBOSE
              begin
                $VERBOSE = nil
                regex = Regexp.new(regex_check.to_s, timeout: 1.0)
              ensure
                $VERBOSE = verbose
              end
            rescue RegexpError => e
              regex_error = e.message
            end
          end

          error_types = Array(definition["errorType"] || "status_code").map(&:to_s)
          method = definition["request_method"]&.to_s&.upcase
          Site.new(
            name: name,
            url: definition["url"].to_s,
            url_main: definition["urlMain"].to_s,
            error_types: error_types,
            error_msgs: Array(definition["errorMsg"]).map(&:to_s),
            error_codes: Array(definition["errorCode"]).map(&:to_i),
            error_url: definition["errorUrl"]&.to_s,
            regex_check: regex_check&.to_s,
            regex: regex,
            regex_error: regex_error,
            url_probe: definition["urlProbe"]&.to_s,
            request_method: method,
            request_payload: definition["request_payload"],
            headers: (definition["headers"] || {}).transform_keys(&:to_s).transform_values(&:to_s),
            is_nsfw: definition["isNSFW"] == true || definition["nsfw"] == true,
            claimed_username: (definition["username_claimed"] || definition["claimed_username"])&.to_s,
            search_url: (definition["search_url"] || definition["searchUrl"])&.to_s,
            manual_gated: definition["manual_gated"] == true || definition["manualGated"] == true,
            dorks: Array(definition["dorks"]).select { |dork| dork.is_a?(Hash) }
          )
        end

        def each(&block)
          @sites.each_value(&block)
        end

        def size
          @sites.size
        end

        def find(name)
          @sites[name.to_s] || @sites.values.find { |site| site.name.casecmp(name.to_s).zero? }
        end

        def search(term)
          needle = term.to_s.downcase
          return @sites.values if needle.empty?

          @sites.values.select do |site|
            site.name.downcase.include?(needle) || site.url.downcase.include?(needle) || site.url_main.downcase.include?(needle)
          end
        end

        def nsfw_count
          @sites.values.count(&:is_nsfw)
        end

        def regex_error_count
          @sites.values.count { |site| !site.regex_error.nil? }
        end

        def stats
          {
            total: size,
            nsfw: nsfw_count,
            nsfw_excluded: nsfw_count,
            usable: @sites.values.count { |site| !site.is_nsfw },
            with_regex: @sites.values.count { |site| site.regex },
            regex_errors: regex_error_count,
            with_probe: @sites.values.count { |site| site.url_probe && !site.url_probe.empty? },
            with_post: @sites.values.count { |site| site.request_method == "POST" }
          }
        end
      end
    end
  end
end
