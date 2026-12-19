# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "hongling"
require "json"
require "minitest/autorun"
require "stringio"
require "tmpdir"
require "fileutils"

# 测试用的 HTTP 替身：记录每次请求，并通过代码块决定返回值或抛出异常。
# 这样收集器与检查器的测试完全离线、可重复，而且能精确断言方法、URL、请求体和请求头。
class FakeHttp
  attr_reader :requests

  def initialize(&resolver)
    @resolver = resolver || ->(_method, _url, _body, _headers) { HongLingTestHelpers.http_response(status: 404, url: "https://example.test/") }
    @requests = []
    @mutex = Mutex.new
  end

  def request(method, url, headers: {}, body: nil, cache_ttl: nil, follow_redirects: true, max_redirects: 5)
    @mutex.synchronize do
      @requests << { method: method.to_s.upcase, url: url, headers: headers, body: body, follow_redirects: follow_redirects }
    end
    @resolver.call(method.to_s.upcase, url, body, headers)
  end

  def get(url, headers: {}, cache_ttl: nil, follow_redirects: true)
    request("GET", url, headers: headers, cache_ttl: cache_ttl, follow_redirects: follow_redirects)
  end

  def head(url, headers: {}, cache_ttl: nil, follow_redirects: true)
    request("HEAD", url, headers: headers, cache_ttl: cache_ttl, follow_redirects: follow_redirects)
  end
end

# 测试用的 DNS 替身：按 [名称, 记录类型] 返回预设结果或抛出预设异常。
class FakeDns
  def initialize(data = {}, errors = {})
    @data = data
    @errors = errors
  end

  def a(name)
    fetch(name, :a, [])
  end

  def aaaa(name)
    fetch(name, :aaaa, [])
  end

  def mx(name)
    fetch(name, :mx, [])
  end

  def ns(name)
    fetch(name, :ns, [])
  end

  def txt(name)
    fetch(name, :txt, [])
  end

  def cname(name)
    fetch(name, :cname, [])
  end

  def soa(name)
    fetch(name, :soa, nil)
  end

  def caa(name)
    fetch(name, :caa, [])
  end

  def resolve_ips(name)
    (a(name) + aaaa(name)).uniq
  rescue HongLing::DnsError
    []
  end

  private

  def fetch(name, type, default)
    key = "#{name}:#{type}"
    raise @errors[key] if @errors.key?(key)

    value = @data[[name, type]] || @data[key]
    value.nil? ? default : value
  end
end

module HongLingTestHelpers
  def http_response(status:, body: "", headers: {}, url: "https://example.test/", final_url: nil, method: "GET",
                    from_cache: false, stale: false, attempts: 1, truncated: false, redirects: [])
    normalized = (headers || {}).transform_keys { |key| key.to_s.downcase }
    normalized["content-type"] ||= "text/html; charset=utf-8"
    HongLing::Services::HttpClient::Response.new(
      method: method, url: url, status: status, headers: normalized, body: body, final_url: final_url || url,
      from_cache: from_cache, stale: stale, fetched_at: Time.now.utc, duration_ms: 12, attempts: attempts,
      cache_key: "test-cache-key", body_sha256: Digest::SHA256.hexdigest(body.to_s), truncated: truncated,
      redirects: redirects
    )
  end

  def build_env(http:, config: nil, locale: "en", dns: nil, env: {})
    cfg = config || build_config(Dir.mktmpdir("hongling-env"), data: { "scope" => { "excluded_saas_domains" => [] } })
    HongLing::Collectors::Env.new(config: cfg, http: http, dns: dns, locale: locale, env: env)
  end

  def result_from(collector, target, http:, **env_options)
    results = []
    collector.collect(build_env(http: http, **env_options), target, ->(result) { results << result })
    results
  end

  # 每个测试拥有独立的配置目录和数据目录，避免读写真实用户主目录。
  def with_tmpdir(prefix = "hongling-test")
    Dir.mktmpdir(prefix) do |dir|
      yield dir
    end
  end

  def build_config(dir, data: {}, env: {})
    path = File.join(dir, "config.yaml")
    HongLing::Config.new(path: path, data: data, env: env)
  end

  def with_workspace(config)
    workspace = HongLing::Store::Workspace.new(config).open
    yield workspace
  ensure
    workspace&.close
  end

  def capture_cli(argv, stdin: +"", env: {}, tty: nil)
    stdout = StringIO.new
    stderr = StringIO.new
    input = StringIO.new(stdin)
    status = HongLing::Application::Main.new(argv, stdin: input, stdout: stdout, stderr: stderr, env: env, tty: tty).call
    [status, stdout.string, stderr.string]
  end
end

class Minitest::Test
  include HongLingTestHelpers
end
