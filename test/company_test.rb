# frozen_string_literal: true

require "test_helper"

# 公司调查的离线 fixture：LinkedIn 访客态公司页、官网与团队页、Wikidata、GLEIF 与 GitHub 公开接口。
module CompanyFixtures
  LINKEDIN_HTML = <<~HTML
    <html><head><title>Acme Robotics | LinkedIn</title>
    <meta property="og:description" content="Acme Robotics | 12,345 followers on LinkedIn. Builds public robots.">
    <script type="application/ld+json">{"@context":"http://schema.org","@type":"Organization","name":"Acme Robotics","url":"https://www.linkedin.com/company/acme-robotics","description":"Builds public robots.","numberOfEmployees":{"@type":"QuantitativeValue","value":420},"sameAs":"https://acme.example","slogan":"Robots for all","address":{"@type":"PostalAddress","streetAddress":"1 Robot Way","addressLocality":"Austin","addressRegion":"TX","postalCode":"78701","addressCountry":"US"}}</script>
    </head><body>
    <dl><dt>Industry</dt><dd>Robotics &amp; Automation</dd><dt>Company size</dt><dd>201-500 employees</dd><dt>Founded</dt><dd>2015</dd></dl>
    <section data-test-id="employees-at"><h2>Employees at Acme Robotics</h2>
    <a href="https://www.linkedin.com/in/jane-doe?trk=org-employees" class="base-card"><img alt="Click here to view Jane Doe’s profile"><h3 class="base-main-card__title">Jane Doe</h3></a>
    <a href="https://www.linkedin.com/in/john-roe?trk=org-employees" class="base-card"><h3 class="base-main-card__title">John Roe</h3></a>
    </section></body></html>
  HTML

  HOME_HTML = <<~HTML
    <html><head><title>Acme Robotics</title>
    <meta name="description" content="Acme builds public robots.">
    <script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"Organization","name":"Acme Robotics","url":"https://acme.example","description":"Acme builds public robots.","sameAs":["https://www.linkedin.com/company/acme-robotics","https://x.com/acmerobotics"],"email":"hello@acme.example","telephone":"+1 512 555 0100","address":{"@type":"PostalAddress","addressLocality":"Austin","addressRegion":"TX","addressCountry":"US"},"numberOfEmployees":{"@type":"QuantitativeValue","value":40}}]}</script>
    </head><body>
    <a href="/about">About us</a>
    <a href="/team">Our Team</a>
    <a href="/careers">Careers</a>
    <a href="mailto:jobs@acme.example">Email jobs</a>
    <a href="https://other.example/team">External team</a>
    </body></html>
  HTML

  ABOUT_HTML = <<~HTML
    <html><head><title>About Acme</title>
    <script type="application/ld+json">{"@context":"https://schema.org","@type":"Person","name":"Jane Doe","jobTitle":"Chief Executive Officer","url":"https://acme.example/people/jane","email":"mailto:jane@acme.example","sameAs":["https://www.linkedin.com/in/jane-doe"],"worksFor":{"@type":"Organization","name":"Acme Robotics"}}</script>
    </head><body>About</body></html>
  HTML

  TEAM_HTML = <<~HTML
    <html><head><title>Our Team</title>
    <script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"Person","name":"John Roe","jobTitle":"Head of Engineering","worksFor":{"@type":"Organization","name":"Acme Robotics"}},{"@type":"Organization","name":"Acme Robotics"}]}</script>
    </head><body>Team</body></html>
  HTML

  WIKIDATA_SEARCH = {
    "search" => [{ "id" => "Q12345", "label" => "Acme Robotics", "description" => "robotics company" }]
  }.freeze

  WIKIDATA_ENTITY = {
    "entities" => {
      "Q12345" => {
        "labels" => { "en" => { "value" => "Acme Robotics" }, "zh" => { "value" => "极智机器人" } },
        "descriptions" => { "en" => { "value" => "robotics company" } },
        "claims" => {
          "P31" => [{ "mainsnak" => { "datavalue" => { "value" => { "id" => "Q4830453", "entity-type" => "item" } } } }],
          "P856" => [{ "mainsnak" => { "datavalue" => { "value" => "https://acme.example" } } }],
          "P1128" => [{ "mainsnak" => { "datavalue" => { "value" => { "amount" => "+420", "unit" => "1" } } } }],
          "P571" => [{ "mainsnak" => { "datavalue" => { "value" => { "time" => "+2015-01-00T00:00:00Z", "precision" => 10 } } } }],
          "P159" => [{ "mainsnak" => { "datavalue" => { "value" => { "id" => "Q16559", "entity-type" => "item" } } } }],
          "P112" => [{ "mainsnak" => { "datavalue" => { "value" => { "id" => "Q200", "entity-type" => "item" } } } }],
          "P169" => [{ "mainsnak" => { "datavalue" => { "value" => { "id" => "Q201", "entity-type" => "item" } } } }],
          "P4264" => [{ "mainsnak" => { "datavalue" => { "value" => "acme-robotics" } } }]
        }
      }
    }
  }.freeze

  WIKIDATA_LABELS = {
    "entities" => {
      "Q4830453" => { "labels" => { "en" => { "value" => "business" } } },
      "Q16559" => { "labels" => { "en" => { "value" => "Austin" } } },
      "Q200" => { "labels" => { "en" => { "value" => "Jane Doe" } } },
      "Q201" => { "labels" => { "en" => { "value" => "John Roe" } } }
    }
  }.freeze

  WIKIDATA_HUMAN_ENTITY = {
    "entities" => {
      "Q999" => {
        "labels" => { "en" => { "value" => "Acme Person" } },
        "descriptions" => { "en" => { "value" => "researcher" } },
        "claims" => {
          "P31" => [{ "mainsnak" => { "datavalue" => { "value" => { "id" => "Q5", "entity-type" => "item" } } } }],
          "P856" => [{ "mainsnak" => { "datavalue" => { "value" => "https://acme-person.example" } } }]
        }
      }
    }
  }.freeze

  LINKEDIN_PROFILE_JANE = <<~HTML
    <html><head><title>Jane Doe - Chief Executive Officer - Acme Robotics | LinkedIn</title>
    <meta property="og:title" content="Jane Doe - Acme Robotics | LinkedIn">
    <meta property="og:description" content="Jane leads Acme Robotics. · Experience: Acme Robotics · Education: University of Texas at Austin · Location: Austin, Texas · 500+ connections on LinkedIn.">
    <script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"Person","name":"Jane Doe","description":"Jane leads Acme Robotics.","jobTitle":["Chief Executive Officer"],"url":"https://www.linkedin.com/in/jane-doe","sameAs":"https://www.linkedin.com/in/jane-doe","address":{"@type":"PostalAddress","addressLocality":"Austin","addressCountry":"US"},"worksFor":[{"@type":"Organization","name":"Acme Robotics","url":"https://www.linkedin.com/company/acme-robotics","location":"Austin, Texas, United States"}],"alumniOf":[{"@type":"EducationalOrganization","name":"University of Texas at Austin"}],"interactionStatistic":[{"@type":"InteractionCounter","interactionType":"https://schema.org/FollowAction","name":"Follows","userInteractionCount":2894}]}]}</script>
    </head><body>
    <div data-impression-id="public_profile_browsemap-1">
      <a class="base-card__full-link" href="https://www.linkedin.com/in/john-roe"></a>
      <h3 class="base-aside-card__title font-bold">John Roe</h3>
      <p class="base-aside-card__subtitle">Acme Robotics</p>
      <div class="base-aside-card__metadata"><div>2K followers</div><div>Austin, TX</div></div>
    </div>
    <div data-impression-id="public_profile_browsemap-2">
      <a class="base-card__full-link" href="https://www.linkedin.com/in/sam-lee"></a>
      <h3 class="base-aside-card__title font-bold">Sam Lee</h3>
      <p class="base-aside-card__subtitle">Acme Robotics</p>
      <div class="base-aside-card__metadata"><div>1K followers</div><div>Denver, CO</div></div>
    </div>
    <div data-impression-id="public_profile_browsemap-3">
      <a class="base-card__full-link" href="https://www.linkedin.com/in/other-person"></a>
      <h3 class="base-aside-card__title font-bold">Other Person</h3>
      <p class="base-aside-card__subtitle">Other Corp</p>
      <div class="base-aside-card__metadata"><div>500 followers</div><div>New York, NY</div></div>
    </div>
    </body></html>
  HTML

  LINKEDIN_PROFILE_JOHN = <<~HTML
    <html><head><title>John Roe - Acme Robotics | LinkedIn</title>
    <meta property="og:title" content="John Roe - Acme Robotics | LinkedIn">
    <meta property="og:description" content="John builds robots. · Experience: Acme Robotics · Location: Austin, Texas.">
    <script type="application/ld+json">{"@context":"https://schema.org","@type":"Person","name":"John Roe","description":"John builds robots.","jobTitle":["Head of Engineering"],"url":"https://www.linkedin.com/in/john-roe","worksFor":[{"@type":"Organization","name":"Acme Robotics","url":"https://www.linkedin.com/company/acme-robotics"}],"address":{"@type":"PostalAddress","addressLocality":"Austin"}}</script>
    </head><body></body></html>
  HTML

  WIKIDATA_SPARQL = {
    "results" => {
      "bindings" => [
        {
          "person" => { "type" => "uri", "value" => "http://www.wikidata.org/entity/Q7031568" },
          "personLabel" => { "value" => "Niels Provos" },
          "positionLabel" => { "value" => "software engineer" }
        },
        {
          "person" => { "type" => "uri", "value" => "http://www.wikidata.org/entity/Q200" },
          "personLabel" => { "value" => "Jane Doe" }
        },
        {
          "person" => { "type" => "uri", "value" => "http://www.wikidata.org/entity/Q300" },
          "personLabel" => { "value" => "Susan Fowler" },
          "positionLabel" => { "value" => "Q1234" }
        }
      ]
    }
  }.freeze

  CH_SEARCH_HTML = <<~HTML
    <html><body><ul id="results" class="results-list">
      <li class="type-company">
        <h3><a class="govuk-link" href="/company/10404443" title="View company">STRIPE LIMITED</a></h3>
        <p class="meta crumbtrail"> 10404443 - Incorporated on 30 September 2016 </p>
        <p>Park House, 10 Penn Road, Beaconsfield, England, HP9 2LH</p>
      </li>
      <li class="type-company">
        <h3><a class="govuk-link" href="/company/00000001" title="View company">OTHER CORP</a></h3>
        <p class="meta crumbtrail"> 00000001 - Incorporated on 1 January 2000 </p>
        <p>1 Other Street, London</p>
      </li>
      <li class="type-company">
        <h3><a class="govuk-link" href="/company/09733676" title="View company">STRIPE LTD</a></h3>
        <p class="meta crumbtrail"> 09733676 - Incorporated on 30 September 2015 </p>
        <p>9th Floor, 107 Cheapside, London, EC2V 6DN</p>
      </li>
    </ul></body></html>
  HTML

  CH_OFFICERS_HTML = <<~HTML
    <html><body>
    <div class="appointments-list">
      <div class="appointment-1">
        <h2 class="heading-medium"><span id="officer-name-1"><a class="govuk-link" href="/officers/gYmNE5/appointments">COZENS, David</a></span></h2>
        <dl><dt>Role</dt><dd id="officer-role-1" class="data">Director</dd></dl>
        <dl><dt>Appointed on</dt><dd id="officer-appointed-on-1" class="data">14 August 2015</dd></dl>
        <dl><dt>Nationality</dt><dd id="officer-nationality-1" class="data">British</dd></dl>
        <dl><dt>Occupation</dt><dd id="officer-occupation-1" class="data">Director</dd></dl>
        <dl><dt>Place of residence</dt><dd id="officer-country-of-residence-1" class="data">United Kingdom</dd></dl>
      </div>
      <div class="appointment-2">
        <h2 class="heading-medium"><span id="officer-name-2"><a class="govuk-link" href="/officers/abc123/appointments">DOE, Jane</a></span></h2>
        <dl><dt>Role</dt><dd id="officer-role-2" class="data">Secretary</dd></dl>
        <dl><dt>Appointed on</dt><dd id="officer-appointed-on-2" class="data">1 January 2020</dd></dl>
      </div>
    </div>
    </body></html>
  HTML

  GOOGLE_SEARCH_HTML = <<~HTML
    <html><head><title>Google Search</title></head><body>
    <div class="g"><a href="/url?q=https://www.linkedin.com/in/jane-doe&amp;sa=U&amp;ved=abc"><h3>Jane Doe - Chief Executive Officer - Acme Robotics | LinkedIn</h3></a></div>
    <div class="g"><a href="/url?q=https://www.linkedin.com/in/john-roe&amp;sa=U"><h3>John Roe - Engineer at Acme Robotics | LinkedIn</h3></a></div>
    <div class="g"><a href="/url?q=https://acme.example/about&amp;sa=U"><h3>About Acme Robotics</h3></a></div>
    </body></html>
  HTML

  GOOGLE_BLOCKED_HTML = <<~HTML
    <html><head><title>Google Search</title></head><body>
    Please click here if you are not redirected within a few seconds. If you're having trouble accessing Google Search, please click here.
    </body></html>
  HTML

  GOOGLE_NEWS_RSS = <<~XML
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>"Acme Robotics" - Google News</title>
    <item><title>Acme Robotics names Jane Doe as CEO - Example News</title><link>https://news.example/acme-jane</link><pubDate>Mon, 21 Dec 2026 08:00:00 GMT</pubDate><source url="https://news.example">Example News</source></item>
    <item><title>Acme Robotics opens Austin office</title><link>https://news.example/acme-office</link><pubDate>Sun, 20 Dec 2026 08:00:00 GMT</pubDate><source url="https://news.example">Austin Daily</source></item>
    </channel></rss>
  XML

  GOOGLE_EMPTY_NEWS_RSS = '<?xml version="1.0"?><rss version="2.0"><channel><title>none</title></channel></rss>'

  HACKERTARGET_CSV = "www.acme.example,93.184.216.34\napi.acme.example,8.8.8.8\nother.example,1.1.1.1\n"

  CRTSH_JSON = [
    { "common_name" => "blog.acme.example", "name_value" => "blog.acme.example\n*.cdn.acme.example" },
    { "common_name" => "acme.example", "name_value" => "acme.example" }
  ].freeze

  URLSCAN_JSON = {
    "results" => [
      {
        "_id" => "scan-uuid-1",
        "task" => { "url" => "https://www.acme.example/login", "domain" => "www.acme.example", "apexDomain" => "acme.example", "time" => "2026-12-20T10:00:00Z" },
        "page" => {
          "domain" => "www.acme.example", "apexDomain" => "acme.example", "ip" => "93.184.216.34",
          "asn" => "AS15133", "asnname" => "EDGECAST", "server" => "nginx", "status" => "200",
          "country" => "US", "title" => "Acme login", "tlsIssuer" => "Let's Encrypt"
        }
      },
      {
        "_id" => "scan-uuid-2",
        "task" => { "url" => "https://unrelated.example/", "domain" => "unrelated.example" },
        "page" => { "domain" => "unrelated.example", "ip" => "1.1.1.1" }
      }
    ]
  }.freeze

  INTERNETDB_JSON = {
    "cpes" => ["cpe:/a:nginx:nginx"], "hostnames" => ["www.acme.example"], "ip" => "93.184.216.34",
    "ports" => [80, 443], "tags" => ["web"], "vulns" => ["CVE-2024-0001"]
  }.freeze

  GLEIF_RECORDS = {
    "data" => [
      {
        "id" => "LEI2",
        "attributes" => {
          "lei" => "LEI2",
          "entity" => {
            "legalName" => { "name" => "Acme Robotics Ltd" }, "status" => "INACTIVE", "jurisdiction" => "GB",
            "legalAddress" => { "addressLines" => ["2 Old Street"], "city" => "London", "country" => "GB" }
          },
          "registration" => { "status" => "RETIRED" }
        }
      },
      {
        "id" => "LEI3",
        "attributes" => { "lei" => "LEI3", "entity" => { "legalName" => { "name" => "" } }, "registration" => {} }
      },
      {
        "id" => "LEI4",
        "attributes" => {
          "lei" => "LEI4",
          "entity" => {
            "legalName" => { "name" => "Bultstee Beheer B.V." }, "status" => "ACTIVE", "jurisdiction" => "NL"
          },
          "registration" => { "status" => "ISSUED" }
        }
      },
      {
        "id" => "LEI1",
        "attributes" => {
          "lei" => "LEI1",
          "entity" => {
            "legalName" => { "name" => "Acme Robotics Inc" }, "status" => "ACTIVE", "jurisdiction" => "US",
            "registeredAs" => "12345", "creationDate" => "2015-01-01T00:00:00Z",
            "headquartersAddress" => { "addressLines" => ["1 Robot Way"], "city" => "Austin", "region" => "TX", "postalCode" => "78701", "country" => "US" }
          },
          "registration" => { "status" => "ISSUED" }
        }
      }
    ]
  }.freeze

  GITHUB_SEARCH = {
    "total_count" => 2,
    "items" => [
      { "login" => "acme-robotics", "type" => "Organization", "html_url" => "https://github.com/acme-robotics" },
      { "login" => "acme-labs", "type" => "Organization", "html_url" => "https://github.com/acme-labs" }
    ]
  }.freeze

  GITHUB_ORG = {
    "login" => "acme-robotics", "name" => "Acme Robotics", "description" => "Open source robots",
    "blog" => "https://acme.example", "location" => "Austin", "email" => "oss@acme.example",
    "twitter_username" => "acmerobotics", "public_repos" => 12, "followers" => 34, "created_at" => "2015-01-01T00:00:00Z"
  }.freeze

  GITHUB_MEMBERS = [
    { "login" => "janedoe", "html_url" => "https://github.com/janedoe", "avatar_url" => "https://avatars.example/jane.png" },
    { "login" => "johnroe", "html_url" => "https://github.com/johnroe" }
  ].freeze
