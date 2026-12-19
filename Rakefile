# frozen_string_literal: true

require "bundler/gem_tasks"
require "minitest/test_task"

Minitest::TestTask.create

desc "运行离线 CLI 冒烟检查（帮助、版本、站点清单统计）"
task :smoke do
  ruby "-Ilib", "exe/hongling", "--lang", "en", "--version"
  ruby "-Ilib", "exe/hongling", "--lang", "en", "sites"
end

task default: :test
