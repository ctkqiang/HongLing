# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # V2EX 处理器。使用无需认证的公开会员 API：GET /api/members/show.json?username=...
      # 档案/API/搜索 URL、不存在标记与 dork 模板均来自 data/platforms.yaml。
      # 200 返回 status=found 且用户名匹配为 FOUND；404 为 NOT_FOUND；403/429 配额受限降级为 GATED_MANUAL；5xx 为 ERROR。
      class V2ex < Platform
        MEMBER_URL_PATTERN = %r{v2ex\.com/(?:member|u)/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "v2ex", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          login = if (match = text.match(MEMBER_URL_PATTERN))
                    URI.decode_www_form_component(match[1])
                  elsif text.start_with?("v2ex:")
                    text.split(":", 2).last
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
            headers: browser_headers("Accept" => "application/json", "Referer" => "https://www.v2ex.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:api_url], "profile_url" => ref[:profile_url], "api_url" => ref[:api_url], "normalized_login" => ref[:login])
          dorks = build_dorks(ref)
          status = response.status.to_i

          if status == 404 || status == 410
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "login" => ref[:login] }, raw_meta: meta)
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

          if status == 403 || status == 429
            return gated_manual(
              target, reason: "v2ex_api_rate_limited", url: ref[:profile_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "login" => ref[:login], "note" => "V2EX public API refused or rate-limited the anonymous request" },
              raw_meta: meta
            )
          end

          unless status.between?(200, 299)
            return gated_manual(
              target, reason: "v2ex_api_refused", url: ref[:profile_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "note" => "V2EX public API returned an unexpected status" }, raw_meta: meta
            )
          end

          document = JSON.parse(response.body)
          login = document["username"].to_s
          if document["status"].to_s == "found" && !login.empty? && login.casecmp(ref[:login]).zero?
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:api_url], confidence: 0.92,
              evidence: {
                "http_status" => status, "login" => login, "member_id" => document["id"],
                "tagline" => document["tagline"], "bio" => document["bio"], "website" => document["website"],
                "location" => document["location"], "github" => document["github"], "twitter" => document["twitter"],
                "created_at" => document["created"], "avatar_url" => document["avatar_large"],
                "api_profile_url" => document["url"]
              }.compact, raw_meta: meta
            )
          end

          not_found_result(
            target, url: ref[:profile_url],
            evidence: { "http_status" => status, "login" => login, "note" => "V2EX API response did not confirm the requested member" },
            raw_meta: meta
          )
        rescue JSON::ParserError
          error_from_response(target, response, meta: meta, message: "invalid JSON from V2EX API") if response
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:login], "search_url" => ref[:search_url], "profile_url" => ref[:profile_url], "dork_target" => "v2ex.com"))
        end
      end
    end
  end
end
