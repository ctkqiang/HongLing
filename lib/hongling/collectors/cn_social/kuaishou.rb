# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 快手处理器。个人主页使用不透明用户 ID；昵称无法直接映射，直接输出 GATED_MANUAL 与搜索链接。
      # 带 ID 的公开主页若未返回结构化用户字段或处于登录/验证壳，则降级为 GATED_MANUAL。
      class Kuaishou < Platform
        PROFILE_URL_PATTERN = %r{kuaishou\.com/profile/([A-Za-z0-9_-]+)}i
        ID_PATTERN = /\A3x[A-Za-z0-9_-]{6,}\z/

        def initialize(definition = nil)
          super(key: "kuaishou", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(PROFILE_URL_PATTERN))
                 match[1]
               elsif text.start_with?("kuaishou:")
                 text.split(":", 2).last
               elsif text.match?(ID_PATTERN)
                 text
               end
          vars = vars_for(id || text, "user_id" => id.to_s)
          search_url = url("search", vars)
          {
            id: id, handle: id || text,
            profile_url: id ? url("profile", vars) : nil,
            search_url: search_url,
            mode: id ? "user_id" : "keyword"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:id].nil?
            return gated_manual(
              target, reason: "kuaishou_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks,
              evidence: { "note" => "Kuaishou profile URLs use opaque IDs; use the manual search and dorks to confirm nickname ownership" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "kuaishou_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.kuaishou.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_user_id" => ref[:id])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || status == 401 || status == 403 || status == 429
            return gated_manual(
              target, reason: "kuaishou_login_or_antibot_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "mapped_user_id" => ref[:id] }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && structured_profile?(body, ref)
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: {
                "http_status" => status, "mapped_user_id" => ref[:id],
                "nickname" => body[/"userName"\s*:\s*"([^"]+)"/, 1] || body[/"user_name"\s*:\s*"([^"]+)"/, 1],
                "page_title" => html_title(body)
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "kuaishou_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "mapped_user_id" => ref[:id], "note" => "Kuaishou profile page is rendered behind a login/verification shell" },
            raw_meta: meta
          )
        end

        private

        def structured_profile?(body, ref)
          return false unless body.include?(ref[:id])
          return false if markers("gate").any? { |marker| body.include?(marker) }

          markers("profile").any? { |marker| body.include?(marker) }
        end

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:id].to_s, "search_url" => ref[:search_url], "profile_url" => ref[:profile_url].to_s, "dork_target" => "kuaishou.com/profile"))
        end
      end
    end
  end
end