end

class CompanyServicesTest < Minitest::Test
  include CompanyFixtures

  def test_registry_exposes_company_collectors_under_company_category
    registry = HongLing::Collectors::Registry.build_default
    names = registry.for_category("company").map(&:name)
    assert_equal %w[
      company_linkedin company_github company_wikidata company_google company_gleif
      company_website company_uk_companies_house company_attack_surface company_relations
    ], names
    assert_includes HongLing::Collectors::CATEGORIES, "company"
    assert registry.for_category("company").all? { |collector| collector.inputs.include?(:org) }
    assert_equal %i[org domain], registry.find("company_website").inputs
  end

  def test_linkedin_slug_candidates_and_input_url
    assert_equal ["grab-holdings-inc", "grab"], HongLing::Services::Company.linkedin_slug_candidates("Grab Holdings Inc.")
    assert_equal ["stripe"], HongLing::Services::Company.linkedin_slug_candidates("https://www.linkedin.com/company/stripe/")
    assert_equal ["acme-robotics"], HongLing::Services::Company.linkedin_slug_candidates("Acme Robotics")
    assert_empty HongLing::Services::Company.linkedin_slug_candidates("有限公司")
    assert_empty HongLing::Services::Company.linkedin_slug_candidates("   ")
  end

  def test_parse_linkedin_company_guest_page
    parsed = HongLing::Services::Company.parse_linkedin_company(
      LINKEDIN_HTML, slug: "acme-robotics", url: "https://www.linkedin.com/company/acme-robotics"
    )
    profile = parsed["profile"]
    assert_equal "Acme Robotics", profile["name"]
    assert_equal "Builds public robots.", profile["description"]
    assert_equal "https://acme.example", profile["website"]
    assert_equal 420, profile["employees_count"]
    assert_equal 12_345, profile["followers"]
    assert_equal "Robots for all", profile["slogan"]
    assert_equal "1 Robot Way, Austin, TX, 78701, US", profile["headquarters"]
    assert_equal "Robotics & Automation", profile["industry"]
    assert_equal "201-500 employees", profile["company_size"]
    assert_equal "2015", profile["founded"]

    employees = parsed["employees"]
    assert_equal %w[Jane\ Doe John\ Roe], employees.map { |person| person["name"] }
    assert_equal "https://www.linkedin.com/in/jane-doe", employees.first["profile_url"]
    assert_equal "jane-doe", employees.first["slug"]
    assert_equal "Acme Robotics", employees.first["company"]
  end

  def test_parse_website_and_team_people
    parsed = HongLing::Services::Company.parse_website(HOME_HTML, "https://acme.example/")
    profile = parsed["profile"]
    assert_equal "Acme Robotics", profile["name"]
    assert_equal "Acme builds public robots.", profile["description"]
    assert_equal "https://acme.example", profile["website"]
    assert_equal ["hello@acme.example", "jobs@acme.example"], profile["emails"]
    assert_equal ["+1 512 555 0100"], profile["phones"]
    assert_equal "Austin, TX, US", profile["address"]
    assert_equal 40, profile["employee_count"]
    assert_includes profile["same_as"], "https://x.com/acmerobotics"

    links = parsed["team_links"].map { |entry| entry["url"] }
    assert_equal ["https://acme.example/about", "https://acme.example/team"], links

    people = HongLing::Services::Company.people_from_website(ABOUT_HTML, "https://acme.example/about")
    assert_equal 1, people.length
    assert_equal "Jane Doe", people.first["name"]
    assert_equal "Chief Executive Officer", people.first["job_title"]
    assert_equal "jane@acme.example", people.first["email"]
    assert_equal "Acme Robotics", people.first["company"]
    assert_equal "https://www.linkedin.com/in/jane-doe", people.first["same_as"].first

    team_people = HongLing::Services::Company.people_from_website(TEAM_HTML, "https://acme.example/team")
    assert_equal ["John Roe"], team_people.map { |person| person["name"] }
  end

  def test_parse_wikidata_entity_and_company_like_filter
    facts = HongLing::Services::Company.parse_wikidata_entity(
      WIKIDATA_ENTITY, "Q12345",
      labels: WIKIDATA_LABELS["entities"].transform_values { |value| value["labels"] }
    )
    assert_equal "Acme Robotics", facts["name"]
    assert_equal "https://acme.example", facts["official_website"]
    assert_equal "acme-robotics", facts["linkedin_company_id"]
    assert_equal 420, facts["employees"]
    assert_equal "2015-01", facts["inception"]
    assert_equal ["business"], facts["instance_of"]
    assert_equal ["Austin"], facts["headquarters"]
    assert_equal ["Jane Doe"], facts["founders"]
    assert_equal ["John Roe"], facts["ceos"]
    assert_equal 2, facts["people"].length
    assert_equal ["founder", "chief executive officer"], facts["people"].map { |person| person["role"] }
    assert HongLing::Services::Company.wikidata_company_like?(facts)

    human_facts = HongLing::Services::Company.parse_wikidata_entity(
      WIKIDATA_HUMAN_ENTITY, "Q999", labels: { "Q5" => { "en" => { "value" => "human" } } }
    )
    refute HongLing::Services::Company.wikidata_company_like?(human_facts)
  end
