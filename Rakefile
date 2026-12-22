# frozen_string_literal: true

require "bundler/gem_tasks"
require "minitest/test_task"

Minitest::TestTask.create do |task|
  # 默认详细模式：逐条输出测试名称与耗时；QUIET=1 时恢复紧凑点号输出。
  task.extra_args << "-v" unless ENV["QUIET"] == "1"
end

desc "运行离线 CLI 冒烟检查（帮助、版本、站点清单统计）"
task :smoke do
  ruby "-Ilib", "exe/hongling", "--lang", "en", "--version"
  ruby "-Ilib", "exe/hongling", "--lang", "en", "sites"
end

task default: :test
