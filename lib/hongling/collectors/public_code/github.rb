# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module PublicCode
      # GitHub 公开 REST API 收集器。对用户名目标依次查询：
      # 1. /users/{username}：公开档案字段（名称、公司、博客、所在地、社交账号、粉丝数等）；
      # 2. /users/{username}/repos：最近更新的公开仓库（按 max_repos 截断），每条仓库单独成为 Repo 结果。
      #
      # 若环境变量 GITHUB_TOKEN 存在则作为 Bearer Token 发送以提高匿名配额，但绝不写入证据或缓存元数据；
      # 未认证限流（403/429）时输出 GATED_MANUAL，而不是误报为不存在。
      class Github < Base
        GATED_STATUSES = [401, 403, 429].freeze

        def initialize
          super(
            name: "github", category: "public_code", inputs: [:username], source: "github_api", platform: "github",
            description_en: "GitHub public profile and recently updated repositories via the REST API",
            description_zh: "通过 GitHub 公开 REST API 获取用户档案与最近更新的公开仓库"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          limit = [env.config.scan["max_repos"].to_i, 1].max
          headers = api_headers(env)
          profile_url = "https://github.com/#{URI.encode_www_form_component(username)}"
          user_api = "https://api.github.com/users/#{URI.encode_www_form_component(username)}"
          response = env.http.get(user_api, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => user_api, "profile_url" => profile_url)
          status = response.status.to_i

          if GATED_STATUSES.include?(status)
            limit_reset = response.headers["x-ratelimit-reset"]
            emit.call(gated_result(
              target, kind: "profile", title: "GitHub manual check", url: profile_url, profile_url: profile_url,
              reason: "github_rate_limited", dorks: github_dorks(username), raw_meta: meta,
              evidence: { "http_status" => status, "rate_limit_remaining" => response.headers["x-ratelimit-remaining"],
                          "rate_limit_reset" => limit_reset, "note" => "GitHub API refused the request or the anonymous quota was exhausted" },
              tags: %w[code github profile]
            ))
            return
          end
          if status == 404
            emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "GitHub", confidence: 0.0, slug: "profile",
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code github profile]))
            return
          end
          if status >= 500 || !status.between?(200, 299)
            emit.call(build_result(target, status: "ERROR", kind: "profile", title: "GitHub profile", confidence: 0.0, slug: "profile",
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code github profile]))
            return
          end

          user = begin
            JSON.parse(response.body)
          rescue JSON::ParserError => e
            emit.call(error_result(target, e, kind: "profile", title: "GitHub parse error", probe_performed: true))
            return
          end

          login = user["login"].to_s
          html_url = user["html_url"].to_s
          html_url = "https://github.com/#{login}" if html_url.empty? && !login.empty?
          evidence = {
            "login" => login, "name" => user["name"], "type" => user["type"], "company" => user["company"],
            "blog" => user["blog"], "location" => user["location"], "email" => user["email"],
            "hireable" => user["hireable"], "bio" => user["bio"], "twitter_username" => user["twitter_username"],
            "public_repos" => user["public_repos"], "public_gists" => user["public_gists"],
            "followers" => user["followers"], "following" => user["following"],
            "created_at" => user["created_at"], "updated_at" => user["updated_at"], "avatar_url" => user["avatar_url"]
          }.compact
          unless login.empty?
            posts = Services::RecentPosts.github(env.http, login, headers: headers)
            evidence["recent_posts"] = posts unless posts.empty?
          end
          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: login.empty? ? "GitHub" : login, url: user_api,
            profile_url: html_url, confidence: 0.97, slug: "profile",
            evidence: evidence, raw_meta: meta, tags: %w[code github profile]
          ))
          return if login.empty?

          fetch_repos(env, target, login, headers, limit, emit)
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "profile", title: "GitHub blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "profile", title: "GitHub request failed", probe_performed: true))
        end

        private

        def fetch_repos(env, target, login, headers, limit, emit)
          repos_api = "https://api.github.com/users/#{URI.encode_www_form_component(login)}/repos?per_page=#{limit}&sort=updated&type=owner"
          manual_url = "https://github.com/#{URI.encode_www_form_component(login)}?tab=repositories"
          response = env.http.get(repos_api, headers: headers, follow_redirects: true)
          meta = response.meta("probe_url" => repos_api, "profile_url" => manual_url)
          status = response.status.to_i
          if GATED_STATUSES.include?(status)
            emit.call(gated_result(target, kind: "repo", title: "GitHub repositories manual check", url: manual_url, profile_url: manual_url,
                                   reason: "github_repos_rate_limited", dorks: [Dorks.raw("github_repos", "GitHub Repositories", manual_url)],
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code github repo]))
            return
          end
          if status >= 500 || !status.between?(200, 299)
            emit.call(build_result(target, status: "ERROR", kind: "repo", title: "GitHub repositories", confidence: 0.0, slug: "repos",
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code github repo]))
            return
          end

          repos = JSON.parse(response.body)
          repos = [] unless repos.is_a?(Array)
          if repos.empty?
            emit.call(build_result(target, status: "NOT_FOUND", kind: "repo", title: "GitHub repositories", confidence: 0.0, slug: "repos",
                                   evidence: { "note" => "user has no public repositories" }, raw_meta: meta, tags: %w[code github repo]))
            return
          end

          repos.first(limit).each do |repo|
            full_name = repo["full_name"].to_s
            url = repo["html_url"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "repo", title: full_name.empty? ? repo["name"].to_s : full_name, url: url,
              profile_url: url, confidence: 0.9, slug: "repo:#{full_name.downcase}",
              evidence: {
                "name" => repo["name"], "full_name" => full_name, "description" => repo["description"],
                "language" => repo["language"], "stargazers_count" => repo["stargazers_count"],
                "forks_count" => repo["forks_count"], "fork" => repo["fork"], "archived" => repo["archived"],
                "homepage" => repo["homepage"], "topics" => repo["topics"], "updated_at" => repo["updated_at"],
                "pushed_at" => repo["pushed_at"], "html_url" => url, "owner" => login
              }.compact, raw_meta: meta, tags: %w[code github repo]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "repo", title: "GitHub repositories parse error", probe_performed: true))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "repo", title: "GitHub repositories request failed", probe_performed: true))
        end

        def api_headers(env)
          headers = {
            "Accept" => "application/vnd.github+json",
            "X-GitHub-Api-Version" => "2022-11-28"
          }
          env_name = env.config.enrichment["github_token_env"].to_s
          token = env.secret(env_name)
          headers["Authorization"] = "Bearer #{token}" if token
          headers
        end

        def github_dorks(username)
          encoded = URI.encode_www_form_component(username)
          [
            Dorks.raw("github_profile", "GitHub Profile", "https://github.com/#{encoded}"),
            Dorks.web("google", %(site:github.com "#{username}")),
            Dorks.web("bing", %(site:github.com "#{username}"))
          ]
        end
      end
    end
  end
end
