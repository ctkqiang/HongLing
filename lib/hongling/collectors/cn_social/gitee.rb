# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # Gitee（码云）处理器。使用无需认证的公开 API v5：GET /api/v5/users/{用户名}。
      # 档案/API/搜索 URL 与 dork 模板全部来自 data/platforms.yaml。
      # 200 返回公开资料即 FOUND；404 为 NOT_FOUND；403/429 或配额提示为 GATED_MANUAL；5xx 为 ERROR。
      class Gitee < Platform
        USER_URL_PATTERN = %r{gitee\.com/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "gitee", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          login = if (match = text.match(USER_URL_PATTERN))
                    match[1]
                  else
                    text
                  end
          vars = vars_for(login)
          {
            login: login,
            handle: login,
            profile_url: url("profile", vars),
            api_url: url("api", vars),
            search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:api_url],
            headers: { "Accept" => "application/json", "User-Agent" => BROWSER_USER_AGENT },
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:api_url], "profile_url" => ref[:profile_url], "api_url" => ref[:api_url], "normalized_login" => ref[:login])
          dorks = build_dorks(ref)
          status = response.status.to_i

          if status.between?(200, 299)
            document = JSON.parse(response.body)
            login = document["login"].to_s
            html_url = document["html_url"].to_s
            html_url = url("profile", vars_for(login)) if html_url.empty? && !login.empty?
            if !login.empty? && login.casecmp(ref[:login]).zero?
              return found_result(
                target, profile_url: html_url, url: ref[:api_url], confidence: 0.95,
                evidence: {
                  "http_status" => status, "login" => login, "name" => document["name"], "bio" => document["bio"],
                  "company" => document["company"], "location" => document["location"], "public_repos" => document["public_repos"],
                  "followers" => document["followers"], "following" => document["following"],
                  "created_at" => document["created_at"], "avatar_url" => document["avatar_url"]
                }.compact, raw_meta: meta
              )
            end
            return not_found_result(target, url: ref[:api_url], evidence: { "http_status" => status, "note" => "API returned a different login" }, raw_meta: meta)
          end

          return not_found_result(target, url: ref[:api_url], evidence: { "http_status" => status }, raw_meta: meta) if status == 404
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gated_manual(
            target, reason: status == 429 || status == 403 ? "gitee_api_rate_limited" : "gitee_api_refused",
            url: ref[:profile_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "note" => "Gitee API refused the anonymous request" }, raw_meta: meta
          )
        rescue JSON::ParserError
          error_from_response(target, response, meta: meta, message: "invalid JSON from Gitee API") if response
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:login], "search_url" => ref[:search_url], "profile_url" => ref[:profile_url], "dork_target" => "gitee.com"))
        end
      end
    end
  end
end
