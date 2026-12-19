# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    # 生成“可直接打开”的搜索链接（dork）。这些链接只写入结果与报告，不会在扫描过程中被请求，
    # 因此不受出站 HTTP 范围守卫限制，也不会向搜索引擎泄露调查目标。
    module Dorks
      ENGINE_LABELS = {
        "google" => "Google",
        "bing" => "Bing",
        "baidu" => "百度",
        "sogou" => "搜狗",
        "duckduckgo" => "DuckDuckGo",
        "github" => "GitHub"
      }.freeze

      CN_ENGINE_ORDER = %w[baidu bing sogou google].freeze
      GLOBAL_ENGINE_ORDER = %w[google bing duckduckgo].freeze

      module_function

      # 生成某个搜索引擎的查询链接。未知引擎回退到 Google，标签使用内置名称或调用方提供的名称。
      def web(engine, query, label: nil)
        engine = engine.to_s
        encoded = URI.encode_www_form_component(query.to_s)
        url = case engine
              when "bing" then "https://www.bing.com/search?q=#{encoded}"
              when "baidu" then "https://www.baidu.com/s?wd=#{encoded}"
              when "sogou" then "https://www.sogou.com/web?query=#{encoded}"
              when "duckduckgo" then "https://html.duckduckgo.com/html/?q=#{encoded}"
              when "github" then "https://github.com/search?q=#{encoded}&type=users"
              else "https://www.google.com/search?q=#{encoded}"
              end
        { "engine" => engine.empty? ? "google" : engine, "label" => (label || ENGINE_LABELS[engine] || engine), "url" => url }
      end

      # 构造任意自定义链接，例如微博站内搜索、搜狗微信搜索或小红书搜索页。
      def raw(engine, label, url)
        { "engine" => engine.to_s, "label" => label.to_s, "url" => url.to_s }
      end

      # 为某个站点或一组域名生成搜索引擎 dork；有中国站点时自动把百度和搜狗放在前面。
      def site_dorks(handle, site: nil, engines: nil, extra: [])
        query = [site ? "site:#{site}" : nil, %("#{handle}")].compact.join(" ")
        order = engines || (site.to_s.match?(/\.cn\z|weibo|weixin|baidu|bilibili|zhihu|douyin|xiaohongshu|juejin|csdn|gitee/) ? CN_ENGINE_ORDER : GLOBAL_ENGINE_ORDER)
        order.map { |engine| web(engine, query) } + Array(extra)
      end
    end
  end
end
