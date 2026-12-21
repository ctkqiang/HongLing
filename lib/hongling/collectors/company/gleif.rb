# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # GLEIF 全球 LEI（Legal Entity Identifier）公开注册库收集器（免密钥）：
      # 按公司名全文检索法人标识记录，提取法定名称、司法辖区、注册号、登记状态、地址与成立日期；
      # 结果按 ACTIVE/ISSUED 优先排序并最多展示 4 条，便于与 LinkedIn/Wikidata 的公司档案交叉核验。
      class Gleif < Base
        API_URL = "https://api.gleif.org/api/v1/lei-records"
        MAX_RESULTS = 4

        def initialize
          super(
            name: "company_gleif", category: "company", inputs: [:org],
            source: "gleif_api", platform: "gleif",
            description_en: "GLEIF global LEI registry: legal name, jurisdiction, registration number, status and addresses",
            description_zh: "GLEIF 全球 LEI 法人标识注册库：法定名称、司法辖区、注册号、状态与地址"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company gleif registry]
          search_url = "https://search.gleif.org/#/record?q=#{URI.encode_www_form_component(org)}"
          dorks = [Dorks.raw("gleif", "GLEIF LEI search", search_url)]
          encoded = URI.encode_www_form_component(org)
          url = "#{API_URL}?filter%5Bfulltext%5D=#{encoded}&page%5Bsize%5D=5"
          response = env.http.get(url, headers: Support::JSON_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response))
            emit.call(gated_result(
              target, kind: "manual", title: "GLEIF registry manual search", url: search_url,
              reason: reason, dorks: dorks, evidence: { "company" => org, "http_status" => status },
              raw_meta: meta, tags: tags
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(build_result(
              target, status: "ERROR", kind: "company_record", title: "GLEIF registry request failed",
              confidence: 0.0, evidence: { "company" => org, "http_status" => status }, raw_meta: meta, tags: tags
            ))
            return
          end

          document = JSON.parse(response.body)
          parsed_records = Array(document["data"]).filter_map { |entry| parse_record(entry) }
          records = parsed_records.select { |record| name_matches?(record["legal_name"], org) }
          if records.empty?
            evidence = { "company" => org, "note" => "No GLEIF LEI record matched this name." }
            evidence["filtered_out"] = parsed_records.length if parsed_records.any?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_record", title: "GLEIF LEI registry",
              confidence: 0.0, evidence: evidence, raw_meta: meta, tags: tags
            ))
            return
          end

          records.sort_by { |record| record["active"] ? 0 : 1 }.first(MAX_RESULTS).each do |record|
            active = record.delete("active")
            title = [record["legal_name"], record["jurisdiction"]].reject { |part| part.to_s.empty? }.join(" · ")
            emit.call(build_result(
              target, status: "FOUND", kind: "company_record", title: title,
              url: search_url, profile_url: "https://search.gleif.org/#/record/#{record['lei']}",
              confidence: active ? 0.85 : 0.65, slug: "gleif:#{record['lei']}",
              evidence: record.merge("company" => org, "source" => "GLEIF public LEI API"),
              raw_meta: meta, tags: tags
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "company_record", title: "GLEIF registry parse error", probe_performed: true, tags: %w[company gleif]))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_record", title: "GLEIF registry blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company gleif]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_record", title: "GLEIF registry request failed",
                                 probe_performed: true, tags: %w[company gleif]))
        end

        private

        # GLEIF 全文检索会返回仅地址等字段命中关键词的无关实体，因此要求公司名的每个词元都出现在法定名称中。
        def name_matches?(legal_name, org)
          tokens = org.to_s.downcase.scan(/[a-z0-9]+/).reject(&:empty?)
          # 非拉丁公司名无法做 ASCII 词元比对时保留接口原文结果，避免把中文等名称全部过滤掉。
          return true if tokens.empty?

          name = legal_name.to_s.downcase
          tokens.all? { |token| name.include?(token) }
        end

        def parse_record(entry)
          attrs = entry["attributes"] || {}
          entity = attrs["entity"] || {}
          registration = attrs["registration"] || {}
          name = entity.dig("legalName", "name").to_s.strip
          return nil if name.empty?

          address = entity["headquartersAddress"].is_a?(Hash) ? entity["headquartersAddress"] : entity["legalAddress"]
          record = {
            "lei" => attrs["lei"].to_s.empty? ? entry["id"].to_s : attrs["lei"].to_s,
            "legal_name" => name,
            "other_names" => Array(entity["otherNames"]).filter_map { |item| item.is_a?(Hash) ? item["name"].to_s.strip : item.to_s.strip }.reject(&:empty?),
            "jurisdiction" => entity["jurisdiction"].to_s.strip,
            "legal_form" => entity.dig("legalForm", "id").to_s.strip,
            "registered_as" => entity["registeredAs"].to_s.strip,
            "entity_status" => entity["status"].to_s.strip,
            "registration_status" => registration["status"].to_s.strip,
            "creation_date" => entity["creationDate"].to_s[0, 10],
            "address" => format_address(address),
            "active" => entity["status"].to_s.upcase == "ACTIVE" && registration["status"].to_s.upcase == "ISSUED"
          }
          record.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
        end

        def format_address(address)
          return nil unless address.is_a?(Hash)

          parts = Array(address["addressLines"]).map(&:to_s).reject(&:empty?)
          parts += [address["city"], address["region"], address["postalCode"], address["country"]].map(&:to_s).reject(&:empty?)
          parts.empty? ? nil : parts.join(", ")
        end
      end
    end
  end
end
