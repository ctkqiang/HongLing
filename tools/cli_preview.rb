# frozen_string_literal: true

# 生成 README 使用的 CLI 终端输出帧（ANSI 文本）。脚本只调用真实的 TerminalReport
# 渲染固定演示数据，不发起任何网络请求，也不读写用户主目录。
# 用法：bundle exec ruby -Ilib tools/cli_preview.rb <output_dir>

require "fileutils"
require "json"
require "hongling"

OUT_DIR = ARGV[0] || File.expand_path("../tmp/cli-frames", __dir__)
FileUtils.mkdir_p(OUT_DIR)
ENV["COLUMNS"] = "96"

def build_outcome(lang)
  seed = HongLing::Models::Seed.new(username: "blue", phone: "13800138000")
  recent_posts = (1..3).map do |index|
    {
      "platform" => "github", "type" => "PushEvent",
      "title" => "pushed to blue/hongling #{index}", "summary" => "commit #{index}",
      "url" => "https://github.com/blue/hongling/commit/#{index}",
      "published_at" => "2026-12-1#{index}T09:30:00Z"
    }
  end
  github = HongLing::Models::Result.new(
    status: "FOUND", kind: "profile", source: "github_api", category: "public_code", platform: "github",
    target_type: "username", target_value: "blue", title: "blue", slug: "profile",
    profile_url: "https://github.com/blue", url: "https://api.github.com/users/blue", confidence: 0.97,
    evidence: { "login" => "blue", "public_repos" => 12, "followers" => 128, "recent_posts" => recent_posts },
    raw_meta: { "http_status" => 200 }
  )
  phone_title = lang == "zh" ? "中国移动 · 手机 · +8613800138000" : "China Mobile · mobile · +8613800138000"
  phone = HongLing::Models::Result.new(
    status: "FOUND", kind: "phone_info", source: "phone_intel", category: "phone_metadata",
    subcategory: "phone", platform: "phone", target_type: "phone", target_value: "+8613800138000",
    title: phone_title, url: "https://www.baidu.com/s?wd=%22%2B8613800138000%22", confidence: 0.95,
    evidence: {
      "e164" => "+8613800138000", "country" => "China", "carrier" => "China Mobile",
      "carrier_zh" => "中国移动", "line_type" => "mobile", "line_type_zh" => "手机"
    },
    raw_meta: { "probe_performed" => false }
  )
  weibo = HongLing::Models::Result.new(
    status: "GATED_MANUAL", kind: "manual", source: "platform", category: "username", platform: "weibo",
    target_type: "username", target_value: "blue", title: "Weibo 微博",
    profile_url: "https://weibo.com/n/blue", confidence: 0.3,
    evidence: { "gate_reason" => "weibo_visitor_wall", "http_status" => 200 }
  )
  gitlab = HongLing::Models::Result.new(
    status: "NOT_FOUND", kind: "profile", source: "platform", category: "username", platform: "GitLab",
    target_type: "username", target_value: "blue", title: "GitLab", confidence: 0.0,
    evidence: { "http_status" => 404 }
  )
  results = [github, phone, weibo, gitlab]
  previous = [
    HongLing::Models::Result.new(
      status: "GATED_MANUAL", kind: "profile", source: "github_api", category: "public_code", platform: "github",
      target_type: "username", target_value: "blue", title: "GitHub", slug: "profile",
      profile_url: "https://github.com/blue", confidence: 0.3, evidence: { "gate_reason" => "github_rate_limited" }
    )
  ]
  diff = HongLing::Pipeline::Diff.between(previous, results, previous_run_id: "run_20261219T180000Z_prev01")
  run = HongLing::Models::Run.new(
    id: "run_20261220T093000Z_demo01", started_at: Time.utc(2026, 12, 20, 9, 30, 0),
    finished_at: Time.utc(2026, 12, 20, 9, 30, 4), status: "completed", locale: lang,
    seed: seed, categories: %w[username public_code phone_metadata],
    previous_run_id: "run_20261219T180000Z_prev01"
  )
  run.summary = {
    "total" => results.length, "found" => 2, "gated_manual" => 1, "not_found" => 1,
    "error" => 0, "skipped" => 0, "new_findings" => diff.new_count
  }
  reports = {
    "md" => "reports/hongling-run_20261220T093000Z_demo01.md",
    "json" => "reports/hongling-run_20261220T093000Z_demo01.json"
  }
  HongLing::Pipeline::Outcome.new(
    run: run, results: results, graph: HongLing::Models::Graph.new, diff: diff,
    correlations: {}, previous_run: nil, categories: run.categories, reports: reports
  )
end

manifest = []
%w[en zh].each do |lang|
  theme = HongLing::UI::Theme.new(io: StringIO.new, color: true, unicode: true)
  report = HongLing::Report::TerminalReport.new(theme: theme, lang: lang).render(build_outcome(lang))
  command = 'hongling scan --username blue --phone 13800138000 --categories username,public_code,phone_metadata --output json,md'
  prompt = "\e[1;91m❯\e[0m \e[1;97m#{command}\e[0m"
  frame = ([prompt, ""] + report.split("\n")).join("\r\n")
  # 末尾补一个换行，让 Carbon 窗口底部留出与终端一致的呼吸空间。
  frame += "\r\n"
  name = "cli-scan-#{lang}"
  File.write(File.join(OUT_DIR, "#{name}.ansi"), frame)
  manifest << {
    "ansi" => "#{name}.ansi", "png" => "#{name}.png",
    "title" => lang == "zh" ? "hongling scan · 红绫 CLI" : "hongling scan · HongLing CLI",
    "lang" => lang, "window_size" => "1224,1140"
  }
end

File.write(File.join(OUT_DIR, "manifest.json"), JSON.pretty_generate(manifest))
puts "Wrote #{manifest.length} frames to #{OUT_DIR}"
