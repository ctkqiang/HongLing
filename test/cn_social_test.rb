# frozen_string_literal: true

require "test_helper"

class CnSocialRegistryTest < Minitest::Test
  def test_nineteen_platforms_registered_with_metadata_and_dorks_ready
    platforms = HongLing::Collectors::CnSocial.platforms
    assert_equal %w[weibo wechat xiaohongshu douyin bilibili zhihu tieba juejin csdn gitee v2ex cnblogs douban ximalaya kuaishou toutiao baijiahao segmentfault oschina], platforms.map(&:key)
    platforms.each do |platform|
      assert_equal "username", platform.category
      assert_equal "platform", platform.subcategory
      assert_equal "platform", platform.source
      assert platform.cn_social?
      assert platform.accepts?(:username)
      refute_empty platform.description("en")
      refute_empty platform.description("zh")
      refute_empty platform.strategy
    end
  end
end

class WeiboTest < Minitest::Test
  def setup
    @weibo = HongLing::Collectors::CnSocial::Weibo.new
  end

  def test_uid_normalisation
    ref = @weibo.normalize_reference("1642904381")
    assert_equal "uid", ref[:mode]
    assert_equal "1642904381", ref[:uid]
    assert_equal "https://weibo.com/u/1642904381", ref[:profile_url]
    assert_equal "https://m.weibo.cn/api/container/getIndex?type=uid&value=1642904381", ref[:probe_url]

    assert_equal "1642904381", @weibo.normalize_reference("uid:1642904381")[:uid]
    assert_equal "uid", @weibo.normalize_reference("https://weibo.com/u/1642904381?tab=1")[:mode]
    nickname = @weibo.normalize_reference("@张三")
    assert_equal "nickname", nickname[:mode]
    assert_nil nickname[:uid]
    assert_equal "https://weibo.com/n/%E5%BC%A0%E4%B8%89", nickname[:profile_url]
    assert_equal "https://s.weibo.com/user?q=%E5%BC%A0%E4%B8%89", nickname[:search_url]
  end

  def test_visitor_wall_becomes_gated_manual_with_dorks_and_uid_evidence
    http = FakeHttp.new do |_method, url, _body|
      http_response(status: 200, url: url, final_url: "https://passport.weibo.com/visitor/visitor?entry=miniblog",
                    body: "<title>Sina Visitor System</title>")
    end
    result = result_from(@weibo, { type: "username", value: "1642904381" }, http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "manual", result.kind
    assert_equal "weibo_visitor_wall", result.evidence["gate_reason"]
    assert_equal "1642904381", result.raw_meta["normalized_uid"]
    assert result.raw_meta["probe_performed"]
    assert_equal 200, result.raw_meta["http_status"]
    assert_equal "https://weibo.com/u/1642904381", result.profile_url
    engines = result.dorks.map { |dork| dork["engine"] }
    assert_includes engines, "weibo_search"
    assert_includes engines, "baidu"
    assert_includes engines, "bing"
    assert_includes engines, "sogou"
    assert_includes engines, "google"
    assert http.requests.first[:url].start_with?("https://m.weibo.cn/api/container/getIndex")
  end

  def test_json_ok_user_is_found_and_missing_user_is_not_found
    user_body = JSON.generate(ok: 1, data: { userInfo: { id: 1642904381, screen_name: "测试用户", followers_count: 12, verified: false } })
    http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: user_body) }
    found = result_from(@weibo, { type: "username", value: "1642904381" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "测试用户", found.evidence["screen_name"]
    assert_equal 12, found.evidence["followers_count"]
    assert_equal "https://weibo.com/u/1642904381", found.profile_url
    assert_equal 0.9, found.confidence

    missing_body = JSON.generate(ok: 0, errmsg: "用户不存在")
    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: missing_body) }
    missing = result_from(@weibo, { type: "username", value: "1642904381" }, http: missing_http).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "用户不存在", missing.evidence["errmsg"]
  end

  def test_http_404_refusal_and_server_error
    http404 = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@weibo, { type: "username", value: "nobody" }, http: http404).first.status

    refused = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"ok":0,"errmsg":"请先登录"}') }
    gated = result_from(@weibo, { type: "username", value: "1642904381" }, http: refused).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "weibo_api_refused", gated.evidence["gate_reason"]

    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    failed = result_from(@weibo, { type: "username", value: "1642904381" }, http: down).first
    assert_equal "ERROR", failed.status
    assert_equal 503, failed.evidence["http_status"]
  end
