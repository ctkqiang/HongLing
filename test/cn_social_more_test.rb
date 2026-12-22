# frozen_string_literal: true

require "test_helper"

class V2exTest < Minitest::Test
  def setup
    @v2ex = HongLing::Collectors::CnSocial::V2ex.new
  end

  def test_reference_normalization
    ref = @v2ex.normalize_reference("https://www.v2ex.com/member/Livid")
    assert_equal "Livid", ref[:login]
    assert_equal "https://www.v2ex.com/member/Livid", ref[:profile_url]
    assert_equal "https://www.v2ex.com/api/members/show.json?username=Livid", ref[:api_url]
    assert_equal "https://www.v2ex.com/search?q=Livid", ref[:search_url]
    assert_equal "Livid", @v2ex.normalize_reference("v2ex:Livid")[:login]
    assert_equal "Livid", @v2ex.normalize_reference("https://www.v2ex.com/u/Livid")[:login]
  end

  def test_api_found_not_found_rate_limit_and_error
    body = JSON.generate(
      status: "found", id: 1, username: "Livid", url: "https://www.v2ex.com/u/Livid",
      tagline: "Remember the bigger green", bio: "bio", website: "https://example.test",
      location: "CN", github: "livid", created: 1_272_203_146, avatar_large: "https://cdn.example/a.png"
    )
    http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: body) }
    found = result_from(@v2ex, { type: "username", value: "Livid" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.v2ex.com/member/Livid", found.profile_url
    assert_equal "Livid", found.evidence["login"]
    assert_equal 1, found.evidence["member_id"]
    assert_equal "Remember the bigger green", found.evidence["tagline"]
    assert_equal 0.92, found.confidence
    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url, headers: { "content-type" => "application/json" }, body: '{"status":"error","message":"Object Not Found"}') }
    assert_equal "NOT_FOUND", result_from(@v2ex, { type: "username", value: "nobody" }, http: missing_http).first.status

    limited_http = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    gated = result_from(@v2ex, { type: "username", value: "Livid" }, http: limited_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "v2ex_api_rate_limited", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "v2ex_search"
    assert gated.dorks.any? { |dork| dork["url"].include?("site%3Av2ex.com") }

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@v2ex, { type: "username", value: "Livid" }, http: down_http).first.status

    invalid_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "not-json") }
    assert_equal "ERROR", result_from(@v2ex, { type: "username", value: "Livid" }, http: invalid_http).first.status
  end
end

class CnblogsTest < Minitest::Test
  def setup
    @cnblogs = HongLing::Collectors::CnSocial::Cnblogs.new
  end

  def test_reference_normalization
    ref = @cnblogs.normalize_reference("https://www.cnblogs.com/dudu/")
    assert_equal "dudu", ref[:login]
    assert_equal "https://www.cnblogs.com/dudu/", ref[:profile_url]
    assert_equal "https://zzk.cnblogs.com/s?w=dudu", ref[:search_url]
    assert_equal "dudu", @cnblogs.normalize_reference("cnblogs:dudu")[:login]
  end

  def test_profile_found_missing_gate_and_error
    profile_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: "<html><head><title>dudu - 博客园</title></head><body>博客园用户</body></html>")
    end
    found = result_from(@cnblogs, { type: "username", value: "dudu" }, http: profile_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.cnblogs.com/dudu/", found.profile_url
    assert_equal "dudu - 博客园", found.evidence["page_title"]
    assert_equal 0.82, found.confidence

    missing_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 404, url: url, body: "<html><head><title>404 页面不存在 - 博客园</title></head></html>")
    end
    assert_equal "NOT_FOUND", result_from(@cnblogs, { type: "username", value: "nobody" }, http: missing_http).first.status

    marker_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><body>页面不存在</body></html>") }
    assert_equal "NOT_FOUND", result_from(@cnblogs, { type: "username", value: "nobody" }, http: marker_http).first.status

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><title>安全验证</title><body>请输入验证码</body></html>") }
    gated = result_from(@cnblogs, { type: "username", value: "dudu" }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "cnblogs_gate", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "cnblogs_search"

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 502, url: url) }
    assert_equal "ERROR", result_from(@cnblogs, { type: "username", value: "dudu" }, http: down_http).first.status
  end
