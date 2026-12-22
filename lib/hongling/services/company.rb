# frozen_string_literal: true

require "cgi/escape"
require "json"
require "uri"

module HongLing
  module Services
    # 公司（机构）调查的离线解析工具：
    # * 把公司名或 LinkedIn 链接归一化为 slug 候选；
    # * 从公开页面的 JSON-LD、meta 标签与内嵌文本中提取公司档案、公开员工条目、官方站点与团队页链接；
    # * 提供 Wikidata 声明（claims）的取值与标签整理辅助方法。
    # 本模块只做纯解析，不发起任何网络请求，也不访问需要登录的页面或私有数据。
    module Company
      # 生成 LinkedIn 公司 slug 时需要剥离的常见法律后缀。
      LEGAL_SUFFIXES = %w[
        inc incorporated ltd limited llc llp plc corp corporation co company
        group holdings holding berhad bhd sdn gmbh ag sa sas pty
      ].freeze
      MAX_LINKEDIN_CANDIDATES = 3
      # 公司官网团队/管理层页面的路径与链接文字特征。
      TEAM_PATH_PATTERN = %r{(?:^|/)(?:about(?:-us)?|company|team|our-team|our-people|people|leadership(?:-team)?|management|executive-team|who-we-are|meet-the-team|staff|employees|directors|board(?:-of-directors)?)(?:[/._-]|\z)}i
      TEAM_TEXT_PATTERN = /\b(?:about(?:\s+us)?|our\s+team|team|leadership|leaders|management|our\s+people|who\s+we\s+are|meet\s+the\s+team|staff|employees|board(?:\s+of\s+directors)?|directors)\b/i
      ORG_TYPE_PATTERN = /Organization|Corporation|LocalBusiness|Business|Company|NGO|Government|Educational|FinancialService|BankOrCreditUnion|Brand/i
      PERSON_TYPE_PATTERN = /human|person|politician|actor|actress|singer|musician|writer|author|athlete|footballer|association football|tennis|basketball|researcher|scientist|philosopher|artist|painter/i
      WIKIDATA_REF_PROPERTIES = %w[P31 P159 P112 P169 P1037 P1454 P17 P452 P355 P749 P414 P127].freeze
      WIKIDATA_LABEL_LIMIT = 24
      # 团队/领导层 HTML 卡片与嵌入 JSON 中常见的职位词，用于把姓名附近的文本识别为职位。
      ROLE_TITLE_PATTERN = /\b(?:co-?founder|founder|owner|chief\s+[a-z]+\s+officer|ceo|cto|cfo|coo|cmo|ciso|cpo|president|vice\s+president|vp|head\s+of\s+[a-z]+|managing\s+director|director|general\s+manager|manager|team\s+lead|lead|partner|principal|senior\s+[a-z]+|staff\s+[a-z]+|software\s+engineer|engineer|developer|designer|product\s+manager|project\s+manager|sales|marketing|operations|counsel|architect|advisor|chairman|board\s+member|secretary|treasurer|officer|analyst|consultant|recruiter|accountant|attorney|associate|executive|scientist|researcher|specialist|coordinator|administrator)\b/i
      # 团队页面标题/导航常见词，避免被误认为人名。
      NAME_STOPWORDS = %w[
        team leadership management people staff employees directors board company about contact careers
        news blog events resources support login signin home our meet values mission story culture
        benefits offices locations partners customers solutions products services pricing demo
        privacy terms cookies policy sitemap search menu close open awards award winner winners business
      ].freeze
      PEOPLE_PATH_PATTERN = /(?:team|people|staff|leadership|employees|executives|members|persons|founders|bios?|directory)/i
      HONORIFICS = %w[dr mr mrs ms prof sir].freeze

      module_function

      # 把任意公司名转成 URL slug：转小写、保留 ASCII 字母数字、其余字符折叠为连字符。
      def slug(value)
        value.to_s.downcase.gsub("&", " and ").gsub(/[^a-z0-9]+/, "-").gsub(/\A-+|-+\z/, "")
      end

      # 若输入本身就是 LinkedIn 公司链接，直接提取其中的 slug；否则返回 nil。
      def linkedin_slug_from_input(value)
        text = value.to_s.strip
        match = text.match(%r{(?:https?://)?(?:[a-z]{2,3}\.)?linkedin\.com/company/([^/?#\s]+)}i)
        match ? match[1].downcase : nil
      end

      # 为公司名生成最多三个 LinkedIn slug 候选：完整 slug、剥离法律后缀、以及去掉后缀后的首个词。
      # 无法从中文等非拉丁名称生成 slug 时返回空数组，由收集器降级为人工搜索入口。
      def linkedin_slug_candidates(value)
        direct = linkedin_slug_from_input(value)
        return [direct] if direct

        base = slug(value)
        return [] if base.empty?

        tokens = base.split("-")
        stripped = tokens.dup
        stripped.pop while stripped.length > 1 && LEGAL_SUFFIXES.include?(stripped.last)
        candidates = [base, stripped.join("-")]
        candidates.map(&:strip).reject { |candidate| candidate.empty? || candidate.length > 80 }.uniq.first(MAX_LINKEDIN_CANDIDATES)
      end

      # 解析 HTML 中的所有 application/ld+json 脚本，展开 @graph 并返回带 @type 的节点数组。
      # 单个脚本 JSON 语法错误时跳过该脚本，不影响其余结构化数据。
      def json_ld_nodes(html)
        nodes = []
        html.to_s.scan(%r{<script\b[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>}im).flatten.each do |content|
          raw = content.to_s.strip
          raw = raw.sub(/\A<!--/, "").sub(/-->\z/, "").sub(/\A<!\[CDATA\[/, "").sub(/\]\]>\z/, "").strip.sub(/;\z/, "")
          next if raw.empty?

          begin
            flatten_json_ld(JSON.parse(raw), nodes)
          rescue JSON::ParserError
            next
          end
        end
        nodes
      end

      def flatten_json_ld(value, nodes)
        case value
        when Array
          value.each { |item| flatten_json_ld(item, nodes) }
        when Hash
          if value["@graph"].is_a?(Array)
            flatten_json_ld(value["@graph"], nodes)
            return if value.keys.all? { |key| %w[@context @graph].include?(key.to_s) }
          end
          nodes << value if value["@type"]
        end
      end

      def node_types(node)
        Array(node["@type"]).map(&:to_s)
      end

      # 在 JSON-LD 节点中寻找公司/机构类型的节点（Organization、Corporation 等）。
      def org_node(nodes)
        Array(nodes).find { |node| node.is_a?(Hash) && node_types(node).any? { |type| type.match?(ORG_TYPE_PATTERN) } }
      end

      # 在 JSON-LD 节点中寻找 Person 节点，用于公司官网团队页的公开成员。
      def person_nodes(nodes)
        Array(nodes).select { |node| node.is_a?(Hash) && node_types(node).any? { |type| type.casecmp("Person").zero? } }
      end

      def strip_html(text)
        CGI.unescapeHTML(text.to_s.gsub(/<[^>]*>/, " ")).gsub(/\s+/, " ").strip
      end

      # 提取页面可见文本行，用于读取 LinkedIn 公司页的 Industry / Company size / Founded 等字段。
      def visible_lines(html)
        source = html.to_s
                     .gsub(%r{<script\b[^>]*>.*?</script>}im, " ")
                     .gsub(%r{<style\b[^>]*>.*?</style>}im, " ")
                     .gsub(/<!--.*?-->/m, " ")
        source.split(/<[^>]*>/).map { |chunk| CGI.unescapeHTML(chunk).gsub(/\s+/, " ").strip }.reject(&:empty?)
      end

      def html_title(html)
        strip_html(html.to_s[%r{<title\b[^>]*>(.*?)</title>}im, 1].to_s)
      end

      # 读取指定 property/name 的 meta content，兼容属性顺序变化与单双引号。
      def meta_content(html, property)
        html.to_s.scan(/<meta\b[^>]*>/i).each do |tag|
          attrs = {}
          tag.scan(/([a-z:_-]+)\s*=\s*["']([^"']*)["']/i) { |key, value| attrs[key.downcase] = CGI.unescapeHTML(value) }
          if attrs["property"].to_s.casecmp(property.to_s).zero? || attrs["name"].to_s.casecmp(property.to_s).zero?
            return attrs["content"].to_s
          end
        end
        nil
      end

      # 把 schema.org PostalAddress 归一化为可读地址字符串。
      def format_address(address)
        case address
        when String
          address.strip.empty? ? nil : address.strip
        when Array
          parts = address.map { |item| format_address(item) }.compact
          parts.empty? ? nil : parts.join(", ")
        when Hash
          values = %w[streetAddress addressLocality addressRegion postalCode addressCountry].filter_map do |key|
            value = address[key]
            value.is_a?(Hash) ? value["name"] : value
            value.to_s.strip unless value.to_s.strip.empty?
          end
          values.empty? ? nil : values.join(", ")
        end
      end

      # schema.org numberOfEmployees 既可能是整数，也可能是 QuantitativeValue 哈希。
      def number_of_employees(value)
        raw = value.is_a?(Hash) ? value["value"] : value
        number = raw.to_s.gsub(/[^0-9]/, "").to_i
        number.positive? ? number : nil
      end

      def same_as_links(value)
        Array(value).flatten.filter_map do |item|
          text = if item.is_a?(Hash)
                   item["url"] || item["@id"]
                 else
                   item
                 end
          text = text.to_s.strip
          text if text.match?(%r{\Ahttps?://}i)
        end.uniq
      end

      def website_from_same_as(value)
        same_as_links(value).find { |link| !link.match?(/linkedin\.com/i) } || same_as_links(value).first
      end

      def logo_url(value)
        case value
        when Hash then (value["contentUrl"] || value["url"]).to_s.strip
        when String then value.strip
        end&.then { |text| text.nil? || text.empty? ? nil : text }
      end

      def field_after(lines, label)
        index = lines.index { |line| line.sub(/:\z/, "").casecmp(label).zero? }
        return nil unless index

        value = lines[index + 1].to_s.strip
        return nil if value.empty?

        value
      end

      # 解析 LinkedIn 访客态公司页：提取 JSON-LD Organization、页面字段与公开的 “Employees at …” 成员链接。
      # 后者是 LinkedIn 访客页面公开展示的少量成员，不是完整员工名册。
      def parse_linkedin_company(html, slug:, url:)
        source = html.to_s
        nodes = json_ld_nodes(source)
        org = org_node(nodes) || {}
        lines = visible_lines(source)
        description = org["description"].to_s.strip
        description = meta_content(source, "og:description").to_s.strip if description.empty?
        followers = meta_content(source, "og:description").to_s[/\b([\d,]+)\s+followers\b/i, 1]&.delete(",")&.to_i
        name = org["name"].to_s.strip
        name = html_title(source).sub(/\s*\|\s*LinkedIn\z/i, "").strip if name.empty?
        profile = {
          "name" => name.empty? ? nil : name,
          "description" => description.empty? ? nil : description,
          "website" => website_from_same_as(org["sameAs"]),
          "linkedin_url" => url,
          "linkedin_slug" => slug,
          "employees_count" => number_of_employees(org["numberOfEmployees"]),
          "followers" => followers&.positive? ? followers : nil,
          "slogan" => org["slogan"].to_s.strip.empty? ? nil : org["slogan"].to_s.strip,
          "headquarters" => format_address(org["address"]) || field_after(lines, "Headquarters"),
          "industry" => field_after(lines, "Industry"),
          "company_size" => field_after(lines, "Company size"),
          "founded" => field_after(lines, "Founded"),
          "logo" => logo_url(org["logo"])
        }.compact
        { "profile" => profile, "employees" => linkedin_employees(source, name) }
      end

      # 从访客态公司页中提取带 trk=org-employees 的公开档案链接及显示名称。
      def linkedin_employees(html, company_name)
        seen = {}
        Array(html.to_s.scan(%r{<a\b[^>]*href\s*=\s*["']([^"']*linkedin\.com/in/[^"']*trk=org-employees[^"']*)["'][^>]*>(.*?)</a>}im)).filter_map do |href, inner|
          slug = href.to_s[%r{linkedin\.com/in/([^/?#"']+)}i, 1].to_s.downcase
          next if slug.empty? || seen[slug]

          seen[slug] = true
          name = strip_html(inner.to_s[%r{<h3\b[^>]*>(.*?)</h3>}im, 1].to_s)
          if name.empty?
            alt = inner.to_s[/alt\s*=\s*["']([^"']*)["']/i, 1].to_s
            name = alt[%r{view\s+(.+?)(?:’s|'s|â€™s?)\s+profile}i, 1].to_s.strip
          end
          name = strip_html(inner) if name.empty?
          name = name.gsub(/\s+/, " ").strip
          next if name.empty?

          {
            "name" => name,
            "profile_url" => "https://www.linkedin.com/in/#{slug}",
            "slug" => slug,
            "company" => company_name.to_s.strip.empty? ? nil : company_name.to_s.strip,
            "source" => "linkedin_public_company_page"
          }.compact
        end.first(12)
      end

      # 把公司名归一化为小写词元，用于比较登记名、LinkedIn 卡片公司与目标公司名。
      def company_tokens(value)
        text = value.to_s.downcase.gsub(
          /\b(?:inc|incorporated|ltd|limited|llc|llp|plc|corp|corporation|co|company|group|holdings|holding|berhad|bhd|sdn|gmbh|ag|sa|sas|pty)\b\.?/,
          " "
        )
        text.gsub(/[^\p{L}\p{N}]+/u, " ").strip.split
      end

      # 判断候选公司名（如 LinkedIn 推荐卡片副标题、个人档案 worksFor）是否匹配目标公司。
      # 使用词元集合比较而不是简单子串，避免 Grab 误匹配 GrabFood。
      def company_match?(candidate, targets)
        candidate_tokens = company_tokens(candidate)
        return false if candidate_tokens.empty?

        Array(targets).any? do |target|
          target_tokens = company_tokens(target)
          next false if target_tokens.empty?

          candidate_tokens == target_tokens ||
            (candidate_tokens.length >= target_tokens.length && (target_tokens - candidate_tokens).empty?) ||
            (candidate_tokens.length < target_tokens.length && (candidate_tokens - target_tokens).empty?)
        end
      end

      # 解析公开 LinkedIn 个人档案页（访客态）：提取 Person JSON-LD 与 og:description 中的公开信息。
      # 仅整理页面公开展示的摘要、当前公司、地点、关注者与教育信息；被掩码的字段不会输出。
      def parse_linkedin_profile(html, url:)
        source = html.to_s
        nodes = json_ld_nodes(source)
        person = nodes.find { |node| node.is_a?(Hash) && node_types(node).any? { |type| type.casecmp("Person").zero? } } || {}
        og_title = meta_content(source, "og:title").to_s
        og_desc = meta_content(source, "og:description").to_s
        title_main = og_title.split(/\s+\|\s+LinkedIn\z/i).first.to_s.strip
        title_suffix = title_main.include?(" - ") ? title_main.split(" - ").last.to_s.strip : nil
        name = person["name"].to_s.strip
        name = title_main.split(" - ").first.to_s.strip if name.empty?
        summary = person["description"].to_s.strip
        summary = og_desc.split(" · ").first.to_s.strip if summary.empty?
        organizations = linkedin_works_for(person["worksFor"])
        current_companies = organizations.map { |org| org["name"] }.uniq
        og_experience = og_desc[/\bExperience:\s*(.+?)(?:\s*·\s*|\z)/, 1].to_s
        og_experience.split(/[,;]/).each do |company|
          company = company.strip
          current_companies << company unless company.empty? || current_companies.include?(company)
        end
        location = format_address(person["address"])
        location ||= og_desc[/\bLocation:\s*([^·]+?)(?:\s*·|\z)/, 1].to_s.strip
        connections = og_desc[/\b([\d,]+\+?)\s+connections\b/i, 1].to_s.strip
        job_title = Array(person["jobTitle"]).filter_map do |item|
          text = item.is_a?(String) ? item.strip : ""
          text if !text.empty? && !text.include?("*")
        end.first
        education = []
        alumni = person["alumniOf"]
        alumni = alumni.is_a?(Array) ? alumni : [alumni].compact
        alumni.each do |item|
          next unless item.is_a?(Hash)

          school = item["name"].to_s.strip
          education << school if !school.empty? && !school.include?("*")
        end
        og_school = og_desc[/\bEducation:\s*([^·]+?)(?:\s*·|\z)/, 1].to_s.strip
        education << og_school unless og_school.empty?
        followers = linkedin_followers(person["interactionStatistic"])
        {
          "name" => name.empty? ? nil : name,
          "summary" => summary.empty? ? nil : summary,
          "location" => location.to_s.strip.empty? ? nil : location.to_s.strip,
          "current_companies" => current_companies.empty? ? nil : current_companies,
          "organizations" => organizations.empty? ? nil : organizations,
          "job_title" => job_title,
          "education" => education.empty? ? nil : education.uniq,
          "followers" => followers,
          "connections" => connections.empty? ? nil : connections,
          "profile_company" => title_suffix.empty? ? nil : title_suffix,
          "profile_url" => url.to_s
        }.compact
      end

      def linkedin_works_for(value)
        list = value.is_a?(Array) ? value : [value].compact
        list.filter_map do |item|
          next unless item.is_a?(Hash)

          name = item["name"].to_s.strip
          next if name.empty?

          {
            "name" => name, "url" => item["url"].to_s.strip,
            "location" => item["location"].to_s.strip
          }.reject { |_key, val| val.empty? }
        end
      end

      def linkedin_followers(value)
        list = value.is_a?(Array) ? value : [value].compact
        stat = list.find do |item|
          item.is_a?(Hash) &&
            (item["name"].to_s.casecmp("Follows").zero? || item["interactionType"].to_s.include?("FollowAction"))
        end
        count = stat && stat["userInteractionCount"].to_i
        count&.positive? ? count : nil
      end

      # 解析公开 LinkedIn 个人档案页的 “similar profiles” 推荐卡片：
      # 每张卡片包含姓名、当前公司副标题、关注者与地点；只返回卡片数据，不在此处请求更多页面。
      def linkedin_browsemap_profiles(html)
        source = html.to_s
        chunks = source.split(/data-impression-id=["']public_profile_browsemap/i).drop(1)
        chunks.filter_map do |chunk|
          fragment = chunk[0, 4000]
          slug_value = fragment[%r{linkedin\.com/in/([A-Za-z0-9_-]+)}, 1].to_s.downcase
          next if slug_value.empty?

          name = strip_html(fragment[%r{<h3[^>]*base-aside-card__title[^>]*>(.*?)</h3>}im, 1].to_s)
          next if name.empty?

          company = strip_html(fragment[%r{<p[^>]*base-aside-card__subtitle[^>]*>(.*?)</p>}im, 1].to_s)
          meta_start = fragment.index("base-aside-card__metadata")
          meta_chunk = meta_start ? fragment[meta_start, 500].to_s.split(/base-aside-card__action|<\/li>/i, 2).first.to_s : ""
          parts = meta_chunk.scan(/<div[^>]*>([^<]*)<\/div>/i).flatten.map { |part| strip_html(part) }
                           .reject { |part| part.empty? || part.match?(/\Aview profile\z/i) }
          followers = parts.find { |part| part.match?(/followers?\b/i) }
          location = parts.find { |part| !part.match?(/followers?\b/i) }
          {
            "slug" => slug_value,
            "name" => name,
            "profile_url" => "https://www.linkedin.com/in/#{slug_value}",
            "company" => company.empty? ? nil : company,
            "followers_label" => followers,
            "location" => location
          }.compact
        end.uniq { |card| card["slug"] }
      end

      # 解析公司官网首页：提取 Organization JSON-LD、公开联系方式与同站的团队/管理层页面链接。
      def parse_website(html, base_url)
        source = html.to_s
        nodes = json_ld_nodes(source)
        org = org_node(nodes) || {}
        website = org["url"].to_s.strip
        website = base_url.to_s if website.empty?
        name = org["name"].to_s.strip
        name = (meta_content(source, "og:site_name") || html_title(source)).to_s.strip if name.empty?
        description = org["description"].to_s.strip
        description = meta_content(source, "description").to_s.strip if description.empty?
        profile = {
          "name" => name.empty? ? nil : name,
          "description" => description.empty? ? nil : description,
          "website" => website,
          "same_as" => same_as_links(org["sameAs"]),
          "emails" => public_emails(source, org["email"]),
          "phones" => public_phones(org["telephone"]),
          "address" => format_address(org["address"]),
          "employee_count" => number_of_employees(org["numberOfEmployees"])
        }.compact
        { "profile" => profile, "team_links" => team_links(source, base_url) }
      end

      def public_emails(html, org_email)
        raw = Array(org_email).flatten.map(&:to_s) + html.to_s.scan(/href\s*=\s*["']mailto:([^"'?]+)/i).flatten
        raw.map { |email| CGI.unescapeHTML(email.to_s).sub(/\Amailto:/i, "").strip.downcase }
           .select { |email| email.match?(/\A[^@\s]+@[^@\s]+\.[^@\s]+\z/) }
           .uniq.first(5)
      end

      def public_phones(value)
        Array(value).flatten.map(&:to_s).map(&:strip).reject(&:empty?).uniq.first(5)
      end

      # 只保留与 base_url 同主机的团队/管理层链接，去重后最多返回 4 条候选。
      def team_links(html, base_url)
        base = begin
          URI.parse(base_url.to_s)
        rescue URI::InvalidURIError
          nil
        end
        return [] unless base.is_a?(URI::HTTP) && base.host

        links = []
        html.to_s.scan(%r{<a\b[^>]*href\s*=\s*["']([^"'#]+)["'][^>]*>(.*?)</a>}im).each do |href, inner|
          text = strip_html(inner)
          next unless href.match?(TEAM_PATH_PATTERN) || text.match?(TEAM_TEXT_PATTERN)
          next if href.match?(/\A(?:mailto|tel|javascript):/i)

          resolved = begin
            URI.join(base_url.to_s, href)
          rescue URI::InvalidURIError, ArgumentError
            next
          end
          next unless resolved.is_a?(URI::HTTP) && resolved.host == base.host
          next if resolved.path.to_s.match?(/\.(?:pdf|jpe?g|png|gif|svg|zip|docx?|xlsx?)\z/i)
          next if resolved.path.to_s == base.path.to_s && resolved.query.nil?

          link = resolved.to_s.sub(/#.*\z/, "")
          next if links.any? { |entry| entry["url"] == link }

          links << { "url" => link, "text" => text.empty? ? resolved.path.to_s : text }
        end
        links.first(4)
      end

      # 解析 sitemap.xml 中与团队/领导层/关于页面匹配的同主站链接。
      def sitemap_team_links(xml, base_url)
        base = begin
          URI.parse(base_url.to_s)
        rescue URI::InvalidURIError
          nil
        end
        return [] unless base.is_a?(URI::HTTP) && base.host

        links = []
        xml.to_s.scan(%r{<loc>\s*([^<\s]+)\s*</loc>}i).flatten.each do |raw|
          url = CGI.unescapeHTML(raw.to_s.strip)
          uri = begin
            URI.parse(url)
          rescue URI::InvalidURIError
            next
          end
          next unless uri.is_a?(URI::HTTP) && uri.host == base.host
          next unless uri.path.to_s.match?(TEAM_PATH_PATTERN)
          next if uri.path.to_s.match?(/\.(?:xml|pdf|jpe?g|png|gif|svg|zip)\z/i)

          links << { "url" => url, "text" => uri.path.to_s } unless links.any? { |entry| entry["url"] == url }
        end
        links.first(8)
      end

      # 判断字符串是否像真实人名：限制词数、拒绝职位/导航停用词，支持拉丁姓名与中文姓名。
      def person_name?(text)
        value = strip_html(text).sub(/\A[^\p{L}]+/u, "").sub(/[^\p{L}.]+$/u, "").strip
        return false if value.empty? || value.length > 60

        normalized = value.downcase.gsub(/[^\p{L}\p{N}]+/u, " ").strip
        return false if normalized.empty? || normalized.split.any? { |token| NAME_STOPWORDS.include?(token) }
        return false if normalized.match?(/\A(?:what s|whats) new\z/)
        return false if value.match?(ROLE_TITLE_PATTERN)
        return true if value.match?(/\A\p{Han}{2,4}\z/)

        tokens = value.split(/\s+/)
        tokens = tokens.drop(1) if tokens.length > 1 && HONORIFICS.include?(tokens.first.downcase.delete("."))
        return false unless tokens.length.between?(2, 5)

        tokens.all? { |token| token.match?(/\A[\p{Lu}\p{Lt}][\p{L}'’.-]*\z/u) }
      end

      # 从 schema.org Person 微数据卡片中提取姓名、职位、链接与邮箱。
      def microdata_people(html, page_url)
        source = html.to_s
        source.scan(%r{<[a-z0-9]+[^>]*itemtype=["'][^"']*schema\.org/Person["'][^>]*>(.*?)(?=<[a-z0-9]+[^>]*itemtype=["'][^"']*schema\.org/Person|</body>|\z)}im).filter_map do |match|
          chunk = match.is_a?(Array) ? match.first.to_s : match.to_s
          body = chunk[0, 5000]
          name = microdata_value(body, "name").to_s
          next unless person_name?(name)

          job_title = microdata_value(body, "jobTitle").to_s
          url = microdata_value(body, "url").to_s
          email = microdata_value(body, "email").to_s
          {
            "name" => strip_html(name),
            "job_title" => strip_html(job_title),
            "url" => url.match?(%r{\Ahttps?://}i) ? url : page_url.to_s,
            "email" => email.empty? ? nil : email.sub(/\Amailto:/i, ""),
            "company" => nil,
            "source_page" => page_url.to_s,
            "extraction" => "microdata"
          }.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
        end
      end

      def microdata_value(chunk, property)
        tag = chunk.match(%r{<[a-z0-9]+[^>]*itemprop=["']#{Regexp.escape(property)}["'][^>]*>}im)
        return nil unless tag

        attrs = tag[0]
        content = attrs[/\bcontent=["']([^"']+)["']/i, 1] || attrs[/\bhref=["']([^"']+)["']/i, 1]
        return strip_html(content) unless content.nil? || content.empty?

        after = chunk[tag.end(0).to_i..].to_s
        inner = after.split(/<\/[a-z0-9]+>/i, 2).first.to_s
        strip_html(inner)
      end

      # 从 Next.js / Nuxt 等公开页面内嵌 JSON 中提取团队与领导层人物（仅当路径包含 team/people/leadership 等词）。
      def embedded_json_people(html, page_url)
        scripts = html.to_s.scan(%r{<script\b(?=[^>]*\btype=["']application/json["'])(?=[^>]*\bid=["'][^"']*(?:next|nuxt|state|initial|store|data)[^"']*["'])[^>]*>(.*?)</script>}im).flatten
        results = []
        scripts.each do |raw|
          document = begin
            JSON.parse(raw.to_s.strip)
          rescue JSON::ParserError
            next
          end
          stack = [[document, [], 0]]
          visited = 0
          until stack.empty?
            value, path, depth = stack.pop
            visited += 1
            break if visited > 6000

            if value.is_a?(Hash)
              if path.join("/").match?(PEOPLE_PATH_PATTERN)
                person = embedded_person(value, page_url)
                results << person if person
              end
              if depth < 8
                value.each { |key, child| stack << [child, path + [key.to_s], depth + 1] if child.is_a?(Hash) || child.is_a?(Array) }
              end
            elsif value.is_a?(Array) && depth < 8
              value.each { |child| stack << [child, path, depth + 1] if child.is_a?(Hash) || child.is_a?(Array) }
            end
          end
        end
        results.uniq { |person| person["name"].downcase }
      end

      def embedded_person(hash, page_url)
        name = hash["name"] || hash["fullName"] || hash["full_name"]
        if name.nil?
          first = hash["firstName"] || hash["first_name"]
          last = hash["lastName"] || hash["last_name"]
          name = "#{first} #{last}" if first.is_a?(String) && last.is_a?(String)
        end
        title = hash["jobTitle"] || hash["job_title"] || hash["title"] || hash["position"] || hash["role"] || hash["designation"]
        return nil unless name.is_a?(String) && title.is_a?(String)

        name = strip_html(name)
        title = strip_html(title)
        return nil if name.empty? || title.empty? || title.length > 120 || !person_name?(name)

        url = hash["url"] || hash["profileUrl"] || hash["profile_url"] || hash["linkedin"] || hash["linkedinUrl"]
        url = nil unless url.is_a?(String) && url.match?(%r{\Ahttps?://}i)
        email = hash["email"].is_a?(String) ? hash["email"].sub(/\Amailto:/i, "").strip : nil
        {
          "name" => name, "job_title" => title, "url" => url || page_url.to_s,
          "email" => email, "company" => nil, "source_page" => page_url.to_s,
          "extraction" => "embedded_json"
        }.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
      end

      # 从团队/领导层页面的 HTML 卡片中提取姓名 + 职位（适用于没有 JSON-LD 的官网）。
      # 只信任路径/标题属于团队类页面，并要求姓名附近出现明确的职位词，字体卡片中的新闻/客户评价不会被误报。
      def html_team_card_people(html, page_url)
        source = html.to_s.split(/<footer\b/i, 2).first.to_s
        team_page = page_url.to_s.match?(TEAM_PATH_PATTERN) || html_title(source).match?(TEAM_TEXT_PATTERN)
        return [] unless team_page

        people = []
        source.to_enum(:scan, %r{<h[2-5]\b[^>]*>(.*?)</h[2-5]>}im).each do
          match = Regexp.last_match
          name = strip_html(match[1].to_s)
          next unless person_name?(name)

          after = source[match.end(0).to_i, 1000].to_s
          lines = visible_lines(after).first(14)
          role_line = lines.find { |line| line.length <= 90 && !line.casecmp(name).zero? && line.match?(ROLE_TITLE_PATTERN) }
          next unless role_line

          email = after[/href=["']mailto:([^"'?]+)/i, 1]
          linkedin = after[%r{href=["']([^"']*linkedin\.com/in/[^"']+)["']}i, 1]
          people << {
            "name" => name,
            "job_title" => role_line.sub(/[|·•,;:]\s*\z/, "").strip,
            "url" => linkedin || page_url.to_s,
            "linkedin_url" => linkedin,
            "email" => email,
            "company" => nil,
            "source_page" => page_url.to_s,
            "extraction" => "html_team_card"
          }.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
        end
        people.uniq { |person| person["name"].downcase }
      end

      # 合并 JSON-LD、微数据、内嵌 JSON 与 HTML 团队卡片中的公开人物，按姓名去重并保留更完整的字段。
      def people_from_website(html, page_url)
        source = html.to_s
        people = person_nodes(json_ld_nodes(source)).filter_map do |node|
          name = node["name"].to_s.strip
          next if name.empty?

          works = node["worksFor"]
          company = works.is_a?(Hash) ? works["name"].to_s : works.to_s
          job_title = node["jobTitle"]
          job_title = job_title.is_a?(Array) ? job_title.map(&:to_s).join(" / ") : job_title.to_s
          {
            "name" => name,
            "job_title" => job_title.strip,
            "url" => node["url"].to_s.strip.empty? ? page_url.to_s : node["url"].to_s.strip,
            "same_as" => same_as_links(node["sameAs"]),
            "email" => node["email"].to_s.sub(/\Amailto:/i, "").strip,
            "company" => company.strip,
            "source_page" => page_url.to_s,
            "extraction" => "json_ld"
          }.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
        end
        people.concat(microdata_people(source, page_url))
        people.concat(embedded_json_people(source, page_url))
        people.concat(html_team_card_people(source, page_url))
        merged = {}
        people.each do |person|
          key = person["name"].to_s.downcase.gsub(/\s+/, " ").strip
          next if key.empty?

          if merged[key]
            merged[key] = person.merge(merged[key]) { |_field, newer, older| older.to_s.strip.empty? ? newer : older }
          else
            merged[key] = person
          end
        end
        merged.values
      end

      # ---- Wikidata 辅助方法 ----
      def wikidata_search_url(query)
        "https://www.wikidata.org/w/api.php?action=wbsearchentities&search=#{URI.encode_www_form_component(query)}&language=en&uselang=en&format=json&limit=1&type=item"
      end

      def wikidata_entity_url(id)
        "https://www.wikidata.org/w/api.php?action=wbgetentities&ids=#{URI.encode_www_form_component(id)}&props=claims|labels|descriptions|sitelinks/urls&languages=en|zh&format=json"
      end

      def wikidata_labels_url(ids)
        list = Array(ids).map(&:to_s).reject(&:empty?).uniq.first(WIKIDATA_LABEL_LIMIT)
        "https://www.wikidata.org/w/api.php?action=wbgetentities&ids=#{URI.encode_www_form_component(list.join('|'))}&props=labels&languages=en|zh&format=json"
      end

      def wikidata_claim_values(entity, property)
        return [] unless entity.is_a?(Hash)

        Array(entity.dig("claims", property.to_s)).filter_map { |claim| claim.dig("mainsnak", "datavalue", "value") }
      end

      def wikidata_string(entity, property)
        value = wikidata_claim_values(entity, property).first
        text = case value
               when String then value
               when Hash then value["text"]
               end
        text = text.to_s.strip
        text.empty? ? nil : text
      end

      def wikidata_quantity(entity, property)
        value = wikidata_claim_values(entity, property).first
        amount = value.is_a?(Hash) ? value["amount"] : value
        number = amount.to_s.sub(/\A\+/, "").split(".").first
        Integer(number, exception: false)&.then { |parsed| parsed.positive? ? parsed : nil }
      end

      def wikidata_time(entity, property)
        value = wikidata_claim_values(entity, property).first
        time = value.is_a?(Hash) ? value["time"].to_s : ""
        match = time.match(/\A[+-]?(\d{4})-(\d{2})-(\d{2})/)
        return nil unless match

        year, month, day = match.captures
        return year if month == "00"
        return "#{year}-#{month}" if day == "00"

        "#{year}-#{month}-#{day}"
      end

      def wikidata_ref_ids(entity, property)
        wikidata_claim_values(entity, property).filter_map do |value|
          next unless value.is_a?(Hash)

          id = value["id"].to_s
          id if id.match?(/\AQ\d+\z/)
        end.uniq
      end

      def wikidata_label_ids(entity)
        WIKIDATA_REF_PROPERTIES.flat_map { |property| wikidata_ref_ids(entity, property) }.uniq.first(WIKIDATA_LABEL_LIMIT)
      end

      def localized_value(map)
        return nil unless map.is_a?(Hash)

        entry = map["en"] || map["zh"] || map.values.first
        entry.is_a?(Hash) ? entry["value"].to_s : nil
      end

      # 解析 Wikidata 实体：整理官方站点、社交账号、员工数、成立时间、注册地、高管/董事与创始人等公开声明。
      # labels 为预先批量取回的 QID -> labels 哈希，用于把关联实体 ID 还原为可读名称。
      def parse_wikidata_entity(document, id, labels: {})
        entity = document.is_a?(Hash) ? document.dig("entities", id) : nil
        return nil unless entity.is_a?(Hash) && !entity.key?("missing")

        label_of = lambda do |qid|
          entry = labels[qid]
          text = entry.is_a?(Hash) ? localized_value(entry) : entry.to_s
          text.to_s.strip.empty? ? qid : text.to_s.strip
        end
        ref_names = ->(property) { wikidata_ref_ids(entity, property).map { |qid| label_of.call(qid) }.uniq }
        people = []
        { "P112" => "founder", "P169" => "chief executive officer", "P1037" => "director / manager" }.each do |property, role|
          wikidata_ref_ids(entity, property).each do |qid|
            people << { "wikidata_id" => qid, "name" => label_of.call(qid), "role" => role }
          end
        end
        facts = {
          "wikidata_id" => id,
          "wikidata_url" => "https://www.wikidata.org/wiki/#{id}",
          "name" => localized_value(entity["labels"]),
          "description" => localized_value(entity["descriptions"]),
          "official_website" => wikidata_string(entity, "P856"),
          "linkedin_company_id" => wikidata_string(entity, "P4264"),
          "github_org" => wikidata_string(entity, "P2037"),
          "x_username" => wikidata_string(entity, "P2002"),
          "employees" => wikidata_quantity(entity, "P1128"),
          "inception" => wikidata_time(entity, "P571"),
          "instance_of" => ref_names.call("P31"),
          "headquarters" => ref_names.call("P159"),
          "founders" => ref_names.call("P112"),
          "ceos" => ref_names.call("P169"),
          "directors" => ref_names.call("P1037"),
          "legal_form" => ref_names.call("P1454").first,
          "country" => ref_names.call("P17").first,
          "industry" => ref_names.call("P452"),
          "parent_org" => ref_names.call("P749"),
          "subsidiaries" => ref_names.call("P355"),
          "stock_exchanges" => ref_names.call("P414"),
          "people" => people
        }
        facts.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
      end

      # 判断 Wikidata 顶部匹配结果是否像公司/机构，避免把同名人物误当成公司档案。
      def wikidata_company_like?(facts)
        return false unless facts.is_a?(Hash)

        types = Array(facts["instance_of"]).join(" ")
        strong_signal = facts["legal_form"] || facts["linkedin_company_id"] || facts["employees"] ||
                        facts["inception"] || !Array(facts["people"]).empty?
        return false if types.match?(PERSON_TYPE_PATTERN) && !strong_signal

        types.match?(/company|business|enterprise|organi[sz]ation|corporation|holding|bank|institution|brand|subsidiar|joint venture|startup|airline|retailer|manufacturer|software|financial|investment|fund|publisher|hotel|restaurant|hospital|university|school|airport|railway/i) ||
          strong_signal || facts["official_website"]
      end
    end
  end
end
