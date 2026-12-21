# frozen_string_literal: true

require "test_helper"

# 实时情报流服务的离线 fixture：Google News RSS、USGS 地震 GeoJSON 与 Hacker News 首页 JSON。
module LiveFeedFixtures
  GOOGLE_WORLD_RSS = <<~XML
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>Top stories - Google News</title>
    <item><title>Global summit opens in Singapore - Reuters</title><link>https://news.google.com/rss/articles/world-1</link><pubDate>Mon, 21 Dec 2026 10:28:00 +0000</pubDate><source url="https://www.reuters.com">Reuters</source></item>
    <item><title>Markets rally after rate pause signal - Financial Times</title><link>https://news.google.com/rss/articles/world-2</link><pubDate>Mon, 21 Dec 2026 10:10:00 +0000</pubDate><source url="https://www.ft.com">Financial Times</source></item>
    </channel></rss>
  XML

  GOOGLE_CYBER_RSS = <<~XML
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>cyber - Google News</title>
    <item><title>Critical zero-day exploited in VPN appliances - BleepingComputer</title><link>https://news.google.com/rss/articles/cyber-1</link><pubDate>Mon, 21 Dec 2026 10:25:00 +0000</pubDate><source url="https://www.bleepingcomputer.com">BleepingComputer</source></item>
    </channel></rss>
  XML

  USGS_GEOJSON = {
    "type" => "FeatureCollection",
    "features" => [
      {
        "id" => "quake-1",
        "properties" => {
          "mag" => 5.2, "place" => "45 km SSW of Example City", "time" => Time.utc(2026, 12, 21, 10, 15, 0).to_i * 1000,
          "url" => "https://earthquake.usgs.gov/earthquakes/eventpage/quake-1",
          "tsunami" => 0, "title" => "M 5.2 - 45 km SSW of Example City"
        },
        "geometry" => { "type" => "Point", "coordinates" => [120.1, -8.2, 10.0] }
      },
      {
        "id" => "quake-2",
        "properties" => {
          "mag" => 4.1, "place" => "10 km E of Another Town", "time" => Time.utc(2026, 12, 21, 9, 50, 0).to_i * 1000,
          "url" => "https://earthquake.usgs.gov/earthquakes/eventpage/quake-2",
          "tsunami" => 1, "title" => "M 4.1 - 10 km E of Another Town"
        },
        "geometry" => { "type" => "Point", "coordinates" => [-70.0, -30.0, 22.5] }
      }
    ]
  }.freeze

  HN_JSON = {
    "hits" => [
      {
        "objectID" => "42", "title" => "Show HN: A local-first terminal dashboard for OSINT feeds",
        "url" => "https://news.example/show-hn", "created_at" => "2026-12-21T10:20:00Z",
        "points" => 814, "num_comments" => 334, "author" => "alice"
      },
      {
        "objectID" => "43", "title" => "Ask HN: What are your predictions for 2027?",
        "url" => nil, "created_at" => "2026-12-21T10:05:00Z",
        "points" => 687, "num_comments" => 1418, "author" => "bob"
      }
    ]
  }.freeze
end

class LiveFeedServiceTest < Minitest::Test
  include LiveFeedFixtures

  def rss_response(body, status: 200, url: "https://news.google.com/rss")
    http_response(status: status, body: body, url: url, headers: { "content-type" => "application/rss+xml; charset=utf-8" })
  end

  def json_response(body, status: 200, url: "https://example.test/")
    http_response(status: status, body: JSON.generate(body), url: url, headers: { "content-type" => "application/json" })
  end

  def test_fetch_parses_google_news_hn_and_usgs_sources
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://news\.google\.com/rss\?} then rss_response(GOOGLE_WORLD_RSS, url: url)
      when %r{\Ahttps://news\.google\.com/rss/search\?} then rss_response(GOOGLE_CYBER_RSS, url: url)
      when %r{\Ahttps://hn\.algolia\.com/} then json_response(HN_JSON, url: url)
      when %r{\Ahttps://earthquake\.usgs\.gov/} then json_response(USGS_GEOJSON, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    payload = HongLing::Services::LiveFeed.fetch(http, lang: "en")
    items = payload["items"]
    assert_equal 7, items.length
    assert_equal %w[world world cyber tech tech quake quake].sort, items.map { |item| item["category"] }.sort
    assert items.each_cons(2).all? { |left, right| left["timestamp"].to_i >= right["timestamp"].to_i }
    assert_equal 7, payload["sources"].sum { |source| source["count"] }
    assert payload["sources"].all? { |source| source["status"] == "ok" }
    assert_equal HongLing::Services::LiveFeed::CATEGORIES, payload["categories"]
    refute_empty payload["fetched_at"]

    world = items.find { |item| item["id"] == "rss:#{Digest::SHA256.hexdigest('https://news.google.com/rss/articles/world-1')[0, 16]}" }
    assert_equal "Global summit opens in Singapore", world["title"]
    assert_equal "Reuters", world["source"]
    assert_equal "world", world["category"]
    assert_equal "2026-12-21T10:28:00Z", world["published_at"]

    cyber = items.find { |item| item["category"] == "cyber" }
    assert_equal "Critical zero-day exploited in VPN appliances", cyber["title"]
    assert_equal "BleepingComputer", cyber["source"]

    hn = items.find { |item| item["id"] == "hn:42" }
    assert_equal "https://news.example/show-hn", hn["url"]
    assert_equal "814 points · 334 comments · by alice", hn["summary"]
    ask = items.find { |item| item["id"] == "hn:43" }
    assert_equal "https://news.ycombinator.com/item?id=43", ask["url"]

    quake = items.find { |item| item["id"] == "usgs:quake-1" }
    assert_equal "M5.2 · 45 km SSW of Example City", quake["title"]
    assert_includes quake["summary"], "Magnitude 5.2"
    assert_includes quake["summary"], "depth 10.0 km"
    assert_includes quake["tags"], "M5.2"
    tsunami = items.find { |item| item["id"] == "usgs:quake-2" }
    assert_includes tsunami["tags"], "tsunami"
  end

  def test_one_gated_source_does_not_break_other_sources
    http = FakeHttp.new do |_m, url, _b|
      case url
      when %r{\Ahttps://news\.google\.com/rss/search\?} then rss_response("slow down", status: 429, url: url)
      when %r{\Ahttps://news\.google\.com/rss\?} then rss_response(GOOGLE_WORLD_RSS, url: url)
      when %r{\Ahttps://hn\.algolia\.com/} then json_response(HN_JSON, url: url)
      when %r{\Ahttps://earthquake\.usgs\.gov/} then json_response(USGS_GEOJSON, url: url)
      else json_response({}, status: 404, url: url)
      end
    end
    payload = HongLing::Services::LiveFeed.fetch(http, lang: "en")
    cyber = payload["sources"].find { |source| source["id"] == "google_cyber" }
    assert_equal "gated", cyber["status"]
    assert_equal 0, cyber["count"]
    assert_equal 6, payload["items"].length
    refute_includes payload["items"].map { |item| item["category"] }, "cyber"
  end

  def test_offline_cache_miss_marks_sources_offline
    http = FakeHttp.new do |_m, url, _b|
      raise HongLing::OfflineCacheMissError.new("offline mode: no cached response", url: url, attempts: 0)
    end
    payload = HongLing::Services::LiveFeed.fetch(http, lang: "en")
    assert_empty payload["items"]
    assert_equal %w[offline], payload["sources"].map { |source| source["status"] }.uniq
    assert payload["sources"].all? { |source| source["count"].zero? }
  end
end
