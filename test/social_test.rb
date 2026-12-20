# frozen_string_literal: true

require "test_helper"

class SocialManifestTest < Minitest::Test
  def test_embedded_manifest_matches_platform_snapshot
    manifest = HongLing::Collectors::Social::Manifest.load_default
    assert_equal 482, manifest.size
    stats = manifest.stats
    assert_equal 19, stats[:nsfw]
    assert_equal 0, stats[:regex_errors]
    assert_equal 127, manifest.sites.values.count { |site| site.error_types.include?("message") }
    assert_equal 27, manifest.sites.values.count { |site| site.error_types.include?("response_url") }
    assert_equal 327, manifest.sites.values.count { |site| site.error_types.include?("status_code") }
    github = manifest.find("GitHub")
    assert_equal "https://www.github.com/{}", github.url
    assert_equal "status_code", github.error_types.first
    assert github.regex.match?("blue")
    refute github.regex.match?("-blue")
    refute_nil manifest.find("github")
    assert manifest.search("gitlab").any?
  end

  def test_custom_manifest_supports_wrapped_format_arrays_and_regex_errors
    with_tmpdir do |dir|
      path = File.join(dir, "sites.json")
      File.write(path, JSON.generate(
        "$schema" => "ignored",
        "sites" => {
          "Alpha" => { "url" => "https://alpha.test/{}", "errorType" => %w[message status_code], "errorMsg" => ["missing", "gone"], "errorCode" => [404, 410], "isNSFW" => true, "regexCheck" => "^(?!x)" },
          "Beta" => { "url" => "https://beta.test/{}", "errorType" => "status_code", "regexCheck" => "(?P<bad" }
        }
      ))
      manifest = HongLing::Collectors::Social::Manifest.load_file(path)
      assert_equal 2, manifest.size
      alpha = manifest.find("Alpha")
      assert_equal %w[message status_code], alpha.error_types
      assert_equal %w[missing gone], alpha.error_msgs
      assert_equal [404, 410], alpha.error_codes
      assert alpha.is_nsfw
      assert_operator manifest.regex_error_count, :>=, 1
    end
  end

  def test_missing_or_invalid_manifest_raises_manifest_error
    with_tmpdir do |dir|
      assert_raises(HongLing::ManifestError) { HongLing::Collectors::Social::Manifest.load_file(File.join(dir, "nope.json")) }
      bad = File.join(dir, "bad.json")
      File.write(bad, "{not json")
      assert_raises(HongLing::ManifestError) { HongLing::Collectors::Social::Manifest.load_file(bad) }
    end
  end
end

