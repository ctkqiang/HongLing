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
        SPARQL_ENDPOINT = "https://query.wikidata.org/sparql"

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
            emitted_people = {}
            Array(facts["people"]).each do |person|
              # 标签接口被限流或失败时只剩 QID，不把未解析的 QID 当作人名输出。
              next if person["name"].to_s.strip.empty? || person["name"].to_s == person["wikidata_id"].to_s

              emitted_people[person["wikidata_id"]] = true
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

            extra_people, sparql_meta = notable_employees(env, facts["wikidata_id"])
            extra_people.each do |person|
              qid = person["wikidata_id"].to_s
              next if qid.empty? || emitted_people[qid]

              emitted_people[qid] = true
              emit.call(build_result(
                target, status: "FOUND", kind: "employee_lead", title: person["name"], url: lookup["url"],
                profile_url: "https://www.wikidata.org/wiki/#{qid}", confidence: 0.72,
                slug: "wikidata:person:#{qid}",
                evidence: {
                  "company" => name, "role" => person["role"], "wikidata_id" => qid,
                  "source" => "Wikidata SPARQL employer statement (P108)",
                  "note" => "Notable person whose Wikidata item lists this company as employer (P108), which may be current or former; verify the current role on primary sources."
                },
                raw_meta: sparql_meta || last_meta, tags: %w[company wikidata employee]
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

        private

        # 通过 Wikidata SPARQL 查询雇主声明（P108）为该公司的人物，补充创始人与高管之外的知名员工线索。
        # SPARQL 查询失败或被限流时静默跳过，不影响已获取的公司实体信息。
        def notable_employees(env, id)
          return [[], nil] if id.to_s.empty?

          query = <<~SPARQL
            SELECT ?person ?personLabel ?positionLabel WHERE {
              ?person wdt:P108 wd:#{id} .
              OPTIONAL {
                ?person p:P108 ?statement .
                ?statement ps:P108 wd:#{id} .
                OPTIONAL { ?statement pq:P39 ?position }
              }
              SERVICE wikibase:label { bd:serviceParam wikibase:language "en,zh". }
            } LIMIT 30
          SPARQL
          url = "#{SPARQL_ENDPOINT}?query=#{URI.encode_www_form_component(query)}&format=json"
          response = env.http.get(url, headers: { "Accept" => "application/sparql-results+json" }, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          return [[], meta] unless response.status.to_i.between?(200, 299)

          document = JSON.parse(response.body)
          people = Array(document.dig("results", "bindings")).filter_map do |row|
            uri = row.dig("person", "value").to_s
            qid = uri[%r{/entity/(Q\d+)\z}, 1]
            next unless qid

            name = row.dig("personLabel", "value").to_s.strip
            next if name.empty? || name == qid

            position = row.dig("positionLabel", "value").to_s.strip
            position = nil if position.empty? || position.match?(/\AQ\d+\z/)
            {
              "wikidata_id" => qid, "name" => name,
              "role" => position || "employee / former employee (Wikidata employer statement)"
            }
          end
          [people.uniq { |person| person["wikidata_id"] }, meta]
        rescue JSON::ParserError, ScopeError, HttpError
          [[], nil]
        end
      end
    end
  end
end
