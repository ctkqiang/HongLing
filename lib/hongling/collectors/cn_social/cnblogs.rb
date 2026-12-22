# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 博客园（CNBlogs）处理器。公开博客主页探测；页面标题/资料特征命中且无门禁时为 FOUND，
      # 404 或页面不存在标记为 NOT_FOUND，验证码/Cloudflare/403/429 降级为 GATED_MANUAL。
      class Cnblogs < Platform
        BLOG_URL_PATTERN = %r{cnblogs\.com/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "cnblogs", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          login = if (match = text.match(BLOG_URL_PATTERN))
                    URI.decode_www_form_component(match[1])
                  elsif text.start_with?("cnblogs:")
                    text.split(":", 2).last
                  else
                    text
                  end
          vars = vars_for(login)
          {
            login: login,
            handle: login,
            profile_url: url("profile", vars),
            search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.cnblogs.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_handle" => ref[:login])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s
          title = html_title(body)

          if status == 404 || status == 410 || markers("not_found").any? { |marker| body.include?(marker) || title.to_s.include?(marker) }
            return not_found_result(
              target, url: ref[:profile_url],
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title }.compact, raw_meta: meta
            )
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || status == 403 || status == 429
            return gated_manual(
              target, reason: "cnblogs_gate", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "note" => "CNBlogs returned a verification or access gate for the anonymous request" }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && markers("profile").any? { |marker| title.to_s.include?(marker) || body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: final_url.empty? ? ref[:profile_url] : final_url, confidence: 0.82,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title, "normalized_handle" => ref[:login] },
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "cnblogs_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title, "note" => "anonymous response did not contain a definitive CNBlogs profile signal" }.compact,
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:login], "search_url" => ref[:search_url], "profile_url" => ref[:profile_url], "dork_target" => "cnblogs.com"))
        end
      end
    end
  end
end
