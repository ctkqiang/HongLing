# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module PublicCode
      # 机构种子（--org）的公开档案收集器：查询 GitHub 组织接口 /orgs/{org}。
      # 命中后生成 org_profile 结果，图谱中会形成 Org -> Profile 的 HAS_PROFILE 边，
      # 并把博客、社交账号等字段交给关联分析器继续连线。
      class GithubOrg < Base
        def initialize
          super(
            name: "github_org", category: "public_code", inputs: [:org], source: "github_api", platform: "github",
            description_en: "GitHub organisation public profile via /orgs/{org}",
            description_zh: "通过 GitHub /orgs/{org} 公开接口查询机构档案"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s
          encoded = URI.encode_www_form_component(org)
          api_url = "https://api.github.com/orgs/#{encoded}"
          profile_url = "https://github.com/#{encoded}"
          headers = { "Accept" => "application/vnd.github+json", "X-GitHub-Api-Version" => "2022-11-28" }
          env_name = env.config.enrichment["github_token_env"].to_s
          token = env.secret(env_name)
          headers["Authorization"] = "Bearer #{token}" if token
          tags = %w[code github org_profile]

          response = env.http.get(api_url, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => profile_url)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "org_profile", title: "GitHub organisation manual check", url: profile_url,
                                          profile_url: profile_url, reason: "github_rate_limited",
                                          dorks: [Dorks.raw("github_org", "GitHub Organisation", profile_url), Dorks.web("google", %(site:github.com "#{org}"))],
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "org_profile", title: "GitHub organisation", confidence: 0.0, slug: "org",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "org_profile", title: "GitHub organisation", confidence: 0.0, slug: "org",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end

          document = JSON.parse(response.body)
          login = document["login"].to_s
          html_url = document["html_url"].to_s.empty? ? "https://github.com/#{login}" : document["html_url"].to_s
          emit.call(build_result(
            target, status: "FOUND", kind: "org_profile", title: login, url: api_url, profile_url: html_url, confidence: 0.95,
            slug: "org",
            evidence: {
              "login" => login, "name" => document["name"], "description" => document["description"],
              "blog" => document["blog"], "location" => document["location"], "email" => document["email"],
              "twitter_username" => document["twitter_username"], "public_repos" => document["public_repos"],
              "followers" => document["followers"], "created_at" => document["created_at"], "updated_at" => document["updated_at"]
            }.compact, raw_meta: meta, tags: tags
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "org_profile", title: "GitHub organisation parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "org_profile", title: "GitHub organisation blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "org_profile", title: "GitHub organisation request failed", probe_performed: true))
        end
      end
    end
  end
end
