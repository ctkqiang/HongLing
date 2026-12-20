# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # CSDN 处理器。公开博客主页形如 https://blog.csdn.net/{用户名}。
      # URL、搜索链接、反爬状态码、不存在/反爬/资料特征标记与 dork 模板全部来自 data/platforms.yaml。
      # CSDN 对匿名请求频繁返回 521/JS 挑战或 WAF 拦截，本处理器只把明确的 200 资料页判为 FOUND，
      # 把 403/429/521/522 与 JS 反爬脚本判为 GATED_MANUAL，避免把风控误判成账号不存在。
      class Csdn < Platform
        def initialize(definition = nil)
          super(key: "csdn", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          handle = if (match = text.match(%r{blog\.csdn\.net/([^/?#]+)}i))
                     match[1]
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
            headers: browser_headers("Referer" => "https://www.csdn.net/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_handle" => ref[:handle])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end

          if gate_statuses.include?(status) || Services::GateDetector.reason(response, extra_markers: [], treat_forbidden: false) ||
             markers("antibot").any? { |marker| body.include?(marker) }
            return gated_manual(
              target, reason: "csdn_antibot_challenge", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: {
                "http_status" => status, "final_url" => final_url,
                "note" => "CSDN returned an anti-bot challenge or WAF page to the anonymous request"
              }, raw_meta: meta
            )
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          if status.between?(200, 299) && markers("profile").any? { |marker| body.include?(marker) } &&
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

        def gate_statuses
          Array(setting("http", "gate_statuses", default: [403, 429, 521, 522, 523])).map(&:to_i)
        end

        def build_dorks(ref)
          target = "blog.csdn.net/#{ref[:handle]}"
          render_dorks(vars_for(ref[:handle], "search_url" => ref[:search_url], "dork_target" => target))
        end
      end
    end
  end
end
