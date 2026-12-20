# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 小红书处理器。URL、搜索链接、门禁/不存在标记与 dork 均来自 data/platforms.yaml。
      # * 识别 24 位十六进制用户 ID（支持 xhs: 前缀或完整档案 URL），映射到公开档案链接；
      # * 普通昵称生成搜索链接与搜索引擎 dork；
      # * 只做一次匿名公开探测，只有拿到明确的用户数据结构才判定 FOUND，否则统一 GATED_MANUAL。
      class Xiaohongshu < Platform
        PROFILE_URL_PATTERN = %r{xiaohongshu\.com/user/profile/([0-9a-f]{24})}i
        PREFIXED_ID_PATTERN = /\A(?:xhs|xiaohongshu)\s*[:：]\s*([0-9a-f]{24})\z/i
        HEX_ID_PATTERN = /\A[0-9a-f]{24}\z/i

        def initialize(definition = nil)
          super(key: "xiaohongshu", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(PROFILE_URL_PATTERN))
                 match[1].downcase
               elsif (match = text.match(PREFIXED_ID_PATTERN))
                 match[1].downcase
               elsif text.match?(HEX_ID_PATTERN)
                 text.downcase
               end
          vars = vars_for(text, "user_id" => id.to_s)
          search_url = url("search", vars)
          profile_url = id ? url("profile", vars) : nil
          {
            id: id, handle: text, profile_url: profile_url, search_url: search_url,
            probe_url: profile_url || search_url, mode: id ? "user_id" : "keyword"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:probe_url],
            headers: browser_headers("Referer" => "https://www.xiaohongshu.com/"),
            follow_redirects: true
          )
          meta = response.meta(
            "probe_url" => ref[:probe_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url],
            "mapped_user_id" => ref[:id], "username_mode" => ref[:mode]
          )
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          manual_url = ref[:profile_url] || ref[:search_url]

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

          if ref[:id] && status.between?(200, 299) && body.include?(ref[:id]) &&
             (body.include?("userPageData") || body.include?("\"userInfo\"") || body.include?("userInfo"))
            nickname = body[/"nickname"\s*:\s*"([^"]+)"/, 1]
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.75,
              evidence: { "http_status" => status, "user_id" => ref[:id], "nickname" => nickname, "note" => "public profile page exposed user data without authentication" },
              raw_meta: meta
            )
          end

          upstream_reason = Services::GateDetector.reason(response, extra_markers: markers("gate")) || "anonymous_shell"
          gated_manual(
            target, reason: "xiaohongshu_login_or_antibot_wall", url: ref[:search_url], profile_url: manual_url,
            dorks: dorks, evidence: {
              "http_status" => status, "final_url" => response.final_url.to_s, "mapped_user_id" => ref[:id],
              "upstream_reason" => upstream_reason,
              "note" => "Xiaohongshu serves a login modal or JavaScript shell to anonymous clients; verify manually"
            }.compact, raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:id].to_s, "search_url" => ref[:search_url]))
        end
      end
    end
  end
end