class SocialSiteCollectorTest < Minitest::Test
  def site(definition)
    HongLing::Collectors::Social::Manifest.build_site(definition.delete("name") || "Example", definition)
  end

  def collector(definition)
    HongLing::Collectors::Social::SiteCollector.new(site(definition))
  end

  def target(handle)
    { type: "username", value: handle }
  end

  def test_status_code_found_and_not_found_and_default_head_method
    c = collector("url" => "https://www.example.test/{}", "urlMain" => "https://www.example.test/", "errorType" => "status_code")
    http = FakeHttp.new { |method, url, _body| http_response(status: url.include?("blue") ? 200 : 404, method: method, url: url) }

    found = result_from(c, target("blue"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.example.test/blue", found.profile_url
    assert_equal 200, found.raw_meta["http_status"]
    assert_equal "HEAD", http.requests.first[:method]
    assert_equal "platform", found.source
    assert_equal "username", found.category
    assert_equal %w[social global], found.tags

    missing = result_from(c, target("missing"), http: http).first
    assert_equal "NOT_FOUND", missing.status
    assert_empty missing.profile_url
    assert_equal 404, missing.raw_meta["http_status"]
  end

  def test_error_code_and_head_fallback_to_get
    c = collector("url" => "https://slides.test/{}", "errorType" => "status_code", "errorCode" => 204)
    calls = []
    http = FakeHttp.new do |method, url, _body|
      calls << method
      method == "HEAD" ? http_response(status: 405, url: url, method: method) : http_response(status: 200, url: url, method: method)
    end
    found = result_from(c, target("slides"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal %w[HEAD GET], calls
    assert_equal "GET", found.evidence["method"]

    no_content = result_from(c, target("slides"), http: FakeHttp.new { |method, url, _body| http_response(status: 204, url: url, method: method) }).first
    assert_equal "NOT_FOUND", no_content.status
  end

  def test_message_error_type_with_array_and_string_variants
    c = collector("url" => "https://msg.test/{}", "errorType" => "message", "errorMsg" => ["No such user", "Rate limited"])
    http = FakeHttp.new do |_method, url, _body|
      case url
      when /taken/ then http_response(status: 200, body: "<h1>Welcome taken</h1>", url: url)
      when /empty/ then http_response(status: 200, body: "No such user here", url: url)
      else http_response(status: 200, body: "Rate limited", url: url)
      end
    end
    assert_equal "FOUND", result_from(c, target("taken"), http: http).first.status
    assert_equal "NOT_FOUND", result_from(c, target("empty"), http: http).first.status
    assert_equal "NOT_FOUND", result_from(c, target("limited"), http: http).first.status
    assert_equal "GET", http.requests.first[:method]
  end

  def test_response_url_disables_redirects
    c = collector("url" => "https://redirect.test/{}", "errorType" => "response_url")
    http = FakeHttp.new do |_method, url, _body|
      url.include?("gone") ? http_response(status: 302, headers: { "location" => "https://redirect.test/" }, url: url) : http_response(status: 200, url: url)
    end
    found = result_from(c, target("here"), http: http).first
    gone = result_from(c, target("gone"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal "NOT_FOUND", gone.status
    assert_equal [false], http.requests.map { |request| request[:follow_redirects] }.uniq
  end

  def test_post_payload_is_deeply_interpolated_and_sent_as_json
    definition = {
      "url" => "https://api.test/user/{}/", "errorType" => "message", "errorMsg" => ["not found"],
      "request_method" => "POST", "request_payload" => { "query" => "user(login: \"{}\")", "variables" => { "name" => "{}" }, "flag" => true },
      "headers" => { "X-Custom" => "yes" }, "urlProbe" => "https://api.test/graphql"
    }
    http = FakeHttp.new { |_method, url, _body| http_response(status: 200, body: "ok", url: url) }
    c = collector(definition)
    found = result_from(c, target("blue"), http: http).first
    assert_equal "FOUND", found.status
    request = http.requests.first
    assert_equal "POST", request[:method]
    assert_equal "https://api.test/graphql", request[:url]
    assert_equal({ "query" => 'user(login: "blue")', "variables" => { "name" => "blue" }, "flag" => true }, JSON.parse(request[:body]))
    assert_equal "application/json", request[:headers]["Content-Type"]
    assert_equal "yes", request[:headers]["X-Custom"]
  end

  def test_query_placeholders_use_form_encoding_and_regex_mismatch_is_skipped
    c = collector("url" => "https://query.test/search?q={}&lang=en", "errorType" => "status_code", "regexCheck" => "^[a-z]{3,}$")
    http = FakeHttp.new { |method, url, _body| http_response(status: 200, url: url, method: method) }
    found = result_from(c, target("blue"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal "https://query.test/search?q=blue&lang=en", http.requests.first[:url]
    # 含空格或过短的用户名被正则规则拦下，不会发出请求。
    skipped = result_from(c, target("blue sky"), http: http).first
    assert_equal "SKIPPED", skipped.status
    assert_equal "regex_mismatch", skipped.evidence["reason"]
    assert_equal "SKIPPED", result_from(c, target("ab"), http: http).first.status
    assert_equal 1, http.requests.size
  end

  def test_query_encoding_with_space_in_username_when_regex_allows_it
    c = collector("url" => "https://query.test/search?q={}&lang=en", "errorType" => "status_code")
    http = FakeHttp.new { |method, url, _body| http_response(status: 200, url: url, method: method) }
    found = result_from(c, target("blue sky"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal "https://query.test/search?q=blue+sky&lang=en", http.requests.first[:url]
  end

  def test_handle_delimiter_expansion_emits_only_found_variants
    c = collector("url" => "https://delim.test/{}", "urlMain" => "https://delim.test/", "errorType" => "status_code")
    http = FakeHttp.new do |method, url, _body|
      http_response(status: url.end_with?("blue-") ? 200 : 404, url: url, method: method)
    end
    results = result_from(c, target("blue{?}"), http: http)
    assert_equal 1, results.size
    found = results.first
    assert_equal "FOUND", found.status
    assert_equal "blue-", found.target_value
    assert_equal "blue{?}", found.evidence["variant_of"]
    assert_equal "https://delim.test/blue-", found.profile_url
    assert_equal 3, http.requests.size
  end

  def test_template_delimiter_expansion_generates_three_urls
    c = collector("url" => "https://{?}.example.test/{}", "errorType" => "status_code")
    http = FakeHttp.new do |method, url, _body|
      http_response(status: url.start_with?("https://-.example.test/") ? 200 : 404, url: url, method: method)
    end
    found = result_from(c, target("blue"), http: http).first
    assert_equal "FOUND", found.status
    assert_equal "https://-.example.test/blue", found.profile_url
    assert_equal 3, http.requests.size
  end

  def test_waf_403_429_and_login_wall_become_gated_manual_with_dorks
    c = collector("url" => "https://gated.test/{}", "urlMain" => "https://gated.test/", "errorType" => "status_code")
    %w[403 429].each do |code|
      http = FakeHttp.new { |_method, url, _body| http_response(status: code.to_i, url: url) }
      result = result_from(c, target("blue"), http: http).first
      assert_equal "GATED_MANUAL", result.status
      assert_equal code.to_i, result.raw_meta["http_status"]
      assert result.dorks.any? { |dork| dork["url"].include?("site%3Agated.test") || dork["url"].include?("site:gated.test") }
      assert_equal "https://gated.test/blue", result.profile_url
    end

    wall = collector("url" => "https://wall.test/{}", "errorType" => "message", "errorMsg" => ["missing"])
    http = FakeHttp.new { |_method, url, _body| http_response(status: 200, body: "<title>Just a moment...</title>", url: url) }
    result = result_from(wall, target("blue"), http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "waf_or_login_challenge", result.evidence["gate_reason"]
  end

  def test_status_triage_goes_beyond_sherlock_404_only_and_head_fallback
    c = collector("url" => "https://triage.test/{}", "errorType" => "status_code")

    # HEAD 418 / 405 等可能只是站点拒绝 HEAD；用 GET 重试后 200 应判为 FOUND。
    calls = []
    head_rejected = FakeHttp.new do |method, url, _body|
      calls << method
      http_response(status: method == "HEAD" ? 418 : 200, url: url, method: method)
    end
    found = result_from(c, target("blue"), http: head_rejected).first
    assert_equal %w[HEAD GET], calls
    assert_equal "FOUND", found.status
    assert_equal 418, found.raw_meta["head_fallback_from"]
    assert_equal 200, found.evidence["http_status"]

    # HEAD 403 也可能只是拒绝 HEAD；GET 返回 200 时同样应判为 FOUND 而不是受阻。
    calls_403 = []
    head_403 = FakeHttp.new do |method, url, _body|
      calls_403 << method
      http_response(status: method == "HEAD" ? 403 : 200, url: url, method: method)
    end
    found_403 = result_from(c, target("blue"), http: head_403).first
    assert_equal %w[HEAD GET], calls_403
    assert_equal "FOUND", found_403.status
    assert_equal 403, found_403.raw_meta["head_fallback_from"]

    # 404 与 410 才是明确否定。
    %w[404 410].each do |code|
      http = FakeHttp.new { |method, url, _body| http_response(status: code.to_i, url: url, method: method) }
      missing = result_from(c, target("blue"), http: http).first
      assert_equal "NOT_FOUND", missing.status
      assert_equal code.to_i, missing.evidence["http_status"]
    end

    # GET 后仍为 418：表示反爬/HEAD 限制，降级为 GATED_MANUAL 而不是 Sherlock 式的 NOT_FOUND。
    always_418 = FakeHttp.new { |method, url, _body| http_response(status: 418, url: url, method: method) }
    gated = result_from(c, target("blue"), http: always_418).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "http_418", gated.evidence["gate_reason"]
    assert_equal 418, gated.raw_meta["http_status"]

    # 未预期的 400 也保守降级为人工核验，不草率断言账号不存在。
    always_400 = FakeHttp.new { |method, url, _body| http_response(status: 400, url: url, method: method) }
    inconclusive = result_from(c, target("blue"), http: always_400).first
    assert_equal "GATED_MANUAL", inconclusive.status
    assert_equal "unexpected_http_status", inconclusive.evidence["gate_reason"]
    assert_equal 400, inconclusive.evidence["http_status"]
  end

  def test_http_and_scope_errors_become_error_results
    c = collector("url" => "https://error.test/{}", "errorType" => "status_code")
    timeout = FakeHttp.new { |_method, _url, _body| raise HongLing::HttpError.new("boom", url: "https://error.test/blue", attempts: 3) }
    result = result_from(c, target("blue"), http: timeout).first
    assert_equal "ERROR", result.status
    assert_equal "boom", result.evidence["error"]
    assert result.raw_meta["probe_performed"]

    blocked = FakeHttp.new { |_method, _url, _body| raise HongLing::ScopeError.new(code: :request_host_blocked, value: "error.test") }
    result = result_from(c, target("blue"), http: blocked).first
    assert_equal "ERROR", result.status
    assert_equal "request_host_blocked", result.evidence["scope_code"]
  end

  def test_checker_filters_nsfw_excluded_and_selected_sites
    manifest = HongLing::Collectors::Social::Manifest.load_default
    checker = HongLing::Collectors::Social::Checker.new(manifest: manifest, include_nsfw: false, exclude_sites: ["Gitee"], sites_filter: %w[git])
    names = checker.selected_sites.map(&:name)
    assert_includes names, "GitHub"
    assert_includes names, "GitLab"
    refute_includes names, "Gitee"
    jobs = checker.jobs_for("blue")
    assert_equal names.length, jobs.size
    assert jobs.all? { |job| job.target_value == "blue" && job.collector.is_a?(HongLing::Collectors::Social::SiteCollector) }

    nsfw_names = HongLing::Collectors::Social::Checker.new(manifest: manifest, include_nsfw: true).selected_sites.count(&:is_nsfw)
    assert_equal manifest.nsfw_count, nsfw_names
    limited = HongLing::Collectors::Social::Checker.new(manifest: manifest, limit: 3).selected_sites
    assert_equal 3, limited.size
  end
end
