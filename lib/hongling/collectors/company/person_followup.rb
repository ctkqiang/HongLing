# frozen_string_literal: true

require "cgi/escape"
require "digest"
require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # 员工/团队公开线索的后续调查收集器（由流水线在首轮收集后自动调度，无需注册为普通种子收集器）：
      # * 接收首轮发现的 `employee_lead` 证据（姓名、公司、职位、来源页面）；
      # * 使用公开 GitHub 用户搜索 API 查找同名公开档案（读取详情并规范化姓名精确匹配）；
      # * 使用 Google News RSS 按 “姓名” + “公司” 查找公开新闻/媒体提及，并按姓名相关性过滤；
      # * 所有来源均免 API Key、不登录、不绕过门禁；失败时静默跳过，不影响主扫描结果。
      # 其他搜索引擎（Google/Bing/百度/搜狗/LinkedIn/GitHub 用户搜索）作为人工继续调查入口由 TUI 直接展示。
      class PersonFollowup < Base
        GITHUB_SEARCH_URL = "https://api.github.com/search/users"
        GITHUB_USER_URL = "https://api.github.com/users"
        NEWS_RSS_URL = "https://news.google.com/rss/search"
        MAX_GITHUB_CANDIDATES = 3
        MAX_GITHUB_MATCHES = 2
        MAX_NEWS_ITEMS = 5

        def initialize
          super(
            name: "company_person_followup", category: "company", inputs: [:org],
            source: "person_followup", platform: "person_followup",
            description_en: "Follow-up public investigation for discovered employee/team leads: exact-name GitHub profiles and name+company Google News mentions",
            description_zh: "对已发现的员工/团队公开线索继续调查：按姓名精确匹配 GitHub 公开档案，并按姓名+公司检索公开新闻提及"
          )
        end

        def collect(env, target, emit)
          lead = extract_lead(target)
          return if lead["name"].empty?

          company_target = { type: :org, value: lead["company"].empty? ? lead["name"] : lead["company"] }
          github_profiles(env, lead, company_target, emit)
          news_mentions(env, lead, company_target, emit)
        rescue OfflineCacheMissError
          nil
        rescue ScopeError, HttpError, JSON::ParserError
          nil
        end

        private

        def extract_lead(target)
          context = target[:context].is_a?(Hash) ? target[:context] : {}
          evidence = context["lead_evidence"].is_a?(Hash) ? context["lead_evidence"] : {}
          name = (context["name"] || target[:value]).to_s.strip
          company = context["company"].to_s.strip
          company = target[:value].to_s.strip if company.empty?
          job_title = (context["job_title"] || evidence["job_title"] || evidence["role"]).to_s.strip
          source_page = (evidence["source_page"] || context["source_lead_url"] || context["lead_url"]).to_s
          {
            "name" => name,
            "company" => company,
            "job_title" => job_title,
            "lead_url" => (context["lead_url"] || evidence["url"] || source_page).to_s,
            "source_lead_url" => source_page,
            "lead_platform" => context["lead_platform"].to_s,
            "lead_source" => context["lead_source"].to_s,
            "github_login" => evidence["github_login"].to_s,
            "lead_evidence" => evidence
          }
        end

        def github_profiles(env, lead, company_target, emit)
          return if lead["lead_platform"].casecmp("github").zero? || !lead["github_login"].empty?

          headers = github_headers(env)
          search_url = "#{GITHUB_SEARCH_URL}?q=#{URI.encode_www_form_component(lead['name'])}&per_page=5"
          response = env.http.get(search_url, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => search_url)
          return unless response.status.to_i.between?(200, 299)

          document = JSON.parse(response.body)
          candidates = Array(document["items"]).select { |item| item.is_a?(Hash) && !item["login"].to_s.empty? }.first(MAX_GITHUB_CANDIDATES)
          matches = 0
          candidates.each do |item|
            break if matches >= MAX_GITHUB_MATCHES

            login = item["login"].to_s
            user_url = "#{GITHUB_USER_URL}/#{URI.encode_www_form_component(login)}"
            user_response = begin
              env.http.get(user_url, headers: headers, follow_redirects: true)
            rescue ScopeError, HttpError
              next
            end
            next unless user_response.status.to_i.between?(200, 299)

            user = JSON.parse(user_response.body)
            next unless Services::PersonFollowup.same_name?(lead["name"], user["name"].to_s)

            profile_url = user["html_url"].to_s.empty? ? "https://github.com/#{login}" : user["html_url"].to_s
            user_meta = user_response.meta("probe_url" => user_url, "search_url" => search_url)
            company_match = Services::PersonFollowup.name_mentioned?(lead["company"], "#{user['company']} #{user['bio']}")
            confidence = company_match ? 0.84 : 0.78
            emit.call(build_result(
              company_target, status: "FOUND", kind: "person_profile", title: lead["name"],
              url: profile_url, profile_url: profile_url, platform: "github", confidence: confidence,
              slug: "person:github:#{login.downcase}",
              evidence: {
                "lead_name" => lead["name"], "company" => lead["company"], "job_title" => lead["job_title"],
                "source_lead_url" => lead["source_lead_url"], "github_login" => user["login"],
                "display_name" => user["name"], "bio" => user["bio"], "company_field" => user["company"],
                "blog" => user["blog"], "location" => user["location"], "public_repos" => user["public_repos"],
                "followers" => user["followers"], "created_at" => user["created_at"],
                "query" => lead["name"], "source" => "GitHub public user search (person follow-up)"
              }.compact, raw_meta: user_meta, tags: %w[company employee followup github profile]
            ))
            matches += 1
          rescue JSON::ParserError
            next
          end
        rescue JSON::ParserError, ScopeError, HttpError
          nil
        end

        def news_mentions(env, lead, company_target, emit)
          query = %("#{lead['name']}")
          query += " \"#{lead['company']}\"" unless lead["company"].empty?
          url = "#{NEWS_RSS_URL}?q=#{URI.encode_www_form_component(query)}&hl=en-US&gl=US&ceid=US:en"
          response = env.http.get(url, headers: { "Accept" => "application/rss+xml, application/xml, text/xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          return unless response.status.to_i.between?(200, 299)

          body = response.body.to_s
          return unless body.include?("<rss") || body.include?("<feed")

          items = body.scan(%r{<item\b[^>]*>(.*?)</item>}im).flatten.filter_map do |item|
            title = Services::Company.strip_html(item[%r{<title\b[^>]*>(.*?)</title>}im, 1].to_s)
            link = CGI.unescapeHTML(item[%r{<link\b[^>]*>(.*?)</link>}im, 1].to_s.strip)
            next if title.empty? || link.empty?

            description = Services::Company.strip_html(item[%r{<description\b[^>]*>(.*?)</description>}im, 1].to_s)
            next unless Services::PersonFollowup.name_mentioned?(lead["name"], "#{title} #{description}")

            {
              "title" => title, "link" => link, "description" => description,
              "pub_date" => item[%r{<pubDate\b[^>]*>(.*?)</pubDate>}im, 1].to_s.strip,
              "source" => Services::Company.strip_html(item[%r{<source\b[^>]*>(.*?)</source>}im, 1].to_s)
            }
          end.first(MAX_NEWS_ITEMS)

          items.each do |item|
            emit.call(build_result(
              company_target, status: "FOUND", kind: "person_media_mention", title: item["title"],
              url: item["link"], profile_url: item["link"], platform: "google_news", confidence: 0.65,
              slug: "person:news:#{Digest::SHA256.hexdigest(item['link'])[0, 16]}",
              evidence: {
                "lead_name" => lead["name"], "company" => lead["company"], "job_title" => lead["job_title"],
                "source_lead_url" => lead["source_lead_url"], "result_title" => item["title"],
                "result_url" => item["link"], "summary" => item["description"],
                "source_name" => item["source"], "published_at" => item["pub_date"],
                "query" => query, "source" => "Google News RSS (person follow-up)"
              }.compact, raw_meta: meta, tags: %w[company employee followup media]
            ))
          end
        rescue JSON::ParserError, ScopeError, HttpError
          nil
        end

        def github_headers(env)
          headers = { "Accept" => "application/vnd.github+json", "X-GitHub-Api-Version" => "2022-11-28" }
          env_name = env.config.enrichment["github_token_env"].to_s
          token = env.secret(env_name)
          headers["Authorization"] = "Bearer #{token}" if token
          headers
        end
      end
    end
  end
end
