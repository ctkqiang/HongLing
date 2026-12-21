# frozen_string_literal: true

require "test_helper"

class ScopeGuardTest < Minitest::Test
  def policy(overrides = {})
    {
      "allow_domains" => [], "deny_domains" => ["blocked.example"],
      "allow_usernames" => [], "deny_usernames" => ["admin*"],
      "allow_asns" => [], "deny_asns" => ["AS666"],
      "excluded_saas_domains" => %w[github.io medium.com]
    }.merge(overrides)
  end

  def test_denies_domains_subdomains_excluded_saas_and_glob_usernames
    guard = HongLing::Services::ScopeGuard.new(policy)
    seed = HongLing::Models::Seed.new(username: "admin", domain: "sub.blocked.example", asn: "AS666")
    assert_raises(HongLing::ScopeError) { guard.check_seed!(seed) }

    error = assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(domain: "team.github.io")) }
    assert_equal :domain_excluded, error.code

    error = assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(username: "Administrator")) }
    assert_equal :username_denied, error.code

    error = assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(asn: "666")) }
    assert_equal :asn_denied, error.code
  end

  def test_allow_lists_restrict_seeds_and_merge_appends_rules
    guard = HongLing::Services::ScopeGuard.new(policy("allow_domains" => ["example.com"], "allow_usernames" => ["blue"], "allow_asns" => ["AS15169"]))
    assert guard.check_seed!(HongLing::Models::Seed.new(username: "Blue", domain: "api.example.com", asn: "15169"))
    assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(domain: "other.com")) }
    assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(username: "green")) }
    assert_raises(HongLing::ScopeError) { guard.check_seed!(HongLing::Models::Seed.new(asn: "AS1")) }

    merged = guard.merge("allow_usernames" => ["green"], "deny_domains" => ["api.example.com"])
    assert merged.check_seed!(HongLing::Models::Seed.new(username: "green"))
    assert_raises(HongLing::ScopeError) { merged.check_seed!(HongLing::Models::Seed.new(username: "blue", domain: "api.example.com")) }
    assert_equal ["blue"], guard.allow_usernames
  end

  def test_url_authorisation_blocks_schemes_credentials_and_excluded_hosts_but_not_allow_listed_providers
    guard = HongLing::Services::ScopeGuard.new(policy("allow_domains" => ["example.com"]))
    assert guard.authorize_url!("https://rdap.org/domain/example.com")
    assert_raises(HongLing::ScopeError) { guard.authorize_url!("ftp://example.com/file") }
    assert_raises(HongLing::ScopeError) { guard.authorize_url!("https://user:pass@example.com/") }
    error = assert_raises(HongLing::ScopeError) { guard.authorize_url!("https://medium.com/@someone") }
    assert_equal :request_host_blocked, error.code
  end
end

