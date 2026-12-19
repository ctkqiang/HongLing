# frozen_string_literal: true

require "test_helper"

class GithubCollectorTest < Minitest::Test
  def setup
    @github = HongLing::Collectors::PublicCode::Github.new
    @profile = {
      "login" => "blue", "html_url" => "https://github.com/blue", "name" => "Blue User", "company" => "@acme",
      "blog" => "https://example.com/blog", "location" => "Earth", "email" => "blue@example.com",
      "bio" => "Builder", "twitter_username" => "blue_tw", "public_repos" => 2, "followers" => 10, "following" => 3,
      "created_at" => "2015-01-01T00:00:00Z"
    }
    @repos = [
      { "full_name" => "blue/alpha", "name" => "alpha", "html_url" => "https://github.com/blue/alpha", "description" => "Alpha project", "language" => "Ruby", "stargazers_count" => 5, "forks_count" => 1, "fork" => false, "homepage" => "https://alpha.example.com", "topics" => ["osint"], "updated_at" => "2026-12-01T00:00:00Z" },
      { "full_name" => "blue/beta", "name" => "beta", "html_url" => "https://github.com/blue/beta", "language" => "Go", "stargazers_count" => 2 }
    ]
  end

  def resolver(profile: @profile, repos: @repos, repos_status: 200)
    FakeHttp.new do |_method, url, _body|
      if url.match?(%r{/users/[^/]+/repos})
        http_response(status: repos_status, url: url, headers: { "content-type" => "application/json" }, body: repos_status == 200 ? JSON.generate(repos) : "{}")
      elsif url.include?("/users/limited")
        http_response(status: 403, url: url, headers: { "x-ratelimit-remaining" => "0", "x-ratelimit-reset" => "1797701332" }, body: '{"message":"API rate limit exceeded"}')
      elsif url.include?("/users/missing")
        http_response(status: 404, url: url, body: '{"message":"Not Found"}')
      elsif url.include?("/users/broken")
        http_response(status: 502, url: url, body: "bad gateway")
      else
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(profile))
      end
    end
  end

  def test_profile_and_repositories_are_emitted_as_profile_and_repo_results
    http = resolver
    results = result_from(@github, { type: "username", value: "blue" }, http: http)
    assert_equal 3, results.size
    profile = results.first
    assert_equal "FOUND", profile.status
    assert_equal "profile", profile.kind
    assert_equal "github_api", profile.source
    assert_equal "https://github.com/blue", profile.profile_url
    assert_equal "Blue User", profile.evidence["name"]
    assert_equal 2, profile.evidence["public_repos"]
    assert_equal "profile", profile.slug
    assert_equal 0.97, profile.confidence

    repos = results.drop(1)
    assert repos.all? { |repo| repo.kind == "repo" && repo.status == "FOUND" }
    assert_equal %w[blue/alpha blue/beta], repos.map(&:title)
    assert_equal "repo:blue/alpha", repos.first.slug
    assert_equal 5, repos.first.evidence["stargazers_count"]
    assert_equal "https://github.com/blue/alpha", repos.first.profile_url
  end

  def test_uses_github_token_when_configured_and_never_leaks_it
    http = resolver
    results = result_from(@github, { type: "username", value: "blue" }, http: http, env: { "GITHUB_TOKEN" => "ghp_supersecret" })
    assert_equal "Bearer ghp_supersecret", http.requests.first[:headers]["Authorization"]
    refute_includes JSON.generate(results.map(&:to_h)), "ghp_supersecret"
  end

  def test_not_found_gated_error_empty_repos_and_repo_failure
    missing = result_from(@github, { type: "username", value: "missing" }, http: resolver).first
    assert_equal "NOT_FOUND", missing.status

    limited = result_from(@github, { type: "username", value: "limited" }, http: resolver).first
    assert_equal "GATED_MANUAL", limited.status
    assert_equal "github_rate_limited", limited.evidence["gate_reason"]
    assert_equal "https://github.com/limited", limited.profile_url
    assert_equal "0", limited.raw_meta["x-ratelimit-remaining"] || limited.evidence["rate_limit_remaining"]

    down = result_from(@github, { type: "username", value: "broken" }, http: resolver).first
    assert_equal "ERROR", down.status

    empty = result_from(@github, { type: "username", value: "empty", }, http: resolver(repos: []))
    assert_equal "NOT_FOUND", empty.last.status
    assert_equal "repo", empty.last.kind
    assert_equal "repos", empty.last.slug

    partial = result_from(@github, { type: "username", value: "blue" }, http: resolver(repos_status: 500))
    assert_equal %w[FOUND ERROR], partial.map(&:status)
    assert_equal "repo", partial.last.kind
  end
