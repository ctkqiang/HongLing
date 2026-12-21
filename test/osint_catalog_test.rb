# frozen_string_literal: true

require "test_helper"

class OsintCatalogTest < Minitest::Test
  def setup
    @catalog = HongLing::Collectors::OsintFramework::Catalog.load_default
  end

  def test_embedded_snapshot_counts_metadata_and_categories
    stats = @catalog.stats
    assert_equal 33, stats[:categories]
    assert_equal 1167, stats[:tools]
    assert_equal "https://osintframework.com/", stats[:source]
    assert_equal "MIT", stats[:license]
    assert_equal "2026-12-20", stats[:retrieved_at]
    domain = @catalog.find_category("Domain Name")
    refute_nil domain
    assert_operator domain.children.length, :>=, 10
    assert_operator domain.count, :>, 100
    assert_equal domain.tools.length, @catalog.tools_in(domain, include_deprecated: true).length
    assert_operator @catalog.tools_in(domain).length, :<=, domain.count
  end

  def test_tools_in_category_search_and_next_steps
    tools = @catalog.tools_in("Domain Name")
    assert tools.all? { |tool| tool.url.start_with?("http") }
    assert tools.any? { |tool| tool.name.match?(/crt\.sh|Certificate/i) }
    assert @catalog.tools_in("Domain Name", limit: 3).length == 3

    shodan = @catalog.search("shodan")
    refute_empty shodan
    assert shodan.any? { |tool| tool.name.downcase.include?("shodan") }
    assert_empty @catalog.search("zzzz-no-such-tool-zzzz")
    assert_equal @catalog.tools.length, @catalog.search("").length

    steps = @catalog.next_steps_for(%w[username domain_dns ip_infra archives public_code email_metadata], limit: 4)
    categories = steps.map { |entry| entry["category"] }
    assert_equal ["Username", "Domain Name", "IP & MAC Address", "Archives", "Email Address"], categories
    assert steps.all? { |entry| entry["tools"].length <= 4 && entry["total"] >= entry["tools"].length }
    assert_empty @catalog.next_steps_for(["unknown_stage"])
  end

  def test_custom_and_invalid_catalog_files
    with_tmpdir do |dir|
      path = File.join(dir, "catalog.json")
      File.write(path, JSON.generate(
        "root" => {
          "name" => "Root", "type" => "folder",
          "children" => [
            { "name" => "Cat", "type" => "folder", "children" => [
              { "name" => "Sub", "type" => "folder", "children" => [
                { "name" => "Tool A", "type" => "url", "url" => "https://a.test/", "description" => "first", "pricing" => "free" },
                { "name" => "Old Tool", "type" => "url", "url" => "https://old.test/", "deprecated" => true }
              ] },
              { "name" => "Tool B", "type" => "url", "url" => "https://b.test/" }
            ] }
          ]
        }
      ))
      catalog = HongLing::Collectors::OsintFramework::Catalog.load_file(path)
      assert_equal 1, catalog.stats[:categories]
      category = catalog.find_category("Cat")
      assert_equal 3, category.count
      assert_equal 2, catalog.tools_in("Cat").length
      assert_equal 3, catalog.tools_in("Cat", include_deprecated: true).length
      assert_equal "Cat > Sub", catalog.tools.find { |tool| tool.name == "Tool A" }.path
      assert_equal "first", catalog.search("first").first.description

      bad = File.join(dir, "bad.json")
      File.write(bad, "{nope")
      assert_raises(HongLing::ManifestError) { HongLing::Collectors::OsintFramework::Catalog.load_file(bad) }
      assert_raises(HongLing::ManifestError) { HongLing::Collectors::OsintFramework::Catalog.load_file(File.join(dir, "missing.json")) }
    end
  end
end