end

class DoubanTest < Minitest::Test
  def setup
    @douban = HongLing::Collectors::CnSocial::Douban.new
  end

  def test_reference_normalization
    ref = @douban.normalize_reference("https://www.douban.com/people/ahbei/")
    assert_equal "ahbei", ref[:account]
    assert_equal "https://www.douban.com/people/ahbei/", ref[:profile_url]
    assert_equal "https://www.douban.com/search?q=ahbei", ref[:search_url]
    assert_equal "ahbei", @douban.normalize_reference("douban:ahbei")[:account]
  end

  def test_profile_found_missing_gate_rate_limit_and_error
    profile_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: "<html><head><title>阿北</title></head><body><a href=\"https://www.douban.com/people/ahbei/\">个人主页</a></body></html>")
    end
    found = result_from(@douban, { type: "username", value: "ahbei" }, http: profile_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.douban.com/people/ahbei/", found.profile_url
    assert_equal "阿北", found.evidence["page_title"]
    assert_equal 0.78, found.confidence

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url, body: "<title>页面不存在</title>") }
    assert_equal "NOT_FOUND", result_from(@douban, { type: "username", value: "nobody" }, http: missing_http).first.status

    marker_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><body>账号不存在</body></html>") }
    assert_equal "NOT_FOUND", result_from(@douban, { type: "username", value: "nobody" }, http: marker_http).first.status

    limited_http = FakeHttp.new { |_m, url, _b| http_response(status: 418, url: url) }
    limited = result_from(@douban, { type: "username", value: "ahbei" }, http: limited_http).first
    assert_equal "GATED_MANUAL", limited.status
    assert_equal "douban_rate_limited", limited.evidence["gate_reason"]
    assert_includes limited.dorks.map { |dork| dork["engine"] }, "douban_search"

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><body>检测到有异常请求</body></html>") }
    gate = result_from(@douban, { type: "username", value: "ahbei" }, http: gate_http).first
    assert_equal "GATED_MANUAL", gate.status
    assert_equal "douban_gate", gate.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@douban, { type: "username", value: "ahbei" }, http: down_http).first.status
  end
end

class XimalayaTest < Minitest::Test
  def setup
    @ximalaya = HongLing::Collectors::CnSocial::Ximalaya.new
  end

  def test_reference_normalization
    ref = @ximalaya.normalize_reference("https://www.ximalaya.com/zhubo/1/")
    assert_equal "1", ref[:uid]
    assert_equal "https://www.ximalaya.com/zhubo/1/", ref[:profile_url]
    assert_equal "https://www.ximalaya.com/revision/user/basic?uid=1", ref[:api_url]
    assert_equal "1", @ximalaya.normalize_reference("ximalaya:1")[:uid]
    assert_equal "1", @ximalaya.normalize_reference("1")[:uid]
    keyword = @ximalaya.normalize_reference("测试主播")
    assert_nil keyword[:uid]
    assert_equal "keyword", keyword[:mode]
  end

  def test_nickname_is_gated_without_probe
    http = FakeHttp.new { |_m, _url, _b| raise "nickname must not trigger a probe" }
    gated = result_from(@ximalaya, { type: "username", value: "测试主播" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "ximalaya_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "ximalaya_search"
  end

  def test_api_found_not_found_rate_limit_and_error
    body = JSON.generate(ret: 200, msg: "基本信息", data: { uid: 1, nickName: "系统通知", personalSignature: "hello", isVip: false, cover: "https://img.example/a.png" })
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: body) }
    found = result_from(@ximalaya, { type: "username", value: "1" }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.ximalaya.com/zhubo/1/", found.profile_url
    assert_equal "系统通知", found.evidence["nickname"]
    assert_equal 0.9, found.confidence

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"ret":400,"msg":"uid = 999,该用户不存在！"}') }
    missing = result_from(@ximalaya, { type: "username", value: "999" }, http: missing_http).first
    assert_equal "NOT_FOUND", missing.status
    assert_includes missing.evidence["api_message"], "不存在"

    limited_http = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    limited = result_from(@ximalaya, { type: "username", value: "1" }, http: limited_http).first
    assert_equal "GATED_MANUAL", limited.status
    assert_equal "ximalaya_api_rate_limited", limited.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@ximalaya, { type: "username", value: "1" }, http: down_http).first.status
  end
