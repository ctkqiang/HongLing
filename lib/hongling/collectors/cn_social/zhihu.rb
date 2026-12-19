# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 知乎处理器。知乎个人主页使用 /people/{url_token}，未登录访问通常返回 403、
      # 登录跳转或人机验证页。只有在拿到完整的公开主页 HTML 且没有登录要求时才判定 FOUND；
      # 404 或平台明确的“页面不存在/用户不存在”文案判定 NOT_FOUND；其余统一 GATED_MANUAL。
      class Zhihu < Platform
        PEOPLE_URL_PATTERN = %r{zhihu\.com/people/([^/?#]+)}i
        NOT_FOUND_MARKERS = ["你似乎来到了没有知识存在的荒原", "该用户不存在", "用户不存在", "页面不存在", "404 Not Found"].freeze
        LOGIN_MARKERS = ["need_login", "请您登录", "请登录", "安全验证", "unhuman", "signin"].freeze
        PROFILE_MARKERS = ["js-initialData", "ProfileHeader", "zhihu.com/people/"].freeze

        def initialize
          super(
            key: "zhihu",
            display: "Zhihu 知乎",
            strategy: "public web probe with login-wall gating",
            handle_note: "url_token / profile slug",
            description_en: "Zhihu public profile probe; 403 or login/security walls become GATED_MANUAL",
            description_zh: "知乎公开主页探测；遇到 403 或登录/安全验证墙时输出 GATED_MANUAL"
          )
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
          {
            token: token,
            handle: token,
            user_token: token,
            profile_url: "https://www.zhihu.com/people/#{encode_path(token)}",
            search_url: "https://www.zhihu.com/search?type=people&q=#{encode(token)}"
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

          if status == 404 || (status.between?(200, 299) && NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) })
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: LOGIN_MARKERS)
          if gate || final_url.match?(%r{/(?:signin|unhuman|account/unhuman)}i) || LOGIN_MARKERS.any? { |marker| body.include?(marker) }
            return gated_manual(
              target, reason: "zhihu_login_or_security_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: {
                "http_status" => status, "final_url" => final_url,
                "upstream_reason" => gate, "note" => "Zhihu requires login or human verification for anonymous profile requests"
              }.compact, raw_meta: meta
            )
          end

          if status.between?(200, 299) && PROFILE_MARKERS.any? { |marker| body.include?(marker) }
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
          extra = [
            Dorks.web("baidu", %(site:zhihu.com/people "#{ref[:token]}")),
            Dorks.web("sogou", %(site:zhihu.com/people "#{ref[:token]}"))
          ]
          [Dorks.raw("zhihu_search", "知乎用户搜索", ref[:search_url])] + web_dorks(ref[:token], site: "zhihu.com", extra: extra)
        end
      end
    end
  end
end
