# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚司法机构 E-Judgment 公开检索接口查询。
      # 仅使用公开检索表单对应的 JSON POST，不登录、不下载受限文书；页面结构变化时降级为 GATED_MANUAL。
      class Ecourt < Base
        URL = "https://efs.kehakiman.gov.my/EJudgmentWeb/Search"
        MANUAL_URL = "https://efs.kehakiman.gov.my/EJudgmentWeb/"
        MAX_RESULTS = 5

        def initialize
          super(
            name: "my_ecourt", category: "malaysia", inputs: [:org],
            source: "ecourt", subcategory: "malaysia", platform: "ecourt",
            description_en: "Malaysian E-Judgment public court case search by person or organisation name",
            description_zh: "马来西亚 E-Judgment 公开法庭案件按姓名或机构名检索"
          )
        end

        def collect(env, target, emit)
          query = target[:value].to_s
          payload = JSON.generate({
            "Param" => {
              "Search" => query, "JurisdictionType" => "ALL", "CourtCategory" => "", "Court" => "",
              "JudgeName" => "", "CaseType" => "", "DateOfAPFrom" => "", "DateOfAPTo" => "",
              "DateOfResultFrom" => "", "DateOfResultTo" => "", "CurrPage" => 1,
              "Ordering" => "DATE_OF_AP_DESC"
            }
          })
          response = env.http.request(
            "POST", URL,
            headers: { "Content-Type" => "application/json", "Accept" => "application/json",
                       "Origin" => "https://efs.kehakiman.gov.my", "Referer" => MANUAL_URL },
            body: payload, follow_redirects: true
          )
          meta = response.meta("probe_url" => URL)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Access Denied", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "E-Judgment manual check", url: MANUAL_URL, reason: reason,
              evidence: { "http_status" => status, "note" => "Public E-Judgment search was gated or rate limited." },
              raw_meta: meta, dorks: [Dorks.raw("ecourt", "Malaysian E-Judgment", MANUAL_URL)],
              tags: %w[malaysia ecourt court]
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(gated_result(
              target, kind: "manual", title: "E-Judgment manual check", url: MANUAL_URL, reason: "ecourt_http_#{status}",
              evidence: { "http_status" => status }, raw_meta: meta,
              dorks: [Dorks.raw("ecourt", "Malaysian E-Judgment", MANUAL_URL)], tags: %w[malaysia ecourt court]
            ))
            return
          end

          document = JSON.parse(response.body)
          records = extract_records(document)
          if records.empty?
            if negative_response?(document)
              emit.call(build_result(
                target, status: "NOT_FOUND", kind: "court_case", title: "E-Judgment: no matching case",
                url: MANUAL_URL, confidence: 0.0,
                evidence: { "search" => query, "note" => "Public search returned no case records." },
                raw_meta: meta, tags: %w[malaysia ecourt court]
              ))
            else
              emit.call(gated_result(
                target, kind: "manual", title: "E-Judgment manual check", url: MANUAL_URL, reason: "ecourt_unrecognized_response",
                evidence: { "search" => query, "note" => "Response structure did not match known case fields." },
                raw_meta: meta, dorks: [Dorks.raw("ecourt", "Malaysian E-Judgment", MANUAL_URL)],
                tags: %w[malaysia ecourt court]
              ))
            end
            return
          end

          records.first(MAX_RESULTS).each_with_index do |record, index|
            case_no = first_value(record, %w[case_number caseNumber CaseNo case_no no_kes]).to_s
            court = first_value(record, %w[court Court mahkamah]).to_s
            judge = first_value(record, %w[judge Judge hakim]).to_s
            date = first_value(record, %w[date_of_ap DateOfAP date date_of_result DateOfResult]).to_s
            title = [case_no.empty? ? "E-Judgment case" : "E-Judgment: #{case_no}", court].reject(&:empty?).join(" · ")
            emit.call(build_result(
              target, status: "FOUND", kind: "court_case", title: title, url: MANUAL_URL,
              confidence: 0.85,
              evidence: { "search" => query, "case_number" => case_no, "court" => court, "judge" => judge,
                          "date" => date, "record" => record, "source" => "E-Judgment public search" },
              slug: "ecourt:#{case_no.empty? ? index : case_no}",
              raw_meta: meta, tags: %w[malaysia ecourt court]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(gated_result(
            target, kind: "manual", title: "E-Judgment manual check", url: MANUAL_URL, reason: "ecourt_non_json_response",
            evidence: { "error" => e.message }, tags: %w[malaysia ecourt court]
          ))
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "court_case", title: "E-Judgment request failed",
                                 probe_performed: true, tags: %w[malaysia ecourt court]))
        end

        private

        def extract_records(document)
          return [] unless document.is_a?(Hash)

          candidates = document.values.select { |value| value.is_a?(Array) && value.all? { |item| item.is_a?(Hash) } }
          candidates = candidates.map { |array| array.select { |record| looks_like_case?(record) } }.max_by(&:length) || []
          return candidates unless candidates.empty?

          document.each_value do |value|
            next unless value.is_a?(Hash)

            nested = extract_records(value)
            return nested unless nested.empty?
          end
          []
        end

        def looks_like_case?(record)
          keys = record.keys.map { |key| key.to_s.downcase }
          keys.any? { |key| key.include?("case") || key == "no_kes" || key.include?("court") || key.include?("judge") }
        end

        def negative_response?(document)
          return true if document.is_a?(Array) && document.empty?
          return false unless document.is_a?(Hash)

          document.any? do |key, value|
            name = key.to_s.downcase
            (name.include?("total") || name.include?("count")) && value.to_i.zero?
          end
        end

        def first_value(record, keys)
          keys.each do |key|
            return record[key] if record.is_a?(Hash) && record.key?(key)
            match = record.is_a?(Hash) ? record.find { |candidate, _| candidate.to_s.casecmp(key).zero? } : nil
            return match[1] if match
          end
          nil
        end
      end
    end
  end
end
