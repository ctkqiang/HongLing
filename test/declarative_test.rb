# frozen_string_literal: true

require "test_helper"

class DeclarativeCollectorTest < Minitest::Test
  def sample_yaml
    <<~YAML
      name: hackernews_mentions
      category: public_code
      enabled: true
      passive: true
      description:
        en: "Hacker News stories matching the username via the public Algolia API"
        zh: "通过公开 Algolia API 检索与用户名相关的 Hacker News 帖子"
      inputs: [username]
      method: GET
      url: "https://hn.algolia.test/api/v1/search?query={{username}}&tags=story"
      headers:
        Accept: application/json
      response:
        format: json
        items_path: hits
        mappings:
          title: title
          url: url
          evidence: author
        profile_url_template: "https://news.ycombinator.com/item?id={{objectID}}"
        title_template: "HN: {{title}}"
        found_if:
          field: objectID
          exists: true
      confidence: 0.7
      max_results: 2
      dorks:
        - engine: google
          label: Google
          url: "https://www.google.com/search?q=site%3Anews.ycombinator.com+%22{{target}}%22"
    YAML
  end

  def build_collector(dir, yaml = sample_yaml, filename: "hn.yaml")
    path = File.join(dir, filename)
    File.write(path, yaml)
    HongLing::Collectors::DeclarativeCollector.load_file(path).first
  end

  def test_loader_parses_yaml_and_rejects_invalid_specs
    with_tmpdir do |dir|
      c = build_collector(dir)
      assert_equal "hackernews_mentions", c.name
      assert_equal "public_code", c.category
      assert_equal %i[username], c.inputs
      assert_includes c.description("zh"), "Algolia"
      assert_includes c.description("en"), "Hacker News"

      errors = []
      errors << build_collector(dir, "name: bad\ncategory: unknown\ninputs: [username]\nurl: https://x.test\n", filename: "bad1.yaml") rescue errors << $!
      errors << build_collector(dir, "name: bad\ncategory: public_code\ninputs: [phone]\nurl: https://x.test\n", filename: "bad2.yaml") rescue errors << $!
      errors << build_collector(dir, "name: bad\ncategory: public_code\npassive: false\ninputs: [username]\nurl: https://x.test\n", filename: "bad3.yaml") rescue errors << $!
      errors << build_collector(dir, "name: bad\ncategory: public_code\nmethod: POST\ninputs: [username]\nurl: https://x.test\n", filename: "bad4.yaml") rescue errors << $!
      assert_equal 4, errors.count { |error| error.is_a?(HongLing::ManifestError) }
    end
  end

  def test_json_response_maps_items_filters_and_caps_results
    with_tmpdir do |dir|
      c = build_collector(dir)
      http = FakeHttp.new do |_method, url, _body|
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(
          "hits" => [
            { "objectID" => "1", "title" => "First", "url" => "https://example.test/a", "author" => "blue" },
            { "objectID" => nil, "title" => "Skipped", "url" => "https://example.test/x", "author" => "nobody" },
            { "objectID" => "2", "title" => "Second", "url" => nil, "author" => "blue" },
            { "objectID" => "3", "title" => "Third", "url" => "https://example.test/c", "author" => "blue" }
          ]
        ))
      end
      results = result_from(c, { type: "username", value: "blue" }, http: http)
      assert_equal 2, results.size
      first = results.first
      assert_equal "FOUND", first.status
      assert_equal "HN: First", first.title
      assert_equal "https://example.test/a", first.profile_url
      assert_equal "https://news.ycombinator.com/item?id=1", first.url
      assert_equal "blue", first.evidence["fields"]["evidence"]
      assert_equal "https://hn.algolia.test/api/v1/search?query=blue&tags=story", http.requests.first[:url]
      assert_equal "declarative:hackernews_mentions", first.source
      assert_equal 0.7, first.confidence
      second = results.last
      assert_equal "https://news.ycombinator.com/item?id=2", second.profile_url
      assert_equal "HN: Second", second.title
    end
  end

  def test_no_matching_items_is_not_found_and_http_states_are_mapped
    with_tmpdir do |dir|
      c = build_collector(dir)
      empty = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: '{"hits":[]}') }
      result = result_from(c, { type: "username", value: "blue" }, http: empty).first
      assert_equal "NOT_FOUND", result.status

      missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
      assert_equal "NOT_FOUND", result_from(c, { type: "username", value: "blue" }, http: missing).first.status

      gated_http = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
      gated = result_from(c, { type: "username", value: "blue" }, http: gated_http).first
      assert_equal "GATED_MANUAL", gated.status
      assert_includes gated.dorks.first["url"], "site%3Anews.ycombinator.com"

      failed = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
      assert_equal "ERROR", result_from(c, { type: "username", value: "blue" }, http: failed).first.status

      bad_json = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>oops</html>") }
      assert_equal "ERROR", result_from(c, { type: "username", value: "blue" }, http: bad_json).first.status
    end
  end

  def test_text_format_and_directory_loading
    with_tmpdir do |dir|
      File.write(File.join(dir, "text.yml"), <<~YAML)
        name: plain_text_probe
        category: archives
        inputs: [domain]
        url: "https://text.test/{{domain}}"
        response:
          format: text
          must_contain_any: ["archived", "snapshot"]
          title_template: "Has snapshot: {{target}}"
          profile_url_template: "https://text.test/view/{{domain}}"
      YAML
      File.write(File.join(dir, "disabled.yml"), "name: off\ncategory: archives\nenabled: false\ninputs: [domain]\nurl: https://off.test\n")
      collectors = HongLing::Collectors::DeclarativeCollector.load_dir(dir)
      assert_equal 1, collectors.size
      c = collectors.first
      http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "an archived page") }
      found = result_from(c, { type: "domain", value: "example.com" }, http: http).first
      assert_equal "FOUND", found.status
      assert_equal "Has snapshot: example.com", found.title
      assert_equal "https://text.test/view/example.com", found.profile_url

      http_miss = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "nothing") }
      assert_equal "NOT_FOUND", result_from(c, { type: "domain", value: "example.com" }, http: http_miss).first.status
    end
  end

  def test_registry_loads_directory_and_records_broken_files
    with_tmpdir do |dir|
      File.write(File.join(dir, "good.yaml"), sample_yaml)
      File.write(File.join(dir, "broken.yaml"), "name: broken\ncategory: nope\ninputs: [username]\nurl: https://x.test\n")
      registry = HongLing::Collectors::Registry.new.load_declarative(dir)
      assert_equal 1, registry.declarative.size
      assert_equal 1, registry.errors.size
      assert_raises(HongLing::ManifestError) { registry.register(registry.all.first) }
    end
  end
end
