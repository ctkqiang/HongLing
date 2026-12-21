# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # GitHub 公司组织收集器（免密钥公开接口，可选 GITHUB_TOKEN 仅提高匿名配额）：
      # * 用 /search/users?q=<公司名>+type:org 找到最匹配的公开组织；
      # * 读取 /orgs/{login} 的公开档案（名称、简介、官网、地点、公开仓库与粉丝数）；
      # * 读取 /orgs/{login}/public_members 的公开成员，作为工程师/维护者公开线索；
      # * 限流或门禁时降级为 GATED_MANUAL，不将限流误判为不存在。
      class GitHub < Base
        MAX_MEMBERS = 12

        def initialize
          super(
            name: "company_github", category: "company", inputs: [:org],
            source: "github_api", platform: "github",
            description_en: "GitHub organisation search by company name plus public organisation members (employee/engineer leads)",
            description_zh: "按公司名搜索 GitHub 组织并列出公开组织成员（工程师/员工公开线索）"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company github employees]
          dorks = Support.employee_dorks(org)
          encoded = URI.encode_www_form_component(org)
          search_url = "https://api.github.com/search/users?q=#{encoded}+type:org&per_page=5"
          headers = github_headers(env)
          response = env.http.get(search_url, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => search_url)
          status = response.status.to_i
          if (reason = gate_reason(response))
            emit.call(gated_result(
              target, kind: "manual", title: "GitHub organisation manual search",
              url: "https://github.com/search?q=#{encoded}&type=organizations",
              reason: reason, dorks: dorks, evidence: { "company" => org, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end
          if [404, 410].include?(status)
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_info", title: "GitHub organisation",
              confidence: 0.0, evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: tags
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(build_result(
              target, status: "ERROR", kind: "company_info", title: "GitHub organisation search failed",
              confidence: 0.0, evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: tags
            ))
            return
          end

          document = JSON.parse(response.body)
          items = Array(document["items"]).select { |item| item.is_a?(Hash) && item["type"].to_s == "Organization" && !item["login"].to_s.empty? }
          if items.empty?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_info", title: "GitHub organisation",
              confidence: 0.0,
              evidence: { "company" => org, "total_count" => document["total_count"].to_i, "note" => "No GitHub organisation matched this company name." },
              raw_meta: meta, tags: tags
            ))
            return
          end

          top = items.first
          login = top["login"].to_s
          html_url = top["html_url"].to_s.empty? ? "https://github.com/#{login}" : top["html_url"].to_s
          org_url = "https://api.github.com/orgs/#{URI.encode_www_form_component(login)}"
          org_response = env.http.get(org_url, headers: headers, follow_redirects: true)
          org_meta = org_response.meta("probe_url" => org_url, "profile_url" => html_url)
          org_doc = org_response.status.to_i.between?(200, 299) ? JSON.parse(org_response.body) : {}

          name = org_doc["name"].to_s.strip
          name = login if name.empty?
          members, members_meta, members_gate = fetch_members(env, login, headers)
          evidence = {
            "company" => org, "login" => login, "name" => org_doc["name"], "description" => org_doc["description"],
            "blog" => org_doc["blog"], "location" => org_doc["location"], "email" => org_doc["email"],
            "twitter_username" => org_doc["twitter_username"], "public_repos" => org_doc["public_repos"],
            "followers" => org_doc["followers"], "created_at" => org_doc["created_at"],
            "public_members_count" => members.length,
            "other_matches" => items.drop(1).map { |item| item["login"].to_s }.reject(&:empty?),
            "source" => "GitHub public organisation API"
          }.compact
          emit.call(build_result(
            target, status: "FOUND", kind: "company_info", title: name, url: org_url, profile_url: html_url,
            confidence: 0.85, slug: "github:org:#{login.downcase}", evidence: evidence, dorks: dorks,
            raw_meta: org_meta, tags: tags
          ))

          if members_gate
            emit.call(gated_result(
              target, kind: "manual", title: "GitHub organisation members manual check", url: html_url, profile_url: html_url,
              reason: members_gate, dorks: dorks,
              evidence: { "company" => name, "login" => login, "http_status" => members_meta && members_meta["http_status"] },
              raw_meta: members_meta || org_meta, tags: tags
            ))
            return
          end
          members.each do |member|
            member_login = member["login"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "employee_lead", title: member_login, url: members_url_for(login),
              profile_url: member["html_url"].to_s.empty? ? "https://github.com/#{member_login}" : member["html_url"].to_s,
              confidence: 0.65, slug: "github:member:#{member_login.downcase}",
              evidence: {
                "company" => name, "github_login" => member_login, "github_org" => login, "avatar_url" => member["avatar_url"],
                "source" => "GitHub public organisation members",
                "note" => "Public GitHub organisation member (opt-in); may be an engineer or maintainer, not a complete employee list."
              }.compact,
              raw_meta: members_meta || org_meta, tags: %w[company github employee]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "company_info", title: "GitHub organisation parse error", probe_performed: true, tags: %w[company github]))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_info", title: "GitHub organisation blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company github]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_info", title: "GitHub organisation request failed",
                                 probe_performed: true, tags: %w[company github]))
        end

        private

        def github_headers(env)
          headers = { "Accept" => "application/vnd.github+json", "X-GitHub-Api-Version" => "2022-11-28" }
          env_name = env.config.enrichment["github_token_env"].to_s
          token = env.secret(env_name)
          headers["Authorization"] = "Bearer #{token}" if token
          headers
        end

        def members_url_for(login)
          "https://api.github.com/orgs/#{URI.encode_www_form_component(login)}/public_members?per_page=#{MAX_MEMBERS}"
        end

        # 读取公开组织成员；返回 [成员数组, 响应元数据, 门禁原因]。
        def fetch_members(env, login, headers)
          url = members_url_for(login)
          response = env.http.get(url, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          reason = gate_reason(response)
          return [[], meta, reason] if reason
          return [[], meta, nil] unless response.status.to_i.between?(200, 299)

          members = JSON.parse(response.body)
          members = members.select { |member| member.is_a?(Hash) && !member["login"].to_s.empty? }.first(MAX_MEMBERS)
          [members, meta, nil]
        rescue JSON::ParserError
          [[], meta, nil]
        end

        def gate_reason(response)
          status = response.status.to_i
          return "github_rate_limited" if [403, 429].include?(status)

          Services::GateDetector.reason(response, extra_markers: ["API rate limit exceeded"])
        end
      end
    end
  end
end
