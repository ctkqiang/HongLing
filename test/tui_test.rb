# frozen_string_literal: true

require "test_helper"

module TuiDemoHelpers
  def demo_outcome(lang: "en", run_id: "run_20261220T010000Z_abc123")
    seed = HongLing::Models::Seed.new(username: "blue", domain: "example.com")
    results = [
      HongLing::Models::Result.new(
        status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "GitHub",
        target_type: "username", target_value: "blue", title: "blue", profile_url: "https://github.com/blue",
        confidence: 0.9, raw_meta: { "http_status" => 200, "method" => "HEAD", "cache_hit" => false },
        evidence: { "login" => "blue", "name" => "Blue Investigator", "company" => "@Acme Corp", "blog" => "https://example.com/blog", "followers" => 128 },
        first_seen: Time.utc(2026, 12, 20, 1, 0, 10), last_seen: Time.utc(2026, 12, 20, 1, 0, 12)
      ),
      HongLing::Models::Result.new(
        status: "FOUND", kind: "profile", source: "cn_social", category: "username", subcategory: "cn_social", platform: "gitee",
        target_type: "username", target_value: "blue", title: "Gitee 码云", profile_url: "https://gitee.com/blue", confidence: 0.95,
        evidence: { "login" => "blue", "name" => "Blue", "public_repos" => 6 }, raw_meta: { "http_status" => 200 },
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
        evidence: { "gate_reason" => "xiaohongshu_login_or_antibot_wall" }, dorks: [{ "engine" => "baidu", "label" => "百度", "url" => "https://www.baidu.com/s?wd=site%3Axiaohongshu.com+blue" }],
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
      id: run_id, started_at: Time.utc(2026, 12, 20, 1, 0, 0), finished_at: Time.utc(2026, 12, 20, 1, 0, 12),
      status: "completed", locale: lang, seed: seed, categories: %w[username domain_dns], previous_run_id: "run_prev",
      summary: { "total" => 7, "found" => 3, "gated_manual" => 2, "not_found" => 1, "error" => 1, "skipped" => 0, "new_findings" => 2 }
    )
    previous = [
      HongLing::Models::Result.new(status: "GATED_MANUAL", kind: "profile", source: "platform", category: "username", platform: "GitHub", target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue", confidence: 0.3),
      HongLing::Models::Result.new(status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "Vanished", target_type: "username", target_value: "blue", title: "Vanished", profile_url: "https://vanished.test/blue", confidence: 0.9)
    ]
    diff = HongLing::Pipeline::Diff.between(previous, results, previous_run_id: "run_prev")
    run.summary["new_findings"] = diff.new_count
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
    correlations = HongLing::Correlation::Analyzer.summarize(graph)
    HongLing::Pipeline::Outcome.new(run: run, results: results, graph: graph, diff: diff, correlations: correlations, previous_run: nil, categories: run.categories, reports: {})
  end

  def demo_live_payload(lang: "en")
    base = Time.utc(2026, 12, 21, 10, 30, 0)
    items = [
      { "id" => "rss:world-1", "category" => "world", "title" => "Global summit opens as leaders debate AI governance", "url" => "https://news.example/summit",
        "source" => "Reuters", "source_id" => "google_world", "published_at" => (base - 120).iso8601, "timestamp" => (base - 120).to_i,
        "summary" => "Reported by Reuters", "tags" => ["world"] },
      { "id" => "rss:cyber-1", "category" => "cyber", "title" => "Critical zero-day exploited in widely used VPN appliances", "url" => "https://news.example/zero-day",
        "source" => "BleepingComputer", "source_id" => "google_cyber", "published_at" => (base - 300).iso8601, "timestamp" => (base - 300).to_i,
        "summary" => "Reported by BleepingComputer", "tags" => ["cyber"] },
      { "id" => "hn:42", "category" => "tech", "title" => "Show HN: A local-first terminal dashboard for OSINT feeds", "url" => "https://news.ycombinator.com/item?id=42",
        "source" => "Hacker News", "source_id" => "hn_front", "published_at" => (base - 600).iso8601, "timestamp" => (base - 600).to_i,
        "summary" => "814 points · 334 comments · by alice", "points" => 814, "comments" => 334, "tags" => ["front_page", "hn"] },
      { "id" => "usgs:quake-1", "category" => "quake", "title" => "M5.2 · 45 km SSW of Example City", "url" => "https://earthquake.usgs.gov/earthquakes/eventpage/quake-1",
        "source" => "USGS Earthquake Hazards", "source_id" => "usgs_quake", "published_at" => (base - 900).iso8601, "timestamp" => (base - 900).to_i,
        "summary" => "Magnitude 5.2 · depth 10.0 km", "magnitude" => 5.2, "place" => "45 km SSW of Example City", "depth_km" => 10.0, "tags" => ["M5.2"] },
      { "id" => "rss:world-2", "category" => "world", "title" => "Markets rally after central bank signals rate pause", "url" => "https://news.example/markets",
        "source" => "Financial Times", "source_id" => "google_world", "published_at" => (base - 1200).iso8601, "timestamp" => (base - 1200).to_i,
        "summary" => "Reported by Financial Times", "tags" => ["world"] }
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

  def settle_live!(model, timeout: 2.0)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      model.tick
      break unless model.live_refreshing
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
    model.tick
    model
  end

  def new_model(dir, lang: "en", cols: 112, rows: 34, live_fetcher: nil)
    config = build_config(dir)
    workspace = HongLing::Store::Workspace.new(config).open
    payload = demo_live_payload(lang: lang)
    model = HongLing::TUI::Model.new(
      config: config, workspace: workspace, lang: lang, env: {}, cols: cols, rows: rows,
      live_fetcher: live_fetcher || -> { payload }
    )
    [model, workspace, config]
  end

  def render_frame(model, cols: model.cols, rows: model.rows)
    HongLing::TUI::Renderer.new(model, cols: cols, rows: rows, color: true).render
  end

  def strip_ansi(text)
    HongLing::UI::Theme.strip_ansi(text)
  end

  def assert_frame_geometry(frame, cols, rows)
    raw_lines = frame.split("\r\n", -1)
    assert_equal rows, raw_lines.length, "frame should have exactly #{rows} lines"
    raw_lines.each_with_index do |line, index|
      width = HongLing::UI::Theme.display_width(line)
      assert_equal cols, width, "line #{index} width mismatch:\n#{strip_ansi(line)}"
    end
  end
end

class TuiRendererTest < Minitest::Test
  include TuiDemoHelpers

  def test_scan_tab_frame_renders_bilingual_chrome_form_scope_and_workspace
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      %w[HONGLING Scan Results Graph Runs Catalog Settings Live PASSIVE\ ONLY].each { |text| assert_includes plain, text }
      assert_includes plain, "New passive investigation"
      assert_includes plain, "Username / handle"
      assert_includes plain, "IC (optional)"
      assert_includes plain, "Malaysia records"
      assert_includes plain, "Companies"
      assert_includes plain, "China & custom platforms"
      assert_includes plain, "Run passive scan"
      assert_includes plain, "Scope & OPSEC"
      assert_includes plain, "Workspace"
      assert_includes plain, "OSINT Framework tools"
      assert_includes plain, "1167"
      assert_includes plain, "483"
      assert_includes plain, "红绫"

      zh_model, zh_ws, = new_model(File.join(dir, "zh"), lang: "zh")
      zh_plain = strip_ansi(render_frame(zh_model))
      assert_includes zh_plain, "新建被动调查"
      assert_includes zh_plain, "仅被动查询"
      assert_includes zh_plain, "用户名 / 账号"
      assert_includes zh_plain, "IC（可选）"
      assert_includes zh_plain, "马来西亚记录"
      assert_includes zh_plain, "公司员工"
      assert_includes zh_plain, "中国/自定义平台"
      assert_includes model.form_inputs.keys, :ic
      zh_ws.close
      ws.close
    end
  end

  def test_editing_form_and_validation_flash
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      model.handle_key("\x12")
      assert_includes model.flash[:text], "at least one seed"
      model.handle_key("\r")
      refute_nil model.editing
      "blue".each_char { |ch| model.handle_key(ch) }
      # 编辑过程中必须实时显示正在输入的内容，而不是停留在占位符或旧值。
      assert_includes strip_ansi(render_frame(model)), "blue"
      model.handle_key("\x7f")
      model.handle_key("e")
      model.handle_key("\r")
      assert_nil model.editing
      assert_equal "blue", model.form_inputs[:username]
      model.handle_key("\e[B")
      assert_equal 1, model.form_cursor
      "示例".each_char { |ch| model.handle_key(ch) }
      assert_includes strip_ansi(render_frame(model)), "示例"
      model.handle_key("\r")
      assert_equal "示例", model.form_inputs[:domain]
      frame = strip_ansi(render_frame(model))
      assert_includes frame, "blue"
      assert_includes frame, "示例"
      ws.close
    end
  end

  def test_editing_long_handle_scrolls_to_show_tail_and_keeps_cursor_visible
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      model.handle_key("\r")
      "ctkqiang_handle_0123456789_visible_tail".each_char { |ch| model.handle_key(ch) }
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "visible_tail"
      refute_includes plain, "handle without @"
      ws.close
    end
  end

  def test_results_tab_frame_filter_copy_and_detail_scroll
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      outcome = demo_outcome
      model.adopt_outcome(outcome)
      assert_equal :results, model.tab
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "Run run_20261220T010000Z_abc123"
      assert_includes plain, "FOUND 3"
      assert_includes plain, "GATED_MANUAL 2"
      assert_includes plain, "GitHub"
      assert_includes plain, "+5 new"
      assert_includes plain, "Finding detail"
      assert_includes plain, "profile"
      assert_includes plain, "Evidence"
      assert_includes plain, "confidence"
      assert_includes plain, "http_status"

      # 默认只展示已确认的 FOUND；受阻未判定（GATED_MANUAL）不再与已确认结果混在一起。
      assert_equal "FOUND", HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      assert_equal 3, model.filtered_results.length
      assert model.filtered_results.all?(&:found?)
      assert_includes plain, "CONFIRMED"
      refute_includes plain, "github_api"

      model.handle_key("f")
      assert_equal "GATED_MANUAL", HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      assert_equal 2, model.filtered_results.length
      model.handle_key("\e[B")
      assert_equal 1, model.result_cursor
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "xiaohongshu_login_or_antibot_wall"
      refute_includes plain, "Manual verification links"
      assert_includes plain, "Raw response metadata"
      assert_includes plain, "Unverified"
      model.handle_key("\e[6~")
      assert_operator model.detail_scroll, :>=, 8
      model.handle_key("y")
      refute_nil model.flash

      model.handle_key("f")
      assert_equal "NOT_FOUND", HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      assert_equal 1, model.filtered_results.length
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Negative result"
      assert_includes plain, "request failure"
      model.handle_key("f")
      assert_equal "ERROR", HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      model.handle_key("f")
      assert_equal "SKIPPED", HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      assert_empty model.filtered_results
      model.handle_key("f")
      assert_nil HongLing::TUI::Model::STATUS_FILTERS[model.filter_index]
      assert_equal 7, model.filtered_results.length
      ws.close
    end
  end

  def test_phone_seed_field_and_recent_posts_render_in_result_detail
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "zh")
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "电话号码（可选）"
      assert_includes plain, "电话号码"
      3.times { model.handle_key("\e[B") }
      assert_equal 3, model.form_cursor
      model.handle_key("\r")
      "+86 13800138000".each_char { |ch| model.handle_key(ch) }
      model.handle_key("\r")
      assert_equal "+86 13800138000", model.form_inputs[:phone]

      outcome = demo_outcome(lang: "zh")
      result = outcome.results.first
      result.evidence["recent_posts"] = (1..5).map do |index|
        {
          "platform" => "github", "type" => "PushEvent", "title" => "提交更新 #{index}",
          "summary" => "说明 #{index}", "url" => "https://github.com/blue/demo/commit/#{index}",
          "published_at" => "2026-12-1#{index}T10:00:00Z"
        }
      end
      renderer = HongLing::TUI::Renderer.new(model, cols: 112, rows: 34, color: true)
      detail = renderer.send(:detail_lines_for, result, 84).map { |line| strip_ansi(line) }.join("\n")
      assert_includes detail, "最近动态（最新 5 条）"
      (1..5).each do |index|
        assert_includes detail, "提交更新 #{index}"
        assert_includes detail, "https://github.com/blue/demo/commit/#{index}"
      end
      refute_includes detail, "recent_posts"
      assert_includes HongLing::TUI::Renderer.new(model, cols: 112, rows: 34, color: true).render.then { |frame| strip_ansi(frame) }, "扫描"
      ws.close
    end
  end

  def test_results_search_filters_live_handles_cjk_and_clears_with_escape
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      model.adopt_outcome(demo_outcome)
      assert_equal %w[blue Gitee\ 码云 Bilibili\ 哔哩哔哩].length, model.filtered_results.length

      model.handle_key("/")
      assert model.searching
      "码云".each_char { |ch| model.handle_key(ch) }
      assert_equal ["Gitee 码云"], model.filtered_results.map(&:title)
      frame = strip_ansi(render_frame(model))
      assert_includes frame, "Search [码云 ]"
      assert_includes frame, "Enter apply · Esc cancel"
      assert_includes frame, "1 of 7"

      # 退格实时恢复列表，输入不存在的关键词显示无匹配提示。
      model.handle_key("\x7f")
      model.handle_key("\x7f")
      model.handle_key("\x7f")
      model.handle_key("\x7f")
      "weibo".each_char { |ch| model.handle_key(ch) }
      assert_empty model.filtered_results
      frame = strip_ansi(render_frame(model))
      assert_includes frame, "No results match “weibo”."
      assert_includes frame, "0 of 7"

      # Esc 取消编辑时不提交未完成的查询，恢复原始结果。
      model.handle_key("\e")
      refute model.searching
      assert_equal "", model.result_query
      assert_equal 3, model.filtered_results.length

      # Enter 提交查询；再次按 Esc 清除已提交的搜索。
      model.handle_key("/")
      "weibo".each_char { |ch| model.handle_key(ch) }
      model.handle_key("\r")
      refute model.searching
      assert_equal "weibo", model.result_query
      frame = strip_ansi(render_frame(model))
      assert_includes frame, "Search: weibo"
      assert_includes frame, "Esc clear"
      assert_includes frame, "No results match “weibo”."

      model.handle_key("\e")
      assert_equal "", model.result_query
      assert_equal 3, model.filtered_results.length
      assert_includes strip_ansi(render_frame(model)), "/ search"
      ws.close
    end
  end

  def test_results_search_matches_evidence_and_respects_status_filter
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "zh")
      outcome = demo_outcome(lang: "zh")
      outcome.results.first.evidence["recent_posts"] = [
        { "platform" => "github", "title" => "修复离线缓存", "summary" => "详情", "url" => "https://github.com/blue/commit/1", "published_at" => "2026-12-20T00:00:00Z" }
      ]
      model.adopt_outcome(outcome)
      model.handle_key("/")
      "离线缓存".each_char { |ch| model.handle_key(ch) }
      model.handle_key("\r")
      assert_equal ["blue"], model.filtered_results.map(&:title)
      assert_includes strip_ansi(render_frame(model)), "搜索：离线缓存"

      # 状态筛选与搜索组合：清除搜索并切换到受阻未判定后，再搜索只匹配该状态内的结果。
      model.handle_key("\e")
      model.handle_key("f")
      assert_equal ["weibo", "xiaohongshu"], model.filtered_results.map(&:platform)
      model.handle_key("/")
      "weibo".each_char { |ch| model.handle_key(ch) }
      model.handle_key("\r")
      assert_equal ["weibo"], model.filtered_results.map(&:platform)
      ws.close
    end
  end

  def test_results_sort_cycles_default_confidence_and_platform
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      model.adopt_outcome(demo_outcome)
      assert_equal ["blue", "Gitee 码云", "Bilibili 哔哩哔哩"], model.filtered_results.map(&:title)
      assert_includes strip_ansi(render_frame(model)), "Sort: Default"

      model.handle_key("s")
      assert_equal 1, model.result_sort_index
      assert_equal ["Gitee 码云", "Bilibili 哔哩哔哩", "blue"], model.filtered_results.map(&:title)
      assert_includes strip_ansi(render_frame(model)), "Sort: Confidence"

      model.handle_key("s")
      assert_equal ["Bilibili 哔哩哔哩", "Gitee 码云", "blue"], model.filtered_results.map(&:title)
      assert_includes strip_ansi(render_frame(model)), "Sort: Platform"

      model.handle_key("s")
      assert_equal ["blue", "Gitee 码云", "Bilibili 哔哩哔哩"], model.filtered_results.map(&:title)
      assert_includes model.flash[:text], "Sort: Default"
      ws.close
    end
  end

  def test_results_export_shortcut_writes_markdown_and_json
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      model.adopt_outcome(demo_outcome)
      model.handle_key("e")
      assert_equal :ok, model.flash[:kind]
      assert_includes model.flash[:text], "Exported:"
      reports = model.outcome.reports
      assert_equal %w[md json].sort, reports.keys.sort
      reports.each_value { |path| assert File.file?(path), "expected exported report at #{path}" }
      ws.close
    end
  end

  def test_help_overlay_is_not_clipped_and_remains_closable_in_compact_layout
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      model.handle_key("?")
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "Keyboard reference"
      assert_includes plain, "/ search current list"
      assert_includes plain, "or bypasses access controls."
      assert_includes plain, "Press ? or Esc to close"
      model.handle_key("x")
      refute model.help_open

      compact, compact_ws, = new_model(File.join(dir, "compact"), lang: "en", cols: 50, rows: 16)
      compact.handle_key("?")
      compact_frame = render_frame(compact)
      assert_frame_geometry(compact_frame, 50, 16)
      assert_includes strip_ansi(compact_frame), "Press ? or Esc to close"
      compact_ws.close
      ws.close
    end
  end

  def test_scan_category_chips_are_not_ellipsized_and_detail_shows_scroll_position
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      lines = strip_ansi(render_frame(model)).split(/\r?\n/)
      category_rows = lines.select { |line| line.include?("Domain & DNS") || line.include?("Phone numbers") || line.include?("Email metadata") }
      assert_equal 3, category_rows.length
      category_rows.each { |line| refute_includes line, "…", "category chip must fit without ellipsis: #{line}" }

      outcome = demo_outcome
      github = outcome.results.first
      30.times { |index| github.evidence["note_#{format('%02d', index)}"] = "value #{index}" }
      model.adopt_outcome(outcome)
      frame = strip_ansi(render_frame(model))
      assert_match(/profile · \d+\/\d+/, frame)
      ws.close
    end
  end

  def test_offline_toggle_warns_and_results_explain_offline_cache_misses
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      11.times { model.handle_key("\e[B") }
      assert_equal 11, model.form_cursor
      model.handle_key(" ")
      assert_equal true, model.toggles[:offline]
      assert_includes model.flash[:text], "Offline cache only"
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Offline cache only is ON"
      assert_includes plain, "no live requests"

      # 空缓存下离线扫描会被直接阻止，而不是生成满屏红色 ERROR。
      model.form_inputs[:username] = "blue"
      model.handle_key("\x12")
      refute model.scanning
      assert_includes model.flash[:text], "local cache is empty"

      outcome = demo_outcome
      outcome.results.last.evidence["offline_cache_miss"] = true
      outcome.results.last.evidence["error"] = "offline mode: no cached response for https://api.github.com/users/blue"
      model.adopt_outcome(outcome)
      assert_equal 1, model.offline_cache_miss_count
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "Offline cache only was ON"
      assert_includes plain, "not a site/network failure"
      assert_includes plain, "OFFLINE MISS 1"
      ws.close
    end
  end

  def test_graph_runs_catalog_settings_help_and_small_terminal
    with_tmpdir do |dir|
      model, ws, config = new_model(dir)
      outcome = demo_outcome
      ws.runs.create(outcome.run)
      outcome.run.summary = outcome.counts
      ws.finalize_run(run: outcome.run, results: outcome.results, graph: outcome.graph)
      ws.finalize_run(run: model.outcome.run, results: [], graph: HongLing::Models::Graph.new) if false
      model.adopt_outcome(outcome)
      model.refresh_runs!

      model.handle_key("3")
      assert_equal :graph, model.tab
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "Hexagon link chart"
      assert_includes plain, "Identity clusters"
      assert_includes plain, "High-confidence cross-links"
      assert_includes plain, "Selected node"
      assert_includes plain, "HAS_PROFILE"
      assert_includes plain, "Domain"
      assert_includes plain, "⬢"
      assert_includes plain, "⬡"
      model.handle_key("\e[B")
      assert_equal 1, model.graph_cursor
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "2/6"

      model.handle_key("4")
      assert_equal :runs, model.tab
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "RUN HISTORY"
      assert_includes plain, outcome.run.id
      assert_includes plain, "Run detail"
      assert_includes plain, "blue"
      model.handle_key("\r")
      assert_equal :results, model.tab
      assert_equal outcome.run.id, model.outcome.run.id
      model.handle_key("4")
      model.handle_key("e")
      assert_includes model.flash[:text], ".md"
      assert File.file?(File.join(config.reports_dir, "hongling-#{outcome.run.id}.md"))

      model.handle_key("5")
      assert_equal :catalog, model.tab
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Tools in Username"
      assert_includes plain, "Domain Name"
      assert_includes plain, "Username"
      assert_includes plain, "WhatsMyName"
      model.handle_key("\e[B")
      assert_equal 1, model.catalog_cursor
      model.handle_key("\e[6~")
      assert_equal 3, model.catalog_tool_scroll
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Tools in"

      model.handle_key("6")
      assert_equal :settings, model.tab
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Interface language"
      assert_includes plain, "Proxy URL"
      assert_includes plain, "Worker concurrency"
      assert_includes plain, "Data directory"
      assert_includes plain, "Config file"
      model.handle_key("\r")
      assert_equal "zh", model.lang
      assert_equal "zh", config.language
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "界面语言"
      assert_includes plain, "代理地址"
      model.handle_key("\e[B")
      assert_equal 1, model.settings_cursor
      model.handle_key("\r")
      assert_equal :proxy, model.settings_editing
      "socks5://127.0.0.1:1080".each_char { |ch| model.handle_key(ch) }
      model.handle_key("\r")
      assert_nil model.settings_editing
      assert_equal "socks5://127.0.0.1:1080", config.proxy
      reloaded = HongLing::Config.new(path: config.path, env: {})
      assert_equal "socks5://127.0.0.1:1080", reloaded.proxy
      assert_equal "zh", reloaded.language

      model.handle_key("j")
      model.handle_key("j")
      assert_equal 3, model.settings_cursor
      before_rate = config.get("network.per_host_rps")
      model.handle_key("\e[C")
      assert_operator config.get("network.per_host_rps"), :>, before_rate

      model.handle_key("\t")
      assert_equal :live, model.tab
      settle_live!(model)
      assert_includes strip_ansi(render_frame(model)), "实时情报流"
      model.handle_key("\t")
      assert_equal :scan, model.tab
      model.handle_key("?")
      assert model.help_open
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Keyboard reference" if model.lang == "en"
      assert_includes plain, "快捷键说明"
      model.handle_key("x")
      refute model.help_open

      small = render_frame(model, cols: 80, rows: 20)
      assert_frame_geometry(small, 80, 20)
      small_plain = strip_ansi(small)
      assert_includes small_plain, "新建被动调查"
      refute_includes small_plain, "92×28"
      ws.close
    end
  end

  def test_live_tab_renders_cyberpunk_feed_and_supports_controls
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      model.handle_key("7")
      assert_equal :live, model.tab
      settle_live!(model)
      assert_equal 5, model.live_items.length
      assert_equal 4, model.live_source_online_count

      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      %w[Global\ signal\ matrix Live\ feed Signal\ detail LIVE UTC Channels Uplinks].each { |text| assert_includes plain, text }
      %w[WORLD CYBER TECH QUAKE].each { |category| assert_includes plain, category }
      assert_includes plain, "Google News · World"
      assert_includes plain, "Hacker News · Front"
      assert_includes plain, "USGS · M2.5+"
      assert_includes plain, "Global summit opens as leaders debate AI governance"
      assert_includes plain, "Reported by Reuters"
      assert_includes plain, "https://news.example/summit"
      assert_includes plain, "Updated"

      model.handle_key("\e[B")
      assert_equal 1, model.live_cursor
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Critical zero-day exploited in widely used VPN appliances"
      assert_includes plain, "BleepingComputer"

      # 频道筛选循环：all → world → cyber → tech → quake → all，切换时重置光标。
      model.handle_key("f")
      assert_equal "world", model.live_filter
      assert_equal 2, model.live_filtered_items.length
      assert_equal 0, model.live_cursor
      assert_equal %w[cyber tech quake all], Array.new(4) { model.handle_key("f"); model.live_filter }

      # 暂停/恢复与立即刷新。
      model.handle_key(" ")
      assert model.live_paused
      assert_includes model.flash[:text], "paused"
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "PAUSED"
      model.handle_key("r")
      settle_live!(model)
      refute model.live_refreshing
      model.handle_key(" ")
      refute model.live_paused
      assert_includes model.flash[:text], "resumed"

      model.handle_key("y")
      refute_nil model.flash
      ws.close
    end
  end

  def test_live_tab_bilingual_compact_and_error_states
    with_tmpdir do |dir|
      zh_model, zh_ws, = new_model(File.join(dir, "zh"), lang: "zh")
      zh_model.handle_key("7")
      settle_live!(zh_model)
      zh_plain = strip_ansi(render_frame(zh_model))
      %w[全球信号矩阵 实时情报流 信号详情 实时 频道 信号源 在线 网络安全 科技 地震].each do |text|
        assert_includes zh_plain, text
      end
      assert_includes zh_plain, "7 情报流"

      # 中等宽度使用全宽上下堆叠布局，窄屏使用紧凑单栏布局。
      stacked = render_frame(zh_model, cols: 76, rows: 34)
      assert_frame_geometry(stacked, 76, 34)
      assert_includes strip_ansi(stacked), "实时情报流"
      compact = render_frame(zh_model, cols: 50, rows: 36)
      assert_frame_geometry(compact, 50, 36)
      assert_includes strip_ansi(compact), "全球"
      minimal = render_frame(zh_model, cols: 30, rows: 8)
      assert_frame_geometry(minimal, 30, 8)
      assert_includes strip_ansi(minimal), "情报流"
      zh_ws.close

      offline_payload = {
        "items" => [],
        "sources" => [
          { "id" => "google_world", "category" => "world", "label" => "Google News · World", "status" => "offline", "count" => 0 }
        ],
        "fetched_at" => Time.utc(2026, 12, 21, 10, 30, 0).iso8601
      }
      offline_model, offline_ws, = new_model(File.join(dir, "offline"), live_fetcher: -> { offline_payload })
      offline_model.handle_key("7")
      settle_live!(offline_model)
      offline_plain = strip_ansi(render_frame(offline_model))
      assert_includes offline_plain, "Offline mode: cached signals only"
      assert_includes offline_plain, "OFFLINE"
      offline_ws.close

      failing_model, failing_ws, = new_model(File.join(dir, "error"), live_fetcher: -> { raise "uplink down" })
      failing_model.handle_key("7")
      settle_live!(failing_model)
      assert_equal "uplink down", failing_model.live_error
      error_plain = strip_ansi(render_frame(failing_model))
      assert_includes error_plain, "uplink down"
      assert_includes error_plain, "ERROR"
      failing_ws.close
    end
  end

  def test_live_offline_toggle_key_switches_to_live_refresh_and_persists
    with_tmpdir do |dir|
      config = build_config(dir, data: { "network" => { "offline" => true } })
      workspace = HongLing::Store::Workspace.new(config).open
      live_payload = demo_live_payload(lang: "en")
      offline_payload = {
        "items" => [],
        "sources" => [
          { "id" => "google_world", "category" => "world", "label" => "Google News · World", "status" => "offline", "count" => 0 }
        ],
        "fetched_at" => Time.utc(2026, 12, 21, 10, 30, 0).iso8601
      }
      fetcher = -> { config.get("network.offline") == true ? offline_payload : live_payload }
      model = HongLing::TUI::Model.new(config: config, workspace: workspace, lang: "en", env: {}, cols: 112, rows: 34, live_fetcher: fetcher)
      model.handle_key("7")
      settle_live!(model)
      assert model.offline_mode?
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Offline mode: cached signals only"
      assert_includes plain, "press o for live"

      model.handle_key("r")
      assert_includes model.flash[:text], "Offline mode reads cache only"

      model.handle_key("o")
      refute model.offline_mode?
      assert_equal false, config.get("network.offline")
      settle_live!(model)
      assert_equal 5, model.live_items.length
      assert_includes model.flash[:text], "Offline cache disabled"
      live_plain = strip_ansi(render_frame(model))
      assert_includes live_plain, "Live feed"
      refute_includes live_plain, "Offline mode: cached signals only"

      reloaded = HongLing::Config.new(path: config.path, env: {})
      assert_equal false, reloaded.get("network.offline")

      model.handle_key("o")
      assert model.offline_mode?
      assert_equal true, HongLing::Config.new(path: config.path, env: {}).get("network.offline")
      workspace.close
    end
  end

  def test_employee_lead_detail_shows_followup_results_and_search_pivots
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "en")
      outcome = demo_outcome(lang: "en")
      lead = HongLing::Models::Result.new(
        status: "FOUND", kind: "employee_lead", source: "official_website", category: "company", platform: "company_website",
        target_type: "org", target_value: "Acme Labs", title: "Eason Chong",
        url: "https://acme.example/team-profile/", profile_url: "https://acme.example/team-profile/", confidence: 0.75,
        evidence: {
          "company" => "Acme Labs", "job_title" => "Chief Operating Officer",
          "source_page" => "https://acme.example/team-profile/", "extraction" => "html_team_card"
        }
      )
      profile = HongLing::Models::Result.new(
        status: "FOUND", kind: "person_profile", source: "person_followup", category: "company", platform: "github",
        target_type: "org", target_value: "Acme Labs", title: "Eason Chong",
        url: "https://github.com/Eason-Chong", profile_url: "https://github.com/Eason-Chong", confidence: 0.84,
        evidence: { "lead_name" => "Eason Chong", "company" => "Acme Labs", "job_title" => "Chief Operating Officer", "github_login" => "Eason-Chong" }
      )
      mention = HongLing::Models::Result.new(
        status: "FOUND", kind: "person_media_mention", source: "person_followup", category: "company", platform: "google_news",
        target_type: "org", target_value: "Acme Labs", title: "Eason Chong named COO at Acme Labs",
        url: "https://news.example/eason", profile_url: "https://news.example/eason", confidence: 0.65,
        evidence: { "lead_name" => "Eason Chong", "company" => "Acme Labs", "job_title" => "Chief Operating Officer" }
      )
      outcome.results = [lead, profile, mention]
      model.adopt_outcome(outcome)
      renderer = HongLing::TUI::Renderer.new(model, cols: 112, rows: 34, color: true)
      detail = renderer.send(:detail_lines_for, lead, 84).map { |line| strip_ansi(line) }.join("
")
      assert_includes detail, "Further investigation · 2 auto lead(s)"
      assert_includes detail, "public profile"
      assert_includes detail, "https://github.com/Eason-Chong"
      assert_includes detail, "public coverage"
      assert_includes detail, "https://news.example/eason"
      assert_includes detail, "Continue searching"
      assert_includes detail, "Google:"
      assert_includes detail, "Baidu:"
      assert_includes detail, "LinkedIn people:"
      assert_includes detail, "GitHub users:"
      refute_includes detail, "No additional public profiles"
      ws.close
    end
  end

  def test_responsive_layouts_fit_narrow_and_small_screens
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      outcome = demo_outcome
      ws.runs.create(outcome.run)
      outcome.run.summary = outcome.counts
      ws.finalize_run(run: outcome.run, results: outcome.results, graph: outcome.graph)
      model.adopt_outcome(outcome)
      model.refresh_runs!

      [[72, 56], [80, 24], [50, 16], [40, 12]].each do |cols, rows|
        %i[results graph runs catalog settings scan live].each do |tab|
          model.instance_variable_set(:@tab, tab)
          frame = render_frame(model, cols: cols, rows: rows)
          assert_frame_geometry(frame, cols, rows)
          plain = strip_ansi(frame)
          refute_includes plain, "92×28"
          assert_includes plain, "HONGLING"
        end
      end

      # 极窄/极矮窗口也应输出完整帧，而不是硬性拒绝渲染。
      [[30, 8], [20, 5]].each do |cols, rows|
        model.instance_variable_set(:@tab, :results)
        frame = render_frame(model, cols: cols, rows: rows)
        assert_frame_geometry(frame, cols, rows)
        plain = strip_ansi(frame)
        assert_includes plain, "HONGLING"
        assert_includes plain, "FOUND"
      end

      # 窄屏下的扫描进度视图。
      model.instance_variable_set(:@tab, :scan)
      model.instance_variable_set(:@scanning, true)
      model.instance_variable_set(:@scan_status, :running)
      model.handle_event([:phase, { "stage" => "collect", "total" => 10, "workers" => 4 }])
      frame = render_frame(model, cols: 50, rows: 16)
      assert_frame_geometry(frame, 50, 16)
      assert_includes strip_ansi(frame), "10"
      ws.close
    end
  end

  def test_termux_friendly_medium_dual_column_and_tall_compact_layouts
    with_tmpdir do |dir|
      # 76×57 是手机终端常见的宽高组合：使用完整双栏、精简页头与全部六个页签，不再退化成巨大空白表单。
      model, ws, = new_model(dir, cols: 76, rows: 57, lang: "zh")
      model.form_inputs[:username] = "ctkqiang"
      frame = render_frame(model, cols: 76, rows: 57)
      assert_frame_geometry(frame, 76, 57)
      plain = strip_ansi(frame)
      %w[1\ 扫描 2\ 结果 3\ 关系图 4\ 历史 5\ 工具目录 6\ 设置 7\ 情报流].each do |tab|
        assert_includes plain, tab
      end
      assert_includes plain, "新建被动调查"
      assert_includes plain, "范围与行动安全"
      assert_includes plain, "中国平台处理器"
      assert_includes plain, "OSINT Framework 工具"
      refute_includes plain, "Tab 切换 · ? 帮助"
      category_rows = plain.split(/\r?\n/).select { |line| line.include?("✓ 用户名 / 社交") || line.include?("✓ 邮箱元数据") || line.include?("✓ 电话号码") }
      assert_operator category_rows.length, :>=, 2
      category_rows.each { |line| refute_includes line, "…", "medium layout category label should not be ellipsized: #{line}" }

      model.adopt_outcome(demo_outcome(lang: "zh"))
      result_frame = render_frame(model, cols: 76, rows: 57)
      assert_frame_geometry(result_frame, 76, 57)
      result_plain = strip_ansi(result_frame)
      assert_includes result_plain, "已找到 3"
      assert_includes result_plain, "受阻 2"
      assert_includes result_plain, "未找到 1"
      assert_includes result_plain, "错误 1"
      assert_includes result_plain, "‹ 已确认 ›"
      assert_includes result_plain, "显示 3 / 共 7"
      assert_includes result_plain, "结果详情"
      assert_includes result_plain, "证据字段"
      refute_includes result_plain, "✖…"

      # 50×40 竖屏紧凑布局：表单下方展示范围与工作区摘要卡，避免大片空白，提示完整换行。
      compact, compact_ws, = new_model(File.join(dir, "compact"), cols: 50, rows: 40, lang: "zh")
      compact.form_inputs[:username] = "ctkqiang"
      compact_frame = render_frame(compact)
      assert_frame_geometry(compact_frame, 50, 40)
      compact_plain = strip_ansi(compact_frame)
      assert_includes compact_plain, "范围与工作区"
      assert_includes compact_plain, "中国平台处理器: 19"
      assert_includes compact_plain, "OSINT Framework 工具: 1167"
      assert_includes compact_plain, "仅查询公开来源"
      hint_lines = compact_plain.split(/\r?\n/).select { |line| line.include?("编辑文本或切换选项") }
      refute_empty hint_lines
      hint_lines.each { |line| refute_includes line, "…" }

      # 40 列窄屏上九个分类芯片自动改为单列，长标签不再被截断。
      narrow, narrow_ws, = new_model(File.join(dir, "narrow"), cols: 40, rows: 34, lang: "en")
      narrow_plain = strip_ansi(render_frame(narrow))
      assert_includes narrow_plain, "✓ Email metadata"
      assert_includes narrow_plain, "✓ Phone numbers"
      assert_includes narrow_plain, "✓ Domain & DNS"
      compact_ws.close
      narrow_ws.close
      ws.close
    end
  end

  def test_dynamic_layout_switches_per_tab_between_wide_stacked_compact_and_minimal
    with_tmpdir do |dir|
      model, ws, = new_model(dir, cols: 76, rows: 57, lang: "en")
      renderer = HongLing::TUI::Renderer.new(model, cols: 76, rows: 57, color: false)
      # 76×57 扫描/历史/目录使用精简页头双栏，结果与关系图改为全宽上下堆叠。
      assert_equal :wide, renderer.layout_mode
      assert_includes strip_ansi(renderer.render), "Scope & OPSEC"
      model.adopt_outcome(demo_outcome)
      assert_equal :stacked, renderer.layout_mode
      stacked_results = strip_ansi(renderer.render)
      assert_frame_geometry(renderer.render, 76, 57)
      assert_includes stacked_results, "/ search"
      assert_includes stacked_results, "Finding detail"
      assert_includes stacked_results, "Blue Investigator"
      %w[1\ Scan 2\ Results 3\ Graph 4\ Runs 5\ Catalog 6\ Settings 7\ Live].each { |tab| assert_includes stacked_results, tab }
      refute_includes stacked_results, "Tab switch · ? help"

      model.switch_tab(:graph)
      assert_equal :stacked, renderer.layout_mode
      stacked_graph = strip_ansi(renderer.render)
      assert_frame_geometry(renderer.render, 76, 57)
      assert_includes stacked_graph, "Hexagon link chart"
      assert_includes stacked_graph, "Selected node"
      assert_includes stacked_graph, "HAS_PROFILE"

      model.switch_tab(:runs)
      assert_equal :wide, renderer.layout_mode
      model.switch_tab(:catalog)
      assert_equal :wide, renderer.layout_mode
      model.switch_tab(:results)
      model.switch_tab(:scan)
      assert_equal :wide, renderer.layout_mode

      assert_equal :compact, HongLing::TUI::Renderer.new(model, cols: 50, rows: 57).layout_mode
      assert_equal :compact, HongLing::TUI::Renderer.new(model, cols: 112, rows: 20).layout_mode
      assert_equal :wide, HongLing::TUI::Renderer.new(model, cols: 112, rows: 34).layout_mode
      assert_equal :minimal, HongLing::TUI::Renderer.new(model, cols: 30, rows: 8).layout_mode
      ws.close
    end
  end

  def test_compact_results_and_graph_render_detail_panels_without_array_garbage
    with_tmpdir do |dir|
      model, ws, = new_model(dir, cols: 50, rows: 57, lang: "zh")
      outcome = demo_outcome(lang: "zh")
      outcome.run.summary.merge!(
        "found" => 87, "gated_manual" => 141, "not_found" => 251,
        "error" => 21, "skipped" => 1, "total" => 501
      )
      model.adopt_outcome(outcome)
      frame = render_frame(model)
      assert_frame_geometry(frame, 50, 57)
      plain = strip_ansi(frame)
      # 修复紧凑结果页把详情盒数组当字符串渲染导致的 ["\e[... 乱码，同时详情面板可见。
      refute_includes plain, "\\e["
      refute_includes plain, "[\""
      assert_includes plain, "结果详情"
      assert_includes plain, "证据字段"
      assert_includes plain, "Blue Investigator"
      # 状态摘要在 50 列下自动分行，错误与跳过计数不再被截断为省略号。
      assert_includes plain, "已找到 87"
      assert_includes plain, "受阻 141"
      assert_includes plain, "未找到 251"
      assert_includes plain, "错误 21"
      assert_includes plain, "跳过 1"
      refute_includes plain, "错误 21…"
      # 底部栏切换为窄屏精简提示。
      assert_includes plain, "↑↓ 移动 · f 筛选 · / 搜索 · s 排序 · ? · q"

      # 紧凑关系图同样需要正常拼接节点详情盒，而不是输出数组字符串。
      model.switch_tab(:graph)
      graph_frame = render_frame(model)
      assert_frame_geometry(graph_frame, 50, 57)
      graph_plain = strip_ansi(graph_frame)
      refute_includes graph_plain, "\\e["
      refute_includes graph_plain, "[\""
      assert_includes graph_plain, "选中节点"
      assert_includes graph_plain, "关联关系 (3)"
      assert_includes graph_plain, "HAS_PROFILE"
      ws.close
    end
  end

  def test_theme_setting_cycles_palette_immediately_and_persists
    with_tmpdir do |dir|
      model, ws, config = new_model(dir)
      theme_index = HongLing::TUI::Model::SETTINGS_ITEMS.index { |item| item[:key] == :theme }
      refute_nil theme_index
      model.instance_variable_set(:@tab, :settings)
      model.instance_variable_set(:@settings_cursor, theme_index)
      plain = strip_ansi(render_frame(model))
      assert_includes plain, "Color theme"
      assert_includes plain, "Crimson Ops"

      model.handle_key("\e[C")
      assert_equal "matrix", config.get("ui.theme")
      assert_includes model.flash[:text], "Terminal Green"
      reloaded = HongLing::Config.new(path: config.path, env: {})
      assert_equal "matrix", reloaded.get("ui.theme")
      assert_includes render_frame(model), "38;2;43;255;106"
      ws.close
    end
  end

  def test_scan_progress_events_and_completion_flow
    with_tmpdir do |dir|
      model, ws, = new_model(dir)
      outcome = demo_outcome
      model.form_inputs[:username] = "blue"
      model.handle_event([:run_started, { "run" => outcome.run }])
      model.instance_variable_set(:@scanning, true)
      model.instance_variable_set(:@scan_status, :running)
      model.handle_event([:phase, { "stage" => "collect", "total" => 12, "workers" => 4 }])
      model.handle_event([:job_done, { "stage" => "collect", "job" => "j1" }])
      model.handle_event([:result, { "result" => outcome.results[0] }])
      model.handle_event([:result, { "result" => outcome.results[3] }])
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "Scan in progress"
      assert_includes plain, "1/12"
      assert_includes plain, "Live findings"
      assert_includes plain, "GATED"
      assert_includes plain, "This investigation"
      assert_includes plain, "Mode: live public-source queries"
      refute_includes plain, "e.g. example.com"
      model.handle_event([:finished, { "outcome" => outcome }])
      model.handle_event([:done, outcome])
      refute model.scanning
      assert_equal :results, model.tab
      assert_equal outcome, model.outcome
      assert_equal "completed", model.scan_status.to_s
      ws.close
    end
  end

  def test_chinese_scan_progress_uses_localized_summary_and_status_labels
    with_tmpdir do |dir|
      model, ws, = new_model(dir, lang: "zh")
      outcome = demo_outcome(lang: "zh")
      model.form_inputs[:username] = "blue"
      model.form_inputs[:domain] = "example.com"
      model.handle_event([:run_started, { "run" => outcome.run }])
      model.instance_variable_set(:@scanning, true)
      model.instance_variable_set(:@scan_status, :running)
      model.handle_event([:phase, { "stage" => "collect", "total" => 10, "workers" => 4 }])
      model.handle_event([:result, { "result" => outcome.results[0] }])
      model.handle_event([:result, { "result" => outcome.results[3] }])
      frame = render_frame(model)
      assert_frame_geometry(frame, 112, 34)
      plain = strip_ansi(frame)
      assert_includes plain, "本次调查"
      assert_includes plain, "调查目标"
      assert_includes plain, "已选分类"
      assert_includes plain, "平台范围"
      assert_includes plain, "实时查询"
      assert_includes plain, "正在检查 10 个平台与数据源"
      assert_includes plain, "已找到"
      assert_includes plain, "受阻未判定"
      ws.close
    end
  end
end