end

class CompanyLinkedInCollectorTest < Minitest::Test
  include CompanyFixtures

  def html_response(body, status: 200, url: "https://example.test/", final_url: nil)
    http_response(status: status, body: body, url: url, final_url: final_url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def test_successful_guest_page_returns_company_and_public_employee_leads
    http = FakeHttp.new do |_m, url, _b|
      if url == "https://www.linkedin.com/company/acme-robotics"
        html_response(LINKEDIN_HTML, url: url)
      else
        html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "Acme Robotics", company.title
    assert_equal "https://www.linkedin.com/company/acme-robotics", company.profile_url
    assert_equal 420, company.evidence["employees_count"]
    assert_equal "Robotics & Automation", company.evidence["industry"]
    assert_equal 200, company.raw_meta["http_status"]
    assert_empty company.dorks

    employees = results.select { |result| result.kind == "employee_lead" }
    assert_equal 2, employees.length
    assert_equal %w[Jane\ Doe John\ Roe], employees.map(&:title)
    assert_equal "https://www.linkedin.com/in/jane-doe", employees.first.profile_url
    assert_equal "linkedin", employees.first.platform
    assert_includes employees.first.evidence["note"], "public profile enrichment was unavailable"
  end

  def test_public_profile_enrichment_and_same_company_recommendations
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when "https://www.linkedin.com/company/acme-robotics" then html_response(LINKEDIN_HTML, url: url)
      when "https://www.linkedin.com/in/jane-doe" then html_response(LINKEDIN_PROFILE_JANE, url: url)
      when "https://www.linkedin.com/in/john-roe" then html_response(LINKEDIN_PROFILE_JOHN, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal 2, company.evidence["public_employee_sample_count"]
    assert_equal 3, company.evidence["public_employee_leads_found"]

    employees = results.select { |result| result.kind == "employee_lead" }
    assert_equal %w[Jane\ Doe John\ Roe Sam\ Lee], employees.map(&:title)
    jane = employees.find { |result| result.title == "Jane Doe" }
    assert_equal true, jane.evidence["profile_verified_affiliation"]
    assert_equal ["Acme Robotics"], jane.evidence["current_companies"]
    assert_equal "Chief Executive Officer", jane.evidence["job_title"]
    assert_equal "Austin, US", jane.evidence["location"]
    assert_equal 2894, jane.evidence["followers"]
    assert_equal "500+", jane.evidence["connections"]
    assert_equal ["University of Texas at Austin"], jane.evidence["education"]
    assert_equal 0.82, jane.confidence

    sam = employees.find { |result| result.title == "Sam Lee" }
    assert_equal "https://www.linkedin.com/in/sam-lee", sam.profile_url
    assert_equal "Acme Robotics", sam.evidence["declared_company"]
    assert_equal "Denver, CO", sam.evidence["location"]
    assert_equal "LinkedIn public profile recommendations", sam.evidence["source"]
    assert_equal 0.68, sam.confidence
    refute_includes requests, "https://www.linkedin.com/in/other-person"
    refute_includes results.map(&:title), "Other Person"
  end

  def test_slug_candidates_fall_back_after_404
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      if url.end_with?("/grab")
        html_response(LINKEDIN_HTML.gsub("Acme Robotics", "Grab"), url: url)
      else
        html_response("<html><title>LinkedIn</title></html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Grab Holdings" }, http: http)
    assert_equal ["https://www.linkedin.com/company/grab-holdings", "https://www.linkedin.com/company/grab"], requests.first(2)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_includes company.title, "Grab"
  end

  def test_authwall_and_999_degrade_to_gated_manual
    auth_http = FakeHttp.new do |_m, url, _b|
      html_response("<html>authwall</html>", status: 200, url: url, final_url: "https://www.linkedin.com/authwall?trk=gf")
    end
    gated = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Acme Robotics" }, http: auth_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "linkedin_authwall", gated.evidence["gate_reason"]
    assert gated.dorks.any? { |dork| dork["url"].include?("linkedin.com/search/results/people/") }

    rate_http = FakeHttp.new { |_m, url, _b| html_response("", status: 999, url: url) }
    gated_rate = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Acme Robotics" }, http: rate_http).first
    assert_equal "GATED_MANUAL", gated_rate.status
    assert_equal "linkedin_rate_limited", gated_rate.evidence["gate_reason"]
  end

  def test_all_slug_candidates_404_becomes_gated_manual_search
    http = FakeHttp.new { |_m, url, _b| html_response("<html>404</html>", status: 404, url: url) }
    results = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "blaalballb" }, http: http)
    assert_equal 1, results.length
    gated = results.first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "linkedin_slug_not_found", gated.evidence["gate_reason"]
    assert_equal ["blaalballb"], gated.evidence["slug_candidates"]
    assert gated.dorks.any? { |dork| dork["url"].include?("linkedin.com/search/results/companies/") }
  end
