# frozen_string_literal: true

require "set"
require "uri"

module HongLing
  module Collectors
    module Company
      # 公司关系自动链接收集器（纯被动、免密钥、无硬编码）：
      # 从公司官网首页与关于/集团/产品等公开子页面中自动发现：
      # * 产品、品牌、服务与关联机构（JSON-LD、内部产品链接、文字中的机构全称与缩写）；
      # * 官方社交账号（Facebook / Instagram / X / YouTube / LinkedIn / TikTok / GitHub 等）；
      # * 官方子域名与经公开首页验证的外部产品/关联域名（通过页面中的公司名、回链或标题/域名匹配验证）；
      # 输出 brand_entity / related_domain / social_profile 结果，由 GraphBuilder 连接到种子 Org 与 Domain。
      class Relations < Base
        MAX_PAGES = 4
        MAX_ENTITIES = 24
        MAX_DOMAIN_ATTEMPTS = 12
        MAX_SOCIAL_PROFILES = 15

        def initialize
          super(
            name: "company_relations", category: "company", inputs: [:org, :domain],
            source: "website_relations", platform: "company_relations",
            description_en: "Automatic entity linking from the official website: products/brands, related organisations, official social profiles and verified related domains (no hardcoding)",
            description_zh: "从公司官网自动抽取并关联产品/品牌、关联机构、官方社交账号与经验证的相关域名（不硬编码任何公司或域名）"
          )
        end

        def collect(env, target, emit)
          org = target[:value].to_s.strip
          tags = %w[company relations graph]
          site = Support.resolve_website(env, target)
          return unless site["status"] == "FOUND"

          homepage = site["website"].to_s
          domain = site["domain"].to_s.downcase.sub(/\Awww\./, "")
          return if homepage.empty? || domain.empty?

          response = env.http.get(homepage, headers: Support::HTML_HEADERS, follow_redirects: true)
          return unless response.status.to_i.between?(200, 299)
          return if Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Attention Required! | Cloudflare"])

          homepage_meta = response.meta("probe_url" => homepage)
          final_url = response.final_url.to_s.empty? ? homepage : response.final_url.to_s
          company_names = company_names_for(org, response.body)
          pages = [{ "url" => final_url, "html" => response.body, "meta" => homepage_meta }]
          homepage_links = Services::CompanyRelations.linked_entities(response.body, final_url)
          relation_candidates = prioritize_relation_pages(homepage_links["relation_pages"], final_url, domain)
          relation_candidates.first(MAX_PAGES).each do |entry|
            page_url = entry["url"].to_s
            next if page_url.empty? || page_url == final_url

            page_response = begin
              env.http.get(page_url, headers: Support::HTML_HEADERS, follow_redirects: true)
            rescue OfflineCacheMissError
              raise
            rescue ScopeError, HttpError
              next
            end
            next unless page_response.status.to_i.between?(200, 299)
            next if Services::GateDetector.reason(page_response, extra_markers: ["Just a moment...", "Attention Required! | Cloudflare"])

            resolved_url = page_response.final_url.to_s.empty? ? page_url : page_response.final_url.to_s
            pages << { "url" => resolved_url, "html" => page_response.body, "meta" => page_response.meta("probe_url" => page_url) }
          end

          entity_candidates = []
          subdomains = {}
          external_links = []
          social_profiles = []
          pages.each do |page|
            html = page["html"]
            page_url = page["url"]
            entity_candidates.concat(Services::CompanyRelations.structured_entities(html, page_url))
            page_links = Services::CompanyRelations.linked_entities(html, page_url)
            entity_candidates.concat(page_links["entities"])
            page_links["subdomains"].each do |sub|
              subdomains[sub["host"]] ||= sub.merge("source_page" => page_url)
            end
            external_links.concat(page_links["external_links"])
            entity_candidates.concat(Services::CompanyRelations.text_entities(html, page_url))
            social_profiles.concat(Services::CompanyRelations.social_profiles(html, page_url))
          end

          entities = Services::CompanyRelations.merge_entities(entity_candidates, company_names: company_names).first(MAX_ENTITIES)
          related_domains = {}
          verified_by_entity = {}
          attempted_hosts = Set.new
          attempts = 0

          # 先处理官网直接链接到的外部域名，再按实体名称生成候选域名并逐个验证。
          external_candidates = build_external_domain_candidates(external_links, entities, domain)
          guessed_candidates = build_guessed_domain_candidates(entities, domain)
          (external_candidates + guessed_candidates).each do |candidate|
            break if attempts >= MAX_DOMAIN_ATTEMPTS

            host = candidate["host"].to_s.downcase.sub(/\Awww\./, "")
            entity = candidate["entity"]
            next if host.empty? || host == domain || host.end_with?(".#{domain}")
            next if attempted_hosts.include?(host) || Services::CompanyRelations.social_profile_host?(host)
            next if Services::CompanyRelations.ignore_external_host?(host)

            attempted_hosts << host
            attempts += 1
            url = "https://#{host}/"
            verify_response = begin
              env.http.get(url, headers: Support::HTML_HEADERS, follow_redirects: true)
            rescue OfflineCacheMissError
              raise
            rescue ScopeError, HttpError
              next
            end
            next unless verify_response.status.to_i.between?(200, 299)

            verification = Services::CompanyRelations.verify_related_domain(
              verify_response.body, host: host, company_names: company_names, official_domain: domain, entity: entity
            )
            next unless verification

            verification = verification.merge("request_url" => url, "source" => "public homepage verification")
            related_domains[host] ||= verification
            if entity
              key = Services::CompanyRelations.compact_name(entity["name"])
              verified_by_entity[key] = verification
            end
          end

          # 官方子域名（例如学习平台、企业加速器子站）直接来自官网自身链接。
          subdomains.each_value do |entry|
            host = entry["host"].to_s
            next if host.empty? || host == domain || !host.end_with?(".#{domain}")

            related_domains[host] ||= {
              "host" => host, "title" => entry["text"].to_s, "verification" => "official_subdomain",
              "company_mentioned" => true, "backlink" => true, "confidence" => 0.8,
              "source_page" => entry["source_page"], "request_url" => entry["url"]
            }
          end

          social_profiles = social_profiles.uniq { |profile| profile["url"] }.first(MAX_SOCIAL_PROFILES)
          emitted = 0

          entities.each do |entity|
            key = Services::CompanyRelations.compact_name(entity["name"])
            verification = verified_by_entity[key]
            url = entity["url"].to_s
            host = Services::Canonicalizer.host_of(url).to_s.downcase.sub(/\Awww\./, "")
            if verification && (host.empty? || host == domain || host.end_with?(".#{domain}"))
              entity = entity.merge("url" => "https://#{verification['host']}/", "domain" => verification["host"])
            end
            confidence = verification ? [entity["confidence"].to_f, verification["confidence"].to_f].max : entity["confidence"].to_f
            evidence = {
              "name" => entity["name"], "display_name" => entity["display_name"], "aliases" => entity["aliases"],
              "relation" => entity["relation"], "url" => entity["url"], "domain" => entity["domain"],
              "description" => entity["description"], "extractions" => entity["extractions"],
              "source_pages" => entity["source_pages"], "verification" => verification&.slice("verification", "title", "org_names"),
              "source" => "Official company website relation extraction",
              "note" => "Linked automatically from public company website structured data, links and text; confirm current product/brand relationship where needed."
            }.compact
            emit.call(build_result(
              target, status: "FOUND", kind: "brand_entity", title: entity["display_name"],
              url: entity["url"], profile_url: entity["url"], platform: "official_website",
              confidence: confidence, slug: "brand:#{key}", evidence: evidence,
              raw_meta: homepage_meta, tags: %w[company product brand graph]
            ))
            emitted += 1
          end

          related_domains.each_value do |verification|
            host = verification["host"].to_s
            next if host.empty?

            emit.call(build_result(
              target, status: "FOUND", kind: "related_domain", title: host,
              url: "https://#{host}/", profile_url: "https://#{host}/",
              platform: verification["verification"] == "official_subdomain" ? "official_subdomain" : "related_domain",
              confidence: verification["confidence"].to_f, slug: "domain:#{host}",
              evidence: {
                "domain" => host, "relation" => verification["verification"] == "official_subdomain" ? "official_subdomain" : "related_domain",
                "verification" => verification["verification"], "page_title" => verification["title"],
                "organization_names" => verification["org_names"], "company_mentioned" => verification["company_mentioned"],
                "backlink" => verification["backlink"], "request_url" => verification["request_url"],
                "source_page" => verification["source_page"], "source" => "Public homepage verification"
              }.compact,
              raw_meta: homepage_meta, tags: %w[company domain graph]
            ))
            emitted += 1
          end

          social_profiles.each do |profile|
            platform = profile["platform"].to_s
            handle = profile["handle"].to_s
            emit.call(build_result(
              target, status: "FOUND", kind: "social_profile",
              title: "#{profile['platform_label']} · #{handle}", url: profile["url"], profile_url: profile["url"],
              platform: platform, confidence: 0.86,
              slug: "social:#{platform}:#{Services::Company.slug(handle)}",
              evidence: {
                "platform" => platform, "handle" => handle, "url" => profile["url"],
                "source_page" => profile["source_page"], "source" => "Official company website social link",
                "note" => "Social profile linked from the official company website."
              }.compact,
              raw_meta: homepage_meta, tags: %w[company social graph]
            ))
            emitted += 1
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "brand_entity", title: "Company relations blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company relations]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "brand_entity", title: "Company relations request failed",
                                 probe_performed: true, tags: %w[company relations]))
        end

        private

        def company_names_for(org, html)
          names = [org.to_s.strip]
          nodes = Services::Company.json_ld_nodes(html)
          org_node = Services::Company.org_node(nodes)
          names << org_node["name"].to_s.strip if org_node && org_node["name"]
          title = Services::Company.html_title(html)
          first_title = title.split(/\s+[|\-–—]\s+/).first.to_s.strip
          names << first_title unless first_title.empty?
          names.reject(&:empty?).uniq
        end

        def prioritize_relation_pages(entries, final_url, domain)
          rows = Array(entries).filter_map do |entry|
            url = entry["url"].to_s
            next if url.empty? || url == final_url

            uri = begin
              URI.parse(url)
            rescue URI::InvalidURIError
              nil
            end
            next unless uri.is_a?(URI::HTTP) && uri.host
            host = uri.host.downcase.sub(/\Awww\./, "")
            next unless host == domain || host.end_with?(".#{domain}")

            priority = if uri.path.match?(%r{/(?:about|company|corporate|profile|group|enterprise|brand|ecosystem)}i)
                         0
                       elsif uri.path.match?(%r{/(?:product|products|equipment|platform|software|tool|service|solution)}i)
                         1
                       else
                         2
                       end
            [priority, url, entry]
          end
          seen = {}
          rows.sort_by { |priority, _url, _entry| priority }.filter_map do |_priority, url, entry|
            key = path_key(url)
            next if seen[key]

            seen[key] = true
            entry
          end
        end

        def path_key(url)
          uri = URI.parse(url.to_s)
          path = uri.path.to_s.downcase.sub(/\/+\z/, "").sub(/-new\z/, "")
          "#{uri.host.to_s.downcase.sub(/\Awww\./, '')}#{path}"
        rescue URI::InvalidURIError
          url.to_s
        end

        # 官网页面直接链接的外部域名优先进入验证队列；链接文字匹配已有实体时附带该实体。
        def build_external_domain_candidates(external_links, entities, official_domain)
          candidates = []
          Array(external_links).each do |link|
            host = link["host"].to_s
            next if host.empty? || host == official_domain || host.end_with?(".#{official_domain}")

            text = link["text"].to_s.strip
            entity = entities.find do |entry|
              compact = Services::CompanyRelations.compact_name(entry["name"])
              text_key = Services::CompanyRelations.compact_name(text)
              (!compact.empty? && !text_key.empty? && (compact == text_key || compact.include?(text_key) || text_key.include?(compact))) ||
                Array(entry["aliases"]).any? { |alias_name| alias_name.casecmp(text).zero? }
            end
            next unless entity

            candidates << { "host" => host, "entity" => entity, "source" => "linked_from_official_website" }
          end
          candidates.uniq { |entry| entry["host"] }
        end

        # 对所有实体先生成首选的 .com / 缩短名称 .com 候选，再生成区域 TLD 候选；
        # 这样单次扫描的域名验证请求预算会优先覆盖全部实体。
        def build_guessed_domain_candidates(entities, official_domain)
          primary = []
          secondary = []
          entities.sort_by { |entity| -domain_guess_priority(entity) }.each do |entity|
            hosts = Services::CompanyRelations.entity_domain_candidates(entity, official_domain: official_domain)
            hosts.each do |host|
              candidate = { "host" => host, "entity" => entity, "source" => "entity_name_candidate" }
              host.end_with?(".com") ? primary << candidate : secondary << candidate
            end
          end
          (primary + secondary).uniq { |entry| [entry["host"], Services::CompanyRelations.compact_name(entry.dig("entity", "name"))] }
        end

        # 域名验证预算优先投向更像独立品牌/产品的实体：结构化数据、带缩写、CamelCase 或短名称。
        def domain_guess_priority(entity)
          name = entity["name"].to_s
          score = entity["confidence"].to_f
          score += 0.15 if Array(entity["aliases"]).any? { |alias_name| alias_name.to_s.match?(/\A[A-Z]{2,8}\z/) }
          score += 0.12 if name.match?(/[a-z][A-Z]/) || name.match?(/[A-Z]{2,}/)
          score += 0.05 if Services::Company.company_tokens(name).length <= 2
          score += 0.1 if Array(entity["extractions"]).include?("json_ld")
          score
        end
      end
    end
  end
end
