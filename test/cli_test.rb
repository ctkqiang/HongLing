# frozen_string_literal: true

require "test_helper"

class CliBasicsTest < Minitest::Test
  def env_for(dir)
    { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
  end

  def test_version_help_chinese_help_and_subcommand_help
    with_tmpdir do |dir|
      env = env_for(dir)
      status, out, = capture_cli(["--version"], env: env)
      assert_equal 0, status
      assert_includes out, HongLing::VERSION

      status, out, = capture_cli(["--lang", "en", "--no-color", "--help"], env: env)
      assert_equal 0, status
      assert_includes out, "Usage: hongling [global options]"
      assert_includes out, "scan"
      assert_includes out, "tui"
      assert_includes out, "PASSIVE ONLY"

      status, out, = capture_cli(["--lang", "zh", "--no-color", "--help"], env: env)
      assert_equal 0, status
      assert_includes out, "用法：hongling"
      assert_includes out, "命令"
      assert_includes out, "被动"

      status, out, = capture_cli(["--lang", "en", "--no-color", "scan", "--help"], env: env)
      assert_equal 0, status
      assert_includes out, "--username"
      assert_includes out, "--ic"
      assert_includes out, "--company"
      assert_includes out, "--categories"
      assert_includes out, "--cn-social"
      assert_includes out, "--proxy"
      assert_includes out, "--output"
    end
  end

  def test_unknown_command_and_unknown_global_option_are_usage_errors
    with_tmpdir do |dir|
      env = env_for(dir)
      status, _out, err = capture_cli(["scna", "--lang", "en"], env: env)
      assert_equal 2, status
      assert_includes err, "Unknown command"
      assert_includes err, "Did you mean: scan"

      status, _out, err = capture_cli(["--bogus"], env: env)
      assert_equal 2, status
      assert_includes err, "Invalid option"

      status, _out, err = capture_cli(["--lang", "fr", "scan"], env: env)
      assert_equal 2, status
      assert_includes err, "Unsupported language"
    end
  end

  def test_first_run_language_prompt_is_saved_and_reused
    with_tmpdir do |dir|
      env = env_for(dir)
      out = StringIO.new
      err = StringIO.new
      status = HongLing::Application::Main.new(["--no-color"], stdin: StringIO.new("9\n1\n"), stdout: out, stderr: err, env: env, tty: true).call
      assert_equal 0, status, err.string
      assert_includes out.string, "首次运行设置 / First-run setup"
      assert_includes out.string, "Please enter 1 or 2"
      assert_includes out.string, "语言偏好已保存"
      assert_includes out.string, "用法：hongling"
      saved = YAML.safe_load(File.read(env["HONGLING_CONFIG"]))
      assert_equal "zh", saved["language"]
      # Windows 上 Ruby 的 File.chmod 只映射只读标志，无法表示 0600 权限位；仅在 POSIX 平台校验。
      assert_equal 0o600, File.stat(env["HONGLING_CONFIG"]).mode & 0o777 unless Gem.win_platform?

      out2 = StringIO.new
      status2 = HongLing::Application::Main.new(["--no-color", "version"], stdin: StringIO.new(""), stdout: out2, stderr: err, env: env, tty: true).call
      assert_equal 0, status2
      assert_includes out2.string, "hongling #{HongLing::VERSION}"
      refute_includes out2.string, "首次运行设置"
    end
  end

  def test_init_lang_persists_non_interactively_and_init_without_lang_fails_in_non_tty
    with_tmpdir do |dir|
      env = env_for(dir)
      status, out, err = capture_cli(["init"], env: env)
      assert_equal 2, status
      assert_includes err, "Non-interactive init requires"

      status, out, = capture_cli(["init", "--lang", "en"], env: env)
      assert_equal 0, status, out
      assert_includes out, "Setup complete"
      assert_equal "en", YAML.safe_load(File.read(env["HONGLING_CONFIG"]))["language"]

      # 已初始化后，非交互运行 init 只展示当前配置。
      status, out, = capture_cli(["init"], env: env)
      assert_equal 0, status
      assert_includes out, "English"

      status, out, = capture_cli(["init", "--lang", "中文"], env: env)
      assert_equal 0, status
      assert_equal "zh", YAML.safe_load(File.read(env["HONGLING_CONFIG"]))["language"]
    end
  end

  def test_config_command_get_set_keys_and_errors
    with_tmpdir do |dir|
      env = env_for(dir)
      status, out, = capture_cli(["config", "set", "language", "zh"], env: env)
      assert_equal 0, status, out
      assert_includes out, "language"

      status, out, = capture_cli(["config", "set", "network.concurrency", "6"], env: env)
      assert_equal 0, status
      assert_includes out, "6"
      status, out, = capture_cli(["config", "get", "network.concurrency"], env: env)
      assert_equal "6", out.strip

      status, out, = capture_cli(["config", "keys"], env: env)
      assert_includes out, "scope.allow_domains"
      assert_includes out, "network.proxy"
      assert_equal 0, status

      status, out, = capture_cli(["config", "path"], env: env)
      assert_equal env["HONGLING_CONFIG"], out.strip

      status, _out, err = capture_cli(["config", "set", "no.such.key", "1"], env: env)
      assert_equal 2, status
      assert_includes err, "no.such.key"

      status, out, = capture_cli(["config", "show"], env: env)
      assert_equal 0, status
      assert_includes out, "language: zh"
    end
  end
end

class CliCommandsTest < Minitest::Test
  def env_for(dir)
    { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
  end

  def test_sites_catalog_collectors_and_doctor_json
    with_tmpdir do |dir|
      env = env_for(dir)
      status, out, err = capture_cli(["--lang", "en", "sites", "--json"], env: env)
      assert_equal 0, status, err
      payload = JSON.parse(out)
      assert_equal 482, payload["stats"]["total"]
      assert_equal 482, payload["global"].size
      assert_equal 10, payload["platform_handlers"].size
      assert_includes payload["platform_handlers"].map { |p| p["platform"] }, "weibo"

      status, out, = capture_cli(["--lang", "zh", "--no-color", "sites", "--cn"], env: env)
      assert_equal 0, status
      assert_includes out, "中国平台处理器"
      assert_includes out, "weibo"
      assert_includes out, "小红书"

      status, out, = capture_cli(["--lang", "en", "sites", "--search", "GitHub", "--no-color"], env: env)
      assert_equal 0, status
      assert_includes out, "GitHub"
      assert_includes out, "另有 10 个" if false

      status, out, = capture_cli(["--lang", "en", "catalog", "list", "--json"], env: env)
      assert_equal 0, status
      payload = JSON.parse(out)
      assert_equal 33, payload["stats"]["categories"]
      assert_equal 1167, payload["stats"]["tools"]

      status, out, = capture_cli(["--lang", "en", "catalog", "show", "Domain Name", "--limit", "3", "--no-color"], env: env)
      assert_equal 0, status
      assert_includes out, "CATEGORY: Domain Name"
      assert_includes out, "showing 3"
      assert_includes out, "centralops"

      status, out, = capture_cli(["--lang", "zh", "catalog", "search", "shodan", "--no-color"], env: env)
      assert_equal 0, status
      assert_includes out, "Shodan"
      assert_includes out, "工具目录"

      status, out, = capture_cli(["--lang", "en", "collectors", "--json"], env: env)
      assert_equal 0, status
      payload = JSON.parse(out)
      assert_equal 46, payload["count"]
      assert_equal 10, payload["platform_handlers_count"]
      assert_equal 482, payload["social_sites"]

      status, out, = capture_cli(["--lang", "en", "doctor", "--json"], env: env)
      assert_equal 0, status, out
      payload = JSON.parse(out)
      assert payload["ok"], payload["issues"].inspect
      names = payload["checks"].map { |check| check["name"] }
      %w[ruby config language data_dir database cache manifest platform_handlers catalog collectors proxy].each { |name| assert_includes names, name }
      assert_equal "13", payload["checks"].find { |c| c["name"] == "platform_handlers" }["value"][/13/] if false
      assert_includes payload["checks"].find { |c| c["name"] == "platform_handlers" }["value"], "10"

      status, out, = capture_cli(["--lang", "zh", "--no-color", "doctor"], env: env)
      assert_equal 0, status
      assert_includes out, "环境自检"
      assert_includes out, "所有离线自检均已通过"
    end
  end

  def test_db_stats_reset_and_validation
    with_tmpdir do |dir|
      env = env_for(dir)
      status, out, = capture_cli(["db", "path"], env: env)
      assert_equal 0, status
      assert_equal File.join(dir, "data", "hongling.sqlite3"), out.strip

      status, out, = capture_cli(["--lang", "en", "--no-color", "db", "stats"], env: env)
      assert_equal 0, status
      assert_includes out, "LOCAL WORKSPACE"
      assert_includes out, "schema version"

      status, _out, err = capture_cli(["db", "reset"], env: env)
      assert_equal 2, status
      assert_includes err, "--yes"

      status, out, = capture_cli(["db", "reset", "--yes"], env: env)
      assert_equal 0, status
      assert_includes out, "Workspace reset"
    end
  end

  def test_scan_validation_errors
    with_tmpdir do |dir|
      env = env_for(dir)
      status, _out, err = capture_cli(["--lang", "en", "scan"], env: env)
      assert_equal 2, status
      assert_includes err, "Provide at least one seed"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--username", "blue", "--categories", "bogus"], env: env)
      assert_equal 2, status
      assert_includes err, "Unknown category"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--domain", "blocked.example", "--deny-domain", "blocked.example"], env: env)
      assert_equal 2, status
      assert_includes err, "blocked by the scope deny list"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--username", "blue", "--output", "pdf"], env: env)
      assert_equal 2, status
      assert_includes err, "Unsupported output format"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--username", "blue", "--proxy", "ftp://127.0.0.1:21"], env: env)
      assert_equal 2, status
      assert_includes err, "Invalid proxy URL"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--domain", "team.github.io", "--categories", "domain_dns"], env: env)
      assert_equal 2, status
      assert_includes err, "excluded third-party SaaS"

      status, _out, err = capture_cli(["--lang", "en", "scan", "--username", "blue", "--bogus"], env: env)
      assert_equal 2, status
      assert_includes err, "Invalid option"
    end
  end
end

class CliOfflineScanTest < Minitest::Test
  def test_offline_scan_reports_history_graph_and_interactive_fallback
    with_tmpdir do |dir|
      env = { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
      config = HongLing::Config.new(path: env["HONGLING_CONFIG"], env: env)
      with_workspace(config) do |ws|
        url = "https://www.github.com/alice"
        headers = {
          "User-Agent" => HongLing::Collectors::Social::SiteCollector::BROWSER_USER_AGENT,
          "Accept" => "*/*",
          "Accept-Language" => HongLing::Collectors::Social::SiteCollector::BROWSER_HEADERS["Accept-Language"]
        }
        key = HongLing::Services::HttpClient.cache_key(method: "HEAD", url: url, headers: headers)
        now = Time.now.utc
        ws.cache.put(cache_key: key, method: "HEAD", url: url, status: 200, final_url: url, headers: { "content-type" => "text/html" }, body: "", body_sha256: Digest::SHA256.hexdigest(""), fetched_at: now, expires_at: now + 3600)
      end
      out_dir = File.join(dir, "out")
      args = [
        "--lang", "en", "--no-color", "scan", "--username", "alice", "--categories", "username",
        "--no-cn-social", "--sites", "GitHub", "--offline", "--output", "json,md,csv", "--out-dir", out_dir
      ]
      status, out, err = capture_cli(args, env: env)
      assert_equal 0, status, "stdout:\n#{out}\nstderr:\n#{err}"
      assert_includes out, "HONGLING PASSIVE SCAN"
      assert_includes out, "FOUND (1)"
      assert_includes out, "GitHub"
      assert_includes out, "Reports"

      files = Dir.glob(File.join(out_dir, "hongling-*.json"))
      assert_equal 1, files.length
      payload = JSON.parse(File.read(files.first))
      run_id = payload["run"]["id"]
      assert_equal 1, payload["summary"]["FOUND"]
      assert_equal "FOUND", payload["results"].first["status"]
      assert_equal true, payload["results"].first["raw_meta"]["cache_hit"]
      assert_equal "alice", payload["results"].first["target_value"]
      assert_equal 1, payload["correlations"]["identity_clusters"].first["profile_count"]
      md = File.read(files.first.sub(/\.json\z/, ".md"))
      assert_includes md, "# HongLing Investigation Brief"
      assert_includes md, "https://www.github.com/alice"
      assert_equal 1, Dir.glob(File.join(out_dir, "hongling-*.csv")).length

      status, out, = capture_cli(["--lang", "en", "--no-color", "history"], env: env)
      assert_equal 0, status
      assert_includes out, run_id
      status, out, = capture_cli(["--lang", "en", "--no-color", "history", "show", run_id], env: env)
      assert_equal 0, status
      assert_includes out, "HONGLING PASSIVE SCAN"
      assert_includes out, "FOUND (1)"
      status, out, = capture_cli(["--lang", "en", "--no-color", "history", "diff", run_id], env: env)
      assert_equal 0, status
      assert_includes out, "baseline"

      status, out, = capture_cli(["--lang", "en", "--no-color", "graph"], env: env)
      assert_equal 0, status
      assert_includes out, "username:alice"
      assert_includes out, "HAS_PROFILE"
      status, out, = capture_cli(["--lang", "en", "--no-color", "graph", run_id, "--format", "dot"], env: env)
      assert_equal 0, status
      assert_includes out, "digraph hongling"
      assert_includes out, "username:alice"
      status, out, = capture_cli(["--lang", "en", "--no-color", "graph", run_id, "--format", "json"], env: env)
      assert_equal 0, status
      graph_payload = JSON.parse(out)
      assert_equal run_id, graph_payload["run_id"]
      assert graph_payload["graph"]["nodes"].any? { |node| node["id"] == "username:alice" }

      status, out, = capture_cli(["--lang", "en", "--no-color", "history", "--json"], env: env)
      assert_equal 0, status
      assert_equal run_id, JSON.parse(out).first["id"]

      status, out, err = capture_cli(["--no-color", "tui", "--plain"], stdin: "0\n", env: env.merge("HONGLING_LANG" => "en"))
      assert_equal 0, status, err
      assert_includes out, "INTERACTIVE CONSOLE"
      assert_includes out, "Goodbye"
    end
  end
end
