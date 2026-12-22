# frozen_string_literal: true

require "uri"

module HongLing
  module Services
    # 员工/团队公开线索的后续调查纯辅助：
    # * 生成基于姓名、公司和职位的多引擎搜索入口（适用于中国境内与国际环境）；
    # * 对姓名进行规范化，供 GitHub 用户搜索与新闻标题/摘要匹配使用，避免同名误报。
    module PersonFollowup
      module_function

      def normalize_name(value)
        value.to_s.downcase.gsub(/[^\p{L}\p{N}]+/u, " ").strip
      end

      def same_name?(left, right)
        normalized = normalize_name(left)
        !normalized.empty? && normalized == normalize_name(right)
      end

      def name_mentioned?(name, text)
        target = normalize_name(name)
        return false if target.empty?

        haystack = normalize_name(text)
        return true if haystack.include?(target)

        tokens = target.split.reject { |token| token.length < 2 }
        tokens.length > 1 && tokens.all? { |token| haystack.include?(token) }
      end

      # 生成人工继续调查的搜索链接；不发起请求。Google/Bing/百度/搜狗覆盖国际与中国环境。
      def search_links(name:, company: nil, title: nil, locale: "en")
        person = name.to_s.strip
        return [] if person.empty?

        organization = company.to_s.strip
        role = title.to_s.strip
        query = if !organization.empty?
                  %("#{person}" "#{organization}")
                elsif !role.empty?
                  %("#{person}" "#{role}")
                else
                  %("#{person}")
                end
        encoded = URI.encode_www_form_component(query)
        people_keywords = URI.encode_www_form_component([person, organization].reject(&:empty?).join(" "))
        github_query = URI.encode_www_form_component(person)
        chinese = locale.to_s == "zh"
        [
          { "engine" => "google", "label" => "Google", "url" => "https://www.google.com/search?q=#{encoded}" },
          { "engine" => "bing", "label" => "Bing", "url" => "https://www.bing.com/search?q=#{encoded}" },
          { "engine" => "baidu", "label" => chinese ? "百度" : "Baidu", "url" => "https://www.baidu.com/s?wd=#{encoded}" },
          { "engine" => "sogou", "label" => chinese ? "搜狗" : "Sogou", "url" => "https://www.sogou.com/web?query=#{encoded}" },
          { "engine" => "linkedin_people", "label" => chinese ? "LinkedIn 人员搜索" : "LinkedIn people", "url" => "https://www.linkedin.com/search/results/people/?keywords=#{people_keywords}" },
          { "engine" => "github_users", "label" => chinese ? "GitHub 用户搜索" : "GitHub users", "url" => "https://github.com/search?q=#{github_query}&type=users" },
          { "engine" => "google_news", "label" => "Google News", "url" => "https://news.google.com/rss/search?q=#{encoded}&hl=en-US&gl=US&ceid=US:en" }
        ]
      end
    end
  end
end