class ResultAndGraphTest < Minitest::Test
  def build_result(overrides = {})
    HongLing::Models::Result.new({
      status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "github",
      target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue",
      confidence: 0.9, raw_meta: { "http_status" => 200 }
    }.merge(overrides))
  end

  def test_fingerprint_is_stable_across_status_changes_and_tracks_slot
    first = build_result
    second = build_result(profile_url: "https://github.com/blue/?utm_source=test", confidence: 0.5)
    assert_equal first.fingerprint, second.fingerprint
    upgraded = build_result(status: "GATED_MANUAL", confidence: 0.3)
    assert_equal first.fingerprint, upgraded.fingerprint
    negative = build_result(status: "NOT_FOUND", profile_url: "")
    refute_equal first.fingerprint, negative.fingerprint
    negative_again = build_result(status: "NOT_FOUND", profile_url: "https://github.com/blue?x=random")
    assert_equal negative.fingerprint, negative_again.fingerprint
    other = build_result(platform: "gitee", profile_url: "https://gitee.com/blue")
    refute_equal first.fingerprint, other.fingerprint
    slotted = build_result(slug: "repo:one")
    refute_equal first.fingerprint, slotted.fingerprint
    assert_equal first.fingerprint, first.dup_for_storage(run_id: "run_x", first_seen: Time.now.utc, last_seen: Time.now.utc).fingerprint
  end

  def test_graph_merges_nodes_and_edges_and_emits_dot
    graph = HongLing::Models::Graph.new
    graph.add_node(id: "username:blue", type: "Username", label: "blue")
    graph.add_node(id: "profile:github:blue", type: "Profile", label: "GitHub: blue", attributes: { "url" => "https://github.com/blue" })
    graph.add_node(id: "profile:github:blue", type: "Profile", attributes: { "platform" => "github" })
    graph.add_edge(src: "username:blue", dst: "profile:github:blue", type: "HAS_PROFILE", label: "github", confidence: 0.8)
    graph.add_edge(src: "username:blue", dst: "profile:github:blue", type: "HAS_PROFILE", label: "github", confidence: 0.95, evidence: { "source" => "platform" })
    graph.add_edge(src: "username:blue", dst: "username:blue", type: "RELATED_TO", label: "self")

    assert_equal 2, graph.nodes.size
    assert_equal 1, graph.edges.size
    assert_equal 0.95, graph.edges.values.first.confidence
    assert_equal "github", graph.nodes["profile:github:blue"].attributes["platform"]
    assert_includes graph.to_dot, "digraph hongling"
    assert_equal graph.to_h, HongLing::Models::Graph.from_h(graph.to_h).to_h
  end

  def test_graph_rejects_unknown_types
    graph = HongLing::Models::Graph.new
    assert_raises(ArgumentError) { graph.add_node(id: "email:a@b", type: "Email") }
    assert_raises(ArgumentError) { graph.add_edge(src: "a", dst: "b", type: "KNOWS") }
  end
end

class StoreTest < Minitest::Test
  def make_run(config, seed, id: nil, started_at: Time.now.utc)
    HongLing::Models::Run.new(id: id, started_at: started_at, seed: seed, locale: "en", categories: ["username"])
  end

  def test_run_results_lifecycle_and_previous_lookup
    with_tmpdir do |dir|
      config = build_config(dir)
      seed = HongLing::Models::Seed.new(username: "blue")
      with_workspace(config) do |ws|
        first = make_run(config, seed, started_at: Time.utc(2026, 12, 20, 1, 0, 0))
        ws.runs.create(first)
        assert_equal "running", ws.runs.find(first.id).status

        result = HongLing::Models::Result.new(
          status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "github",
          target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue"
        )
        graph = HongLing::Models::Graph.new
        graph.add_node(id: "username:blue", type: "Username", label: "blue")
        first.status = "completed"
        first.finished_at = Time.utc(2026, 12, 20, 1, 0, 5)
        first.summary = { "total" => 1, "found" => 1 }
        ws.finalize_run(run: first, results: [result], graph: graph)

        stored = ws.results.for_run(first.id)
        assert_equal 1, stored.size
        assert_equal "FOUND", stored.first.status
        assert_equal Time.utc(2026, 12, 20, 1, 0, 5), stored.first.first_seen
        assert_equal "blue", ws.graphs.load(first.id).nodes["username:blue"].label

        second = make_run(config, seed, started_at: Time.utc(2026, 12, 20, 2, 0, 0))
        ws.runs.create(second)
        previous = ws.runs.previous_for(seed.identity_key, exclude_id: second.id)
        assert_equal first.id, previous.id
        second.previous_run_id = previous.id
        second.status = "completed"
        second.finished_at = Time.utc(2026, 12, 20, 2, 0, 9)
        result2 = HongLing::Models::Result.new(
          status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "github",
          target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue"
        )
        ws.finalize_run(run: second, results: [result2], graph: graph)
        assert_equal Time.utc(2026, 12, 20, 1, 0, 5), ws.results.for_run(second.id).first.first_seen
        assert_equal Time.utc(2026, 12, 20, 2, 0, 9), ws.results.for_run(second.id).first.last_seen
        assert_equal 1, ws.results.observation_count
        assert_equal 2, ws.stats[:runs]
        assert_equal "ok", ws.integrity
      end
    end
  end

  def test_identical_run_ids_from_same_second_remain_unique
    ids = Array.new(20) { HongLing::Models::Run.generate_id(now: Time.utc(2026, 12, 20, 1, 0, 0)) }
    assert_equal 20, ids.uniq.size
    assert ids.all? { |id| id.start_with?("run_20261220T010000Z_") }
  end

  def test_cache_round_trip_freshness_and_stats
    with_tmpdir do |dir|
      config = build_config(dir)
      with_workspace(config) do |ws|
        now = Time.utc(2026, 12, 20, 1, 0, 0)
        ws.cache.put(cache_key: "k1", method: "GET", url: "https://example.test/a", status: 200, final_url: "https://example.test/a",
                     headers: { "content-type" => "text/plain" }, body: "hello", body_sha256: "abc", fetched_at: now, expires_at: now + 60)
        assert_equal "hello", ws.cache.get("k1", now: now + 10).body
        assert_nil ws.cache.get("k1", now: now + 120)
        stale = ws.cache.get("k1", allow_expired: true, now: now + 120)
        assert stale.stale?(now + 120)
        assert_equal 1, ws.cache.stats[:entries]
        assert_equal 5, ws.cache.stats[:bytes]
      end
    end
  end

  def test_reset_clears_workspace
    with_tmpdir do |dir|
      config = build_config(dir)
      seed = HongLing::Models::Seed.new(username: "blue")
      with_workspace(config) do |ws|
        run = make_run(config, seed)
        ws.runs.create(run)
        run.status = "completed"
        run.finished_at = Time.now.utc
        ws.finalize_run(run: run, results: [build_result_for_store], graph: HongLing::Models::Graph.new)
        ws.cache.put(cache_key: "k", method: "GET", url: "https://e.test", status: 200, body: "x", expires_at: Time.now.utc + 60)
        ws.reset!
        stats = ws.stats
        assert_equal 0, stats[:runs]
        assert_equal 0, stats[:results]
        assert_equal 0, stats[:observations]
        assert_equal 0, stats[:cache_entries]
      end
    end
  end

  def test_workspace_open_is_idempotent_and_close_releases_database
    with_tmpdir do |dir|
      config = build_config(dir)
      ws = HongLing::Store::Workspace.new(config)
      ws.open
      first_database = ws.database
      ws.open
      assert_same first_database, ws.database
      ws.close
      assert ws.database.closed?
      refute ws.opened?
    end
  end

  private

  def build_result_for_store
    HongLing::Models::Result.new(
      status: "FOUND", kind: "profile", source: "platform", category: "username", platform: "github",
      target_type: "username", target_value: "blue", title: "GitHub", profile_url: "https://github.com/blue"
    )
  end
