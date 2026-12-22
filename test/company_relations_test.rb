# frozen_string_literal: true

require "test_helper"

# 公司关系自动链接测试：官网实体抽取、域名验证、社交账号与图谱关联（不硬编码任何公司/产品/域名）。
class CompanyRelationsServiceTest < Minitest::Test
  HOME_HTML = <<~HTML
    <html><head><title>Acme Labs | Investment Research</title>
    <meta property="og:site_name" content="Acme Labs">
    <script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Acme Labs","url":"https://acme.example","sameAs":["https://www.linkedin.com/company/acmelabs","https://www.facebook.com/acmelabs"]}</script>
    </head><body>
    <nav>
      <a href="/valuefarm/">ValueFarm</a>
      <a href="/algobox/">Algobox</a>
      <a href="/about-us/">About Us</a>
      <a href="/contact-us/">Contact Us</a>
      <a href="/privacy-policy/">Privacy Policy</a>
      <a href="https://learning.acme.example/">Learning Hub</a>
    </nav>
    <p>Through our joint venture with Global Entrepreneur Xchange (GEX), we serve business owners.</p>
    <a href="https://www.facebook.com/acmelabs">Facebook</a>
    <a href="https://www.instagram.com/acmelabs">Instagram</a>
    <a href="https://x.com/acmelabs">X</a>
    <a href="https://www.youtube.com/watch?v=abc123">Video</a>
    <a href="https://www.youtube.com/user/AcmeLabsOfficial">YouTube channel</a>
    <a href="https://youtu.be/abc123">YouTube short link</a>
    <a href="https://www.facebook.com/profile.php?id=100012345">Facebook profile</a>
    <a href="https://www.instagram.com/p/Cxyz123/">Instagram post</a>
    <a href="https://x.com/acmelabs/status/12345">X post</a>
    <a href="https://www.facebook.com/permalink.php?story_fbid=1&id=2">Facebook post</a>
    <a href="https://my.linkedin.com/company/acmelabs">LinkedIn</a>
    </body></html>
  HTML

  def test_social_profiles_linked_entities_and_text_entities
    profiles = HongLing::Services::CompanyRelations.social_profiles(HOME_HTML, "https://acme.example/")
    platforms = profiles.group_by { |profile| profile["platform"] }
    assert_equal %w[facebook instagram linkedin x youtube], platforms.keys.sort
    assert_equal "acmelabs", platforms["facebook"].first["handle"]
    assert_equal "https://www.facebook.com/acmelabs", platforms["facebook"].first["url"]
    facebook_urls = platforms["facebook"].map { |profile| profile["url"] }
    assert_includes facebook_urls, "https://www.facebook.com/profile.php?id=100012345"
    refute facebook_urls.any? { |url| url.include?("permalink.php") }
    assert_equal "https://www.linkedin.com/company/acmelabs", platforms["linkedin"].first["url"]
    assert_equal ["user/AcmeLabsOfficial"], platforms["youtube"].map { |profile| profile["handle"] }
    refute profiles.any? { |profile| profile["url"].include?("/watch") }
    refute profiles.any? { |profile| profile["url"].include?("youtu.be") }
    assert_equal ["https://www.instagram.com/acmelabs"], platforms["instagram"].map { |profile| profile["url"] }
    assert_equal ["https://x.com/acmelabs"], platforms["x"].map { |profile| profile["url"] }

    linked = HongLing::Services::CompanyRelations.linked_entities(HOME_HTML, "https://acme.example/")
    names = linked["entities"].map { |entry| entry["name"] }
    assert_includes names, "ValueFarm"
    assert_includes names, "Algobox"
    refute_includes names, "Contact Us"
    refute_includes names, "Privacy Policy"
    refute_includes names, "About Us"
    assert_includes linked["subdomains"].map { |entry| entry["host"] }, "learning.acme.example"
    assert_includes linked["relation_pages"].map { |entry| entry["url"] }, "https://acme.example/about-us/"

    text_entities = HongLing::Services::CompanyRelations.text_entities(HOME_HTML, "https://acme.example/")
    gex = text_entities.find { |entry| entry["name"] == "Global Entrepreneur Xchange" }
    refute_nil gex
    assert_equal "GEX", gex["acronym"]
    assert_equal "joint_venture", gex["relation"]
  end

  def test_linked_entities_skip_navigation_language_platform_and_infra_subdomains
    html = <<~HTML
      <html><body>
      <a href="/de/">Deutsch</a>
      <a href="/changelog">Changelog</a>
      <a href="/facebook">Facebook</a>
      <a href="/substack">Substack New</a>
      <a href="/our-community">Our Community</a>
      <a href="/transparent-pricing">Transparent Pricing</a>
      <a href="/free-tools/image-resizer">Facebook Image Resizer</a>
      <a href="/social-media-marketing">Social Media Marketing 101</a>
      <a href="/toolbox/">Toolbox</a>
      <a href="https://login.acme.example/">Login</a>
      <a href="https://publish.acme.example/">Publish</a>
      </body></html>
    HTML
    linked = HongLing::Services::CompanyRelations.linked_entities(html, "https://acme.example/")
    names = linked["entities"].map { |entry| entry["name"] }
    assert_equal ["Toolbox"], names
    hosts = linked["subdomains"].map { |entry| entry["host"] }
    assert_includes hosts, "publish.acme.example"
    refute_includes hosts, "login.acme.example"
  end

  def test_merge_entities_filters_self_and_generic_institutions
    candidates = [
      { "name" => "ValueFarm", "relation" => "product_or_service", "extraction" => "internal_link", "confidence" => 0.72 },
      { "name" => "Value Farm", "relation" => "brand", "extraction" => "json_ld", "confidence" => 0.88 },
      { "name" => "Global Entrepreneur Xchange", "acronym" => "GEX", "relation" => "joint_venture", "extraction" => "text_pattern", "confidence" => 0.72 },
      { "name" => "Human Resource Development Corporation", "acronym" => "HRDC", "relation" => "product_or_service", "extraction" => "text_pattern", "confidence" => 0.72 },
      { "name" => "Acme Labs", "relation" => "associated_entity", "extraction" => "internal_link", "confidence" => 0.72 }
    ]
    merged = HongLing::Services::CompanyRelations.merge_entities(candidates, company_names: ["Acme Labs"])
    names = merged.map { |entry| entry["name"] }
    assert_includes names, "ValueFarm"
    assert_includes names, "Global Entrepreneur Xchange"
    refute_includes names, "Human Resource Development Corporation"
    refute_includes names, "Acme Labs"
    gex = merged.find { |entry| entry["name"] == "Global Entrepreneur Xchange" }
    assert_equal "Global Entrepreneur Xchange (GEX)", gex["display_name"]
    assert_includes gex["aliases"], "GEX"
  end

  def test_domain_candidates_and_verification_require_company_evidence
    valuefarm = { "name" => "ValueFarm", "aliases" => [] }
    gex = { "name" => "Global Entrepreneur Xchange", "aliases" => ["GEX"] }
    assert_equal "valuefarm.com", HongLing::Services::CompanyRelations.entity_domain_candidates(valuefarm, official_domain: "acme.example").first
    gex_candidates = HongLing::Services::CompanyRelations.entity_domain_candidates(gex, official_domain: "acme.example")
    assert_includes gex_candidates, "globalentrepreneurxchange.com"
    assert_includes gex_candidates, "globalentrepreneur.com"

    valuefarm_html = '<html><head><title>ValueFarm | Investing Platform</title></head><body><p>Operated by Acme Labs Sdn Bhd.</p><a href="https://acme.example">Acme Labs</a></body></html>'
    verified = HongLing::Services::CompanyRelations.verify_related_domain(
      valuefarm_html, host: "valuefarm.com", company_names: ["Acme Labs"], official_domain: "acme.example", entity: valuefarm
    )
    refute_nil verified
    assert_equal "company_mention", verified["verification"]

    script_only_html = '<html><head><title>Insights | Learning Solutions</title></head><body><p>Corporate learning programmes.</p><script>window.AI_buffer = "buffer";</script></body></html>'
    assert_nil HongLing::Services::CompanyRelations.verify_related_domain(
      script_only_html, host: "insights.com", company_names: ["Buffer"], official_domain: "buffer.com",
      entity: { "name" => "Insights", "aliases" => [] }
    )

    unrelated_html = '<html><head><title>Learning Hub | K12 Learning</title></head><body><p>A generic education portal for students.</p></body></html>'
    unrelated = HongLing::Services::CompanyRelations.verify_related_domain(
      unrelated_html, host: "learninghub.com", company_names: ["Acme Labs"], official_domain: "acme.example",
      entity: { "name" => "Learning Hub", "aliases" => [] }
    )
    assert_nil unrelated
  end
