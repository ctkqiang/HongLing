# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module PublicCode
      # GitLab.com 公开 API 收集器。先按用户名精确匹配 /api/v4/users?username=...，
      # 命中后输出公开档案，再查询该用户的公开项目并逐条输出 Repo 结果。
      class Gitlab < Base
        def initialize
          super(
            name: "gitlab", category: "public_code", inputs: [:username], source: "gitlab_api", platform: "gitlab",
            description_en: "GitLab.com public profile and projects via the unauthenticated REST API",
            description_zh: "通过 GitLab.com 免认证 REST API 获取公开档案与公开项目"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          limit = [env.config.scan["max_repos"].to_i, 1].max
          api_url = "https://gitlab.com/api/v4/users?username=#{URI.encode_www_form_component(username)}"
          response = env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => "https://gitlab.com/#{URI.encode_www_form_component(username)}")
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gitlab_gated(target, "profile", "GitLab manual check", "https://gitlab.com/#{URI.encode_www_form_component(username)}",
                                          "gitlab_rate_limited", meta, { "http_status" => status }))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "profile", title: "GitLab profile", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code gitlab]))
          end

          users = JSON.parse(response.body)
          users = [] unless users.is_a?(Array)
          user = users.find { |item| item.is_a?(Hash) && item["username"].to_s.casecmp(username).zero? }
          if user.nil?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "GitLab", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status, "candidates" => users.length }, raw_meta: meta, tags: %w[code gitlab]))
          end

          login = user["username"].to_s
          web_url = user["web_url"].to_s.empty? ? "https://gitlab.com/#{login}" : user["web_url"].to_s
          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: login, url: api_url, profile_url: web_url, confidence: 0.93,
            slug: "profile",
            evidence: {
              "id" => user["id"], "username" => login, "name" => user["name"], "state" => user["state"],
              "locked" => user["locked"], "bot" => user["bot"], "public_email" => user["public_email"],
              "avatar_url" => user["avatar_url"], "web_url" => web_url
            }.compact, raw_meta: meta, tags: %w[code gitlab profile]
          ))
          fetch_projects(env, target, login, user["id"], limit, emit)
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "profile", title: "GitLab parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "profile", title: "GitLab blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "profile", title: "GitLab request failed", probe_performed: true))
        end

        private

        def fetch_projects(env, target, login, user_id, limit, emit)
          api_url = "https://gitlab.com/api/v4/users/#{user_id}/projects?per_page=#{limit}&order_by=last_activity_at"
          manual_url = "https://gitlab.com/#{URI.encode_www_form_component(login)}?tab=projects"
          response = env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => manual_url)
          status = response.status.to_i
          if [401, 403, 429, 451].include?(status)
            emit.call(gitlab_gated(target, "repo", "GitLab projects manual check", manual_url, "gitlab_projects_rate_limited", meta, { "http_status" => status }))
            return
          end
          if status >= 500 || !status.between?(200, 299)
            emit.call(build_result(target, status: "ERROR", kind: "repo", title: "GitLab projects", confidence: 0.0, slug: "repos",
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[code gitlab repo]))
            return
          end

          projects = JSON.parse(response.body)
          projects = [] unless projects.is_a?(Array)
          if projects.empty?
            emit.call(build_result(target, status: "NOT_FOUND", kind: "repo", title: "GitLab projects", confidence: 0.0, slug: "repos",
                                   evidence: { "note" => "user has no public projects" }, raw_meta: meta, tags: %w[code gitlab repo]))
            return
          end

          projects.first(limit).each do |project|
            name = project["name_with_namespace"].to_s.empty? ? project["name"].to_s : project["name_with_namespace"].to_s
            url = project["web_url"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "repo", title: name, url: url, profile_url: url, confidence: 0.88,
              slug: "repo:#{project['id']}", evidence: {
                "id" => project["id"], "name" => project["name"], "path_with_namespace" => project["path_with_namespace"],
                "description" => project["description"], "star_count" => project["star_count"],
                "forks_count" => project["forks_count"], "language" => project["language"],
                "visibility" => project["visibility"], "last_activity_at" => project["last_activity_at"],
                "default_branch" => project["default_branch"], "web_url" => url, "owner" => login
              }.compact, raw_meta: meta, tags: %w[code gitlab repo]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "repo", title: "GitLab projects parse error", probe_performed: true))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "repo", title: "GitLab projects request failed", probe_performed: true))
        end

        def gitlab_gated(target, kind, title, url, reason, meta, evidence)
          gated_result(
            target, kind: kind, title: title, url: url, profile_url: url, reason: reason,
            dorks: [Dorks.raw("gitlab", "GitLab", url), Dorks.web("google", %(site:gitlab.com "#{target[:value]}"))],
            evidence: evidence.merge("note" => "GitLab API refused or rate-limited the request"), raw_meta: meta, tags: %w[code gitlab]
          )
        end
      end
    end
  end
end
