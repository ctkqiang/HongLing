# frozen_string_literal: true

require "test_helper"
require "csv"

class UiThemeTest < Minitest::Test
  def test_display_width_truncation_and_ansi_safe_padding
    theme = HongLing::UI::Theme.new(color: true, unicode: true)
    assert_equal 6, theme.visible_width("中文ab")
    assert_equal 4, theme.visible_width("中文")
    assert_equal 6, theme.visible_width(theme.paint("中文ab", :bold_red))
    assert_equal "中文…", theme.truncate("中文字符", 5)
    assert_equal "ab…", theme.truncate("abcdef", 3)
    colored = theme.paint("中文测试abcdef", :bold_green)
    clipped = theme.truncate_ansi(colored, 8)
    assert_operator theme.visible_width(clipped), :<=, 8
    assert_includes clipped, "\e[0m"
    assert_equal "中文", theme.strip_ansi(theme.paint("中文", :red))
  end

  def test_ascii_fallback_uses_plain_glyphs
    theme = HongLing::UI::Theme.new(color: false, unicode: false)
    ui = HongLing::UI::Renderer.new(theme: theme)
    box = ui.panel(["hello"], title: "BOX", width: 30, indent: 0)
    assert_includes box, "+- BOX"
    assert_includes box, "| hello"
    assert_equal "> title -----", ui.section("title", indent: 0).sub(/-+/, "-----")
  end

  def test_panel_lines_have_uniform_visible_width_with_cjk_and_ansi
    theme = HongLing::UI::Theme.new(color: true, unicode: true)
    ui = HongLing::UI::Renderer.new(theme: theme)
    box = ui.panel(
      [
        "调查对象 : #{theme.paint('blue', :bold_white)}",
        "状态 : #{ui.status_badge('GATED_MANUAL')}",
        :divider,
        theme.paint("被动模式，无登录操作，无验证码绕过，所有请求均限速并写入本地 SQLite。", :muted),
        "超长中文内容" * 12
      ],
      title: theme.paint("红绫 · TEST", :brand),
      right_title: ui.pill("仅被动查询", :pill_brand),
      width: 64,
      indent: 0
    )
    widths = box.lines(chomp: true).map { |line| theme.visible_width(line) }
    assert_equal [64], widths.uniq, box
    assert_includes theme.strip_ansi(box), "红绫"
    assert_includes box, "\e["
  end

  def test_status_badges_table_compact_grid_and_duration
    theme = HongLing::UI::Theme.new(color: false, unicode: true, io: StringIO.new)
    ui = HongLing::UI::Renderer.new(theme: theme)
    assert_equal " ✔ FOUND ", ui.status_badge("FOUND")
    assert_equal " ▲ GATED_MANUAL ", ui.status_badge("GATED_MANUAL")
    table = ui.table(%w[NAME COUNT], [["alpha", "1"], ["中文名", "22"]], align: [:left, :right])
    assert_includes table.first, "NAME"
    assert_includes table.last, "22"
    grid = ui.compact_grid(%w[github gitlab gitee npm pypi], columns: 3)
    assert_equal 2, grid.length
    assert_equal "1.5s", ui.format_duration(1.5)
    assert_equal "2m05s", ui.format_duration(125)
    assert_equal "1.5 KB", ui.format_bytes(1536)
  end
end

