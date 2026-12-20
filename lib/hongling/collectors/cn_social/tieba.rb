# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 百度贴吧处理器。主页/搜索 URL、安全验证与不存在标记、资料特征标记、dork 模板来自 data/platforms.yaml。
      # 未登录请求经常直接触发“百度安全验证”，此时输出 GATED_MANUAL 并附人工链接。
      class Tieba < Platform
        HOME_URL_PATTERN = %r{tieba\.baidu\.com/home/main\?un=([^&#]+)}i

        def initialize(definition = nil)
          super(key: "tieba", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          handle = if (match = text.match(HOME_URL_PATTERN))
                     URI.decode_www_form_component(match[1])
                   else
                     text
                   end
          vars = vars_for(handle)
          {
            handle: handle,
            profile_url: url("profile", vars),
            search_url: url("search", vars)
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
          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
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

          if status.between?(200, 299) && (final_url.match?(/[?&]id=/) || markers("profile").any? { |marker| body.include?(marker) })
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
          render_dorks(vars_for(ref[:handle], "search_url" => ref[:search_url]))
        end
      end
    end
  end
end