end

class KuaishouTest < Minitest::Test
  def setup
    @kuaishou = HongLing::Collectors::CnSocial::Kuaishou.new
    @id = "3xabc12345"
  end

  def test_reference_normalization
    ref = @kuaishou.normalize_reference("https://www.kuaishou.com/profile/#{@id}")
    assert_equal @id, ref[:id]
    assert_equal "https://www.kuaishou.com/profile/#{@id}", ref[:profile_url]
    assert_equal "https://www.kuaishou.com/search/video?searchKey=3xabc12345", ref[:search_url]
    assert_equal @id, @kuaishou.normalize_reference("kuaishou:#{@id}")[:id]
    assert_equal @id, @kuaishou.normalize_reference(@id)[:id]
    keyword = @kuaishou.normalize_reference("测试用户")
    assert_nil keyword[:id]
    assert_equal "keyword", keyword[:mode]
  end

  def test_nickname_is_gated_without_probe
    http = FakeHttp.new { |_m, _url, _b| raise "nickname must not trigger a probe" }
    gated = result_from(@kuaishou, { type: "username", value: "测试用户" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "kuaishou_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "kuaishou_search"
  end

  def test_structured_profile_shell_gate_missing_and_error
    structured_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: %(<html><title>快手</title><script>window.__APOLLO_STATE__={"userName":"测试用户","id":"#{@id}"}</script></html>))
    end
    found = result_from(@kuaishou, { type: "username", value: @id }, http: structured_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.kuaishou.com/profile/#{@id}", found.profile_url
    assert_equal "测试用户", found.evidence["nickname"]

    shell_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><script>window.__CDN_DISPATCH__={};ie(\"userName\")</script></html>") }
    shell = result_from(@kuaishou, { type: "username", value: @id }, http: shell_http).first
    assert_equal "GATED_MANUAL", shell.status
    assert_equal "kuaishou_requires_manual_verification", shell.evidence["gate_reason"]

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@kuaishou, { type: "username", value: @id }, http: missing_http).first.status

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, body: "<title>安全验证</title>") }
    gated = result_from(@kuaishou, { type: "username", value: @id }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "kuaishou_login_or_antibot_wall", gated.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@kuaishou, { type: "username", value: @id }, http: down_http).first.status
  end
end

