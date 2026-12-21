# frozen_string_literal: true

require "json"

module HongLing
  module Collectors
    module Malaysia
      # PDRM Semak Mule 公开查询（直接抓取官网公开 Web 接口，无需 API Key 或 Token）：
      # * 电话种子：按马来西亚本地格式（含前导 0）与国际格式依次查询 `telefon` 分类；
      # * 机构种子：查询 `namasyarikat`（公司/诈骗公司名称）分类；
      # 解析返回的公开记录条数与表格行，命中输出 FOUND，否则输出 NOT_FOUND；
      # 页面被登录墙/验证码拦截或返回非 JSON 时降级 GATED_MANUAL，不绕过访问控制。
      class SemakMule < Base
        ENDPOINT = "https://semakmule.rmp.gov.my/api/mule/get_search_data.php"
        PORTAL_URL = "https://semakmule.rmp.gov.my/"

        def initialize
          super(
            name: "my_semak_mule", category: "malaysia", inputs: [:phone, :org],
            source: "pdrm_semak_mule", subcategory: "malaysia", platform: "pdrm_semak_mule",
            description_en: "PDRM Semak Mule public lookup for Malaysian phone numbers or company names by scraping the official public endpoint (no API key required)",
            description_zh: "直接抓取 PDRM Semak Mule 官网公开查询接口，按马来西亚电话号码或公司名称查询涉诈记录（无需 API Key）"
          )
        end

        def collect(env, target, emit)
          case target[:type].to_sym
          when :phone then collect_phone(env, target, emit)
          when :org then collect_company(env, target, emit)
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "scam_report", title: "PDRM Semak Mule parse error",
                                 probe_performed: true, tags: %w[malaysia pdrm semak_mule]))
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "scam_report", title: "PDRM Semak Mule request failed",
                                 probe_performed: true, tags: %w[malaysia pdrm semak_mule]))
        end

        private

        def collect_phone(env, target, emit)
          phone = target[:value].to_s
          variants = phone_variants(phone)
          dorks = [Dorks.raw("semakmule", "PDRM Semak Mule", PORTAL_URL)]
          tags = %w[malaysia pdrm semak_mule phone]
          last_meta = nil
          variants.each do |variant|
            payload = {
              "data" => {
                "category" => "telefon", "bankAccount" => "", "telNo" => variant,
                "companyName" => "", "captcha" => ""
              }
            }
            response, meta = query(env, payload)
            last_meta = meta
            gate = Services::GateDetector.reason(response)
            if gate
              emit.call(gated_result(
                target, kind: "manual", title: "PDRM Semak Mule manual check", url: PORTAL_URL, reason: gate,
                dorks: dorks, evidence: { "phone" => phone, "http_status" => response.status.to_i },
                raw_meta: meta, tags: tags
              ))
              return
            end
            unless response.status.to_i.between?(200, 299)
              emit.call(error_result(
                target, RuntimeError.new("Semak Mule returned HTTP #{response.status}"), kind: "scam_report",
                title: "PDRM Semak Mule request failed", probe_performed: true, raw_meta: meta, tags: tags
              ))
              return
            end

            document = parse_document(response, meta, target, emit, tags, dorks)
            return if document.nil?

            rows = Array(document["table_data"])
            next if rows.empty?

            reported = rows.sum { |row| row.is_a?(Array) ? row[1].to_i : 0 }
            reported = 1 if reported.zero?
            evidence = {
              "phone" => phone, "matched_query" => variant, "queries_tried" => variants,
              "search_count" => document["count"].to_i, "reported_cases" => reported,
              "table_header" => Array(document["table_header"]), "table_data" => rows.first(10),
              "source" => "PDRM Semak Mule public endpoint (no API key)"
            }
            emit.call(build_result(
              target, status: "FOUND", kind: "scam_report",
              title: "PDRM Semak Mule: #{reported} reported case(s)", url: PORTAL_URL,
              confidence: 0.9, evidence: evidence, raw_meta: meta,
              tags: %w[malaysia pdrm semak_mule phone scam_report]
            ))
            return
          end

          emit.call(build_result(
            target, status: "NOT_FOUND", kind: "scam_report",
            title: "PDRM Semak Mule: no reported case", url: PORTAL_URL,
            confidence: 0.0,
            evidence: {
              "phone" => phone, "queries_tried" => variants, "reported_cases" => 0,
              "source" => "PDRM Semak Mule public endpoint (no API key)"
            },
            raw_meta: last_meta || {}, tags: tags
          ))
        end

        def collect_company(env, target, emit)
          org = target[:value].to_s.strip
          return if org.empty?

          payload = {
            "data" => {
              "category" => "namasyarikat", "bankAccount" => "", "telNo" => "",
              "companyName" => org, "captcha" => ""
            }
          }
          response, meta = query(env, payload)
          tags = %w[malaysia pdrm semak_mule company]
          dorks = [Dorks.raw("semakmule", "PDRM Semak Mule", PORTAL_URL)]
          gate = Services::GateDetector.reason(response)
          if gate
            emit.call(gated_result(
              target, kind: "manual", title: "PDRM Semak Mule manual check", url: PORTAL_URL, reason: gate,
              dorks: dorks, evidence: { "company" => org, "http_status" => response.status.to_i },
              raw_meta: meta, tags: tags
            ))
            return
          end
          unless response.status.to_i.between?(200, 299)
            emit.call(error_result(
              target, RuntimeError.new("Semak Mule returned HTTP #{response.status}"), kind: "scam_report",
              title: "PDRM Semak Mule request failed", probe_performed: true, raw_meta: meta, tags: tags
            ))
            return
          end

          document = parse_document(response, meta, target, emit, tags, dorks)
          return if document.nil?

          rows = Array(document["table_data"])
          if rows.any?
            emit.call(build_result(
              target, status: "FOUND", kind: "scam_report",
              title: "PDRM Semak Mule: #{rows.length} company record(s)", url: PORTAL_URL,
              confidence: 0.88,
              evidence: {
                "company" => org, "matched_query" => org, "search_count" => document["count"].to_i,
                "records_found" => rows.length, "table_header" => Array(document["table_header"]),
                "table_data" => rows.first(10), "source" => "PDRM Semak Mule public endpoint (no API key)"
              },
              raw_meta: meta, tags: %w[malaysia pdrm semak_mule company scam_report]
            ))
          else
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "scam_report",
              title: "PDRM Semak Mule: no company record", url: PORTAL_URL,
              confidence: 0.0,
              evidence: {
                "company" => org, "matched_query" => org, "records_found" => 0,
                "source" => "PDRM Semak Mule public endpoint (no API key)"
              },
              raw_meta: meta, tags: tags
            ))
          end
        end

        # 马来西亚号码在 Semak Mule 中通常以本地前导 0 存储；同时尝试国际格式以覆盖不同录入格式。
        def phone_variants(phone)
          digits = phone.to_s.gsub(/[^0-9]/, "")
          variants = []
          if digits.start_with?("60") && digits.length >= 10
            variants << "0#{digits[2..]}"
            variants << digits
          elsif digits.start_with?("0") && digits.length >= 10
            variants << digits
            variants << "60#{digits[1..]}"
          elsif !digits.empty?
            variants << digits
          end
          variants.reject(&:empty?).uniq
        end

        def query(env, payload)
          headers = {
            "Content-Type" => "application/json", "Accept" => "application/json",
            "Origin" => PORTAL_URL.delete_suffix("/"), "Referer" => PORTAL_URL
          }
          response = env.http.request("POST", ENDPOINT, headers: headers, body: JSON.generate(payload), follow_redirects: true)
          [response, response.meta("probe_url" => ENDPOINT)]
        end

        # 解析公开接口返回；非 JSON 或结构异常时按门禁返回 GATED_MANUAL，不伪造否定结果。
        def parse_document(response, meta, target, emit, tags, dorks)
          document = JSON.parse(response.body.to_s)
          return document if document.is_a?(Hash) && document["status"].to_i == 1

          emit.call(gated_result(
            target, kind: "manual", title: "PDRM Semak Mule manual check", url: PORTAL_URL,
            reason: "semak_mule_unexpected_response", dorks: dorks,
            evidence: { "http_status" => response.status.to_i, "status_message" => document["status_message"].to_s },
            raw_meta: meta, tags: tags
          ))
          nil
        rescue JSON::ParserError
          emit.call(gated_result(
            target, kind: "manual", title: "PDRM Semak Mule manual check", url: PORTAL_URL,
            reason: "semak_mule_non_json_response", dorks: dorks,
            evidence: { "http_status" => response.status.to_i, "note" => "Semak Mule returned a non-JSON page; the endpoint may be gated or under maintenance." },
            raw_meta: meta, tags: tags
          ))
          nil
        end
      end
    end
  end
end
