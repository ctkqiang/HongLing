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
            evidence = profile.merge(
              "company" => name,
              "source" => "LinkedIn public guest company page (no login)"
            )
            emit.call(build_result(
              target, status: "FOUND", kind: "company_info", title: name, url: url,
              profile_url: profile["linkedin_url"].to_s.empty? ? url : profile["linkedin_url"],
              confidence: 0.9, slug: "linkedin:#{slug}", evidence: evidence, dorks: dorks, raw_meta: meta, tags: tags
            ))
            employees.each do |person|
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: person["name"], url: url,
                profile_url: person["profile_url"], confidence: 0.75,
                slug: "linkedin:employee:#{person['slug']}",
                evidence: person.merge(
                  "company" => name,
                  "note" => "Publicly listed under Employees at #{name} on the LinkedIn guest company page; " \
                            "this is a small public sample, not a complete employee roster."
                ),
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
