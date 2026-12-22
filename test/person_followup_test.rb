# frozen_string_literal: true

require "test_helper"

class PersonFollowupServiceTest < Minitest::Test
  def test_name_matching_and_search_links
    service = HongLing::Services::PersonFollowup
    assert service.same_name?("Eason Chong", "Eason-Chong")
    assert service.same_name?("王小明", "王小明")
    refute service.same_name?("Eason Chong", "Eason C")
    assert service.name_mentioned?("Eason Chong", "Eason Chong appointed Chief Operating Officer")
    assert service.name_mentioned?("Eason Chong", "Eason and Chong discussed markets")
    refute service.name_mentioned?("Eason Chong", "Unrelated news about another executive")

    links = service.search_links(name: "Eason Chong", company: "GrandPine Capital", title: "Chief Operating Officer")
    assert_equal %w[google bing baidu sogou linkedin_people github_users google_news], links.map { |entry| entry["engine"] }
    assert_equal "https://www.google.com/search?q=%22Eason+Chong%22+%22GrandPine+Capital%22", links.first["url"]
    assert links.any? { |entry| entry["url"].start_with?("https://www.linkedin.com/search/results/people/?keywords=") }
    assert links.any? { |entry| entry["url"].start_with?("https://github.com/search?q=") }
    assert links.any? { |entry| entry["url"].include?("news.google.com/rss/search") }
    assert_empty service.search_links(name: "  ")
  end
end

class PersonFollowupTeamFilterTest < Minitest::Test
  def test_team_extraction_ignores_awards_or_organization_headings
    html = <<~HTML
      <html><head><title>Our Team</title></head><body>
      <h2>Asean Business Awards</h2><p>Winner 2025</p>
      <h2>What's New</h2><p>Chief Operating Officer</p>
      <h2>Eason Chong</h2><p>Chief Operating Officer</p>
      </body></html>
    HTML
    people = HongLing::Services::Company.people_from_website(html, "https://acme.example/team-profile/")
    assert_equal ["Eason Chong"], people.map { |person| person["name"] }
  end
end

class PersonFollowupCollectorTest < Minitest::Test
  def setup
    @collector = HongLing::Collectors::Company::PersonFollowup.new
  end

  def json_response(body, url:)
    http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(body))
  end

  def context(overrides = {})
    {
      "name" => "Eason Chong", "company" => "GrandPine Capital", "job_title" => "Chief Operating Officer",
      "lead_url" => "https://grandpine.example/team-profile/",
      "source_lead_url" => "https://grandpine.example/team-profile/",
      "lead_platform" => "company_website", "lead_source" => "official_website",
      "lead_evidence" => { "source_page" => "https://grandpine.example/team-profile/", "extraction" => "html_team_card" }
    }.merge(overrides)
  end

  def test_github_exact_name_profile_and_news_mentions
    rss = <<~XML
      <rss version="2.0"><channel>
        <item><title>Eason Chong named COO at GrandPine Capital</title><link>https://news.example/eason</link>
          <description>Eason Chong joins GrandPine Capital as Chief Operating Officer.</description>
          <pubDate>Mon, 21 Dec 2026 08:00:00 GMT</pubDate><source>Example News</source></item>
        <item><title>Unrelated company expands overseas</title><link>https://news.example/other</link>
          <description>No matching person here.</description></item>
      </channel></rss>
    XML
    requests = []
    http = FakeHttp.new do |_method, url, _body|
      requests << url
      case url
      when %r{api\.github\.com/search/users\?q=Eason\+Chong}
        json_response({ "items" => [{ "login" => "Eason-Chong" }, { "login" => "other" }] }, url: url)
      when %r{api\.github\.com/users/Eason-Chong\z}
        json_response({
          login: "Eason-Chong", name: "Eason Chong", company: "GrandPine Capital", blog: "https://eason.example",
          bio: "Operator", location: "Kuala Lumpur", public_repos: 3, followers: 12,
          created_at: "2025-01-01T00:00:00Z", html_url: "https://github.com/Eason-Chong"
        }, url: url)
      when %r{api\.github\.com/users/other\z}
        json_response({ login: "other", name: "Other Person", html_url: "https://github.com/other" }, url: url)
      when %r{news\.google\.com/rss/search}
        http_response(status: 200, url: url, headers: { "content-type" => "application/rss+xml" }, body: rss)
      else
        http_response(status: 404, url: url)
      end
    end

    results = result_from(@collector, { type: :org, value: "GrandPine Capital", context: context }, http: http)
    profiles = results.select { |result| result.kind == "person_profile" }
    assert_equal 1, profiles.length
    profile = profiles.first
    assert_equal "FOUND", profile.status
    assert_equal "Eason Chong", profile.title
    assert_equal "https://github.com/Eason-Chong", profile.profile_url
    assert_equal "github", profile.platform
    assert_equal "GrandPine Capital", profile.evidence["company"]
    assert_equal "Chief Operating Officer", profile.evidence["job_title"]
    assert_equal "https://grandpine.example/team-profile/", profile.evidence["source_lead_url"]
    assert_equal "Eason-Chong", profile.evidence["github_login"]
    assert_equal 0.84, profile.confidence

    mentions = results.select { |result| result.kind == "person_media_mention" }
    assert_equal 1, mentions.length
    mention = mentions.first
    assert_equal "Eason Chong named COO at GrandPine Capital", mention.title
    assert_equal "https://news.example/eason", mention.profile_url
    assert_equal "Example News", mention.evidence["source_name"]
    assert_equal "Eason Chong", mention.evidence["lead_name"]
    assert_equal "GrandPine Capital", mention.evidence["company"]
    assert_equal 0.65, mention.confidence
    assert requests.any? { |url| url.include?("news.google.com/rss/search") }
  end

  def test_existing_github_lead_skips_github_search_and_failures_are_silent
    http = FakeHttp.new do |_m, url, _b|
      if url.include?("news.google.com")
        http_response(status: 503, url: url)
      else
        raise "known GitHub lead must not trigger GitHub user search"
      end
    end
    lead = context("lead_platform" => "github", "lead_evidence" => { "github_login" => "eason" })
    results = result_from(@collector, { type: :org, value: "GrandPine Capital", context: lead }, http: http)
    assert_empty results
    assert http.requests.all? { |request| request[:url].include?("news.google.com") }

    offline = FakeHttp.new { |_m, _url, _b| raise HongLing::OfflineCacheMissError.new("offline", url: "https://example.test/", attempts: 0) }
    assert_empty result_from(@collector, { type: :org, value: "GrandPine Capital", context: context }, http: offline)
  end
