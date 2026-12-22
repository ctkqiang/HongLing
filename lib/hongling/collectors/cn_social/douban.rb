# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 豆瓣（Douban）处理器。公开个人主页探测；404/“页面不存在”为 NOT_FOUND，
      # 403/418/429 或安全拦截页降级为 GATED_MANUAL，完整公开主页判定为 FOUND。
      class Douban < Platform
        PEOPLE_URL_PATTERN = %r{douban\.com/people/([^/?#]+)}i

        def initialize(definition = nil)
          super(key: "douban", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          account = if (match = text.match(PEOPLE_URL_PATTERN))
                      URI.decode_www_form_component(match[1])
                    elsif text.start_with?("douban:")
                      text.split(":", 2).last
                    else
                      text
                    end
          vars = vars_for(account)
          {
            account: account,
            handle: account,
            profile_url: url("profile", vars),
            search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.douban.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "normalized_account" => ref[:account])
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s
          title = html_title(body)

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) || title.to_s.include?(marker) }
            return not_found_result(
              target, url: ref[:profile_url],
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title }.compact, raw_meta: meta
            )
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || [403, 418, 429].include?(status) || final_url.match?(/accounts\.douban\.com|sec\.douban\.com/i)
            reason = status == 418 || status == 429 ? "douban_rate_limited" : "douban_gate"
            return gated_manual(
              target, reason: reason, url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "note" => "Douban blocked or rate-limited the anonymous profile request" }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && markers("profile").any? { |marker| body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: final_url.empty? ? ref[:profile_url] : final_url, confidence: 0.78,
              evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title, "normalized_account" => ref[:account] }.compact,
              raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "douban_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "page_title" => title, "note" => "anonymous response did not contain a definitive Douban profile signal" }.compact,
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:account], "search_url" => ref[:search_url], "profile_url" => ref[:profile_url], "dork_target" => "douban.com/people"))
        end
      end
    end
  end
end
