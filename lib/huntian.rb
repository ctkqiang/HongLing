# frozen_string_literal: true

require_relative "huntian/version"
require_relative "huntian/errors"
require_relative "huntian/services/canonicalizer"
require_relative "huntian/models/seed"
require_relative "huntian/config"
require_relative "huntian/i18n"
require_relative "huntian/models/result"
require_relative "huntian/models/run"
require_relative "huntian/models/graph"
require_relative "huntian/services/scope_guard"
require_relative "huntian/services/rate_limiter"
require_relative "huntian/services/proxy"
require_relative "huntian/services/http_client"
require_relative "huntian/store/database"
require_relative "huntian/store/schema"
require_relative "huntian/store/run_repository"
require_relative "huntian/store/result_repository"
require_relative "huntian/store/graph_repository"
require_relative "huntian/store/cache_repository"
require_relative "huntian/store/workspace"
require_relative "huntian/services/gate_detector"
require_relative "huntian/collectors/base"
require_relative "huntian/collectors/dorks"
require_relative "huntian/collectors/declarative"
require_relative "huntian/collectors/registry"
require_relative "huntian/collectors/social/manifest"
require_relative "huntian/collectors/social/checker"

module HunTian
  # 便捷入口，CLI 与测试都可以直接调用；真正的命令分发在 Application::Main 中实现。
  def self.call(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr)
    Application::Main.new(argv, stdin: stdin, stdout: stdout, stderr: stderr).call
  end
end
