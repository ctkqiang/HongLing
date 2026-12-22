# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 喜马拉雅处理器。主播主页使用数字 UID；通过公开接口 /revision/user/basic?uid=... 查询资料。
      # 昵称无法直接映射到 UID，直接输出 GATED_MANUAL 与人工搜索链接；404/ret=400 不存在为 NOT_FOUND。
      class Ximalaya < Platform
        ANCHOR_URL_PATTERN = %r{ximalaya\.com/zhubo/(\d+)}i
        PREFIX_PATTERN = /\Aximalaya\s*[:：]\s*(\d+)\z/i
        UID_PATTERN = /\A\d{1,12}\z/

        def initialize(definition = nil)
          super(key: "ximalaya", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          uid = if (match = text.match(ANCHOR_URL_PATTERN))
                  match[1]
                elsif (match = text.match(PREFIX_PATTERN))
                  match[1]
                elsif text.match?(UID_PATTERN)
                  text
                end
          vars = vars_for(uid || text, "uid" => uid.to_s)
          search_url = url("search", vars)
          {
            uid: uid, handle: uid || text,
            profile_url: uid ? url("profile", vars) : nil,
            api_url: uid ? url("api", vars) : nil,
            search_url: search_url,
            mode: uid ? "uid" : "keyword"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:uid].nil?
            return gated_manual(
              target, reason: "ximalaya_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks,
              evidence: { "note" => "Ximalaya anchor profiles use numeric UIDs; use the manual search and dorks to confirm nickname ownership" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "ximalaya_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:api_url],
            headers: browser_headers("Accept" => "application/json", "Referer" => ref[:profile_url]),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:api_url], "profile_url" => ref[:profile_url], "api_url" => ref[:api_url], "mapped_uid" => ref[:uid])
          status = response.status.to_i

          if [404, 410].include?(status)
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "uid" => ref[:uid] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          if status == 403 || status == 429
            return gated_manual(
              target, reason: "ximalaya_api_rate_limited", url: ref[:profile_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "uid" => ref[:uid], "note" => "Ximalaya public API refused or rate-limited the anonymous request" },
              raw_meta: meta
            )
          end
          unless status.between?(200, 299)
            return gated_manual(
              target, reason: "ximalaya_api_refused", url: ref[:profile_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "uid" => ref[:uid], "note" => "Ximalaya public API returned an unexpected status" }, raw_meta: meta
            )
          end

          document = JSON.parse(response.body)
          ret = document["ret"].to_i
          message = document["msg"].to_s
          data = document["data"].is_a?(Hash) ? document["data"] : {}
          if ret == 200 && data["uid"].to_i == ref[:uid].to_i
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:api_url], confidence: 0.9,
              evidence: {
                "http_status" => status, "uid" => data["uid"], "nickname" => data["nickName"],
                "personal_signature" => data["personalSignature"], "is_vip" => data["isVip"],
                "avatar_url" => data["cover"]
              }.compact, raw_meta: meta
            )
          end
          if ret == 400 || message.include?("不存在")
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "uid" => ref[:uid], "api_message" => message }.compact, raw_meta: meta)
          end

          gated_manual(
            target, reason: "ximalaya_api_refused", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "uid" => ref[:uid], "api_ret" => ret, "api_message" => message, "note" => "Ximalaya API response did not contain a definitive profile signal" }.compact,
            raw_meta: meta
          )
        rescue JSON::ParserError
          error_from_response(target, response, meta: meta, message: "invalid JSON from Ximalaya API") if response
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "uid" => ref[:uid].to_s, "search_url" => ref[:search_url], "profile_url" => ref[:profile_url].to_s, "dork_target" => "ximalaya.com/zhubo"))
        end
      end
    end
  end
end
