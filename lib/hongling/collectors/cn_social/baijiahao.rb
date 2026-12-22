# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module CnSocial
      # 百家号处理器。作者主页使用百度 app_id；昵称无法直接映射，直接输出 GATED_MANUAL 与人工搜索链接。
      # 带 app_id 的公开主页若仅返回百度前端壳或安全验证，则降级为 GATED_MANUAL；结构化作者字段命中才判定 FOUND。
      class Baijiahao < Platform
        AUTHOR_URL_PATTERN = %r{author\.baidu\.com/home}i
        APP_ID_QUERY_PATTERN = /(?:[?&])app_id=(\d+)/i
        PREFIX_PATTERN = /\Abaijiahao\s*[:：]\s*(\d+)\z/i
        APP_ID_PATTERN = /\A\d{5,}\z/

        def initialize(definition = nil)
          super(key: "baijiahao", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          app_id = if (match = text.match(APP_ID_QUERY_PATTERN))
                     match[1]
                   elsif (match = text.match(PREFIX_PATTERN))
                     match[1]
                   elsif text.match?(APP_ID_PATTERN)
                     text
                   end
          query_value = app_id || text
          vars = vars_for(query_value, "app_id" => app_id.to_s, "user_id" => app_id.to_s)
          search_url = url("search", vars)
          {
            app_id: app_id, handle: query_value,
            profile_url: app_id ? url("profile", vars) : nil,
            search_url: search_url,
            mode: app_id ? "app_id" : "keyword"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:app_id].nil?
            return gated_manual(
              target, reason: "baijiahao_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks,
              evidence: { "note" => "Baijiahao author pages use numeric app_id values; use the manual search and dorks to confirm nickname ownership" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "baijiahao_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://baijiahao.baidu.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_app_id" => ref[:app_id])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if [404, 410].include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "app_id" => ref[:app_id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: markers("gate"))
          if gate || [403, 429].include?(status) || final_url.match?(/wappass\.baidu\.com|verify/i)
            return gated_manual(
              target, reason: "baidu_captcha_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
              evidence: { "http_status" => status, "final_url" => final_url, "upstream_reason" => gate, "app_id" => ref[:app_id] }.compact,
              raw_meta: meta
            )
          end

          if status.between?(200, 299) && structured_profile?(body, ref)
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: {
                "http_status" => status, "app_id" => ref[:app_id],
                "author_name" => body[/"author_?name"\s*:\s*"([^"]+)"/i, 1] || body[/"authorName"\s*:\s*"([^"]+)"/, 1],
                "page_title" => html_title(body)
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "baijiahao_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "app_id" => ref[:app_id], "note" => "Baijiahao author page returned a client-rendered or gated shell" },
            raw_meta: meta
          )
        end

        private

        def structured_profile?(body, ref)
          return false unless body.include?(ref[:app_id])

          markers("profile").any? { |marker| body.include?(marker) }
        end

        def build_dorks(ref)
          render_dorks(vars_for(ref[:handle], "app_id" => ref[:app_id].to_s, "user_id" => ref[:app_id].to_s, "search_url" => ref[:search_url], "profile_url" => ref[:profile_url].to_s, "dork_target" => "author.baidu.com"))
        end
      end
    end
  end
end
