# frozen_string_literal: true

require "test_helper"
require "webrick"
require "socket"

class RateLimiterTest < Minitest::Test
  def test_token_bucket_waits_only_when_tokens_are_exhausted
    now = 0.0
    slept = []
    clock = -> { now }
    sleeper = lambda do |seconds|
      slept << seconds
      now += seconds
    end
    limiter = HongLing::Services::RateLimiter.new(rate: 2.0, burst: 1, clock: clock, sleeper: sleeper)
    assert limiter.acquire("example.com")
    assert limiter.acquire("example.com")
    assert_in_delta 0.5, slept.sum, 0.01
    # 不同主机拥有独立令牌桶，不需要等待。
    before = slept.length
    assert limiter.acquire("other.example")
    assert_equal before, slept.length
  end

  def test_zero_rate_disables_throttling
    limiter = HongLing::Services::RateLimiter.new(rate: 0)
    assert limiter.acquire("example.com")
  end
end

class ProxyTest < Minitest::Test
  def test_parse_http_and_socks_proxies_and_redact_credentials
    http = HongLing::Services::Proxy.parse("http://user:p%40ss@127.0.0.1:8080")
    assert http.http?
    assert_equal "user", http.user
    assert_equal "p@ss", http.password
    assert_equal "http://127.0.0.1:8080", http.safe_label
    socks = HongLing::Services::Proxy.parse("socks5://127.0.0.1:1080")
    assert socks.socks5?
    assert_nil HongLing::Services::Proxy.parse("  ")
    assert_raises(ArgumentError) { HongLing::Services::Proxy.parse("ftp://127.0.0.1:21") }
    assert_raises(ArgumentError) { HongLing::Services::Proxy.parse("not a url") }
  end
end

