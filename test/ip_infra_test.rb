# frozen_string_literal: true

require "test_helper"

class HostingClassifierTest < Minitest::Test
  def test_classifies_cloud_hosting_cdn_telecom_education_government_research_and_china
    classifier = HongLing::Services::HostingClassifier
    assert_includes classifier.tags(org: "Google LLC"), "cloud"
    assert_includes classifier.tags(org: "Hetzner Online GmbH"), "hosting"
    assert_includes classifier.tags(org: "Cloudflare, Inc.", domain: "cloudflare.com"), "cdn"
    assert_includes classifier.tags(org: "China Telecom", country_code: "CN"), "telecom"
    assert_includes classifier.tags(org: "China Telecom", country_code: "CN"), "china"
    assert_includes classifier.tags(org: "Tsinghua University"), "education"
    assert_includes classifier.tags(org: "Ministry of Finance"), "government"
    assert_includes classifier.tags(org: "CERNET"), "research"
    assert_empty classifier.tags(org: "Some Tiny Local ISP")
  end
end

class IpInfraTest < Minitest::Test
  def setup
    @collector = HongLing::Collectors::IpInfra::IpInfra.new
  end

  def ip_rdap_body
    {
      "handle" => "NET-8-8-8-0-1", "name" => "GOGL", "startAddress" => "8.8.8.0", "endAddress" => "8.8.8.255",
      "ipVersion" => "v4", "type" => "DIRECT ALLOCATION", "country" => "US",
      "cidr0_cidrs" => [{ "v4prefix" => "8.8.8.0", "length" => 24 }],
      "events" => [{ "eventAction" => "registration", "eventDate" => "2014-03-14T00:00:00Z" }],
      "entities" => [{ "handle" => "GOGL", "roles" => ["registrant"], "vcardArray" => ["vcard", [["fn", {}, "text", "Google LLC"], ["email", {}, "text", "arin-contact@google.com"]]] }]
    }
  end

  def ipwho_body
    {
      "ip" => "8.8.8.8", "success" => true, "country" => "United States", "country_code" => "US", "region" => "California",
      "city" => "Mountain View", "connection" => { "asn" => 15_169, "org" => "Google LLC", "isp" => "Google LLC", "domain" => "google.com" },
      "timezone" => { "id" => "America/Los_Angeles" }
    }
  end

  def test_ip_target_emits_rdap_network_and_ipwhois_asn_results
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{rdap\.org/ip/8\.8\.8\.8} then http_response(status: 200, url: url, headers: { "content-type" => "application/rdap+json" }, body: JSON.generate(ip_rdap_body))
      when %r{ipwho\.is/8\.8\.8\.8} then http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(ipwho_body))
      else http_response(status: 404, url: url)
      end
    end
    results = result_from(@collector, { type: "ip", value: "8.8.8.8" }, http: http)
    assert_equal 2, results.size
    network = results.find { |r| r.kind == "ip_network" }
    assert_equal "FOUND", network.status
    assert_equal "rdap", network.source
    assert_equal "8.8.8.0/24", network.evidence["cidr"]
    assert_equal "Google LLC", network.evidence["registrant"]
    assert_equal "IP network 8.8.8.0/24", network.title

    asn = results.find { |r| r.kind == "ip_asn" }
    assert_equal "FOUND", asn.status
    assert_equal "AS15169 Google LLC", asn.title
    assert_equal "AS15169", asn.evidence["asn"]
    assert_equal "google.com", asn.evidence["domain"]
    assert_includes asn.evidence["hosting_tags"], "cloud"
    assert_equal "ipwho.is", asn.source
    assert_equal 0.9, asn.confidence
  end

  def test_rdap_falls_back_to_arin_and_ipwhois_falls_back_to_ipinfo
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{rdap\.org/ip/1\.1\.1\.1} then raise HongLing::HttpError.new("timeout", url: url, attempts: 3)
      when %r{rdap\.arin\.net/registry/ip/1\.1\.1\.1}
        http_response(status: 200, url: url, body: JSON.generate("handle" => "NET-1-1-1-0", "name" => "APNIC-LABS", "startAddress" => "1.1.1.0", "endAddress" => "1.1.1.255", "country" => "AU", "cidr0_cidrs" => [{ "v4prefix" => "1.1.1.0", "length" => 24 }]))
      when %r{ipwho\.is/1\.1\.1\.1} then http_response(status: 429, url: url, body: "{}")
      when %r{ipinfo\.io/1\.1\.1\.1/json} then http_response(status: 200, url: url, body: JSON.generate("ip" => "1.1.1.1", "hostname" => "one.one.one.one", "city" => "Brisbane", "region" => "Queensland", "country" => "AU", "org" => "AS13335 Cloudflare, Inc."))
      else http_response(status: 404, url: url)
      end
    end
    results = result_from(@collector, { type: "ip", value: "1.1.1.1" }, http: http)
    network = results.find { |r| r.kind == "ip_network" }
    assert_equal "FOUND", network.status
    assert_equal "APNIC-LABS", network.evidence["network_name"]
    assert_includes network.raw_meta["request_url"], "rdap.arin.net"
    asn = results.find { |r| r.kind == "ip_asn" }
    assert_equal "FOUND", asn.status
    assert_equal "ipinfo.io", asn.source
    assert_equal "AS13335", asn.evidence["asn"]
    assert_equal "Cloudflare, Inc.", asn.evidence["org"]
    assert_includes asn.evidence["hosting_tags"], "cdn"
  end

  def test_both_ip_asn_providers_limited_becomes_gated_and_404_is_not_found
    limited = FakeHttp.new do |_m, url, _b|
      case url
      when %r{rdap\.org/ip/} then http_response(status: 404, url: url)
      when %r{ipwho\.is/} then http_response(status: 429, url: url)
      when %r{ipinfo\.io/} then http_response(status: 429, url: url)
      else http_response(status: 404, url: url)
      end
    end
    results = result_from(@collector, { type: "ip", value: "9.9.9.9" }, http: limited)
    assert_equal %w[GATED_MANUAL NOT_FOUND], results.map(&:status).sort
    gated = results.find(&:gated?)
    assert_equal "ip_asn_http_429", gated.evidence["gate_reason"]
    engines = gated.dorks.map { |dork| dork["engine"] }
    assert_includes engines, "bgp_he"
    assert_includes engines, "rdap"
    assert_includes engines, "ipwhois"
  end

  def test_private_ip_is_skipped_without_any_request
    http = FakeHttp.new { |_m, _url, _b| raise "private IPs must not trigger network calls" }
    result = result_from(@collector, { type: "ip", value: "10.0.0.5" }, http: http).first
    assert_equal "SKIPPED", result.status
    assert_equal "non_public_ip", result.evidence["reason"]
    assert_empty http.requests
  end

  def test_asn_target_uses_rdap_autnum_and_prefix_enrichment
    autnum = {
      "handle" => "AS15169", "name" => "GOOGLE", "startAutnum" => 15_169, "endAutnum" => 15_169, "country" => "US",
      "events" => [{ "eventAction" => "registration", "eventDate" => "2000-03-30T00:00:00Z" }],
      "entities" => [{ "handle" => "GOGL", "roles" => ["registrant"], "vcardArray" => ["vcard", [["fn", {}, "text", "Google LLC"]]] }]
    }
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{rdap\.arin\.net/registry/autnum/15169} then http_response(status: 200, url: url, body: JSON.generate(autnum))
      when %r{api\.hackertarget\.com/aslookup} then http_response(status: 200, url: url, body: "\"15169\",\"GOOGLE, US\" 8.8.8.0/24 2001:4860::/32 not-a-prefix 8.8.4.0/24")
      else http_response(status: 404, url: url)
      end
    end
    result = result_from(@collector, { type: "asn", value: "15169" }, http: http).first
    assert_equal "FOUND", result.status
    assert_equal "asn", result.kind
    assert_equal "AS15169 GOOGLE", result.title
    assert_equal "AS15169", result.evidence["asn"]
    assert_equal "Google LLC", result.evidence["org"]
    assert_equal ["8.8.8.0/24", "2001:4860::/32", "8.8.4.0/24"], result.evidence["prefixes"]
    assert_equal 3, result.evidence["prefix_count"]
    assert_includes result.evidence["hosting_tags"], "cloud"
    assert_equal "https://api.hackertarget.com/aslookup/?q=AS15169", http.requests.last[:url]
  end

  def test_asn_negative_gated_error_and_bad_json
    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@collector, { type: "asn", value: "AS1" }, http: missing).first.status
    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    gated = result_from(@collector, { type: "asn", value: "AS1" }, http: limited).first
    assert_equal "GATED_MANUAL", gated.status
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "bgp_he"
    bad = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>oops</html>") }
    assert_equal "ERROR", result_from(@collector, { type: "asn", value: "AS1" }, http: bad).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@collector, { type: "asn", value: "AS1" }, http: down).first.status
  end
end
