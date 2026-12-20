# frozen_string_literal: true

require "json"

module HongLing
  module MCP
    # 协议层错误：携带 JSON-RPC error code 与可选 data，由 Server#handle_message 转成错误响应。
    class JsonRpcError < StandardError
      attr_reader :code, :data

      def initialize(code, message, data = nil)
        @code = code
        @data = data
        super(message)
      end
    end

    # 零依赖的 stdio Model Context Protocol 服务器。
    #
    # 实现 MCP 2025-06-18 的核心能力（并兼容 2025-03-26 / 2024-11-05 的协议版本协商）：
    # * initialize / notifications/initialized / ping / logging/setLevel；
    # * tools/list、tools/call（结构化工具结果 + 文本 JSON，便于任意 LLM 客户端读取）；
    # * resources/list、resources/templates/list、resources/read；
    # * prompts/list、prompts/get。
    #
    # 传输使用标准的按行分隔 JSON-RPC 2.0（stdio）：stdin 每行一条消息，stdout 每行一条响应，
    # 所有日志只写 stderr，绝不污染协议输出。工具执行错误以 isError=true 的工具结果返回；
    # 未注册工具返回 -32602，未知方法返回 -32601，未知资源返回 -32002，解析失败返回 -32700。
    class Server
      PROTOCOL_VERSIONS = %w[2025-06-18 2025-03-26 2024-11-05].freeze
      DEFAULT_PROTOCOL = "2025-06-18"

      attr_reader :env

      def initialize(stdin: $stdin, stdout: $stdout, stderr: $stderr, env: ENV, lang: nil)
        @stdin = stdin
        @stdout = stdout
        @stderr = stderr
        @env = env
        @lang_override = lang.nil? ? nil : I18n.normalize(lang)
        @tools = Tools.new(env: env, lang: lang)
        @resources = Resources.new(env: env, tools: @tools, lang: lang)
        @prompts = Prompts.new(env: env)
      end

      def run
        @stdin.each_line do |line|
          text = line.to_s.strip
          next if text.empty?

          handle_line(text)
        end
        0
      rescue Interrupt, Errno::EPIPE
        0
      end

      # 处理一行 JSON 文本并写回响应（通知不写回）。批量数组按 JSON-RPC 2.0 逐条处理。
      def handle_line(line)
        message = JSON.parse(line)
        if message.is_a?(Array)
          responses = message.filter_map { |item| handle_message(item) }
          write_message(responses) unless responses.empty?
        else
          response = handle_message(message)
          write_message(response) if response
        end
      rescue JSON::ParserError => e
        write_message(error_response(nil, -32700, "Parse error: #{e.message}"))
      rescue Errno::EPIPE
        nil
      end

      # 处理单条 JSON-RPC 消息；请求返回响应哈希，通知返回 nil。
      def handle_message(message)
        unless message.is_a?(Hash) && message["jsonrpc"] == "2.0" && message["method"].is_a?(String)
          return error_response(nil, -32600, "Invalid Request")
        end

        id = message["id"]
        notification = !message.key?("id")
        params = message["params"]
        params = {} if params.nil?
        result = dispatch(message["method"], params)
        return nil if notification

        { "jsonrpc" => "2.0", "id" => id, "result" => result }
      rescue JsonRpcError => e
        return nil if notification

        error_response(id, e.code, e.message, e.data)
      rescue StandardError => e
        debug_log("#{e.class}: #{e.message}\n#{Array(e.backtrace).first(5).join("\n")}")
        return nil if notification

        error_response(id, -32603, "Internal error: #{e.message}")
      end

      private

      def dispatch(method, params)
        raise JsonRpcError.new(-32602, "Invalid params: params must be an object") unless params.is_a?(Hash)

        case method
        when "initialize" then initialize_result(params)
        when "notifications/initialized", "notifications/cancelled", "notifications/roots/list_changed" then {}
        when "ping" then {}
        when "logging/setLevel" then {}
        when "tools/list" then { "tools" => @tools.definitions }
        when "tools/call" then call_tool(params)
        when "resources/list" then { "resources" => @resources.list }
        when "resources/templates/list" then { "resourceTemplates" => @resources.templates }
        when "resources/read" then read_resource(params)
        when "prompts/list" then { "prompts" => @prompts.list }
        when "prompts/get" then get_prompt(params)
        else
          raise JsonRpcError.new(-32601, "Method not found: #{method}")
        end
      end

      def initialize_result(params)
        requested = params["protocolVersion"].to_s
        protocol = PROTOCOL_VERSIONS.include?(requested) ? requested : DEFAULT_PROTOCOL
        lang = current_lang
        {
          "protocolVersion" => protocol,
          "capabilities" => {
            "tools" => { "listChanged" => false },
            "resources" => { "subscribe" => false, "listChanged" => false },
            "prompts" => { "listChanged" => false },
            "logging" => {}
          },
          "serverInfo" => {
            "name" => "hongling",
            "title" => "HongLing (红绫)",
            "version" => HongLing::VERSION
          },
          "instructions" => instructions(lang)
        }
      end

      def call_tool(params)
        name = params["name"]
        raise JsonRpcError.new(-32602, "Invalid params: tool name is required") unless name.is_a?(String) && !name.empty?

        arguments = params.key?("arguments") ? params["arguments"] : {}
        raise JsonRpcError.new(-32602, "Invalid params: arguments must be an object") unless arguments.nil? || arguments.is_a?(Hash)

        begin
          data = @tools.call(name, arguments || {})
          tool_result(data, is_error: false)
        rescue UnknownToolError => e
          raise JsonRpcError.new(-32602, e.message)
        rescue ToolError, ArgumentError => e
          tool_result({ "ok" => false, "error" => e.message }, is_error: true)
        end
      end

      def read_resource(params)
        uri = params["uri"]
        raise JsonRpcError.new(-32602, "Invalid params: uri is required") unless uri.is_a?(String) && !uri.empty?

        @resources.read(uri)
      rescue UnknownResourceError => e
        raise JsonRpcError.new(-32002, e.message, { "uri" => uri })
      end

      def get_prompt(params)
        name = params["name"]
        raise JsonRpcError.new(-32602, "Invalid params: prompt name is required") unless name.is_a?(String) && !name.empty?

        arguments = params.key?("arguments") ? params["arguments"] : {}
        raise JsonRpcError.new(-32602, "Invalid params: arguments must be an object") unless arguments.nil? || arguments.is_a?(Hash)

        begin
          @prompts.get(name, arguments || {})
        rescue ArgumentError => e
          raise JsonRpcError.new(-32602, e.message)
        end
      end

      # 工具结果同时提供 text（漂亮打印 JSON，兼容只读文本的客户端）与 structuredContent（结构化对象）。
      def tool_result(data, is_error:)
        payload = {
          "content" => [{ "type" => "text", "text" => JSON.pretty_generate(data) }],
          "structuredContent" => data,
          "isError" => is_error == true
        }
        payload
      end

      def error_response(id, code, message, data = nil)
        error = { "code" => code, "message" => message }
        error["data"] = data unless data.nil?
        { "jsonrpc" => "2.0", "id" => id, "error" => error }
      end

      def write_message(object)
        @stdout.print("#{JSON.generate(object)}\n")
        @stdout.flush if @stdout.respond_to?(:flush)
      rescue Errno::EPIPE
        nil
      end

      def current_lang
        return @lang_override if @lang_override

        config = Config.new(env: @env)
        config.language || I18n.from_env(@env)
      rescue ConfigError
        I18n.from_env(@env)
      end

      def instructions(lang)
        if lang.to_s == "zh"
          <<~TEXT
            红绫（HongLing）是严格被动的 OSINT 调查流水线。优先用 hongling_scan 做小范围扫描（sites/categories 过滤），用 hongling_history 读取更多结果与差异，用 hongling_graph 查看实体关联，用 hongling_catalog 推荐 OSINT Framework 下一步工具。
            规则：GATED_MANUAL 只表示登录墙、验证码/反爬门禁或仅生成链接（不是已确认账号），必须把 manual links/dorks 交给用户人工核验；不得建议登录自动化、绕过验证码、使用凭据或抓取微信私域账号；只调查合法授权的目标。
          TEXT
        else
          <<~TEXT
            HongLing (红绫) is a strictly passive OSINT investigation pipeline. Start with focused hongling_scan calls (filter with sites/categories), use hongling_history for more findings and run-to-run diffs, hongling_graph for entity correlations, and hongling_catalog for OSINT Framework next pivots.
            Rules: GATED_MANUAL means a login wall, CAPTCHA/anti-bot gate or link-only platform and is NOT a confirmed finding; give the user the manual links/dorks for browser verification. Never suggest login automation, CAPTCHA bypass, credential use or private WeChat scraping. Only investigate lawful, authorised targets.
          TEXT
        end
      end

      def debug_log(message)
        return unless @env["HONGLING_MCP_DEBUG"].to_s == "1"

        @stderr.puts("[hongling-mcp] #{message}")
      rescue StandardError
        nil
      end
    end
  end
end