end

class WechatTest < Minitest::Test
  def test_wechat_never_probes_and_emits_sogou_wechat_and_search_dorks
    wechat = HongLing::Collectors::CnSocial::Wechat.new
    http = FakeHttp.new { |_m, _url, _b| raise "WeChat handler must not touch the network" }
    result = result_from(wechat, { type: "username", value: "新华社" }, http: http).first
    assert_equal "GATED_MANUAL", result.status
    assert_equal "wechat_private_ecosystem", result.evidence["gate_reason"]
    refute result.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes result.dorks.map { |dork| dork["engine"] }, "sogou_wechat_account"
    assert_includes result.dorks.map { |dork| dork["engine"] }, "sogou_wechat_article"
    account = result.dorks.find { |dork| dork["engine"] == "sogou_wechat_account" }
    assert_equal "https://weixin.sogou.com/weixin?type=1&query=%E6%96%B0%E5%8D%8E%E7%A4%BE", account["url"]
    assert result.dorks.any? { |dork| dork["url"].include?("site%3Amp.weixin.qq.com") }
  end
end

class XiaohongshuTest < Minitest::Test
  def setup
    @xhs = HongLing::Collectors::CnSocial::Xiaohongshu.new
    @hex = "5f1a2b3c4d5e6f7a8b9c0d1e"
  end

  def test_id_mapping_from_plain_prefixed_and_url
    assert_equal @hex, @xhs.normalize_reference(@hex)[:id]
    assert_equal @hex, @xhs.normalize_reference("xhs:#{@hex}")[:id]
    ref = @xhs.normalize_reference("https://www.xiaohongshu.com/user/profile/#{@hex}")
    assert_equal @hex, ref[:id]
    assert_equal "user_id", ref[:mode]
    assert_equal "https://www.xiaohongshu.com/user/profile/#{@hex}", ref[:profile_url]
    keyword = @xhs.normalize_reference("@测试用户")
    assert_nil keyword[:id]
    assert_equal "keyword", keyword[:mode]
    assert keyword[:search_url].start_with?("https://www.xiaohongshu.com/search_result?keyword=")
  end

  def test_login_modal_is_gated_manual_and_structured_profile_is_found
    gated_http = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: "<html><script>window.__INITIAL_STATE__={}</script><div>登录后查看</div></html>")
    end
    gated = result_from(@xhs, { type: "username", value: "测试用户" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "xiaohongshu_login_or_antibot_wall", gated.evidence["gate_reason"]
    refute_nil gated.profile_url
    assert gated.raw_meta["probe_performed"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "xiaohongshu_search"

    found_body = %(<html><script>window.__INITIAL_STATE__={"userPageData":{"userInfo":{"nickname":"小红"}},"user_id":"#{@hex}"}</script></html>)
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: found_body) }
    found = result_from(@xhs, { type: "username", value: @hex }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "小红", found.evidence["nickname"]
    assert_equal "https://www.xiaohongshu.com/user/profile/#{@hex}", found.profile_url
  end

  def test_not_found_and_server_error
    missing = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: '{"error":"user_not_found"}') }
    assert_equal "NOT_FOUND", result_from(@xhs, { type: "username", value: "nobody" }, http: missing).first.status
    http404 = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(@xhs, { type: "username", value: @hex }, http: http404).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 502, url: url) }
    assert_equal "ERROR", result_from(@xhs, { type: "username", value: @hex }, http: down).first.status
  end
end

