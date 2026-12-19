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
require_relative "huntian/collectors/cn_social/platform"
require_relative "huntian/collectors/cn_social/weibo"
require_relative "huntian/collectors/cn_social/wechat"
require_relative "huntian/collectors/cn_social/xiaohongshu"
require_relative "huntian/collectors/cn_social/douyin"
require_relative "huntian/collectors/cn_social/bilibili"
require_relative "huntian/collectors/cn_social/zhihu"
require_relative "huntian/collectors/cn_social/tieba"
require_relative "huntian/collectors/cn_social/juejin"
require_relative "huntian/collectors/cn_social/csdn"
require_relative "huntian/collectors/cn_social/gitee"
require_relative "huntian/collectors/cn_social/registry"

module HunTian
  # 便捷入口，CLI 与测试都可以直接调用；真正的命令分发在 Application::Main 中实现。
  def self.call(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr)
    Application::Main.new(argv, stdin: stdin, stdout: stdout, stderr: stderr).call
  end
end
