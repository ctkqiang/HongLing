# frozen_string_literal: true

require "json"

module HongLing
  module Collectors
    module OsintFramework
      # OSINT Framework 目录中的单个工具条目。
      Tool = Struct.new(
        :name, :url, :description, :path, :category, :pricing, :best_for, :deprecated, :status,
        keyword_init: true
      ) do
        def to_h
          {
            "name" => name, "url" => url, "description" => description, "path" => path,
            "category" => category, "pricing" => pricing, "best_for" => best_for,
            "deprecated" => deprecated, "status" => status
          }
        end
      end

      # 分类树节点。顶层分类与子文件夹使用同一结构；tools 包含该分类下所有层级的工具，
      # count 即这些工具的数量，children 仅保存下一层子文件夹。
      Category = Struct.new(:name, :path, :children, :tools, :count, keyword_init: true) do
        def to_h
          {
            "name" => name, "path" => path, "count" => count,
            "children" => children.map(&:name), "tools" => tools.map(&:name)
          }
        end
      end

      # 加载随 gem 打包的 OSINT Framework 快照，提供分类列表、分类下工具、全文搜索
      # 以及按收集阶段推荐下一步工具的映射。目录内容完全离线可用，不访问 osintframework.com。
      class Catalog
        DEFAULT_PATH = File.expand_path("../../../../data/osint_framework.json", __dir__)

        # 内置收集阶段到 OSINT Framework 一级分类的映射，用于 Markdown 报告的“下一步线索”。
        NEXT_STEP_CATEGORIES = {
          "username" => ["Username"],
          "domain_dns" => ["Domain Name"],
          "ip_infra" => ["IP & MAC Address"],
          "archives" => ["Archives"],
          "public_code" => ["Username", "Domain Name"],
          "email_metadata" => ["Email Address"],
          "phone_metadata" => ["Telephone Numbers"],
          "malaysia" => ["Public Records", "Business Records", "People Search Engines"],
          "company" => ["Business Records", "Public Records", "People Search Engines", "Social Networks"]
        }.freeze

        attr_reader :source, :upstream, :license, :retrieved_at, :root_name, :categories, :tools

        def initialize(root:, source: "https://osintframework.com/", upstream: "https://github.com/lockfale/OSINT-Framework",
                       license: "MIT", retrieved_at: nil)
          @root = root
          @source = source
          @upstream = upstream
          @license = license
          @retrieved_at = retrieved_at.to_s
          @root_name = root["name"].to_s
          @raw_nodes = {}
          @categories = Array(root["children"]).map do |node|
            @raw_nodes[node["name"].to_s] = node
            build_category(node, [node["name"].to_s])
          end
          @tools = @categories.flat_map(&:tools).freeze
        end

        def self.load_default(path: nil)
          target = path.nil? || path.to_s.empty? ? DEFAULT_PATH : File.expand_path(path.to_s)
          load_file(target)
        end

        def self.load_file(path)
          parsed = JSON.parse(File.read(path))
          if parsed.is_a?(Hash) && parsed["root"].is_a?(Hash)
            new(
              root: parsed["root"], source: parsed["source"] || "https://osintframework.com/",
              upstream: parsed["upstream"] || "", license: parsed["license"] || "",
              retrieved_at: parsed["retrieved_at"]
            )
          elsif parsed.is_a?(Hash) && parsed["children"].is_a?(Array)
            new(root: parsed)
          else
            raise ManifestError, "unrecognised OSINT Framework catalog format: #{path}"
          end
        rescue Errno::ENOENT, Errno::EACCES => e
          raise ManifestError, "cannot read OSINT Framework catalog #{path}: #{e.message}"
        rescue JSON::ParserError => e
          raise ManifestError, "invalid JSON in OSINT Framework catalog #{path}: #{e.message}"
        end

        def stats
          {
            categories: @categories.length,
            folders: count_folders(@root, true),
            tools: @tools.length,
            source: @source,
            upstream: @upstream,
            license: @license,
            retrieved_at: @retrieved_at
          }
        end

        # 在全部工具中做不区分大小写的子串搜索，可同时匹配路径、名称、URL、说明与适用场景。
        def search(term)
          needle = term.to_s.downcase.strip
          return @tools.dup if needle.empty?

          @tools.select do |tool|
            [tool.name, tool.url, tool.description, tool.best_for, tool.path].any? { |value| value.to_s.downcase.include?(needle) }
          end
        end

        # 按名称查找一级分类，先精确匹配再退回包含匹配，方便 `catalog show "Domain"` 这类简写。
        def find_category(name)
          needle = name.to_s.downcase.strip
          return nil if needle.empty?

          @categories.find { |category| category.name.downcase == needle } ||
            @categories.find { |category| category.name.downcase.include?(needle) }
        end

        # 返回某个一级分类（含全部子文件夹）下的工具；默认过滤 deprecated 条目。
        def tools_in(category_or_name, limit: nil, include_deprecated: false)
          category = category_or_name.is_a?(Category) ? category_or_name : find_category(category_or_name)
          return [] unless category

          result = category.tools
          result = result.reject(&:deprecated) unless include_deprecated
          limit ? result.first(limit.to_i) : result
        end

        # 根据本次启用的收集阶段生成“OSINT Framework 下一步线索”列表。
        def next_steps_for(active_categories, limit: 5)
          Array(active_categories).flat_map do |stage|
            Array(NEXT_STEP_CATEGORIES[stage.to_s]).map do |framework_name|
              category = find_category(framework_name)
              next unless category

              all = tools_in(category, include_deprecated: false)
              recommended = all
              {
                "stage" => stage.to_s,
                "category" => category.name,
                "total" => all.length,
                "tools" => recommended.first(limit.to_i).map { |tool| { "name" => tool.name, "url" => tool.url, "description" => tool.description } }
              }
            end
          end.compact.uniq { |entry| entry["category"] }
        end

        private

        def build_category(node, path)
          name = node["name"].to_s
          category_name = path.first
          children = Array(node["children"]).filter_map do |child|
            next if child["type"] == "url" || !child["children"].is_a?(Array)

            build_category(child, path + [child["name"].to_s])
          end
          tools = collect_tools(node, path, category_name)
          Category.new(name: name, path: path.join(" > "), children: children, tools: tools, count: tools.length)
        end

        # folder_path 保存从一级分类到当前文件夹的路径；工具条目的 path 指向它所在的文件夹，
        # 这样报告里可以展示“Domain Name > Subdomains > Discovery”而不是把工具名重复塞进路径。
        def collect_tools(node, folder_path, top_category)
          tools = []
          if node["type"] == "url" && node["url"]
            tools << Tool.new(
              name: node["name"].to_s, url: node["url"].to_s, description: node["description"].to_s,
              path: folder_path.join(" > "), category: top_category.to_s,
              pricing: node["pricing"].to_s, best_for: node["bestFor"].to_s,
              deprecated: node["deprecated"] == true, status: node["status"].to_s
            )
          end
          Array(node["children"]).each do |child|
            child_path = child["type"] == "url" ? folder_path : folder_path + [child["name"].to_s]
            tools.concat(collect_tools(child, child_path, top_category))
          end
          tools
        end

        def count_folders(node, is_root = false)
          return 0 if node["type"] == "url"

          children = Array(node["children"])
          own = is_root ? 0 : 1
          own + children.sum { |child| count_folders(child, false) }
        end
      end
    end
  end
end