class ToutiaoTest < Minitest::Test
  def setup
    @toutiao = HongLing::Collectors::CnSocial::Toutiao.new
    @token = "MS4wLjABAAAA_test_token_12345"
  end

  def test_reference_normalization
    ref = @toutiao.normalize_reference("https://www.toutiao.com/c/user/token/#{@token}/")
    assert_equal @token, ref[:token]
    assert_equal "token", ref[:mode]
    assert_equal "https://www.toutiao.com/c/user/token/#{@token}/", ref[:profile_url]
    assert_equal @token, @toutiao.normalize_reference(@token)[:token]
    assert_equal "token", @toutiao.normalize_reference("toutiao:#{@token}")[:mode]
    uid = @toutiao.normalize_reference("https://www.toutiao.com/c/user/123456/")
    assert_equal "123456", uid[:uid]
    assert_equal "uid", uid[:mode]
    assert_equal "https://www.toutiao.com/c/user/123456/", uid[:profile_url]
    assert_equal "123456", @toutiao.normalize_reference("123456")[:uid]
    keyword = @toutiao.normalize_reference("测试头条")
    assert_nil keyword[:id]
    assert_equal "keyword", keyword[:mode]
  end

  def test_nickname_is_gated_without_probe
    http = FakeHttp.new { |_m, _url, _b| raise "nickname must not trigger a probe" }
    gated = result_from(@toutiao, { type: "username", value: "测试头条" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "toutiao_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "toutiao_search"
  end

  def test_structured_profile_shell_gate_missing_and_error
    structured_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: %(<html><title>今日头条</title><script>{"user_name":"测试头条","id":"#{@token}"}</script></html>))
    end
    found = result_from(@toutiao, { type: "username", value: @token }, http: structured_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://www.toutiao.com/c/user/token/#{@token}/", found.profile_url
    assert_equal "测试头条", found.evidence["screen_name"]

    shell_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><title>今日头条</title><div id=\"root\"></div></html>") }
    shell = result_from(@toutiao, { type: "username", value: @token }, http: shell_http).first
    assert_equal "GATED_MANUAL", shell.status
    assert_equal "toutiao_requires_manual_verification", shell.evidence["gate_reason"]

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@toutiao, { type: "username", value: @token }, http: missing_http).first.status

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, body: "<title>安全验证</title>") }
    gated = result_from(@toutiao, { type: "username", value: @token }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "toutiao_login_or_antibot_wall", gated.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@toutiao, { type: "username", value: @token }, http: down_http).first.status
  end
end

class BaijiahaoTest < Minitest::Test
  def setup
    @baijiahao = HongLing::Collectors::CnSocial::Baijiahao.new
  end

  def test_reference_normalization
    ref = @baijiahao.normalize_reference("https://author.baidu.com/home?from=bjh_article&app_id=1621571524526929")
    assert_equal "1621571524526929", ref[:app_id]
    assert_equal "https://author.baidu.com/home?from=bjh_article&app_id=1621571524526929", ref[:profile_url]
    assert_equal "1621571524526929", @baijiahao.normalize_reference("baijiahao:1621571524526929")[:app_id]
    assert_equal "1621571524526929", @baijiahao.normalize_reference("1621571524526929")[:app_id]
    keyword = @baijiahao.normalize_reference("测试作者")
    assert_nil keyword[:app_id]
    assert_equal "keyword", keyword[:mode]
  end

  def test_nickname_is_gated_without_probe
    http = FakeHttp.new { |_m, _url, _b| raise "nickname must not trigger a probe" }
    gated = result_from(@baijiahao, { type: "username", value: "测试作者" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "baijiahao_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "baijiahao_search"
  end

  def test_structured_profile_shell_gate_missing_and_error
    app_id = "1621571524526929"
    structured_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: %(<html><title>百家号</title><script>{"author_name":"测试作者","app_id":"#{app_id}"}</script></html>))
    end
    found = result_from(@baijiahao, { type: "username", value: app_id }, http: structured_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://author.baidu.com/home?from=bjh_article&app_id=#{app_id}", found.profile_url
    assert_equal "测试作者", found.evidence["author_name"]

    shell_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><title></title><div id=root></div></html>") }
    shell = result_from(@baijiahao, { type: "username", value: app_id }, http: shell_http).first
    assert_equal "GATED_MANUAL", shell.status
    assert_equal "baijiahao_requires_manual_verification", shell.evidence["gate_reason"]

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@baijiahao, { type: "username", value: app_id }, http: missing_http).first.status

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, body: "<title>百度安全验证</title>") }
    gated = result_from(@baijiahao, { type: "username", value: app_id }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "baidu_captcha_wall", gated.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@baijiahao, { type: "username", value: app_id }, http: down_http).first.status
  end
