# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # 公司调查收集器共用辅助：构造公开人工搜索链接（不发起请求）、执行 Wikidata 公开接口查询，
      # 以及统一处理 JSON 响应与门禁。所有查询均为免密钥的公开来源，不读取或要求任何 API Token。
      module Support
        JSON_HEADERS = { "Accept" => "application/json" }.freeze
        HTML_HEADERS = { "Accept" => "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8" }.freeze
        LINKEDIN_GATE_STATUSES = [401, 403, 429, 451, 999].freeze
        # 访客态公司页自身会包含 login-submit 等登录表单样式名，因此只保留明确的登录墙标题特征。
        LINKEDIN_GATE_MARKERS = ["Sign in to LinkedIn"].freeze
        COMPANY_DORK_ENGINES = %w[google bing duckduckgo].freeze

        module_function

        # 公司/员工人工搜索入口：LinkedIn 公司搜索、人员搜索与搜索引擎 LinkedIn 员工 dork。
        # 这些只是可点击链接，不会被扫描过程主动访问。
        def linkedin_manual_dorks(org)
          query = URI.encode_www_form_component(org.to_s)
          linkedin = [
            Dorks.raw("linkedin", "LinkedIn company search", "https://www.linkedin.com/search/results/companies/?keywords=#{query}"),
            Dorks.raw("linkedin", "LinkedIn people search", "https://www.linkedin.com/search/results/people/?keywords=#{query}")
          ]
          COMPANY_DORK_ENGINES.map do |engine|
            Dorks.site_dorks(org, site: "linkedin.com/in", engines: [engine]).first
          end + linkedin
        end

        # 员工/团队公开来源 dork：LinkedIn 档案、LinkedIn 公司页、公司官网团队页与 GitHub 用户搜索。
        def employee_dorks(org)
          entries = COMPANY_DORK_ENGINES.map do |engine|
            Dorks.web(engine, %(site:linkedin.com/in "#{org}"), label: "#{Dorks::ENGINE_LABELS[engine]} · LinkedIn employees")
          end
          entries << Dorks.web("google", %(site:linkedin.com/company "#{org}"), label: "Google · LinkedIn company")
          entries << Dorks.web("google", %("#{org}" ("team" OR "leadership" OR "management" OR "employees")), label: "Google · team / leadership")
          entries << Dorks.raw("github", "GitHub user search", "https://github.com/search?q=#{URI.encode_www_form_component(%("#{org}"))}&type=users")
          entries.concat(linkedin_manual_dorks(org))
          entries.uniq { |entry| entry["url"] }
        end

        # 公司官网与团队页人工搜索 dork。
        def company_website_dorks(org)
          [
            Dorks.web("google", %("#{org}" official website), label: "Google · official website"),
            Dorks.web("bing", %("#{org}" official website), label: "Bing · official website"),
            Dorks.web("google", %("#{org}" team OR leadership OR management), label: "Google · team pages")
          ]
        end

        # 通过 Wikidata 公开 MediaWiki API 检索公司实体。
        # 返回哈希：status 为 FOUND / NOT_FOUND / GATED / ERROR，包含 facts、metas 与错误信息。
        # 不要求任何 API Token；include_labels 为 false 时跳过关联 QID 标签查询，用于只取官方网站的场景。
        def wikidata_lookup(env, org, include_labels: true)
          metas = []
          search_url = Services::Company.wikidata_search_url(org)
          search = env.http.get(search_url, headers: JSON_HEADERS, follow_redirects: true)
          metas << search.meta("probe_url" => search_url)
          gate = Services::GateDetector.reason(search)
          return { "status" => "GATED", "reason" => gate, "metas" => metas, "url" => search_url } if gate
          return { "status" => "NOT_FOUND", "metas" => metas, "url" => search_url } unless search.status.to_i.between?(200, 299)

          search_doc = JSON.parse(search.body)
          match = Array(search_doc["search"]).first
          id = match.is_a?(Hash) ? match["id"].to_s : ""
          return { "status" => "NOT_FOUND", "metas" => metas, "url" => search_url } if id.empty?

          entity_url = Services::Company.wikidata_entity_url(id)
          entity_response = env.http.get(entity_url, headers: JSON_HEADERS, follow_redirects: true)
          metas << entity_response.meta("probe_url" => entity_url)
          gate = Services::GateDetector.reason(entity_response)
          return { "status" => "GATED", "reason" => gate, "metas" => metas, "url" => entity_url } if gate
          return { "status" => "NOT_FOUND", "metas" => metas, "url" => entity_url } unless entity_response.status.to_i.between?(200, 299)

          entity_doc = JSON.parse(entity_response.body)
          entity = entity_doc.dig("entities", id)
          return { "status" => "NOT_FOUND", "metas" => metas, "url" => entity_url } unless entity.is_a?(Hash) && !entity.key?("missing")

          labels = {}
          if include_labels
            label_ids = Services::Company.wikidata_label_ids(entity)
            if label_ids.any?
              labels_url = Services::Company.wikidata_labels_url(label_ids)
              labels_response = env.http.get(labels_url, headers: JSON_HEADERS, follow_redirects: true)
              metas << labels_response.meta("probe_url" => labels_url)
              if labels_response.status.to_i.between?(200, 299)
                entities = JSON.parse(labels_response.body)["entities"] || {}
                labels = entities.each_with_object({}) do |(qid, entry), copy|
                  copy[qid] = entry["labels"] if entry.is_a?(Hash) && entry["labels"].is_a?(Hash)
                end
              end
            end
          end
          facts = Services::Company.parse_wikidata_entity(entity_doc, id, labels: labels)
          return { "status" => "NOT_FOUND", "metas" => metas, "url" => entity_url } unless facts

          { "status" => "FOUND", "facts" => facts, "id" => id, "metas" => metas, "url" => entity_url, "search_url" => search_url }
        rescue JSON::ParserError => e
          { "status" => "ERROR", "error" => e, "metas" => metas, "url" => search_url }
        end
      end
    end
  end
end
