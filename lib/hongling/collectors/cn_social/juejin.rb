# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 掘金处理器。档案/搜索 URL、门禁与不存在标记、资料特征标记、dork 模板来自 data/platforms.yaml。
      # 掘金个人主页使用不透明的用户 ID；昵称无法直接映射到主页，直接输出 GATED_MANUAL 与人工搜索链接。
      class Juejin < Platform
        USER_URL_PATTERN = %r{juejin\.cn/user/([A-Za-z0-9]+)}i
        HEX_ID = /\A[0-9a-f]{24}\z/i
        NUMERIC_ID = /\A\d{5,}\z/

        def initialize(definition = nil)
          super(key: "juejin", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(USER_URL_PATTERN))
                 match[1]
               elsif text.start_with?("juejin:")
                 text.split(":", 2).last
               elsif text.match?(HEX_ID) || text.match?(NUMERIC_ID)
                 text
               end
          vars = vars_for(text, "user_id" => id.to_s)
          search_url = url("search", vars)
          {
            id: id, handle: text,
            profile_url: id ? url("profile", vars) : nil,
            search_url: search_url, mode: id ? "user_id" : "nickname"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:id].nil?
            return gated_manual(
              target, reason: "juejin_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks, evidence: {
                "note" => "Juejin profile URLs use opaque IDs; use the manual search and dorks to confirm nickname ownership"
              }, raw_meta: { "probe_performed" => false, "gate_reason" => "juejin_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://juejin.cn/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_user_id" => ref[:id])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || status == 401 || status == 429
            return gated_manual(target, reason: "juejin_login_or_captcha_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
                                evidence: { "http_status" => status, "upstream_reason" => gate, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          if status.between?(200, 299) && body.include?(ref[:id]) && markers("profile").any? { |marker| body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: { "http_status" => status, "mapped_user_id" => ref[:id], "page_title" => html_title(body) }, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "juejin_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "mapped_user_id" => ref[:id], "note" => "profile page is rendered client-side without a definitive server signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:id].to_s, "search_url" => ref[:search_url]))
        end
      end
    end
  end
end
