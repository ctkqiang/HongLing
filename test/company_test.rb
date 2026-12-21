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
      assert_equal "https://www.linkedin.com/company/acme-robotics", url
      html_response(LINKEDIN_HTML, url: url)
    end
    results = result_from(HongLing::Collectors::Company::LinkedIn.new, { type: :org, value: "Acme Robotics" }, http: http)
    company = results.find { |result| result.kind == "company_info" }
    assert_equal "FOUND", company.status
    assert_equal "Acme Robotics", company.title
    assert_equal "https://www.linkedin.com/company/acme-robotics", company.profile_url
    assert_equal 420, company.evidence["employees_count"]
    assert_equal "Robotics & Automation", company.evidence["industry"]
    assert_equal 200, company.raw_meta["http_status"]
    assert company.dorks.any? { |dork| dork["url"].include?("site%3Alinkedin.com%2Fin") }

    employees = results.select { |result| result.kind == "employee_lead" }
    assert_equal 2, employees.length
    assert_equal %w[Jane\ Doe John\ Roe], employees.map(&:title)
    assert_equal "https://www.linkedin.com/in/jane-doe", employees.first.profile_url
    assert_equal "linkedin", employees.first.platform
    assert_includes employees.first.evidence["note"], "not a complete employee roster"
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
    assert_equal ["https://www.linkedin.com/company/grab-holdings", "https://www.linkedin.com/company/grab"], requests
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
    assert_equal %w[Jane\ Doe John\ Roe], people.map(&:title)
    assert_equal %w[founder chief\ executive\ officer], people.map { |result| result.evidence["role"] }
    assert_equal "https://www.wikidata.org/wiki/Q200", people.first.profile_url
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

  def test_unknown_website_is_gated_manual_without_guessing
    http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "wikidata.org"
      json_response({ "search" => [] }, url: url)
    end
    results = result_from(HongLing::Collectors::Company::Website.new, { type: :org, value: "blaalballb" }, http: http)
    assert_equal 1, results.length
    gated = results.first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "official_website_unknown", gated.evidence["gate_reason"]
    assert gated.dorks.any? { |dork| dork["url"].include?("official+website") }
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

class CompanyPeopleSearchCollectorTest < Minitest::Test
  def test_emits_manual_dorks_only_without_network
    http = FakeHttp.new { |_m, _url, _b| raise "people search must not access the network" }
    result = result_from(HongLing::Collectors::Company::PeopleSearch.new, { type: :org, value: "blaalballb" }, http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "manual_public_source_search", result.evidence["gate_reason"]
    assert_equal false, result.raw_meta["probe_performed"]
    assert_empty http.requests
    urls = result.dorks.map { |dork| dork["url"] }
    assert urls.any? { |url| url.include?("site%3Alinkedin.com%2Fin") || url.include?("site:linkedin.com/in") }
    assert urls.any? { |url| url.include?("linkedin.com/search/results/people/") }
    assert urls.any? { |url| url.include?("linkedin.com/search/results/companies/") }
    assert urls.any? { |url| url.include?("github.com/search") }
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
        assert outcome.results.any? { |result| result.gated? && result.evidence["gate_reason"] == "manual_public_source_search" }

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
