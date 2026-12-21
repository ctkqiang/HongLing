# frozen_string_literal: true

# 生成 README 使用的 TUI 帧（ANSI 文本）。脚本使用真实的 Model 与 Renderer，
# 配合固定的演示数据，不发起任何网络请求，也不读写用户主目录。
# 用法：bundle exec ruby -Ilib tools/tui_preview.rb <output_dir>

require "fileutils"
require "json"
require "tmpdir"
require "hongling"

OUT_DIR = ARGV[0] || File.expand_path("../tmp/tui-frames", __dir__)
FileUtils.mkdir_p(OUT_DIR)
COLS = 112
ROWS = 34

def demo_outcome(lang)
  seed = HongLing::Models::Seed.new(username: "blue", domain: "example.com")
  results = [
    HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "GitHub",
      target_type: "username", target_value: "blue", title: "blue", profile_url: "https://github.com/blue",
      confidence: 0.9, raw_meta: { "http_status" => 200, "method" => "HEAD", "attempts" => 1, "cache_hit" => false, "request_url" => "https://www.github.com/blue" },
      evidence: { "login" => "blue", "name" => "Blue Investigator", "company" => "@Acme Corp", "blog" => "https://example.com/blog", "location" => "Shanghai", "followers" => 128, "public_repos" => 12 },
      first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "cn_social", category: "username", subcategory: "cn_social", platform: "gitee",
      target_type: "username", target_value: "blue", title: "Gitee 码云", profile_url: "https://gitee.com/blue", confidence: 0.95,
      evidence: { "login" => "blue", "name" => "Blue", "public_repos" => 6, "followers" => 18 }, raw_meta: { "http_status" => 200 },
      first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "cn_social", category: "username", subcategory: "cn_social", platform: "bilibili",
      target_type: "username", target_value: "blue", title: "Bilibili 哔哩哔哩", profile_url: "https://space.bilibili.com/42", confidence: 0.9,
      evidence: { "mid" => "42", "name" => "blue", "fans" => 5 }, raw_meta: { "http_status" => 200 },
      first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "GATED_MANUAL", kind: "manual", source: "cn_social", category: "username", subcategory: "cn_social", platform: "weibo",
      target_type: "username", target_value: "blue", title: "Weibo 微博", profile_url: "https://weibo.com/n/blue", confidence: 0.3,
      evidence: { "gate_reason" => "weibo_visitor_wall", "http_status" => 200, "note" => "Weibo redirected the anonymous request to Sina Visitor System" },
      dorks: [
        { "engine" => "weibo_search", "label" => "微博用户搜索", "url" => "https://s.weibo.com/user?q=blue" },
        { "engine" => "baidu", "label" => "百度", "url" => "https://www.baidu.com/s?wd=site%3Aweibo.com+blue" },
        { "engine" => "google", "label" => "Google", "url" => "https://www.google.com/search?q=site%3Aweibo.com+blue" }
      ],
      raw_meta: { "http_status" => 200, "final_url" => "https://passport.weibo.com/visitor/visitor", "probe_performed" => true },
      first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "GATED_MANUAL", kind: "manual", source: "cn_social", category: "username", subcategory: "cn_social", platform: "xiaohongshu",
      target_type: "username", target_value: "blue", title: "Xiaohongshu 小红书", profile_url: "https://www.xiaohongshu.com/search_result?keyword=blue", confidence: 0.3,
      evidence: { "gate_reason" => "xiaohongshu_login_or_antibot_wall" },
      dorks: [{ "engine" => "baidu", "label" => "百度", "url" => "https://www.baidu.com/s?wd=site%3Axiaohongshu.com+blue" }],
      raw_meta: { "http_status" => 200 }, first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "NOT_FOUND", kind: "profile", source: "platform", category: "username", platform: "GitLab",
      target_type: "username", target_value: "blue", title: "GitLab", confidence: 0.0, evidence: { "http_status" => 404 },
      raw_meta: { "http_status" => 200 }, first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    ),
    HongLing::Models::Result.new(
      status: "ERROR", kind: "other", source: "github_api", category: "public_code", platform: "github",
      target_type: "username", target_value: "blue", title: "GitHub error", confidence: 0.0,
      evidence: { "error" => "upstream timeout after 3 attempts" }, first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
    )
  ]
  run = HongLing::Models::Run.new(
    id: "run_20261220T010000Z_abc123", started_at: Time.utc(2026, 12, 20, 1, 0, 0), finished_at: Time.utc(2026, 12, 20, 1, 0, 12),
    status: "completed", locale: lang, seed: seed, categories: %w[username domain_dns], previous_run_id: "run_prev",
    summary: { "total" => 7, "found" => 3, "gated_manual" => 2, "not_found" => 1, "error" => 1, "skipped" => 0, "new_findings" => 5 }
  )
  previous = [
    HongLing::Models::Result.new(status: "GATED_MANUAL", kind: "profile", source: "platform", category: "username", platform: "GitHub", target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue", confidence: 0.3),
    HongLing::Models::Result.new(status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "Vanished", target_type: "username", target_value: "blue", title: "Vanished", profile_url: "https://vanished.test/blue", confidence: 0.9)
  ]
  diff = HongLing::Pipeline::Diff.between(previous, results, previous_run_id: "run_prev")
  graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
  correlations = HongLing::Correlation::Analyzer.summarize(graph)
  HongLing::Pipeline::Outcome.new(run: run, results: results, graph: graph, diff: diff, correlations: correlations, previous_run: nil, categories: run.categories, reports: {})
end

def demo_live_payload(lang)
  base = Time.utc(2026, 12, 21, 10, 30, 0)
  zh = lang == "zh"
  items = [
    { "id" => "rss:world-1", "category" => "world",
      "title" => zh ? "全球峰会在新加坡开幕，聚焦 AI 治理与供应链安全" : "Global summit opens in Singapore as leaders debate AI governance",
      "url" => "https://news.example/summit", "source" => "Reuters", "source_id" => "google_world",
      "published_at" => (base - 120).iso8601, "timestamp" => (base - 120).to_i,
      "summary" => zh ? "由 Reuters 报道" : "Reported by Reuters", "tags" => ["world"] },
    { "id" => "rss:cyber-1", "category" => "cyber",
      "title" => zh ? "VPN 设备零日漏洞遭在野利用，厂商发布紧急补丁" : "Critical zero-day exploited in widely used VPN appliances",
      "url" => "https://news.example/zero-day", "source" => "BleepingComputer", "source_id" => "google_cyber",
      "published_at" => (base - 300).iso8601, "timestamp" => (base - 300).to_i,
      "summary" => zh ? "由 BleepingComputer 报道" : "Reported by BleepingComputer", "tags" => ["cyber"] },
    { "id" => "hn:42", "category" => "tech",
      "title" => zh ? "Show HN: 本地优先的 OSINT 终端情报面板" : "Show HN: A local-first terminal dashboard for OSINT feeds",
      "url" => "https://news.ycombinator.com/item?id=42", "source" => "Hacker News", "source_id" => "hn_front",
      "published_at" => (base - 600).iso8601, "timestamp" => (base - 600).to_i,
      "summary" => "814 points · 334 comments · by alice", "points" => 814, "comments" => 334, "tags" => ["front_page", "hn"] },
    { "id" => "usgs:quake-1", "category" => "quake",
      "title" => zh ? "M5.2 · 示例城市西南 45 公里" : "M5.2 · 45 km SSW of Example City",
      "url" => "https://earthquake.usgs.gov/earthquakes/eventpage/quake-1", "source" => "USGS Earthquake Hazards", "source_id" => "usgs_quake",
      "published_at" => (base - 900).iso8601, "timestamp" => (base - 900).to_i,
      "summary" => zh ? "震级 5.2 · 深度 10.0 公里" : "Magnitude 5.2 · depth 10.0 km", "magnitude" => 5.2, "place" => "Example City", "depth_km" => 10.0, "tags" => ["M5.2"] },
    { "id" => "rss:world-2", "category" => "world",
      "title" => zh ? "央行释放暂停加息信号，全球市场走高" : "Markets rally after central bank signals rate pause",
      "url" => "https://news.example/markets", "source" => "Financial Times", "source_id" => "google_world",
      "published_at" => (base - 1200).iso8601, "timestamp" => (base - 1200).to_i,
      "summary" => zh ? "由 Financial Times 报道" : "Reported by Financial Times", "tags" => ["world"] }
  ]
  {
    "items" => items,
    "sources" => [
      { "id" => "google_world", "category" => "world", "label" => "Google News · World", "status" => "ok", "count" => 2 },
      { "id" => "google_cyber", "category" => "cyber", "label" => "Google News · Cyber", "status" => "ok", "count" => 1 },
      { "id" => "hn_front", "category" => "tech", "label" => "Hacker News · Front", "status" => "ok", "count" => 1 },
      { "id" => "usgs_quake", "category" => "quake", "label" => "USGS · M2.5+", "status" => "ok", "count" => 1 }
    ],
    "fetched_at" => base.iso8601, "locale" => lang
  }
end

manifest = []
%w[en zh].each do |lang|
  Dir.mktmpdir("hongling-preview") do |dir|
    config = HongLing::Config.new(path: File.join(dir, "config.yaml"), data: { "language" => lang }, env: { "HONGLING_LANG" => lang })
    workspace = HongLing::Store::Workspace.new(config).open
    model = HongLing::TUI::Model.new(config: config, workspace: workspace, lang: lang, env: {}, cols: COLS, rows: ROWS)
    model.form_inputs[:username] = "blue"
    model.form_inputs[:domain] = "example.com"
    model.form_inputs[:email] = "analyst@example.com"
    model.instance_variable_set(:@form_cursor, HongLing::TUI::Model::FORM_RUN_INDEX)

    capture = lambda do |name, title|
      frame = HongLing::TUI::Renderer.new(model, cols: COLS, rows: ROWS, color: true).render
      path = File.join(OUT_DIR, "#{name}.ansi")
      File.write(path, frame)
      manifest << { "ansi" => File.basename(path), "png" => "#{name}.png", "title" => title, "lang" => lang }
    end

    capture.call("scan-#{lang}", lang == "zh" ? "hongling tui · 红绫 · 新建被动调查" : "hongling tui · HongLing · new passive investigation")

    model.adopt_outcome(demo_outcome(lang), switch: false)
    model.switch_tab(:graph)
    capture.call("graph-#{lang}", lang == "zh" ? "hongling tui · 红绫 · 身份聚类与实体关系" : "hongling tui · HongLing · identity clusters & entity graph")

    model.switch_tab(:results)
    capture.call("results-#{lang}", lang == "zh" ? "hongling tui · 红绫 · 调查结果与人工核验" : "hongling tui · HongLing · findings & manual verification")

    model.switch_tab(:catalog)
    model.instance_variable_set(:@catalog_cursor, 2)
    capture.call("catalog-#{lang}", lang == "zh" ? "hongling tui · 红绫 · OSINT Framework 工具目录" : "hongling tui · HongLing · OSINT Framework catalog")

    # 实时情报流使用赛博朋克风格截图：注入演示信号并切换 terminal green 主题。
    model.adopt_live_payload(demo_live_payload(lang))
    model.config.set!("ui.theme", "matrix")
    model.switch_tab(:live)
    capture.call("live-#{lang}", lang == "zh" ? "hongling tui · 红绫 · 全球实时情报流" : "hongling tui · HongLing · live global signal feed")
    workspace.close
  end
end

File.write(File.join(OUT_DIR, "manifest.json"), JSON.pretty_generate(manifest))
puts "Wrote #{manifest.length} frames to #{OUT_DIR}"