class HttpClientTest < Minitest::Test
  def setup
    @server = WEBrick::HTTPServer.new(
      Port: 0, BindAddress: "127.0.0.1", Logger: WEBrick::Log.new(File::NULL), AccessLog: []
    )
    @counts = Hash.new(0)
    @mutex = Mutex.new
    mount_routes
    @port = @server.listeners.first.addr[1]
    @thread = Thread.new { @server.start }
    wait_for_server
  end

  def teardown
    @server.shutdown
    @thread.join(2)
  end

  # Windows 与较慢的 CI 机器上 WEBrick 启动可能超过 50ms，轮询端口直到监听就绪。
  def wait_for_server
    deadline = Time.now + 5
    loop do
      begin
        TCPSocket.new("127.0.0.1", @port).close
        return
      rescue SystemCallError
        raise if Time.now >= deadline || !@thread.alive?

        sleep 0.02
      end
    end
  end

  def base_url(path = "")
    "http://127.0.0.1:#{@port}#{path}"
  end

  def mount_routes
    @server.mount_proc("/ok") do |_req, res|
      res.status = 200
      res["Content-Type"] = "text/plain; charset=utf-8"
      res.body = "hello world"
    end
    @server.mount_proc("/missing") do |_req, res|
      res.status = 404
      res.body = "not here"
    end
    @server.mount_proc("/redirect") do |_req, res|
      res.status = 302
      res["Location"] = "/ok"
      res.body = ""
    end
    @server.mount_proc("/loop") do |_req, res|
      res.status = 302
      res["Location"] = "/loop"
      res.body = ""
    end
    @server.mount_proc("/retry") do |_req, res|
      count = @mutex.synchronize { @counts["retry"] += 1 }
      if count < 3
        res.status = 503
        res.body = "later"
      else
        res.status = 200
        res.body = "recovered"
      end
    end
    @server.mount_proc("/ratelimit") do |_req, res|
      count = @mutex.synchronize { @counts["ratelimit"] += 1 }
      if count == 1
        res.status = 429
        res["Retry-After"] = "0"
        res.body = "slow down"
      else
        res.status = 200
        res.body = "ok"
      end
    end
    @server.mount_proc("/always503") do |_req, res|
      @mutex.synchronize { @counts["always503"] += 1 }
      res.status = 503
      res.body = "down"
    end
    @server.mount_proc("/slow") do |_req, res|
      sleep 0.3
      res.status = 200
      res.body = "late"
    end
    @server.mount_proc("/count") do |_req, res|
      count = @mutex.synchronize { @counts["count"] += 1 }
      res.status = 200
      res["Content-Type"] = "text/plain"
      res.body = "n=#{count}"
    end
    @server.mount_proc("/big") do |_req, res|
      res.status = 200
      res.body = "a" * 5000
    end
    @server.mount_proc("/echo") do |req, res|
      res.status = 200
      res["Content-Type"] = "application/json"
      res.body = JSON.generate(method: req.request_method, body: req.body.to_s, accept: req["accept"], ua: req["user-agent"])
    end
    @server.mount_proc("/cookie") do |req, res|
      if req.path == "/cookie"
        res.status = 302
        res["Location"] = "/ok"
        res["Set-Cookie"] = "sid=secret"
      end
    end
  end

  def build_client(dir, network: {}, offline: nil, refresh: nil, cancel_check: nil, store: nil)
    defaults = {
      "per_host_rps" => 1000, "retries" => 0, "timeout" => 2, "open_timeout" => 1,
      "backoff_base" => 0.01, "backoff_max" => 0.02, "max_body_bytes" => 1024, "cache_ttl" => 3600
    }
    config = build_config(dir, data: { "network" => defaults.merge(network) })
    HongLing::Services::HttpClient.new(config: config, store: store, offline: offline, refresh: refresh, cancel_check: cancel_check)
  end

  def test_get_redirect_head_post_and_error_statuses
    with_tmpdir do |dir|
      client = build_client(dir)
      ok = client.get(base_url("/ok"))
      assert_equal 200, ok.status
      assert_equal "hello world", ok.body
      assert ok.success?
      assert_equal "http://127.0.0.1:#{@port}/ok", ok.final_url
      assert_equal 200, ok.meta["http_status"]

      redirected = client.get(base_url("/redirect"))
      assert_equal 200, redirected.status
      assert_equal base_url("/ok"), redirected.final_url
      assert_equal 1, redirected.redirects.size

      unfollowed = client.get(base_url("/redirect"), follow_redirects: false)
      assert_equal 302, unfollowed.status
      assert unfollowed.headers["location"].end_with?("/ok")

      missing = client.get(base_url("/missing"))
      assert_equal 404, missing.status
      refute missing.success?

      head = client.head(base_url("/ok"))
      assert_equal 200, head.status
      assert_equal "", head.body

      echoed = client.request("POST", base_url("/echo"), headers: { "X-Test" => "1", "Accept" => "application/json" }, body: '{"a":1}')
      payload = JSON.parse(echoed.body)
      assert_equal "POST", payload["method"]
      assert_equal '{"a":1}', payload["body"]
      assert_equal "application/json", payload["accept"]
    end
  end

  def test_redirect_limit_returns_final_redirect
    with_tmpdir do |dir|
      client = build_client(dir)
      response = client.get(base_url("/loop"))
      assert_equal 302, response.status
      assert_equal 5, response.redirects.size
    end
  end

  def test_retries_on_503_and_429_but_returns_exhausted_5xx
    with_tmpdir do |dir|
      client = build_client(dir, network: { "retries" => 2 })
      recovered = client.get(base_url("/retry"))
      assert_equal 200, recovered.status
      assert_equal "recovered", recovered.body
      assert_equal 3, recovered.attempts

      limited = client.request("GET", base_url("/ratelimit"))
      assert_equal 200, limited.status
      assert_equal 2, limited.attempts

      exhausted = client.get(base_url("/always503"))
      assert_equal 503, exhausted.status
      assert_equal 3, exhausted.attempts
    end
  end

  def test_network_timeout_raises_http_error_after_retries
    with_tmpdir do |dir|
      client = build_client(dir, network: { "timeout" => 0.08, "retries" => 1 })
      error = assert_raises(HongLing::HttpError) { client.get(base_url("/slow")) }
      assert_equal 2, error.attempts
      assert_equal base_url("/slow"), error.url
    end
  end

  def test_body_is_truncated_at_configured_limit
    with_tmpdir do |dir|
      client = build_client(dir)
      response = client.get(base_url("/big"))
      assert response.truncated
      assert_equal 1024, response.body.bytesize
      assert_equal 1024, response.meta["bytes"]
      assert response.body.start_with?("aaa")
    end
  end

  def test_cache_hits_refresh_offline_mode_and_stale_fallback
    with_tmpdir do |dir|
      config = build_config(dir, data: { "network" => { "per_host_rps" => 1000, "retries" => 0, "cache_ttl" => 3600 } })
      with_workspace(config) do |ws|
        online = HongLing::Services::HttpClient.new(config: config, store: ws)
        first = online.get(base_url("/count"))
        assert_equal "n=1", first.body
        refute first.from_cache
        cached = online.get(base_url("/count"))
        assert_equal "n=1", cached.body
        assert cached.from_cache
        assert_equal 1, @counts["count"]

        refreshed = HongLing::Services::HttpClient.new(config: config, store: ws, refresh: true).get(base_url("/count"))
        assert_equal "n=2", refreshed.body
        refute refreshed.from_cache

        offline = HongLing::Services::HttpClient.new(config: config, store: ws, offline: true)
        offline_hit = offline.get(base_url("/count"))
        assert_equal "n=2", offline_hit.body
        assert offline_hit.from_cache
        assert_equal 2, @counts["count"]
        assert_raises(HongLing::OfflineCacheMissError) { offline.get(base_url("/ok")) }

        # 把缓存条目的过期时间改到过去，验证离线模式仍可读旧缓存并标记 stale。
        ws.database.execute("UPDATE http_cache SET expires_at = ?", ["2000-01-01T00:00:00Z"])
        stale = offline.get(base_url("/count"))
        assert stale.stale
        assert_equal "n=2", stale.body
      end
    end
  end

  def test_non_cacheable_statuses_and_post_cache_keys
    with_tmpdir do |dir|
      config = build_config(dir, data: { "network" => { "per_host_rps" => 1000, "retries" => 0, "cache_ttl" => 3600 } })
      with_workspace(config) do |ws|
        client = HongLing::Services::HttpClient.new(config: config, store: ws)
        client.get(base_url("/always503"))
        assert_equal 0, ws.cache.stats[:entries]

        first = client.request("POST", base_url("/echo"), body: "a")
        second = client.request("POST", base_url("/echo"), body: "b")
        refute_equal first.cache_key, second.cache_key
        assert_equal JSON.parse(first.body)["body"], "a"
      end
    end
  end

  def test_scope_guard_blocks_credentials_and_scheme_before_network
    with_tmpdir do |dir|
      client = build_client(dir)
      assert_raises(HongLing::ScopeError) { client.get("ftp://127.0.0.1/file") }
      assert_raises(HongLing::ScopeError) { client.get("http://user:pass@127.0.0.1:#{@port}/ok") }
    end
  end

  def test_cancellation_raises_before_any_request
    with_tmpdir do |dir|
      client = build_client(dir, cancel_check: -> { true })
      assert_raises(HongLing::ScanCancelled) { client.get(base_url("/ok")) }
      assert_equal 0, @counts["count"]
    end
  end
end
