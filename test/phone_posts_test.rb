# frozen_string_literal: true

require "test_helper"
require "csv"

# 离线电话号码规范化、元数据解析与收集器测试：覆盖中国大陆手机/座机、国际 E.164 与非法输入。
class PhoneNumberTest < Minitest::Test
  def test_normalises_chinese_mobile_variants
    expected = "+8613800138000"
    [
      "13800138000", "138-0013-8000", "138 0013 8000", "8613800138000",
      "+86 13800138000", "+86 (138) 0013-8000", "0086 13800138000", "＋８６１３８００１３８０００",
      "１３８００１３８０００"
    ].each do |input|
      assert_equal expected, HongLing::Services::PhoneNumber.normalize(input), "input: #{input}"
    end
  end

  def test_normalises_chinese_landlines_with_and_without_leading_zero
    assert_equal "+861012345678", HongLing::Services::PhoneNumber.normalize("010-12345678")
    assert_equal "+861012345678", HongLing::Services::PhoneNumber.normalize("+86 10 12345678")
    assert_equal "+861012345678", HongLing::Services::PhoneNumber.normalize("86-10-12345678")
    assert_equal "+861012345678", HongLing::Services::PhoneNumber.normalize("+86 010 12345678")
    assert_equal "+8675512345678", HongLing::Services::PhoneNumber.normalize("860755-12345678")
    assert_equal "+8675512345678", HongLing::Services::PhoneNumber.normalize("0755-12345678")
    assert_equal "+862112345678", HongLing::Services::PhoneNumber.normalize("021 12345678")
    assert_equal "+86101234567", HongLing::Services::PhoneNumber.normalize("010-1234567")
  end

  def test_normalises_international_e164_numbers
    cases = {
      "+1 415 555 0100" => "+14155550100", "001 415 555 0100" => "+14155550100",
      "0044 20 7946 0958" => "+442079460958", "+81 3-1234-5678" => "+81312345678",
      "+852 2123 4567" => "+85221234567", "+886 912 345 678" => "+886912345678",
      "+49 30 123456" => "+4930123456", "+65 6123 4567" => "+6561234567"
    }
    cases.each { |input, expected| assert_equal expected, HongLing::Services::PhoneNumber.normalize(input), "input: #{input}" }
  end

  def test_rejects_invalid_numbers_and_unknown_calling_codes
    invalid = [
      nil, "", "   ", "abc", "123", "010-12", "+999 1234567890", "+86 12345678901",
      "+86 1380013800", "+86 013800138000", "010-123456789", "+44 20", "++8613800138000", "13800138000 ext 9",
      "+123456789012345678"
    ]
    invalid.each { |input| assert_nil HongLing::Services::PhoneNumber.normalize(input), "input: #{input.inspect}" }
  end

  def test_analyses_chinese_mobile_carrier_type_and_region
    mobile = HongLing::Services::PhoneNumber.analyze("13800138000")
    assert_equal "+8613800138000", mobile["e164"]
    assert_equal true, mobile["valid"]
    assert_equal "+86", mobile["country_code"]
    assert_equal "CN", mobile["iso2"]
    assert_equal "China", mobile["country"]
    assert_equal "中国", mobile["country_zh"]
    assert_equal "mobile", mobile["line_type"]
    assert_equal "China Mobile", mobile["carrier"]
    assert_equal "中国移动", mobile["carrier_zh"]
    assert_equal "138", mobile["mobile_prefix"]
    assert_equal "13800138000", mobile["national_number"]

    assert_equal "中国联通", HongLing::Services::PhoneNumber.analyze("13012345678")["carrier_zh"]
    assert_equal "中国电信", HongLing::Services::PhoneNumber.analyze("13312345678")["carrier_zh"]
    assert_equal "中国广电", HongLing::Services::PhoneNumber.analyze("19212345678")["carrier_zh"]
    assert_equal "虚拟运营商", HongLing::Services::PhoneNumber.analyze("17012345678")["carrier_zh"]
  end

  def test_analyses_chinese_landline_city_and_international_metadata
    landline = HongLing::Services::PhoneNumber.analyze("0755-12345678")
    assert_equal "landline", landline["line_type"]
    assert_equal "0755", landline["area_code"]
    assert_equal "Shenzhen", landline["city"]
    assert_equal "深圳", landline["city_zh"]

    beijing = HongLing::Services::PhoneNumber.analyze("+86 10 12345678")
    assert_equal "010", beijing["area_code"]
    assert_equal "Beijing", beijing["city"]

    uk = HongLing::Services::PhoneNumber.analyze("+44 20 7946 0958")
    assert_equal "+442079460958", uk["e164"]
    assert_equal "+44", uk["country_code"]
    assert_equal "GB", uk["iso2"]
    assert_equal "United Kingdom", uk["country"]
    assert_equal "international", uk["line_type"]
    assert_equal "2079460958", uk["national_number"]

    japan = HongLing::Services::PhoneNumber.analyze("+81 3-1234-5678")
    assert_equal "日本", japan["country_zh"]
    assert_nil HongLing::Services::PhoneNumber.analyze("not-a-phone")
  end

  def test_seed_normalises_phone_keeps_identity_and_rejects_invalid_value
    mobile = HongLing::Models::Seed.new(phone: "138-0013-8000")
    intl = HongLing::Models::Seed.new(phone: "+86 13800138000")
    assert_equal "+8613800138000", mobile.phone
    assert_equal "phone=+8613800138000", mobile.summary
    assert_equal mobile.identity_key, intl.identity_key
    assert_equal "+8613800138000", mobile.canonical_h["phone"]
    restored = HongLing::Models::Seed.from_h(mobile.to_h)
    assert_equal mobile.phone, restored.phone

    error = assert_raises(HongLing::InvalidSeedError) { HongLing::Models::Seed.new(phone: "abc") }
    assert_equal :phone, error.field
    assert_equal "abc", error.value
  end

  def test_phone_collector_is_strictly_offline_and_localises_title_and_links
    collector = HongLing::Collectors::Registry.build_default.find("phone_intel")
    refute_nil collector
    assert_equal "phone_metadata", collector.category
    assert_equal %i[phone], collector.inputs
    http = FakeHttp.new { |_m, _url, _b| raise "phone_intel must not perform any network request" }

    english = result_from(collector, { type: "phone", value: "+8613800138000" }, http: http, locale: "en").first
    assert_equal "FOUND", english.status
    assert_equal "phone_info", english.kind
    assert_equal "China Mobile · mobile · +8613800138000", english.title
    assert_equal "China Mobile", english.evidence["carrier"]
    assert_equal "mobile", english.evidence["line_type"]
    assert_equal false, english.raw_meta["probe_performed"]
    assert_empty http.requests
    engines = english.dorks.map { |dork| dork["engine"] }
    assert_equal %w[baidu bing sogou google whatsapp truecaller], engines
    assert_includes english.dorks.map { |dork| dork["url"] }, "https://wa.me/8613800138000"
    assert_includes english.dorks.map { |dork| dork["url"] }, "https://www.truecaller.com/search/cn/8613800138000"

    chinese = result_from(collector, { type: "phone", value: "0755-12345678" }, http: http, locale: "zh").first
    assert_equal "FOUND", chinese.status
    assert_equal "座机 · 深圳 · +8675512345678", chinese.title
    assert_equal "中国", chinese.evidence["country_zh"]
    assert_equal "Shenzhen", chinese.evidence["city"]

    international = result_from(collector, { type: "phone", value: "+1 415 555 0100" }, http: http, locale: "en").first
    assert_equal "United States / Canada (NANP) · +14155550100", international.title
    assert_equal %w[google bing duckduckgo whatsapp truecaller], international.dorks.map { |dork| dork["engine"] }
    assert_includes international.dorks.map { |dork| dork["url"] }, "https://www.truecaller.com/search/us/14155550100"
  end

  def test_phone_graph_node_keeps_offline_metadata_and_dot_colour
    collector = HongLing::Collectors::PhoneMetadata::Intel.new
    http = FakeHttp.new { |_m, _url, _b| raise "phone_intel must not touch the network" }
    result = result_from(collector, { type: "phone", value: "0755-12345678" }, http: http).first
    seed = HongLing::Models::Seed.new(phone: "0755-12345678")
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: [result]).build
    node = graph.node("phone:+8675512345678")
    refute_nil node
    assert_equal "Phone", node.type
    assert_equal true, node.attributes["seed"]
    assert_equal "Shenzhen", node.attributes["city"]
    assert_equal "landline", node.attributes["line_type"]
    assert_equal "phone_intel", node.attributes["source"]
    assert_includes graph.to_dot, "Phone"
    assert_includes graph.to_dot, "phone:+8675512345678"
    assert_includes graph.to_dot, "fillcolor=\"#fb7185\""
  end

  def test_phone_collector_reports_invalid_number_as_error_without_network
    collector = HongLing::Collectors::PhoneMetadata::Intel.new
    http = FakeHttp.new { |_m, _url, _b| raise "phone_intel must not touch the network" }
    result = result_from(collector, { type: "phone", value: "+999 123456" }, http: http).first
    assert_equal "ERROR", result.status
    assert_equal "phone", result.kind
    assert_equal "invalid phone number", result.evidence["error"]
    assert_empty http.requests
  end

  def test_cli_phone_scan_writes_metadata_graph_and_next_steps
    with_tmpdir do |dir|
      env = { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
      out_dir = File.join(dir, "out")
      status, out, err = capture_cli([
        "--lang", "en", "--no-color", "scan", "--phone", "13800138000", "--categories", "phone_metadata",
        "--output", "json,md", "--out-dir", out_dir
      ], env: env)
      assert_equal 0, status, "stdout:\n#{out}\nstderr:\n#{err}"
      assert_includes out, "FOUND (1)"
      assert_includes out, "China Mobile"
      files = Dir.glob(File.join(out_dir, "hongling-*.json"))
      assert_equal 1, files.length
      payload = JSON.parse(File.read(files.first))
      assert_equal "+8613800138000", payload["run"]["seed"]["phone"]
      result = payload["results"].find { |entry| entry["category"] == "phone_metadata" }
      assert_equal "phone_info", result["kind"]
      assert_equal "China Mobile", result["evidence"]["carrier"]
      assert_equal "手机", result["evidence"]["line_type_zh"]
      phone_node = payload["graph"]["nodes"].find { |node| node["type"] == "Phone" }
      assert_equal "phone:+8613800138000", phone_node["id"]
      assert_equal true, phone_node["attributes"]["seed"]
      assert_equal ["Telephone Numbers"], payload["next_steps"].map { |step| step["category"] }

      md = File.read(files.first.sub(/\.json\z/, ".md"))
      assert_includes md, "China Mobile"
      assert_includes md, "Telephone Numbers"
    end
  end
end

# 最近 5 条公开动态抓取器测试：只使用各平台公开 JSON 端点，并验证数量上限、字段与失败降级。
class RecentPostsTest < Minitest::Test
  def test_recent_posts_helper_bounds_list_and_ignores_invalid_shapes
    result = HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", title: "x", evidence: {
        "recent_posts" => (1..7).map { |index| { "platform" => "github", "title" => "post #{index}" } }
      }
    )
    assert_equal 5, HongLing::Services::RecentPosts.for_result(result).length
    assert_empty HongLing::Services::RecentPosts.for_result(HongLing::Models::Result.new(status: "FOUND", title: "x", evidence: {}))
    assert_empty HongLing::Services::RecentPosts.for_result(HongLing::Models::Result.new(status: "FOUND", title: "x", evidence: { "recent_posts" => "bad" }))
  end

  def test_github_events_maps_types_commits_and_caps_at_five
    events = (1..7).map do |index|
      {
        "type" => index == 1 ? "PushEvent" : "WatchEvent", "created_at" => "2026-12-#{20 - index}T10:00:00Z",
        "repo" => { "name" => "blue/demo" },
        "payload" => index == 1 ? { "commits" => [{ "message" => "first line\n\nbody" }] } : { "action" => "started" }
      }
    end
    http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "/users/blue/events/public?per_page=5"
      http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(events))
    end
    posts = HongLing::Services::RecentPosts.github(http, "blue")
    assert_equal 5, posts.length
    first = posts.first
    assert_equal "github", first["platform"]
    assert_equal "PushEvent", first["type"]
    assert_equal "pushed to blue/demo", first["title"]
    assert_equal "first line", first["summary"]
    assert_equal "https://github.com/blue/demo", first["url"]
    assert_equal "2026-12-19T10:00:00Z", first["published_at"]
    assert_equal "starred blue/demo", posts[1]["title"]
  end

  def test_weibo_bilibili_hacker_news_and_reddit_posts
    weibo_cards = (1..6).map do |index|
      { "mblog" => {
        "id" => (500 + index).to_s, "bid" => "B#{index}", "text" => "微博 <a href=\"/x\">#话题#</a> #{index}",
        "created_at" => "2026-12-20T0#{index}:00:00Z", "reposts_count" => index, "comments_count" => index + 1, "attitudes_count" => index + 2
      } }
    end
    weibo_http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "containerid=10760312345"
      http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(data: { cards: weibo_cards }))
    end
    weibo = HongLing::Services::RecentPosts.weibo(weibo_http, "12345")
    assert_equal 5, weibo.length
    assert_equal "weibo", weibo.first["platform"]
    assert_equal "微博 #话题# 1", weibo.first["title"]
    assert_equal "https://weibo.com/12345/B1", weibo.first["url"]
    assert_equal 3, weibo.first["stats"]["likes"]

    videos = (1..6).map do |index|
      { "bvid" => "BV#{index}", "aid" => 100 + index, "title" => "视频 #{index}", "description" => "<b>desc</b> #{index}", "created" => 1_797_700_000 + index, "play" => index * 10, "comment" => index }
    end
    bili_http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "mid=42&ps=5&pn=1&order=pubdate"
      http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(data: { list: { vlist: videos } }))
    end
    bili = HongLing::Services::RecentPosts.bilibili(bili_http, "42")
    assert_equal 5, bili.length
    assert_equal "bilibili", bili.first["platform"]
    assert_equal "视频 1", bili.first["title"]
    assert_equal "desc 1", bili.first["summary"]
    assert_equal "https://www.bilibili.com/video/BV1", bili.first["url"]
    assert_match(/\A2026-/, bili.first["published_at"])
    assert_equal 10, bili.first["stats"]["views"]

    hits = (1..6).map do |index|
      { "objectID" => index.to_s, "title" => index.odd? ? "Story #{index}" : "", "story_title" => "Parent #{index}",
        "comment_text" => "<i>comment</i> #{index}", "url" => index.odd? ? "https://example.test/#{index}" : nil,
        "created_at" => "2026-12-20T0#{index}:00:00Z", "_tags" => [index.odd? ? "story" : "comment"], "points" => index, "num_comments" => index }
    end
    hn_http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "tags=author_blue&hitsPerPage=5"
      http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(hits: hits))
    end
    hn = HongLing::Services::RecentPosts.hacker_news(hn_http, "blue")
    assert_equal 5, hn.length
    assert_equal "hacker_news", hn.first["platform"]
    assert_equal "Story 1", hn.first["title"]
    assert_equal "https://example.test/1", hn.first["url"]
    assert_equal "Parent 2", hn[1]["title"]
    assert_equal "https://news.ycombinator.com/item?id=2", hn[1]["url"]

    children = (1..6).map do |index|
      { "data" => {
        "title" => "Reddit post #{index}", "selftext" => "<p>body #{index}</p>", "permalink" => "/r/test/comments/#{index}/post/",
        "created_utc" => 1_797_700_000 + index, "score" => index * 2, "num_comments" => index
      } }
    end
    reddit_http = FakeHttp.new do |_m, url, _b|
      assert_includes url, "/user/blue/submitted.json?limit=5"
      http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(data: { children: children }))
    end
    reddit = HongLing::Services::RecentPosts.reddit(reddit_http, "blue")
    assert_equal 5, reddit.length
    assert_equal "reddit", reddit.first["platform"]
    assert_equal "Reddit post 1", reddit.first["title"]
    assert_equal "body 1", reddit.first["summary"]
    assert_equal "https://www.reddit.com/r/test/comments/1/post/", reddit.first["url"]
    assert_equal 2, reddit.first["stats"]["score"]
  end

  def test_recent_posts_failures_return_empty_without_raising
    http = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url, body: "rate limited") }
    assert_empty HongLing::Services::RecentPosts.github(http, "blue")
    assert_empty HongLing::Services::RecentPosts.weibo(http, "12345")
    assert_empty HongLing::Services::RecentPosts.bilibili(http, "42")
    assert_empty HongLing::Services::RecentPosts.hacker_news(http, "blue")
    assert_empty HongLing::Services::RecentPosts.reddit(http, "blue")

    broken = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: "{not json") }
    assert_empty HongLing::Services::RecentPosts.github(broken, "blue")
    assert_empty HongLing::Services::RecentPosts.weibo(FakeHttp.new { |_m, _url, _b| raise HongLing::HttpError, "boom" }, "12345")
  end

  def test_github_weibo_and_bilibili_collectors_attach_recent_posts
    github = HongLing::Collectors::PublicCode::Github.new
    events = [{ "type" => "WatchEvent", "created_at" => "2026-12-19T10:00:00Z", "repo" => { "name" => "blue/demo" }, "payload" => {} }]
    github_http = FakeHttp.new do |_m, url, _b|
      if url.include?("/events/public")
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(events))
      elsif url.match?(%r{/users/blue/repos})
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: "[]")
      else
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate("login" => "blue", "html_url" => "https://github.com/blue", "public_repos" => 0))
      end
    end
    github_result = result_from(github, { type: "username", value: "blue" }, http: github_http).first
    assert_equal "FOUND", github_result.status
    assert_equal "starred blue/demo", github_result.evidence["recent_posts"].first["title"]
    assert_includes github_http.requests.map { |request| request[:url] }, "https://api.github.com/users/blue/events/public?per_page=5"

    weibo = HongLing::Collectors::CnSocial::Weibo.new
    weibo_http = FakeHttp.new do |_m, url, _b|
      if url.include?("containerid=107603")
        cards = [{ "mblog" => { "id" => "9", "bid" => "B9", "text" => "最新微博", "created_at" => "2026-12-20T00:00:00Z" } }]
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(data: { cards: cards }))
      else
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(ok: 1, data: { userInfo: { id: 1642904381, screen_name: "测试用户" } }))
      end
    end
    weibo_result = result_from(weibo, { type: "username", value: "1642904381" }, http: weibo_http).first
    assert_equal "FOUND", weibo_result.status
    assert_equal "最新微博", weibo_result.evidence["recent_posts"].first["title"]
    assert_equal "https://weibo.com/1642904381/B9", weibo_result.evidence["recent_posts"].first["url"]

    bili = HongLing::Collectors::CnSocial::Bilibili.new
    bili_http = FakeHttp.new do |_m, url, _b|
      if url.include?("/x/space/arc/search")
        vlist = [{ "bvid" => "BV9", "aid" => 9, "title" => "最新视频", "description" => "简介", "created" => 1_797_700_000, "play" => 10, "comment" => 1 }]
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(data: { list: { vlist: vlist } }))
      else
        card = JSON.generate(code: 0, data: { card: { mid: "2", name: "碧诗", fans: 100 } })
        http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: card)
      end
    end
    bili_result = result_from(bili, { type: "username", value: "2" }, http: bili_http).first
    assert_equal "FOUND", bili_result.status
    assert_equal "最新视频", bili_result.evidence["recent_posts"].first["title"]
    assert_equal "https://www.bilibili.com/video/BV9", bili_result.evidence["recent_posts"].first["url"]
  end

  def test_reddit_and_hacker_news_site_collectors_attach_recent_posts
    reddit_site = HongLing::Collectors::Social::Manifest.build_site("Reddit", "url" => "https://www.reddit.com/user/{}", "urlMain" => "https://www.reddit.com/", "errorType" => "status_code")
    reddit_http = FakeHttp.new do |method, url, _b|
      if url.include?("/submitted.json")
        payload = { "data" => { "children" => [{ "data" => { "title" => "Hello Reddit", "selftext" => "body", "permalink" => "/r/test/comments/1/hello/", "created_utc" => 1_797_700_000, "score" => 3 } }] } }
        http_response(status: 200, url: url, method: method, headers: { "content-type" => "application/json" }, body: JSON.generate(payload))
      else
        http_response(status: 200, url: url, method: method)
      end
    end
    reddit_result = result_from(HongLing::Collectors::Social::SiteCollector.new(reddit_site), { type: "username", value: "blue" }, http: reddit_http).first
    assert_equal "FOUND", reddit_result.status
    assert_equal "Hello Reddit", reddit_result.evidence["recent_posts"].first["title"]
    assert_equal "https://www.reddit.com/r/test/comments/1/hello/", reddit_result.evidence["recent_posts"].first["url"]

    hn_site = HongLing::Collectors::Social::Manifest.build_site("Hacker News", "url" => "https://news.ycombinator.com/user?id={}", "urlMain" => "https://news.ycombinator.com/", "errorType" => "message", "errorMsg" => "No such user")
    hn_http = FakeHttp.new do |method, url, _b|
      if url.include?("hn.algolia.com")
        hits = [{ "objectID" => "77", "title" => "Show HN: Test", "url" => "https://example.test/hn", "created_at" => "2026-12-20T00:00:00Z", "_tags" => ["story"], "points" => 5 }]
        http_response(status: 200, url: url, method: method, headers: { "content-type" => "application/json" }, body: JSON.generate(hits: hits))
      else
        http_response(status: 200, url: url, method: method, body: "<html>blue's profile</html>")
      end
    end
    hn_result = result_from(HongLing::Collectors::Social::SiteCollector.new(hn_site), { type: "username", value: "blue" }, http: hn_http).first
    assert_equal "FOUND", hn_result.status
    assert_equal "Show HN: Test", hn_result.evidence["recent_posts"].first["title"]
    assert_includes hn_http.requests.map { |request| request[:url] }, "https://hn.algolia.com/api/v1/search_by_date?tags=author_blue&hitsPerPage=5"
  end
