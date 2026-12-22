# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 开源中国（OSChina）处理器。个人空间使用数字用户 ID；昵称/用户名无法直接映射到数字 ID 时，
      # 直接输出 GATED_MANUAL 与人工搜索链接。带数字 ID 的主页若仅返回前端壳或风控页则降级为 GATED_MANUAL。
      class Oschina < Platform
        USER_URL_PATTERN = %r{my\.oschina\.net/u/(\d+)}i
        PREFIX_PATTERN = /\Aoschina\s*[:：]\s*(\d+)\z/i
        USER_ID_PATTERN = /\A\d{1,12}\z/

        def initialize(definition = nil)
          super(key: "oschina", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          user_id = if (match = text.match(USER_URL_PATTERN))
                      match[1]
                    elsif (match = text.match(PREFIX_PATTERN))
                      match[1]
                    elsif text.match?(USER_ID_PATTERN)
                      text
                    end
          query_value = user_id || text
          vars = vars_for(query_value, "user_id" => user_id.to_s, "uid" => user_id.to_s)
          search_url = url("search", vars)
          {
            user_id: user_id, handle: query_value,
            profile_url: user_id ? url("profile", vars) : nil,
            search_url: search_url,
            mode: user_id ? "user_id" : "keyword"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:user_id].nil?
            return gated_manual(
              target, reason: "oschina_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks,
              evidence: { "note" => "OSChina personal spaces use numeric user IDs; use the manual search and dorks to confirm username ownership" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "oschina_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://www.oschina.net/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_user_id" => ref[:user_id])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:user_id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || [403, 429].include?(status)
            return gated_manual(
              target, reason: "oschina_gate", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "mapped_user_id" => ref[:user_id] }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && structured_profile?(body, ref)
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: {
                "http_status" => status, "mapped_user_id" => ref[:user_id],
                "nickname" => body[/"nickname"\s*:\s*"([^"]+)"/, 1] || body[/"userName"\s*:\s*"([^"]+)"/, 1],
                "page_title" => html_title(body)
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "oschina_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "mapped_user_id" => ref[:user_id], "note" => "OSChina personal space returned a client-rendered or gated shell" },
            raw_meta: meta
          )
        end

        private

        def structured_profile?(body, ref)
          return false unless body.include?(ref[:user_id])

          markers("profile").any? { |marker| body.include?(marker) }
        end

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:user_id].to_s, "uid" => ref[:user_id].to_s, "search_url" => ref[:search_url], "profile_url" => ref[:profile_url].to_s, "dork_target" => "my.oschina.net/u"))
        end
      end
    end
  end
end
