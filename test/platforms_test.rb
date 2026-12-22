# frozen_string_literal: true

require "test_helper"
require "yaml"

class PlatformsManifestTest < Minitest::Test
  def test_bundled_manifest_contains_facebook_and_all_builtin_platforms
    manifest = HongLing::Collectors::Platforms::Manifest.load_bundled
    assert_equal 502, manifest.entries.length
    assert_equal 483, manifest.global_entries.length
    assert_equal 19, manifest.cn_entries.length

    facebook = manifest.find("facebook")
    assert_equal "global", facebook["group"]
    assert_equal "https://www.facebook.com/{username}", facebook["url"]
    assert_equal "https://www.facebook.com/search/people/?q={query}", facebook["search_url"]
    assert_equal true, facebook["manual_gated"]

    cn_ids = manifest.cn_entries.map { |entry| entry["id"] }
    assert_equal %w[weibo wechat xiaohongshu douyin bilibili zhihu tieba juejin csdn gitee v2ex cnblogs douban ximalaya kuaishou toutiao baijiahao segmentfault oschina], cn_ids
    manifest.cn_entries.each do |entry|
      assert_equal entry["id"], entry["handler"]
      refute_empty entry["urls"]
      refute_empty entry["dorks"]
    end

    social = HongLing::Collectors::Social::Manifest.load_default
    assert_equal 483, social.size
    site = social.find("Facebook")
    assert site.manual_gated
    assert_equal "https://www.facebook.com/search/people/?q={query}", site.search_url
  end

  def test_facebook_is_manual_gated_with_links_and_dorks_without_any_probe
    site = HongLing::Collectors::Social::Manifest.load_default.find("Facebook")
    collector = HongLing::Collectors::Social::SiteCollector.new(site)
    http = FakeHttp.new { |_method, _url, _body| raise "manual_gated platform must not send HTTP requests" }

    result = result_from(collector, { type: "username", value: "alice" }, http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "manual_gated_platform", result.evidence["gate_reason"]
    assert_equal "https://www.facebook.com/alice", result.profile_url
    assert_equal "https://www.facebook.com/search/people/?q=alice", result.url
    refute result.raw_meta["probe_performed"]
    assert_empty http.requests
    engines = result.dorks.map { |dork| dork["engine"] }
    assert_includes engines, "platform_search"
    assert_includes engines, "google"
    assert result.dorks.any? { |dork| dork["url"].include?("site%3Awww.facebook.com") }
  end

  def test_user_platforms_file_deep_merges_overrides_global_and_cn_platforms
    with_tmpdir do |dir|
      config_dir = File.join(dir, "cfg")
      FileUtils.mkdir_p(config_dir)
      File.write(File.join(config_dir, "platforms.yaml"), <<~YAML)
        platforms:
          - id: facebook
            url: "https://fb.example.test/{username}"
            search_url: "https://fb.example.test/find?q={query}"
            dorks:
              - engine: google
                label: "Custom Google"
                query: 'site:fb.example.test "{username}"'
              - engine: custom_portal
                label: "Custom portal"
                url: "https://portal.example.test/search?name={query}"
          - id: github
            enabled: false
          - id: mastodon_test
            name: Mastodon Test
            group: global
            url: "https://social.example.test/@{}"
            url_main: "https://social.example.test/"
            error_type: [status_code]
            nsfw: false
          - id: weibo
            urls:
              search: "https://weibo.example.test/search?q={q}"
          - id: xiaohongshu
            enabled: false
          - id: linkhub
            name: LinkHub
            group: custom
            strategy: link_only
            display_name: "LinkHub"
            handle_note: "username"
            urls:
              profile: "https://linkhub.example.test/u/{handle_path}"
              search: "https://linkhub.example.test/search?q={query}"
            dorks:
              - engine: hub_search
                label: "LinkHub search"
                url: "{search_url}"
              - engine: google
                label: "Google"
                query: 'site:linkhub.example.test "{username}"'
          - id: probenet
            name: ProbeNet
            group: cn_social
            strategy: web_probe
            display_name: "ProbeNet"
            handle_note: "username"
            urls:
              profile: "https://probe.example.test/{handle_path}"
              search: "https://probe.example.test/search?q={query}"
            markers:
              not_found: ["No such user"]
              gate: ["登录后查看"]
              profile: ["profile-card"]
            dorks:
              - engine: probe_search
                label: "ProbeNet search"
                url: "{search_url}"
          - id: apinet
            name: ApiNet
            group: custom
            strategy: api_json
            display_name: "ApiNet"
            handle_note: "username"
            urls:
              profile: "https://apinet.example.test/u/{handle_path}"
              api: "https://apinet.example.test/api/users/{handle_enc}"
            api:
              require_field: "data.id"
              not_found_codes: [40401]
              gated_codes: [42901]
            dorks:
              - engine: apinet_search
                label: "ApiNet search"
                url: "https://apinet.example.test/search?q={query}"
      YAML

      config = build_config(config_dir)
      manifest = HongLing::Collectors::Social::Manifest.load_default(config: config)
      assert_equal 483, manifest.size
      facebook = manifest.find("Facebook")
      assert_equal "https://fb.example.test/{username}", facebook.url
      assert_equal "https://fb.example.test/find?q={query}", facebook.search_url
      assert facebook.manual_gated
      assert_nil manifest.find("GitHub")
      assert_equal "https://social.example.test/@{}", manifest.find("Mastodon Test").url

      platforms = HongLing::Collectors::CnSocial.platforms(config: config)
      keys = platforms.map(&:key)
      refute_includes keys, "xiaohongshu"
      %w[weibo linkhub probenet apinet].each { |key| assert_includes keys, key }
      assert_equal 21, keys.length

      weibo = platforms.find { |platform| platform.key == "weibo" }
      assert_equal "https://weibo.example.test/search?q=%E5%BC%A0%E4%B8%89", weibo.normalize_reference("张三")[:search_url]
      assert_equal "https://m.weibo.cn/api/container/getIndex?type=uid&value=1642904381", weibo.normalize_reference("1642904381")[:probe_url]

      registry = HongLing::Collectors::Registry.build_default(config: config)
      assert registry.find("cn_weibo")
      refute registry.find("cn_xiaohongshu")
      assert registry.find("custom_linkhub")
      assert registry.find("cn_probenet")
      assert registry.find("custom_apinet")
      refute registry.find("custom_linkhub").cn_social?
      assert registry.find("cn_probenet").cn_social?
      assert registry.cn_social.map(&:key).include?("probenet")
      refute registry.cn_social.map(&:key).include?("linkhub")
    end
  end

  def test_manual_gated_global_site_uses_configured_urls_and_dorks
    with_tmpdir do |dir|
      config_dir = File.join(dir, "cfg")
      FileUtils.mkdir_p(config_dir)
      File.write(File.join(config_dir, "platforms.yaml"), <<~YAML)
        platforms:
          - id: facebook
            search_url: "https://fb.example.test/find?q={query}"
            dorks:
              - engine: custom_portal
                label: "Custom portal"
                url: "https://portal.example.test/search?name={query}"
      YAML
      config = build_config(config_dir)
      site = HongLing::Collectors::Social::Manifest.load_default(config: config).find("Facebook")
      collector = HongLing::Collectors::Social::SiteCollector.new(site)
      http = FakeHttp.new { |_method, _url, _body| raise "manual_gated platform must not send HTTP requests" }
      result = result_from(collector, { type: "username", value: "alice" }, http: http, config: config).first

      assert_equal "GATED_MANUAL", result.status
      assert_equal "https://fb.example.test/find?q=alice", result.url
      assert_equal "https://www.facebook.com/alice", result.profile_url
      engines = result.dorks.map { |dork| dork["engine"] }
      assert_equal %w[platform_search custom_portal], engines
      assert_equal "https://portal.example.test/search?name=alice", result.dorks.last["url"]
    end
  end

  def test_explicit_platforms_file_replaces_config_dir_platforms_file
    with_tmpdir do |dir|
      config_dir = File.join(dir, "cfg")
      FileUtils.mkdir_p(config_dir)
      File.write(File.join(config_dir, "platforms.yaml"), <<~YAML)
        platforms:
          - id: ignored_site
            name: Ignored Site
            group: global
            url: "https://ignored.example.test/{}"
            url_main: "https://ignored.example.test/"
      YAML
      explicit = File.join(dir, "explicit_platforms.yaml")
      File.write(explicit, <<~YAML)
        platforms:
          - id: explicit_site
            name: Explicit Site
            group: global
            url: "https://explicit.example.test/{}"
            url_main: "https://explicit.example.test/"
            error_type: [status_code]
      YAML

      config = build_config(config_dir, data: { "platforms_file" => explicit })
      manifest = HongLing::Collectors::Social::Manifest.load_default(config: config)
      assert manifest.find("Explicit Site")
      assert_nil manifest.find("Ignored Site")

      missing = build_config(config_dir, data: { "platforms_file" => File.join(dir, "missing.yaml") })
      error = assert_raises(HongLing::ManifestError) { HongLing::Collectors::Platforms::Manifest.load(config: missing) }
      assert_includes error.message, "platforms file not found"
    end
  end

  def test_invalid_platforms_files_raise_clear_manifest_errors
    with_tmpdir do |dir|
      config_dir = File.join(dir, "cfg")
      FileUtils.mkdir_p(config_dir)
      File.write(File.join(config_dir, "platforms.yaml"), <<~YAML)
        platforms:
          - id: same
          - id: same
      YAML
      error = assert_raises(HongLing::ManifestError) { HongLing::Collectors::Platforms::Manifest.load(config: build_config(config_dir)) }
      assert_includes error.message, "duplicate platform id"

      File.write(File.join(config_dir, "platforms.yaml"), "platforms:\n  - name: Missing Id\n")
      error = assert_raises(HongLing::ManifestError) { HongLing::Collectors::Platforms::Manifest.load(config: build_config(config_dir)) }
      assert_includes error.message, "missing 'id'"

      File.write(File.join(config_dir, "platforms.yaml"), "platforms: [unterminated\n")
      error = assert_raises(HongLing::ManifestError) { HongLing::Collectors::Platforms::Manifest.load(config: build_config(config_dir)) }
      assert_includes error.message, "cannot parse platforms file"
    end
  end
end

class GenericPlatformTest < Minitest::Test
  def config_with(yaml, dir)
    config_dir = File.join(dir, "cfg")
    FileUtils.mkdir_p(config_dir)
    File.write(File.join(config_dir, "platforms.yaml"), yaml)
    build_config(config_dir)
  end

  def platform_from(yaml, key, dir)
    platforms = HongLing::Collectors::CnSocial.platforms(config: config_with(yaml, dir))
    platforms.find { |platform| platform.key == key }
  end

  def test_custom_link_only_platform_builds_links_and_dorks_without_probing
    with_tmpdir do |dir|
      platform = platform_from(<<~YAML, "linkhub", dir)
        platforms:
          - id: linkhub
            name: LinkHub
            group: custom
            strategy: link_only
            display_name: "LinkHub"
            urls:
              profile: "https://linkhub.example.test/u/{handle_path}"
              search: "https://linkhub.example.test/search?q={query}"
            dorks:
              - engine: hub_search
                label: "LinkHub search"
                url: "{search_url}"
              - engine: google
                label: "Google"
                query: 'site:linkhub.example.test "{username}"'
      YAML
      http = FakeHttp.new { |_method, _url, _body| raise "link_only platform must not probe" }
      result = result_from(platform, { type: "username", value: "@alice" }, http: http).first

      assert_equal "GATED_MANUAL", result.status
      assert_equal "linkhub_link_only", result.evidence["gate_reason"]
      assert_equal "platform", result.subcategory
      assert_equal %w[social custom linkhub], result.tags
      assert_equal "https://linkhub.example.test/u/alice", result.profile_url
      assert_equal "https://linkhub.example.test/search?q=alice", result.url
      refute result.raw_meta["probe_performed"]
      assert_empty http.requests
      assert_equal %w[hub_search google], result.dorks.map { |dork| dork["engine"] }
      assert result.dorks.last["url"].include?("site%3Alinkhub.example.test+%22alice%22")
    end
  end

  def test_generic_web_probe_found_gated_not_found_and_error_states
    with_tmpdir do |dir|
      platform = platform_from(<<~YAML, "probenet", dir)
        platforms:
          - id: probenet
            name: ProbeNet
            group: cn_social
            strategy: web_probe
            display_name: "ProbeNet"
            urls:
              profile: "https://probe.example.test/{handle_path}"
              search: "https://probe.example.test/search?q={query}"
            markers:
              not_found: ["No such user"]
              gate: ["登录后查看"]
              profile: ["profile-card"]
            dorks:
              - engine: probe_search
                label: "ProbeNet search"
                url: "{search_url}"
      YAML

      page = FakeHttp.new do |_method, url, _body|
        http_response(status: 200, url: url, body: '<html><head><title>Alice</title></head><body><div class="profile-card">ok</div></body></html>')
      end
      found = result_from(platform, { type: "username", value: "alice" }, http: page).first
      assert_equal "FOUND", found.status
      assert_equal "https://probe.example.test/alice", found.profile_url
      assert_equal "Alice", found.evidence["page_title"]
      assert_equal %w[social platform probenet], found.tags

      missing = FakeHttp.new { |_method, url, _body| http_response(status: 404, url: url) }
      assert_equal "NOT_FOUND", result_from(platform, { type: "username", value: "alice" }, http: missing).first.status

      marker_missing = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, body: "<html>No such user</html>") }
      missing_result = result_from(platform, { type: "username", value: "alice" }, http: marker_missing).first
      assert_equal "NOT_FOUND", missing_result.status
      assert_equal 200, missing_result.raw_meta["http_status"]
      assert_equal "https://probe.example.test/alice", missing_result.raw_meta["probe_url"]

      forbidden = FakeHttp.new { |_method, url, _body| http_response(status: 403, url: url) }
      gated = result_from(platform, { type: "username", value: "alice" }, http: forbidden).first
      assert_equal "GATED_MANUAL", gated.status
      assert_equal "probenet_gated", gated.evidence["gate_reason"]
      assert_equal "https://probe.example.test/search?q=alice", gated.url
      assert gated.raw_meta["probe_performed"]

      login_page = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, body: "<html><body>登录后查看</body></html>") }
      assert_equal "GATED_MANUAL", result_from(platform, { type: "username", value: "alice" }, http: login_page).first.status

      shell = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, body: "<html><div id=app></div></html>") }
      requires_manual = result_from(platform, { type: "username", value: "alice" }, http: shell).first
      assert_equal "GATED_MANUAL", requires_manual.status
      assert_equal "probenet_requires_manual_verification", requires_manual.evidence["gate_reason"]

      down = FakeHttp.new { |_method, url, _body| http_response(status: 503, url: url) }
      assert_equal "ERROR", result_from(platform, { type: "username", value: "alice" }, http: down).first.status
    end
  end

  def test_generic_api_json_found_not_found_gated_and_error_states
    with_tmpdir do |dir|
      platform = platform_from(<<~YAML, "apinet", dir)
        platforms:
          - id: apinet
            name: ApiNet
            group: custom
            strategy: api_json
            display_name: "ApiNet"
            urls:
              profile: "https://apinet.example.test/u/{handle_path}"
              api: "https://apinet.example.test/api/users/{handle_enc}"
            api:
              require_field: "data.id"
              not_found_codes: [40401]
              gated_codes: [42901]
            dorks:
              - engine: apinet_search
                label: "ApiNet search"
                url: "https://apinet.example.test/search?q={query}"
      YAML

      ok = FakeHttp.new do |_method, url, _body|
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" },
                      body: JSON.generate(code: 0, data: { id: "u1", login: "alice", name: "Alice" }))
      end
      found = result_from(platform, { type: "username", value: "alice" }, http: ok).first
      assert_equal "FOUND", found.status
      assert_equal "https://apinet.example.test/u/alice", found.profile_url
      assert_equal "https://apinet.example.test/api/users/alice", found.url
      assert_equal "u1", found.evidence["id"]
      assert_equal "alice", found.evidence["login"]
      assert_equal "Alice", found.evidence["name"]

      not_found = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":40401,"message":"missing"}') }
      missing = result_from(platform, { type: "username", value: "alice" }, http: not_found).first
      assert_equal "NOT_FOUND", missing.status
      assert_equal 40401, missing.evidence["api_code"]

      empty = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":0,"data":{}}') }
      missing_field = result_from(platform, { type: "username", value: "alice" }, http: empty).first
      assert_equal "NOT_FOUND", missing_field.status
      assert_equal "data.id", missing_field.evidence["missing_field"]

      limited = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":42901,"message":"rate limited"}') }
      gated = result_from(platform, { type: "username", value: "alice" }, http: limited).first
      assert_equal "GATED_MANUAL", gated.status
      assert_equal "apinet_api_gated", gated.evidence["gate_reason"]

      http429 = FakeHttp.new { |_method, url, _body| http_response(status: 429, url: url) }
      assert_equal "GATED_MANUAL", result_from(platform, { type: "username", value: "alice" }, http: http429).first.status

      bad_json = FakeHttp.new { |_method, url, _body| http_response(status: 200, url: url, body: "<html>not json</html>") }
      assert_equal "ERROR", result_from(platform, { type: "username", value: "alice" }, http: bad_json).first.status

      down = FakeHttp.new { |_method, url, _body| http_response(status: 500, url: url) }
      assert_equal "ERROR", result_from(platform, { type: "username", value: "alice" }, http: down).first.status
    end
  end
end
