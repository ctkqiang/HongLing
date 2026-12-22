# frozen_string_literal: true

require "json"
require "stringio"

module HongLing
  module MCP
    # 工具执行期间可预期的业务错误。Server 会把它转换成 isError=true 的工具结果，而不是 JSON-RPC 协议错误。
    class ToolError < StandardError; end

    # 调用了未注册的工具名，属于 JSON-RPC 协议层的 Invalid params。
    class UnknownToolError < StandardError; end

    # 把红绫的全部调查能力包装成 MCP 工具，供 LLM 助手按结构调用。
    # 所有工具共享与 CLI/TUI 相同的配置、范围守卫、流水线与 SQLite 工作区，
    # 不会额外打开登录会话、绕过验证码或抓取私有账号。
    class Tools
      MAX_FINDINGS_DEFAULT = 40
      MAX_FINDINGS_LIMIT = 200

      CATEGORY_ENUM = Collectors::CATEGORIES

      DEFINITIONS = [
        {
          "name" => "hongling_scan",
          "title" => "HongLing passive OSINT scan",
          "description" => "Run a strictly passive HongLing (红绫) OSINT investigation for username, domain, email, phone, IC, company/organisation or ASN seeds. " \
                           "Combines OSINT Framework categories (domain/DNS, IP/ASN, archives, public code, email metadata, phone metadata, malaysia public-record checks, company & public employee leads), the unified platforms.yaml manifest (483 global platform rules including manual-gated Facebook, plus 19 China platform handlers and any user-added platforms). " \
                           "Phone seeds are parsed offline into E.164, country, Chinese carrier/city and manual lookup links; IC seeds can run offline MyKad parsing and Malaysian public-record lookups; org/company seeds can run Malaysian company/SSM/BNM/E-Judgment checks and keyless public company checks (LinkedIn guest company page with public profile enrichment and same-company recommendations, GitHub public organisation members, Wikidata executives/directors and SPARQL employer statements, GLEIF LEI registry, official website team pages parsed from JSON-LD/microdata/embedded JSON/HTML cards, UK Companies House officers, keyless Google web/News RSS checks, keyless FOFA/Shodan-style external asset checks via HackerTarget/crt.sh/urlscan.io/Shodan InternetDB, plus manual employee search links). No API token is ever required. Confirmed social profiles may include recent_posts (latest 5 public posts with title, date, url and summary). " \
                           "Returns a compact summary, FOUND/GATED_MANUAL findings, errors, identity clusters, graph statistics and optional report paths. " \
                           "GATED_MANUAL means a login wall, anti-bot gate or link-only platform: never present it as a confirmed finding; give the user the manual links. " \
                           "This tool only queries public sources, DNS, CT logs and archives; it never logs in, solves CAPTCHAs, uses credentials or bypasses access controls.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "username" => { "type" => "string", "description" => "Username / handle seed (leading @ is stripped; {?} expands to _ - .)." },
              "domain" => { "type" => "string", "description" => "Domain seed, e.g. example.com." },
              "email" => { "type" => "string", "description" => "Email seed; a corporate domain is derived for domain/email stages (free-mail domains are not expanded)." },
              "phone" => { "type" => "string", "description" => "Phone seed in E.164 or local Chinese format (e.g. +8613800138000, 13800138000, 010-12345678); parsed offline into country, carrier/city and lookup links." },
              "ic" => { "type" => "string", "description" => "Malaysian MyKad / IC number (12 digits, hyphens allowed); used for offline MyKad metadata and Malaysian public-record checks." },
              "org" => { "type" => "string", "description" => "Organisation, company or person-name seed: LinkedIn public company page and sample employees, GitHub organisation public members, Wikidata company facts, GLEIF LEI records, official website team pages, Malaysian SSM/company/BNM/E-Judgment checks." },
              "company" => { "type" => "string", "description" => "Company name seed (alias of org; use with categories [\"company\"] to find company profiles and public employee leads)." },
              "asn" => { "type" => "string", "description" => "ASN seed, e.g. AS15169 or 15169." },
              "categories" => {
                "type" => "array", "items" => { "type" => "string", "enum" => CATEGORY_ENUM },
                "description" => "Subset of stages to run. Omit to run all nine categories. Smaller subsets finish faster."
              },
              "platform_handlers" => { "type" => "boolean", "description" => "Enable platform handlers (weibo, wechat, xiaohongshu, douyin, bilibili, zhihu, tieba, juejin, csdn, gitee, v2ex, cnblogs, douban, ximalaya, kuaishou, toutiao, baijiahao, segmentfault, oschina, plus custom platforms). Defaults to config." },
              "global_platforms" => { "type" => "boolean", "description" => "Enable global platform checks from platforms.yaml (hundreds of HTTP requests). Defaults to config." },
              "include_nsfw" => { "type" => "boolean", "description" => "Include manifest sites marked isNSFW (default false)." },
              "sites" => {
                "type" => "array", "items" => { "type" => "string" },
                "description" => "Only check global sites whose name or URL contains one of these substrings, e.g. [\"GitHub\",\"GitLab\"]. Strongly recommended for quick scans."
              },
              "offline" => { "type" => "boolean", "description" => "Cache-only mode: open no sockets and serve only from SQLite http_cache." },
              "refresh" => { "type" => "boolean", "description" => "Ignore fresh cache entries and refetch (updates cache)." },
              "allow_domains" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope allow-list domains for this scan." },
              "deny_domains" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope deny-list domains for this scan." },
              "allow_usernames" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope allow-list usernames/globs for this scan." },
              "deny_usernames" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope deny-list usernames/globs for this scan." },
              "allow_asns" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope allow-list ASNs for this scan." },
              "deny_asns" => { "type" => "array", "items" => { "type" => "string" }, "description" => "Extra scope deny-list ASNs for this scan." },
              "write_reports" => { "type" => "boolean", "description" => "Write JSON/CSV/Markdown report files to the workspace report directory (default false)." },
              "formats" => { "type" => "array", "items" => { "type" => "string", "enum" => %w[json csv md] }, "description" => "Report formats when write_reports is true (default [\"md\",\"json\"])." },
              "max_findings" => { "type" => "integer", "minimum" => 1, "maximum" => MAX_FINDINGS_LIMIT, "description" => "Maximum FOUND/GATED_MANUAL findings returned in this response (default 40)." },
              "offset" => { "type" => "integer", "minimum" => 0, "description" => "Offset into the actionable findings list (default 0)." },
              "include_not_found" => { "type" => "boolean", "description" => "Include NOT_FOUND negative checks in findings (default false)." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Passive OSINT scan", "readOnlyHint" => false, "destructiveHint" => false,
            "idempotentHint" => false, "openWorldHint" => true
          }
        },
        {
          "name" => "hongling_history",
          "title" => "HongLing run history and diff",
          "description" => "Read stored HongLing runs from SQLite. action=list lists recent runs; action=show (default run_id=latest) returns the stored run summary, findings, errors, correlations and graph statistics; action=diff compares a run with its previous run or an explicit base_run_id and explains new, upgraded (GATED_MANUAL to FOUND) and downgraded findings. Read-only.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "action" => { "type" => "string", "enum" => %w[list show diff], "description" => "Operation to perform (default list)." },
              "run_id" => { "type" => "string", "description" => "Run ID for show/diff; omit or use 'latest' for the most recent run." },
              "base_run_id" => { "type" => "string", "description" => "Optional explicit base run for diff." },
              "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 100, "description" => "Maximum runs for list (default 10)." },
              "max_findings" => { "type" => "integer", "minimum" => 1, "maximum" => MAX_FINDINGS_LIMIT, "description" => "Maximum findings returned by show (default 50)." },
              "offset" => { "type" => "integer", "minimum" => 0, "description" => "Offset into findings for show." },
              "include_not_found" => { "type" => "boolean", "description" => "Include NOT_FOUND negative checks in show findings." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Run history and diff", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_graph",
          "title" => "HongLing entity graph",
          "description" => "Inspect the stored entity-edge graph for a run. Nodes: Username, Profile, Domain, Subdomain, IP, ASN, Repo, Org, Phone. Edges: HAS_PROFILE, RESOLVES_TO, HOSTED_IN, MENTIONS, RELATED_TO. format=summary returns counts, identity clusters and high-confidence cross-links; format=json returns bounded node/edge lists; format=dot returns Graphviz DOT. Read-only.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "run_id" => { "type" => "string", "description" => "Run ID; omit or use 'latest' for the most recent run." },
              "format" => { "type" => "string", "enum" => %w[summary json dot], "description" => "Output format (default summary)." },
              "max_nodes" => { "type" => "integer", "minimum" => 1, "maximum" => 500, "description" => "Maximum nodes for format=json (default 100)." },
              "max_edges" => { "type" => "integer", "minimum" => 1, "maximum" => 500, "description" => "Maximum edges for format=json (default 150)." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Entity graph", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_sites",
          "title" => "HongLing social site manifest",
          "description" => "Inspect the platforms.yaml manifest: 483 global platform rules (482 public profile sites plus manual-gated Facebook) and the enabled China/custom platform handlers (the 19 built-ins: Weibo, WeChat, Xiaohongshu, Douyin, Bilibili, Zhihu, Tieba, Juejin, CSDN, Gitee, V2EX, CNBlogs, Douban, Ximalaya, Kuaishou, Toutiao, Baijiahao, SegmentFault, OSChina, plus user-added entries). Global entries include search_url and manual_gated when declared. Supports scope, substring search and limits. Read-only.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "scope" => { "type" => "string", "enum" => %w[all global cn], "description" => "Which part of the manifest to return (default all)." },
              "search" => { "type" => "string", "description" => "Case-insensitive substring filter on site names/URLs or China platform metadata." },
              "limit" => { "type" => "integer", "minimum" => 0, "maximum" => 500, "description" => "Maximum global sites to return (default 30; 0 = all matching up to 500)." },
              "include_nsfw" => { "type" => "boolean", "description" => "Include NSFW-marked global sites (default false)." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Social site manifest", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_catalog",
          "title" => "OSINT Framework catalog",
          "description" => "Browse the offline OSINT Framework snapshot bundled with HongLing (33 top-level categories, 1,167 tools). action=list lists categories; action=show returns tools in a category (query = category name); action=search finds tools by keyword across names, URLs, descriptions and paths. Read-only.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "action" => { "type" => "string", "enum" => %w[list show search], "description" => "Catalog operation (default list)." },
              "query" => { "type" => "string", "description" => "Category name for show or search term for search." },
              "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 100, "description" => "Maximum tools returned (default 20)." },
              "include_deprecated" => { "type" => "boolean", "description" => "Include tools marked deprecated (default false)." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "OSINT Framework catalog", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_collectors",
          "title" => "HongLing collectors",
          "description" => "List every registered HongLing collector: built-in OSINT Framework category collectors, enabled China/custom platform handlers from platforms.yaml, and declarative YAML/JSON collectors loaded from the user's collectors directory. Read-only.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "category" => { "type" => "string", "enum" => CATEGORY_ENUM, "description" => "Optional category filter." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Registered collectors", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_doctor",
          "title" => "HongLing offline diagnostics",
          "description" => "Run fully offline diagnostics on Ruby, config, language, data directory, SQLite integrity, response cache, social manifest, China handlers, OSINT Framework catalog, collector registry and proxy settings. Read-only; opens no sockets.",
          "inputSchema" => { "type" => "object", "properties" => {}, "additionalProperties" => false },
          "annotations" => {
            "title" => "Offline diagnostics", "readOnlyHint" => true, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        },
        {
          "name" => "hongling_config",
          "title" => "HongLing configuration",
          "description" => "Read or update HongLing configuration (config.yaml). action=get (all settings or one key), action=keys (settable keys), action=path (config path), action=set (validate and save a typed setting such as language, network.proxy, network.concurrency, scan.include_nsfw, scope.deny_domains). Only change settings when the user explicitly asks. Secrets are never read from or written to config; only environment variable names are stored. Read-only for get/keys/path; set writes config.yaml.",
          "inputSchema" => {
            "type" => "object",
            "properties" => {
              "action" => { "type" => "string", "enum" => %w[get set keys path], "description" => "Configuration operation (default get)." },
              "key" => { "type" => "string", "description" => "Config key for get/set, e.g. language or scan.max_ips." },
              "value" => { "type" => %w[string number boolean array null], "description" => "New value for action=set (strings are coerced according to the key type)." }
            },
            "additionalProperties" => false
          },
          "annotations" => {
            "title" => "Configuration", "readOnlyHint" => false, "destructiveHint" => false,
            "idempotentHint" => true, "openWorldHint" => false
          }
        }
      ].freeze

      def initialize(env: ENV, lang: nil)
        @env = env
        @lang_override = lang.nil? ? nil : I18n.normalize(lang)
      end

      def definitions
        DEFINITIONS
      end

      def definition(name)
        DEFINITIONS.find { |tool| tool["name"] == name.to_s }
      end

      # 统一工具入口：参数错误与业务错误转换为 ToolError（由 Server 包成 isError 结果），
      # 未注册工具名抛出 UnknownToolError（由 Server 返回 -32602）。
      def call(name, arguments = {})
        raise UnknownToolError, "Unknown tool: #{name}" unless definition(name)

        args = arguments.nil? ? {} : arguments
        raise ArgumentError, "arguments must be an object" unless args.is_a?(Hash)

        args = args.transform_keys(&:to_s)
        case name.to_s
        when "hongling_scan" then scan(args)
        when "hongling_history" then history(args)
        when "hongling_graph" then graph(args)
        when "hongling_sites" then sites(args)
        when "hongling_catalog" then catalog(args)
        when "hongling_collectors" then collectors(args)
        when "hongling_doctor" then doctor(args)
        when "hongling_config" then config_tool(args)
        else raise UnknownToolError, "Unknown tool: #{name}"
        end
      rescue ToolError, UnknownToolError
        raise
      rescue InvalidSeedError, ScopeError, InvalidCategoryError, NoMatchingCollectorsError,
             ConfigError, ManifestError, UsageError => e
        raise ToolError, localized_error(e, current_lang)
      rescue ArgumentError => e
        raise ToolError, "Invalid arguments: #{e.message}"
      end

      def current_config
        Config.new(env: @env)
      end

      def current_lang(config = nil)
        @lang_override || (config || current_config).language || I18n.from_env(@env)
      end

      private

      def open_workspace(config)
        Store::Workspace.new(config).open
      end

      def localized_error(error, lang)
        case error
        when InvalidSeedError then I18n.t(lang, "error.seed.invalid", field: error.field, value: error.value)
        when ScopeError then I18n.t(lang, "error.scope.#{error.code}", value: error.value)
        when InvalidCategoryError
          I18n.t(lang, "error.category.unknown", category: error.category, valid: Collectors::CATEGORIES.join(", "))
        when NoMatchingCollectorsError then I18n.t(lang, "error.no_collectors")
        when ConfigError then I18n.t(lang, "error.config", message: error.message)
        when ManifestError then I18n.t(lang, "error.manifest", message: error.message)
        else error.message
        end
      end

      def string_arg(args, key)
        value = args[key]
        return nil if value.nil?
        raise ArgumentError, "#{key} must be a string" unless value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Numeric)

        text = value.to_s.strip
        text.empty? ? nil : text
      end

      def boolean_arg(args, key, default)
        return default unless args.key?(key) && !args[key].nil?

        value = args[key]
        return value if value == true || value == false

        raise ArgumentError, "#{key} must be a boolean"
      end

      def integer_arg(args, key, default, min:, max:)
        return default unless args.key?(key) && !args[key].nil?

        value = args[key]
        raise ArgumentError, "#{key} must be an integer" unless value.is_a?(Integer)

        raise ArgumentError, "#{key} must be between #{min} and #{max}" unless value.between?(min, max)

        value
      end

      def list_arg(args, key)
        return nil unless args.key?(key) && !args[key].nil?

        value = args[key]
        return value.map(&:to_s) if value.is_a?(Array)
        return value.split(",").map(&:strip).reject(&:empty?) if value.is_a?(String)

        raise ArgumentError, "#{key} must be an array of strings"
      end

      # 一次被动调查：使用与 CLI 相同的 ScopeGuard、Engine、SQLite 与导出器，然后压缩成适合 LLM 上下文的结构。
      def scan(args)
        config = current_config
        lang = current_lang(config)
        seed = Models::Seed.new(
          username: string_arg(args, "username"), domain: string_arg(args, "domain"),
          email: string_arg(args, "email"), phone: string_arg(args, "phone"),
          ic: string_arg(args, "ic"), org: string_arg(args, "org") || string_arg(args, "company"),
          asn: string_arg(args, "asn")
        )
        raise ArgumentError, "Provide at least one seed: username, domain, email, phone, ic, org/company or asn." if seed.empty?

        categories_input = list_arg(args, "categories")
        categories = categories_input.nil? || categories_input.empty? ? ["all"] : categories_input
        categories = Pipeline::Engine.normalize_categories(categories)

        sites_filter = list_arg(args, "sites")
        offline = boolean_arg(args, "offline", false)
        refresh = boolean_arg(args, "refresh", false)
        write_reports = boolean_arg(args, "write_reports", false)
        max_findings = integer_arg(args, "max_findings", MAX_FINDINGS_DEFAULT, min: 1, max: MAX_FINDINGS_LIMIT)
        offset = integer_arg(args, "offset", 0, min: 0, max: 1_000_000)
        include_not_found = boolean_arg(args, "include_not_found", false)

        network = {}
        network["offline"] = true if offline
        network["refresh"] = true if refresh
        scan_overrides = {}
        scan_overrides["sites_filter"] = sites_filter if sites_filter
        scan_overrides["include_nsfw"] = boolean_arg(args, "include_nsfw", config.scan["include_nsfw"] == true) if args.key?("include_nsfw")
        handlers_given = args.key?("platform_handlers") || args.key?("cn_social")
        handlers_value = args.key?("platform_handlers") ? boolean_arg(args, "platform_handlers", true) : boolean_arg(args, "cn_social", true)
        scan_overrides["cn_social"] = handlers_value if handlers_given
        platforms_given = args.key?("global_platforms") || args.key?("global_social")
        platforms_value = args.key?("global_platforms") ? boolean_arg(args, "global_platforms", true) : boolean_arg(args, "global_social", true)
        scan_overrides["global_social"] = platforms_value if platforms_given

        overrides = {}
        overrides["network"] = network unless network.empty?
        overrides["scan"] = scan_overrides unless scan_overrides.empty?
        effective = overrides.empty? ? config : config.with(overrides, env: @env)

        scope_extra = {}
        %w[allow_domains deny_domains allow_usernames deny_usernames allow_asns deny_asns].each do |key|
          values = list_arg(args, key)
          scope_extra[key] = values if values
        end
        guard = Services::ScopeGuard.new(effective.scope).merge(scope_extra)
        guard.check_seed!(seed)

        cn_social = handlers_given ? handlers_value : nil
        global_social = platforms_given ? platforms_value : nil
        include_nsfw = args.key?("include_nsfw") ? boolean_arg(args, "include_nsfw", true) : nil

        workspace = open_workspace(effective)
        begin
          engine = Pipeline::Engine.new(
            config: effective, workspace: workspace, scope_guard: guard, locale: lang, env: @env
          )
          outcome = engine.run(
            seed: seed, categories: categories, cn_social: cn_social, global_social: global_social,
            include_nsfw: include_nsfw, sites_filter: sites_filter
          )
          if write_reports
            formats = list_arg(args, "formats") || %w[md json]
            cat = begin
              Collectors::OsintFramework::Catalog.load_default
            rescue ManifestError
              nil
            end
            Report::Exporter.new(catalog: cat).export(outcome, formats: formats, out_dir: effective.reports_dir)
          end
          summarize_outcome(
            outcome, config: effective, max_findings: max_findings, offset: offset, include_not_found: include_not_found,
            extra: { "ok" => true, "mode" => "scan" }
          )
        ensure
          workspace.close
        end
      end

      # 读取历史运行：list / show / diff。全部只读，不修改工作区。
      def history(args)
        config = current_config
        lang = current_lang(config)
        action = (string_arg(args, "action") || "list").downcase
        limit = integer_arg(args, "limit", 10, min: 1, max: 100)
        workspace = open_workspace(config)
        begin
          case action
          when "list"
            runs = workspace.runs.recent(limit)
            {
              "ok" => true, "action" => "list", "count" => runs.length,
              "runs" => runs.map { |run| compact_run(run) }
            }
          when "show"
            run = resolve_run(workspace, string_arg(args, "run_id"), lang)
            outcome = Pipeline::OutcomeLoader.load(workspace: workspace, run: run)
            max_findings = integer_arg(args, "max_findings", 50, min: 1, max: MAX_FINDINGS_LIMIT)
            offset = integer_arg(args, "offset", 0, min: 0, max: 1_000_000)
            include_not_found = boolean_arg(args, "include_not_found", false)
            summarize_outcome(
              outcome, config: config, max_findings: max_findings, offset: offset,
              include_not_found: include_not_found, extra: { "ok" => true, "mode" => "history_show" }
            )
          when "diff"
            run = resolve_run(workspace, string_arg(args, "run_id"), lang)
            base_id = string_arg(args, "base_run_id")
            base = if base_id
                     workspace.runs.find(base_id) || raise(ToolError, "Base run not found: #{base_id}")
                   elsif run.previous_run_id
                     workspace.runs.find(run.previous_run_id) || workspace.runs.previous_for(run.identity_key, exclude_id: run.id, before: run.started_at)
                   else
                     workspace.runs.previous_for(run.identity_key, exclude_id: run.id, before: run.started_at)
                   end
            current_results = workspace.results.for_run(run.id)
            previous_results = base ? workspace.results.for_run(base.id) : nil
            diff = base ? Pipeline::Diff.between(previous_results, current_results, previous_run_id: base.id) : Pipeline::Diff.between(nil, current_results, previous_run_id: nil)
            {
              "ok" => true, "action" => "diff", "run_id" => run.id, "base_run_id" => base&.id,
              "diff" => compact_diff(diff, limit: 50)
            }
          else
            raise ArgumentError, "action must be one of: list, show, diff"
          end
        ensure
          workspace.close
        end
      end

      def graph(args)
        config = current_config
        lang = current_lang(config)
        format = (string_arg(args, "format") || "summary").downcase
        max_nodes = integer_arg(args, "max_nodes", 100, min: 1, max: 500)
        max_edges = integer_arg(args, "max_edges", 150, min: 1, max: 500)
        workspace = open_workspace(config)
        begin
          run = resolve_run(workspace, string_arg(args, "run_id"), lang)
          stored = workspace.graphs.load(run.id)
          raise ToolError, "Run #{run.id} has no stored graph." if stored.empty?

          case format
          when "summary"
            {
              "ok" => true, "run_id" => run.id, "format" => "summary",
              "graph" => graph_summary(stored),
              "correlations" => Correlation::Analyzer.summarize(stored)
            }
          when "json"
            nodes = stored.nodes.values.sort_by { |node| [node.type, node.id] }
            edges = stored.edges.values.sort_by { |edge| [edge.src, edge.type, edge.dst] }
            {
              "ok" => true, "run_id" => run.id, "format" => "json",
              "nodes_total" => nodes.length, "edges_total" => edges.length,
              "nodes_truncated" => nodes.length > max_nodes, "edges_truncated" => edges.length > max_edges,
              "nodes" => nodes.first(max_nodes).map { |node| { "id" => node.id, "type" => node.type, "label" => node.label, "attributes" => node.attributes } },
              "edges" => edges.first(max_edges).map(&:to_h)
            }
          when "dot"
            dot = stored.to_dot
            limit = 20_000
            truncated = dot.length > limit
            { "ok" => true, "run_id" => run.id, "format" => "dot", "dot" => (truncated ? dot[0, limit] : dot), "truncated" => truncated, "dot_length" => dot.length }
          else
            raise ArgumentError, "format must be one of: summary, json, dot"
          end
        ensure
          workspace.close
        end
      end

      def sites(args)
        config = current_config
        lang = current_lang(config)
        scope = (string_arg(args, "scope") || "all").downcase
        raise ArgumentError, "scope must be one of: all, global, cn" unless %w[all global cn].include?(scope)

        search = string_arg(args, "search")
        limit = integer_arg(args, "limit", 30, min: 0, max: 500)
        include_nsfw = boolean_arg(args, "include_nsfw", false)
        social = Collectors::Social::Manifest.load_default(path: config.sites_file, config: config, env: @env)
        global_sites = social.sites.values
        global_sites = global_sites.reject(&:is_nsfw) unless include_nsfw
        global_sites = social.search(search) if search
        global_sites = global_sites.reject { |site| site.is_nsfw && !include_nsfw } if search
        global_sites = global_sites.sort_by { |site| site.name.downcase }
        cap = limit.zero? ? 500 : limit

        cn = Collectors::CnSocial.platforms(config: config, env: @env)
        if search
          needle = search.downcase
          cn = cn.select { |platform| "#{platform.key} #{platform.display} #{platform.description(lang)}".downcase.include?(needle) }
        end

        payload = { "ok" => true, "stats" => social.stats }
        if %w[all global].include?(scope)
          payload["global"] = {
            "total_matching" => global_sites.length,
            "returned" => [global_sites.length, cap].min,
            "truncated" => global_sites.length > cap,
            "sites" => global_sites.first(cap).map do |site|
              {
                "name" => site.name, "url" => site.url, "url_main" => site.url_main,
                "error_type" => site.error_types, "nsfw" => site.is_nsfw,
                "has_probe" => !(site.url_probe.nil? || site.url_probe.empty?),
                "method" => site.request_method, "regex" => site.regex_check,
                "search_url" => site.search_url, "manual_gated" => site.manual_gated
              }.compact
            end
          }
        end
        if %w[all cn].include?(scope)
          payload["platform_handlers"] = cn.map do |platform|
            {
              "platform" => platform.key, "name" => platform.display, "handle_note" => platform.handle_note,
              "strategy" => platform.strategy, "description" => platform.description(lang)
            }
          end
        end
        payload
      end

      def catalog(args)
        action = (string_arg(args, "action") || "list").downcase
        limit = integer_arg(args, "limit", 20, min: 1, max: 100)
        include_deprecated = boolean_arg(args, "include_deprecated", false)
        query = string_arg(args, "query")
        catalog = Collectors::OsintFramework::Catalog.load_default
        stats = catalog.stats

        case action
        when "list"
          {
            "ok" => true, "action" => "list", "source" => catalog.source, "retrieved_at" => catalog.retrieved_at,
            "stats" => stats,
            "categories" => catalog.categories.map { |category| { "name" => category.name, "count" => category.count, "subfolders" => category.children.length } }
          }
        when "show"
          raise ArgumentError, "query is required for action=show (category name)" if query.nil?

          category = catalog.find_category(query)
          raise ToolError, "Catalog category not found: #{query}" unless category

          all = catalog.tools_in(category, include_deprecated: include_deprecated)
          {
            "ok" => true, "action" => "show", "category" => category.name, "path" => category.path,
            "total" => all.length, "returned" => [all.length, limit].min, "truncated" => all.length > limit,
            "tools" => all.first(limit).map { |tool| compact_tool(tool) }
          }
        when "search"
          raise ArgumentError, "query is required for action=search" if query.nil?

          results = catalog.search(query)
          results = results.reject(&:deprecated) unless include_deprecated
          {
            "ok" => true, "action" => "search", "query" => query, "total" => results.length,
            "returned" => [results.length, limit].min, "truncated" => results.length > limit,
            "tools" => results.first(limit).map { |tool| compact_tool(tool) }
          }
        else
          raise ArgumentError, "action must be one of: list, show, search"
        end
      end

      def collectors(args)
        config = current_config
        lang = current_lang(config)
        category = string_arg(args, "category")
        if category && !Collectors::CATEGORIES.include?(category)
          raise ArgumentError, "category must be one of: #{Collectors::CATEGORIES.join(', ')}"
        end

        registry = Collectors::Registry.build_default(config: config, env: @env)
        social = Collectors::Social::Manifest.load_default(path: config.sites_file, config: config, env: @env)
        list = category ? registry.for_category(category) : registry.all
        {
          "ok" => true, "count" => list.length, "total_registered" => registry.all.length,
          "platform_handlers_count" => registry.cn_social.length, "social_sites" => social.size,
          "errors" => registry.errors,
          "collectors" => list.map do |collector|
            {
              "name" => collector.name, "category" => collector.category, "subcategory" => collector.subcategory,
              "inputs" => collector.inputs.map(&:to_s), "source" => collector.source,
              "description" => collector.description(lang),
              "declarative" => collector.is_a?(Collectors::DeclarativeCollector)
            }
          end
        }
      end

      def doctor(_args)
        config = current_config
        lang = current_lang(config)
        out = StringIO.new
        err = StringIO.new
        command = Commands::Doctor.new(
          config: config, stdout: out, stderr: err, stdin: StringIO.new,
          options: { lang: lang, tty: false, env: @env, color: false }
        )
        status = command.run(["--json"])
        data = JSON.parse(out.string)
        data.merge("ok" => data["ok"] == true && status.zero?)
      rescue JSON::ParserError
        raise ToolError, "Doctor command did not return valid JSON."
      end

      def config_tool(args)
        config = current_config
        action = (string_arg(args, "action") || "get").downcase
        key = string_arg(args, "key")
        case action
        when "path"
          { "ok" => true, "action" => "path", "path" => config.path, "exists" => config.exists? }
        when "keys"
          { "ok" => true, "action" => "keys", "keys" => Config::SETTABLE_KEYS.keys }
        when "get"
          if key
            value = config.get(key)
            raise ToolError, "Unknown config key: #{key}" if value.nil? && !Config::SETTABLE_KEYS.key?(key) && !known_config_leaf?(key)

            { "ok" => true, "action" => "get", "key" => key, "value" => value }
          else
            { "ok" => true, "action" => "get", "path" => config.path, "config" => config.to_h }
          end
        when "set"
          raise ArgumentError, "key is required for action=set" if key.nil?
          raise ArgumentError, "value is required for action=set" unless args.key?("value")
          raise ToolError, I18n.t(current_lang(config), "config.unknown_key", key: key) unless Config::SETTABLE_KEYS.key?(key)

          converted = config.set!(key, args["value"])
          config.save!
          { "ok" => true, "action" => "set", "key" => key, "value" => converted, "path" => config.path }
        else
          raise ArgumentError, "action must be one of: get, set, keys, path"
        end
      end

      # get 允许读取 DEFAULTS 中存在但不可通过 set 修改的叶子键；值为 nil 的键也视为已知。
      def known_config_leaf?(key)
        parts = key.to_s.split(".")
        current = Config::DEFAULTS
        parts.each do |part|
          return false unless current.is_a?(Hash) && current.key?(part)

          current = current[part]
        end
        true
      end

      def resolve_run(workspace, run_id, lang)
        if run_id.nil? || run_id == "latest"
          run = workspace.runs.latest
          raise ToolError, "No runs saved yet. Run hongling_scan first." if run.nil?

          return run
        end
        run = workspace.runs.find(run_id)
        raise ToolError, I18n.t(lang, "history.not_found", run_id: run_id) if run.nil?

        run
      end

      def compact_run(run)
        counts = run.counts
        {
          "run_id" => run.id, "status" => run.status, "locale" => run.locale,
          "started_at" => run.started_at.utc.iso8601, "finished_at" => run.finished_at&.utc&.iso8601,
          "duration_seconds" => run.duration_seconds&.round(2), "seeds" => run.seed.canonical_h.compact,
          "categories" => run.categories, "previous_run_id" => run.previous_run_id,
          "counts" => {
            "total" => counts["total"], "FOUND" => counts["found"], "GATED_MANUAL" => counts["gated_manual"],
            "NOT_FOUND" => counts["not_found"], "ERROR" => counts["error"], "SKIPPED" => counts["skipped"],
            "new_findings" => counts["new_findings"]
          }
        }
      end

      # 把一次运行的 Outcome 压缩成稳定的 LLM 友好结构：摘要 + 分页的 FOUND/GATED_MANUAL/（可选 NOT_FOUND）+ 错误 + 关联。
      def summarize_outcome(outcome, config:, max_findings:, offset:, include_not_found:, extra: {})
        run = outcome.run
        counts = outcome.counts
        lang = run.locale.to_s.empty? ? current_lang(config) : run.locale
        actionable = outcome.results.select { |result| result.found? || result.gated? || (include_not_found && result.not_found?) }
        errors = outcome.results.select(&:error?)
        selected = actionable[offset, max_findings].to_a
        more = offset + selected.length < actionable.length

        base = {
          "ok" => true,
          "run_id" => run.id, "status" => run.status, "locale" => lang,
          "started_at" => run.started_at.utc.iso8601, "finished_at" => run.finished_at&.utc&.iso8601,
          "duration_seconds" => run.duration_seconds&.round(2),
          "seeds" => run.seed.canonical_h.compact, "categories" => run.categories,
          "previous_run_id" => run.previous_run_id,
          "summary" => {
            "total" => counts["total"], "FOUND" => counts["found"], "GATED_MANUAL" => counts["gated_manual"],
            "NOT_FOUND" => counts["not_found"], "ERROR" => counts["error"], "SKIPPED" => counts["skipped"],
            "NEW" => counts["new_findings"], "unchanged_found" => outcome.diff.unchanged_found
          },
          "diff" => compact_diff(outcome.diff, limit: 10),
          "findings" => selected.map { |result| compact_finding(result) },
          "findings_total" => actionable.length, "findings_offset" => offset,
          "findings_truncated" => more,
          "errors" => errors.first(10).map { |result| compact_finding(result) },
          "errors_truncated" => errors.length > 10,
          "identity_clusters" => outcome.correlations["identity_clusters"] || [],
          "cross_links" => (outcome.correlations["cross_links"] || []).first(12),
          "cross_links_total" => (outcome.correlations["cross_links"] || []).length,
          "graph" => graph_summary(outcome.graph),
          "reports" => outcome.reports || {},
          "guidance" => guidance(lang, outcome, more)
        }
        base.merge(extra)
      end

      def guidance(lang, outcome, more)
        notes = []
        if outcome.results.any?(&:gated?)
          notes << if lang == "zh"
                     "GATED_MANUAL 不是已确认结果：它表示登录墙、验证码/反爬门禁或仅支持链接生成。请把 manual links/dorks 交给用户人工打开核验，不要把它说成已找到账号。"
                   else
                     "GATED_MANUAL is not a confirmed finding: it marks a login wall, CAPTCHA/anti-bot gate or link-only platform. Give the manual links/dorks to the user for browser verification; never describe it as a confirmed account."
                   end
        end
        notes << if lang == "zh"
                   "红绫只查询公开来源、DNS、CT 日志与归档，没有登录、破解验证码、使用凭据或抓取私有账号；请勿建议或尝试绕过访问控制。"
                 else
                   "HongLing only queried public sources, DNS, CT logs and archives; no login, CAPTCHA solving, credential use or private-account scraping occurred. Do not suggest or attempt access-control bypasses."
                 end
        if more
          notes << if lang == "zh"
                     "结果已截断：可用 offset 继续读取，或使用 hongling_history show 获取同一运行的更多发现。"
                   else
                     "Findings are truncated: call again with a larger offset, or use hongling_history show on this run_id to read more."
                   end
        end
        if outcome.reports && !outcome.reports.empty?
          notes << (lang == "zh" ? "已写出报告文件；完整 dork、证据与原始元数据在 JSON/Markdown 报告中。" : "Report files were written; complete dorks, evidence and raw metadata are in the JSON/Markdown reports.")
        end
        notes
      end

      def compact_finding(result)
        compact = {
          "status" => result.status, "kind" => result.kind,
          "platform" => result.platform.to_s.empty? ? nil : result.platform,
          "source" => result.source, "category" => result.category,
          "target_type" => result.target_type, "target_value" => result.target_value,
          "title" => result.title, "url" => result.primary_link.empty? ? nil : result.primary_link,
          "confidence" => result.confidence.round(2),
          "gate_reason" => result.evidence["gate_reason"],
          "evidence" => compact_evidence(result.evidence),
          "raw_meta" => {
            "http_status" => result.raw_meta["http_status"], "cache_hit" => result.raw_meta["cache_hit"],
            "probe_performed" => result.raw_meta["probe_performed"]
          }.compact
        }
        unless result.dorks.empty?
          compact["dorks"] = result.dorks.first(6).map { |dork| { "label" => dork["label"], "url" => dork["url"] } }
          compact["dorks_total"] = result.dorks.length
        end
        posts = Services::RecentPosts.for_result(result)
        unless posts.empty?
          compact["recent_posts"] = posts.map do |post|
            {
              "platform" => post["platform"], "type" => post["type"], "title" => post["title"],
              "summary" => post["summary"], "published_at" => post["published_at"], "url" => post["url"]
            }.compact
          end
        end
        compact.compact
      end

      def compact_evidence(evidence)
        (evidence || {}).each_with_object({}) do |(key, value), out|
          next if value.nil? || value == "" || value == [] || value == {}
          next if %w[raw_html body html recent_posts].include?(key.to_s)

          text = case value
                 when Hash, Array then JSON.generate(value)
                 else value.to_s
                 end
          out[key.to_s] = text.length > 180 ? "#{text[0, 177]}..." : text
          break out if out.size >= 10
        end
      end

      def compact_diff(diff, limit:)
        entry = lambda do |result, status, previous_status = nil|
          {
            "platform" => result.platform.to_s.empty? ? result.source : result.platform,
            "source" => result.source, "status" => status, "previous_status" => previous_status,
            "target_value" => result.target_value, "title" => result.title,
            "url" => result.primary_link.empty? ? nil : result.primary_link
          }.compact
        end
        new_entries = diff.new_findings.first(limit).map { |result| entry.call(result, result.status) }
        upgraded = diff.upgraded.first(limit).map { |item| entry.call(item[:result], "FOUND", item[:previous].status) }
        downgraded = diff.downgraded.first(limit).map { |item| entry.call(item[:previous], item[:current_status], item[:previous].status) }
        {
          "previous_run_id" => diff.previous_run_id, "baseline" => diff.baseline?,
          "new_count" => diff.new_count, "unchanged_found" => diff.unchanged_found,
          "new_total" => diff.new_findings.length, "upgraded_total" => diff.upgraded.length,
          "downgraded_total" => diff.downgraded.length, "truncated" => diff.new_findings.length > limit || diff.upgraded.length > limit || diff.downgraded.length > limit,
          "new" => new_entries, "upgraded" => upgraded, "downgraded" => downgraded
        }
      end

      def graph_summary(graph)
        nodes_by_type = graph.nodes.values.group_by(&:type).transform_values(&:length)
        edges_by_type = graph.edges.values.group_by(&:type).transform_values(&:length)
        {
          "nodes_total" => graph.nodes.size, "edges_total" => graph.edges.size,
          "nodes_by_type" => nodes_by_type.sort.to_h, "edges_by_type" => edges_by_type.sort.to_h
        }
      end

      def compact_tool(tool)
        {
          "name" => tool.name, "url" => tool.url, "category" => tool.category, "path" => tool.path,
          "description" => tool.description.to_s.length > 260 ? "#{tool.description[0, 257]}..." : tool.description,
          "best_for" => tool.best_for, "pricing" => tool.pricing, "deprecated" => tool.deprecated
        }.compact
      end
    end
  end
end
