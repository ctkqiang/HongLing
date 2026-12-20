# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 知乎处理器。档案/搜索 URL、登录墙与不存在标记、主页特征标记、dork 模板均来自 data/platforms.yaml。
      # 未登录访问通常返回 403、登录跳转或人机验证页；只有拿到完整公开主页 HTML 且没有登录要求时才判定 FOUND。
      class Zhihu < Platform
        PEOPLE_URL_PATTERN = %r{zhihu\.com/people/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "zhihu", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          token = if (match = text.match(PEOPLE_URL_PATTERN))
                    URI.decode_www_form_component(match[1])
                  elsif text.start_with?("zhihu:")
                    text.split(":", 2).last
                  else
                    text
                  end
          vars = vars_for(token)
          {
            token: token, handle: token, user_token: token,
            profile_url: url("profile", vars), search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.zhihu.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "user_token" => ref[:token])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s
          login_markers = markers("login")

          if status == 404 || (status.between?(200, 299) && markers("not_found").any? { |marker| body.include?(marker) })
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: login_markers)
          if gate || final_url.match?(%r{/(?:signin|unhuman|account/unhuman)}i) || login_markers.any? { |marker| body.include?(marker) }
            return gated_manual(
              target, reason: "zhihu_login_or_security_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: {
                "http_status" => status, "final_url" => final_url,
                "upstream_reason" => gate, "note" => "Zhihu requires login or human verification for anonymous profile requests"
              }.compact, raw_meta: meta
            )
          end

          if status.between?(200, 299) && markers("profile").any? { |marker| body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.8,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => html_title(body), "user_token" => ref[:token] },
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "zhihu_unexpected_page", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "note" => "anonymous response did not contain a definitive profile signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:token], "search_url" => ref[:search_url]))
        end
      end
    end
  end
end
