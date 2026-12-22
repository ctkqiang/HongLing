# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # SegmentFault 思否（中文开发者问答社区）处理器。公开用户主页探测；
      # 404/不存在为 NOT_FOUND，403/429/468 或风控页降级为 GATED_MANUAL，完整资料页判定为 FOUND。
      class Segmentfault < Platform
        USER_URL_PATTERN = %r{segmentfault\.com/u/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "segmentfault", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          slug = if (match = text.match(USER_URL_PATTERN))
                   URI.decode_www_form_component(match[1])
                 elsif text.start_with?("segmentfault:", "sf:")
                   text.split(":", 2).last
                 else
                   text
                 end
          vars = vars_for(slug)
          {
            slug: slug, handle: slug,
            profile_url: url("profile", vars),
            search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://segmentfault.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_slug" => ref[:slug])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || [403, 429, 468].include?(status)
            return gated_manual(
              target, reason: "segmentfault_antibot_gate", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "note" => "SegmentFault returned an anti-bot or verification gate" }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && markers("profile").any? { |marker| body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: final_url.empty? ? ref[:profile_url] : final_url, confidence: 0.78,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => html_title(body), "normalized_slug" => ref[:slug] }.compact,
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "segmentfault_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "note" => "anonymous response did not contain a definitive SegmentFault profile signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:slug], "search_url" => ref[:search_url], "profile_url" => ref[:profile_url], "dork_target" => "segmentfault.com/u"))
        end
      end
    end
  end
end
