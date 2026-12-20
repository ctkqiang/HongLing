# frozen_string_literal: true

require "optparse"

module HongLing
  module Commands
    # `hongling mcp`：在标准输入输出上运行 Model Context Protocol 服务器，
    # 让 Claude Desktop、Cursor、VS Code 等 LLM 客户端直接调用红绫的全部调查能力。
    # 注意：stdout 只输出 JSON-RPC 消息，任何人类可读帮助都必须走 `--help`。
    class Mcp < Base
      def run(argv)
        parser = OptionParser.new do |o|
          o.banner = "hongling mcp"
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        server = MCP::Server.new(
          stdin: stdin, stdout: stdout, stderr: stderr, env: options[:env] || ENV, lang: @lang
        )
        server.run
      end
    end
  end
end
