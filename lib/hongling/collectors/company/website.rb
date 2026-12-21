# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # 公司官网收集器（只抓取公开网页，无需 Token）：
      # * 输入可以是 `--domain`、看起来像域名/URL 的 `--org`，或普通公司名（此时用 Wikidata 的官网声明解析官网）；
      # * 解析首页 Organization JSON-LD、公开邮箱/电话/地址与同站团队/管理层链接；
      # * 抓取最多 3 个团队/管理层页面，解析 JSON-LD Person 节点作为公开员工线索；
      # * 官网未知时输出带搜索 dork 的 GATED_MANUAL；页面被验证码/Cloudflare/403/429 拦截时同样降级为 GATED_MANUAL。
      class Website < Base
        MAX_TEAM_PAGES = 3

        def initialize
          super(
            name: "company_website", category: "company", inputs: [:org, :domain],
            source: "official_website", platform: "company_website",
            description_en: "Official company website: Organization metadata, public team/leadership pages and named people from JSON-LD",
            description_zh: "公司官网：Organization 元数据、公开团队/管理层页面与 JSON-LD 中的人物"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company website employees]
          dorks = Support.company_website_dorks(org)
          site = resolve_website(env, target)
          last_meta = Array(site["metas"]).last || {}
          case site["status"]
          when "UNKNOWN", "GATED"
            emit.call(gated_result(
              target, kind: "manual", title: "Company official website manual search", reason: site["reason"] || "official_website_unknown",
              dorks: dorks, evidence: { "company" => org, "note" => "No official website could be resolved without guessing; open the search links manually." },
              raw_meta: last_meta, tags: tags
            ))
            return
          when "ERROR"
            emit.call(error_result(
              target, site["error"], kind: "company_info", title: "Company website resolution failed",
              probe_performed: !last_meta.empty?, raw_meta: last_meta, tags: tags
            ))
            return
          end

          homepage = site["url"].to_s
          response = env.http.get(homepage, headers: Support::HTML_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => homepage)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Attention Required", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "Company website manual check", url: homepage, profile_url: homepage,
              reason: reason, dorks: dorks,
              evidence: { "company" => org, "website" => homepage, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end
          if [404, 410].include?(status)
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_info", title: "Company website", confidence: 0.0,
              evidence: { "company" => org, "website" => homepage, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(build_result(
              target, status: "ERROR", kind: "company_info", title: "Company website request failed", confidence: 0.0,
              evidence: { "company" => org, "website" => homepage, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end

          final_url = response.final_url.to_s.empty? ? homepage : response.final_url.to_s
          parsed = Services::Company.parse_website(response.body, final_url)
          profile = parsed["profile"]
          team_links = Array(parsed["team_links"]).first(MAX_TEAM_PAGES)
          people = []
          page_metas = {}
          blocked_pages = []
          team_links.each do |link|
            page_url = link["url"].to_s
            next if page_url.empty?

            begin
              page_response = env.http.get(page_url, headers: Support::HTML_HEADERS, follow_redirects: true)
            rescue ScopeError, HttpError => e
              blocked_pages << { "url" => page_url, "error" => e.class.name }
              next
            end
            page_meta = page_response.meta("probe_url" => page_url)
            page_metas[page_url] = page_meta
            if (page_gate = Services::GateDetector.reason(page_response, extra_markers: ["Just a moment...", "Attention Required", "captcha"]))
              blocked_pages << { "url" => page_url, "reason" => page_gate, "http_status" => page_response.status.to_i }
              emit.call(gated_result(
                target, kind: "manual", title: "Company team page manual review", url: page_url, profile_url: page_url,
                reason: page_gate, dorks: [Dorks.raw("company_team_page", "Team / leadership page", page_url)],
                evidence: { "company" => org, "page_text" => link["text"], "http_status" => page_response.status.to_i },
                raw_meta: page_meta, tags: %w[company website employees]
              ))
              next
            end
            next unless page_response.status.to_i.between?(200, 299)

            people.concat(Services::Company.people_from_website(page_response.body, page_url))
          end
          people = people.uniq { |person| person["name"].downcase }

          name = profile["name"].to_s.empty? ? org : profile["name"]
          host = Services::Canonicalizer.host_of(final_url).to_s
          evidence = profile.merge(
            "company" => org, "team_pages" => team_links, "blocked_team_pages" => blocked_pages,
            "people_found" => people.length, "source" => "Official company website (public pages)"
          )
          emit.call(build_result(
            target, status: "FOUND", kind: "company_info", title: name, url: final_url,
            profile_url: profile["website"].to_s.empty? ? final_url : profile["website"], confidence: 0.85,
            slug: "website:#{host}", evidence: evidence, dorks: dorks, raw_meta: meta, tags: tags
          ))
          people.each do |person|
            page_url = person["source_page"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "employee_lead", title: person["name"],
              url: page_url.empty? ? final_url : page_url, profile_url: person["url"],
              confidence: 0.75, slug: "website:person:#{Services::Company.slug(person['name'])}",
              evidence: person.merge(
                "company" => name, "source" => "Official company website team page",
                "note" => "Named publicly on the company website (JSON-LD Person); may include leadership or team members only."
              ),
              raw_meta: page_metas[page_url] || meta, tags: %w[company website employee]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "company_info", title: "Company website parse error", probe_performed: true, tags: %w[company website]))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_info", title: "Company website blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company website]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_info", title: "Company website request failed",
                                 probe_performed: true, tags: %w[company website]))
        end

        private

        # 解析官网地址：域名种子直接使用；看起来像域名/URL 的机构种子直接使用；
        # 否则查询 Wikidata 的官方站点声明（P856），不凭猜测拼接域名。
        def resolve_website(env, target)
          value = target[:value].to_s.strip
          if target[:type].to_s == "domain" && !value.empty?
            return { "status" => "FOUND", "url" => "https://#{value}/", "metas" => [] }
          end
          if (direct = direct_website(value))
            return { "status" => "FOUND", "url" => direct, "metas" => [] }
          end

          lookup = Support.wikidata_lookup(env, value, include_labels: false)
          case lookup["status"]
          when "FOUND"
            website = lookup.dig("facts", "official_website").to_s.strip
            return { "status" => "UNKNOWN", "reason" => "official_website_unknown", "metas" => lookup["metas"] } unless website.match?(%r{\Ahttps?://}i)

            { "status" => "FOUND", "url" => website, "metas" => lookup["metas"] }
          when "GATED"
            { "status" => "GATED", "reason" => lookup["reason"], "metas" => lookup["metas"] }
          when "ERROR"
            { "status" => "ERROR", "error" => lookup["error"], "metas" => lookup["metas"] }
          else
            { "status" => "UNKNOWN", "reason" => "official_website_unknown", "metas" => lookup["metas"] }
          end
        end

        def direct_website(value)
          text = value.to_s.strip
          return text if text.match?(%r{\Ahttps?://}i)
          return "https://#{text}/" if text.match?(/\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,}(?::\d+)?(?:\/.*)?\z/i)

          nil
        end
      end
    end
  end
end
