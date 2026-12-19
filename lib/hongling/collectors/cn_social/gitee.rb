# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # Gitee（码云）处理器。使用无需认证的公开 API v5：GET /api/v5/users/{用户名}。
      # 200 返回公开资料即 FOUND；404 为 NOT_FOUND；403/429 或配额提示为 GATED_MANUAL；5xx 为 ERROR。
      class Gitee < Platform
        USER_URL_PATTERN = %r{gitee\.com/([^/?#]+)}i

        def initialize
          super(
            key: "gitee",
            display: "Gitee 码云",
            strategy: "public JSON API",
            handle_note: "Gitee username",
            description_en: "Gitee public API v5 profile lookup with rate-limit gating",
            description_zh: "Gitee 公开 API v5 用户资料查询，配额受限时降级为人工核验"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          login = if (match = text.match(USER_URL_PATTERN))
                    match[1]
                  else
                    text
                  end
          {
            login: login,
            handle: login,
            profile_url: "https://gitee.com/#{encode_path(login)}",
            api_url: "https://gitee.com/api/v5/users/#{encode_path(login)}"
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
            html_url = "https://gitee.com/#{login}" if html_url.empty? && !login.empty?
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
          extra = [Dorks.web("baidu", %(site:gitee.com "#{ref[:login]}"))]
          [
            Dorks.raw("gitee_search", "Gitee 搜索", "https://search.gitee.com/?q=#{encode(ref[:login])}&type=user")
          ] + web_dorks(ref[:login], site: "gitee.com", extra: extra)
        end
      end
    end
  end
end
