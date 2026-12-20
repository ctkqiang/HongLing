# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module PublicCode
      # Gitee 公开仓库收集器（public_code 阶段）。用户档案本身由 cn_social 的 Gitee 处理器负责，
      # 这里复用同一个公开 API 端点（命中 HTTP 缓存时不会重复请求）并继续拉取公开仓库列表，
      # 使 public_code 分类同样覆盖 Gitee 生态而不产生重复的 Profile 节点。
      class GiteeRepos < Base
        def initialize
          super(
            name: "gitee_repos", category: "public_code", inputs: [:username], source: "gitee_api", platform: "gitee",
            description_en: "Gitee public repositories for a username (the profile itself is handled by the Gitee platform handler)",
            description_zh: "查询 Gitee 用户名下的公开仓库（用户档案由 Gitee 平台处理器负责）"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          limit = [env.config.scan["max_repos"].to_i, 1].max
          encoded = URI.encode_www_form_component(username)
          user_api = "https://gitee.com/api/v5/users/#{encoded}"
          manual_url = "https://gitee.com/#{encoded}"
          headers = { "Accept" => "application/json" }

          user_response = env.http.get(user_api, headers: headers, follow_redirects: true)
          user_meta = user_response.meta("probe_url" => user_api, "profile_url" => manual_url)
          status = user_response.status.to_i
          return emit.call(gitee_gated(target, manual_url, "gitee_repos_rate_limited", user_meta, status)) if [401, 403, 429, 451].include?(status)
          if status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "repo", title: "Gitee repositories", confidence: 0.0, slug: "repos",
                                          evidence: { "http_status" => status, "note" => "Gitee user not found" }, raw_meta: user_meta, tags: %w[code gitee repo]))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "repo", title: "Gitee repositories", confidence: 0.0, slug: "repos",
                                          evidence: { "http_status" => status }, raw_meta: user_meta, tags: %w[code gitee repo]))
          end

          user = JSON.parse(user_response.body)
          login = user["login"].to_s
          login = username if login.empty?

          repos_api = "https://gitee.com/api/v5/users/#{URI.encode_www_form_component(login)}/repos?type=all&sort=updated&per_page=#{limit}&page=1"
          response = env.http.get(repos_api, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => repos_api, "profile_url" => "https://gitee.com/#{URI.encode_www_form_component(login)}")
          repo_status = response.status.to_i
          return emit.call(gitee_gated(target, "https://gitee.com/#{URI.encode_www_form_component(login)}", "gitee_repos_rate_limited", meta, repo_status)) if [401, 403, 429, 451].include?(repo_status)
          if repo_status >= 500 || !repo_status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "repo", title: "Gitee repositories", confidence: 0.0, slug: "repos",
                                          evidence: { "http_status" => repo_status }, raw_meta: meta, tags: %w[code gitee repo]))
          end

          repos = JSON.parse(response.body)
          repos = [] unless repos.is_a?(Array)
          if repos.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "repo", title: "Gitee repositories", confidence: 0.0, slug: "repos",
                                          evidence: { "note" => "user has no public repositories" }, raw_meta: meta, tags: %w[code gitee repo]))
          end

          repos.first(limit).each do |repo|
            full_name = repo["full_name"].to_s.empty? ? repo["human_name"].to_s : repo["full_name"].to_s
            url = repo["html_url"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "repo", title: full_name, url: url, profile_url: url, confidence: 0.88,
              slug: "repo:#{full_name.downcase}", evidence: {
                "full_name" => full_name, "human_name" => repo["human_name"], "name" => repo["name"],
                "description" => repo["description"], "language" => repo["language"], "stargazers_count" => repo["stargazers_count"],
                "forks_count" => repo["forks_count"], "homepage" => repo["homepage"], "updated_at" => repo["updated_at"],
                "html_url" => url, "owner" => login
              }.compact, raw_meta: meta, tags: %w[code gitee repo]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "repo", title: "Gitee repositories parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "repo", title: "Gitee blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "repo", title: "Gitee repositories request failed", probe_performed: true))
        end

        private

        def gitee_gated(target, url, reason, meta, status)
          gated_result(
            target, kind: "repo", title: "Gitee repositories manual check", url: url, profile_url: url, reason: reason,
            dorks: [Dorks.raw("gitee_repos", "Gitee Repositories", url), Dorks.web("baidu", %(site:gitee.com "#{target[:value]}"))],
            evidence: { "http_status" => status, "note" => "Gitee API refused or rate-limited the request" }, raw_meta: meta,
            tags: %w[code gitee repo]
          )
        end
      end
    end
  end
end