end

class PersonFollowupEngineTest < Minitest::Test
  def fast_network
    {
      "concurrency" => 4, "per_host_rps" => 1000, "retries" => 0, "timeout" => 2, "open_timeout" => 1,
      "backoff_base" => 0.001, "backoff_max" => 0.002, "cache_ttl" => 3600
    }
  end

  def json_response(body, url:)
    http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(body))
  end

  def html_response(body, url:)
    http_response(status: 200, url: url, headers: { "content-type" => "text/html; charset=utf-8" }, body: body)
  end

  def test_company_scan_runs_person_followup_phase_and_links_graph
    with_tmpdir do |dir|
      config = build_config(dir, data: {
        "network" => fast_network,
        "scan" => { "max_employee_followups" => 1 },
        "scope" => { "excluded_saas_domains" => [] }
      })
      home_html = <<~HTML
        <html><head><title>Acme Labs</title></head><body>
        <a href="/team">Our Team</a>
        </body></html>
      HTML
      team_html = <<~HTML
        <html><head><title>Our Team - Acme Labs</title>
        <script type="application/ld+json">{"@context":"https://schema.org","@graph":[
          {"@type":"Organization","name":"Acme Labs"},
          {"@type":"Person","name":"Jane Doe","jobTitle":"Chief Executive Officer","url":"https://acme.example/team","worksFor":{"@type":"Organization","name":"Acme Labs"}},
          {"@type":"Person","name":"John Roe","jobTitle":"Head of Engineering","worksFor":{"@type":"Organization","name":"Acme Labs"}}
        ]}</script></head><body>Team</body></html>
      HTML
      requests = []
      http = FakeHttp.new do |_method, url, _body|
        requests << url
        case url
        when %r{\Ahttps://acme\.example/?\z} then html_response(home_html, url: url)
        when %r{\Ahttps://acme\.example/team\z} then html_response(team_html, url: url)
        when %r{wikidata\.org} then json_response({ "search" => [] }, url: url)
        when %r{api\.gleif\.org} then json_response({ "data" => [] }, url: url)
        when %r{api\.github\.com/search/users\?q=Acme\+Labs\+type:org} then json_response({ "total_count" => 0, "items" => [] }, url: url)
        when %r{api\.github\.com/search/users\?q=Jane\+Doe} then json_response({ "items" => [{ "login" => "jane-doe" }] }, url: url)
        when %r{api\.github\.com/users/jane-doe\z}
          json_response({ login: "jane-doe", name: "Jane Doe", company: "Acme Labs", html_url: "https://github.com/jane-doe", public_repos: 2, followers: 5 }, url: url)
        when %r{news\.google\.com/rss/search}
          http_response(status: 200, url: url, headers: { "content-type" => "application/rss+xml" },
                        body: "<rss><channel><item><title>Jane Doe leads Acme Labs</title><link>https://news.example/jane</link><description>Jane Doe at Acme Labs</description></item></channel></rss>")
        else
          http_response(status: 404, url: url)
        end
      end
      phases = []
      with_workspace(config) do |ws|
        engine = HongLing::Pipeline::Engine.new(config: config, workspace: ws, http_client: http, env: {}, locale: "en")
        outcome = engine.run(seed: HongLing::Models::Seed.new(domain: "acme.example"), categories: ["company"],
                             cn_social: false, global_social: false,
                             progress: ->(type, payload) { phases << payload["stage"] if type == :phase })
        leads = outcome.results.select { |result| result.kind == "employee_lead" }
        assert_equal 2, leads.length
        profiles = outcome.results.select { |result| result.kind == "person_profile" }
        assert_equal 1, profiles.length
        profile = profiles.first
        assert_equal "Jane Doe", profile.title
        assert_equal "https://github.com/jane-doe", profile.profile_url
        assert_equal "Jane Doe", profile.evidence["lead_name"]
        assert_equal "Acme Labs", profile.evidence["company"]
        assert outcome.results.any? { |result| result.kind == "person_media_mention" && result.title == "Jane Doe leads Acme Labs" }
        assert_includes phases, "person_followup"
        assert requests.none? { |url| url.include?("John+Roe") }, "max_employee_followups limit should only follow the first lead"
        assert outcome.graph.edges.values.any? { |edge| edge.type == "RELATED_TO" && edge.label == "public_person_profile" }
        assert outcome.results.none?(&:error?)
      end
    end
  end
end