end

class DatabaseVfsFallbackTest < Minitest::Test
  # 模拟 Linux 预编译二进制里 fcntl POSIX 锁不可用（PRAGMA journal_mode=WAL 抛 disk I/O error）的场景，
  # 验证数据库会切换到 unix-dotfile VFS 并继续完成建表、写入、读取与完整性检查。
  def test_falls_back_to_dotfile_vfs_when_wal_is_unavailable
    skip "unix-dotfile VFS is only available on Unix-like systems" if Gem.win_platform?

    with_tmpdir do |dir|
      path = File.join(dir, "fallback.sqlite3")
      calls = []
      original_new = SQLite3::Database.method(:new)
      fake_new = lambda do |file, options = {}, zvfs = nil|
        calls << { options: options, zvfs: zvfs }
        db = original_new.call(file, options, zvfs)
        if zvfs.nil?
          real_execute = db.method(:execute)
          db.define_singleton_method(:execute) do |sql, *args, &block|
            raise SQLite3::Exception, "disk I/O error" if sql.to_s.include?("journal_mode=WAL")

            real_execute.call(sql, *args, &block)
          end
        end
        db
      end

      SQLite3::Database.stub(:new, fake_new) do
        database = HongLing::Store::Database.new(path)
        begin
          assert_equal "delete", database.scalar("PRAGMA journal_mode")
          database.execute("CREATE TABLE fallback_check (value INTEGER)")
          database.execute("INSERT INTO fallback_check VALUES (42)")
          assert_equal 42, database.scalar("SELECT value FROM fallback_check")
          assert_equal "ok", database.integrity_check
        ensure
          database.close
        end
      end

      assert_equal 2, calls.size
      assert_nil calls.first[:zvfs]
      assert_equal "unix-dotfile", calls.last[:zvfs]
    end
  end
end
