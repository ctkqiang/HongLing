# frozen_string_literal: true

require "cgi/escape"
require "uri"

module HongLing
  module Collectors
    module Company
      # 英国 Companies House 公开登记册收集器（HTML 页面，免 API Key、免登录）：
      # * 按公司名搜索公开公司列表，按公司名词元过滤后取前两家匹配公司；
      # * 读取每家公司的公开 officers 页面，解析董事/秘书姓名、角色、任命日期、国籍、职业与居住地；
      # * 遇到验证码、Cloudflare、403/429 或 999 时降级为 GATED_MANUAL，不绕过访问控制。
      class UkCompaniesHouse < Base
        BASE_URL = "https://find-and-update.company-information.service.gov.uk"
        MAX_COMPANIES = 2
        MAX_OFFICERS = 20

        def initialize
          super(
            name: "company_uk_companies_house", category: "company", inputs: [:org],
            source: "companies_house_public", platform: "companies_house",
            description_en: "UK Companies House public register: matching companies and their public officers (directors/secretaries) with roles and appointment dates",
            description_zh: "英国 Companies House 公开登记册：匹配公司及其公开董事/秘书（角色、任命日期、国籍与职业）"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company registry companies_house]
          encoded = URI.encode_www_form_component(org)
          search_url = "#{BASE_URL}/search/companies?q=#{encoded}"
          dorks = [Dorks.raw("companies_house", "UK Companies House search", search_url)]
          response = env.http.get(search_url, headers: Support::HTML_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => search_url)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Attention Required", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "UK Companies House manual search", url: search_url,
              reason: reason, dorks: dorks, evidence: { "company" => org, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end
          if [404, 410].include?(status)
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_record", title: "UK Companies House register",
              confidence: 0.0, evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: tags
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(build_result(
              target, status: "ERROR", kind: "company_record", title: "UK Companies House request failed",
              confidence: 0.0, evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: tags
            ))
            return
          end

          target_tokens = Services::Company.company_tokens(org)
          candidates = parse_company_results(response.body).select do |entry|
            Services::Company.company_match?(entry["name"], [org])
          end.sort_by do |entry|
            tokens = Services::Company.company_tokens(entry["name"])
            [tokens == target_tokens ? 0 : 1, (tokens.length - target_tokens.length).abs, entry["name"].length]
          end.first(MAX_COMPANIES)
          if candidates.empty?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_record", title: "UK Companies House register",
              confidence: 0.0,
              evidence: { "company" => org, "note" => "No UK company name matched the supplied organisation name." },
              raw_meta: meta, tags: tags
            ))
            return
          end

          candidates.each do |company|
            profile_url = "#{BASE_URL}/company/#{company['company_number']}"
            officers_url = "#{profile_url}/officers"
            emit.call(build_result(
              target, status: "FOUND", kind: "company_record", title: company["name"], url: search_url,
              profile_url: profile_url, confidence: 0.85,
              slug: "companies_house:#{company['company_number']}",
              evidence: company.merge(
                "company" => org, "source" => "UK Companies House public register",
                "note" => "Public UK company registration; officers are listed on the public register."
              ),
              dorks: dorks, raw_meta: meta, tags: tags
            ))

            officers = fetch_officers(env, target, org, officers_url, profile_url, meta, dorks, emit)
            next if officers.nil?

            officers.first(MAX_OFFICERS).each do |officer|
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: officer["name"], url: officers_url,
                profile_url: officer["appointments_url"].to_s.empty? ? officers_url : officer["appointments_url"],
                confidence: 0.85, slug: "companies_house:officer:#{company['company_number']}:#{Services::Company.slug(officer['name'])}",
                evidence: officer.merge(
                  "company" => company["name"], "company_number" => company["company_number"],
                  "role" => officer["role"] || "officer",
                  "source" => "UK Companies House public register",
                  "note" => "Public company officer (director/secretary) on the UK register; officers are leadership roles rather than a complete staff list."
                ).compact,
                raw_meta: meta, tags: %w[company registry companies_house employee]
              ))
            end
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_record", title: "UK Companies House blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company registry]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_record", title: "UK Companies House request failed",
                                 probe_performed: true, tags: %w[company registry]))
        end

        private

        # 读取并解析某家公司的 officers 页面；返回 nil 表示页面不可用（已按情况输出 GATED_MANUAL）。
        def fetch_officers(env, target, org, officers_url, profile_url, search_meta, dorks, emit)
          response = env.http.get(officers_url, headers: Support::HTML_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => officers_url, "profile_url" => profile_url)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Attention Required", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "UK Companies House officers manual review", url: officers_url, profile_url: officers_url,
              reason: reason, dorks: dorks + [Dorks.raw("companies_house", "Officers page", officers_url)],
              evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: %w[company registry companies_house]
            ))
            return nil
          end
          return nil unless status.between?(200, 299)

          parse_officers(response.body)
        rescue ScopeError, HttpError
          nil
        end

        # 解析公司搜索结果列表中的公司名、公司编号、注册日期与地址。
        def parse_company_results(html)
          html.to_s.scan(%r{<li[^>]*class=["'][^"']*type-company[^"']*["'][^>]*>(.*?)</li>}im).flatten.filter_map do |block|
            href = block[%r{href=["'](/company/[^"']+)["']}i, 1]
            next unless href

            number = href[%r{/company/([^/?#]+)}, 1].to_s.strip
            name = Services::Company.strip_html(block[%r{<a\b[^>]*href=["']/company/[^"']+["'][^>]*>(.*?)</a>}im, 1].to_s)
            next if number.empty? || name.empty?

            paragraphs = block.scan(%r{<p([^>]*)>(.*?)</p>}im).map do |attrs, body|
              { "meta" => attrs.to_s.include?("crumbtrail"), "text" => Services::Company.strip_html(body) }
            end
            meta_text = paragraphs.select { |entry| entry["meta"] }.map { |entry| entry["text"] }.join(" · ")
            incorporated = meta_text[/Incorporated on\s+([^·]+)/, 1].to_s.strip
            address = paragraphs.reject { |entry| entry["meta"] }.map { |entry| entry["text"] }.find { |text| !text.empty? }.to_s
            {
              "company_number" => number,
              "name" => name,
              "profile_url" => "#{BASE_URL}/company/#{number}",
              "incorporated_on" => incorporated.empty? ? nil : incorporated,
              "address" => address.empty? ? nil : address
            }.compact
          end
        end

        # 解析公开 officers 页面：按 officer-name-N 索引提取姓名、角色、任命/辞任日期、国籍、职业与居住地。
        def parse_officers(html)
          source = html.to_s
          indexes = source.scan(/id=["']officer-name-(\d+)["']/).flatten.uniq
          indexes.filter_map do |index|
            name_block = source[%r{id=["']officer-name-#{index}["'][^>]*>(.*?)</h2>}im, 1].to_s
            name = Services::Company.strip_html(name_block)
            next if name.empty?

            appointments = name_block[%r{href=["']([^"']+/appointments)["']}i, 1]
            appointments_url = begin
              appointments ? URI.join("#{BASE_URL}/", CGI.unescapeHTML(appointments)).to_s : nil
            rescue URI::InvalidURIError, ArgumentError
              nil
            end
            role = Services::Company.strip_html(source[%r{id=["']officer-role-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            appointed = Services::Company.strip_html(source[%r{id=["']officer-appointed-on-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            resigned = Services::Company.strip_html(source[%r{id=["']officer-resigned-on-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            nationality = Services::Company.strip_html(source[%r{id=["']officer-nationality-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            occupation = Services::Company.strip_html(source[%r{id=["']officer-occupation-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            residence = Services::Company.strip_html(source[%r{id=["']officer-country-of-residence-#{index}["'][^>]*>(.*?)</dd>}im, 1].to_s)
            {
              "name" => name,
              "role" => role.empty? ? nil : role,
              "appointed_on" => appointed.empty? ? nil : appointed,
              "resigned_on" => resigned.empty? ? nil : resigned,
              "nationality" => nationality.empty? ? nil : nationality,
              "occupation" => occupation.empty? ? nil : occupation,
              "residence" => residence.empty? ? nil : residence,
              "appointments_url" => appointments_url
            }.compact
          end
        end
      end
    end
  end
end
