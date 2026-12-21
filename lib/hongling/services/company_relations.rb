# frozen_string_literal: true

require "cgi/escape"
require "uri"

module HongLing
  module Services
    # 公司关系抽取（纯离线解析）：从公开官网页面中通用地发现产品/品牌/关联机构、关联域名与官方社交账号。
    # 不硬编码任何公司名、产品名或域名，全部依据 JSON-LD、页面链接、标题文本与公开验证结果推断。
    module CompanyRelations
      SOCIAL_PLATFORMS = {
        "facebook.com" => ["Facebook", "facebook"],
        "instagram.com" => ["Instagram", "instagram"],
        "twitter.com" => ["X", "x"],
        "x.com" => ["X", "x"],
        "youtube.com" => ["YouTube", "youtube"],
        "youtu.be" => ["YouTube", "youtube"],
        "linkedin.com" => ["LinkedIn", "linkedin"],
        "tiktok.com" => ["TikTok", "tiktok"],
        "github.com" => ["GitHub", "github"],
        "threads.net" => ["Threads", "threads"],
        "t.me" => ["Telegram", "telegram"],
        "telegram.me" => ["Telegram", "telegram"],
        "pinterest.com" => ["Pinterest", "pinterest"],
        "medium.com" => ["Medium", "medium"],
        "reddit.com" => ["Reddit", "reddit"]
      }.freeze
      SOCIAL_SKIP_PATTERN = %r{/(?:share|sharer|shareArticle|intent|dialog|login|signin|signup|embed|plugins|watch|shorts|playlist|results|hashtag|feed|p|reel|reels|tv|status|statuses|explore|stories|photo|photos|album|albums|groups|events|marketplace|jobs|pulse|messaging|notifications|mynetwork|settings|compose|accounts|direct)(?:/|$|\?)}i
      SOCIAL_SKIP_QUERY = /\A(?:share|intent|url|u|text)=/i
      SOCIAL_CONTENT_PATH_PATTERN = %r{\A/(?:p|reel|reels|tv|status|statuses|explore|stories|feed|photo|photos|album|albums|groups|events|marketplace|jobs|pulse|messaging|notifications|mynetwork|watch|shorts|playlist|results|hashtag)(?:/|$)}i
      RELATION_PAGE_PATTERN = %r{(?:about|company|corporate|profile|team|enterprise|business|equipment|product|products|platform|software|tool|tools|solution|solutions|service|services|brand|brands|group|ecosystem|accelerator|portfolio|learning|education|membership|masterclass|course|program|programme)(?:[/._-]|\z)}i
      SKIP_LINK_PATHS = %r{/(?:category|tag|page|author|feed|search|cart|checkout|my-account|login|register|signin|signup|wp-admin|wp-content|wp-json|wp-includes|cdn-cgi|privacy(?:-policy)?|terms(?:-and-conditions|-of-service)?|conditions|cookies?|sitemap|contact(?:-us)?|blog|news|press-release|press|events?|careers?|jobs?|shop|dashboard|language|account|changelog|community|agencies|developers|creators|resources|case-studies|case-stud|partners|made-for|free-tools|benchmarks?|compare|alternatives|templates|integrations|help|support|docs|documentation|status|download|apps|features|pricing|legal|security|[a-z0-9-]*pricing|[a-z0-9-]*community|[a-z0-9-]*glossary|[a-z0-9-]*benchmarks?|[a-z0-9-]*marketing|[a-z0-9-]*terms|nonprofits?)(?:[/?#-]|\z)}i
      SKIP_FILE_PATTERN = /\.(?:pdf|jpe?g|png|gif|svg|webp|zip|rar|docx?|xlsx?|pptx?|mp4|mp3|css|js|ico|xml)\z/i
      CTA_PREFIX_PATTERN = /\A(?:join|learn|read|view|see|get|sign|log|watch|start|book|buy|shop|contact|discover|explore|download|install|try|request|apply|subscribe|follow|share|click|more|all)\b/i
      GENERIC_ENTITY_NAMES = %w[
        home about aboutus contact contactus learnmore readmore viewall join getstarted signup signin login register
        dashboard blog news press pressrelease media shop cart privacy policy terms conditions cookies sitemap search
        menu close open education equipment enterprise edutainment course courses resources support careers career jobs
        events event companybackground teamprofile stafflist ourteam leadership management products product solutions
        solution services service platforms platform tools tool learninghub privacypolicy terms conditions cookies sitemap
        features pricing integrations developers creators agencies community changelog resources partners casestudies
      ].freeze
      SOCIAL_ENTITY_NAMES = %w[
        facebook instagram x youtube linkedin tiktok github threads telegram pinterest medium reddit
        bluesky mastodon snapchat whatsapp discord twitch google substack wordpress
      ].freeze
      ENTITY_STOPWORDS = %w[
        home about contact learn read view see get join sign log watch start book buy shop discover explore download
        install try request apply subscribe follow share click privacy terms policy cookies sitemap search menu language
        english chinese blog news press release media careers career jobs events event support resources company background
        team profile staff list our leadership management education equipment enterprise edutainment course courses
        products product solutions solution services service platform tools tool dashboard login register signin signup
        all more learnmore readmore viewall joining features pricing integrations developers creators
        agencies community changelog resources partners casestudies case studies made for creators made for teams
        deutsch espanol francais english chinese bahasa japanese korean portugues italiano nederlands turkce
      ].freeze
      ENTITY_RELATION_KEYWORDS = {
        "joint_venture" => /joint[\s-]+venture/i,
        "sister_company" => /sister[\s-]+company/i,
        "subsidiary" => /subsidiar/i,
        "brand" => /\bbrand\b/i,
        "parent_organization" => /parent[\s-]+(?:company|organization|organisation)/i,
        "partner" => /\bpartner(?:ship)?\b/i,
        "product_or_service" => /\b(?:product|platform|software|application|app|tool|engine|ecosystem)\b/i
      }.freeze
      ACRONYM_STOPWORDS = %w[
        AI CEO CFO CTO COO CMO CISO CTO VP SVP EVP HR IT PR USA UK US EU MY SG CN BHD SDN LTD INC LLC PLC
        PDF FAQ RGB OLED LED IPO GDP MOU Q1 Q2 Q3 Q4 FY IPO M&A ROI ESG
      ].freeze

      module_function

      def strip_html(text)
        CGI.unescapeHTML(text.to_s.gsub(/<[^>]*>/, " ")).gsub(/\s+/, " ").strip
      end

      def visible_text(html)
        source = html.to_s
                     .gsub(%r{<script\b[^>]*>.*?</script>}im, " ")
                     .gsub(%r{<style\b[^>]*>.*?</style>}im, " ")
                     .gsub(/<!--.*?-->/m, " ")
        strip_html(source)
      end

      def normalize_name(text)
        text.to_s.downcase.gsub(/[^\p{L}\p{N}]+/u, " ").strip
      end

      def compact_name(text)
        normalize_name(text).gsub(" ", "")
      end

      def company_self_names(company_names)
        keys = []
        Array(company_names).each do |name|
          compact = compact_name(name)
          keys << compact unless compact.empty?
          tokens = Services::Company.company_tokens(name.to_s).join
          keys << tokens if tokens.length >= 3
        end
        keys.uniq
      end

      def self_entity?(name, company_names)
        key = compact_name(name)
        return true if key.empty?

        selfs = company_self_names(company_names)
        selfs.any? do |self_key|
          key == self_key || (key.length >= 4 && (self_key.include?(key) && key.length > 4)) ||
            (selfs.any? { |token| normalize_name(name).split.include?(token) && normalize_name(name).split.length == 1 })
        end
      end

      # 抽取官网页面中的官方社交账号链接（Facebook / Instagram / X / YouTube / LinkedIn / TikTok / GitHub 等）。
      def social_profiles(html, base_url)
        base_host = Services::Canonicalizer.domain(base_url)
        profiles = []
        html.to_s.scan(/<a\b[^>]*href=["']([^"']+)["'][^>]*>/i).flatten.each do |href|
          add_social_profile(profiles, href, base_url)
        end
        Services::Company.json_ld_nodes(html).each do |node|
          next unless node.is_a?(Hash)

          Array(node["sameAs"]).flatten.each { |link| add_social_profile(profiles, link.to_s, base_url) }
        end
        profiles.uniq { |profile| profile["url"] }.reject do |profile|
          host = Services::Canonicalizer.host_of(profile["url"]).to_s
          host.empty? || host == base_host
        end
      end

      def add_social_profile(profiles, href, base_url)
        raw = href.to_s.strip
        return if raw.empty? || raw.start_with?("mailto:", "tel:", "javascript:", "#")

        uri = begin
          URI.join(base_url.to_s, raw)
        rescue URI::InvalidURIError, ArgumentError
          return
        end
        return unless uri.is_a?(URI::HTTP) && uri.host

        host = uri.host.downcase.sub(/\Awww\./, "")
        # youtu.be 是视频短链而非频道页，不作为官方社交档案。
        return if host == "youtu.be"

        matched = SOCIAL_PLATFORMS.find { |domain, _| host == domain || host.end_with?(".#{domain}") }
        return unless matched

        label, platform = matched.last
        path = uri.path.to_s.sub(/\/+\z/, "")
        return if path.empty? && !%w[t.me].include?(host)
        return if path.match?(SOCIAL_SKIP_PATTERN) || path.match?(SOCIAL_CONTENT_PATH_PATTERN) || uri.query.to_s.match?(SOCIAL_SKIP_QUERY)
        segments = path.split("/").reject(&:empty?)
        if %w[x twitter].include?(platform)
          first = segments[0].to_s.downcase
          second = segments[1].to_s.downcase
          return if first == "i" || %w[status statuses].include?(second)
        end
        return if platform == "facebook" && path.match?(/\A\/(?:photo|permalink|story|video|reel|share|dialog|plugins)\.php/i)
        # Facebook 传统个人/主页链接形如 /profile.php?id=...，必须保留 id 查询参数并跳过非资料页。
        if platform == "facebook" && path.casecmp("/profile.php").zero?
          query = URI.decode_www_form(uri.query.to_s).to_h
          id = query["id"].to_s.strip
          return unless id.match?(/\A[0-9A-Za-z._-]{2,64}\z/)

          profiles << {
            "platform" => platform, "platform_label" => label,
            "url" => "https://www.facebook.com/profile.php?id=#{id}",
            "handle" => "profile.php?id=#{id}", "source_page" => base_url.to_s
          }
          return
        end

        handle = social_handle(platform, path)
        canonical_domain = matched.first
        url = if %w[youtube.com linkedin.com facebook.com instagram.com].include?(canonical_domain)
                "https://www.#{canonical_domain}#{path}"
              else
                "https://#{canonical_domain}#{path}"
              end
        profiles << {
          "platform" => platform, "platform_label" => label, "url" => url,
          "handle" => handle.empty? ? path : handle, "source_page" => base_url.to_s
        }
      end

      def social_handle(platform, path)
        segments = path.split("/").reject(&:empty?)
        return "" if segments.empty?

        case platform
        when "youtube"
          if %w[user channel c].include?(segments[0].downcase)
            segments[0..1].join("/")
          elsif segments[0].start_with?("@")
            segments[0]
          else
            segments[0]
          end
        when "linkedin"
          segments[0..1].join("/")
        else
          segments[0].sub(/\A@/, "@")
        end
      end

      # 从 JSON-LD 中提取产品 / 品牌 / 服务 / 子公司 / 关联组织。
      def structured_entities(html, base_url)
        entities = []
        Services::Company.json_ld_nodes(html).each do |node|
          next unless node.is_a?(Hash)

          types = Services::Company.node_types(node)
          name = node["name"].to_s.strip
          if types.any? { |type| type.match?(/Product|SoftwareApplication|Service|Brand|Course|CreativeWork/i) } && !name.empty?
            relation = if types.any? { |type| type.match?(/Brand/i) }
                         "brand"
                       elsif types.any? { |type| type.match?(/Product|SoftwareApplication/i) }
                         "product_or_service"
                       else
                         "service"
                       end
            entities << structured_entity(name, node["url"], node["description"], relation, base_url)
          end
          next unless types.any? { |type| type.match?(/Organization|Corporation|LocalBusiness|Business/i) }

          collect_org_relations(node, entities, base_url)
        end
        entities.uniq { |entity| compact_name(entity["name"]) }
      end

      def structured_entity(name, url, description, relation, base_url)
        link = url.is_a?(Hash) ? url["url"] : url
        link = link.to_s.strip
        link = normalize_entity_url(link, base_url)
        {
          "name" => name.to_s.strip, "url" => link, "description" => description.to_s.strip,
          "relation" => relation, "extraction" => "json_ld", "confidence" => 0.88,
          "source_page" => base_url.to_s
        }.reject { |_key, value| value.nil? || value.to_s.empty? }
      end

      def collect_org_relations(node, entities, base_url)
        {
          "brand" => "brand", "owns" => "owned_entity", "subOrganization" => "subsidiary",
          "department" => "department", "parentOrganization" => "parent_organization"
        }.each do |property, relation|
          Array(node[property]).each do |item|
            if item.is_a?(Hash)
              name = item["name"].to_s.strip
              next if name.empty?

              entities << structured_entity(name, item["url"], item["description"], relation, base_url)
            elsif item.is_a?(String) && !item.strip.empty?
              entities << structured_entity(item.strip, nil, nil, relation, base_url)
            end
          end
        end
        Array(node["makesOffer"]).each do |offer|
          next unless offer.is_a?(Hash)

          offered = offer["itemOffered"]
          nodes = offered.is_a?(Array) ? offered : [offered].compact
          nodes.each do |item|
            next unless item.is_a?(Hash)

            name = item["name"].to_s.strip
            entities << structured_entity(name, item["url"], item["description"], "service", base_url) unless name.empty?
          end
        end
        catalog = node["hasOfferCatalog"]
        Array(catalog).each do |entry|
          next unless entry.is_a?(Hash)

          Array(entry["itemListElement"]).each do |element|
            item = element.is_a?(Hash) && element["item"].is_a?(Hash) ? element["item"] : element
            next unless item.is_a?(Hash)

            name = item["name"].to_s.strip
            entities << structured_entity(name, item["url"], item["description"], "service", base_url) unless name.empty?
          end
        end
      end

      def normalize_entity_url(raw, base_url)
        return nil if raw.nil? || raw.to_s.strip.empty?

        uri = begin
          URI.join(base_url.to_s, raw.to_s.strip)
        rescue URI::InvalidURIError, ArgumentError
          nil
        end
        uri.is_a?(URI::HTTP) ? uri.to_s : nil
      end

      # 从页面链接中提取品牌/产品/服务候选：同站链接需锚文本与 URL slug 匹配且不是导航/CTA 文案；
      # 同时记录官方子域名与待验证的外部关联链接。
      def linked_entities(html, base_url)
        base = begin
          URI.parse(base_url.to_s)
        rescue URI::InvalidURIError
          nil
        end
        return { "entities" => [], "subdomains" => [], "external_links" => [], "relation_pages" => [] } unless base.is_a?(URI::HTTP) && base.host

        base_host = base.host.downcase.sub(/\Awww\./, "")
        entities = []
        subdomains = []
        external_links = []
        relation_pages = []
        html.to_s.scan(%r{<a\b[^>]*href=["']([^"']+)["'][^>]*>(.*?)</a>}im).each do |href, inner|
          text = strip_html(inner)
          next if href.to_s.empty? || href.start_with?("mailto:", "tel:", "javascript:", "#")
          next if text.length > 60

          uri = begin
            URI.join(base_url.to_s, href)
          rescue URI::InvalidURIError, ArgumentError
            next
          end
          next unless uri.is_a?(URI::HTTP) && uri.host

          host = uri.host.downcase.sub(/\Awww\./, "")
          if host == base_host
            path = uri.path.to_s
            relation_pages << { "url" => uri.to_s, "text" => text } if path.match?(RELATION_PAGE_PATTERN) && !path.match?(SKIP_LINK_PATHS)
            next if path.match?(SKIP_FILE_PATTERN) || path.match?(SKIP_LINK_PATHS)
            next unless entity_name_candidate?(text) && slug_matches_path?(text, path)

            entities << {
              "name" => text, "url" => uri.to_s, "relation" => infer_relation(text, "#{text} #{path}"),
              "extraction" => "internal_link", "confidence" => 0.72, "source_page" => base_url.to_s
            }
          elsif host.end_with?(".#{base_host}")
            next if social_profile_host?(host) || own_subdomain_noise?(host, base_host)

            subdomains << { "host" => host, "url" => "#{uri.scheme}://#{uri.host}#{uri.path}", "text" => text, "source_page" => base_url.to_s }
            relation_pages << { "url" => uri.to_s, "text" => text } if path_looks_relation_page?(uri.path.to_s)
          else
            next if social_profile_host?(host) || ignore_external_host?(host)

            external_links << { "host" => host, "url" => uri.to_s, "text" => text, "source_page" => base_url.to_s }
          end
        end
        {
          "entities" => entities.uniq { |entity| [compact_name(entity["name"]), entity["url"]] },
          "subdomains" => subdomains.uniq { |entry| entry["host"] },
          "external_links" => external_links.uniq { |entry| entry["host"] }.first(10),
          "relation_pages" => relation_pages.uniq { |entry| entry["url"] }
        }
      end

      def path_looks_relation_page?(path)
        path.to_s.match?(RELATION_PAGE_PATTERN) && !path.to_s.match?(SKIP_LINK_PATHS)
      end

      def slug_matches_path?(text, path)
        slug = Services::Company.slug(text)
        return false if slug.empty?

        compact_slug = slug.gsub("-", "")
        segments = path.split("/").reject(&:empty?).map { |segment| segment.downcase.gsub(/[^a-z0-9]/, "") }
        segments.any? do |segment|
          next false if segment.empty?
          next true if segment == compact_slug

          segment.length >= 3 && (segment.start_with?(compact_slug) || compact_slug.start_with?(segment))
        end
      end

      def entity_name_candidate?(text)
        value = strip_html(text).strip
        return false if value.length < 2 || value.length > 50
        return false if value.match?(/\d{4,}/) || value.include?("@") || value.include?("://")
        return false unless value.match?(/\p{L}/)
        normalized = normalize_name(value)
        return false if normalized.empty?
        return false if GENERIC_ENTITY_NAMES.include?(normalized.gsub(" ", "")) || ENTITY_STOPWORDS.include?(normalized)
        return false if SOCIAL_ENTITY_NAMES.include?(normalized) ||
                        SOCIAL_ENTITY_NAMES.include?(normalized.split.first.to_s)
        return false if CTA_PREFIX_PATTERN.match?(value)
        return false if value.split.length > 6
        return true if value.match?(/\A[\p{Han}]{2,12}\z/u)

        tokens = value.split(/\s+/)
        tokens.all? { |token| token.match?(/\A[\p{Lu}\p{Lt}\p{N}][\p{L}\p{N}'’&.-]*\z/u) }
      end

      # 从可见文本中提取带括号缩写的关联实体（如 "Global Entrepreneur Xchange (GEX)"）。
      def text_entities(html, base_url)
        text = visible_text(html)
        entities = []
        text.to_enum(:scan, /([A-Z][A-Za-z0-9&.'-]*(?:\s+(?:[A-Z][A-Za-z0-9&.'-]*|of|and|&)){1,7})\s*\(([A-Z]{2,8})\)/).each do
          match = Regexp.last_match
          name = match[1].to_s.strip
          acronym = match[2].to_s.strip
          next if acronym.length < 2 || ACRONYM_STOPWORDS.include?(acronym)
          next unless entity_name_candidate?(name)

          context_start = [match.begin(0) - 120, 0].max
          context = text[context_start, 160 + match[0].to_s.length].to_s
          relation = infer_relation(name, context)
          next if relation == "associated_entity"

          entities << {
            "name" => name, "acronym" => acronym, "url" => nil, "description" => nil,
            "relation" => relation, "extraction" => "text_pattern", "confidence" => 0.72,
            "source_page" => base_url.to_s, "context" => context[0, 200]
          }
        end
        entities.uniq { |entity| compact_name(entity["name"]) }
      end

      def infer_relation(name, context)
        ENTITY_RELATION_KEYWORDS.each do |relation, pattern|
          return relation if context.to_s.match?(pattern)
        end
        "associated_entity"
      end

      # 合并所有来源的实体候选：按紧凑名称合并，保留最长规范名、缩写别名、最具体的关联关系与最高置信度。
      def merge_entities(candidates, company_names: [])
        merged = {}
        selfs = company_self_names(company_names)
        Array(candidates).each do |candidate|
          next unless candidate.is_a?(Hash)

          name = strip_html(candidate["name"].to_s)
          next if name.empty? || name.length > 60
          key = compact_name(name)
          next if key.empty? || selfs.include?(key)
          next if key.length < 3
          if name.match?(/\b(?:Corporation|Commission|Authority|Agency|Ministry|Department|Government|University|College|Association|Foundation|Council|Board|Institute)\b/) &&
             !%w[subsidiary joint_venture sister_company parent_organization partner].include?(candidate["relation"].to_s)
            next
          end

          acronym = candidate["acronym"].to_s.strip
          if acronym.match?(/\A[A-Z]{2,8}\z/) && merged.key?(compact_name(acronym))
            existing = merged[compact_name(acronym)]
            existing["aliases"] = (Array(existing["aliases"]) + [name]).uniq
            existing["aliases"] << acronym unless existing["aliases"].include?(acronym)
            existing["url"] ||= candidate["url"]
            existing["confidence"] = [existing["confidence"].to_f, candidate["confidence"].to_f].max
            existing["extractions"] = (Array(existing["extractions"]) + [candidate["extraction"]]).compact.uniq
            next
          end

          entry = merged[key] ||= {
            "name" => name, "aliases" => [], "url" => nil, "description" => nil,
            "relation" => "associated_entity", "confidence" => 0.0, "extractions" => [], "source_pages" => []
          }
          if entry["name"].to_s.delete(" ").casecmp(name.delete(" ")).zero?
            entry["aliases"] << name if name != entry["name"]
            if !name.include?(" ") && entry["name"].include?(" ")
              entry["aliases"] << entry["name"]
              entry["name"] = name
            end
          elsif name.length > entry["name"].to_s.length && !name.match?(/\A[A-Z]{2,8}\z/)
            entry["aliases"] << entry["name"] unless entry["name"].empty?
            entry["name"] = name
          elsif name != entry["name"] && !entry["aliases"].include?(name)
            entry["aliases"] << name
          end
          entry["aliases"] << acronym if acronym.match?(/\A[A-Z]{2,8}\z/) && !entry["aliases"].include?(acronym)
          entry["url"] ||= candidate["url"].to_s
          entry["description"] ||= candidate["description"].to_s.strip unless candidate["description"].to_s.strip.empty?
          entry["relation"] = candidate["relation"] if relation_priority(candidate["relation"]) > relation_priority(entry["relation"])
          entry["confidence"] = [entry["confidence"], candidate["confidence"].to_f].max
          entry["extractions"] << candidate["extraction"] if candidate["extraction"] && !entry["extractions"].include?(candidate["extraction"])
          entry["source_pages"] << candidate["source_page"] if candidate["source_page"] && !entry["source_pages"].include?(candidate["source_page"])
          entry["context"] ||= candidate["context"] if candidate["context"]
        end
        merged.values.each do |entry|
          entry["aliases"] = entry["aliases"].map(&:to_s).reject(&:empty?).uniq
          entry["display_name"] = display_entity_name(entry["name"], entry["aliases"])
          entry.reject! { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
        end
        merged.values.sort_by { |entry| [-entry["confidence"].to_f, entry["name"].to_s] }
      end

      def relation_priority(relation)
        order = %w[joint_venture sister_company subsidiary parent_organization owned_entity brand product_or_service service partner department associated_entity]
        index = order.index(relation.to_s)
        index ? order.length - index : 0
      end

      def display_entity_name(name, aliases)
        acronym = Array(aliases).find { |alias_name| alias_name.match?(/\A[A-Z]{2,8}\z/) && !name.include?("(#{alias_name})") }
        acronym ? "#{name} (#{acronym})" : name
      end

      def social_profile_host?(host)
        host = host.to_s.downcase.sub(/\Awww\./, "")
        SOCIAL_PLATFORMS.keys.any? { |domain| host == domain || host.end_with?(".#{domain}") }
      end

      # 官网自身的登录、CDN、支持、状态等基础设施子域名不作为产品/关联资产展示。
      def own_subdomain_noise?(host, base_host)
        prefix = host.to_s.downcase.sub(/\Awww\./, "").delete_suffix(".#{base_host}")
        label = prefix.split(".").first.to_s
        %w[
          www cdn static assets img images js css fonts font api login auth sso id account accounts
          support help status docs doc developers developer suggestions feedback mail smtp imap webmail
          email mx ns dns vpn portal admin staging dev test uat qa beta analytics tracking go link links
        ].include?(label)
      end

      def ignore_external_host?(host)
        host = host.to_s.downcase
        ignored = %w[
          google.com gstatic.com googleapis.com fonts.googleapis.com fonts.gstatic.com fontawesome.com
          cloudflare.com cloudflareinsights.com jsdelivr.net unpkg.com cdnjs.cloudflare.com
          apple.com apps.apple.com play.google.com itunes.apple.com wa.me api.whatsapp.com
          vimeo.com player.vimeo.com youtube.com youtu.be
          doubleclick.net googletagmanager.com google-analytics.com hotjar.com
          maps.apple.com maps.google.com openstreetmap.org
          b-cdn.net amazonaws.com cloudfront.net azurewebsites.net
        ]
        return true if ignored.any? { |suffix| host == suffix || host.end_with?(".#{suffix}") }
        return true if social_profile_host?(host)

        false
      end

      # 依据实体名称和缩写生成候选根域名（只做候选，不直接采信；后续必须抓取首页验证）。
      def entity_domain_candidates(entity, official_domain: nil)
        names = [entity["name"], *Array(entity["aliases"])].map(&:to_s).reject(&:empty?)
        slugs = []
        names.each do |name|
          tokens = Services::Company.company_tokens(name)
          next if tokens.empty?

          all_slug = tokens.join
          slugs << all_slug if all_slug.length.between?(3, 40)
          first_two = tokens.first(2).join
          slugs << first_two if tokens.length >= 2 && first_two.length.between?(3, 40)
          meaningful = tokens.reject do |token|
            %w[group holdings holding capital ventures partners solutions services technology technologies digital global international].include?(token)
          end
          meaningful_slug = meaningful.join
          slugs << meaningful_slug if meaningful.length.positive? && meaningful_slug.length.between?(3, 40)
        end
        slugs = slugs.uniq
        candidates = []
        slugs.each do |slug|
          %w[.com .com.my .my .io .co].each do |tld|
            host = "#{slug}#{tld}"
            next if official_domain && host == official_domain

            candidates << host unless candidates.include?(host)
          end
        end
        candidates.uniq
      end

      # 验证候选外部域名：页面标题 / Organization 名称与实体名称或缩写匹配，或页面明确提到公司名 / 回链官网。
      def verify_related_domain(html, host:, company_names:, official_domain:, entity:)
        source = html.to_s
        title = Services::Company.html_title(source)
        site_name = Services::Company.meta_content(source, "og:site_name").to_s
        nodes = Services::Company.json_ld_nodes(source)
        org_names = []
        same_as = []
        nodes.each do |node|
          next unless node.is_a?(Hash)
          next unless Services::Company.node_types(node).any? { |type| type.match?(/Organization|Corporation|LocalBusiness|Business|Brand|Product|SoftwareApplication|Service/i) }

          org_names << node["name"].to_s.strip unless node["name"].to_s.strip.empty?
          same_as.concat(Services::Company.same_as_links(node["sameAs"]))
          same_as << node["url"].to_s if node["url"].is_a?(String)
        end
        body_text = visible_text(source).downcase
        strong_text = [title, site_name, *org_names].join(" ").downcase
        markup = source.gsub(%r{<script\b[^>]*>.*?</script>}im, " ").gsub(%r{<style\b[^>]*>.*?</style>}im, " ")
        attribute_text = markup.scan(/\b(?:alt|title|aria-label|content)=["']([^"']+)["']/i).flatten.join(" ").downcase
        searchable_text = "#{strong_text} #{body_text} #{attribute_text}"
        company_phrases = Array(company_names).map { |name| normalize_name(name) }.reject(&:empty?)
        company_token_sets = Array(company_names).map do |name|
          Services::Company.company_tokens(name).reject do |token|
            %w[group holdings holding capital ventures partners solutions services technology technologies digital global international the and of].include?(token)
          end
        end.reject(&:empty?)
        company_mentioned = company_phrases.any? { |phrase| searchable_text.include?(phrase) || searchable_text.include?(phrase.gsub(" ", "")) } ||
                            company_token_sets.any? { |tokens| tokens.all? { |token| searchable_text.include?(token) } } ||
                            (official_domain && same_as.any? { |link| Services::Canonicalizer.domain(link) == official_domain })
        backlink = official_domain && (same_as.any? { |link| Services::Canonicalizer.domain(link) == official_domain } ||
                                      source.scan(/<a\b[^>]*href=["']([^"']+)["']/i).flatten.any? { |href| Services::Canonicalizer.domain(href) == official_domain })
        name_tokens = Services::Company.company_tokens(entity["name"].to_s) - %w[group holdings holding capital ventures partners solutions services technology technologies digital global international]
        name_tokens = Services::Company.company_tokens(entity["name"].to_s) if name_tokens.empty?
        full_name_match = !name_tokens.empty? && name_tokens.all? { |token| strong_text.include?(token) }
        acronym = Array(entity["aliases"]).find { |alias_name| alias_name.match?(/\A[A-Z]{2,8}\z/) }.to_s
        acronym_match = !acronym.empty? && strong_text.match?(/\b#{Regexp.escape(acronym)}\b/) || (!acronym.empty? && body_text.match?(/\b#{Regexp.escape(acronym.downcase)}\b/))
        host_slug = host.downcase.split(".").first.to_s.gsub(/[^a-z0-9]/, "")
        name_slug = Services::Company.slug(entity["name"].to_s).gsub("-", "")
        slug_match = !host_slug.empty? && (host_slug == name_slug || name_slug.start_with?(host_slug) || host_slug.start_with?(name_slug))
        return nil if browser_gate_page?(body_text)

        if company_mentioned && (full_name_match || acronym_match || slug_match)
          verify_method = "company_mention"
          confidence = full_name_match ? 0.86 : 0.8
        elsif backlink && (full_name_match || acronym_match || slug_match)
          verify_method = "backlink"
          confidence = 0.84
        else
          return nil
        end

        {
          "host" => host, "title" => title, "org_names" => org_names.first(3),
          "verification" => verify_method, "company_mentioned" => company_mentioned,
          "backlink" => backlink, "confidence" => confidence
        }
      end

      def browser_gate_page?(body_text)
        body_text.match?(/just a moment\.\.\.|attention required! \| cloudflare|access denied|enable javascript and cookies to continue|please verify you are a human/i)
      end
    end
  end
end
