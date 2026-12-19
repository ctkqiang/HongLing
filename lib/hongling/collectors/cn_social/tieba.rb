# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 百度贴吧处理器。公开的用户主页入口是 /home/main?un={用户名}，
      # 未登录请求经常直接触发“百度安全验证”。只有拿到包含用户资料的页面或重定向到带数字 id 的主页才判定 FOUND。
      class Tieba < Platform
        HOME_URL_PATTERN = %r{tieba\.baidu\.com/home/main\?un=([^&#]+)}i
        NOT_FOUND_MARKERS = ["用户不存在", "该用户不存在", "贴吧用户不存在", "该用户还没有在贴吧安家", "抱歉，您访问的用户不存在"].freeze
        GATE_MARKERS = ["百度安全验证", "安全验证", "请输入验证码", "wappass.baidu.com/static/captcha"].freeze
        PROFILE_MARKERS = ["user_name", "userinfo", "user_info", "贴吧用户", "tb.1."].freeze

        def initialize
          super(
            key: "tieba",
            display: "Baidu Tieba 百度贴吧",
            strategy: "public web probe with Baidu captcha gating",
            handle_note: "Tieba username",
            description_en: "Baidu Tieba user home probe; Baidu security verification becomes GATED_MANUAL",
            description_zh: "百度贴吧用户主页探测；遇到百度安全验证时输出 GATED_MANUAL"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          handle = if (match = text.match(HOME_URL_PATTERN))
                     URI.decode_www_form_component(match[1])
                   else
                     text
                   end
          {
            handle: handle,
            profile_url: "https://tieba.baidu.com/home/main?un=#{encode(handle)}",
            search_url: "https://tieba.baidu.com/f/search/res?ie=utf-8&qw=#{encode(handle)}"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://tieba.baidu.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_handle" => ref[:handle])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s
          gate = Services::GateDetector.reason(response, extra_markers: GATE_MARKERS)

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end
          if gate || final_url.include?("wappass.baidu.com") || final_url.include?("verify")
            return gated_manual(
              target, reason: "baidu_captcha_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "note" => "Baidu security verification intercepted the anonymous request" }.compact,
              raw_meta: meta
            )
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          if status.between?(200, 299) && (final_url.match?(/[?&]id=/) || PROFILE_MARKERS.any? { |marker| body.include?(marker) })
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => html_title(body), "resolved_user_id" => final_url[/[?&]id=([^&]+)/, 1] },
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "tieba_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "note" => "response did not contain a definitive Tieba profile or not-found signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          extra = [
            Dorks.web("baidu", %(site:tieba.baidu.com/home/main "#{ref[:handle]}")),
            Dorks.web("baidu", %(site:tieba.baidu.com "#{ref[:handle]}"))
          ]
          [Dorks.raw("tieba_search", "百度贴吧搜索", ref[:search_url])] + web_dorks(ref[:handle], site: "tieba.baidu.com", extra: extra)
        end
      end
    end
  end
end
