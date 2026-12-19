# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "huntian"
require "json"
require "minitest/autorun"
require "stringio"
require "tmpdir"
require "fileutils"

module HunTianTestHelpers
  # 每个测试拥有独立的配置目录和数据目录，避免读写真实用户主目录。
  def with_tmpdir(prefix = "huntian-test")
    Dir.mktmpdir(prefix) do |dir|
      yield dir
    end
  end

  def build_config(dir, data: {}, env: {})
    path = File.join(dir, "config.yaml")
    HunTian::Config.new(path: path, data: data, env: env)
  end

  def with_workspace(config)
    workspace = HunTian::Store::Workspace.new(config).open
    yield workspace
  ensure
    workspace&.close
  end

  def capture_cli(argv, stdin: +"", env: {})
    stdout = StringIO.new
    stderr = StringIO.new
    input = StringIO.new(stdin)
    status = HunTian::Application::Main.new(argv, stdin: input, stdout: stdout, stderr: stderr, env: env).call
    [status, stdout.string, stderr.string]
  end
end

class Minitest::Test
  include HunTianTestHelpers
end
