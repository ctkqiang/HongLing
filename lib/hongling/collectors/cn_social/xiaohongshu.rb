# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 小红书处理器。公开网页端几乎总是要求登录或触发风控，因此策略是：
      # * 识别 24 位十六进制用户 ID（支持 xhs: 前缀或完整档案 URL），映射到公开档案链接；
      # * 普通昵称生成搜索链接与百度、Bing、搜狗、Google dork；
      # * 只做一次匿名公开探测，只有拿到明确的用户数据结构才判定 FOUND，
      #   页面被登录墙、验证码或纯前端壳接管时统一输出 GATED_MANUAL。
      class Xiaohongshu < Platform
        PROFILE_URL_PATTERN = %r{xiaohongshu\.com/user/profile/([0-9a-f]{24})}i
        PREFixed_ID = /\A(?:xhs|xiaohongshu)\s*[:：]\s*([0-9a-f]{24})\z/i
        HEX_ID = /\A[0-9a-f]{24}\z/i
        NOT_FOUND_MARKERS = ["用户不存在", "该用户不存在", "user_not_found", "USER_NOT_FOUND", "笔记不存在"].freeze
        GATE_MARKERS = ["登录后查看", "请登录", "扫码登录", "安全验证", "验证码", "captcha", "login-container"].freeze

        def initialize
          super(
            key: "xiaohongshu",
            display: "Xiaohongshu 小红书",
            strategy: "public probe with login/anti-bot gating",
            handle_note: "nickname or 24-hex user ID",
            description_en: "Xiaohongshu user ID mapping and public search probe; gated pages become GATED_MANUAL with dorks",
            description_zh: "小红书用户 ID 映射与公开搜索探测；登录或反爬拦截时输出带 dork 的 GATED_MANUAL"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(PROFILE_URL_PATTERN))
                 match[1].downcase
               elsif (match = text.match(PREFixed_ID))
                 match[1].downcase
               elsif text.match?(HEX_ID)
                 text.downcase
               end
          search_url = "https://www.xiaohongshu.com/search_result?keyword=#{encode(text)}"
          {
            id: id,
            handle: text,
            profile_url: id ? "https://www.xiaohongshu.com/user/profile/#{id}" : nil,
            search_url: search_url,
            probe_url: id ? "https://www.xiaohongshu.com/user/profile/#{id}" : search_url,
            mode: id ? "user_id" : "keyword"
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

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          if server_error?(response)
            return error_from_response(target, response, meta: meta)
          end

          if ref[:id] && status.between?(200, 299) && body.include?(ref[:id]) &&
             (body.include?("userPageData") || body.include?("\"userInfo\"") || body.include?("userInfo"))
            nickname = body[/"nickname"\s*:\s*"([^"]+)"/, 1]
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.75,
              evidence: { "http_status" => status, "user_id" => ref[:id], "nickname" => nickname, "note" => "public profile page exposed user data without authentication" },
              raw_meta: meta
            )
          end

          upstream_reason = Services::GateDetector.reason(response, extra_markers: GATE_MARKERS) || "anonymous_shell"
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
          query = ref[:handle]
          extra = [Dorks.web("baidu", %(site:xiaohongshu.com "#{ref[:handle]}"))]
          extra << Dorks.web("sogou", %(site:xiaohongshu.com/user/profile/#{ref[:id]})) if ref[:id]
          [
            Dorks.raw("xiaohongshu_search", "小红书搜索", ref[:search_url])
          ] + web_dorks(query, site: "xiaohongshu.com", extra: extra)
        end
      end
    end
  end
end
