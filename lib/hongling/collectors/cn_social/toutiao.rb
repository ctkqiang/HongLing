# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 今日头条处理器。用户主页使用 token 或数字 UID；昵称直接输出人工搜索链接。
      # 匿名主页通常是前端渲染壳，只有页面包含结构化用户字段时才判定 FOUND，否则降级 GATED_MANUAL。
      class Toutiao < Platform
        TOKEN_URL_PATTERN = %r{toutiao\.com/c/user/token/([A-Za-z0-9_-]+)}i
        UID_URL_PATTERN = %r{toutiao\.com/c/user/(\d+)}i
        TOKEN_VALUE_PATTERN = /\AMS4wLjABAAAA[A-Za-z0-9_-]+\z/
        PREFIX_PATTERN = /\Atoutiao\s*[:：]\s*([A-Za-z0-9_-]+)\z/i
        NUMERIC_UID_PATTERN = /\A\d{5,}\z/

        def initialize(definition = nil)
          super(key: "toutiao", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          token = nil
          uid = nil
          if (match = text.match(TOKEN_URL_PATTERN))
            token = match[1]
          elsif (match = text.match(UID_URL_PATTERN))
            uid = match[1]
          elsif (match = text.match(PREFIX_PATTERN))
            value = match[1]
            if value.match?(NUMERIC_UID_PATTERN)
              uid = value
            else
              token = value
            end
          elsif text.match?(TOKEN_VALUE_PATTERN)
            token = text
          elsif text.match?(NUMERIC_UID_PATTERN)
            uid = text
          end
          identifier = token || uid
          vars = vars_for(identifier || text, "user_id" => identifier.to_s, "user_token" => token.to_s, "uid" => uid.to_s)
          search_url = url("search", vars)
          profile_url = if token
                          url("profile", vars)
                        elsif uid
                          url("profile_uid", vars)
                        end
          {
            token: token, uid: uid, id: identifier, handle: text,
            profile_url: profile_url, search_url: search_url,
            mode: token ? "token" : (uid ? "uid" : "keyword")
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:id].nil?
            return gated_manual(
              target, reason: "toutiao_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks,
              evidence: { "note" => "Toutiao profiles require a token or numeric UID; use the manual search and dorks to confirm nickname ownership" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "toutiao_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.toutiao.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_user_id" => ref[:id], "username_mode" => ref[:mode])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || status == 401 || status == 403 || status == 429
            return gated_manual(
              target, reason: "toutiao_login_or_antibot_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "mapped_user_id" => ref[:id] }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && structured_profile?(body, ref)
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: {
                "http_status" => status, "mapped_user_id" => ref[:id],
                "screen_name" => body[/"screen_name"\s*:\s*"([^"]+)"/, 1] || body[/"user_name"\s*:\s*"([^"]+)"/, 1] || body[/"media_name"\s*:\s*"([^"]+)"/, 1],
                "page_title" => html_title(body)
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "toutiao_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "mapped_user_id" => ref[:id], "note" => "Toutiao profile page is rendered client-side without a definitive server signal" },
            raw_meta: meta
          )
        end

        private

        def structured_profile?(body, ref)
          return false unless body.include?(ref[:id])

          markers("profile").any? { |marker| body.include?(marker) }
        end

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:id].to_s, "user_token" => ref[:token].to_s, "search_url" => ref[:search_url], "profile_url" => ref[:profile_url].to_s, "dork_target" => "toutiao.com"))
        end
      end
    end
  end
end
