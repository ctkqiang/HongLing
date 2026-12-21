# frozen_string_literal: true

require "cgi/escape"
require "digest"
require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # Google 公开检查收集器（不含任何 API Key / Token / 登录）：
      # * 尝试 Google 公开网页搜索 `site:linkedin.com/in "<公司>"`，若页面直接返回结果则自动解析 LinkedIn 公开档案；
      #   多数环境会返回 JS/consent 壳，此时不伪造结果，继续使用官方 Google News RSS；
      # * 读取 Google News RSS 搜索公司名称，自动输出媒体报道标题、来源、日期与链接；
      # * 全部 Google 端点都受阻时输出带人工搜索 dork 的 GATED_MANUAL，不绕过验证码。
      class Google < Base
        SEARCH_URL = "https://www.google.com/search"
        NEWS_RSS_URL = "https://news.google.com/rss/search"
        MAX_WEB_RESULTS = 8
        MAX_NEWS_ITEMS = 10

        def initialize
          super(
            name: "company_google", category: "company", inputs: [:org],
            source: "google_public", platform: "google",
            description_en: "Keyless Google public checks: Google News RSS mentions and Google web results (LinkedIn employee profiles) when the public page returns parseable results",
            description_zh: "免 API Key 的 Google 公开检查：Google News RSS 媒体报道与 Google 公开网页结果（可解析时自动提取 LinkedIn 员工档案）"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company google]
          dorks = google_dorks(org)
          emitted = 0

          web_results, web_status, web_meta = google_web_results(env, org)
          web_results.first(MAX_WEB_RESULTS).each do |entry|
            url = entry["url"].to_s
            title = entry["title"].to_s
            next if url.empty? || title.empty?

            slug_value = url[%r{linkedin\.com/in/([A-Za-z0-9_-]+)}i, 1].to_s.downcase
            if slug_value.empty?
              emit.call(build_result(
                target, status: "FOUND", kind: "web_result", title: title, url: url, profile_url: url,
                confidence: 0.55, slug: "google:web:#{Digest::SHA256.hexdigest(url)[0, 16]}",
                evidence: { "company" => org, "result_title" => title, "result_url" => url, "source" => "Google public search result" },
                dorks: dorks, raw_meta: web_meta, tags: tags
              ))
            else
              name = title.split(/\s+-\s+/).first.to_s.sub(/\s*\|\s*LinkedIn\z/i, "").strip
              name = title if name.empty?
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: name, url: url,
                profile_url: "https://www.linkedin.com/in/#{slug_value}", confidence: 0.65,
                slug: "google:linkedin:#{slug_value}",
                evidence: {
                  "company" => org, "linkedin_slug" => slug_value, "result_title" => title,
                  "result_url" => url, "source" => "Google public search result",
                  "note" => "LinkedIn profile surfaced by a Google public search result snippet; verify the current role on the profile."
                },
                dorks: dorks, raw_meta: web_meta, tags: %w[company google linkedin employee]
              ))
            end
            emitted += 1
          end

          news_items, news_status, news_meta = google_news(env, org)
          if news_status == "FOUND"
            news_items.first(MAX_NEWS_ITEMS).each do |item|
              emit.call(build_result(
                target, status: "FOUND", kind: "media_mention", title: item["title"], url: item["link"],
                profile_url: item["link"], confidence: 0.6,
                slug: "google_news:#{Digest::SHA256.hexdigest(item['link'])[0, 16]}",
                evidence: {
                  "company" => org, "source_name" => item["source"], "published_at" => item["pub_date"],
                  "source" => "Google News RSS", "note" => "Public Google News RSS mention; may be a current or historical media item."
                }.compact,
                dorks: dorks, raw_meta: news_meta, tags: %w[company google media]
              ))
              emitted += 1
            end
          end

          return if emitted.positive?

          if news_status == "GATED" || (web_status == "GATED" && news_status != "FOUND")
            emit.call(gated_result(
              target, kind: "manual", title: "Google manual search",
              url: "#{SEARCH_URL}?q=#{URI.encode_www_form_component(%(site:linkedin.com/in "#{org}"))}",
              reason: news_status == "GATED" ? "google_news_unavailable" : "google_results_require_js_or_consent",
              dorks: dorks,
              evidence: {
                "company" => org, "google_web_status" => web_status, "google_news_status" => news_status,
                "note" => "Google public pages did not return parseable results without JavaScript/consent; use the dorks for manual search."
              },
              raw_meta: news_meta || web_meta, tags: tags
            ))
          else
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "media_mention", title: "Google public results",
              confidence: 0.0,
              evidence: {
                "company" => org, "google_web_status" => web_status, "google_news_status" => news_status,
                "note" => "Google public search and Google News RSS returned no parseable results for this company name."
              },
              raw_meta: news_meta || web_meta || {}, dorks: dorks, tags: tags
            ))
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "media_mention", title: "Google lookup blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company google]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "media_mention", title: "Google lookup failed",
                                 probe_performed: true, tags: %w[company google]))
        end

        private

        def google_dorks(org)
          [
            Dorks.web("google", %(site:linkedin.com/in "#{org}"), label: "Google · LinkedIn employees"),
            Dorks.web("google", %("#{org}" employees OR team OR leadership), label: "Google · company / team"),
            Dorks.raw("google_news", "Google News RSS", "#{NEWS_RSS_URL}?q=#{URI.encode_www_form_component(%("#{org}" company))}&hl=en-US&gl=US&ceid=US:en")
          ]
        end

        # 尝试解析 Google 公开网页搜索结果；被 JS/consent 壳或验证码拦截时返回 BLOCKED/GATED，而不是误报为空。
        def google_web_results(env, org)
          query = %(site:linkedin.com/in "#{org}")
          url = "#{SEARCH_URL}?q=#{URI.encode_www_form_component(query)}&num=10&hl=en"
          response = env.http.get(url, headers: Support::HTML_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          return [[], "GATED", meta] if [401, 403, 429, 451].include?(status)

          body = response.body.to_s
          return [[], "GATED", meta] if Services::GateDetector.reason(response, extra_markers: ["unusual traffic", "captcha", "consent.google"]) || body.match?(/unusual traffic|our systems have detected/i)
          return [[], "ERROR", meta] unless status.between?(200, 299)

          entries = parse_google_results(body)
          if entries.empty?
            shell = body.match?(/please click here if you are not redirected|enablejs|if you're having trouble accessing google search|consent/i)
            return [[], shell ? "BLOCKED" : "NOT_FOUND", meta]
          end
          [entries, "FOUND", meta]
        rescue ScopeError, HttpError
          [[], "GATED", {}]
        end

        # 解析 Google 结果页：兼容 /url?q= 跳转链接与直接结果链接，跳过 Google 自身域名。
        def parse_google_results(html)
          source = html.to_s
          results = []
          source.scan(%r{<a\b[^>]*href=["'](/url\?q=[^"']+)["'][^>]*>(.*?)</a>}im).each do |href, inner|
            url = decode_google_redirect(href)
            title = Services::Company.strip_html(inner)
            next unless valid_google_result?(url, title)

            results << { "url" => url, "title" => title }
          end
          if results.empty?
            source.scan(%r{<a\b[^>]*href=["'](https?://[^"']+)["'][^>]*>(.*?)</a>}im).each do |href, inner|
              title = Services::Company.strip_html(inner)
              next unless valid_google_result?(href, title)

              results << { "url" => href, "title" => title }
            end
          end
          results.uniq { |entry| entry["url"] }.first(MAX_WEB_RESULTS * 2)
        end

        def valid_google_result?(url, title)
          return false if url.nil? || title.nil? || title.empty? || title.length > 200
          return false unless url.match?(%r{\Ahttps?://}i)

          host = Services::Canonicalizer.host_of(url).to_s
          !host.empty? && host != "google.com" && !host.end_with?(".google.com") && !host.start_with?("support.google.")
        end

        def decode_google_redirect(href)
          uri = begin
            URI.parse(CGI.unescapeHTML(href))
          rescue URI::InvalidURIError
            nil
          end
          params = uri && uri.query ? URI.decode_www_form(uri.query).to_h : {}
          value = params["q"] || params["url"]
          value.to_s
        end

        # 读取 Google News RSS（官方免密钥 RSS），解析标题、链接、发布日期与媒体来源。
        # 查询词附加 company 语境，避免把普通英文单词（如 stripe 条纹）的新闻误判为公司提及。
        def google_news(env, org)
          query = %("#{org}" company)
          url = "#{NEWS_RSS_URL}?q=#{URI.encode_www_form_component(query)}&hl=en-US&gl=US&ceid=US:en"
          response = env.http.get(url, headers: { "Accept" => "application/rss+xml, application/xml, text/xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          return [[], "GATED", meta] if Services::GateDetector.reason(response)

          unless status.between?(200, 299)
            return [[], status >= 500 || [404, 410].include?(status) ? "NOT_FOUND" : "GATED", meta]
          end

          body = response.body.to_s
          return [[], "GATED", meta] unless body.include?("<rss") || body.include?("<feed")

          items = body.scan(%r{<item\b[^>]*>(.*?)</item>}im).flatten.filter_map do |item|
            title = Services::Company.strip_html(item[%r{<title\b[^>]*>(.*?)</title>}im, 1].to_s)
            link = CGI.unescapeHTML(item[%r{<link\b[^>]*>(.*?)</link>}im, 1].to_s.strip)
            next if title.empty? || link.empty?

            source_name = Services::Company.strip_html(item[%r{<source\b[^>]*>(.*?)</source>}im, 1].to_s)
            {
              "title" => title, "link" => link,
              "pub_date" => item[%r{<pubDate\b[^>]*>(.*?)</pubDate>}im, 1].to_s.strip,
              "source" => source_name.empty? ? nil : source_name
            }.compact
          end
          [items, items.empty? ? "NOT_FOUND" : "FOUND", meta]
        rescue ScopeError, HttpError
          [[], "GATED", {}]
        end
      end
    end
  end
end
