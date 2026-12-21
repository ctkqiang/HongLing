# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module Company
      # Wikidata 公开实体收集器（MediaWiki API，无需 Token）：
      # * 按公司名检索最匹配的 Wikidata 实体并判断是否为公司/机构，避免把同名人物误报为公司；
      # * 整理官网、LinkedIn 公司 ID、GitHub 组织、X 账号、员工数、成立时间、总部、行业、母公司/子公司等声明；
      # * 将创始人、CEO、董事/经理作为 `employee_lead` 公开线索输出，并链接到对应 Wikidata 实体。
      class Wikidata < Base
        def initialize
          super(
            name: "company_wikidata", category: "company", inputs: [:org],
            source: "wikidata_api", platform: "wikidata",
            description_en: "Wikidata company entity: official website, social accounts, employee count, headquarters, founders and executives/directors",
            description_zh: "Wikidata 公司实体：官网、社交账号、员工数、总部、创始人与高管/董事"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company wikidata registry]
          dorks = Support.employee_dorks(org)
          lookup = Support.wikidata_lookup(env, org)
          last_meta = Array(lookup["metas"]).last || {}
          case lookup["status"]
          when "GATED"
            emit.call(gated_result(
              target, kind: "manual", title: "Wikidata company manual lookup",
              url: "https://www.wikidata.org/w/index.php?search=#{URI.encode_www_form_component(org)}",
              reason: lookup["reason"], dorks: dorks, evidence: { "company" => org },
              raw_meta: last_meta, tags: tags
            ))
          when "NOT_FOUND"
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_info", title: "Wikidata company entity",
              confidence: 0.0,
              evidence: { "company" => org, "note" => "No Wikidata entity matched this organisation name." },
              raw_meta: last_meta, tags: tags
            ))
          when "ERROR"
            emit.call(error_result(
              target, lookup["error"], kind: "company_info", title: "Wikidata lookup failed",
              probe_performed: true, raw_meta: last_meta, tags: tags
            ))
          when "FOUND"
            facts = lookup["facts"]
            unless Services::Company.wikidata_company_like?(facts)
              emit.call(build_result(
                target, status: "NOT_FOUND", kind: "company_info", title: "Wikidata company entity",
                confidence: 0.0,
                evidence: {
                  "company" => org, "matched_entity" => facts["name"], "matched_types" => facts["instance_of"],
                  "note" => "The top Wikidata match is not an organisation."
                }.compact, raw_meta: last_meta, tags: tags
              ))
              return
            end

            name = facts["name"].to_s.empty? ? org : facts["name"]
            evidence = facts.except("people").merge(
              "company" => org, "source" => "Wikidata public entity data",
              "note" => "Wikidata is a community-edited public knowledge base; confirm critical facts on primary sources."
            )
            emit.call(build_result(
              target, status: "FOUND", kind: "company_info", title: name, url: lookup["url"],
              profile_url: facts["wikidata_url"], confidence: 0.85,
              slug: "wikidata:#{facts['wikidata_id']}", evidence: evidence, dorks: dorks,
              raw_meta: last_meta, tags: tags
            ))
            Array(facts["people"]).each do |person|
              # 标签接口被限流或失败时只剩 QID，不把未解析的 QID 当作人名输出。
              next if person["name"].to_s.strip.empty? || person["name"].to_s == person["wikidata_id"].to_s

              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: person["name"], url: lookup["url"],
                profile_url: "https://www.wikidata.org/wiki/#{person['wikidata_id']}", confidence: 0.75,
                slug: "wikidata:person:#{person['wikidata_id']}",
                evidence: {
                  "company" => name, "role" => person["role"], "wikidata_id" => person["wikidata_id"],
                  "source" => "Wikidata public statement",
                  "note" => "Public founder / executive / director statement on Wikidata; verify the current role on primary sources."
                },
                raw_meta: last_meta, tags: %w[company wikidata employee]
              ))
            end
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "company_info", title: "Wikidata lookup blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company wikidata]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "company_info", title: "Wikidata lookup failed",
                                 probe_performed: true, tags: %w[company wikidata]))
        end
      end
    end
  end
end
