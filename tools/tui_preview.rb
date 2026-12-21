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
    workspace.close
  end
end

File.write(File.join(OUT_DIR, "manifest.json"), JSON.pretty_generate(manifest))
puts "Wrote #{manifest.length} frames to #{OUT_DIR}"