class DouyinTest < Minitest::Test
  def setup
    @douyin = HongLing::Collectors::CnSocial::Douyin.new
  end

  def test_handle_uid_and_sec_uid_mapping
    plain = @douyin.normalize_reference("测试账号")
    assert_nil plain[:id]
    assert_equal "keyword", plain[:mode]
    assert_nil plain[:profile_url]
    assert plain[:search_url].start_with?("https://www.douyin.com/search/")
    assert plain[:search_url].end_with?("?type=user")

    sec = "MS4wLjABAAAA1234567890abcdef"
    assert_equal "https://www.douyin.com/user/#{sec}", @douyin.normalize_reference(sec)[:profile_url]
    assert_equal "https://www.douyin.com/user/#{sec}", @douyin.normalize_reference("sec_uid:#{sec}")[:profile_url]
    assert_equal "https://www.douyin.com/user/#{sec}", @douyin.normalize_reference("https://www.douyin.com/user/#{sec}?from=web")[:profile_url]
    assert_equal "user_id", @douyin.normalize_reference(sec)[:mode]
  end

  def test_js_vm_shell_is_gated_manual_and_structured_page_is_found
    shell = FakeHttp.new do |_m, url, _b|
      http_response(status: 200, url: url, body: "<html><head></head><body></body><script>glb._$jsvmprt=function(){}</script></html>")
    end
    gated = result_from(@douyin, { type: "username", value: "测试账号" }, http: shell).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "douyin_web_gate", gated.evidence["gate_reason"]
    assert gated.raw_meta["probe_performed"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "douyin_search"
    assert gated.dorks.any? { |dork| dork["url"].include?("site%3Adouyin.com") }

    sec = "MS4wLjABAAAA1234567890abcdef"
    jsonish = %({"user":{"unique_id":"tester","nickname":"测试","aweme_count":3},"sec_uid":"#{sec}"})
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: jsonish) }
    found = result_from(@douyin, { type: "username", value: sec }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "测试", found.evidence["nickname"]
    assert_equal "https://www.douyin.com/user/#{sec}", found.profile_url
  end

  def test_not_found_and_error
    missing = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "该用户不存在") }
    assert_equal "NOT_FOUND", result_from(@douyin, { type: "username", value: "nobody" }, http: missing).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 500, url: url) }
    assert_equal "ERROR", result_from(@douyin, { type: "username", value: "tester" }, http: down).first.status
  end
end