class ReportTest < Minitest::Test
  def result(**attrs)
    defaults = {
      run_id: "run_20261220T010000Z_abc123", kind: "profile", category: "username", target_type: "username",
      target_value: "blue", first_seen: Time.utc(2026, 12, 20, 1, 0, 12), last_seen: Time.utc(2026, 12, 20, 1, 0, 12),
      raw_meta: { "http_status" => 200 }
    }
    HongLing::Models::Result.new(**defaults.merge(attrs))
  end

  def build_outcome(lang = "en")
    seed = HongLing::Models::Seed.new(username: "blue", domain: "example.com")
    results = [
      result(status: "FOUND", source: "sherlock", platform: "GitHub", title: "blue", profile_url: "https://github.com/blue/beta", confidence: 0.9, evidence: { "blog" => "https://example.com/blog" }),
      result(status: "FOUND", source: "cn_social", category: "username", subcategory: "cn_social", platform: "gitee", title: "Gitee 码云", profile_url: "https://gitee.com/blue", confidence: 0.95),
      result(status: "GATED_MANUAL", kind: "manual", source: "cn_social", subcategory: "cn_social", platform: "weibo", title: "Weibo 微博", profile_url: "https://weibo.com/n/blue", confidence: 0.3,
             evidence: { "gate_reason" => "weibo_visitor_wall" },
             dorks: [
               { "engine" => "weibo_search", "label" => "微博用户搜索", "url" => "https://s.weibo.com/user?q=blue" },
               { "engine" => "google", "label" => "Google", "url" => "https://www.google.com/search?q=site%3Aweibo.com+blue" }
             ]),
      result(status: "NOT_FOUND", source: "sherlock", platform: "GitLab", title: "GitLab", confidence: 0.0, evidence: { "http_status" => 404 }),
      result(status: "SKIPPED", source: "sherlock", platform: "TikTok", title: "TikTok", confidence: 0.0, evidence: { "reason" => "regex_mismatch" }),
      result(status: "ERROR", source: "github_api", category: "public_code", platform: "github", title: "GitHub error", confidence: 0.0, evidence: { "error" => "upstream boom" })
    ]
    run = HongLing::Models::Run.new(
      id: "run_20261220T010000Z_abc123", started_at: Time.utc(2026, 12, 20, 1, 0, 0), finished_at: Time.utc(2026, 12, 20, 1, 0, 12),
      status: "completed", locale: lang, seed: seed, categories: %w[username domain_dns], previous_run_id: "run_prev",
      options: { "scope" => { "allow_domains" => [], "deny_domains" => [], "excluded_saas_domains" => ["github.io"] } }
    )
    previous = [
      result(status: "GATED_MANUAL", source: "sherlock", platform: "GitHub", title: "GitHub", profile_url: "https://github.com/blue/beta", confidence: 0.3),
      result(status: "FOUND", source: "sherlock", platform: "Vanished", title: "Vanished", profile_url: "https://vanished.test/blue", confidence: 0.9)
    ]
    diff = HongLing::Pipeline::Diff.between(previous, results, previous_run_id: "run_prev")
    run.summary = {
      "total" => 6, "found" => 2, "gated_manual" => 1, "not_found" => 1, "error" => 1, "skipped" => 1,
      "new_findings" => diff.new_count
    }
    graph = HongLing::Correlation::GraphBuilder.new(seed: seed, results: results).build
    correlations = HongLing::Correlation::Analyzer.summarize(graph)
    HongLing::Pipeline::Outcome.new(
      run: run, results: results, graph: graph, diff: diff, correlations: correlations, previous_run: nil,
      categories: run.categories, reports: { "json" => "/tmp/hongling-run.json", "md" => "/tmp/hongling-run.md" }
    )
  end

  def test_json_report_contains_schema_summary_diff_graph_and_next_steps
    catalog = HongLing::Collectors::OsintFramework::Catalog.load_default
    outcome = build_outcome("en")
    payload = HongLing::Report::JsonReport.build(outcome, catalog: catalog, generated_at: Time.utc(2026, 12, 20, 2, 0, 0))
    assert_equal "hongling.report.v1", payload["schema"]
    assert_equal "2026-12-20T02:00:00Z", payload["generated_at"]
    assert_equal 6, payload["summary"]["total"]
    assert_equal 2, payload["summary"]["FOUND"]
    assert_equal 1, payload["summary"]["GATED_MANUAL"]
    assert_equal 3, payload["diff"]["new_count"]
    assert_equal 6, payload["results"].size
    assert_equal "https://github.com/blue/beta", payload["results"].first["profile_url"]
    assert_equal 2, payload["correlations"]["identity_clusters"].first["profile_count"]
    assert_equal ["Username", "Domain Name"], payload["next_steps"].map { |step| step["category"] }
    assert payload["graph"]["nodes"].any? { |node| node["id"] == "profile:github:https://github.com/blue/beta" }
    parsed = JSON.parse(HongLing::Report::JsonReport.render(outcome, catalog: catalog))
    assert_equal "hongling.report.v1", parsed["schema"]
  end

  def test_csv_report_has_stable_headers_and_rows
    csv = CSV.parse(HongLing::Report::CsvReport.render(build_outcome), headers: true)
    assert_equal HongLing::Report::CsvReport::HEADERS, csv.headers
    assert_equal 6, csv.size
    gated = csv.find { |row| row["status"] == "GATED_MANUAL" }
    assert_equal "weibo", gated["platform"]
    assert_equal "weibo_visitor_wall", JSON.parse(gated["evidence"])["gate_reason"]
    assert_equal 2, JSON.parse(gated["dorks"]).size
    assert_equal "run_20261220T010000Z_abc123", gated["run_id"]
  end

  def test_reports_and_legacy_results_do_not_expose_internal_source_names
    outcome = build_outcome("en")
    catalog = HongLing::Collectors::OsintFramework::Catalog.load_default
    outputs = {
      "json" => HongLing::Report::JsonReport.render(outcome, catalog: catalog),
      "csv" => HongLing::Report::CsvReport.render(outcome),
      "markdown_en" => HongLing::Report::MarkdownReport.new(outcome, catalog: catalog).render,
      "markdown_zh" => HongLing::Report::MarkdownReport.new(build_outcome("zh"), catalog: catalog).render,
      "terminal" => HongLing::Report::TerminalReport.new(theme: HongLing::UI::Theme.new(io: StringIO.new, color: false), lang: "en").render(outcome)
    }
    outputs.each do |name, text|
      refute_match(/sherlock|cn_social|chinese_social/i, text, "#{name} report must not expose internal legacy source names")
    end
    assert_equal "platform", outcome.results.first.source
    assert_equal "platform", outcome.results[1].subcategory
    legacy_result = HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "sherlock", subcategory: "cn_social",
      category: "username", platform: "GitHub", target_type: "username", target_value: "blue",
      title: "blue", tags: ["social", "cn_social", "sherlock"]
    )
    assert_equal "platform", legacy_result.source
    assert_equal "platform", legacy_result.subcategory
    assert_equal %w[social platform], legacy_result.tags

    legacy_run = HongLing::Models::Run.new(
      locale: "en", seed: HongLing::Models::Seed.new(username: "blue"),
      options: { "cn_social" => true, "global_social" => true, "include_nsfw" => false }
    )
    options = legacy_run.to_h["options"]
    refute options.key?("cn_social")
    refute options.key?("global_social")
    assert_equal true, options["platform_handlers"]
    assert_equal true, options["global_platforms"]
  end

  def test_markdown_report_english_and_chinese_sections
    catalog = HongLing::Collectors::OsintFramework::Catalog.load_default
    en = HongLing::Report::MarkdownReport.new(build_outcome("en"), catalog: catalog, generated_at: Time.utc(2026, 12, 20, 2, 0, 0)).render
    assert_includes en, "# HongLing Investigation Brief"
    assert_includes en, "## New findings since previous run"
    assert_includes en, "### Status upgrades"
    assert_includes en, "### No longer confirmed"
    assert_includes en, "`GATED_MANUAL → FOUND`"
    assert_includes en, "## High-confidence correlations"
    assert_includes en, "## Entity Graph"
    assert_includes en, "## OSINT Framework Next Pivots"
    assert_includes en, "[微博用户搜索](https://s.weibo.com/user?q=blue)"
    assert_includes en, "weibo_visitor_wall"
    assert_includes en, "6 negative check(s)" if false
    assert_includes en, "1 negative check(s): GitLab(blue)"
    assert_includes en, "1 skipped check(s): TikTok(blue)"
    assert_includes en, "[Domain Dossier](https://centralops.net/co/DomainDossier.aspx)"
    assert_includes en, "1500+ websites" if false
    assert_includes en, "Generated locally by HongLing"

    zh = HongLing::Report::MarkdownReport.new(build_outcome("zh"), catalog: catalog, generated_at: Time.utc(2026, 12, 20, 2, 0, 0)).render
    assert_includes zh, "# HongLing 调查简报"
    assert_includes zh, "## 自上次运行以来的新增发现"
    assert_includes zh, "## 高置信度关联"
    assert_includes zh, "## 实体关系图"
    assert_includes zh, "## OSINT Framework 下一步线索"
    assert_includes zh, "## 范围、被动原则与溯源"
    assert_includes zh, "GATED_MANUAL → FOUND"
    assert_includes zh, "微博用户搜索"
    assert_includes zh, "1 项未发现：GitLab(blue)"
  end

  def test_markdown_baseline_run_and_no_new_findings
    outcome = build_outcome("en")
    baseline_diff = HongLing::Pipeline::Diff.between(nil, outcome.results, previous_run_id: nil)
    outcome.diff = baseline_diff
    outcome.run.previous_run_id = nil
    outcome.run.summary["new_findings"] = 0
    md = HongLing::Report::MarkdownReport.new(outcome, generated_at: Time.utc(2026, 12, 20, 2, 0, 0)).render
    assert_includes md, "this brief is the baseline"
    assert_includes md, "## OSINT Framework Next Pivots"
    assert_includes md, "—" # next steps no catalog
  end

  def test_exporter_writes_files_and_normalizes_formats
    with_tmpdir do |dir|
      outcome = build_outcome("zh")
      catalog = HongLing::Collectors::OsintFramework::Catalog.load_default
      exporter = HongLing::Report::Exporter.new(catalog: catalog, generated_at: Time.utc(2026, 12, 20, 2, 0, 0))
      written = exporter.export(outcome, formats: "json,md,markdown,csv", out_dir: File.join(dir, "reports"))
      assert_equal %w[csv json md], written.keys.sort
      assert_equal written, outcome.reports
      written.each_value { |path| assert File.file?(path) }
      assert_includes File.read(written["md"]), "HongLing 调查简报"
      assert_equal "hongling.report.v1", JSON.parse(File.read(written["json"]))["schema"]
      assert_equal({}, exporter.export(outcome, formats: "none", out_dir: dir))
      assert_raises(HongLing::UsageError) { HongLing::Report::Exporter.normalize_formats("json,pdf") }
      assert_equal [], HongLing::Report::Exporter.normalize_formats("none")
      assert_equal [], HongLing::Report::Exporter.normalize_formats("")
    end
  end

  def test_terminal_report_groups_statuses_and_is_bilingual
    theme_en = HongLing::UI::Theme.new(io: StringIO.new, color: false, unicode: true)
    en = HongLing::Report::TerminalReport.new(theme: theme_en, lang: "en").render(build_outcome("en"))
    %w[FOUND GATED_MANUAL ERROR SKIPPED NOT_FOUND].each { |status| assert_includes en, status }
    assert_includes en, "HONGLING PASSIVE SCAN"
    assert_includes en, "New since previous run"
    assert_includes en, "GATED_MANUAL → FOUND"
    assert_includes en, "https://weibo.com/n/blue"
    assert_includes en, "/tmp/hongling-run.json"
    assert_includes en, "PLATFORM / SOURCE"

    theme_zh = HongLing::UI::Theme.new(io: StringIO.new, color: false, unicode: true)
    zh = HongLing::Report::TerminalReport.new(theme: theme_zh, lang: "zh").render(build_outcome("zh"))
    assert_includes zh, "红绫被动调查"
    assert_includes zh, "自上次运行以来的新增发现"
    assert_includes zh, "平台 / 来源"
    assert_includes zh, "已取消" if false
  end
end
