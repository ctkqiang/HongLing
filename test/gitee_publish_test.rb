# frozen_string_literal: true

require "test_helper"
require_relative "../packaging/gitee/publish_release"

class GiteePublishTest < Minitest::Test
  TARGETS = HongLingGitee::TARGETS

  def build_source(dir, version: "0.1.0")
    TARGETS.each do |target|
      File.binwrite(File.join(dir, "hongling-#{version}-#{target}"), "binary-#{target}\n")
    end
    File.binwrite(File.join(dir, "hongling-#{version}.gem"), "gem\n")
    File.binwrite(File.join(dir, "hongling_#{version}_all.deb"), "deb\n")
  end

  def publisher(source_dir, work_dir, **overrides)
    HongLingGitee::Publisher.new(
      repo: "ctkqiang/hongling",
      tag: "v0.1.0",
      source_dir: source_dir,
      work_dir: work_dir,
      github_repo: "ctkqiang/HongLing",
      api_base: "https://gitee.com/api/v5",
      token: "test-token",
      output: StringIO.new,
      **overrides
    )
  end

  def test_prepare_assets_compresses_binaries_and_writes_reproducible_checksums
    with_tmpdir do |dir|
      source = File.join(dir, "source")
      work = File.join(dir, "work")
      FileUtils.mkdir_p(source)
      build_source(source)

      first = publisher(source, work)
      assets = first.prepare_assets("0.1.0")
      names = assets.map { |asset| asset[:name] }
      assert_equal [
        "hongling-linux-x86_64.gz",
        "hongling-linux-arm64.gz",
        "hongling-macos-x86_64.gz",
        "hongling-macos-arm64.gz",
        "hongling-windows-x86_64.exe.gz",
        "hongling.gem",
        "hongling.deb",
        "SHA256SUMS"
      ], names
      assets.each { |asset| assert_operator asset[:size], :<=, HongLingGitee::MAX_ATTACHMENT_BYTES }
      sums = File.read(File.join(work, "SHA256SUMS"))
      assert_includes sums, "  hongling-linux-x86_64.gz\n"
      assert_includes sums, "  hongling.deb\n"
      refute_includes sums, "hongling-0.1.0-linux-x86_64\n"

      first_hashes = assets.to_h { |asset| [asset[:name], asset[:sha256]] }
      second = publisher(source, File.join(dir, "work2"))
      second_hashes = second.prepare_assets("0.1.0").to_h { |asset| [asset[:name], asset[:sha256]] }
      assert_equal first_hashes, second_hashes
      Zlib::GzipReader.open(File.join(work, "hongling-linux-x86_64.gz")) do |reader|
        assert_equal "binary-linux-x86_64\n", reader.read
      end
    end
  end

  def test_upload_config_sends_access_token_as_multipart_form_field
    config = publisher("src", "work").send(:upload_config, "secret-token")
    assert_includes config, 'header = "Authorization: Bearer secret-token"'
    assert_includes config, 'form-string = "access_token=secret-token"'
  end

  def test_prepare_assets_rejects_missing_asset_and_invalid_tag
    with_tmpdir do |dir|
      source = File.join(dir, "source")
      FileUtils.mkdir_p(source)
      assert_raises(HongLingGitee::PublishError) { publisher(source, File.join(dir, "work")).prepare_assets("0.1.0") }

      assert_raises(HongLingGitee::PublishError) { publisher(source, File.join(dir, "work"), tag: "latest").version_from_tag }
      assert_raises(HongLingGitee::PublishError) { publisher(source, File.join(dir, "work"), tag: "v9.9.9").verify_repo_version!("9.9.9") }
      assert_equal "0.1.0", publisher(source, File.join(dir, "work")).version_from_tag
    end
  end

  def test_create_payload_includes_target_commitish_required_by_gitee_api
    payload = publisher("src", "work").create_payload("notes")
    assert_equal "v0.1.0", payload[:tag_name]
    assert_equal "HongLing v0.1.0", payload[:name]
    assert_equal "notes", payload[:body]
    assert_equal false, payload[:prerelease]
    assert_equal "main", payload[:target_commitish]

    custom = publisher("src", "work", target_commitish: "release").create_payload("notes")
    assert_equal "release", custom[:target_commitish]
    refute_includes publisher("src", "work").update_payload("notes").keys, :target_commitish
  end

  def test_release_notes_include_github_link_and_gitee_compression_guidance
    with_tmpdir do |dir|
      body_file = File.join(dir, "notes.md")
      File.write(body_file, "Release notes")
      notes = publisher(dir, File.join(dir, "work"), body_file: body_file).release_notes("0.1.0")
      assert_includes notes, "Release notes"
      assert_includes notes, "https://github.com/ctkqiang/HongLing/releases/tag/v0.1.0"
      assert_includes notes, "gzip -d"
      assert_includes notes, "SHA256SUMS"
      assert_includes notes, "hongling.gem"
    end
  end
end
