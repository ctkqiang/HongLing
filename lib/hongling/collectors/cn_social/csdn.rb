# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # CSDN 处理器。公开博客主页形如 https://blog.csdn.net/{用户名}。
      # CSDN 对匿名请求频繁返回 521/JS 挑战或 WAF 拦截，本处理器只把明确的 200 资料页判为 FOUND，
      # 把 403/429/521/522 与 JS 反爬脚本判为 GATED_MANUAL，避免把风控误判成账号不存在。
      class Csdn < Platform
        NOT_FOUND_MARKERS = ["用户不存在", "该用户不存在", "页面不存在", "你访问的页面不存在", "抱歉，您访问的页面不存在"].freeze
        ANTIBOT_MARKERS = ["window.onload=setTimeout(\"lu(", "__jsl_clearance", "acw_sc__v2", "document.cookie", "captcha", "验证码"].freeze
        GATE_STATUSES = [403, 429, 521, 522, 523].freeze
        PROFILE_MARKERS = ["粉丝", "原创", "获赞", "关注", "用户名", "user_profile", "profile-edu"].freeze

        def initialize
          super(
            key: "csdn",
            display: "CSDN",
            strategy: "public web probe with anti-bot gating",
            handle_note: "CSDN username (blog.csdn.net slug)",
            description_en: "CSDN public blog profile probe; 521/JS anti-bot challenges become GATED_MANUAL",
            description_zh: "CSDN 公开博客主页探测；遇到 521/JS 反爬挑战时输出 GATED_MANUAL"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          handle = if (match = text.match(%r{blog\.csdn\.net/([^/?#]+)}i))
                     match[1]
                   else
                     text
                   end
          {
            handle: handle,
            profile_url: "https://blog.csdn.net/#{encode_path(handle)}",
            search_url: "https://so.csdn.net/so/search?q=#{encode(handle)}&t=blog"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.csdn.net/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_handle" => ref[:handle])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end

          if GATE_STATUSES.include?(status) || Services::GateDetector.reason(response, extra_markers: [], treat_forbidden: false) ||
             ANTIBOT_MARKERS.any? { |marker| body.include?(marker) }
            return gated_manual(
              target, reason: "csdn_antibot_challenge", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: {
                "http_status" => status, "final_url" => final_url,
                "note" => "CSDN returned an anti-bot challenge or WAF page to the anonymous request"
              }, raw_meta: meta
            )
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          if status.between?(200, 299) && PROFILE_MARKERS.any? { |marker| body.include?(marker) } &&
             (body.include?(ref[:handle]) || html_title(body).to_s.include?(ref[:handle]))
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.8,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => html_title(body), "normalized_handle" => ref[:handle] },
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "csdn_unexpected_page", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "note" => "anonymous response did not contain a definitive CSDN profile signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          extra = [
            Dorks.web("baidu", %(site:blog.csdn.net "#{ref[:handle]}")),
            Dorks.web("sogou", %(site:blog.csdn.net "#{ref[:handle]}"))
          ]
          [Dorks.raw("csdn_search", "CSDN 搜索", ref[:search_url])] + web_dorks(ref[:handle], site: "blog.csdn.net", extra: extra)
        end
      end
    end
  end
end