end

class CompanyGitHubCollectorTest < Minitest::Test
  include CompanyFixtures

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def test_organisation_search_profile_and_public_members
    seen = []
    http = FakeHttp.new do |_m, url, _b|
      seen << url
      case url
      when %r{api\.github\.com/search/users} then json_response(GITHUB_SEARCH, url: url)
      when %r{api\.github\.com/orgs/acme-robotics/public_members} then json_response(GITHUB_MEMBERS, url: url)
      when %r{api\.github\.com/orgs/acme-robotics} then json_response(GITHUB_ORG, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::GitHub.new, { type: :org, value: "Acme Robotics" }, http: http)
    assert_includes seen.first, "search/users?q=Acme+Robotics+type:org"
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "Acme Robotics", company.title
    assert_equal "https://github.com/acme-robotics", company.profile_url
    assert_equal "Open source robots", company.evidence["description"]
    assert_equal ["acme-labs"], company.evidence["other_matches"]

    employees = results.select { |result| result.kind == "employee_lead" }
    assert_equal %w[janedoe johnroe], employees.map(&:title)
    assert_equal "https://github.com/janedoe", employees.first.profile_url
    assert_equal "Acme Robotics", employees.first.evidence["company"]
    assert_equal "acme-robotics", employees.first.evidence["github_org"]
    assert_includes employees.first.evidence["note"], "opt-in"
  end

  def test_rate_limit_becomes_gated_and_empty_search_is_not_found
    rate_http = FakeHttp.new { |_m, url, _b| json_response({ "message" => "API rate limit exceeded" }, status: 403, url: url) }
    gated = result_from(HongLing::Collectors::Company::GitHub.new, { type: :org, value: "Acme Robotics" }, http: rate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "github_rate_limited", gated.evidence["gate_reason"]

    empty_http = FakeHttp.new { |_m, url, _b| json_response({ "total_count" => 0, "items" => [] }, url: url) }
    missing = result_from(HongLing::Collectors::Company::GitHub.new, { type: :org, value: "blaalballb" }, http: empty_http).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "company_info", missing.kind
  end

  def test_blocked_public_members_emits_company_plus_gated_members
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{api\.github\.com/search/users} then json_response(GITHUB_SEARCH, url: url)
      when %r{api\.github\.com/orgs/acme-robotics/public_members} then json_response({ "message" => "API rate limit exceeded" }, status: 403, url: url)
      when %r{api\.github\.com/orgs/acme-robotics} then json_response(GITHUB_ORG, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::GitHub.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    gated = results.find { |result| result.gated? }
    assert_equal "github_rate_limited", gated.evidence["gate_reason"]
    assert_equal 0, results.count { |result| result.kind == "employee_lead" }
  end
end

class CompanyWikidataCollectorTest < Minitest::Test
  include CompanyFixtures

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def test_wikidata_company_entity_and_people_leads
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /action=wbsearchentities/ then json_response(WIKIDATA_SEARCH, url: url)
      when /action=wbgetentities&ids=Q12345/ then json_response(WIKIDATA_ENTITY, url: url)
      when /action=wbgetentities&ids=Q4830453/ then json_response(WIKIDATA_LABELS, url: url)
      when %r{query\.wikidata\.org/sparql} then json_response(WIKIDATA_SPARQL, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Wikidata.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "Acme Robotics", company.title
    assert_equal "https://www.wikidata.org/wiki/Q12345", company.profile_url
    assert_equal 420, company.evidence["employees"]
    assert_equal "acme-robotics", company.evidence["linkedin_company_id"]

    people = results.select { |result| result.kind == "employee_lead" }
    assert_equal ["Jane Doe", "John Roe", "Niels Provos", "Susan Fowler"], people.map(&:title)
    assert_equal ["founder", "chief executive officer", "software engineer", "employee / former employee (Wikidata employer statement)"],
                 people.map { |result| result.evidence["role"] }
    assert_equal "https://www.wikidata.org/wiki/Q200", people.first.profile_url
    niels = people.find { |result| result.title == "Niels Provos" }
    assert_equal "Wikidata SPARQL employer statement (P108)", niels.evidence["source"]
    assert_equal "https://www.wikidata.org/wiki/Q7031568", niels.profile_url
  end

  def test_wikidata_human_match_is_not_reported_as_company
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /action=wbsearchentities/ then json_response({ "search" => [{ "id" => "Q999" }] }, url: url)
      when /action=wbgetentities&ids=Q999/ then json_response(WIKIDATA_HUMAN_ENTITY, url: url)
      when /action=wbgetentities&ids=Q5/ then json_response({ "entities" => { "Q5" => { "labels" => { "en" => { "value" => "human" } } } } }, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Wikidata.new, { type: :org, value: "Acme Person" }, http: http)
    assert_equal 1, results.length
    assert_equal "NOT_FOUND", results.first.status
    assert_includes results.first.evidence["note"], "not an organisation"
  end

  def test_wikidata_unresolved_labels_do_not_emit_qid_names
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /action=wbsearchentities/ then json_response(WIKIDATA_SEARCH, url: url)
      when /action=wbgetentities&ids=Q12345/ then json_response(WIKIDATA_ENTITY, url: url)
      when /action=wbgetentities&ids=Q4830453/ then json_response({ "entities" => {} }, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Wikidata.new, { type: :org, value: "Acme Robotics" }, http: http)
    assert results.any? { |result| result.kind == "company_info" && result.found? }
    assert_empty results.select { |result| result.kind == "employee_lead" }
  end

  def test_wikidata_gate_and_empty_search
    http = FakeHttp.new do |_m, url, _b|
      if url.include?("action=wbsearchentities")
        json_response({ "search" => [] }, url: url)
      else
        json_response({}, status: 429, url: url)
      end
    end
    missing = result_from(HongLing::Collectors::Company::Wikidata.new, { type: :org, value: "blaalballb" }, http: http).first
    assert_equal "NOT_FOUND", missing.status

    gated_http = FakeHttp.new { |_m, url, _b| json_response({}, status: 429, url: url) }
    gated = result_from(HongLing::Collectors::Company::Wikidata.new, { type: :org, value: "Acme Robotics" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "rate_limited", gated.evidence["gate_reason"]
  end
end

class CompanyGleifCollectorTest < Minitest::Test
  include CompanyFixtures

  def test_gleif_records_are_sorted_active_first_and_evidence_is_clean
    http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "filter%5Bfulltext%5D=Acme+Robotics"
      http_response(status: 200, body: JSON.generate(GLEIF_RECORDS), url: url, headers: { "content-type" => "application/json" })
    end
    results = result_from(HongLing::Collectors::Company::Gleif.new, { type: :org, value: "Acme Robotics" }, http: http)
    assert_equal 2, results.length
    assert_equal ["Acme Robotics Inc · US", "Acme Robotics Ltd · GB"], results.map(&:title)
    assert_equal [0.85, 0.65], results.map(&:confidence)
    assert_equal "LEI1", results.first.evidence["lei"]
    assert_equal "1 Robot Way, Austin, TX, 78701, US", results.first.evidence["address"]
    refute results.first.evidence.key?("active")
    assert_equal "https://search.gleif.org/#/record/LEI1", results.first.profile_url
  end

  def test_gleif_non_latin_query_keeps_api_results
    http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, body: JSON.generate(GLEIF_RECORDS), url: url, headers: { "content-type" => "application/json" })
    end
    results = result_from(HongLing::Collectors::Company::Gleif.new, { type: :org, value: "腾讯" }, http: http)
    assert_equal 3, results.length
    assert results.all? { |result| result.status == "FOUND" }
  end

  def test_gleif_empty_and_gated
    empty_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, body: JSON.generate({ "data" => [] }), url: url, headers: { "content-type" => "application/json" })
    end
    missing = result_from(HongLing::Collectors::Company::Gleif.new, { type: :org, value: "blaalballb" }, http: empty_http).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "company_record", missing.kind

    gated_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 429, body: "slow down", url: url, headers: { "content-type" => "application/json" })
    end
    gated = result_from(HongLing::Collectors::Company::Gleif.new, { type: :org, value: "Acme Robotics" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "rate_limited", gated.evidence["gate_reason"]
  end
end

class CompanyWebsiteCollectorTest < Minitest::Test
  include CompanyFixtures

  def html_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def test_direct_company_domain_parses_website_and_team_pages
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when %r{\Ahttps://acme\.example/about\z} then html_response(ABOUT_HTML, url: url)
      when %r{\Ahttps://acme\.example/team\z} then html_response(TEAM_HTML, url: url)
      when %r{\Ahttps://acme\.example/?\z} then html_response(HOME_HTML, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :org, value: "acme.example" }, http: http)
    assert_equal 3, requests.length
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "Acme Robotics", company.title
    assert_equal "https://acme.example", company.profile_url
    assert_equal 40, company.evidence["employee_count"]
    assert_equal 2, company.evidence["team_pages"].length
    assert_equal 2, company.evidence["people_found"]

    people = results.select { |result| result.kind == "employee_lead" }
    assert_equal %w[Jane\ Doe John\ Roe], people.map(&:title)
    assert_equal "Chief Executive Officer", people.first.evidence["job_title"]
    assert_equal "https://acme.example/people/jane", people.first.profile_url
    assert_equal "Acme Robotics", people.first.evidence["company"]
  end

  def test_org_name_resolves_official_website_via_wikidata
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /action=wbsearchentities/ then json_response(WIKIDATA_SEARCH, url: url)
      when /action=wbgetentities&ids=Q12345/ then json_response(WIKIDATA_ENTITY, url: url)
      when %r{\Ahttps://acme\.example/about\z} then html_response(ABOUT_HTML, url: url)
      when %r{\Ahttps://acme\.example/team\z} then html_response(TEAM_HTML, url: url)
      when %r{\Ahttps://acme\.example/?\z} then html_response(HOME_HTML, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "https://acme.example", company.profile_url
    assert_equal 2, results.count { |result| result.kind == "employee_lead" }
  end

  def test_unknown_website_is_gated_manual_after_candidate_domains_fail
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      if url.include?("wikidata.org")
        json_response({ "search" => [] }, url: url)
      else
        http_response(status: 404, body: "", url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :org, value: "blaalballb" }, http: http)
    assert_equal 1, results.length
    gated = results.first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "official_website_unknown", gated.evidence["gate_reason"]
    assert gated.dorks.any? { |dork| dork["url"].include?("official+website") }
    assert requests.any? { |url| url.include?("wikidata.org") }
    assert_includes requests, "https://blaalballb.com/"
  end

  def test_gated_homepage_becomes_gated_manual
    http = FakeHttp.new do |_m, url, _b|
      html_response("<html><title>Just a moment...</title></html>", status: 403, url: url)
    end
    gated = result_from(HongLing::Collectors::Company::Website.new, { type: :domain, value: "acme.example" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "forbidden_or_bot_challenge", gated.evidence["gate_reason"]
  end
end

class CompanyWebsiteTeamExtractionTest < Minitest::Test
  def html_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def test_html_team_cards_extract_people_without_json_ld
    home = <<~HTML
      <html><head><title>Teamly</title>
      <script type="application/ld+json">{"@type":"Organization","name":"Teamly","url":"https://teamly.example"}</script>
      </head><body><a href="/about">About us</a></body></html>
    HTML
    about = <<~HTML
      <html><head><title>Our Team | Teamly</title></head><body>
      <section class="team-grid">
        <div class="team-member card"><h3>Jane Doe</h3><p>Chief Executive Officer</p><a href="mailto:jane@teamly.example">Email</a></div>
        <div class="team-member card"><h3>John Roe</h3><p>Head of Engineering</p><a href="https://www.linkedin.com/in/john-roe">LinkedIn</a></div>
      </section>
      <footer><h3>Privacy Policy</h3><p>Contact</p></footer>
      </body></html>
    HTML
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://teamly\.example/about\z} then html_response(about, url: url)
      when %r{\Ahttps://teamly\.example/?\z} then html_response(home, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :domain, value: "teamly.example" }, http: http)
    people = results.select { |result| result.kind == "employee_lead" }
    assert_equal %w[Jane\ Doe John\ Roe], people.map(&:title)
    jane = people.first
    assert_equal "Chief Executive Officer", jane.evidence["job_title"]
    assert_equal "jane@teamly.example", jane.evidence["email"]
    assert_equal "html_team_card", jane.evidence["extraction"]
    john = people.last
    assert_equal "Head of Engineering", john.evidence["job_title"]
    assert_equal "https://www.linkedin.com/in/john-roe", john.profile_url
    refute_includes people.map(&:title), "Privacy Policy"
  end

  def test_sitemap_and_embedded_next_data_people
    home = <<~HTML
      <html><head><title>Nextly</title>
      <script type="application/ld+json">{"@type":"Organization","name":"Nextly","url":"https://nextly.example"}</script>
      </head><body><p>Welcome</p></body></html>
    HTML
    sitemap = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <urlset><url><loc>https://nextly.example/</loc></url><url><loc>https://nextly.example/leadership</loc></url><url><loc>https://nextly.example/privacy</loc></url></urlset>
    XML
    leadership = <<~HTML
      <html><head><title>Leadership | Nextly</title></head><body>
      <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"leadership":{"members":[{"name":"Sam Lee","title":"VP Engineering","email":"sam@nextly.example"}]}}}}</script>
      </body></html>
    HTML
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when %r{\Ahttps://nextly\.example/sitemap\.xml\z} then http_response(status: 200, body: sitemap, url: url, headers: { "content-type" => "application/xml" })
      when %r{\Ahttps://nextly\.example/leadership\z} then html_response(leadership, url: url)
      when %r{\Ahttps://nextly\.example/?\z} then html_response(home, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :domain, value: "nextly.example" }, http: http)
    assert_includes requests, "https://nextly.example/sitemap.xml"
    person = results.find { |result| result.kind == "employee_lead" }
    assert_equal "Sam Lee", person.title
    assert_equal "VP Engineering", person.evidence["job_title"]
    assert_equal "embedded_json", person.evidence["extraction"]
    assert_equal "sam@nextly.example", person.evidence["email"]
    assert_includes requests, "https://nextly.example/leadership"
  end

  def test_common_team_path_probe_when_no_links_or_sitemap
    home = <<~HTML
      <html><head><title>Probe Co</title></head><body><p>Hello</p></body></html>
    HTML
    about = <<~HTML
      <html><head><title>About Probe Co</title></head><body>
      <div class="team-member"><h3>Alex Kim</h3><p>Founder</p></div>
      </body></html>
    HTML
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when %r{\Ahttps://probe\.example/about\z} then html_response(about, url: url)
      when %r{\Ahttps://probe\.example/?\z} then html_response(home, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :domain, value: "probe.example" }, http: http)
    assert_includes requests, "https://probe.example/sitemap.xml"
    assert_includes requests, "https://probe.example/about"
    person = results.find { |result| result.kind == "employee_lead" }
    assert_equal "Alex Kim", person.title
    assert_equal "Founder", person.evidence["job_title"]
    assert_equal 0, requests.count { |url| url.match?(%r{\Ahttps://probe\.example/(?:about-us|team|our-team|leadership|people)\z}) }
    assert_equal 3, requests.length
  end
end

class CompanyUkCompaniesHouseCollectorTest < Minitest::Test
  include CompanyFixtures

  def html_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def test_company_search_and_public_officers
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      if url.include?("/search/companies?q=")
        html_response(CH_SEARCH_HTML, url: url)
      elsif url.end_with?("/officers")
        html_response(CH_OFFICERS_HTML, url: url)
      else
        html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::UkCompaniesHouse.new, { type: :org, value: "Stripe" }, http: http)
    companies = results.select { |result| result.kind == "company_record" }
    assert_equal ["STRIPE LTD", "STRIPE LIMITED"], companies.map(&:title)
    assert_equal "09733676", companies.first.evidence["company_number"]
    assert_equal "30 September 2015", companies.first.evidence["incorporated_on"]
    assert_equal "9th Floor, 107 Cheapside, London, EC2V 6DN", companies.first.evidence["address"]
    assert_equal "companies_house", companies.first.platform

    officers = results.select { |result| result.kind == "employee_lead" }
    assert_equal 4, officers.length
    assert_equal %w[COZENS,\ David DOE,\ Jane COZENS,\ David DOE,\ Jane], officers.map(&:title)
    david = officers.first
    assert_equal "Director", david.evidence["role"]
    assert_equal "14 August 2015", david.evidence["appointed_on"]
    assert_equal "British", david.evidence["nationality"]
    assert_equal "United Kingdom", david.evidence["residence"]
    assert_equal "https://find-and-update.company-information.service.gov.uk/officers/gYmNE5/appointments", david.profile_url
    assert_equal 3, requests.length
    refute_includes results.map(&:title), "OTHER CORP"
  end

  def test_non_matching_name_and_search_gate
    no_match_http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "/search/companies?q=blaalballb"
      html_response(CH_SEARCH_HTML, url: url)
    end
    missing = result_from(HongLing::Collectors::Company::UkCompaniesHouse.new, { type: :org, value: "blaalballb" }, http: no_match_http)
    assert_equal 1, missing.length
    assert_equal "NOT_FOUND", missing.first.status
    assert_equal "company_record", missing.first.kind

    gated_http = FakeHttp.new { |_m, url, _b| html_response("slow down", status: 429, url: url) }
    gated = result_from(HongLing::Collectors::Company::UkCompaniesHouse.new, { type: :org, value: "Stripe" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "rate_limited", gated.evidence["gate_reason"]
    assert gated.dorks.any? { |dork| dork["url"].include?("search/companies?q=Stripe") }
  end

  def test_officers_gate_keeps_company_record_and_emits_manual_review
    http = FakeHttp.new do |_m, url, _b|
      if url.include?("/search/companies?q=")
        html_response(CH_SEARCH_HTML, url: url)
      elsif url.end_with?("/officers")
        html_response("<html><title>Just a moment...</title></html>", status: 403, url: url)
      else
        html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::UkCompaniesHouse.new, { type: :org, value: "Stripe" }, http: http)
    assert_equal 2, results.count { |result| result.kind == "company_record" && result.found? }
    gated = results.select(&:gated?)
    assert_equal 2, gated.length
    assert gated.all? { |result| result.evidence["gate_reason"] == "forbidden_or_bot_challenge" }
    assert_empty results.select { |result| result.kind == "employee_lead" }
  end
end

class CompanyEngineIntegrationTest < Minitest::Test
  include CompanyFixtures

  def fast_network
    {
      "concurrency" => 4, "per_host_rps" => 1000, "retries" => 0, "timeout" => 2, "open_timeout" => 1,
      "backoff_base" => 0.001, "backoff_max" => 0.002, "cache_ttl" => 3600
    }
  end

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def test_org_seed_runs_company_category_and_builds_org_employee_graph
    with_tmpdir do |dir|
      config = build_config(dir, data: { "network" => fast_network, "scope" => { "excluded_saas_domains" => [] } })
      http = FakeHttp.new do |_m, url, _b|
        case url
        when %r{\Ahttps://www\.linkedin\.com/company/acme-robotics\z}
          http_response(status: 200, body: LINKEDIN_HTML, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
        when %r{wikidata\.org}
          json_response({ "search" => [] }, url: url)
        when %r{api\.github\.com/search/users}
          json_response({ "total_count" => 0, "items" => [] }, url: url)
        when %r{api\.gleif\.org}
          json_response({ "data" => [] }, url: url)
        else
          http_response(status: 404, url: url)
        end
      end
      with_workspace(config) do |ws|
        engine = HongLing::Pipeline::Engine.new(config: config, workspace: ws, http_client: http, env: {}, locale: "en")
        outcome = engine.run(seed: HongLing::Models::Seed.new(org: "Acme Robotics"), categories: ["company"],
                             cn_social: false, global_social: false)
        assert_equal "completed", outcome.run.status
        assert_equal ["company"], outcome.run.categories
        company = outcome.results.find { |result| result.kind == "company_info" && result.found? }
        assert_equal "Acme Robotics", company.title
        employees = outcome.results.select { |result| result.kind == "employee_lead" && result.found? }
        assert_equal 2, employees.length
        assert outcome.results.none?(&:error?)
        assert outcome.results.any? { |result| result.gated? && result.evidence["gate_reason"] == "official_website_unknown" }

        org_id = "org:acme robotics"
        org_node = outcome.graph.nodes[org_id]
        refute_nil org_node
        assert_equal "https://acme.example", org_node.attributes["company_website"]
        assert outcome.graph.nodes.values.any? { |node| node.type == "Domain" && node.label.include?("acme.example") }
        edge = outcome.graph.edges.values.find { |item| item.type == "RELATED_TO" && item.label == "public_employee_lead" }
        refute_nil edge
        assert_equal org_id, edge.dst
        assert_includes edge.evidence["company"], "Acme Robotics"
      end
    end
  end
end

class CompanyGoogleCollectorTest < Minitest::Test
  include CompanyFixtures

  def html_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" })
  end

  def rss_response(body, status: 200, url: "https://news.google.com/rss/search")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "application/rss+xml; charset=utf-8" })
  end

  def test_google_web_results_and_news_rss_are_parsed_automatically
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://www\.google\.com/search} then html_response(GOOGLE_SEARCH_HTML, url: url)
      when %r{\Ahttps://news\.google\.com/rss/search} then rss_response(GOOGLE_NEWS_RSS, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Google.new, { type: :org, value: "Acme Robotics" }, http: http)
    employees = results.select { |result| result.kind == "employee_lead" }
    assert_equal %w[Jane\ Doe John\ Roe], employees.map(&:title)
    assert_equal "https://www.linkedin.com/in/jane-doe", employees.first.profile_url
    assert_equal "Google public search result", employees.first.evidence["source"]
    assert_equal 0.65, employees.first.confidence

    web = results.find { |result| result.kind == "web_result" }
    assert_equal "About Acme Robotics", web.title
    assert_equal "https://acme.example/about", web.profile_url

    news = results.select { |result| result.kind == "media_mention" }
    assert_equal 2, news.length
    assert_equal "Acme Robotics names Jane Doe as CEO - Example News", news.first.title
    assert_equal "Example News", news.first.evidence["source_name"]
    assert_equal "Mon, 21 Dec 2026 08:00:00 GMT", news.first.evidence["published_at"]
    assert_equal "https://news.example/acme-jane", news.first.profile_url
  end

  def test_google_web_js_shell_falls_back_to_news_rss_without_gating
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://www\.google\.com/search} then html_response(GOOGLE_BLOCKED_HTML, url: url)
      when %r{\Ahttps://news\.google\.com/rss/search} then rss_response(GOOGLE_NEWS_RSS, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::Google.new, { type: :org, value: "Acme Robotics" }, http: http)
    assert_equal 2, results.length
    assert results.all? { |result| result.kind == "media_mention" && result.found? }
  end

  def test_google_gated_when_both_web_and_news_are_blocked_and_not_found_when_empty
    gated_http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://www\.google\.com/search} then html_response(GOOGLE_BLOCKED_HTML, url: url)
      when %r{\Ahttps://news\.google\.com/rss/search} then rss_response("slow down", status: 429, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    gated = result_from(HongLing::Collectors::Company::Google.new, { type: :org, value: "blaalballb" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "google_news_unavailable", gated.evidence["gate_reason"]
    assert gated.dorks.any? { |dork| dork["url"].include?("site%3Alinkedin.com%2Fin") }

    empty_http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://www\.google\.com/search} then html_response(GOOGLE_BLOCKED_HTML, url: url)
      when %r{\Ahttps://news\.google\.com/rss/search} then rss_response(GOOGLE_EMPTY_NEWS_RSS, url: url)
      else html_response("<html>404</html>", status: 404, url: url)
      end
    end
    missing = result_from(HongLing::Collectors::Company::Google.new, { type: :org, value: "blaalballb" }, http: empty_http).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "media_mention", missing.kind
  end
end

class CompanyAttackSurfaceCollectorTest < Minitest::Test
  include CompanyFixtures

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def text_response(body, status: 200, url: "https://api.hackertarget.com/hostsearch/")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/plain" })
  end

  def test_keyless_asset_discovery_summary_internetdb_and_urlscan
    requests = []
    http = FakeHttp.new do |_m, url, _b|
      requests << url
      case url
      when %r{\Ahttps://api\.hackertarget\.com/hostsearch/} then text_response(HACKERTARGET_CSV, url: url)
      when %r{\Ahttps://crt\.sh/} then json_response(CRTSH_JSON, url: url)
      when %r{\Ahttps://urlscan\.io/api/v1/search/} then json_response(URLSCAN_JSON, url: url)
      when %r{\Ahttps://internetdb\.shodan\.io/93\.184\.216\.34\z} then json_response(INTERNETDB_JSON, url: url)
      when %r{\Ahttps://internetdb\.shodan\.io/} then http_response(status: 404, body: "{}", url: url, headers: { "content-type" => "application/json" })
      else http_response(status: 404, body: "", url: url)
      end
    end
    dns = FakeDns.new(
      ["blog.acme.example", :a] => ["93.184.216.35"],
      ["cdn.acme.example", :a] => ["8.8.4.4"]
    )
    results = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :domain, value: "acme.example" }, http: http, dns: dns)
    summary = results.find { |result| result.kind == "attack_surface" }
    assert_equal "FOUND", summary.status
    assert_equal "company_assets", summary.platform
    assert_includes summary.title, "acme.example"
    %w[www.acme.example api.acme.example blog.acme.example cdn.acme.example].each do |host|
      assert_includes summary.evidence["subdomains"], host
    end
    %w[93.184.216.34 8.8.8.8 93.184.216.35 8.8.4.4].each do |ip|
      assert_includes summary.evidence["ips"], ip
    end
    refute_includes summary.evidence["ips"], "1.1.1.1"
    assert_equal [80, 443], summary.evidence["ports"]
    assert_equal ["cpe:/a:nginx:nginx"], summary.evidence["cpes"]
    assert_equal ["CVE-2024-0001"], summary.evidence["vulns"]
    assert_equal "FOUND", summary.evidence["source_status"]["shodan_internetdb"]
    assert_equal "FOUND", summary.evidence["source_status"]["urlscan"]
    assert_equal "FOUND", summary.evidence["source_status"]["hackertarget_hostsearch"]
    assert_equal "FOUND", summary.evidence["source_status"]["crt_sh"]

    exposure = results.find { |result| result.kind == "host_exposure" }
    assert_equal "FOUND", exposure.status
    assert_equal "shodan_internetdb", exposure.platform
    assert_includes exposure.title, "93.184.216.34"
    assert_includes exposure.title, "80,443"
    assert_equal [80, 443], exposure.evidence["ports"]
    assert_equal ["CVE-2024-0001"], exposure.evidence["vulns"]
    assert_equal "https://www.shodan.io/host/93.184.216.34", exposure.profile_url

    web = results.find { |result| result.kind == "web_asset" }
    assert_equal "Acme login", web.title
    assert_equal "urlscan", web.platform
    assert_equal "https://urlscan.io/result/scan-uuid-1/", web.profile_url
    assert_equal "AS15133", web.evidence["asn"]
    assert_equal 1, results.count { |result| result.kind == "web_asset" }
    assert requests.any? { |url| url.include?("internetdb.shodan.io") }
  end

  def test_internetdb_record_without_ports_or_hostnames_does_not_crash
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://api\.hackertarget\.com/hostsearch/} then text_response(HACKERTARGET_CSV, url: url)
      when %r{\Ahttps://crt\.sh/} then json_response(CRTSH_JSON, url: url)
      when %r{\Ahttps://urlscan\.io/api/v1/search/} then json_response({ "results" => [] }, url: url)
      when %r{\Ahttps://internetdb\.shodan\.io/93\.184\.216\.34\z} then json_response({}, url: url)
      when %r{\Ahttps://internetdb\.shodan\.io/} then http_response(status: 404, body: "{}", url: url, headers: { "content-type" => "application/json" })
      else http_response(status: 404, body: "", url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :domain, value: "acme.example" }, http: http, dns: FakeDns.new)
    exposure = results.find { |result| result.kind == "host_exposure" }
    refute_nil exposure
    assert_equal "FOUND", exposure.status
    assert_equal "93.184.216.34", exposure.title
    assert results.none? { |result| result.status == "ERROR" }
  end

  def test_org_name_resolves_domain_via_wikidata
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /action=wbsearchentities/ then json_response(WIKIDATA_SEARCH, url: url)
      when /action=wbgetentities&ids=Q12345/ then json_response(WIKIDATA_ENTITY, url: url)
      when %r{\Ahttps://api\.hackertarget\.com/hostsearch/} then text_response("www.acme.example,93.184.216.34\n", url: url)
      when %r{\Ahttps://crt\.sh/} then json_response([], url: url)
      when %r{\Ahttps://urlscan\.io/api/v1/search/} then json_response({ "results" => [] }, url: url)
      when %r{\Ahttps://internetdb\.shodan\.io/} then http_response(status: 404, body: "{}", url: url, headers: { "content-type" => "application/json" })
      else http_response(status: 404, body: "", url: url)
      end
    end
    results = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :org, value: "Acme Robotics" }, http: http, dns: FakeDns.new)
    summary = results.find { |result| result.kind == "attack_surface" }
    assert_equal "FOUND", summary.status
    assert_equal "acme.example", summary.evidence["domain"]
    assert_includes summary.evidence["subdomains"], "www.acme.example"
  end

  def test_unknown_website_and_gated_or_empty_sources
    unknown_http = FakeHttp.new do |_m, url, _b|
      if url.include?("wikidata.org")
        json_response({ "search" => [] }, url: url)
      else
        http_response(status: 404, body: "", url: url)
      end
    end
    unknown = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :org, value: "blaalballb" }, http: unknown_http, dns: FakeDns.new).first
    assert_equal "GATED_MANUAL", unknown.status
    assert_equal "official_website_unknown", unknown.evidence["gate_reason"]
    assert unknown.dorks.any? { |dork| dork["url"].include?("urlscan.io/search") }

    gated_http = FakeHttp.new { |_m, url, _b| http_response(status: 429, body: "slow down", url: url) }
    gated = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :domain, value: "acme.example" }, http: gated_http, dns: FakeDns.new).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "asset_sources_unavailable", gated.evidence["gate_reason"]
    assert_equal "GATED", gated.evidence["source_status"]["urlscan"]

    empty_http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://api\.hackertarget\.com/hostsearch/} then text_response("no results", url: url)
      when %r{\Ahttps://crt\.sh/} then json_response([], url: url)
      when %r{\Ahttps://urlscan\.io/api/v1/search/} then json_response({ "results" => [] }, url: url)
      else http_response(status: 404, body: "{}", url: url, headers: { "content-type" => "application/json" })
      end
    end
    missing = result_from(HongLing::Collectors::Company::AttackSurface.new, { type: :domain, value: "acme.example" }, http: empty_http, dns: FakeDns.new).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "attack_surface", missing.kind
  end
end

class CompanyCliTest < Minitest::Test
  def env_for(dir)
    {
      "HONGLING_CONFIG" => File.join(dir, "config.yaml"),
      "HONGLING_DATA_DIR" => File.join(dir, "data"),
      "HONGLING_LANG" => "en"
    }
  end

  # --company 是 --org 的别名：离线模式下不发起任何网络请求，只验证种子与分类被正确接受并分派到 company 收集器。
  def test_cli_company_alias_maps_to_org_seed_offline
    with_tmpdir do |dir|
      status, out, err = capture_cli(
        ["--lang", "en", "--no-color", "scan", "--company", "blaalballb", "--categories", "company",
         "--offline", "--output", "none"],
        env: env_for(dir)
      )
      assert_equal 0, status, err
      assert_includes out, "org=blaalballb"
      assert_includes out, "company"
      refute_match(/FOUND \([1-9]/, out)
    end
  end
end
