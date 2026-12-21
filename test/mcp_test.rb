# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

class McpServerTest < Minitest::Test
  def mcp_env(dir)
    { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
  end

  def prepare_config(env, data = {})
    config = HongLing::Config.new(path: env["HONGLING_CONFIG"], env: env)
    data.each { |key, value| config.set!(key, value) }
    config.language ||= "en"
    config.save!
    config
  end

  def run_mcp(env, messages, raw_lines: [])
    input = +""
    messages.each { |message| input << JSON.generate(message) << "\n" }
    raw_lines.each { |line| input << line << "\n" }
    stdin = StringIO.new(input)
    stdout = StringIO.new
    stderr = StringIO.new
    HongLing::MCP::Server.new(stdin: stdin, stdout: stdout, stderr: stderr, env: env).run
    responses = stdout.string.lines.map { |line| JSON.parse(line) }
    [responses, stderr.string, stdout.string]
  end

  def request(id, method, params = nil)
    message = { "jsonrpc" => "2.0", "id" => id, "method" => method }
    message["params"] = params unless params.nil?
    message
  end

  def notification(method, params = nil)
    message = { "jsonrpc" => "2.0", "method" => method }
    message["params"] = params unless params.nil?
    message
  end

  def tool_call(id, name, arguments = {})
    request(id, "tools/call", { "name" => name, "arguments" => arguments })
  end

  def tool_payload(response)
    assert_equal false, response.dig("result", "isError"), response.inspect
    JSON.parse(response.dig("result", "content", 0, "text"))
  end

  def test_initialize_capabilities_errors_and_notifications
    with_tmpdir do |dir|
      env = mcp_env(dir)
      prepare_config(env, "language" => "en")
      responses, stderr, = run_mcp(
        env,
        [
          request(1, "initialize", { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "minitest", "version" => "1" } }),
          notification("notifications/initialized"),
          request(2, "initialize", { "protocolVersion" => "1999-01-01", "capabilities" => {}, "clientInfo" => { "name" => "minitest", "version" => "1" } }),
          request(3, "ping"),
          request(4, "does/not/exist"),
          tool_call(5, "no_such_tool", {}),
          notification("notifications/cancelled", { "requestId" => 3 }),
          { "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call", "params" => "not-an-object" }
        ],
        raw_lines: ["{not valid json"]
      )
      assert_equal "", stderr
      assert_equal 7, responses.length
      init = responses[0]
      assert_equal 1, init["id"]
      assert_equal "2.0", init["jsonrpc"]
      assert_equal "2025-06-18", init.dig("result", "protocolVersion")
      assert_equal "hongling", init.dig("result", "serverInfo", "name")
      assert_equal HongLing::VERSION, init.dig("result", "serverInfo", "version")
      assert_equal false, init.dig("result", "capabilities", "tools", "listChanged")
      assert init.dig("result", "capabilities", "resources")
      assert init.dig("result", "capabilities", "prompts")
      assert_includes init.dig("result", "instructions"), "GATED_MANUAL"

      assert_equal "2025-06-18", responses[1].dig("result", "protocolVersion")
      assert_equal({}, responses[2]["result"])
      assert_equal(-32601, responses[3].dig("error", "code"))
      assert_equal(-32602, responses[4].dig("error", "code"))
      assert_includes responses[4].dig("error", "message"), "no_such_tool"
      assert_equal(-32602, responses[5].dig("error", "code"))
      assert_equal(-32700, responses[6].dig("error", "code"))
      assert_nil responses[6]["id"]
    end
  end

  def test_tools_resources_and_prompts_listing_and_reads
    with_tmpdir do |dir|
      env = mcp_env(dir)
      prepare_config(env, "language" => "en")
      responses, _stderr, raw = run_mcp(env, [
        request(1, "tools/list"),
        request(2, "resources/list"),
        request(3, "resources/templates/list"),
        request(4, "resources/read", { "uri" => "hongling://guide" }),
        request(5, "resources/read", { "uri" => "hongling://missing" }),
        request(6, "prompts/list"),
        request(7, "prompts/get", { "name" => "plan_osint_investigation", "arguments" => { "target" => "username blue", "goal" => "find public profiles" } }),
        request(8, "prompts/get", { "name" => "plan_osint_investigation", "arguments" => {} }),
        request(9, "resources/read", { "uri" => "hongling://config" }),
        request(10, "resources/read", { "uri" => "hongling://sites/cn" }),
        request(11, "resources/read", { "uri" => "hongling://catalog/categories" })
      ])
      raw.lines.each { |line| assert_kind_of Hash, JSON.parse(line) }

      tools = responses[0].dig("result", "tools")
      names = tools.map { |tool| tool["name"] }
      assert_equal %w[hongling_scan hongling_history hongling_graph hongling_sites hongling_catalog hongling_collectors hongling_doctor hongling_config], names
      tools.each do |tool|
        assert_equal "object", tool.dig("inputSchema", "type")
        refute_empty tool["description"]
        assert_kind_of Hash, tool["annotations"]
      end
      scan_tool = tools.first
      assert_equal true, scan_tool.dig("annotations", "openWorldHint")
      assert_equal false, scan_tool.dig("annotations", "readOnlyHint")
      assert_equal %w[username domain_dns ip_infra archives public_code email_metadata phone_metadata malaysia company], scan_tool.dig("inputSchema", "properties", "categories", "items", "enum")
      assert_equal "string", scan_tool.dig("inputSchema", "properties", "company", "type")
      assert_equal "string", scan_tool.dig("inputSchema", "properties", "ic", "type")

      resources = responses[1].dig("result", "resources").map { |resource| resource["uri"] }
      assert_equal ["hongling://guide", "hongling://config", "hongling://sites/cn", "hongling://catalog/categories"], resources
      templates = responses[2].dig("result", "resourceTemplates").map { |template| template["uriTemplate"] }
      assert_equal ["hongling://runs/{run_id}", "hongling://runs/{run_id}/graph", "hongling://runs/{run_id}/markdown"], templates

      guide = responses[3].dig("result", "text")
      assert_includes guide, "HongLing LLM investigation guide"
      assert_includes guide, "GATED_MANUAL"
      assert_equal(-32002, responses[4].dig("error", "code"))

      prompts = responses[5].dig("result", "prompts").map { |prompt| prompt["name"] }
      assert_equal %w[plan_osint_investigation review_gated_findings explain_latest_diff], prompts
      prompt_text = responses[6].dig("result", "messages", 0, "content", "text")
      assert_includes prompt_text, "hongling_scan"
      assert_includes prompt_text, "username blue"
      assert_includes prompt_text, "find public profiles"
      assert_equal "user", responses[6].dig("result", "messages", 0, "role")
      assert_equal(-32602, responses[7].dig("error", "code"))

      config_resource = JSON.parse(responses[8].dig("result", "text"))
      assert_equal env["HONGLING_CONFIG"], config_resource["path"]
      cn_resource = JSON.parse(responses[9].dig("result", "text"))
      assert_equal 10, cn_resource["platform_handlers"].length
      catalog_resource = JSON.parse(responses[10].dig("result", "text"))
      assert_equal 33, catalog_resource["categories"].length
    end
  end

  def test_sites_catalog_collectors_doctor_and_config_tools
    with_tmpdir do |dir|
      env = mcp_env(dir)
      prepare_config(env, "language" => "en")
      responses, = run_mcp(env, [
        request(1, "tools/call", { "name" => "hongling_catalog", "arguments" => { "action" => "list" } }),
        tool_call(2, "hongling_catalog", { "action" => "show", "query" => "Domain Name", "limit" => 3 }),
        tool_call(3, "hongling_catalog", { "action" => "search", "query" => "shodan", "limit" => 5 }),
        tool_call(4, "hongling_sites", { "scope" => "cn" }),
        tool_call(5, "hongling_sites", { "scope" => "global", "search" => "GitHub", "limit" => 5 }),
        tool_call(6, "hongling_collectors", {}),
        tool_call(7, "hongling_collectors", { "category" => "domain_dns" }),
        tool_call(8, "hongling_doctor", {}),
        tool_call(9, "hongling_config", { "action" => "get", "key" => "language" }),
        tool_call(10, "hongling_config", { "action" => "get", "key" => "nope.key" }),
        tool_call(11, "hongling_config", { "action" => "set", "key" => "scan.max_ips", "value" => 3 }),
        tool_call(12, "hongling_config", { "action" => "set", "key" => "language", "value" => "中文" }),
        tool_call(13, "hongling_config", { "action" => "set", "key" => "unknown.key", "value" => "x" }),
        tool_call(14, "hongling_config", { "action" => "keys" }),
        tool_call(15, "hongling_config", { "action" => "path" })
      ])
      catalog = tool_payload(responses[0])
      assert_equal 33, catalog["categories"].length
      assert_equal 1168, catalog.dig("stats", "tools")

      show = tool_payload(responses[1])
      assert_equal "Domain Name", show["category"]
      assert_equal 3, show["tools"].length
      assert_operator show["total"], :>, 100
      assert_equal true, show["truncated"]

      search = tool_payload(responses[2])
      assert_includes search["tools"].map { |tool| tool["name"] }, "Shodan"

      cn = tool_payload(responses[3])
      assert_equal 10, cn["platform_handlers"].length
      assert_includes cn["platform_handlers"].map { |platform| platform["platform"] }, "weibo"
      refute cn.key?("global")

      global = tool_payload(responses[4])
      assert_includes global["global"]["sites"].map { |site| site["name"] }, "GitHub"
      assert_equal false, global["global"]["sites"].find { |site| site["name"] == "GitHub" }["nsfw"]
      assert_operator global.dig("stats", "total"), :==, 482

      collectors = tool_payload(responses[5])
      assert_equal 43, collectors["count"]
      assert_equal 482, collectors["social_sites"]
      assert_equal 10, collectors["platform_handlers_count"]
      domain = tool_payload(responses[6])
      assert_equal 4, domain["count"]
      assert domain["collectors"].all? { |collector| collector["category"] == "domain_dns" }

      doctor = tool_payload(responses[7])
      assert_equal true, doctor["ok"], doctor["issues"].inspect
      assert doctor["checks"].any? { |check| check["name"] == "database" }

      language = tool_payload(responses[8])
      assert_equal "en", language["value"]
      assert_equal true, responses[9].dig("result", "isError")
      updated = tool_payload(responses[10])
      assert_equal 3, updated["value"]
      saved = tool_payload(responses[11])
      assert_equal "zh", saved["value"]
      reloaded = HongLing::Config.new(path: env["HONGLING_CONFIG"], env: env)
      assert_equal 3, reloaded.scan["max_ips"]
      assert_equal "zh", reloaded.language
      assert_equal true, responses[12].dig("result", "isError")
      keys = tool_payload(responses[13])
      assert_includes keys["keys"], "network.proxy"
      path = tool_payload(responses[14])
      assert_equal env["HONGLING_CONFIG"], path["path"]
    end
  end

  def test_offline_scan_history_graph_resources_and_guidance_end_to_end
    with_tmpdir do |dir|
      env = mcp_env(dir)
      config = prepare_config(env, "language" => "en", "network.concurrency" => 4, "network.retries" => 0, "network.per_host_rps" => 1000)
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

      # 第一步：通过 MCP 运行离线扫描。
      scan_responses, = run_mcp(env, [
        tool_call(1, "hongling_scan", {
          "username" => "alice", "categories" => ["username"], "platform_handlers" => false, "global_platforms" => true,
          "sites" => ["GitHub"], "offline" => true, "write_reports" => true, "formats" => ["json", "md"], "max_findings" => 10
        }),
        tool_call(2, "hongling_scan", {}),
        tool_call(3, "hongling_scan", { "domain" => "blocked.example", "categories" => ["domain_dns"], "deny_domains" => ["blocked.example"] }),
        tool_call(4, "hongling_scan", { "username" => "alice", "categories" => ["bogus"] })
      ])
      scan = tool_payload(scan_responses[0])
      run_id = scan["run_id"]
      assert_equal true, scan["ok"]
      assert_equal "completed", scan["status"]
      assert_equal 1, scan.dig("summary", "FOUND")
      assert_equal 0, scan.dig("summary", "ERROR")
      assert_equal 1, scan["findings"].length
      finding = scan["findings"].first
      assert_equal "FOUND", finding["status"]
      assert_equal "GitHub", finding["platform"]
      assert_includes finding["url"], "github.com/alice"
      assert_equal 0.85, finding["confidence"]
      assert_equal true, finding.dig("raw_meta", "cache_hit")
      assert_equal 1, scan["identity_clusters"].first["profile_count"]
      assert_equal 2, scan.dig("graph", "nodes_total")
      assert scan["guidance"].any? { |note| note.include?("public sources") }
      assert_equal %w[json md], scan["reports"].keys.sort
      scan["reports"].each_value { |path| assert File.file?(path) }
      assert_includes File.read(scan["reports"]["md"]), "HongLing Investigation Brief"

      assert_equal true, scan_responses[1].dig("result", "isError")
      assert_includes JSON.parse(scan_responses[1].dig("result", "content", 0, "text"))["error"], "at least one seed"
      assert_equal true, scan_responses[2].dig("result", "isError")
      assert_includes JSON.parse(scan_responses[2].dig("result", "content", 0, "text"))["error"], "scope deny list"
      assert_equal true, scan_responses[3].dig("result", "isError")
      assert_includes JSON.parse(scan_responses[3].dig("result", "content", 0, "text"))["error"], "Unknown category"

      # 第二步：用 MCP 读取历史、差异、图谱、资源与提示词。
      responses, = run_mcp(env, [
        tool_call(1, "hongling_history", { "action" => "list" }),
        tool_call(2, "hongling_history", { "action" => "show", "run_id" => run_id }),
        tool_call(3, "hongling_history", { "action" => "show" }),
        tool_call(4, "hongling_history", { "action" => "diff", "run_id" => run_id }),
        tool_call(5, "hongling_graph", { "run_id" => run_id, "format" => "summary" }),
        tool_call(6, "hongling_graph", { "run_id" => run_id, "format" => "json", "max_nodes" => 10, "max_edges" => 10 }),
        tool_call(7, "hongling_graph", { "run_id" => run_id, "format" => "dot" }),
        request(8, "resources/read", { "uri" => "hongling://runs/#{run_id}" }),
        request(9, "resources/read", { "uri" => "hongling://runs/#{run_id}/graph" }),
        request(10, "resources/read", { "uri" => "hongling://runs/#{run_id}/markdown" }),
        request(11, "prompts/get", { "name" => "review_gated_findings", "arguments" => { "run_id" => run_id } }),
        tool_call(12, "hongling_history", { "action" => "show", "run_id" => "run_missing" })
      ])
      history = tool_payload(responses[0])
      assert_equal 1, history["count"]
      assert_equal run_id, history["runs"].first["run_id"]
      assert_equal 1, history["runs"].first.dig("counts", "FOUND")

      shown = tool_payload(responses[1])
      assert_equal run_id, shown["run_id"]
      assert_equal 1, shown["findings"].length
      assert_equal "history_show", shown["mode"]
      latest = tool_payload(responses[2])
      assert_equal run_id, latest["run_id"]

      diff = tool_payload(responses[3])
      assert_equal true, diff.dig("diff", "baseline")
      assert_equal 0, diff.dig("diff", "new_count")

      summary = tool_payload(responses[4])
      assert_equal 2, summary.dig("graph", "nodes_total")
      assert_equal 1, summary.dig("correlations", "identity_clusters").first["profile_count"]

      graph_json = tool_payload(responses[5])
      assert graph_json["nodes"].any? { |node| node["id"] == "username:alice" }
      assert graph_json["edges"].any? { |edge| edge["type"] == "HAS_PROFILE" }
      assert_equal 1, graph_json["nodes"].count { |node| node["type"] == "Username" }

      dot = tool_payload(responses[6])
      assert_includes dot["dot"], "digraph hongling"

      run_resource = JSON.parse(responses[7].dig("result", "text"))
      assert_equal run_id, run_resource["run_id"]
      graph_resource = JSON.parse(responses[8].dig("result", "text"))
      assert_equal run_id, graph_resource["run_id"]
      markdown = responses[9].dig("result", "text")
      assert_includes markdown, "# HongLing Investigation Brief"
      assert_includes markdown, "github.com/alice"
      assert_equal "text/markdown", responses[9].dig("result", "mimeType")

      prompt = responses[10].dig("result", "messages", 0, "content", "text")
      assert_includes prompt, run_id
      assert_includes prompt, "GATED_MANUAL"
      assert_equal true, responses[11].dig("result", "isError")
    end
  end

  def test_scan_accepts_ic_seed_and_runs_offline_malaysia_collector
    with_tmpdir do |dir|
      env = mcp_env(dir)
      prepare_config(env, "language" => "en", "network.retries" => 0)
      responses, = run_mcp(env, [
        tool_call(1, "hongling_scan", {
          "ic" => "900808-01-1235", "categories" => ["malaysia"], "offline" => true,
          "platform_handlers" => false, "global_platforms" => false, "write_reports" => false
        })
      ])
      scan = tool_payload(responses[0])
      assert_equal true, scan["ok"]
      assert_equal 1, scan.dig("summary", "FOUND")
      found = scan["findings"].find { |finding| finding["status"] == "FOUND" }
      assert_equal "mykad", found["platform"]
      assert_equal "900808011235", found["target_value"]
      assert_includes found["title"], "1990-08-08"
    end
  end

  def test_scan_accepts_company_alias_and_runs_company_category_offline
    with_tmpdir do |dir|
      env = mcp_env(dir)
      prepare_config(env, "language" => "en", "network.retries" => 0)
      responses, = run_mcp(env, [
        tool_call(1, "hongling_scan", {
          "company" => "blaalballb", "categories" => ["company"], "offline" => true,
          "platform_handlers" => false, "global_platforms" => false, "write_reports" => false
        })
      ])
      scan = tool_payload(responses[0])
      assert_equal true, scan["ok"]
      assert_equal({ "org" => "blaalballb" }, scan["seeds"])
      assert_equal ["company"], scan["categories"]
      assert_equal 1, scan.dig("summary", "GATED_MANUAL")
      assert_equal 5, scan.dig("summary", "ERROR")
      gated = scan["findings"].find { |finding| finding["status"] == "GATED_MANUAL" }
      assert_equal "manual_public_source_search", gated["gate_reason"]
      assert_equal 8, gated["dorks_total"]
      assert gated["dorks"].any? { |dork| dork["url"].include?("site%3Alinkedin.com%2Fin") }
    end
  end

  def test_standalone_mcp_wrapper_and_cli_help
    with_tmpdir do |dir|
      env = { "HONGLING_CONFIG" => File.join(dir, "config.yaml"), "HONGLING_DATA_DIR" => File.join(dir, "data") }
      prepare_config(env, "language" => "en")
      input = [
        JSON.generate(request(1, "initialize", { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "wrapper-test", "version" => "1" } })),
        JSON.generate(request(2, "tools/call", { "name" => "hongling_catalog", "arguments" => { "action" => "list" } }))
      ].join("\n") + "\n"
      stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "mcp/server.rb", stdin_data: input)
      assert status.success?, stderr
      assert_equal "", stderr
      lines = stdout.lines.map { |line| JSON.parse(line) }
      assert_equal 2, lines.length
      assert_equal "hongling", lines[0].dig("result", "serverInfo", "name")
      assert_equal 33, JSON.parse(lines[1].dig("result", "content", 0, "text"))["categories"].length

      status, out, err = capture_cli(["--lang", "en", "--no-color", "--help"], env: env)
      assert_equal 0, status, err
      assert_includes out, "mcp"
      status, out, = capture_cli(["--lang", "en", "--no-color", "mcp", "--help"], env: env)
      assert_equal 0, status
      assert_includes out, "hongling mcp"
    end
  end
end