class BilibiliTest < Minitest::Test
  def setup
    @bili = HongLing::Collectors::CnSocial::Bilibili.new
  end

  def test_uid_normalisation
    assert_equal "2", @bili.normalize_reference("2")[:uid]
    assert_equal "2", @bili.normalize_reference("uid:2")[:uid]
    assert_equal "2", @bili.normalize_reference("https://space.bilibili.com/2")[:uid]
    assert_equal "uid", @bili.normalize_reference("2")[:mode]
    keyword = @bili.normalize_reference("碧诗")
    assert_nil keyword[:uid]
    assert_equal "keyword", keyword[:mode]
  end

  def test_card_api_found_not_found_gated_and_error
    card = JSON.generate(code: 0, data: { card: { mid: "2", name: "碧诗", fans: 100, attention: 5, sign: "签名", level_info: { current_level: 6 } }, archive_count: 7 })
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: card) }
    found = result_from(@bili, { type: "username", value: "2" }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://space.bilibili.com/2", found.profile_url
    assert_equal "碧诗", found.evidence["name"]
    assert_equal 100, found.evidence["fans"]
    assert_equal 0.95, found.confidence

    missing_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":-404,"message":"啥都木有"}') }
    assert_equal "NOT_FOUND", result_from(@bili, { type: "username", value: "999999999" }, http: missing_http).first.status

    risk_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":-412,"message":"请求被拦截"}') }
    gated = result_from(@bili, { type: "username", value: "999999999" }, http: risk_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "bilibili_risk_control", gated.evidence["gate_reason"]

    http412 = FakeHttp.new { |_m, url, _b| http_response(status: 412, url: url, body: "<title>出错啦! - bilibili.com</title>") }
    assert_equal "GATED_MANUAL", result_from(@bili, { type: "username", value: "2" }, http: http412).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(@bili, { type: "username", value: "2" }, http: down).first.status
  end

  def test_keyword_search_exact_match_and_gated_risk_control
    body = JSON.generate(code: 0, data: { result: [
      { mid: 10, uname: '<em class="keyword">blue</em>fan', fans: 1 },
      { mid: 20, uname: '<em class="keyword">Blue</em>', fans: 50, videos: 3, usign: "hi", level: 4 }
    ] })
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: body) }
    found = result_from(@bili, { type: "username", value: "blue" }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://space.bilibili.com/20", found.profile_url
    assert_equal "Blue", found.evidence["name"]
    assert_equal "keyword", found.raw_meta["username_mode"]

    none_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":0,"data":{"result":[{"mid":1,"uname":"someone-else"}]}}') }
    none = result_from(@bili, { type: "username", value: "blue" }, http: none_http).first
    assert_equal "NOT_FOUND", none.status
    assert_equal 1, none.evidence["search_results"]

    gated_http = FakeHttp.new { |_m, url, _b| http_response(status: 412, url: url, body: "<html>captcha</html>") }
    gated = result_from(@bili, { type: "username", value: "blue" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "bilibili_risk_control", gated.evidence["gate_reason"]

    json_risk = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: '{"code":-412,"message":"risk"}') }
    assert_equal "GATED_MANUAL", result_from(@bili, { type: "username", value: "blue" }, http: json_risk).first.status
  end
end

class ZhihuTiebaTest < Minitest::Test
  def test_zhihu_login_wall_not_found_found_and_error
    zhihu = HongLing::Collectors::CnSocial::Zhihu.new
    ref = zhihu.normalize_reference("https://www.zhihu.com/people/zhang-jia-wei")
    assert_equal "zhang-jia-wei", ref[:token]
    assert_equal "https://www.zhihu.com/people/zhang-jia-wei", ref[:profile_url]

    wall = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, headers: { "content-type" => "application/json" }, body: '{"error":{"need_login":true,"message":"请您登录"}}') }
    gated = result_from(zhihu, { type: "username", value: "zhang-jia-wei" }, http: wall).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "zhihu_login_or_security_wall", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "zhihu_search"

    body200wall = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><body>安全验证 need_login</body></html>") }
    assert_equal "GATED_MANUAL", result_from(zhihu, { type: "username", value: "zhang-jia-wei" }, http: body200wall).first.status

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(zhihu, { type: "username", value: "nobody" }, http: missing).first.status

    profile = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: '<html><head><title>张三 - 知乎</title></head><body><script id="js-initialData"></script></body></html>') }
    found = result_from(zhihu, { type: "username", value: "zhang-jia-wei" }, http: profile).first
    assert_equal "FOUND", found.status
    assert_equal "张三 - 知乎", found.evidence["page_title"]

    down = FakeHttp.new { |_m, url, _b| http_response(status: 502, url: url) }
    assert_equal "ERROR", result_from(zhihu, { type: "username", value: "zhang-jia-wei" }, http: down).first.status
  end

  def test_tieba_captcha_found_not_found_and_error
    tieba = HongLing::Collectors::CnSocial::Tieba.new
    ref = tieba.normalize_reference("测试用户")
    assert_equal "https://tieba.baidu.com/home/main?un=%E6%B5%8B%E8%AF%95%E7%94%A8%E6%88%B7", ref[:profile_url]

    captcha = FakeHttp.new { |_m, url, _b| http_response(status: 403, url: url, body: "<title>百度安全验证</title>") }
    gated = result_from(tieba, { type: "username", value: "测试用户" }, http: captcha).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "baidu_captcha_wall", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "tieba_search"

    profile = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, final_url: "https://tieba.baidu.com/home/main?id=tb.1.abc&un=x", body: "<title>测试用户的贴吧</title>") }
    found = result_from(tieba, { type: "username", value: "测试用户" }, http: profile).first
    assert_equal "FOUND", found.status
    assert_equal "tb.1.abc", found.evidence["resolved_user_id"]

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "抱歉，您访问的用户不存在") }
    assert_equal "NOT_FOUND", result_from(tieba, { type: "username", value: "nobody" }, http: missing).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 500, url: url) }
    assert_equal "ERROR", result_from(tieba, { type: "username", value: "测试用户" }, http: down).first.status
  end
end

