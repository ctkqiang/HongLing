# frozen_string_literal: true

require_relative "huntian/version"
require_relative "huntian/errors"
require_relative "huntian/services/canonicalizer"
require_relative "huntian/models/seed"
require_relative "huntian/config"
require_relative "huntian/i18n"

module HunTian
  # 便捷入口，CLI 与测试都可以直接调用；真正的命令分发在 Application::Main 中实现。
  def self.call(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr)
    Application::Main.new(argv, stdin: stdin, stdout: stdout, stderr: stderr).call
  end
end
