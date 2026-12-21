# frozen_string_literal: true

require "test_helper"

class DiffTest < Minitest::Test
  def result(platform:, status: "FOUND", target: "blue", profile_url: nil, slug: nil, title: nil, source: "platform")
    url = profile_url.nil? && (status == "FOUND" || status == "GATED_MANUAL") ? "https://#{platform}.test/#{target}" : profile_url
    HongLing::Models::Result.new(
      status: status, kind: "profile", source: source, category: "username", platform: platform, target_type: "username",
      target_value: target, title: title || platform, profile_url: url, slug: slug, confidence: status == "FOUND" ? 0.9 : 0.3
    )
  end

  def test_baseline_has_no_new_findings
    diff = HongLing::Pipeline::Diff.between(nil, [result(platform: "github")], previous_run_id: nil)
    assert diff.baseline?
    assert_equal 0, diff.new_count
    assert_empty diff.new_findings
    assert_empty diff.downgraded
  end

  def test_new_upgraded_downgraded_and_unchanged
    previous = [
      result(platform: "github", status: "FOUND"),
      result(platform: "gitlab", status: "GATED_MANUAL"),
      result(platform: "weibo", status: "GATED_MANUAL"),
      result(platform: "zhihu", status: "NOT_FOUND"),
      result(platform: "missing", status: "FOUND")
    ]
    current = [
      result(platform: "github", status: "FOUND"),
      result(platform: "gitlab", status: "FOUND"),
      result(platform: "weibo", status: "ERROR"),
      result(platform: "zhihu", status: "FOUND"),
      result(platform: "newone", status: "FOUND"),
      result(platform: "newgated", status: "GATED_MANUAL"),
      result(platform: "newnegative", status: "NOT_FOUND")
    ]
    diff = HongLing::Pipeline::Diff.between(previous, current, previous_run_id: "run_prev")
    refute diff.baseline?
    assert_equal "run_prev", diff.previous_run_id
    assert_equal 1, diff.unchanged_found
    # zhihu 上次是 NOT_FOUND（没有档案链接，指纹槽位为空），本次 FOUND 使用新槽位，因此按全新发现处理。
    assert_equal %w[newgated newone zhihu], diff.new_findings.map(&:platform).sort
    assert_equal %w[gitlab], diff.upgraded.map { |entry| entry[:result].platform }
    assert_equal "GATED_MANUAL", diff.upgraded.first[:previous].status
    downgraded = diff.downgraded.map { |entry| [entry[:previous].platform, entry[:current_status]] }.sort
    assert_equal [["missing", "MISSING"], ["weibo", "MISSING"]], downgraded
    assert_equal 4, diff.new_count
    summary = diff.to_summary_h
    assert_equal "run_prev", summary["previous_run_id"]
    assert_equal 4, summary["new_count"]
    assert_equal 1, summary["unchanged_found"]
    assert_equal 3, summary["new"].size
    assert_equal 1, summary["upgraded"].size
    assert_equal "GATED_MANUAL", summary["upgraded"].first["previous_status"]
    assert_equal 2, summary["downgraded"].size
  end
end

