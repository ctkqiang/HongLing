# frozen_string_literal: true

require "json"

module HongLing
  module Collectors
    module Malaysia
      # PDRM Semak Mule 反钱驴/诈骗账户公开核查。
      # 官方接口需要 API Key，因此仅在用户显式配置环境变量 SEMAKMULE_API_KEY 时才发起请求；
      # 未配置时输出 GATED_MANUAL 人工核查入口，不内置任何密钥、不绕过验证码。
      class SemakMule < Base
        ENDPOINT = "https://semakmule.rmp.gov.my/api/mule/get_search_data.php"
        MANUAL_URL = "https://semakmule.rmp.gov.my/"
        API_KEY_ENV = "SEMAKMULE_API_KEY"

        def initialize
          super(
            name: "my_semak_mule", category: "malaysia", inputs: [:phone],
            source: "pdrm_semak_mule", subcategory: "malaysia", platform: "pdrm_semak_mule",
            description_en: "PDRM Semak Mule scam-report check for a Malaysian phone number via the official API key configured by the user",
            description_zh: "通过用户自行配置的官方 API Key 查询 PDRM Semak Mule 电话号码涉诈记录"
          )
        end

        def collect(env, target, emit)
          phone = target[:value].to_s
          api_key = env.secret(API_KEY_ENV)
          if api_key.nil?
            emit.call(gated_result(
              target, kind: "manual", title: "PDRM Semak Mule manual check", url: MANUAL_URL, reason: "api_key_required",
              dorks: [Dorks.raw("semakmule", "PDRM Semak Mule", MANUAL_URL)],
              evidence: {
                "phone" => phone,
                "note" => "Set SEMAKMULE_API_KEY to enable the official Semak Mule API lookup; otherwise verify manually at the official portal."
              },
              tags: %w[malaysia pdrm semak_mule phone]
            ))
            return
          end

          payload = JSON.generate({
            "data" => {
              "category" => "telefon", "bankAccount" => "", "telNo" => phone.delete_prefix("+"),
              "companyName" => "", "captcha" => ""
            }
          })
          headers = {
            "Content-Type" => "application/json", "Accept" => "application/json",
            "Origin" => "https://semakmule.rmp.gov.my", "Referer" => MANUAL_URL,
            "apikey" => api_key
          }
          response = env.http.request("POST", ENDPOINT, headers: headers, body: payload, follow_redirects: true)
          meta = response.meta("probe_url" => ENDPOINT)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response))
            emit.call(gated_result(
              target, kind: "manual", title: "PDRM Semak Mule manual check", url: MANUAL_URL, reason: reason,
              evidence: { "http_status" => status, "phone" => phone }, raw_meta: meta, tags: %w[malaysia pdrm semak_mule phone]
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(error_result(
              target, RuntimeError.new("Semak Mule API returned HTTP #{status}"), kind: "scam_report",
              title: "PDRM Semak Mule request failed", probe_performed: true, raw_meta: meta, tags: %w[malaysia pdrm semak_mule phone]
            ))
            return
          end

          document = JSON.parse(response.body)
          count = document["count"].to_i
          rows = document["table_data"].is_a?(Array) ? document["table_data"] : []
          reported = rows.first.is_a?(Array) ? rows.first[1].to_i : 0
          evidence = {
            "phone" => phone, "search_count" => count, "reported_cases" => reported,
            "table_data" => rows.first(10), "source" => "Semak Mule public API"
          }
          if reported.positive?
            emit.call(build_result(
              target, status: "FOUND", kind: "scam_report",
              title: "PDRM Semak Mule: #{reported} reported case(s)", url: MANUAL_URL,
              confidence: 0.9, evidence: evidence, raw_meta: meta,
              tags: %w[malaysia pdrm semak_mule phone scam_report]
            ))
          else
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "scam_report",
              title: "PDRM Semak Mule: no reported case", url: MANUAL_URL,
              confidence: 0.0, evidence: evidence, raw_meta: meta,
              tags: %w[malaysia pdrm semak_mule phone scam_report]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "scam_report", title: "PDRM Semak Mule parse error",
                                 probe_performed: true, tags: %w[malaysia pdrm semak_mule phone]))
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "scam_report", title: "PDRM Semak Mule request failed",
                                 probe_performed: true, tags: %w[malaysia pdrm semak_mule phone]))
        end
      end
    end
  end
end