end

class CompanyRelationsCollectorTest < Minitest::Test
  def html_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def test_scrapes_official_site_and_links_brands_verified_domains_and_socials
    node_page_html = <<~HTML
      <html><head><title>Acme Labs | Investment Research</title>
      <meta property="og:site_name" content="Acme Labs">
      <script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Acme Labs","url":"https://acme.example","sameAs":["https://www.linkedin.com/company/acmelabs"]}</script>
      </head><body>
      <nav><a href="/valuefarm/">ValueFarm</a><a href="/algobox/">Algobox</a><a href="/about-us/">About Us</a><a href="/privacy-policy/">Privacy Policy</a></nav>
      <p>Through our joint venture with Global Entrepreneur Xchange (GEX), we serve business owners.</p>
      <a href="https://www.facebook.com/acmelabs">Facebook</a>
      <a href="https://www.youtube.com/watch?v=abc123">Video</a>
      <a href="https://www.youtube.com/user/AcmeLabsOfficial">YouTube</a>
      </body></html>
    HTML
    about_html = <<~HTML
      <html><head><title>About Acme Labs</title></head><body>
      <p>Acme Labs builds products for investors. Our joint venture partner Global Entrepreneur Xchange (GEX) supports founders.</p>
      <a href="https://www.instagram.com/acmelabs">Instagram</a>
      </body></html>
    HTML
    valuefarm_html = <<~HTML
      <html><head><title>ValueFarm | Investment Platform</title></head><body>
      <p>ValueFarm is operated by Acme Labs Sdn Bhd.</p><a href="https://acme.example">Acme Labs</a>
      </body></html>
    HTML
    gex_html = <<~HTML
      <html><head><title>Homepage - GEX</title><meta property="og:site_name" content="GEX"></head><body>
      <img alt="Acme Labs" title="Acme Labs"><p>GEX supports entrepreneurs.</p>
      </body></html>
    HTML
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when %r{\Ahttps://acme\.example/\z} then html_response(node_page_html, url: url)
      when %r{\Ahttps://acme\.example/about-us/\z} then html_response(about_html, url: url)
      when %r{\Ahttps://valuefarm\.com/\z} then html_response(valuefarm_html, url: url)
      when %r{\Ahttps://globalentrepreneur\.com/\z} then html_response(gex_html, url: url)
      else html_response("<html><title>404</title></html>", status: 404, url: url)
      end
    end
    results = result_from(
      HongLing::Collectors::Company::Relations.new, { type: :domain, value: "acme.example" }, http: http
    )
    brands = results.select { |result| result.kind == "brand_entity" }
    names = brands.map(&:title)
    assert_includes names, "ValueFarm"
    assert_includes names, "Algobox"
    assert_includes names, "Global Entrepreneur Xchange (GEX)"
    refute_includes names, "Contact Us"
    refute_includes names, "Privacy Policy"

    valuefarm = brands.find { |result| result.title == "ValueFarm" }
    assert_equal "https://valuefarm.com/", valuefarm.profile_url
    assert_equal 0.86, valuefarm.confidence
    gex = brands.find { |result| result.title.include?("GEX") }
    assert_equal "https://globalentrepreneur.com/", gex.profile_url
    assert_includes gex.evidence["aliases"], "GEX"
    assert_equal "joint_venture", gex.evidence["relation"]

    domains = results.select { |result| result.kind == "related_domain" }.map(&:title)
    assert_includes domains, "valuefarm.com"
    assert_includes domains, "globalentrepreneur.com"
    refute_includes domains, "learninghub.com"

    socials = results.select { |result| result.kind == "social_profile" }
    social_urls = socials.map(&:profile_url)
    assert_includes social_urls, "https://www.facebook.com/acmelabs"
    assert_includes social_urls, "https://www.linkedin.com/company/acmelabs"
    assert_includes social_urls, "https://www.instagram.com/acmelabs"
    assert_includes social_urls, "https://www.youtube.com/user/AcmeLabsOfficial"
    refute social_urls.any? { |url| url.include?("/watch") }
    assert requests.any? { |url| url == "https://valuefarm.com/" }
  end

  def test_offline_cache_miss_error_is_marked_for_tui
    offline_error = HongLing::OfflineCacheMissError.new("offline mode: no cached response", url: "https://www.wikidata.org/", attempts: 0)
    http = FakeHttp.new { |_m, _url, _b| raise offline_error }
    results = result_from(HongLing::Collectors::Company::Relations.new, { type: :org, value: "Acme Labs" }, http: http)
    assert_equal 1, results.length
    assert_equal "ERROR", results.first.status
    assert_equal true, results.first.evidence["offline_cache_miss"]
  end

  def test_org_name_resolves_candidate_domain_when_wikidata_has_no_entity
    homepage_html = <<~HTML
      <html><head><title>Acme Labs | Investment Research</title>
      <meta property="og:site_name" content="Acme Labs"></head>
      <body><h1>Acme Labs</h1><p>Independent research studio serving public markets.</p></body></html>
    HTML
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      if url.include?("wikidata.org")
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate({ "search" => [] }))
      elsif url == "https://acmelabs.com/"
        html_response(homepage_html, url: url)
      else
        html_response("<html>404</html>", status: 404, url: url)
      end
    end
    env = build_env(http: http)
    site = HongLing::Collectors::Company::Support.resolve_website(env, { type: :org, value: "Acme Labs" })
    assert_equal "FOUND", site["status"]
    assert_equal "domain_guess_verified", site["method"]
    assert_equal "https://acmelabs.com/", site["website"]
    assert_equal "acmelabs.com", site["domain"]
    assert_equal "title_or_organization_name", site.dig("verification", "matched")
    assert_equal "https://acmelabs.com/", requests.find { |url| url.include?("acmelabs.com") }
    assert_equal "blueharbor.com", HongLing::Collectors::Company::Support.website_candidates("Blue Harbor Capital").first
  end

  def test_no_website_emits_nothing_instead_of_manual_links
    http = FakeHttp.new do |_m, url, _b|
      if url.include?("wikidata.org")
        http_response(status: 200, body: JSON.generate({ "search" => [] }), url: url, headers: { "content-type" => "application/json" })
      else
        html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Relations.new, { type: :org, value: "blaalballb" }, http: http)
    assert_empty results
  end
end

class CompanyRelationsGraphTest < Minitest::Test
  def test_graph_links_company_to_brand_domains_and_social_profiles
    seed = HongLing::Models::Seed.new(org: "Acme Labs")
    results = [
      HongLing::Models::Result.new(
        status: "FOUND", kind: "brand_entity", source: "website_relations", category: "company", platform: "official_website",
        target_type: "org", target_value: "Acme Labs", title: "ValueFarm", profile_url: "https://valuefarm.com/",
        confidence: 0.86, slug: "brand:valuefarm",
        evidence: { "name" => "ValueFarm", "display_name" => "ValueFarm", "relation" => "product_or_service", "domain" => "valuefarm.com", "aliases" => [], "extractions" => ["internal_link"] }
      ),
      HongLing::Models::Result.new(
        status: "FOUND", kind: "related_domain", source: "website_relations", category: "company", platform: "related_domain",
        target_type: "org", target_value: "Acme Labs", title: "valuefarm.com", profile_url: "https://valuefarm.com/",
        confidence: 0.86, slug: "domain:valuefarm.com",
        evidence: { "domain" => "valuefarm.com", "relation" => "related_domain", "verification" => "company_mention" }
      ),
      HongLing::Models::Result.new(
        status: "FOUND", kind: "social_profile", source: "website_relations", category: "company", platform: "linkedin",
        target_type: "org", target_value: "Acme Labs", title: "LinkedIn · company/acmelabs", profile_url: "https://www.linkedin.com/company/acmelabs",
        confidence: 0.86, slug: "social:linkedin:company/acmelabs",
        evidence: { "platform" => "linkedin", "handle" => "company/acmelabs", "url" => "https://www.linkedin.com/company/acmelabs" }
      )
    ]
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
    company_id = "org:acme labs"
    assert_equal "Acme Labs", graph.node(company_id).label
    brand = graph.node("org:valuefarm")
    refute_nil brand
    assert_equal "brand_or_product", brand.attributes["entity_role"]
    assert graph.edges.values.any? { |edge| edge.src == company_id && edge.dst == "org:valuefarm" && edge.type == "RELATED_TO" && edge.label == "product_or_service" }
    assert graph.edges.values.any? { |edge| edge.src == company_id && edge.dst == "domain:valuefarm.com" && edge.label == "related_domain" }
    assert graph.edges.values.any? { |edge| edge.src == company_id && edge.dst.start_with?("profile:linkedin:") && edge.label == "official_social_account" }
  end

  def test_graph_tolerates_brand_entity_without_url_and_web_asset_without_host
    seed = HongLing::Models::Seed.new(org: "Acme Labs")
    results = [
      HongLing::Models::Result.new(
        status: "FOUND", kind: "brand_entity", source: "website_relations", category: "company", platform: "official_website",
        target_type: "org", target_value: "Acme Labs", title: "Algobox", profile_url: nil, url: nil,
        confidence: 0.72, slug: "brand:algobox",
        evidence: { "name" => "Algobox", "display_name" => "Algobox", "relation" => "associated_entity", "aliases" => [], "extractions" => ["text_pattern"] }
      ),
      HongLing::Models::Result.new(
        status: "FOUND", kind: "web_asset", source: "urlscan", category: "company", platform: "urlscan",
        target_type: "org", target_value: "Acme Labs", title: "Broken asset", profile_url: nil, url: "",
        confidence: 0.8, slug: "urlscan:broken", evidence: { "company" => "Acme Labs" }
      )
    ]
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
    assert_equal "Algobox", graph.node("org:algobox").label
    assert graph.edges.values.none? { |edge| edge.src == "org:algobox" && edge.type == "MENTIONS" }
  end
end
