#!/usr/bin/env ruby
# frozen_string_literal: true

# 红绫 MCP stdio 服务器独立入口，适用于未安装全局 gem、直接从源码目录运行的场景。
# 客户端配置示例：
#   command: ruby
#   args: ["/absolute/path/to/HongLing/mcp/server.rb"]
# 已安装 gem 时更推荐直接使用：command: hongling, args: ["mcp"]。

root = File.expand_path("..", __dir__)
gemfile = File.join(root, "Gemfile")
if File.file?(gemfile) && !defined?(Bundler)
  ENV["BUNDLE_GEMFILE"] ||= gemfile
  begin
    require "bundler/setup"
  rescue LoadError
    nil
  end
end
$LOAD_PATH.unshift(File.join(root, "lib"))
require "hongling"

exit HongLing::MCP::Server.new.run