end

class SegmentfaultTest < Minitest::Test
  def setup
    @sf = HongLing::Collectors::CnSocial::Segmentfault.new
  end

  def test_reference_normalization
    ref = @sf.normalize_reference("https://segmentfault.com/u/alice")
    assert_equal "alice", ref[:slug]
    assert_equal "https://segmentfault.com/u/alice", ref[:profile_url]
    assert_equal "https://segmentfault.com/search?q=alice", ref[:search_url]
    assert_equal "alice", @sf.normalize_reference("sf:alice")[:slug]
    assert_equal "alice", @sf.normalize_reference("segmentfault:alice")[:slug]
  end

  def test_profile_found_missing_gate_and_error
    profile_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: "<html><head><title>Alice - SegmentFault 思否</title></head><body><div class=\"profile-card\">segmentfault.com/u/alice</div></body></html>")
    end
    found = result_from(@sf, { type: "username", value: "alice" }, http: profile_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://segmentfault.com/u/alice", found.profile_url
    assert_equal "Alice - SegmentFault 思否", found.evidence["page_title"]
    assert_equal 0.78, found.confidence

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@sf, { type: "username", value: "nobody" }, http: missing_http).first.status

    antibot_http = FakeHttp.new { |_m, url, _b| http_response(status: 468, url: url, body: "") }
    gated = result_from(@sf, { type: "username", value: "alice" }, http: antibot_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "segmentfault_antibot_gate", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "segmentfault_search"

    marker_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><body>安全验证</body></html>") }
    assert_equal "GATED_MANUAL", result_from(@sf, { type: "username", value: "alice" }, http: marker_http).first.status

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@sf, { type: "username", value: "alice" }, http: down_http).first.status
  end
end

class OschinaTest < Minitest::Test
  def setup
    @oschina = HongLing::Collectors::CnSocial::Oschina.new
  end

  def test_reference_normalization
    ref = @oschina.normalize_reference("https://my.oschina.net/u/1")
    assert_equal "1", ref[:user_id]
    assert_equal "https://my.oschina.net/u/1", ref[:profile_url]
    assert_equal "https://www.oschina.net/search?scope=user&q=1", ref[:search_url]
    assert_equal "1", @oschina.normalize_reference("oschina:1")[:user_id]
    assert_equal "1", @oschina.normalize_reference("1")[:user_id]
    keyword = @oschina.normalize_reference("开源用户")
    assert_nil keyword[:user_id]
    assert_equal "keyword", keyword[:mode]
  end

  def test_nickname_is_gated_without_probe
    http = FakeHttp.new { |_m, _url, _b| raise "username must not trigger a probe" }
    gated = result_from(@oschina, { type: "username", value: "开源用户" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "oschina_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "oschina_search"
  end

  def test_structured_profile_shell_gate_missing_and_error
    structured_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: %(<html><title>开源中国</title><script>{"nickname":"开源用户","id":"1"}</script></html>))
    end
    found = result_from(@oschina, { type: "username", value: "1" }, http: structured_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://my.oschina.net/u/1", found.profile_url
    assert_equal "开源用户", found.evidence["nickname"]

    shell_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><title>OSCHINA</title><div id=app></div></html>") }
    shell = result_from(@oschina, { type: "username", value: "1" }, http: shell_http).first
    assert_equal "GATED_MANUAL", shell.status
    assert_equal "oschina_requires_manual_verification", shell.evidence["gate_reason"]

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@oschina, { type: "username", value: "1" }, http: missing_http).first.status

    gate_http = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, body: "<title>安全验证</title>") }
    gated = result_from(@oschina, { type: "username", value: "1" }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "oschina_gate", gated.evidence["gate_reason"]

    down_http = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@oschina, { type: "username", value: "1" }, http: down_http).first.status
  end
end