class GraphBuilderTest < Minitest::Test
  def make_result(**attrs)
    defaults = {
      status: "FOUND", kind: "profile", source: "social", category: "username", platform: "github",
      target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue",
      confidence: 0.9, evidence: {}
    }
    HongLing::Models::Result.new(**defaults.merge(attrs))
  end

  def test_profiles_domain_dns_ip_and_cross_links_are_connected
    seed = HongLing::Models::Seed.new(username: "blue", domain: "example.com", email: "blue@example.com", org: "Acme Corp", asn: "AS15169")
    results = [
      make_result(
        platform: "github", title: "GitHub", profile_url: "https://www.github.com/blue", confidence: 0.9,
        evidence: { "blog" => "https://example.com/blog", "company" => "@Acme Corp", "twitter_username" => "blue_tw", "email" => "blue@example.com" }
      ),
      make_result(platform: "gitee", title: "Gitee 码云", profile_url: "https://gitee.com/blue", confidence: 0.95, source: "cn_social", evidence: {}),
      make_result(
        source: "gravatar", platform: "gravatar", category: "email_metadata", target_type: "email", target_value: "blue@example.com",
        kind: "profile", title: "Blue", profile_url: "https://gravatar.com/abc", url: "https://gravatar.com/abc", confidence: 0.9,
        evidence: { "accounts" => [{ "shortname" => "gitlab", "username" => "blue", "url" => "https://gitlab.com/blue", "domain" => "gitlab.com", "verified" => true }] }
      ),
      make_result(
        kind: "repo", platform: "github", category: "public_code", title: "blue/osint-tools", profile_url: "https://github.com/blue/osint-tools",
        confidence: 0.9, evidence: { "homepage" => "https://example.com/tools", "description" => "Tools for example.com", "language" => "Ruby", "topics" => ["osint"] }
      ),
      make_result(source: "crt.sh", platform: "crt.sh", category: "domain_dns", target_type: "domain", target_value: "example.com", kind: "subdomain", title: "www.example.com", url: "https://www.example.com", profile_url: "", confidence: 0.9, slug: "ct:www.example.com", evidence: { "host" => "www.example.com", "certificate_count" => 2 }),
      make_result(source: "dns", platform: "dns", category: "domain_dns", target_type: "domain", target_value: "example.com", kind: "dns_record", title: "A 93.184.216.34", profile_url: "", slug: "A:93.184.216.34", confidence: 0.98, evidence: { "record_type" => "A", "host" => "example.com", "ip" => "93.184.216.34" }),
      make_result(source: "dns_resolve", platform: "dns", category: "domain_dns", target_type: "subdomain", target_value: "www.example.com", kind: "dns_record", title: "A 93.184.216.34", profile_url: "", slug: "resolve:www.example.com:93.184.216.34", confidence: 0.9, evidence: { "record_type" => "A", "host" => "www.example.com", "ip" => "93.184.216.34" }),
      make_result(source: "dns_email", platform: "email_dns", category: "email_metadata", target_type: "domain", target_value: "example.com", kind: "dns_record", title: "MX 1 aspmx.l.google.com", profile_url: "", slug: "mx:1:aspmx.l.google.com", confidence: 0.95, evidence: { "record_type" => "MX", "mx_host" => "aspmx.l.google.com", "preference" => 1, "provider" => "Google Workspace" }),
      make_result(source: "dns_email", platform: "email_dns", category: "email_metadata", target_type: "domain", target_value: "example.com", kind: "dns_record", title: "SPF policy", profile_url: "", slug: "spf", confidence: 0.95, evidence: { "record_type" => "SPF", "includes" => ["_spf.google.com"], "provider" => "Google Workspace" }),
      make_result(source: "rdap", platform: "rdap", category: "domain_dns", target_type: "domain", target_value: "example.com", kind: "domain_whois", title: "RDAP record", profile_url: "", slug: "rdap", confidence: 0.95, evidence: { "handle" => "2336799", "statuses" => ["active"], "registrar" => "Example Registrar", "nameservers" => ["a.iana-servers.net"] }),
      make_result(source: "wayback", platform: "wayback_machine", category: "archives", target_type: "domain", target_value: "example.com", kind: "archive", title: "Archived: https://example.com/", url: "https://web.archive.org/web/2024/https://example.com/", profile_url: "", slug: "wayback:1", confidence: 0.85, evidence: { "archived_at" => "2024-01-01T00:00:00Z" }),
      make_result(source: "ipwho.is", platform: "ipwho.is", category: "ip_infra", target_type: "ip", target_value: "93.184.216.34", kind: "ip_asn", title: "AS15169 Google LLC", profile_url: "", slug: "ipasn:93.184.216.34", confidence: 0.9, evidence: { "ip" => "93.184.216.34", "asn" => "AS15169", "org" => "Google LLC", "country" => "US", "hosting_tags" => ["cloud"] }),
      make_result(source: "rdap", platform: "rdap", category: "ip_infra", target_type: "ip", target_value: "93.184.216.34", kind: "ip_network", title: "IP network 93.184.216.0/24", profile_url: "", slug: "rdap:93.184.216.34:network", confidence: 0.95, evidence: { "ip" => "93.184.216.34", "cidr" => "93.184.216.0/24", "network_name" => "EXAMPLE-NET" }),
      make_result(source: "rdap", platform: "rdap", category: "ip_infra", target_type: "asn", target_value: "AS15169", kind: "asn", title: "AS15169 GOOGLE", profile_url: "", slug: "asn:AS15169", confidence: 0.9, evidence: { "asn" => "AS15169", "name" => "GOOGLE", "org" => "Google LLC", "country" => "US", "prefix_count" => 3 }),
      make_result(status: "GATED_MANUAL", platform: "weibo", title: "Weibo 微博", profile_url: "https://weibo.com/n/blue", confidence: 0.3)
    ]

    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
    graph_types = graph.nodes.values.map(&:type).uniq.sort
    assert_equal %w[ASN Domain IP Org Profile Repo Subdomain Username], graph_types
    assert_operator graph.edges.values.count { |edge| edge.type == "HAS_PROFILE" }, :>=, 3
    assert graph.node("username:blue")
    assert graph.node("profile:github:https://github.com/blue")
    assert graph.node("profile:gitee:https://gitee.com/blue")
    refute graph.node("profile:weibo:https://weibo.com/n/blue"), "gated results must not create confirmed profile nodes"

    edge = ->(src, dst, type, label) { graph.edges.values.find { |item| item.src == src && item.dst == dst && item.type == type && item.label == label } }
    assert edge.call("username:blue", "profile:github:https://github.com/blue", "HAS_PROFILE", "")
    assert edge.call("username:blue", "profile:gitee:https://gitee.com/blue", "HAS_PROFILE", "")
    assert edge.call("profile:github:https://github.com/blue", "domain:example.com", "MENTIONS", "profile_website")
    assert edge.call("profile:github:https://github.com/blue", "org:acme corp", "RELATED_TO", "affiliated_org")
    assert edge.call("profile:github:https://github.com/blue", "username:blue_tw", "RELATED_TO", "twitter_username")
    assert edge.call("profile:github:https://github.com/blue", "domain:example.com", "MENTIONS", "seed_email_matches")
    assert edge.call("username:blue", "profile:gitlab:https://gitlab.com/blue", "HAS_PROFILE", "gravatar_linked_handle")
    assert edge.call("profile:gravatar:https://gravatar.com/abc", "profile:gitlab:https://gitlab.com/blue", "RELATED_TO", "linked_account")
    assert edge.call("username:blue", "repo:github:https://github.com/blue/osint-tools", "RELATED_TO", "owns_repo")
    assert edge.call("repo:github:https://github.com/blue/osint-tools", "domain:example.com", "MENTIONS", "homepage")
    assert edge.call("repo:github:https://github.com/blue/osint-tools", "domain:example.com", "MENTIONS", "repo_description")
    assert edge.call("domain:example.com", "subdomain:www.example.com", "RELATED_TO", "certificate_transparency")
    assert edge.call("subdomain:www.example.com", "ip:93.184.216.34", "RESOLVES_TO", "A")
    assert edge.call("domain:example.com", "ip:93.184.216.34", "RESOLVES_TO", "A")
    assert edge.call("domain:example.com", "domain:aspmx.l.google.com", "RELATED_TO", "mx")
    assert edge.call("domain:example.com", "org:google workspace", "RELATED_TO", "mail_provider")
    assert edge.call("domain:example.com", "domain:_spf.google.com", "RELATED_TO", "spf_include")
    assert edge.call("domain:example.com", "domain:a.iana-servers.net", "RELATED_TO", "nameserver")
    assert edge.call("domain:example.com", "org:example registrar", "RELATED_TO", "registrar")
    assert edge.call("ip:93.184.216.34", "asn:AS15169", "HOSTED_IN", "announced_by")
    assert edge.call("asn:AS15169", "org:google llc", "RELATED_TO", "operated_by")
    assert_equal 1, graph.node("domain:example.com").attributes["archives_count"]
    assert_equal true, graph.node("ip:93.184.216.34").attributes.key?("hosting_tags")

    summary = HongLing::Correlation::Analyzer.summarize(graph)
    cluster = summary["identity_clusters"].find { |item| item["username"] == "blue" }
    platforms = cluster["profiles"].map { |profile| profile["platform"] }.sort
    assert_equal %w[gitee github gitlab], platforms
    labels = summary["cross_links"].map { |link| link["label"] }
    %w[profile_website seed_email_matches linked_account homepage repo_description gravatar_linked_handle].each do |label|
      assert_includes labels, label
    end
    refute_includes labels, "mail_provider"
    refute_includes labels, "nameserver"
    assert summary["cross_links"].all? { |link| link["confidence"] >= 0.7 }
  end

  def test_variant_handles_and_org_seeds_and_free_mail_domains
    seed = HongLing::Models::Seed.new(username: "blue{?}", email: "person@gmail.com")
    variant = make_result(target_value: "blue_", platform: "delim", profile_url: "https://delim.test/blue_", evidence: { "variant_of" => "blue{?}" })
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: [variant]).build
    assert graph.node("username:blue{?}")
    assert graph.node("username:blue_")
    assert graph.edges.values.any? { |edge| edge.src == "username:blue{?}" && edge.dst == "username:blue_" && edge.label == "handle_variant" }
    assert graph.edges.values.any? { |edge| edge.src == "username:blue_" && edge.type == "HAS_PROFILE" }
    refute graph.node("domain:gmail.com"), "free-mail derived domains must not become seed domain nodes"

    org_seed = HongLing::Models::Seed.new(org: "Acme Inc")
    org_profile = make_result(
      kind: "org_profile", source: "github_api", platform: "github", category: "public_code", target_type: "org",
      target_value: "Acme Inc", title: "acme", profile_url: "https://github.com/acme", confidence: 0.95,
      evidence: { "blog" => "https://acme.example.com", "twitter_username" => "acme" }
    )
    graph = HongLing::Correlation::GraphBuilder.new(seed: org_seed, results: [org_profile]).build
    assert graph.edges.values.any? { |edge| edge.src == "org:acme inc" && edge.dst.start_with?("profile:github:") && edge.type == "HAS_PROFILE" }
    assert graph.edges.values.any? { |edge| edge.dst == "domain:acme.example.com" && edge.label == "profile_website" }
    assert graph.edges.values.any? { |edge| edge.dst == "username:acme" && edge.label == "twitter_username" }
  end
end