end

class GitlabGiteeRegistryCollectorsTest < Minitest::Test
  def test_gitlab_profile_projects_and_negative_states
    gitlab = HongLing::Collectors::PublicCode::Gitlab.new
    user = { "id" => 49491, "username" => "Blue", "name" => "BlueHugo", "state" => "active", "web_url" => "https://gitlab.com/Blue", "bot" => false }
    projects = [{ "id" => 9, "name" => "proj", "name_with_namespace" => "Blue / Proj", "path_with_namespace" => "blue/proj", "web_url" => "https://gitlab.com/blue/proj", "star_count" => 3, "language" => "Ruby", "visibility" => "public" }]
    http = FakeHttp.new do |_m, url, _b|
      if url.include?("/users?username=blue")
        http_response(status: 200, url: url, body: JSON.generate([{ "id" => 1, "username" => "blue-other" }, user]))
      elsif url.include?("/users?username=nobody")
        http_response(status: 200, url: url, body: "[]")
      elsif url.include?("/users?username=limited")
        http_response(status: 429, url: url, body: "{}")
      elsif url.include?("/users/49491/projects")
        http_response(status: 200, url: url, body: JSON.generate(projects))
      else
        http_response(status: 500, url: url, body: "err")
      end
    end
    results = result_from(gitlab, { type: "username", value: "blue" }, http: http)
    assert_equal 2, results.size
    profile = results.first
    assert_equal "FOUND", profile.status
    assert_equal "Blue", profile.title
    assert_equal "https://gitlab.com/Blue", profile.profile_url
    assert_equal 0.93, profile.confidence
    repo = results.last
    assert_equal "repo", repo.kind
    assert_equal "Blue / Proj", repo.title
    assert_equal "repo:9", repo.slug

    none = result_from(gitlab, { type: "username", value: "nobody" }, http: http).first
    assert_equal "NOT_FOUND", none.status
    assert_equal 0, none.evidence["candidates"]
    gated = result_from(gitlab, { type: "username", value: "limited" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    failed = result_from(gitlab, { type: "username", value: "down" }, http: http).first
    assert_equal "ERROR", failed.status
  end

  def test_gitee_repos_collector
    collector = HongLing::Collectors::PublicCode::GiteeRepos.new
    repos = [{ "full_name" => "wizzer/demo", "human_name" => "Wizzer / Demo", "name" => "demo", "html_url" => "https://gitee.com/wizzer/demo", "language" => "Ruby", "stargazers_count" => 4, "forks_count" => 1, "description" => "demo" }]
    http = FakeHttp.new do |_m, url, _b|
      if url.end_with?("/users/wizzer")
        http_response(status: 200, url: url, body: JSON.generate(login: "wizzer"))
      elsif url.include?("/users/wizzer/repos")
        http_response(status: 200, url: url, body: JSON.generate(repos))
      elsif url.include?("/users/missing")
        http_response(status: 404, url: url, body: "{}")
      elsif url.include?("/users/limited")
        http_response(status: 429, url: url, body: "{}")
      elsif url.end_with?("/users/empty")
        http_response(status: 200, url: url, body: JSON.generate(login: "empty"))
      elsif url.include?("/users/empty/repos")
        http_response(status: 200, url: url, body: "[]")
      else
        http_response(status: 503, url: url, body: "err")
      end
    end
    found = result_from(collector, { type: "username", value: "wizzer" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "repo", found.kind
    assert_equal "wizzer/demo", found.title
    assert_equal "repo:wizzer/demo", found.slug
    assert_equal "NOT_FOUND", result_from(collector, { type: "username", value: "missing" }, http: http).first.status
    assert_equal "GATED_MANUAL", result_from(collector, { type: "username", value: "limited" }, http: http).first.status
    assert_equal "NOT_FOUND", result_from(collector, { type: "username", value: "empty" }, http: http).first.status
    assert_equal "ERROR", result_from(collector, { type: "username", value: "broken" }, http: http).first.status
  end

  def test_npm_crates_dockerhub_and_github_org
    npm = HongLing::Collectors::PublicCode::Npm.new
    npm_http = FakeHttp.new do |_m, url, _b|
      if url.include?("maintainer%3Asindresorhus")
        http_response(status: 200, url: url, body: JSON.generate(total: 100, objects: [{ package: { name: "ansi-styles" }, downloads: { monthly: 1000 } }, { package: { name: "chalk" }, downloads: { monthly: 500 } }]))
      elsif url.include?("maintainer%3Anobody")
        http_response(status: 200, url: url, body: JSON.generate(total: 0, objects: []))
      elsif url.include?("maintainer%3Alimited")
        http_response(status: 429, url: url, body: "{}")
      else
        http_response(status: 500, url: url, body: "err")
      end
    end
    found = result_from(npm, { type: "username", value: "sindresorhus" }, http: npm_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.npmjs.com/~sindresorhus", found.profile_url
    assert_equal %w[ansi-styles chalk], found.evidence["sample_packages"]
    assert_equal 1500, found.evidence["monthly_downloads_sample"]
    assert_equal "NOT_FOUND", result_from(npm, { type: "username", value: "nobody" }, http: npm_http).first.status
    assert_equal "GATED_MANUAL", result_from(npm, { type: "username", value: "limited" }, http: npm_http).first.status
    assert_equal "ERROR", result_from(npm, { type: "username", value: "broken" }, http: npm_http).first.status

    crates = HongLing::Collectors::PublicCode::CratesIo.new
    crates_http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{/users/dtolnay} then http_response(status: 200, url: url, body: JSON.generate(user: { login: "dtolnay", name: "David Tolnay", url: "https://github.com/dtolnay", github_username_matches: true }))
      when %r{/users/limited} then http_response(status: 429, url: url, body: "{}")
      when %r{/users/broken} then http_response(status: 500, url: url, body: "err")
      else http_response(status: 404, url: url, body: "{}")
      end
    end
    found = result_from(crates, { type: "username", value: "dtolnay" }, http: crates_http).first
    assert_equal "FOUND", found.status
    assert_equal "David Tolnay", found.evidence["name"]
    assert_equal "https://crates.io/users/dtolnay", found.profile_url
    assert_equal "NOT_FOUND", result_from(crates, { type: "username", value: "nobody" }, http: crates_http).first.status
    assert_equal "GATED_MANUAL", result_from(crates, { type: "username", value: "limited" }, http: crates_http).first.status

    docker = HongLing::Collectors::PublicCode::DockerHub.new
    docker_http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{/v2/users/blue/} then http_response(status: 200, url: url, body: JSON.generate(username: "blue", full_name: "Blue", company: "Acme", date_joined: "2014-07-09T22:21:16Z"))
      when %r{/v2/users/limited/} then http_response(status: 429, url: url, body: "{}")
      else http_response(status: 404, url: url, body: "{}")
      end
    end
    blue = result_from(docker, { type: "username", value: "blue" }, http: docker_http).first
    assert_equal "FOUND", blue.status
    assert_equal "https://hub.docker.com/u/blue/", blue.profile_url
    assert_equal "NOT_FOUND", result_from(docker, { type: "username", value: "nobody" }, http: docker_http).first.status
    assert_equal "GATED_MANUAL", result_from(docker, { type: "username", value: "limited" }, http: docker_http).first.status

    org = HongLing::Collectors::PublicCode::GithubOrg.new
    org_http = FakeHttp.new do |_m, url, _b|
      if url.include?("/orgs/acme")
        http_response(status: 200, url: url, body: JSON.generate(login: "acme", html_url: "https://github.com/acme", name: "Acme Inc", blog: "https://acme.example.com", twitter_username: "acme", public_repos: 9))
      elsif url.include?("/orgs/limited")
        http_response(status: 403, url: url, body: "{}")
      else
        http_response(status: 404, url: url, body: "{}")
      end
    end
    acme = result_from(org, { type: "org", value: "acme" }, http: org_http).first
    assert_equal "FOUND", acme.status
    assert_equal "org_profile", acme.kind
    assert_equal "https://github.com/acme", acme.profile_url
    assert_equal "NOT_FOUND", result_from(org, { type: "org", value: "nope" }, http: org_http).first.status
    assert_equal "GATED_MANUAL", result_from(org, { type: "org", value: "limited" }, http: org_http).first.status
  end
end

class EmailCollectorsTest < Minitest::Test
  def test_email_dns_mx_spf_dmarc_txt_and_provider_classification
    dns = FakeDns.new({
      ["example.com", :mx] => [{ preference: 1, host: "aspmx.l.google.com" }, { preference: 10, host: "alt1.aspmx.l.google.com" }],
      ["example.com", :txt] => ["v=spf1 include:_spf.google.com include:mailgun.org ~all", "google-site-verification=abc123"],
      ["_dmarc.example.com", :txt] => ["v=DMARC1; p=reject; sp=quarantine; pct=100; rua=mailto:dmarc@example.com; adkim=s"]
    })
    collector = HongLing::Collectors::EmailMetadata::EmailDns.new
    results = result_from(collector, { type: "domain", value: "example.com" }, http: FakeHttp.new, dns: dns)
    mx = results.find { |r| r.slug == "mx:1:aspmx.l.google.com" }
    assert_equal "FOUND", mx.status
    assert_equal "Google Workspace", mx.evidence["provider"]
    assert_equal 1, mx.evidence["preference"]
    spf = results.find { |r| r.slug == "spf" }
    assert_equal "~all", spf.evidence["all_policy"]
    assert_equal ["_spf.google.com", "mailgun.org"], spf.evidence["includes"]
    assert_equal "Google Workspace", spf.evidence["provider"]
    txt = results.find { |r| r.slug.start_with?("txt:") }
    assert_equal "TXT record", txt.title
    assert_equal "google-site-verification=abc123", txt.evidence["text"]
    dmarc = results.find { |r| r.slug == "dmarc" }
    assert_equal "FOUND", dmarc.status
    assert_equal "reject", dmarc.evidence["policy"]
    assert_equal "quarantine", dmarc.evidence["subdomain_policy"]
    assert_equal "100", dmarc.evidence["pct"]
    assert_equal "s", dmarc.evidence["adkim"]
    assert results.all? { |r| r.category == "email_metadata" && r.source == "dns_email" }
  end

  def test_email_dns_missing_records_and_errors
    collector = HongLing::Collectors::EmailMetadata::EmailDns.new
    empty = result_from(collector, { type: "domain", value: "example.com" }, http: FakeHttp.new, dns: FakeDns.new)
    assert_equal %w[dmarc mx spf], empty.map(&:slug).sort
    assert empty.all? { |r| r.status == "NOT_FOUND" }

    broken = FakeDns.new({ ["example.com", :txt] => ["v=spf1 -all"] }, { "example.com:mx" => HongLing::DnsError.new("timeout"), "_dmarc.example.com:txt" => HongLing::DnsError.new("timeout") })
    results = result_from(collector, { type: "domain", value: "example.com" }, http: FakeHttp.new, dns: broken)
    assert results.select(&:error?).any? { |r| r.slug == "error:mx" }
    assert results.select(&:error?).any? { |r| r.slug == "error:dmarc" }
    assert results.any? { |r| r.slug == "spf" && r.status == "FOUND" }
  end

  def test_email_format_is_manual_only_and_detects_observed_pattern
    collector = HongLing::Collectors::EmailMetadata::EmailFormat.new
    http = FakeHttp.new { |_m, _url, _b| raise "email_format must not make HTTP requests" }
    result = result_from(collector, { type: "email", value: "john.doe@example.com" }, http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "email_format", result.kind
    assert_equal "first.last", result.evidence["observed_local_pattern"]
    assert_equal "john.doe@example.com", result.evidence["observed_email"]
    assert_includes result.evidence["candidate_patterns"], "flast"
    refute result.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_equal 6, result.dorks.size
    assert result.dorks.any? { |dork| dork["url"].include?("%40example.com") || dork["url"].include?("@example.com") || dork["url"].include?("%22%40example.com%22") }

    domain_only = result_from(collector, { type: "domain", value: "example.com" }, http: http).first
    assert_equal "GATED_MANUAL", domain_only.status
    assert_nil domain_only.evidence["observed_local_pattern"]
    assert_equal "example.com", domain_only.evidence["domain"]
  end

  def test_breach_check_without_key_and_with_hibp_key
    collector = HongLing::Collectors::EmailMetadata::BreachCheck.new
    no_key = result_from(collector, { type: "email", value: "analyst@example.com" }, http: FakeHttp.new, env: {}).first
    assert_equal "GATED_MANUAL", no_key.status
    assert_equal "no_api_key", no_key.evidence["gate_reason"]
    assert_equal "HIBP_API_KEY", no_key.evidence["api_key_env"]
    refute no_key.raw_meta["probe_performed"]

    breach_body = JSON.generate([{ "Name" => "ExampleBreach", "Title" => "Example Breach", "Domain" => "example.com", "BreachDate" => "2020-01-01", "PwnCount" => 1000, "DataClasses" => ["Email addresses"], "IsVerified" => true }])
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /nobody/ then http_response(status: 404, url: url, body: "")
      when /limited/ then http_response(status: 429, url: url, headers: { "retry-after" => "5" }, body: "")
      when /badkey/ then http_response(status: 401, url: url, body: '{"statusCode":401}')
      else http_response(status: 200, url: url, body: breach_body)
      end
    end
    found = result_from(collector, { type: "email", value: "analyst@example.com" }, http: http, env: { "HIBP_API_KEY" => "hibp-secret-key" }).first
    assert_equal "FOUND", found.status
    assert_equal 1, found.evidence["count"]
    assert_equal "ExampleBreach", found.evidence["breaches"].first["name"]
    assert_equal "hibp-secret-key", http.requests.first[:headers]["hibp-api-key"]
    refute_includes JSON.generate(found.to_h), "hibp-secret-key"

    assert_equal "NOT_FOUND", result_from(collector, { type: "email", value: "nobody@example.com" }, http: http, env: { "HIBP_API_KEY" => "k" }).first.status
    gated = result_from(collector, { type: "email", value: "limited@example.com" }, http: http, env: { "HIBP_API_KEY" => "k" }).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "hibp_rate_limited", gated.evidence["gate_reason"]
    assert_equal "ERROR", result_from(collector, { type: "email", value: "badkey@example.com" }, http: http, env: { "HIBP_API_KEY" => "k" }).first.status
  end

  def test_gravatar_found_not_found_gated_and_errors
    collector = HongLing::Collectors::EmailMetadata::Gravatar.new
    profile_body = JSON.generate("entry" => [{
      "hash" => "abc", "profileUrl" => "https://gravatar.com/blue", "displayName" => "Blue", "preferredUsername" => "blue",
      "aboutMe" => "OSINT", "currentLocation" => "Earth",
      "accounts" => [{ "shortname" => "github", "username" => "blue", "domain" => "github.com", "url" => "https://github.com/blue", "verified" => true }]
    }])
    http = FakeHttp.new do |_m, url, _b|
      case url
      when /00000000000000000000000000000000/ then http_response(status: 200, url: url, body: "")
      when /slow/ then http_response(status: 429, url: url, body: "")
      when /broken/ then http_response(status: 200, url: url, body: "{bad")
      else http_response(status: 200, url: url, body: profile_body)
      end
    end
    found = result_from(collector, { type: "email", value: "blue@example.com" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "Blue", found.title
    assert_equal "https://gravatar.com/blue", found.url
    assert_equal "github", found.evidence["platforms"].first
    assert_equal Digest::MD5.hexdigest("blue@example.com"), found.evidence["email_hash_md5"]
    assert_includes http.requests.first[:url], "https://gravatar.com/"

    empty = result_from(collector, { type: "email", value: "unknown@example.com" }, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "") }).first
    assert_equal "NOT_FOUND", empty.status
    gated = result_from(collector, { type: "email", value: "slow@example.com" }, http: FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url, body: "") }).first
    assert_equal "GATED_MANUAL", gated.status
    broken = result_from(collector, { type: "email", value: "broken@example.com" }, http: FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "{bad") }).first
    assert_equal "ERROR", broken.status
  end
end
