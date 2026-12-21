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
        WEBSITE_TLDS = %w[.com .com.my .my .io .co .net .org].freeze
        GENERIC_DOMAIN_WORDS = %w[
          the and of capital group holdings holding ventures venture partners partner solutions solution
          services service consulting management technologies technology digital global international
          education training academy labs lab studio studios works
        ].freeze
        MAX_WEBSITE_CANDIDATES = 6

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

        # 解析公司官网：优先使用 `--domain` / URL 型输入与 Wikidata 官方站点声明；
        # 若 Wikidata 没有该公司或没有官网声明，则按公司名词元生成候选域名并逐个抓取公开首页验证
        # （标题 / Organization 名称 / 正文必须包含公司名称词元，且不能是停放页），不硬编码任何公司域名。
        # 返回哈希：status 为 FOUND / GATED / UNKNOWN / ERROR，包含 website、domain、method、metas 与验证信息。
        def resolve_website(env, target)
          value = target[:value].to_s.strip
          if target[:type].to_s == "domain" && !value.empty?
            domain = Services::Canonicalizer.domain(value)
            return { "status" => "FOUND", "website" => "https://#{domain}/", "domain" => domain, "method" => "domain_seed", "metas" => [] } if domain
          end
          if (direct = direct_website(value))
            domain = Services::Canonicalizer.domain(direct)
            return { "status" => "FOUND", "website" => direct, "domain" => domain, "method" => "direct_url", "metas" => [] }
          end

          lookup = wikidata_lookup(env, value, include_labels: false)
          metas = Array(lookup["metas"])
          if lookup["status"] == "FOUND"
            website = lookup.dig("facts", "official_website").to_s.strip
            if website.match?(%r{\Ahttps?://}i)
              return {
                "status" => "FOUND", "website" => website, "domain" => Services::Canonicalizer.domain(website),
                "method" => "wikidata", "metas" => metas
              }
            end
          end

          guessed = guess_company_website(env, value, metas)
          return guessed if guessed

          case lookup["status"]
          when "GATED"
            { "status" => "GATED", "reason" => lookup["reason"], "metas" => metas }
          when "ERROR"
            { "status" => "ERROR", "error" => lookup["error"], "metas" => metas }
          else
            { "status" => "UNKNOWN", "reason" => "official_website_unknown", "metas" => metas }
          end
        end

        def direct_website(value)
          text = value.to_s.strip
          return text if text.match?(%r{\Ahttps?://}i)
          return "https://#{text}/" if text.match?(/\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,}(?::\d+)?(?:\/.*)?\z/i)

          nil
        end

        # 按公司名生成候选根域名：优先去掉 capital/group 等泛化词后的组合，其次保留完整名称组合。
        def website_candidates(org)
          tokens = Services::Company.company_tokens(org)
          return [] if tokens.empty?

          meaningful = tokens.reject { |token| GENERIC_DOMAIN_WORDS.include?(token) }
          meaningful = tokens if meaningful.empty?
          slugs = [meaningful.join, tokens.join].uniq
          slugs << meaningful.first if meaningful.length > 1
          slugs = slugs.map { |slug| slug.gsub(/[^a-z0-9-]/, "") }.reject { |slug| slug.length < 3 || slug.length > 50 }.uniq
          candidates = []
          # 先覆盖所有 slug 的 .com，再依次尝试其它 TLD，避免缩短名占满候选预算而漏掉完整公司名域名。
          WEBSITE_TLDS.each do |tld|
            slugs.each do |slug|
              host = "#{slug}#{tld}"
              candidates << host unless candidates.include?(host)
            end
          end
          candidates.first(MAX_WEBSITE_CANDIDATES)
        end

        def guess_company_website(env, org, wikidata_metas)
          tried = []
          metas = Array(wikidata_metas).dup
          website_candidates(org).each do |host|
            tried << host
            url = "https://#{host}/"
            response = begin
              env.http.get(url, headers: HTML_HEADERS, follow_redirects: true)
            rescue OfflineCacheMissError
              raise
            rescue ScopeError, HttpError
              next
            end
            meta = response.meta("probe_url" => url)
            metas << meta
            next unless response.status.to_i.between?(200, 299)

            verified, verification = verify_website_response(response.body, org, host)
            next unless verified

            final_url = response.final_url.to_s.empty? ? url : response.final_url.to_s
            return {
              "status" => "FOUND", "website" => final_url, "domain" => Services::Canonicalizer.domain(final_url) || host,
              "method" => "domain_guess_verified", "verification" => verification, "candidates_tried" => tried, "metas" => metas
            }
          end
          nil
        end

        # 验证候选域名首页是否确属目标公司：标题 / og:site_name / Organization 名称需覆盖公司有效词元，
        # 且正文包含公司名或合法实体标识；停放页与出售页一律拒绝。
        def verify_website_response(body, org, host)
          source = body.to_s
          nodes = Services::Company.json_ld_nodes(source)
          org_names = nodes.filter_map do |node|
            next unless node.is_a?(Hash) && Services::Company.node_types(node).any? { |type| type.match?(/Organization|Corporation|LocalBusiness|Business|Company/i) }

            node["name"].to_s.strip
          end.reject(&:empty?)
          title = Services::Company.html_title(source)
          site_name = Services::Company.meta_content(source, "og:site_name").to_s
          strong_text = [title, site_name, *org_names].join(" ").downcase
          body_text = Services::Company.strip_html(source.gsub(%r{<script\b[^>]*>.*?</script>}im, " ")).downcase
          return [false, {}] if body_text.match?(/domain (?:is )?for sale|buy this domain|this domain (?:is )?parked|domain parking/i)

          tokens = Services::Company.company_tokens(org)
          meaningful = tokens.reject { |token| GENERIC_DOMAIN_WORDS.include?(token) }
          match_tokens = meaningful.empty? ? tokens : meaningful
          return [false, {}] if match_tokens.empty?
          return [false, {}] unless match_tokens.all? { |token| strong_text.include?(token) }
          return [false, {}] unless tokens.all? { |token| body_text.include?(token) }

          [
            true,
            {
              "matched" => "title_or_organization_name", "matched_tokens" => match_tokens,
              "title" => title, "organization_names" => org_names.first(3), "candidate_host" => host
            }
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
