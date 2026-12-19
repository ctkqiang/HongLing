# frozen_string_literal: true

require "test_helper"

class EngineTest < Minitest::Test
  def fast_network(extra = {})
    {
      "concurrency" => 4, "per_host_rps" => 1000, "retries" => 0, "timeout" => 2, "open_timeout" => 1,
      "backoff_base" => 0.001, "backoff_max" => 0.002, "cache_ttl" => 3600
    }.merge(extra)
  end

  # 用户名全链路：Sherlock 全球站点 + 中国平台模块并发执行，第二次运行验证升级与降级差异。
  def test_username_scan_with_cn_social_global_social_graph_and_diff
    with_tmpdir do |dir|
      config = build_config(dir, data: {
        "network" => fast_network,
        "scan" => { "sites_filter" => %w[GitHub GitLab], "cn_social" => true, "global_social" => true },
        "scope" => { "excluded_saas_domains" => [] }
      })
      state = { weibo_found: false, gitlab_found: true }
      http = FakeHttp.new do |method, url, _body|
        case url
        when %r{www\.github\.com/blue}
          http_response(status: 200, url: url, method: method)
        when %r{gitlab\.com/api/v4/users\?username=blue}
          http_response(status: 200, url: url, body: state[:gitlab_found] ? '[{"username":"blue"}]' : "[]")
        when %r{m\.weibo\.cn|weibo\.com/n/blue}
          if state[:weibo_found]
            http_response(status: 200, url: url, headers: { "content-type" => "application/json" },
                          body: JSON.generate(ok: 1, data: { userInfo: { id: 12345, screen_name: "Blue", followers_count: 7 } }))
          else
            http_response(status: 200, url: url, final_url: "https://passport.weibo.com/visitor/visitor?entry=miniblog",
                          body: "<title>Sina Visitor System</title>")
          end
        when %r{xiaohongshu\.com}
          http_response(status: 200, url: url, body: "<div>登录后查看</div>")
        when %r{douyin\.com}
          http_response(status: 200, url: url, body: "<script>glb._$jsvmprt=function(){}</script>")
        when %r{api\.bilibili\.com/x/web-interface/search/type}
          http_response(status: 200, url: url, headers: { "content-type" => "application/json" },
                        body: JSON.generate(code: 0, data: { result: [{ mid: 42, uname: "blue", fans: 5 }] }))
        when %r{www\.zhihu\.com/people/blue}
          http_response(status: 200, url: url, body: '<html><head><title>blue - 知乎</title></head><body><script id="js-initialData"></script></body></html>')
        when %r{tieba\.baidu\.com/home/main}
          http_response(status: 403, url: url, body: "<title>百度安全验证</title>")
        when %r{blog\.csdn\.net/blue}
          http_response(status: 200, url: url, body: "<html><head><title>blue的博客_CSDN博客</title></head><body>原创 1 粉丝 2</body></html>")
        when %r{gitee\.com/api/v5/users/blue}
          http_response(status: 200, url: url, headers: { "content-type" => "application/json" },
                        body: JSON.generate(login: "blue", name: "Blue", html_url: "https://gitee.com/blue", public_repos: 1))
        else
          http_response(status: 404, url: url)
        end
      end

      full_manifest = HongLing::Collectors::Social::Manifest.load_default
      manifest = HongLing::Collectors::Social::Manifest.new(
        full_manifest.sites.values.select { |site| %w[GitHub GitLab].include?(site.name) }
      )
      with_workspace(config) do |ws|
        events = []
        engine = HongLing::Pipeline::Engine.new(config: config, workspace: ws, social_manifest: manifest, http_client: http)
        outcome = engine.run(seed: HongLing::Models::Seed.new(username: "blue"), categories: ["username"],
                             progress: ->(type, _payload) { events << type })
        counts = outcome.counts
        assert_equal 12, counts["total"]
        assert_equal 6, counts["found"]
        assert_equal 6, counts["gated_manual"]
        assert_equal 0, counts["not_found"]
        assert_equal 0, counts["error"]
        assert_equal 0, counts["skipped"]
        assert_equal 0, counts["new_findings"]
        assert_equal "completed", outcome.run.status
        assert_nil outcome.previous_run
        assert_empty events.select { |type| type == :finished }.empty? ? [] : []
        %i[run_started phase job_done result finished].each { |type| assert_includes events, type }
        assert_equal 12, events.count(:result)
        run_id = outcome.run.id

        github = outcome.results.find { |r| r.platform == "GitHub" }
        assert_equal "FOUND", github.status
        assert_equal "HEAD", github.raw_meta["method"]
        assert_equal 200, github.raw_meta["http_status"]
        assert_equal "https://www.github.com/blue", github.profile_url

        weibo = outcome.results.find { |r| r.platform == "weibo" }
        assert_equal "GATED_MANUAL", weibo.status
        assert_equal "weibo_visitor_wall", weibo.evidence["gate_reason"]
        assert_includes weibo.dorks.map { |dork| dork["engine"] }, "weibo_search"

        bilibili = outcome.results.find { |r| r.platform == "bilibili" }
        assert_equal "FOUND", bilibili.status
        assert_equal "42", bilibili.evidence["mid"]
        assert_equal "https://space.bilibili.com/42", bilibili.profile_url

        wechat = outcome.results.find { |r| r.platform == "wechat" }
        assert_equal "GATED_MANUAL", wechat.status
        refute wechat.raw_meta["probe_performed"]

        assert_equal %w[bilibili csdn gitee github gitlab zhihu], outcome.correlations["identity_clusters"].first["profiles"].map { |p| p["platform"] }.sort
        assert_equal 12, ws.results.for_run(run_id).size
        stored_graph = ws.graphs.load(run_id)
        assert stored_graph.node("username:blue")
        assert_equal 6, stored_graph.outgoing("username:blue", type: "HAS_PROFILE").size
        first_seen_weibo = weibo.first_seen

        state[:weibo_found] = true
        state[:gitlab_found] = false
        sleep 0.01
        engine2 = HongLing::Pipeline::Engine.new(config: config, workspace: ws, social_manifest: manifest, http_client: http)
        outcome2 = engine2.run(seed: HongLing::Models::Seed.new(username: "blue"), categories: ["username"])
        counts2 = outcome2.counts
        assert_equal "completed", outcome2.run.status
        assert_equal outcome.run.id, outcome2.previous_run.id
        assert_equal outcome.run.id, outcome2.run.previous_run_id
        assert_equal 6, counts2["found"]
        assert_equal 5, counts2["gated_manual"]
        assert_equal 1, counts2["not_found"]
        assert_equal 1, counts2["new_findings"]
        assert_equal 1, outcome2.diff.new_count

        weibo2 = outcome2.results.find { |r| r.platform == "weibo" }
        assert_equal "FOUND", weibo2.status
        assert_equal 1, outcome2.diff.upgraded.size
        assert_equal "weibo", outcome2.diff.upgraded.first[:result].platform
        assert_equal "GATED_MANUAL", outcome2.diff.upgraded.first[:previous].status
        assert_equal first_seen_weibo, weibo2.first_seen
        assert_operator weibo2.last_seen, :>=, weibo2.first_seen

        assert_equal 1, outcome2.diff.downgraded.size
        downgraded = outcome2.diff.downgraded.first
        assert_equal "GitLab", downgraded[:previous].platform
        assert_equal "MISSING", downgraded[:current_status]
        gitlab_now = outcome2.results.find { |r| r.platform == "GitLab" }
        assert_equal "NOT_FOUND", gitlab_now.status
        assert_equal 6, outcome2.correlations["identity_clusters"].first["profiles"].size
      end
    end
  end

  # 域名、邮箱、ASN 全链路：Passive DNS 与 CT 子域名解析、IP 基础设施扩展、邮箱元数据与图谱。
  def test_domain_email_asn_pipeline_with_derived_subdomains_and_ip_infra
    with_tmpdir do |dir|
      config = build_config(dir, data: {
        "network" => fast_network,
        "scan" => {
          "categories" => %w[domain_dns ip_infra archives email_metadata], "max_ct_subdomains" => 10,
          "max_subdomain_resolves" => 5, "max_passive_dns" => 5, "max_ips" => 1, "max_archive_urls" => 2
        },
        "scope" => { "excluded_saas_domains" => [] }
      })
      dns = FakeDns.new({
        ["example.com", :a] => ["93.184.216.34"], ["example.com", :aaaa] => [], ["example.com", :ns] => ["ns1.example.net"],
        ["example.com", :cname] => [], ["example.com", :soa] => nil, ["example.com", :caa] => [],
        ["example.com", :mx] => [{ preference: 10, host: "mail.example.com" }],
        ["example.com", :txt] => ["v=spf1 include:_spf.google.com -all"],
        ["_dmarc.example.com", :txt] => ["v=DMARC1; p=reject; rua=mailto:dmarc@example.com"],
        ["api.example.com", :a] => ["93.184.216.35"], ["api.example.com", :aaaa] => [],
        ["www.example.com", :a] => %w[93.184.216.34 93.184.216.35], ["www.example.com", :aaaa] => []
      })
      rdap_domain = {
        "ldhName" => "EXAMPLE.COM", "handle" => "2336799_DOMAIN_COM-VRSN", "status" => ["active"],
        "events" => [{ "eventAction" => "registration", "eventDate" => "1995-08-14T04:00:00Z" }],
        "nameservers" => [{ "ldhName" => "NS1.EXAMPLE.NET" }],
        "entities" => [{ "handle" => "376", "roles" => ["registrar"], "vcardArray" => ["vcard", [["fn", {}, "text", "Example Registrar"]]] }]
      }
      certs = [
        { "common_name" => "api.example.com", "name_value" => "api.example.com", "issuer_name" => "CA One", "not_before" => "2026-01-01T00:00:00", "not_after" => "2026-12-01T00:00:00" },
        { "common_name" => "www.example.com", "name_value" => "www.example.com\n*.www.example.com", "issuer_name" => "CA Two", "not_before" => "2026-02-01T00:00:00", "not_after" => "2027-02-01T00:00:00" }
      ]
      ip_rdap = { "handle" => "NET-93-184-216-0", "name" => "EXAMPLE-NET", "startAddress" => "93.184.216.0", "endAddress" => "93.184.216.255", "country" => "US", "cidr0_cidrs" => [{ "v4prefix" => "93.184.216.0", "length" => 24 }] }
      ipwho = { "ip" => "93.184.216.34", "success" => true, "country" => "United States", "country_code" => "US", "city" => "Los Angeles", "connection" => { "asn" => 15_169, "org" => "Google LLC", "isp" => "Google LLC", "domain" => "google.com" } }
      autnum = { "handle" => "AS15169", "name" => "GOOGLE", "startAutnum" => 15_169, "endAutnum" => 15_169, "country" => "US", "entities" => [{ "roles" => ["registrant"], "vcardArray" => ["vcard", [["fn", {}, "text", "Google LLC"]]] }] }
      cdx = [%w[timestamp original statuscode mimetype digest], ["20240101000000", "https://example.com/", "200", "text/html", "abc"]]
      http = FakeHttp.new do |_method, url, _body|
        case url
        when %r{rdap\.org/domain/example\.com} then http_response(status: 200, url: url, headers: { "content-type" => "application/rdap+json" }, body: JSON.generate(rdap_domain))
        when %r{crt\.sh/} then http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: JSON.generate(certs))
        when %r{api\.hackertarget\.com/hostsearch/} then http_response(status: 200, url: url, body: "www.example.com,93.184.216.34\n")
        when %r{web\.archive\.org/cdx/} then http_response(status: 200, url: url, body: JSON.generate(cdx))
        when %r{rdap\.org/ip/93\.184\.216\.34} then http_response(status: 200, url: url, body: JSON.generate(ip_rdap))
        when %r{ipwho\.is/93\.184\.216\.34} then http_response(status: 200, url: url, body: JSON.generate(ipwho))
        when %r{rdap\.arin\.net/registry/autnum/15169} then http_response(status: 200, url: url, body: JSON.generate(autnum))
        when %r{api\.hackertarget\.com/aslookup/\?q=AS15169} then http_response(status: 200, url: url, body: "\"15169\",\"GOOGLE, US\" 93.184.216.0/24 8.8.8.0/24")
        when %r{gravatar\.com/.*\.json} then http_response(status: 200, url: url, body: "")
        else http_response(status: 404, url: url)
        end
      end

      seed = HongLing::Models::Seed.new(domain: "example.com", email: "analyst@example.com", asn: "AS15169")
      with_workspace(config) do |ws|
        engine = HongLing::Pipeline::Engine.new(config: config, workspace: ws, http_client: http, dns: dns)
        outcome = engine.run(seed: seed, categories: %w[domain_dns ip_infra archives email_metadata])
        results = outcome.results
        assert_equal "completed", outcome.run.status
        assert_equal 0, outcome.counts["error"], outcome.results.select(&:error?).map { |r| [r.title, r.evidence] }.inspect

        resolve_results = results.select { |r| r.source == "dns_resolve" }
        assert_equal 3, resolve_results.size
        assert resolve_results.all? { |r| r.kind == "dns_record" && r.target_type == "subdomain" && r.found? }
        assert_includes resolve_results.map(&:target_value).uniq.sort, "api.example.com"
        assert_includes resolve_results.map(&:target_value).uniq.sort, "www.example.com"

        ip_results = results.select { |r| r.category == "ip_infra" && r.found? }
        assert_equal 3, ip_results.size, ip_results.map { |r| [r.kind, r.platform] }.inspect
        assert ip_results.any? { |r| r.kind == "ip_network" && r.evidence["cidr"] == "93.184.216.0/24" }
        assert ip_results.any? { |r| r.kind == "ip_asn" && r.evidence["asn"] == "AS15169" }
        assert ip_results.any? { |r| r.kind == "asn" && r.evidence["asn"] == "AS15169" && r.evidence["prefixes"].include?("8.8.8.0/24") }
        assert_equal ["93.184.216.34"], ip_results.select { |r| r.target_type == "ip" }.map(&:target_value).uniq

        assert results.any? { |r| r.category == "domain_dns" && r.kind == "domain_whois" && r.found? }
        assert results.any? { |r| r.category == "archives" && r.kind == "archive" && r.url.include?("web.archive.org") }
        assert results.any? { |r| r.category == "email_metadata" && r.title == "DMARC policy p=reject" }
        assert results.any? { |r| r.category == "email_metadata" && r.kind == "email_format" && r.status == "GATED_MANUAL" && r.raw_meta["probe_performed"] == false }
        assert results.any? { |r| r.kind == "breach" && r.status == "GATED_MANUAL" && r.evidence["gate_reason"] == "no_api_key" }
        assert results.any? { |r| r.kind == "profile" && r.platform == "gravatar" && r.status == "NOT_FOUND" }

        graph = outcome.graph
        assert graph.node("domain:example.com")
        assert graph.node("subdomain:api.example.com")
        assert graph.node("subdomain:www.example.com")
        assert graph.node("ip:93.184.216.34")
        assert graph.node("ip:93.184.216.35")
        assert graph.node("asn:AS15169")
        assert graph.node("org:google workspace")
        assert graph.node("org:example registrar")
        assert graph.node("domain:_spf.google.com")
        assert_equal 1, graph.node("domain:example.com").attributes["archives_count"]
        edges = graph.edges.values
        assert edges.any? { |edge| edge.src == "domain:example.com" && edge.dst == "ip:93.184.216.34" && edge.type == "RESOLVES_TO" && edge.label == "A" }
        assert edges.any? { |edge| edge.src == "subdomain:api.example.com" && edge.dst == "ip:93.184.216.35" && edge.type == "RESOLVES_TO" }
        assert edges.any? { |edge| edge.src == "ip:93.184.216.34" && edge.dst == "asn:AS15169" && edge.type == "HOSTED_IN" }
        assert edges.any? { |edge| edge.src == "asn:AS15169" && edge.dst == "org:google llc" && edge.type == "RELATED_TO" }
        assert edges.any? { |edge| edge.src == "domain:example.com" && edge.dst == "org:google workspace" && edge.label == "spf_provider" }
        assert edges.any? { |edge| edge.src == "domain:example.com" && edge.dst == "org:example registrar" && edge.label == "registrar" }
        assert_operator results.length, :>=, 14
        assert_equal results.length, ws.results.for_run(outcome.run.id).length
      end
    end
  end

  def test_scope_guard_no_jobs_collector_exception_and_cancellation
    with_tmpdir do |dir|
      base = {
        "network" => fast_network, "scan" => { "cn_social" => false, "global_social" => false },
        "scope" => { "excluded_saas_domains" => [], "deny_domains" => ["blocked.example"] }
      }
      config = build_config(dir, data: base)
      with_workspace(config) do |ws|
        engine = HongLing::Pipeline::Engine.new(config: config, workspace: ws, http_client: FakeHttp.new)
        error = assert_raises(HongLing::ScopeError) { engine.run(seed: HongLing::Models::Seed.new(domain: "api.blocked.example"), categories: ["domain_dns"]) }
        assert_equal :domain_denied, error.code
        assert_empty ws.runs.recent

        no_jobs = assert_raises(HongLing::NoMatchingCollectorsError) { engine.run(seed: HongLing::Models::Seed.new(domain: "example.com"), categories: ["username"]) }
        assert_match(/no jobs/, no_jobs.message)
        assert_empty ws.runs.recent

        exploding_class = Class.new(HongLing::Collectors::Base) do
          def initialize
            super(name: "exploding", category: "username", inputs: [:username], source: "test")
          end

          def collect(_env, _target, _emit)
            raise "collector exploded"
          end
        end
        registry = HongLing::Collectors::Registry.new
        registry.register(exploding_class.new)
        engine_error = HongLing::Pipeline::Engine.new(config: config, workspace: ws, registry: registry, http_client: FakeHttp.new)
        outcome = engine_error.run(seed: HongLing::Models::Seed.new(username: "blue"), categories: ["username"])
        assert_equal "completed", outcome.run.status
        assert_equal 1, outcome.counts["error"]
        result = outcome.results.first
        assert_equal "ERROR", result.status
        assert_equal "collector exploded", result.evidence["error"]
        assert_equal "RuntimeError", result.evidence["error_class"]

        holder = {}
        cancelling_class = Class.new(HongLing::Collectors::Base) do
          define_method(:initialize) do
            super(name: "cancelling", category: "username", inputs: [:username], source: "test")
          end

          define_method(:collect) do |_env, target, emit|
            emit.call(build_result(target, status: "FOUND", kind: "profile", title: "Partial", profile_url: "https://partial.test/blue", confidence: 0.8))
            holder[:engine].cancel!
            raise HongLing::ScanCancelled, "stop now"
          end
        end
        registry2 = HongLing::Collectors::Registry.new
        registry2.register(cancelling_class.new)
        engine_cancel = HongLing::Pipeline::Engine.new(config: config, workspace: ws, registry: registry2, http_client: FakeHttp.new)
        holder[:engine] = engine_cancel
        outcome_cancel = engine_cancel.run(seed: HongLing::Models::Seed.new(username: "blue"), categories: ["username"])
        assert_equal "cancelled", outcome_cancel.run.status
        assert_equal 1, outcome_cancel.counts["found"]
        assert_equal 0, outcome_cancel.counts["error"]
        assert_equal "https://partial.test/blue", outcome_cancel.results.first.profile_url
        assert_equal "cancelled", ws.runs.find(outcome_cancel.run.id).status
      end
    end
  end
end
