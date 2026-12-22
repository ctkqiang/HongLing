# frozen_string_literal: true

module HongLing
  module Correlation
    # 把规范化结果转换为统一的实体-关系图。
    #
    # 设计原则：
    # * 只有 FOUND 结果会生成或扩展实体；GATED_MANUAL 只是人工入口，不能污染已确认图谱；
    # * 节点类型严格限定为 Username、Profile、Domain、Subdomain、IP、ASN、Repo、Org、Phone；
    #   边类型限定为 HAS_PROFILE、RESOLVES_TO、HOSTED_IN、MENTIONS、RELATED_TO，具体语义放在 label；
    # * 同一跨平台用户名形成以 Username 为中心的 HAS_PROFILE 星形结构，档案的博客、公司、
    #   Twitter、公开邮箱与 Gravatar 关联账号会进一步连接到 Domain、Org、Username 或其它 Profile，
    #   形成“私家侦探式”的线索串联，而不是互不相关的扫描结果列表。
    class GraphBuilder
      SOCIAL_PLATFORMS_WITH_WEBSITE = %w[github gitlab github_org].freeze

      def initialize(seed:, results:)
        @seed = seed
        @results = results
      end

      def build
        @graph = Models::Graph.new
        add_seed_nodes
        @results.each do |result|
          next unless result.found?

          add_result(result)
        end
        @graph
      end

      private

      def add_seed_nodes
        @seed_username_id = @seed.username ? ensure_username!(@seed.username, seed_label: @seed.username) : nil
        @seed_domain = seed_domain_name
        @seed_domain_id = @seed_domain ? ensure_domain!(@seed_domain, seed: true) : nil
        @seed_org_id = @seed.org ? ensure_org!(@seed.org, seed: true) : nil
        if @seed.asn
          @seed_asn_id = ensure_asn!(@seed.asn, label: @seed.asn)
        end
        ensure_phone!(@seed.phone, seed: true) if @seed.phone
      end

      # 由免费邮箱推导出的域名（例如 gmail.com）不建立种子 Domain 节点，避免把邮件服务商误当成调查对象资产。
      def seed_domain_name
        return nil if @seed.domain.nil?
        return nil if @seed.domain_derived? && @seed.free_mail_domain?

        @seed.domain
      end

      def add_result(result)
        case result.kind.to_s
        when "profile", "org_profile" then add_profile(result)
        when "company_info", "company_record" then add_company_info(result)
        when "employee_lead" then add_employee_lead(result)
        when "person_profile" then add_person_profile(result)
        when "brand_entity" then add_brand_entity(result)
        when "related_domain" then add_related_domain(result)
        when "social_profile" then add_social_profile(result)
        when "attack_surface" then add_attack_surface(result)
        when "host_exposure" then add_host_exposure(result)
        when "web_asset" then add_web_asset(result)
        when "repo" then add_repo(result)
        when "subdomain" then add_subdomain(result)
        when "dns_record" then add_dns_record(result)
        when "domain_whois" then add_whois(result)
        when "archive" then add_archive(result)
        when "ip_network" then add_ip_network(result)
        when "ip_asn" then add_ip_asn(result)
        when "asn" then add_asn(result)
        when "phone_info" then add_phone_info(result)
        when "breach", "email_format", "manual", "discovery", "other"
          # 声明式收集器可能直接产出带 profile_url 的用户名发现，这里仍然按档案连接。
          add_profile(result) if result.target_type == "username" && !result.profile_url.to_s.empty? && !result.platform.to_s.empty?
        end
      end

      def add_profile(result)
        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        return if url.empty?

        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        platform = platform.downcase
        return if platform.empty?

        pid = "profile:#{platform}:#{Services::Canonicalizer.normalize_profile_url(url)}"
        @graph.add_node(
          id: pid, type: "Profile", label: result.title.to_s.empty? ? url : result.title,
          attributes: {
            "platform" => platform, "url" => url, "kind" => result.kind, "source" => result.source,
            "category" => result.category, "confidence" => result.confidence
          }.merge(result.kind == "org_profile" ? { "owner_type" => "org" } : {})
        )

        case result.target_type
        when "username"
          uid = ensure_username!(result.target_value)
          @graph.add_edge(
            src: uid, dst: pid, type: "HAS_PROFILE", label: profile_edge_label(result, platform),
            confidence: result.confidence, evidence: { "source" => result.source, "category" => result.category, "platform" => platform }
          )
        when "org"
          oid = ensure_org!(result.target_value)
          if oid
            @graph.add_edge(
              src: oid, dst: pid, type: "HAS_PROFILE", label: "organisation_profile",
              confidence: result.confidence, evidence: { "source" => result.source, "platform" => platform }
            )
          end
        end

        link_profile_evidence(result, pid, platform, url)
      end

      # 公司档案/注册记录：把官网、社交账号、员工数、注册号等公开属性合并到种子 Org 节点，
      # 并在存在官网时建立 Org -> Domain 的 official_website 关联边。
      def add_company_info(result)
        org_id = ensure_org!(result.target_value)
        return unless org_id

        evidence = result.evidence || {}
        attributes = {}
        %w[
          website linkedin_url linkedin_company_id github_org x_username employees followers industry
          company_size founded headquarters legal_name jurisdiction registered_as entity_status
          registration_status lei official_website
        ].each do |key|
          value = evidence[key]
          next if value.nil? || value.to_s.strip.empty?

          attributes["company_#{key}"] = value
        end
        @graph.add_node(id: org_id, type: "Org", label: @seed.org || result.title, attributes: attributes) unless attributes.empty?

        website = (evidence["website"] || evidence["official_website"]).to_s.strip
        host = Services::Canonicalizer.domain(website)
        return unless host

        did = ensure_domain!(host)
        @graph.add_edge(
          src: org_id, dst: did, type: "MENTIONS", label: "official_website",
          confidence: 0.85, evidence: { "website" => website, "source" => result.source }
        )
      end

      # 公开员工线索：建立 Profile 节点，并以 RELATED_TO(public_employee_lead) 连接到种子 Org；
      # 与 org_profile 的 HAS_PROFILE 区分开，明确表示这是“可能任职/公开关联”的人工线索。
      def add_employee_lead(result)
        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        return if url.empty?

        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        platform = platform.downcase
        evidence = result.evidence || {}
        pid = "profile:#{platform}:#{Services::Canonicalizer.normalize_profile_url(url)}"
        @graph.add_node(
          id: pid, type: "Profile", label: result.title.to_s.empty? ? url : result.title,
          attributes: {
            "platform" => platform, "url" => url, "kind" => result.kind, "source" => result.source,
            "category" => result.category, "confidence" => result.confidence,
            "company" => evidence["company"], "role" => evidence["role"] || evidence["job_title"],
            "affiliation" => "public_employee_lead"
          }.compact
        )
        company = result.target_value.to_s.strip.empty? ? evidence["company"].to_s : result.target_value.to_s
        oid = ensure_org!(company)
        return unless oid

        confidence = @seed.org && org_key(@seed.org) == org_key(evidence["company"].to_s) ? 0.8 : 0.65
        @graph.add_edge(
          src: pid, dst: oid, type: "RELATED_TO", label: "public_employee_lead", confidence: confidence,
          evidence: { "source" => result.source, "platform" => platform }.merge(evidence.slice("role", "job_title", "company")).compact
        )
      end

      # 员工线索后续调查发现的公开档案：建立 Profile 节点并连接到公司 Org，若存在同名员工线索则补充可能同一人边。
      def add_person_profile(result)
        evidence = result.evidence || {}
        company = evidence["company"].to_s.strip
        company = result.target_value.to_s.strip if company.empty?
        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        return if url.empty?

        platform = result.platform.to_s.empty? ? "web" : result.platform.to_s.downcase
        pid = "profile:#{platform}:#{Services::Canonicalizer.normalize_profile_url(url)}"
        lead_name = evidence["lead_name"].to_s.strip
        lead_name = result.title.to_s.strip if lead_name.empty?
        @graph.add_node(
          id: pid, type: "Profile", label: lead_name,
          attributes: {
            "platform" => platform, "url" => url, "kind" => result.kind, "source" => result.source,
            "company" => company, "role" => evidence["job_title"], "lead_name" => lead_name,
            "affiliation" => "person_followup"
          }.compact
        )
        company_id = ensure_org!(company)
        if company_id
          @graph.add_edge(
            src: company_id, dst: pid, type: "RELATED_TO", label: "public_person_profile",
            confidence: result.confidence,
            evidence: { "source" => result.source, "lead_name" => lead_name, "role" => evidence["job_title"], "url" => url, "query" => evidence["query"] }.compact
          )
        end
        lead_node = @graph.nodes.values.find do |node|
          next false unless node.type == "Profile" && node.attributes["affiliation"] == "public_employee_lead"
          next false unless Services::PersonFollowup.same_name?(node.label.to_s, lead_name)

          company.empty? || node.attributes["company"].to_s.empty? || Services::PersonFollowup.same_name?(node.attributes["company"].to_s, company)
        end
        return unless lead_node

        @graph.add_edge(
          src: lead_node.id, dst: pid, type: "RELATED_TO", label: "possible_same_person",
          confidence: 0.65, evidence: { "lead_name" => lead_name, "url" => url }
        )
      end

      # 产品/品牌/关联机构：以 Org 节点保存（attributes.entity_role 标记角色），
      # 与种子公司 Org 建立 RELATED_TO 边，并把实体链接指向的域名加入图谱。
      def add_brand_entity(result)
        evidence = result.evidence || {}
        name = (evidence["name"] || result.title).to_s.strip
        return if name.empty?

        company_id = ensure_org!(result.target_value)
        return unless company_id

        key = org_key(name)
        self_key = org_key(@seed.org)
        return if key == self_key && @seed.org

        brand_id = ensure_org!(name)
        return if brand_id.nil? || brand_id == company_id

        @graph.add_node(
          id: brand_id, type: "Org", label: evidence["display_name"] || name,
          attributes: {
            "entity_role" => "brand_or_product",
            "aliases" => Array(evidence["aliases"]),
            "relation" => evidence["relation"],
            "url" => result.profile_url.to_s.empty? ? result.url : result.profile_url,
            "description" => evidence["description"],
            "source" => result.source
          }.compact
        )
        relation = evidence["relation"].to_s.empty? ? "associated_entity" : evidence["relation"].to_s
        @graph.add_edge(
          src: company_id, dst: brand_id, type: "RELATED_TO", label: relation,
          confidence: result.confidence,
          evidence: {
            "source" => result.source, "aliases" => Array(evidence["aliases"]),
            "extractions" => Array(evidence["extractions"]), "verification" => evidence["verification"]
          }.compact
        )

        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        host = Services::Canonicalizer.domain(url)
        return if host.to_s.empty?

        did = ensure_domain!(host)
        @graph.add_edge(
          src: brand_id, dst: did, type: "MENTIONS", label: "product_website",
          confidence: result.confidence, evidence: { "url" => url, "source" => result.source }
        )
        if evidence["domain"].to_s == host
          @graph.add_edge(
            src: company_id, dst: did, type: "RELATED_TO", label: "brand_website",
            confidence: result.confidence, evidence: { "entity" => name, "source" => result.source }
          )
        end
      end

      # 关联域名（官方子域名或经官网互证的产品/关联机构域名）：Domain 节点 + 公司 Org RELATED_TO 边。
      def add_related_domain(result)
        evidence = result.evidence || {}
        host = (evidence["domain"] || result.title).to_s.downcase.strip
        return if host.empty?

        company_id = ensure_org!(result.target_value)
        return unless company_id

        did = ensure_domain!(host)
        @graph.add_node(
          id: did, type: "Domain", label: host,
          attributes: {
            "relation" => evidence["relation"] || "related_domain",
            "verification" => evidence["verification"],
            "page_title" => evidence["page_title"]
          }.compact
        )
        @graph.add_edge(
          src: company_id, dst: did, type: "RELATED_TO",
          label: evidence["relation"].to_s.empty? ? "related_domain" : evidence["relation"].to_s,
          confidence: result.confidence,
          evidence: evidence.slice("verification", "company_mentioned", "backlink", "source").compact
        )
      end

      # 官方社交账号：Profile 节点 + 公司 Org RELATED_TO(official_social_account) 边。
      def add_social_profile(result)
        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        return if url.empty?

        company_id = ensure_org!(result.target_value)
        return unless company_id

        platform = result.platform.to_s.downcase
        platform = "social" if platform.empty?
        pid = "profile:#{platform}:#{Services::Canonicalizer.normalize_profile_url(url)}"
        @graph.add_node(
          id: pid, type: "Profile", label: result.title.to_s.empty? ? url : result.title,
          attributes: {
            "platform" => platform, "url" => url, "kind" => "social_profile",
            "handle" => result.evidence["handle"], "source" => result.source,
            "affiliation" => "official_social_account"
          }.compact
        )
        @graph.add_edge(
          src: company_id, dst: pid, type: "RELATED_TO", label: "official_social_account",
          confidence: result.confidence,
          evidence: { "platform" => platform, "handle" => result.evidence["handle"], "source" => result.source }.compact
        )
      end

      # 外部资产汇总：公司 Org -> 官方域名 Domain -> 子域名/公网 IP，把资产发现结果连入同一张图。
      def add_attack_surface(result)
        evidence = result.evidence || {}
        domain = evidence["domain"].to_s.downcase.strip
        return if domain.empty?

        company_id = ensure_org!(result.target_value)
        did = ensure_domain!(domain)
        @graph.add_edge(
          src: company_id, dst: did, type: "RELATED_TO", label: "external_asset_domain",
          confidence: 0.8, evidence: { "source" => result.source, "subdomains" => evidence["subdomains_count"], "ips" => evidence["ips_count"] }
        ) if company_id
        Array(evidence["subdomains"]).each do |host|
          host = host.to_s.downcase
          next unless host.end_with?(".#{domain}")

          sid = ensure_subdomain!(host)
          @graph.add_edge(src: did, dst: sid, type: "RELATED_TO", label: "discovered_subdomain", confidence: 0.8, evidence: { "source" => result.source })
        end
        Array(evidence["exposed_ip_assets"]).each do |asset|
          next unless asset.is_a?(Hash)

          ip = asset["ip"].to_s
          next unless Services::Canonicalizer.ip?(ip)

          iid = ensure_ip!(ip)
          @graph.add_node(
            id: iid, type: "IP", label: ip,
            attributes: {
              "ports" => Array(asset["ports"]), "cpes" => Array(asset["cpes"]),
              "vulns" => Array(asset["vulns"]), "hostnames" => Array(asset["hostnames"])
            }.compact
          )
          @graph.add_edge(src: did, dst: iid, type: "RELATED_TO", label: "observed_infrastructure", confidence: 0.75, evidence: { "source" => result.source })
        end
      end

      # 单个 IP 暴露面记录合并到 IP 节点并连到对应公司域名。
      def add_host_exposure(result)
        evidence = result.evidence || {}
        ip = evidence["ip"].to_s
        return unless Services::Canonicalizer.ip?(ip)

        iid = ensure_ip!(ip)
        @graph.add_node(
          id: iid, type: "IP", label: ip,
          attributes: {
            "ports" => Array(evidence["ports"]), "cpes" => Array(evidence["cpes"]),
            "vulns" => Array(evidence["vulns"]), "hostnames" => Array(evidence["hostnames"]),
            "tags" => Array(evidence["tags"])
          }.compact
        )
        domain = evidence["domain"].to_s.downcase.strip
        return if domain.empty?

        did = ensure_domain!(domain)
        @graph.add_edge(src: did, dst: iid, type: "RELATED_TO", label: "observed_infrastructure", confidence: result.confidence, evidence: { "source" => result.source })
      end

      # urlscan 等公开扫描到的网页资产：连到页面所在域名与公司 Org。
      def add_web_asset(result)
        url = result.url.to_s.empty? ? result.profile_url.to_s : result.url.to_s
        host = Services::Canonicalizer.domain(url)
        return if host.to_s.empty?

        company_id = ensure_org!(result.target_value)
        did = ensure_domain!(host)
        @graph.add_edge(
          src: company_id, dst: did, type: "RELATED_TO", label: "scanned_web_asset",
          confidence: result.confidence, evidence: { "url" => url, "source" => result.source }
        ) if company_id
        gateway = result.evidence["ip"].to_s
        return unless Services::Canonicalizer.ip?(gateway)

        iid = ensure_ip!(gateway)
        @graph.add_edge(src: did, dst: iid, type: "RESOLVES_TO", label: "urlscan_observed", confidence: 0.75, evidence: { "source" => result.source })
      end

      # 社交清单里的常规档案使用空 label；Gravatar 账号反查等特殊来源保留稳定标签便于差异与 TUI 分组。
      def profile_edge_label(result, platform)
        return "gravatar_linked_handle" if result.source.to_s == "gravatar" && platform == "gravatar"

        ""
      end

      def link_profile_evidence(result, pid, platform, profile_url)
        evidence = result.evidence || {}
        platform_host = Services::Canonicalizer.host_of(profile_url)

        blog = (evidence["blog"] || evidence["website"]).to_s.strip
        unless blog.empty?
          normalized_blog = blog.include?("://") ? blog : "https://#{blog}"
          host = Services::Canonicalizer.domain(normalized_blog)
          if host && host != platform_host && host != "github.com"
            did = ensure_domain!(host)
            if @seed_domain && host == @seed_domain
              @graph.add_edge(src: pid, dst: did, type: "MENTIONS", label: "profile_website", confidence: 0.9, evidence: { "blog" => blog, "source" => result.source })
            elsif @seed_domain && host.end_with?(".#{@seed_domain}")
              @graph.add_edge(src: pid, dst: did, type: "MENTIONS", label: "profile_website", confidence: 0.85, evidence: { "blog" => blog, "source" => result.source })
            else
              @graph.add_edge(src: pid, dst: did, type: "RELATED_TO", label: "profile_website", confidence: 0.6, evidence: { "blog" => blog, "source" => result.source })
            end
          end
        end

        company = evidence["company"].to_s.strip.sub(/\A@/, "")
        unless company.empty?
          oid = ensure_org!(company)
          if oid
            confidence = @seed.org && org_key(@seed.org) == org_key(company) ? 0.85 : 0.65
            @graph.add_edge(src: pid, dst: oid, type: "RELATED_TO", label: "affiliated_org", confidence: confidence, evidence: { "company" => company, "source" => result.source })
          end
        end

        twitter = evidence["twitter_username"].to_s.strip.sub(/\A@/, "")
        unless twitter.empty?
          if @seed.username && twitter.casecmp(@seed.username).zero?
            @graph.add_edge(src: pid, dst: @seed_username_id, type: "RELATED_TO", label: "same_handle_as_seed", confidence: 0.8, evidence: { "handle" => twitter, "source" => result.source })
          else
            tw_id = ensure_plain_username!(twitter)
            @graph.add_edge(src: pid, dst: tw_id, type: "RELATED_TO", label: "twitter_username", confidence: 0.75, evidence: { "handle" => twitter, "source" => result.source })
          end
        end

        email = Services::Canonicalizer.email(evidence["email"])
        if email
          host = email.split("@", 2).last
          did = ensure_domain!(host)
          if @seed.email && email == @seed.email
            @graph.add_edge(src: pid, dst: did, type: "MENTIONS", label: "seed_email_matches", confidence: 0.95, evidence: { "email" => email, "source" => result.source })
          else
            @graph.add_edge(src: pid, dst: did, type: "MENTIONS", label: "public_email", confidence: 0.7, evidence: { "email" => email, "source" => result.source })
          end
        end

        link_gravatar_accounts(pid, pid, evidence, result) if platform == "gravatar" && evidence["accounts"].is_a?(Array)

        # GitLab 等档案若在证据里带有真实公开邮箱，同样建立 MENTIONS 边。
        public_email = Services::Canonicalizer.email(evidence["public_email"])
        if public_email && email.nil?
          did = ensure_domain!(public_email.split("@", 2).last)
          @graph.add_edge(src: pid, dst: did, type: "MENTIONS", label: "public_email", confidence: 0.7, evidence: { "email" => public_email, "source" => result.source })
        end
      end

      def link_gravatar_accounts(gravatar_pid, _unused, evidence, result)
        evidence["accounts"].each do |account|
          next unless account.is_a?(Hash)

          account_url = account["url"].to_s
          next unless account_url.match?(%r{\Ahttps?://}i)

          platform = account["shortname"].to_s.downcase
          platform = "linked" if platform.empty?
          aid = "profile:#{platform}:#{Services::Canonicalizer.normalize_profile_url(account_url)}"
          username = account["username"].to_s
          verified = account["verified"] == true
          @graph.add_node(
            id: aid, type: "Profile", label: platform == "linked" ? account_url : "#{platform}: #{username}",
            attributes: { "platform" => platform, "url" => account_url, "linked_from" => "gravatar", "verified" => verified }
          )
          @graph.add_edge(
            src: gravatar_pid, dst: aid, type: "RELATED_TO", label: "linked_account",
            confidence: verified ? 0.85 : 0.7, evidence: { "shortname" => platform, "username" => username, "source" => "gravatar" }
          )

          if @seed.username && !username.empty? && username.casecmp(@seed.username).zero?
            @graph.add_edge(
              src: @seed_username_id, dst: aid, type: "HAS_PROFILE", label: "gravatar_linked_handle",
              confidence: verified ? 0.82 : 0.7, evidence: { "source" => "gravatar", "matched_handle" => username }
            )
          end

          domain = Services::Canonicalizer.domain(account["domain"])
          next unless domain && @seed_domain

          if domain == @seed_domain
            did = ensure_domain!(domain)
            @graph.add_edge(src: gravatar_pid, dst: did, type: "MENTIONS", label: "gravatar_account_domain", confidence: 0.75, evidence: { "shortname" => platform, "source" => "gravatar" })
          elsif domain.end_with?(".#{@seed_domain}")
            did = ensure_domain!(domain)
            @graph.add_edge(src: gravatar_pid, dst: did, type: "MENTIONS", label: "gravatar_account_domain", confidence: 0.7, evidence: { "shortname" => platform, "source" => "gravatar" })
          end
        end
      end

      def add_repo(result)
        url = result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s
        return if url.empty?

        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        rid = "repo:#{platform.downcase}:#{Services::Canonicalizer.normalize_profile_url(url)}"
        evidence = result.evidence || {}
        @graph.add_node(
          id: rid, type: "Repo", label: result.title.to_s.empty? ? url : result.title,
          attributes: {
            "platform" => platform.downcase, "url" => url, "language" => evidence["language"],
            "stars" => evidence["stargazers_count"] || evidence["star_count"], "source" => result.source
          }.compact
        )

        owner_id = if result.target_type == "username"
                     ensure_username!(result.target_value)
                   elsif result.target_type == "org"
                     ensure_org!(result.target_value)
                   end
        if owner_id
          @graph.add_edge(
            src: owner_id, dst: rid, type: "RELATED_TO", label: "owns_repo",
            confidence: [result.confidence, 0.9].min, evidence: { "source" => result.source, "platform" => platform.downcase }
          )
        end

        homepage = evidence["homepage"].to_s.strip
        unless homepage.empty?
          normalized = homepage.include?("://") ? homepage : "https://#{homepage}"
          host = Services::Canonicalizer.domain(normalized)
          if host && host != platform_host(platform, url)
            did = ensure_domain!(host)
            if @seed_domain && (host == @seed_domain || host.end_with?(".#{@seed_domain}"))
              @graph.add_edge(src: rid, dst: did, type: "MENTIONS", label: "homepage", confidence: 0.8, evidence: { "homepage" => homepage, "source" => result.source })
            else
              @graph.add_edge(src: rid, dst: did, type: "RELATED_TO", label: "homepage", confidence: 0.6, evidence: { "homepage" => homepage, "source" => result.source })
            end
          end
        end

        text = [evidence["description"], *Array(evidence["topics"])].compact.join(" ").downcase
        return if text.empty?

        if @seed_domain && text.include?(@seed_domain)
          did = ensure_domain!(@seed_domain)
          @graph.add_edge(src: rid, dst: did, type: "MENTIONS", label: "repo_description", confidence: 0.7, evidence: { "source" => result.source })
        end
        if @seed.username && @seed.username.length >= 3 && text.include?(@seed.username.downcase)
          @graph.add_edge(src: rid, dst: @seed_username_id, type: "MENTIONS", label: "repo_description", confidence: 0.7, evidence: { "source" => result.source })
        end
      end

      def add_subdomain(result)
        host = (result.evidence["host"] || result.target_value).to_s.downcase
        return if host.empty?

        sid = ensure_subdomain!(host)
        if @seed_domain_id
          label = result.source.to_s == "crt.sh" ? "certificate_transparency" : "passive_dns"
          @graph.add_edge(src: @seed_domain_id, dst: sid, type: "RELATED_TO", label: label, confidence: 0.85, evidence: { "source" => result.source })
        end
        ip = result.evidence["ip"].to_s
        return if ip.empty? || !Services::Canonicalizer.ip?(ip)

        iid = ensure_ip!(ip)
        @graph.add_edge(src: sid, dst: iid, type: "RESOLVES_TO", label: "passive_dns", confidence: 0.8, evidence: { "provider" => result.evidence["provider"], "source" => result.source })
      end

      def add_dns_record(result)
        evidence = result.evidence || {}
        type = evidence["record_type"].to_s.upcase
        case type
        when "A", "AAAA"
          ip = (evidence["ip"] || evidence["value"]).to_s
          return unless Services::Canonicalizer.ip?(ip)

          host = (evidence["host"] || result.target_value).to_s.downcase
          source_id = nil
          if @seed_domain && host == @seed_domain
            source_id = @seed_domain_id
          elsif @seed_domain && host.end_with?(".#{@seed_domain}")
            sid = ensure_subdomain!(host)
            @graph.add_edge(src: @seed_domain_id, dst: sid, type: "RELATED_TO", label: "discovered_subdomain", confidence: 0.85, evidence: { "source" => result.source })
            source_id = sid
          elsif !host.empty?
            source_id = ensure_domain!(host)
          end
          return unless source_id

          iid = ensure_ip!(ip)
          @graph.add_edge(
            src: source_id, dst: iid, type: "RESOLVES_TO", label: type, confidence: 0.95,
            evidence: { "source" => result.source, "resolution" => (result.source == "dns_resolve" ? "discovered_subdomain" : "seed_domain") }
          )
        when "NS"
          ns = (evidence["nameserver"] || evidence["value"]).to_s
          return if ns.empty? || @seed_domain_id.nil?

          nid = ensure_domain!(ns)
          @graph.add_edge(src: @seed_domain_id, dst: nid, type: "RELATED_TO", label: "nameserver", confidence: 0.9, evidence: { "source" => result.source })
        when "CNAME"
          target = (evidence["cname"] || evidence["value"]).to_s
          return if target.empty? || @seed_domain_id.nil?

          tid = ensure_domain!(target)
          @graph.add_edge(src: @seed_domain_id, dst: tid, type: "RELATED_TO", label: "cname", confidence: 0.85, evidence: { "source" => result.source })
        when "SOA"
          mname = (evidence["mname"] || evidence["value"]).to_s
          return if mname.empty? || @seed_domain_id.nil?

          mid = ensure_domain!(mname)
          @graph.add_edge(src: @seed_domain_id, dst: mid, type: "RELATED_TO", label: "soa_mname", confidence: 0.7, evidence: { "source" => result.source })
        when "MX"
          mx = (evidence["mx_host"] || evidence["value"]).to_s
          return if mx.empty? || @seed_domain_id.nil?

          mxid = ensure_domain!(mx)
          @graph.add_edge(src: @seed_domain_id, dst: mxid, type: "RELATED_TO", label: "mx", confidence: 0.9, evidence: { "preference" => evidence["preference"], "source" => result.source })
          provider = evidence["provider"].to_s
          # 未识别的邮件服务商在证据里会退化成 MX 主机名本身（含点号），这种情况只保留 MX 边，不虚构 Org 节点。
          if !provider.empty? && provider != mx && provider != @seed_domain && !provider.include?(".")
            oid = ensure_org!(provider)
            @graph.add_edge(src: @seed_domain_id, dst: oid, type: "RELATED_TO", label: "mail_provider", confidence: 0.85, evidence: { "provider" => provider, "source" => result.source }) if oid
          end
        when "SPF"
          return if @seed_domain_id.nil?

          Array(evidence["includes"]).each do |domain|
            did = ensure_domain!(domain.to_s)
            @graph.add_edge(src: @seed_domain_id, dst: did, type: "RELATED_TO", label: "spf_include", confidence: 0.85, evidence: { "source" => result.source })
          end
          provider = evidence["provider"].to_s
          if !provider.empty?
            oid = ensure_org!(provider)
            @graph.add_edge(src: @seed_domain_id, dst: oid, type: "RELATED_TO", label: "spf_provider", confidence: 0.8, evidence: { "provider" => provider, "source" => result.source }) if oid
          end
        when "DMARC"
          node = @graph.node(@seed_domain_id || "")
          if node
            node.attributes["dmarc_policy"] = evidence["policy"]
            node.attributes["dmarc_record"] = evidence["record"]
          end
        end
      end

      def add_whois(result)
        did = @seed_domain_id || ensure_domain!(result.target_value)
        node = @graph.node(did)
        if node
          evidence = result.evidence || {}
          node.attributes["handle"] = evidence["handle"] if evidence["handle"]
          node.attributes["statuses"] = evidence["statuses"] if evidence["statuses"]
          node.attributes["events"] = evidence["events"] if evidence["events"]
          node.attributes["registrar"] = evidence["registrar"] if evidence["registrar"]
          Array(evidence["nameservers"]).each do |ns|
            nid = ensure_domain!(ns.to_s)
            @graph.add_edge(src: did, dst: nid, type: "RELATED_TO", label: "nameserver", confidence: 0.9, evidence: { "source" => result.source })
          end
          registrar = evidence["registrar"].to_s
          if !registrar.empty?
            oid = ensure_org!(registrar)
            @graph.add_edge(src: did, dst: oid, type: "RELATED_TO", label: "registrar", confidence: 0.85, evidence: { "source" => result.source }) if oid
          end
        else
          Array((result.evidence || {})["nameservers"]).each do |ns|
            nid = ensure_domain!(ns.to_s)
            @graph.add_edge(src: did, dst: nid, type: "RELATED_TO", label: "nameserver", confidence: 0.9, evidence: { "source" => result.source })
          end
        end
      end

      def add_archive(result)
        did = @seed_domain_id || ensure_domain!(result.target_value)
        node = @graph.node(did)
        return unless node

        node.attributes["archives_count"] = node.attributes["archives_count"].to_i + 1
        node.attributes["latest_archive_url"] = result.url if result.url && !result.url.empty?
        archived_at = result.evidence["archived_at"]
        node.attributes["latest_archive_at"] = archived_at if archived_at && (node.attributes["latest_archive_at"].nil? || archived_at.to_s > node.attributes["latest_archive_at"].to_s)
      end

      def add_ip_network(result)
        evidence = result.evidence || {}
        ip = (evidence["ip"] || result.target_value).to_s
        return unless Services::Canonicalizer.ip?(ip)

        iid = ensure_ip!(ip)
        node = @graph.node(iid)
        if node
          %w[network_name cidr country registrant start_address end_address handle].each do |key|
            node.attributes[key] = evidence[key] if evidence[key] && node.attributes[key].nil?
          end
        end
        registrant = evidence["registrant"].to_s
        return if registrant.empty?

        oid = ensure_org!(registrant)
        @graph.add_edge(src: iid, dst: oid, type: "RELATED_TO", label: "network_registrant", confidence: 0.75, evidence: { "source" => result.source }) if oid
      end

      def add_ip_asn(result)
        evidence = result.evidence || {}
        ip = (result.target_value.to_s.empty? ? evidence["ip"] : result.target_value).to_s
        return unless Services::Canonicalizer.ip?(ip)

        iid = ensure_ip!(ip)
        node = @graph.node(iid)
        if node
          node.attributes["hosting_tags"] = Array(evidence["hosting_tags"]).uniq unless Array(evidence["hosting_tags"]).empty?
          node.attributes["country"] = evidence["country"] if evidence["country"]
          node.attributes["city"] = evidence["city"] if evidence["city"]
          node.attributes["asn"] = evidence["asn"] if evidence["asn"]
          node.attributes["hostname"] = evidence["hostname"] if evidence["hostname"]
        end

        asn = evidence["asn"].to_s
        org = (evidence["org"] || evidence["isp"]).to_s
        if !asn.empty?
          aid = ensure_asn!(asn, label: asn, org: org, country: evidence["country_code"])
          @graph.add_edge(
            src: iid, dst: aid, type: "HOSTED_IN", label: "announced_by", confidence: result.confidence,
            evidence: { "source" => result.source, "provider" => evidence["provider"] }
          )
          if !org.empty?
            oid = ensure_org!(org)
            @graph.add_edge(src: aid, dst: oid, type: "RELATED_TO", label: "operated_by", confidence: 0.75, evidence: { "source" => result.source }) if oid
          end
        elsif !org.empty?
          oid = ensure_org!(org)
          @graph.add_edge(src: iid, dst: oid, type: "HOSTED_IN", label: "hosted_by", confidence: 0.7, evidence: { "source" => result.source }) if oid
        end
      end

      def add_asn(result)
        evidence = result.evidence || {}
        asn = (evidence["asn"] || result.target_value).to_s.upcase
        return if asn.empty?

        name = evidence["name"].to_s
        aid = ensure_asn!(asn, label: [asn, name].reject(&:empty?).join(" "), org: evidence["org"], country: evidence["country"])
        node = @graph.node(aid)
        if node
          node.attributes["prefix_count"] = evidence["prefix_count"] if evidence["prefix_count"]
          node.attributes["handle"] = evidence["handle"] if evidence["handle"]
          node.attributes["hosting_tags"] = Array(evidence["hosting_tags"]).uniq unless Array(evidence["hosting_tags"]).empty?
        end
        org = (evidence["org"] || name).to_s
        return if org.empty?

        oid = ensure_org!(org)
        @graph.add_edge(src: aid, dst: oid, type: "RELATED_TO", label: "registered_org", confidence: 0.85, evidence: { "source" => result.source }) if oid
      end

      # 电话号码节点保存离线解析出的国家、运营商、城市与号码类型；同一 E.164 会合并种子节点属性。
      def add_phone_info(result)
        evidence = result.evidence || {}
        e164 = (evidence["e164"] || result.target_value).to_s
        return if e164.empty?

        attributes = evidence.slice(
          "e164", "valid", "country_code", "dial", "iso2", "country", "country_zh",
          "national_number", "international_format", "line_type", "line_type_zh",
          "carrier", "carrier_zh", "carrier_code", "mobile_prefix", "area_code", "city", "city_zh"
        ).compact
        ensure_phone!(e164, attributes: attributes.merge("source" => result.source, "category" => result.category))
      end

      def ensure_username!(handle, seed_label: nil)
        text = handle.to_s.strip
        id = "username:#{text.downcase}"
        label = seed_label || (@seed.username && text.casecmp(@seed.username).zero? ? @seed.username : text)
        @graph.add_node(id: id, type: "Username", label: label, attributes: (@seed.username && text.casecmp(@seed.username).zero? ? { "seed" => true } : {}))
        if @seed_username_id && id != @seed_username_id
          @graph.add_edge(src: @seed_username_id, dst: id, type: "RELATED_TO", label: "handle_variant", confidence: 0.8, evidence: { "handle" => text })
        end
        id
      end

      # 仅创建独立 Username 节点，不自动建立 handle_variant 边；用于 Twitter 等“另有其名”的线索。
      def ensure_plain_username!(handle)
        text = handle.to_s.strip
        id = "username:#{text.downcase}"
        @graph.add_node(id: id, type: "Username", label: text, attributes: {})
        id
      end

      def ensure_domain!(host, seed: false)
        normalized = Services::Canonicalizer.domain(host) || host.to_s.downcase.strip
        id = "domain:#{normalized}"
        attributes = seed ? { "seed" => true } : {}
        @graph.add_node(id: id, type: "Domain", label: normalized, attributes: attributes)
        id
      end

      def ensure_subdomain!(host)
        normalized = host.to_s.downcase.sub(/\.\z/, "")
        id = "subdomain:#{normalized}"
        @graph.add_node(id: id, type: "Subdomain", label: normalized, attributes: {})
        id
      end

      def ensure_ip!(ip)
        text = ip.to_s.strip
        id = "ip:#{text}"
        @graph.add_node(id: id, type: "IP", label: text, attributes: { "ip" => text })
        id
      end

      def ensure_asn!(asn, label: nil, org: nil, country: nil)
        text = Services::Canonicalizer.asn(asn) || asn.to_s.upcase
        id = "asn:#{text}"
        attributes = { "asn" => text }
        attributes["org"] = org if org && !org.to_s.empty?
        attributes["country"] = country if country && !country.to_s.empty?
        attributes["seed"] = true if @seed.asn && text == @seed.asn
        @graph.add_node(id: id, type: "ASN", label: label.to_s.empty? ? text : label, attributes: attributes)
        id
      end

      def ensure_phone!(number, label: nil, seed: false, attributes: {})
        normalized = Services::Canonicalizer.phone(number) || number.to_s
        id = "phone:#{normalized}"
        attrs = { "e164" => normalized }.merge(attributes)
        attrs["seed"] = true if seed || (@seed.phone && normalized == @seed.phone)
        @graph.add_node(id: id, type: "Phone", label: label.to_s.empty? ? normalized : label, attributes: attrs)
        id
      end

      def ensure_org!(name, seed: false)
        cleaned = name.to_s.strip.gsub(/\s+/, " ").sub(/\A@/, "")
        return nil if cleaned.empty?

        key = org_key(cleaned)
        id = "org:#{key}"
        is_seed = seed || (@seed.org && key == org_key(@seed.org))
        label = is_seed ? @seed.org : cleaned
        @graph.add_node(id: id, type: "Org", label: label, attributes: (is_seed ? { "seed" => true } : {}))
        id
      end

      def org_key(text)
        text.to_s.downcase.gsub(/\s+/, " ").strip
      end

      def platform_host(platform, profile_url)
        host = Services::Canonicalizer.host_of(profile_url)
        host
      end
    end
  end
end
