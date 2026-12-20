# frozen_string_literal: true

require "json"
require "yaml"

module HongLing
  module Collectors
    module Platforms
      # 平台清单加载器：data/platforms.yaml 是全部平台（全球社交站点、中国平台与用户自定义平台）的声明式来源。
      #
      # 加载优先级（同名 id 深度合并，数组整体替换，新 id 追加到末尾）：
      # 1. gem 内置的 data/platforms.yaml；
      # 2. 用户配置目录下的 platforms.yaml（若存在，~/.config/hongling/platforms.yaml）；
      # 3. config.yaml 或 --platforms-file 显式指定的 platforms_file（存在时替代第 2 步）。
      #
      # enabled: false 可以临时停用任意平台；新增条目无需修改 Ruby 代码。
      class Manifest
        BUNDLED_PATH = File.expand_path("../../../../data/platforms.yaml", __dir__)
        CN_GROUPS = %w[cn_social custom].freeze

        attr_reader :entries, :sources

        def initialize(entries, sources: [])
          @entries = entries
          @sources = sources
        end

        def self.load_bundled
          load_file(BUNDLED_PATH)
        end

        def self.load_file(path)
          entries = finalize_entries(document_entries(parse_file(path)))
          new(entries, sources: [File.expand_path(path)])
        end

        # 读取并校验 YAML/JSON 文件；返回原始文档对象。
        def self.parse_file(path)
          content = File.read(path)
          if File.extname(path).downcase == ".json"
            JSON.parse(content)
          else
            YAML.safe_load(content, permitted_classes: [Date, Time], aliases: true)
          end
        rescue Errno::ENOENT, Errno::EACCES => e
          raise ManifestError, "cannot read platforms file #{path}: #{e.message}"
        rescue JSON::ParserError, Psych::SyntaxError => e
          raise ManifestError, "cannot parse platforms file #{path}: #{e.message}"
        end

        # 把文档里的 platforms 数组标准化为字符串键哈希，并校验必填字段。
        def self.document_entries(document)
          raise ManifestError, "platforms file must be a mapping" unless document.is_a?(Hash)

          list = document["platforms"]
          raise ManifestError, "platforms file must contain a 'platforms' list" unless list.is_a?(Array)

          seen = {}
          list.each_with_index.map do |raw, index|
            raise ManifestError, "platforms[#{index}] must be a mapping" unless raw.is_a?(Hash)

            entry = stringify(raw)
            id = entry["id"].to_s.strip
            raise ManifestError, "platforms[#{index}] is missing 'id'" if id.empty?
            raise ManifestError, "duplicate platform id: #{id}" if seen[id]

            seen[id] = true
            entry["id"] = id
            entry
          end
        end

        # 合并完成后再补默认值：group 默认 global、name 默认等于 id、enabled 默认 true。
        # 覆盖文件只写要修改的字段即可，未写的 group/name 不会被覆盖成默认值。
        def self.finalize_entries(entries)
          entries.map do |entry|
            entry["group"] = (entry["group"] || "global").to_s
            entry["name"] = entry["id"] if entry["name"].to_s.empty?
            entry["enabled"] = true unless entry.key?("enabled")
            entry
          end
        end

        # 根据运行配置合并内置清单与用户覆盖文件。
        def self.load(config: nil, env: ENV)
          base = load_bundled
          return base if config.nil?

          entries = base.entries.map { |entry| deep_dup(entry) }
          sources = base.sources.dup
          explicit = config.respond_to?(:platforms_file) ? config.platforms_file : nil
          candidates = []
          config_dir = config.respond_to?(:config_dir) ? config.config_dir : nil
          if explicit
            unless File.file?(explicit)
              raise ManifestError, "platforms file not found: #{explicit}"
            end
            candidates << File.expand_path(explicit)
          elsif config_dir
            user_yaml = File.join(config_dir, "platforms.yaml")
            user_yml = File.join(config_dir, "platforms.yml")
            candidates << user_yaml if File.file?(user_yaml)
            candidates << user_yml if File.file?(user_yml)
          end
          candidates.each do |path|
            overrides = document_entries(parse_file(path))
            entries = merge_entries(entries, overrides)
            sources << path
          end
          new(finalize_entries(entries), sources: sources)
        end

        # 按 id 合并两个平台数组：同 id 深度合并（用户只需写要改的字段），新 id 追加。
        def self.merge_entries(base_entries, override_entries)
          result = base_entries.map { |entry| deep_dup(entry) }
          index = {}
          result.each_with_index { |entry, position| index[entry["id"]] = position }
          override_entries.each do |override|
            if index.key?(override["id"])
              result[index[override["id"]]] = deep_merge(result[index[override["id"]]], override)
            else
              index[override["id"]] = result.length
              result << deep_dup(override)
            end
          end
          result
        end

        # 读取内置清单中的单个平台定义，供内置处理器在测试或直接实例化时使用默认配置。
        def self.bundled_entry(id)
          @bundled_index ||= load_bundled.entries.each_with_object({}) { |entry, map| map[entry["id"]] = entry }
          @bundled_index[id.to_s]
        end

        def self.deep_merge(base, override)
          result = deep_dup(base)
          (override || {}).each do |key, value|
            key = key.to_s
            result[key] = if result[key].is_a?(Hash) && value.is_a?(Hash)
                            deep_merge(result[key], value)
                          else
                            deep_dup(value)
                          end
          end
          result
        end

        def self.deep_dup(value)
          case value
          when Hash then value.each_with_object({}) { |(key, item), copy| copy[key.to_s] = deep_dup(item) }
          when Array then value.map { |item| deep_dup(item) }
          when String then value.dup
          else value
          end
        end

        def self.stringify(value)
          case value
          when Hash then value.each_with_object({}) { |(key, item), copy| copy[key.to_s] = stringify(item) }
          when Array then value.map { |item| stringify(item) }
          else value
          end
        end

        def enabled_entries
          @entries.select { |entry| entry["enabled"] != false }
        end

        def global_entries
          enabled_entries.select { |entry| entry["group"] == "global" }
        end

        def cn_entries
          enabled_entries.select { |entry| CN_GROUPS.include?(entry["group"]) }
        end

        def disabled_entries
          @entries.select { |entry| entry["enabled"] == false }
        end

        def find(id)
          @entries.find { |entry| entry["id"] == id.to_s }
        end

        # 把 YAML 平台条目转换为 Sherlock 兼容的字段哈希，再交给 Social::Manifest.build_site。
        def self.entry_to_sherlock(entry)
          {
            "name" => entry["name"] || entry["id"],
            "url" => entry["url"],
            "urlMain" => entry["url_main"] || entry["urlMain"],
            "urlProbe" => entry["probe_url"] || entry["urlProbe"],
            "errorType" => entry["error_type"] || entry["errorType"] || "status_code",
            "errorMsg" => entry["error_msg"] || entry["errorMsg"],
            "errorCode" => entry["error_code"] || entry["errorCode"],
            "errorUrl" => entry["error_url"] || entry["errorUrl"],
            "regexCheck" => entry["regex"] || entry["regexCheck"],
            "request_method" => entry["method"] || entry["request_method"],
            "request_payload" => entry["payload"] || entry["request_payload"],
            "headers" => entry["headers"],
            "isNSFW" => entry["nsfw"] == true || entry["isNSFW"] == true,
            "username_claimed" => entry["username_claimed"],
            "search_url" => entry["search_url"] || entry["searchUrl"],
            "manual_gated" => entry["manual_gated"] == true || entry["manualGated"] == true,
            "dorks" => entry["dorks"].is_a?(Array) ? entry["dorks"] : nil
          }.compact
        end

        def self.entry_name(entry)
          entry["name"].to_s.empty? ? entry["id"] : entry["name"].to_s
        end
      end
    end
  end
end
