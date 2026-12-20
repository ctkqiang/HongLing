# frozen_string_literal: true

require "test_helper"

class CanonicalizerTest < Minitest::Test
  def test_domain_accepts_urls_paths_and_wildcards
    assert_equal "example.com", HongLing::Services::Canonicalizer.domain(" HTTPS://Example.COM/path?q=1 ")
    assert_equal "example.com", HongLing::Services::Canonicalizer.domain("*.Example.com.")
    assert_nil HongLing::Services::Canonicalizer.domain("not a domain")
    assert_nil HongLing::Services::Canonicalizer.domain("localhost")
  end

  def test_root_domain_handles_multi_level_suffixes
    canon = HongLing::Services::Canonicalizer
    assert_equal "example.co.uk", canon.root_domain("www.example.co.uk")
    assert_equal "example.com", canon.root_domain("api.example.com")
    assert_equal "example.com.cn", canon.root_domain("news.example.com.cn")
  end

  def test_domain_matching_includes_subdomains_but_not_suffix_lookalikes
    canon = HongLing::Services::Canonicalizer
    assert canon.domain_matches?("api.example.com", "example.com")
    refute canon.domain_matches?("notexample.com", "example.com")
  end

  def test_username_strips_at_and_rejects_paths
    canon = HongLing::Services::Canonicalizer
    assert_equal "blue", canon.username(" @blue ")
    assert_equal "张三", canon.username("张三")
    assert_nil canon.username("blue/../evil")
    assert_nil canon.username("blue?x=1")
    assert_nil canon.username("")
  end

  def test_email_and_asn_normalisation
    canon = HongLing::Services::Canonicalizer
    assert_equal "analyst@example.com", canon.email("Analyst@Example.com")
    assert_nil canon.email("not-an-email")
    assert_equal "AS15169", canon.asn("15169")
    assert_equal "AS15169", canon.asn("as 15169")
    assert_nil canon.asn("AS0")
  end

  def test_public_ip_filter
    canon = HongLing::Services::Canonicalizer
    assert canon.public_ip?("8.8.8.8")
    refute canon.public_ip?("127.0.0.1")
    refute canon.public_ip?("10.0.0.1")
    refute canon.public_ip?("192.168.1.2")
    refute canon.public_ip?("100.64.0.1")
    refute canon.public_ip?("203.0.113.10")
    refute canon.public_ip?("not-an-ip")
  end

  def test_free_mail_and_profile_url_normalisation
    canon = HongLing::Services::Canonicalizer
    assert canon.free_mail_domain?("gmail.com")
    refute canon.free_mail_domain?("example.com")
    assert_equal "https://github.com/blue", canon.normalize_profile_url("HTTPS://GitHub.com/blue/?utm_source=x#top")
  end
end

class SeedTest < Minitest::Test
  def test_seed_derives_domain_from_corporate_email
    seed = HongLing::Models::Seed.new(email: "Analyst@Example.com")
    assert_equal "example.com", seed.domain
    assert seed.domain_derived?
    refute seed.free_mail_domain?
    assert_equal "analyst@example.com", seed.email
  end

  def test_seed_marks_free_mail_domain_and_keeps_explicit_domain
    derived = HongLing::Models::Seed.new(email: "someone@gmail.com")
    assert derived.free_mail_domain?
    explicit = HongLing::Models::Seed.new(email: "someone@gmail.com", domain: "example.com")
    assert_equal "example.com", explicit.domain
    refute explicit.domain_derived?
  end

  def test_seed_rejects_invalid_values_with_field_context
    error = assert_raises(HongLing::InvalidSeedError) { HongLing::Models::Seed.new(domain: "not a domain") }
    assert_equal :domain, error.field
    assert_equal "not a domain", error.value
  end

  def test_identity_key_ignores_username_case_and_org_case
    first = HongLing::Models::Seed.new(username: "Blue", domain: "Example.com", org: "Acme Corp")
    second = HongLing::Models::Seed.new(username: "blue", domain: "example.com", org: "acme corp")
    assert_equal first.identity_key, second.identity_key
  end

  def test_empty_seed
    assert HongLing::Models::Seed.new.empty?
    refute HongLing::Models::Seed.new(username: "blue").empty?
  end
end

class ConfigTest < Minitest::Test
  def test_defaults_and_language_persistence
    with_tmpdir do |dir|
      config = build_config(dir)
      assert_nil config.language
      assert_equal File.join(dir, "data"), config.data_dir
      assert_equal "zh", config.set_language!("中文")
      reloaded = HongLing::Config.new(path: config.path)
      assert_equal "zh", reloaded.language
      assert_equal "en", reloaded.set_language!("en")
    end
  end

  def test_env_override_and_deep_merge
    with_tmpdir do |dir|
      config = build_config(dir, data: { "network" => { "concurrency" => 4 } }, env: { "HONGLING_DATA_DIR" => File.join(dir, "custom") })
      assert_equal 4, config.network["concurrency"]
      assert_equal 10, config.network["timeout"]
      assert_equal File.join(dir, "data"), config.data_dir
      overridden = config.with({ "network" => { "concurrency" => 2 } })
      assert_equal 2, overridden.network["concurrency"]
      assert_equal 4, config.network["concurrency"]
    end
  end

  def test_setting_coercion_and_unknown_keys
    with_tmpdir do |dir|
      config = build_config(dir)
      assert_equal 8, config.set!("network.concurrency", "8")
      assert_equal 0.5, config.set!("network.per_host_rps", "0.5")
      assert_equal false, config.set!("scan.cn_social", "false")
      assert_equal ["a.com", "b.com"], config.set!("scope.allow_domains", "a.com, b.com")
      assert_equal "matrix", config.set!("ui.theme", "matrix")
      assert_raises(HongLing::ConfigError) { config.set!("ui.theme", "neon") }
      assert_raises(HongLing::ConfigError) { config.set!("network.concurrency", "abc") }
      assert_raises(HongLing::ConfigError) { config.set!("nope.key", "x") }
    end
  end

  def test_invalid_yaml_raises_config_error
    with_tmpdir do |dir|
      path = File.join(dir, "config.yaml")
      File.write(path, "language: [unterminated")
      assert_raises(HongLing::ConfigError) { HongLing::Config.new(path: path) }
    end
  end
end

class I18nTest < Minitest::Test
  def test_locale_key_parity
    en = HongLing::Locales::EN.keys.sort
    zh = HongLing::Locales::ZH.keys.sort
    assert_equal en, zh, "zh and en locale files must expose the same keys"
  end

  def test_interpolation_and_fallback
    assert_equal "未知命令：foo", HongLing::I18n.t("zh", "error.unknown_command", command: "foo")
    assert_equal "Unknown command: foo", HongLing::I18n.t("en", "error.unknown_command", command: "foo")
    assert_equal "Unknown command: foo", HongLing::I18n.t("fr", "error.unknown_command", command: "foo")
    assert_equal "missing.key", HongLing::I18n.t("en", "missing.key")
  end

  def test_env_language_detection
    assert_equal "zh", HongLing::I18n.from_env("LANG" => "zh_CN.UTF-8")
    assert_equal "en", HongLing::I18n.from_env("LANG" => "en_US.UTF-8")
    assert_equal "zh", HongLing::I18n.from_env("LANG" => "en_US.UTF-8", "HONGLING_LANG" => "中文")
  end
end