class DomainCollectorsTest < Minitest::Test
  def target(domain = "example.com")
    { type: "domain", value: domain }
  end

  def test_rdap_found_not_found_gated_error_and_parse_failure
    rdap = HongLing::Collectors::DomainDns::Rdap.new
    payload = {
      "ldhName" => "EXAMPLE.COM", "handle" => "2336799_DOMAIN_COM-VRSN", "status" => %w[active clientTransferProhibited],
      "events" => [{ "eventAction" => "registration", "eventDate" => "1995-08-14T04:00:00Z" }, { "eventAction" => "expiration", "eventDate" => "2027-08-13T04:00:00Z" }],
      "nameservers" => [{ "ldhName" => "A.IANA-SERVERS.NET" }, { "ldhName" => "B.IANA-SERVERS.NET" }],
      "entities" => [
        { "handle" => "376", "roles" => ["registrar"], "vcardArray" => ["vcard", [["version", {}, "text", "4.0"], ["fn", {}, "text", "RESERVED-Internet Assigned Numbers Authority"], ["email", {}, "text", "registrar@iana.org"]]],
          "entities" => [{ "handle" => "ABUSE", "roles" => ["abuse"], "vcardArray" => ["vcard", [["fn", {}, "text", "IANA Abuse"]]] }] }
      ],
      "secureDNS" => { "delegationSigned" => true }
    }
    ok = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/rdap+json" }, body: JSON.generate(payload)) }
    found = result_from(rdap, target, http: ok).first
    assert_equal "FOUND", found.status
    assert_equal "domain_whois", found.kind
    assert_equal "rdap", found.source
    assert_equal "2336799_DOMAIN_COM-VRSN", found.evidence["handle"]
    assert_equal %w[a.iana-servers.net b.iana-servers.net], found.evidence["nameservers"]
    assert_equal "RESERVED-Internet Assigned Numbers Authority", found.evidence["registrar"]
    assert_equal "1995-08-14T04:00:00Z", found.evidence["events"]["registration"]
    assert found.evidence["entities"].any? { |entity| entity["emails"] == ["registrar@iana.org"] }
    assert_equal "https://rdap.org/domain/example.com", ok.requests.first[:url]

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(rdap, target, http: missing).first.status

    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    gated = result_from(rdap, target, http: limited).first
    assert_equal "GATED_MANUAL", gated.status
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "icann"

    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(rdap, target, http: down).first.status

    bad = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>not json</html>") }
    assert_equal "ERROR", result_from(rdap, target, http: bad).first.status
  end

  def test_dns_records_collects_all_types_with_distinct_slugs
    dns = FakeDns.new({
      ["example.com", :a] => %w[104.20.23.154 172.66.147.243],
      ["example.com", :aaaa] => ["2606:4700:10::6814:179a"],
      ["example.com", :ns] => %w[hera.ns.cloudflare.com elliott.ns.cloudflare.com],
      ["example.com", :cname] => [],
      ["example.com", :soa] => { "mname" => "elliott.ns.cloudflare.com", "rname" => "dns.cloudflare.com", "serial" => 1, "refresh" => 2, "retry" => 3, "expire" => 4, "minimum" => 5 },
      ["example.com", :caa] => [{ "flags" => 0, "tag" => "issue", "value" => "letsencrypt.org" }]
    })
    collector = HongLing::Collectors::DomainDns::DnsRecords.new
    results = result_from(collector, target, http: FakeHttp.new, dns: dns)
    assert_equal 2 + 1 + 2 + 1 + 1, results.size
    assert results.all? { |result| result.status == "FOUND" && result.kind == "dns_record" }
    assert_equal results.size, results.map(&:slug).uniq.size
    a_result = results.find { |result| result.slug == "A:104.20.23.154" }
    assert_equal "A 104.20.23.154", a_result.title
    assert_equal "104.20.23.154", a_result.evidence["ip"]
    assert_equal "SOA elliott.ns.cloudflare.com", results.find { |result| result.kind == "dns_record" && result.slug == "SOA" }.title
    assert_equal "CAA issue letsencrypt.org", results.last.title
  end

  def test_dns_records_empty_and_partial_errors
    collector = HongLing::Collectors::DomainDns::DnsRecords.new
    empty = result_from(collector, target, http: FakeHttp.new, dns: FakeDns.new)
    assert_equal ["NOT_FOUND"], empty.map(&:status)

    broken = FakeDns.new({ ["example.com", :a] => ["1.2.3.4"] }, { "example.com:ns" => HongLing::DnsError.new("resolver down") })
    results = result_from(collector, target, http: FakeHttp.new, dns: broken)
    assert_equal %w[ERROR FOUND], results.map(&:status).sort
    error = results.find(&:error?)
    assert_equal "DNS NS error", error.title
    assert_includes error.evidence["error"], "resolver down"
  end

  def test_crt_sh_extracts_deduped_subdomains_and_truncates
    certs = [
      { "common_name" => "www.example.com", "name_value" => "www.example.com\n*.api.example.com", "issuer_name" => "CA One", "not_before" => "2026-01-01T00:00:00", "not_after" => "2026-06-01T00:00:00" },
      { "common_name" => "api.example.com", "name_value" => "api.example.com\nother.test\nbad host.example.com", "issuer_name" => "CA Two", "not_before" => "2026-03-01T00:00:00", "not_after" => "2027-03-01T00:00:00" },
      { "common_name" => "example.com", "name_value" => "example.com", "issuer_name" => "CA One" }
    ]
    config = build_config(Dir.mktmpdir("hongling-crt"), data: { "scan" => { "max_ct_subdomains" => 1 }, "scope" => { "excluded_saas_domains" => [] } })
    http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(certs)) }
    collector = HongLing::Collectors::DomainDns::CrtSh.new
    results = result_from(collector, target, http: http, config: config)
    assert_equal 1, results.size
    result = results.first
    assert_equal "FOUND", result.status
    assert_equal "subdomain", result.kind
    assert_equal "api.example.com", result.target_value
    assert_equal "api.example.com", result.evidence["host"]
    assert_equal 2, result.evidence["certificate_count"]
    assert_equal ["CA One", "CA Two"], result.evidence["issuers"]
    assert_equal 2, result.raw_meta["subdomains_total"]
    assert result.raw_meta["subdomains_truncated"]

    full_config = build_config(Dir.mktmpdir("hongling-crt2"), data: { "scope" => { "excluded_saas_domains" => [] } })
    all = result_from(collector, target, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: JSON.generate(certs)) }, config: full_config)
    assert_equal %w[api.example.com www.example.com], all.map(&:target_value)
    assert_equal "https://api.example.com", all.first.url
  end

  def test_crt_sh_negative_gated_and_error_states
    collector = HongLing::Collectors::DomainDns::CrtSh.new
    empty = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "[]") }
    assert_equal "NOT_FOUND", result_from(collector, target, http: empty).first.status
    root_only = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: JSON.generate([{ "common_name" => "example.com", "name_value" => "example.com" }])) }
    assert_equal "NOT_FOUND", result_from(collector, target, http: root_only).first.status
    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    assert_equal "GATED_MANUAL", result_from(collector, target, http: limited).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 502, url: url) }
    assert_equal "ERROR", result_from(collector, target, http: down).first.status
    html = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>maintenance</html>") }
    gated = result_from(collector, target, http: html).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "crt_sh_non_json_response", gated.evidence["gate_reason"]
  end

  def test_hostsearch_found_quota_not_found_and_errors
    collector = HongLing::Collectors::DomainDns::HostSearch.new
    body = "www.example.com,104.20.23.154\napi.example.com,172.66.1.1\nexample.com,1.1.1.1\nnotexample.com,2.2.2.2\napi.example.com,172.66.1.1\n"
    found = result_from(collector, target, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: body) })
    assert_equal 2, found.size
    assert_equal %w[api.example.com www.example.com], found.map(&:target_value)
    assert_equal "172.66.1.1", found.first.evidence["ip"]
    assert_equal "subdomain", found.first.kind

    gated = result_from(collector, target, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "API count exceeded - Increase Quota with Membership") }).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "hackertarget_quota_or_error", gated.evidence["gate_reason"]
    none = result_from(collector, target, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "no results") }).first
    assert_equal "NOT_FOUND", none.status
    down = result_from(collector, target, http: FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }).first
    assert_equal "ERROR", down.status
  end

  def test_otx_requires_key_and_uses_key_header_when_present
    collector = HongLing::Collectors::DomainDns::OtxPassiveDns.new
    no_key = result_from(collector, target, http: FakeHttp.new, env: {})
    gated = no_key.first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "otx_api_key_missing", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]

    payload = { "passive_dns" => [
      { "hostname" => "www.example.com", "address" => "104.20.23.154", "record_type" => "A", "first" => "2026-01-01", "last" => "2026-12-01", "asn" => "AS13335" },
      { "hostname" => "www.example.com", "address" => "104.20.23.154", "record_type" => "A", "first" => "2026-01-01", "last" => "2026-12-01", "asn" => "AS13335" },
      { "hostname" => "evil.test", "address" => "6.6.6.6", "record_type" => "A" }
    ] }
    http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(payload)) }
    results = result_from(collector, target, http: http, env: { "OTX_API_KEY" => "secret-key-value" })
    assert_equal 1, results.size
    found = results.first
    assert_equal "FOUND", found.status
    assert_equal "www.example.com", found.target_value
    assert_equal "AS13335", found.evidence["asn"]
    assert_equal "secret-key-value", http.requests.first[:headers]["X-OTX-API-KEY"]
    refute_includes JSON.generate(found.to_h), "secret-key-value"

    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    assert_equal "GATED_MANUAL", result_from(collector, target, http: limited, env: { "OTX_API_KEY" => "k" }).first.status
  end