end

# 最近动态在结果详情、Markdown/终端报告与 MCP 压缩发现中的展示测试。
class RecentPostsPresentationTest < Minitest::Test
  def build_outcome
    seed = HongLing::Models::Seed.new(username: "blue")
    posts = (1..6).map do |index|
      {
        "platform" => "github", "type" => "PushEvent", "title" => "pushed to blue/demo #{index}",
        "summary" => "commit message #{index}", "url" => "https://github.com/blue/demo/commit/#{index}",
        "published_at" => "2026-12-1#{index}T10:00:00Z"
      }
    end
    result = HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "github_api", category: "public_code", platform: "github",
      target_type: "username", target_value: "blue", title: "blue", profile_url: "https://github.com/blue",
      url: "https://api.github.com/users/blue", confidence: 0.97, evidence: { "login" => "blue", "recent_posts" => posts }
    )
    run = HongLing::Models::Run.new(
      id: "run_20261220T010000Z_posts1", started_at: Time.utc(2026, 12, 20, 1, 0, 0), finished_at: Time.utc(2026, 12, 20, 1, 0, 5),
      status: "completed", locale: "en", seed: seed, categories: ["username"], options: {}
    )
    outcome = HongLing::Pipeline::Outcome.new(
      run: run, results: [result], graph: HongLing::Models::Graph.new, diff: HongLing::Pipeline::Diff.between([], [result]),
      correlations: {}, previous_run: nil, categories: ["username"], reports: {}
    )
    run.summary = outcome.counts.merge("new_findings" => 1)
    outcome
  end

  def test_markdown_and_terminal_reports_show_latest_five_posts
    outcome = build_outcome
    markdown = HongLing::Report::MarkdownReport.new(outcome, generated_at: Time.utc(2026, 12, 20, 2, 0, 0)).render
    assert_includes markdown, "## Recent social posts (latest 5 per platform)"
    assert_includes markdown, "### github · blue"
    assert_includes markdown, "1. [pushed to blue/demo 1](https://github.com/blue/demo/commit/1) `2026-12-11 · PushEvent` — commit message 1"
    assert_includes markdown, "5. [pushed to blue/demo 5]"
    refute_includes markdown, "pushed to blue/demo 6"

    terminal = HongLing::Report::TerminalReport.new(theme: HongLing::UI::Theme.new(io: StringIO.new, color: false), lang: "en").render(outcome)
    plain = HongLing::UI::Theme.strip_ansi(terminal)
    assert_includes plain, "Recent social posts (latest 5 per platform)"
    assert_includes plain, "github · blue"
    assert_includes plain, "pushed to blue/demo 1"
    assert_includes plain, "https://github.com/blue/demo/commit/1"
    refute_includes plain, "pushed to blue/demo 6"
  end

  def test_mcp_compact_finding_exposes_recent_posts_and_phone_evidence
    outcome = build_outcome
    tools = HongLing::MCP::Tools.new(env: {}, lang: "en")
    compact = tools.send(:compact_finding, outcome.results.first)
    assert_equal 5, compact["recent_posts"].length
    assert_equal "pushed to blue/demo 1", compact["recent_posts"].first["title"]
    assert_equal "commit message 1", compact["recent_posts"].first["summary"]
    refute compact["evidence"].key?("recent_posts")

    phone = HongLing::Models::Result.new(
      status: "FOUND", kind: "phone_info", source: "phone_intel", category: "phone_metadata", platform: "phone",
      target_type: "phone", target_value: "+8613800138000", title: "China Mobile · mobile · +8613800138000", confidence: 0.95,
      evidence: { "e164" => "+8613800138000", "country" => "China", "carrier" => "China Mobile", "line_type" => "mobile" }
    )
    phone_compact = tools.send(:compact_finding, phone)
    assert_equal "+8613800138000", phone_compact["evidence"]["e164"]
    assert_equal "China Mobile", phone_compact["evidence"]["carrier"]
  end

  def test_json_and_csv_keep_recent_posts_evidence
    outcome = build_outcome
    payload = HongLing::Report::JsonReport.build(outcome)
    posts = payload["results"].first["evidence"]["recent_posts"]
    assert_equal 6, posts.length
    csv = CSV.parse(HongLing::Report::CsvReport.render(outcome), headers: true)
    csv_posts = JSON.parse(csv.first["evidence"])["recent_posts"]
    assert_equal 6, csv_posts.length
    assert_equal "pushed to blue/demo 1", csv_posts.first["title"]
  end
end
