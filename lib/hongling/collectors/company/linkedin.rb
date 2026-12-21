# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # LinkedIn 访客态公开公司页收集器（无需登录，不使用任何 Token）：
      # * 根据公司名生成 slug 候选（或直接解析 LinkedIn 公司链接）并请求公开公司页；
      # * 解析 JSON-LD Organization：公司名称、简介、官网、员工数、行业、规模、成立年份与总部；
      # * 解析页面公开展示的 “Employees at …” 少量成员档案；
      # * 遇到登录墙、authwall、429/999、无法解析的访客页或所有 slug 候选 404 时，降级为
      #   GATED_MANUAL 并给出 LinkedIn 站内搜索与搜索引擎 dork，不登录、不抓取私有页面。
      class LinkedIn < Base
        MAX_PROFILE_FETCHES = 6
        MAX_DISCOVERED_EMPLOYEES = 30

        def initialize
          super(
            name: "company_linkedin", category: "company", inputs: [:org],
            source: "linkedin_public", platform: "linkedin",
            description_en: "Public LinkedIn company guest page: company profile and publicly listed sample employees",
            description_zh: "LinkedIn 访客态公开公司页：公司档案与页面公开展示的少量员工"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company linkedin employees]
          dorks = Support.employee_dorks(org)
          candidates = Services::Company.linkedin_slug_candidates(org)
          if candidates.empty?
            emit.call(gated_result(
              target, kind: "manual", title: "LinkedIn company manual search",
              url: "https://www.linkedin.com/search/results/companies/?keywords=#{URI.encode_www_form_component(org)}",
              reason: "linkedin_slug_unavailable", dorks: dorks,
              evidence: { "company" => org, "note" => "Could not derive an ASCII LinkedIn slug; search manually." },
              tags: tags
            ))
            return
          end

          last_meta = nil
          candidates.each do |slug|
            url = "https://www.linkedin.com/company/#{URI.encode_www_form_component(slug)}"
            response = env.http.get(url, headers: Support::HTML_HEADERS, follow_redirects: true)
            meta = response.meta("probe_url" => url)
            status = response.status.to_i
            if (reason = gate_reason(response))
              emit.call(gated_result(
                target, kind: "manual", title: "LinkedIn company manual check", url: url, profile_url: url,
                reason: reason, dorks: dorks,
                evidence: { "company" => org, "linkedin_slug" => slug, "http_status" => status },
                raw_meta: meta, tags: tags
              ))
              return
            end
            if [404, 410].include?(status)
              last_meta = meta
              next
            end
            unless status.between?(200, 299)
              emit.call(build_result(
                target, status: "ERROR", kind: "company_info", title: "LinkedIn company request failed",
                confidence: 0.0, evidence: { "company" => org, "linkedin_slug" => slug, "http_status" => status },
                raw_meta: meta, tags: tags
              ))
              return
            end

            parsed = Services::Company.parse_linkedin_company(response.body, slug: slug, url: url)
            profile = parsed["profile"]
            employees = parsed["employees"]
            if profile.empty? || (profile["name"].to_s.empty? && employees.empty?)
              emit.call(gated_result(
                target, kind: "manual", title: "LinkedIn company manual check", url: url, profile_url: url,
                reason: "linkedin_guest_page_unparsed", dorks: dorks,
                evidence: { "company" => org, "linkedin_slug" => slug, "http_status" => status },
                raw_meta: meta, tags: tags
              ))
              return
            end

            name = profile["name"].to_s.empty? ? org : profile["name"]
            company_targets = [name, org].map(&:to_s).reject(&:empty?).uniq
            seen_slugs = {}
            enriched_employees = []
            discovered_employees = []
            profile_fetch_count = 0
            employees.each do |person|
              person_slug = person["slug"].to_s
              next if person_slug.empty? || seen_slugs[person_slug]

              seen_slugs[person_slug] = true
              enriched = person.merge("linkedin_slug" => person_slug)
              profile_meta = nil
              if profile_fetch_count < MAX_PROFILE_FETCHES
                profile_fetch_count += 1
                fetched = fetch_public_profile(env, person["profile_url"].to_s)
                if fetched
                  profile_html, profile_meta = fetched
                  profile_info = Services::Company.parse_linkedin_profile(profile_html, url: person["profile_url"])
                  verified = Array(profile_info["current_companies"]).any? do |company|
                    Services::Company.company_match?(company, company_targets)
                  end
                  enriched = enriched.merge(
                    "name" => profile_info["name"].to_s.empty? ? person["name"] : profile_info["name"],
                    "summary" => profile_info["summary"],
                    "current_companies" => profile_info["current_companies"],
                    "organizations" => profile_info["organizations"],
                    "location" => profile_info["location"] || person["location"],
                    "education" => profile_info["education"],
                    "followers" => profile_info["followers"],
                    "connections" => profile_info["connections"],
                    "job_title" => profile_info["job_title"],
                    "profile_verified_affiliation" => verified,
                    "source" => "LinkedIn public guest company page + public profile"
                  ).compact
                  Services::Company.linkedin_browsemap_profiles(profile_html).each do |card|
                    card_slug = card["slug"].to_s
                    next if card_slug.empty? || seen_slugs[card_slug]
                    next unless Services::Company.company_match?(card["company"], company_targets)

                    seen_slugs[card_slug] = true
                    discovered_employees << card
                  end
                end
              end
              enriched_employees << [enriched, profile_meta]
            end
            discovered_employees = discovered_employees.first(MAX_DISCOVERED_EMPLOYEES)

            evidence = profile.merge(
              "company" => name,
              "public_employee_sample_count" => employees.length,
              "public_employee_leads_found" => enriched_employees.length + discovered_employees.length,
              "source" => "LinkedIn public guest company page (no login)"
            )
            emit.call(build_result(
              target, status: "FOUND", kind: "company_info", title: name, url: url,
              profile_url: profile["linkedin_url"].to_s.empty? ? url : profile["linkedin_url"],
              confidence: 0.9, slug: "linkedin:#{slug}", evidence: evidence, dorks: dorks, raw_meta: meta, tags: tags
            ))
            enriched_employees.each do |person, profile_meta|
              verified = person["profile_verified_affiliation"]
              note = if verified.nil?
                       "Listed under Employees at #{name} on the LinkedIn guest company page; public profile enrichment was unavailable."
                     elsif verified
                       "Public LinkedIn profile lists current experience at #{name}."
                     else
                       "Listed under Employees at #{name} on the LinkedIn guest company page; profile current-company check was inconclusive."
                     end
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: person["name"], url: url,
                profile_url: person["profile_url"], confidence: verified == true ? 0.82 : 0.7,
                slug: "linkedin:employee:#{person['slug']}",
                evidence: person.merge("company" => name, "note" => note),
                dorks: dorks, raw_meta: profile_meta || meta, tags: %w[company linkedin employee]
              ))
            end
            discovered_employees.each do |card|
              declared = card["company"].to_s
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: card["name"], url: url,
                profile_url: card["profile_url"], confidence: 0.68,
                slug: "linkedin:employee:#{card['slug']}",
                evidence: {
                  "company" => name, "declared_company" => declared, "linkedin_slug" => card["slug"],
                  "location" => card["location"], "followers_label" => card["followers_label"],
                  "source" => "LinkedIn public profile recommendations",
                  "note" => "Public LinkedIn similar-profile card declares current company as #{declared}; verify the current role on the profile."
                }.compact,
                dorks: dorks, raw_meta: meta, tags: %w[company linkedin employee]
              ))
            end
            return
          end

          emit.call(gated_result(
            target, kind: "manual", title: "LinkedIn company manual search",
            url: "https://www.linkedin.com/search/results/companies/?keywords=#{URI.encode_www_form_component(org)}",
            reason: "linkedin_slug_not_found", dorks: dorks,
            evidence: { "company" => org, "slug_candidates" => candidates, "note" => "No attempted LinkedIn company slug resolved; search manually." },
            raw_meta: last_meta || {}, tags: tags
          ))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_info", title: "LinkedIn company blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company linkedin]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_info", title: "LinkedIn company request failed",
                                 probe_performed: true, tags: %w[company linkedin]))
        end

        private

        # 读取公开 LinkedIn 个人档案页（访客态）；被门禁或网络错误拦截时返回 nil，不影响公司页的基础员工样本。
        def fetch_public_profile(env, url)
          return nil if url.to_s.empty?

          response = env.http.get(url, headers: Support::HTML_HEADERS, follow_redirects: true)
          return nil unless response.status.to_i.between?(200, 299)
          return nil if gate_reason(response)

          [response.body, response.meta("probe_url" => url)]
        rescue ScopeError, HttpError
          nil
        end

        # LinkedIn 对自动请求可能返回 999、429、403 或重定向到 authwall/login；
        # 这些情况都不能判定公司不存在，必须交给人工核验。
        def gate_reason(response)
          status = response.status.to_i
          return "linkedin_rate_limited" if Support::LINKEDIN_GATE_STATUSES.include?(status)
          return "linkedin_authwall" if response.final_url.to_s.match?(%r{/(?:authwall|login|signup|checkpoint|uas/login)}i)

          Services::GateDetector.reason(response, extra_markers: Support::LINKEDIN_GATE_MARKERS)
        end
      end
    end
  end
end