end

class WaybackTest < Minitest::Test
  def setup
    @wayback = HongLing::Collectors::Archives::Wayback.new
  end

  def test_cdx_rows_with_and_without_header_emit_snapshots
    rows = [
      %w[timestamp original statuscode mimetype digest],
      ["20240101000000", "https://example.com/", "200", "text/html", "abc"],
      ["20250101000000", "https://example.com/about", "200", "text/html", "def"]
    ]
    http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(rows)) }
    results = result_from(@wayback, { type: "domain", value: "example.com" }, http: http)
    assert_equal 2, results.size
    first = results.first
    assert_equal "FOUND", first.status
    assert_equal "archive", first.kind
    assert_equal "https://web.archive.org/web/20240101000000/https://example.com/", first.url
    assert_equal "2024-01-01T00:00:00Z", first.evidence["archived_at"]
    assert_includes http.requests.first[:url], "url=example.com%2F*"
    assert_includes http.requests.first[:url], "limit=20"

    headerless = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: JSON.generate([["20240101000000", "https://example.com/", "200", "text/html", "abc"]])) }
    one = result_from(@wayback, { type: "domain", value: "example.com" }, http: headerless).first
    assert_equal "FOUND", one.status
  end

  def test_empty_gated_non_json_and_error_states
    empty = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "[]") }
    assert_equal "NOT_FOUND", result_from(@wayback, { type: "domain", value: "example.com" }, http: empty).first.status
    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    gated = result_from(@wayback, { type: "domain", value: "example.com" }, http: limited).first
    assert_equal "GATED_MANUAL", gated.status
    assert_includes gated.dorks.first["url"], "web.archive.org"
    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@wayback, { type: "domain", value: "example.com" }, http: down).first.status
    html = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>try later</html>") }
    assert_equal "GATED_MANUAL", result_from(@wayback, { type: "domain", value: "example.com" }, http: html).first.status
  end
end