class JuejinCsdnGiteeTest < Minitest::Test
  def test_juejin_nickname_is_gated_without_probe_and_id_probe_states
    juejin = HongLing::Collectors::CnSocial::Juejin.new
    http = FakeHttp.new { |_m, _url, _b| raise "nickname must not trigger a probe" }
    gated = result_from(juejin, { type: "username", value: "测试昵称" }, http: http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "juejin_search_requires_manual_verification", gated.evidence["gate_reason"]
    refute gated.raw_meta["probe_performed"]
    assert_empty http.requests
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "juejin_search"

    id = "5f1a2b3c4d5e6f7a8b9c0d1e"
    body = %(<html><head><title>掘金用户</title></head><body><script>window.__NUXT__={"user_id":"#{id}","user_name":"掘友"}</script></body></html>)
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: body) }
    found = result_from(juejin, { type: "username", value: id }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://juejin.cn/user/#{id}", found.profile_url
    assert_equal "掘金用户", found.evidence["page_title"]

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(juejin, { type: "username", value: id }, http: missing).first.status
    shell = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><div id=app></div></html>") }
    assert_equal "GATED_MANUAL", result_from(juejin, { type: "username", value: id }, http: shell).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(juejin, { type: "username", value: id }, http: down).first.status
  end

  def test_csdn_antibot_found_not_found_and_error
    csdn = HongLing::Collectors::CnSocial::Csdn.new
    challenge = FakeHttp.new { |_m, url, _b| http_response(status: 521, url: url, body: '<script>window.onload=setTimeout("lu(178)", 200);</script>') }
    gated = result_from(csdn, { type: "username", value: "weixin_39809119" }, http: challenge).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "csdn_antibot_challenge", gated.evidence["gate_reason"]
    assert_includes gated.dorks.map { |dork| dork["engine"] }, "csdn_search"

    profile = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html><head><title>weixin_39809119的博客_CSDN博客</title></head><body>原创 12 粉丝 34</body></html>") }
    found = result_from(csdn, { type: "username", value: "weixin_39809119" }, http: profile).first
    assert_equal "FOUND", found.status
    assert_includes found.evidence["page_title"], "CSDN"

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(csdn, { type: "username", value: "nobody" }, http: missing).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 500, url: url) }
    assert_equal "ERROR", result_from(csdn, { type: "username", value: "weixin_39809119" }, http: down).first.status
  end

  def test_gitee_api_found_not_found_rate_limit_invalid_json_and_error
    gitee = HongLing::Collectors::CnSocial::Gitee.new
    body = JSON.generate(login: "wizzer", name: "Wizzer", html_url: "https://gitee.com/wizzer", public_repos: 12, followers: 100, bio: "hello")
    found_http = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, headers: { "content-type" => "application/json" }, body: body) }
    found = result_from(gitee, { type: "username", value: "wizzer" }, http: found_http).first
    assert_equal "FOUND", found.status
    assert_equal "https://gitee.com/wizzer", found.profile_url
    assert_equal "Wizzer", found.evidence["name"]
    assert_equal 12, found.evidence["public_repos"]
    assert_equal "https://gitee.com/api/v5/users/wizzer", found.url

    missing = FakeHttp.new { |_m, url, _b| http_response(status: 404, url: url) }
    assert_equal "NOT_FOUND", result_from(gitee, { type: "username", value: "nobody" }, http: missing).first.status
    limited = FakeHttp.new { |_m, url, _b| http_response(status: 429, url: url) }
    gated = result_from(gitee, { type: "username", value: "wizzer" }, http: limited).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "gitee_api_rate_limited", gated.evidence["gate_reason"]
    bad = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>nope</html>") }
    assert_equal "ERROR", result_from(gitee, { type: "username", value: "wizzer" }, http: bad).first.status
    down = FakeHttp.new { |_m, url, _b| http_response(status: 503, url: url) }
    assert_equal "ERROR", result_from(gitee, { type: "username", value: "wizzer" }, http: down).first.status
  end

  def test_platform_wrapper_converts_http_and_scope_errors
    gitee = HongLing::Collectors::CnSocial::Gitee.new
    http = FakeHttp.new { |_m, _url, _b| raise HongLing::HttpError.new("timeout", url: "https://gitee.com", attempts: 3) }
    result = result_from(gitee, { type: "username", value: "wizzer" }, http: http).first
    assert_equal "ERROR", result.status
    assert_equal "timeout", result.evidence["error"]
    assert result.raw_meta["probe_performed"]

    blocked = FakeHttp.new { |_m, _url, _b| raise HongLing::ScopeError.new(code: :request_host_blocked, value: "gitee.com") }
    result = result_from(gitee, { type: "username", value: "wizzer" }, http: blocked).first
    assert_equal "ERROR", result.status
    assert_equal "request_host_blocked", result.evidence["scope_code"]
  end
end
