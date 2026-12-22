# frozen_string_literal: true

require "thread"
require "time"

module HongLing
  module TUI
    # 全屏 TUI 的纯状态模型：负责表单编辑、扫描线程与事件队列、结果筛选、历史加载、
    # 目录浏览、实时情报流、设置持久化与帮助/提示状态。模型不直接读写终端，所有按键处理与渲染输入都可由测试驱动。
    class Model
      TABS = %i[scan results graph runs catalog settings live].freeze
      LIVE_FILTERS = (["all"] + Services::LiveFeed::CATEGORIES).freeze
      LIVE_REFRESH_SECONDS = 300
      LIVE_ANIM_INTERVAL = 0.18
      FORM_FIELDS = %i[username domain email phone ic org asn].freeze
      FORM_CATEGORIES_INDEX = 7
      FORM_TOGGLES = { 8 => :cn_social, 9 => :global_social, 10 => :include_nsfw, 11 => :offline }.freeze
      FORM_RUN_INDEX = 12
      FORM_ITEM_COUNT = 13
      # 结果页默认只展示已确认的 FOUND；GATED_MANUAL 只是被登录墙/反爬拦截的未判定状态，
      # 不是发现结果，必须按 f 单独查看，更不与 FOUND 混在一起计数。
      STATUS_FILTERS = ["FOUND", "GATED_MANUAL", "NOT_FOUND", "ERROR", "SKIPPED", nil].freeze
      # 结果页排序方式：默认保持收集器顺序，另可按置信度或平台名排序。
      RESULT_SORTS = %i[default confidence platform].freeze
      CATEGORIES = Collectors::CATEGORIES
      SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏].freeze
      # 关系图六边形画布的外环节点选择优先级：先保证实体类型有代表性，再按连接数补齐。
      GRAPH_TYPE_RING = %w[Domain Org Repo Profile Subdomain IP ASN Username Phone].freeze
      GRAPH_MAX_OUTER_NODES = 6

      SETTINGS_ITEMS = [
        { key: :language, label: "tui.settings.language", kind: :language },
        { key: :proxy, label: "tui.settings.proxy", kind: :text, config_key: "network.proxy" },
        { key: :concurrency, label: "tui.settings.concurrency", kind: :int, config_key: "network.concurrency", min: 1, max: 64, step: 1 },
        { key: :rate, label: "tui.settings.rate", kind: :float, config_key: "network.per_host_rps", min: 0.1, max: 50.0, step: 0.5 },
        { key: :timeout, label: "tui.settings.timeout", kind: :int, config_key: "network.timeout", min: 2, max: 300, step: 1 },
        { key: :include_nsfw, label: "tui.settings.include_nsfw", kind: :bool, config_key: "scan.include_nsfw", toggle: :include_nsfw },
        { key: :cn_social, label: "tui.settings.cn_social", kind: :bool, config_key: "scan.cn_social", toggle: :cn_social },
        { key: :offline, label: "tui.settings.offline", kind: :bool, config_key: "network.offline", toggle: :offline },
        { key: :theme, label: "tui.settings.theme", kind: :theme, config_key: "ui.theme" },
        { key: :data_dir, label: "tui.settings.data_dir", kind: :readonly },
        { key: :config_path, label: "tui.settings.config_path", kind: :readonly }
      ].freeze

      attr_reader :config, :workspace, :lang, :env, :cols, :rows, :tab, :tabs, :help_open, :quit, :flash,
                  :catalog, :manifest, :cn_platforms, :stats, :runs, :run_cursor, :outcome, :filter_index, :result_cursor,
                  :detail_scroll, :graph_scroll, :graph_cursor, :form_inputs, :categories, :category_cursor, :toggles,
                  :form_cursor, :editing, :edit_buffer, :edit_cursor, :scanning, :scan_status, :scan_error,
                  :phase_stage, :phase_total, :tasks_done, :live_results, :live_counts, :current_run_id,
                  :spinner_index, :settings_cursor, :settings_editing, :catalog_cursor, :catalog_tool_scroll,
                  :result_query, :searching, :search_buffer, :search_cursor, :result_sort_index,
                  :live_items, :live_sources, :live_cursor, :live_filter_index, :live_fetched_at,
                  :live_refreshing, :live_paused, :live_error, :live_tick, :live_last_refresh_mono

      def initialize(config:, workspace:, lang: "en", env: ENV, cols: 108, rows: 32, live_fetcher: nil)
        @config = config
        @workspace = workspace
        @lang = lang
        @env = env
        @cols = cols
        @rows = rows
        @tabs = TABS
        @live_fetcher = live_fetcher
        @dirty = true
        @quit = false
        @quit_after_scan = false
        @flash = nil

        @catalog = begin
          Collectors::OsintFramework::Catalog.load_default
        rescue ManifestError
          nil
        end
        @manifest = begin
          Collectors::Social::Manifest.load_default(path: config.sites_file, config: config, env: env)
        rescue ManifestError
          nil
        end
        # 平台清单损坏时 TUI 仍要能打开设置页修正路径，因此这里把错误降级为空列表而不是中断渲染。
        @cn_platforms = begin
          Collectors::CnSocial.platforms(config: config, env: env)
        rescue ManifestError
          []
        end

        init_scan_form
        init_runtime_state
        refresh_stats!
        refresh_runs!
        @settings_cursor = 0
        @settings_editing = nil
      end

      # 与扫描/表单无关的稳定字段在构造时初始化。
      def init_scan_form
        @tab = :scan
        @help_open = false
        @form_inputs = { username: "", domain: "", email: "", phone: "", ic: "", org: "", asn: "" }
        @categories = CATEGORIES.dup
        @category_cursor = 0
        @toggles = {
          cn_social: @config.scan["cn_social"] == true,
          global_social: @config.scan["global_social"] == true,
          include_nsfw: @config.scan["include_nsfw"] == true,
          offline: @config.network["offline"] == true
        }
        @form_cursor = 0
        @editing = nil
        @edit_buffer = +""
        @edit_cursor = 0
        @run_cursor = 0
        @graph_scroll = 0
        @graph_cursor = 0
        @catalog_cursor = 0
        @catalog_tool_scroll = 0
      end

      def init_runtime_state
        @scanning = false
        @scan_status = :idle
        @scan_error = nil
        @events_queue = nil
        @scan_thread = nil
        @engine = nil
        @phase_stage = nil
        @phase_total = 0
        @stage_totals = {}
        @stage_done = {}
        @tasks_done = 0
        @live_results = []
        @live_counts = { "FOUND" => 0, "GATED_MANUAL" => 0, "NOT_FOUND" => 0, "ERROR" => 0, "SKIPPED" => 0 }
        @spinner_index = 0
        @current_run_id = nil
        @outcome = nil
        @filter_index = 0
        @result_cursor = 0
        @detail_scroll = 0
        @result_query = ""
        @searching = false
        @search_buffer = +""
        @search_cursor = 0
        @result_sort_index = 0
        init_live_state
      end

      # 实时情报流状态：条目、来源状态、筛选、光标、刷新线程与滚动动画计时。
      def init_live_state
        @live_items = []
        @live_sources = []
        @live_fetched_at = nil
        @live_cursor = 0
        @live_filter_index = 0
        @live_refreshing = false
        @live_paused = false
        @live_error = nil
        @live_last_refresh_mono = nil
        @live_tick = 0
        @live_last_anim_mono = 0.0
        @live_queue = nil
        @live_thread = nil
      end

      def t(key, vars = {})
        I18n.t(@lang, key, vars)
      end

      def resize(cols, rows)
        return if cols == @cols && rows == @rows

        @cols = cols
        @rows = rows
        @dirty = true
      end

      def dirty?
        @dirty
      end

      def mark_clean!
        @dirty = false
      end

      def mono
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def spinner
        SPINNER[@spinner_index % SPINNER.length]
      end

      def refresh_stats!
        @stats = @workspace.stats
      rescue StandardError
        @stats = { runs: 0, cache_entries: 0, cache_bytes: 0, latest_run: nil }
      end

      def refresh_runs!
        @runs = @workspace.runs.recent(40)
        @run_cursor = [[@run_cursor, @runs.length - 1].min, 0].max
      rescue StandardError
        @runs = []
        @run_cursor = 0
      end

      def refresh_catalog!
        @catalog = Collectors::OsintFramework::Catalog.load_default
      rescue ManifestError
        @catalog = nil
      end

      # 测试与截图工具可以直接注入一个已构建的 Outcome，与真实扫描完成后的状态完全一致。
      def adopt_outcome(outcome, switch: true)
        @outcome = outcome
        @filter_index = 0
        @result_cursor = 0
        @detail_scroll = 0
        @result_query = ""
        @searching = false
        @search_buffer = +""
        @search_cursor = 0
        @result_sort_index = 0
        @graph_scroll = 0
        @graph_cursor = 0
        @current_run_id = outcome.run.id if outcome
        refresh_stats!
        refresh_runs!
        @tab = :results if switch && outcome
        @dirty = true
      end

      # 处理一次按键；raw 是终端读到的原始字符串（可包含多字节 UTF-8 字符）。
      def handle_key(raw)
        return if raw.nil?

        key = normalize_key(raw)
        @dirty = true
        if @help_open
          if key == :ctrl_c
            @quit = true
          else
            @help_open = false
          end
          return
        end

        if @editing || @settings_editing
          handle_edit_key(key, raw)
          return
        end

        if @searching
          handle_search_key(key, raw)
          return
        end

        if key == :ctrl_c || key == "q"
          request_quit
          return
        end
        if key == "?"
          @help_open = true
          return
        end
        if key == :tab || key == :shift_tab
          next_index = (TABS.index(@tab) + (key == :tab ? 1 : -1)) % TABS.length
          switch_tab(TABS[next_index])
          return
        end
        if key.is_a?(String) && key.match?(/\A[1-7]\z/)
          switch_tab(TABS[key.to_i - 1])
          return
        end

        case @tab
        when :scan then handle_scan_key(key, raw)
        when :results then handle_results_key(key)
        when :graph then handle_graph_key(key)
        when :runs then handle_runs_key(key)
        when :catalog then handle_catalog_key(key)
        when :settings then handle_settings_key(key)
        when :live then handle_live_key(key)
        end
      end

      def switch_tab(target)
        @tab = target
        refresh_runs! if target == :runs
        refresh_stats! if target == :runs
        ensure_live_feed! if target == :live
        @dirty = true
      end

      def request_quit
        if @scanning
          cancel_scan
          @quit_after_scan = true
        else
          @quit = true
        end
      end

      # 事件循环每次轮询都会调用 tick：抽取扫描事件、推进 spinner、清理过期提示。
      def tick(now = mono)
        if @events_queue
          loop do
            event = begin
              @events_queue.pop(true)
            rescue ThreadError
              nil
            end
            break if event.nil?

            handle_event(event)
          end
        end
        drain_live_queue!
        if @scanning
          @spinner_index = (@spinner_index + 1) % SPINNER.length
          @dirty = true
        end
        if @tab == :live && !@live_paused
          refresh_live! if !@live_refreshing && @live_last_refresh_mono && now - @live_last_refresh_mono >= LIVE_REFRESH_SECONDS
          if now - @live_last_anim_mono >= LIVE_ANIM_INTERVAL
            @live_last_anim_mono = now
            @live_tick += 1
            @dirty = true
          end
        end
        if @flash && now - @flash[:at] > 5.0
          @flash = nil
          @dirty = true
        end
        @scan_thread = nil if @scan_thread && !@scanning && !@scan_thread.alive?
        @live_thread = nil if @live_thread && !@live_refreshing && !@live_thread.alive?
      end

      def set_flash(text, kind = :ok)
        @flash = { text: text.to_s, kind: kind, at: mono }
        @dirty = true
      end

      # 开始被动扫描：校验种子与分类，构建覆盖配置，启动后台线程并通过线程安全队列回传引擎事件。
      def start_scan
        return if @scanning

        seed = begin
          Models::Seed.new(**@form_inputs.transform_values { |value| value.to_s.strip.empty? ? nil : value })
        rescue InvalidSeedError => e
          set_flash(localize_error(e), :error)
          return
        end
        if seed.empty?
          set_flash(t("tui.scan.validation.no_seed"), :warn)
          return
        end
        selected = CATEGORIES.select { |category| @categories.include?(category) }
        if selected.empty?
          set_flash(t("tui.scan.validation.no_categories"), :warn)
          return
        end
        # 离线模式且本地缓存为空时继续扫描只会得到满屏的离线缺失错误，直接阻止并提示用户关闭该开关。
        if @toggles[:offline]
          refresh_stats!
          if @stats[:cache_entries].to_i.zero?
            set_flash(t("tui.scan.toast.offline_empty_cache"), :error)
            return
          end
        end

        overrides = {
          "network" => { "offline" => @toggles[:offline] == true },
          "scan" => {
            "cn_social" => @toggles[:cn_social] == true, "global_social" => @toggles[:global_social] == true,
            "include_nsfw" => @toggles[:include_nsfw] == true
          }
        }
        # 离线模式不会发起任何请求，缓存未命中时所有结果都会是 ERROR；在启动时明确提示用户。
        set_flash(t("tui.scan.toast.offline_mode"), :warn) if @toggles[:offline]
        effective = @config.with(overrides, env: @env)
        @events_queue = Thread::Queue.new
        @scanning = true
        @scan_status = :running
        @scan_error = nil
        @phase_stage = nil
        @phase_total = 0
        @stage_totals = {}
        @stage_done = {}
        @tasks_done = 0
        @live_results = []
        @live_counts = { "FOUND" => 0, "GATED_MANUAL" => 0, "NOT_FOUND" => 0, "ERROR" => 0, "SKIPPED" => 0 }
        @spinner_index = 0
        @quit_after_scan = false
        @form_cursor = FORM_RUN_INDEX

        engine = Pipeline::Engine.new(config: effective, workspace: @workspace, locale: @lang, env: @env)
        @engine = engine
        queue = @events_queue
        @scan_thread = Thread.new do
          begin
            outcome = engine.run(
              seed: seed, categories: selected, cn_social: @toggles[:cn_social], global_social: @toggles[:global_social],
              include_nsfw: @toggles[:include_nsfw],
              progress: ->(type, payload) { queue << [type, payload] }
            )
            queue << [:done, outcome]
          rescue StandardError => e
            queue << [:fatal, e]
          end
        end
        @dirty = true
      end

      def cancel_scan
        return unless @scanning

        @engine&.cancel!
        @scan_status = :cancelling
        set_flash(t("tui.scan.toast.cancel"), :warn)
      end

      # 处理引擎事件。只有 :done / :finished 会结束 scanning 状态，:fatal 则把错误本地化后显示。
      def handle_event(event)
        type, payload = event
        case type
        when :run_started
          @current_run_id = payload["run"].id
        when :phase
          stage = payload["stage"].to_s
          @phase_stage = stage
          @phase_total = payload["total"].to_i
          @stage_totals[stage] = @phase_total
          @stage_done[stage] = @stage_done[stage].to_i
          @tasks_done = @stage_done[stage]
        when :job_done
          stage = payload["stage"].to_s
          @stage_done[stage] = @stage_done[stage].to_i + 1
          if stage == @phase_stage.to_s
            @tasks_done = @stage_done[stage]
            @phase_total = @stage_totals[stage] if @stage_totals[stage]
          end
        when :result
          result = payload["result"]
          @live_counts[result.status] = @live_counts[result.status].to_i + 1
          if result.found? || result.gated?
            @live_results.unshift(result)
            @live_results = @live_results.first(12)
          end
        when :finished
          finish_scan(payload["outcome"])
        when :done
          finish_scan(payload) unless @outcome && @outcome.run.id == payload.run.id && !@scanning
        when :fatal
          @scanning = false
          @scan_status = :failed
          @scan_error = localize_error(payload)
          set_flash(@scan_error, :error)
          refresh_stats!
          refresh_runs!
        end
        @dirty = true
      end

      def finish_scan(outcome)
        @scanning = false
        @engine = nil
        @scan_status = outcome.run.status.to_sym
        adopt_outcome(outcome, switch: true)
        misses = offline_cache_miss_count(outcome)
        set_flash(t("tui.results.toast.offline_misses", count: misses), :warn) if misses.positive?
        if @quit_after_scan
          @quit = true
        end
      end

      # 统计某次运行中因离线模式而无法读取缓存的请求数，用于结果页提示用户关闭离线开关后重试。
      def offline_cache_miss_count(outcome = @outcome)
        return 0 unless outcome

        outcome.results.count do |result|
          evidence = result.evidence
          evidence.is_a?(Hash) && evidence["offline_cache_miss"] == true
        end
      end

      # 当前状态筛选、搜索关键词与排序方式共同决定的结果列表。
      # 搜索编辑期间直接使用未提交的 search_buffer，实现边输入边过滤。
      def filtered_results
        return [] unless @outcome

        filter = STATUS_FILTERS[@filter_index]
        results = filter.nil? ? @outcome.results : @outcome.results.select { |result| result.status == filter }
        query = (@searching ? @search_buffer : @result_query).to_s.strip.downcase
        unless query.empty?
          tokens = query.split(/\s+/)
          results = results.select do |result|
            haystack = result_search_haystack(result)
            tokens.all? { |token| haystack.include?(token) }
          end
        end
        sort_results(results)
      end

      # 搜索匹配平台、来源、标题、目标、类型、分类、状态、人工核验原因、dork 与最近动态文本。
      def result_search_haystack(result)
        evidence = result.evidence.is_a?(Hash) ? result.evidence : {}
        evidence_values = evidence.reject { |key, _value| key.to_s == "recent_posts" }.values
        recent_posts = Array(evidence["recent_posts"]).flat_map do |post|
          post.is_a?(Hash) ? [post["title"], post["summary"], post["platform"]] : [post]
        end
        dorks = Array(result.dorks).flat_map { |dork| dork.is_a?(Hash) ? [dork["label"], dork["url"], dork["engine"]] : [dork] }
        localized_status = t("tui.status.#{result.status.to_s.downcase}")
        [
          result.status, localized_status, result.platform, result.source, result.kind, result.category,
          result.target_type, result.target_value, result.title, result.snippet, result.primary_link,
          evidence["gate_reason"], *evidence_values, *recent_posts, *dorks
        ].compact.join(" ").downcase
      end

      def sort_results(results)
        case RESULT_SORTS[@result_sort_index]
        when :confidence
          results.sort_by { |result| [-result.confidence.to_f, result.platform.to_s.downcase, result.title.to_s.downcase] }
        when :platform
          results.sort_by { |result| [result.platform.to_s.downcase, result.target_value.to_s.downcase, -result.confidence.to_f, result.title.to_s.downcase] }
        else
          results
        end
      end

      def selected_result
        filtered_results[@result_cursor]
      end

      def selected_run
        @runs[@run_cursor]
      end

      # 六边形关系图使用的可见节点：中心优先取本次调查的用户名种子，其次取连接数最多的节点；
      # 外环最多 6 个节点（先按类型优先级各取一个代表，再按度数补齐），避免 90+ 个节点把终端糊成一团。
      def graph_visible_nodes
        return [] unless @outcome

        graph = @outcome.graph
        nodes = graph.nodes.values
        return [] if nodes.empty?

        degree = Hash.new(0)
        graph.edges.each_value do |edge|
          degree[edge.src] += 1
          degree[edge.dst] += 1
        end
        center = graph_center_node(graph, nodes, degree)
        others = nodes.reject { |node| node.id == center.id }
        chosen = []
        GRAPH_TYPE_RING.each do |type|
          break if chosen.length >= GRAPH_MAX_OUTER_NODES

          candidate = others.select { |node| node.type == type && chosen.none? { |item| item.id == node.id } }
                            .min_by { |node| [-degree[node.id], node.label.to_s.downcase] }
          chosen << candidate if candidate
        end
        if chosen.length < GRAPH_MAX_OUTER_NODES
          remaining = others.reject { |node| chosen.any? { |item| item.id == node.id } }
                            .sort_by { |node| [GRAPH_TYPE_RING.index(node.type) || 99, -degree[node.id], node.label.to_s.downcase] }
          chosen.concat(remaining.first(GRAPH_MAX_OUTER_NODES - chosen.length))
        end
        [center] + chosen
      end

      def selected_graph_node
        nodes = graph_visible_nodes
        return nil if nodes.empty?

        nodes[[@graph_cursor, nodes.length - 1].min]
      end

      def graph_center_node(graph, nodes, degree)
        seed_username = @outcome&.run&.seed&.username
        if seed_username
          match = nodes.find { |node| node.type == "Username" && node.label.to_s.casecmp(seed_username.to_s).zero? } ||
                  nodes.find { |node| node.type == "Username" && node.id.casecmp("username:#{seed_username}".downcase).zero? }
          return match if match
        end
        nodes.max_by { |node| [degree[node.id], -(GRAPH_TYPE_RING.index(node.type) || 99), node.label.to_s] } || graph.nodes.values.first
      end

      def catalog_categories
        @catalog ? @catalog.categories : []
      end

      def selected_category
        catalog_categories[@catalog_cursor]
      end

      def selected_category_tools
        return [] unless @catalog && selected_category

        @catalog.tools_in(selected_category, include_deprecated: false)
      end

      def selected_catalog_tool_scroll
        count = selected_category_tools.length
        [@catalog_tool_scroll, [count - 1, 0].max].min
      end

      def load_selected_run
        run = selected_run
        unless run
          set_flash(t("tui.runs.toast.no_selection"), :warn)
          return
        end
        outcome = Pipeline::OutcomeLoader.load(workspace: @workspace, run: run)
        adopt_outcome(outcome, switch: true)
      rescue StandardError => e
        set_flash(localize_error(e), :error)
      end

      def export_current_run
        unless @outcome
          set_flash(t("tui.results.toast.export_failed", message: "no investigation loaded"), :warn)
          return
        end
        written = Report::Exporter.new(catalog: @catalog).export(@outcome, formats: %w[md json], out_dir: @config.reports_dir)
        @outcome.reports = written if @outcome.respond_to?(:reports=)
        files = written.values.map { |path| File.basename(path) }.join(", ")
        set_flash(t("tui.results.toast.exported", files: files), :ok)
      rescue StandardError => e
        set_flash(t("tui.results.toast.export_failed", message: e.message), :error)
      end

      def export_selected_run
        run = selected_run
        unless run
          set_flash(t("tui.runs.toast.no_selection"), :warn)
          return
        end
        outcome = Pipeline::OutcomeLoader.load(workspace: @workspace, run: run)
        written = Report::Exporter.new(catalog: @catalog).export(outcome, formats: %w[md json], out_dir: @config.reports_dir)
        files = written.values.map { |path| File.basename(path) }.join(", ")
        set_flash(t("tui.runs.toast.exported", files: files), :ok)
      rescue StandardError => e
        set_flash(t("tui.runs.toast.export_failed", message: e.message), :error)
      end

      def copy_selected_link
        result = selected_result
        link = result ? result.primary_link.to_s : ""
        if link.empty?
          set_flash(t("tui.results.toast.no_link"), :warn)
          return
        end
        if Services::Clipboard.copy(link, env: @env)
          set_flash(t("tui.results.toast.copied"), :ok)
        else
          set_flash(t("tui.results.toast.copy_failed", message: "clipboard tool not found"), :error)
        end
      end

      # 切换到实时流且尚未抓取时启动后台线程；不阻塞 TUI 主循环。
      def ensure_live_feed!
        return if @live_paused || @live_refreshing
        return unless @live_last_refresh_mono.nil?

        refresh_live!
      end

      # 启动后台抓取实时流；测试可通过 live_fetcher 注入离线 payload 生成器。
      def refresh_live!(force: false)
        return if @live_refreshing
        return if @live_paused && !force

        @live_queue ||= Thread::Queue.new
        queue = @live_queue
        fetcher = @live_fetcher
        config = @config
        workspace = @workspace
        env = @env
        lang = @lang
        @live_refreshing = true
        @live_error = nil
        @dirty = true
        offline = @toggles[:offline] == true
        @live_thread = Thread.new do
          begin
            payload = if fetcher
                        fetcher.call
                      else
                        effective = config.with({ "network" => { "offline" => offline } }, env: env)
                        http = Services::HttpClient.new(config: effective, store: workspace, env: env)
                        Services::LiveFeed.fetch(http, lang: lang)
                      end
            queue << [:live_done, payload]
          rescue StandardError => e
            queue << [:live_error, e]
          end
        end
        nil
      end

      # 接收 LiveFeed 结果并刷新状态；供后台事件处理与测试直接调用。
      def adopt_live_payload(payload)
        data = payload.is_a?(Hash) ? payload : {}
        raw_items = data["items"] || data[:items] || []
        raw_sources = data["sources"] || data[:sources] || []
        @live_items = Array(raw_items).select { |item| item.is_a?(Hash) }.map { |item| item.transform_keys(&:to_s) }
        @live_sources = Array(raw_sources).select { |source| source.is_a?(Hash) }.map { |source| source.transform_keys(&:to_s) }
        @live_fetched_at = parse_live_time(data["fetched_at"] || data[:fetched_at])
        @live_last_refresh_mono = mono
        @live_refreshing = false
        @live_error = nil
        clamp_live_cursor!
        @dirty = true
        @live_items
      end

      def offline_mode?
        @toggles[:offline] == true
      end

      def live_filter
        LIVE_FILTERS[@live_filter_index] || "all"
      end

      def live_filtered_items
        filter = live_filter
        filter == "all" ? @live_items : @live_items.select { |item| item["category"].to_s == filter }
      end

      def selected_live_item
        live_filtered_items[@live_cursor]
      end

      def live_category_counts
        counts = Services::LiveFeed::CATEGORIES.each_with_object({}) { |category, memo| memo[category] = 0 }
        @live_items.each do |item|
          category = item["category"].to_s
          counts[category] = counts[category].to_i + 1 if counts.key?(category)
        end
        counts
      end

      def live_source_online_count
        @live_sources.count { |source| %w[ok empty].include?(source["status"].to_s) }
      end

      def live_next_refresh_seconds
        return nil if @live_paused || @live_last_refresh_mono.nil?

        [LIVE_REFRESH_SECONDS - (mono - @live_last_refresh_mono), 0].max
      end

      private

      def normalize_key(key)
        case key
        when "\e[A", "\eOA" then :up
        when "\e[B", "\eOB" then :down
        when "\e[C", "\eOC" then :right
        when "\e[D", "\eOD" then :left
        when "\e[5~" then :pgup
        when "\e[6~" then :pgdn
        when "\e[H", "\e[1~", "\eOH" then :home
        when "\e[F", "\e[4~", "\eOF" then :end
        when "\e[Z" then :shift_tab
        when "\t" then :tab
        when "\r", "\n" then :enter
        when "\e" then :esc
        when "\x7f", "\b" then :backspace
        when "\e[3~" then :delete
        when "\x12" then :ctrl_r
        when "\x03" then :ctrl_c
        else key
        end
      end

      def printable?(raw)
        raw.is_a?(String) && !raw.empty? && !raw.start_with?("\e") &&
          raw.each_char.all? { |char| char.ord >= 32 && char != "\x7f" }
      end

      def handle_edit_key(key, raw)
        case key
        when :esc
          @editing = nil
          @settings_editing = nil
          @edit_buffer = +""
          @edit_cursor = 0
        when :enter
          @settings_editing ? commit_settings_edit : commit_form_edit
        when :backspace
          if @edit_cursor.positive?
            @edit_buffer = @edit_buffer.chars.tap { |chars| chars.delete_at(@edit_cursor - 1) }.join
            @edit_cursor -= 1
          end
        when :delete
          chars = @edit_buffer.chars
          chars.delete_at(@edit_cursor) if @edit_cursor < chars.length
          @edit_buffer = chars.join
        when :left
          @edit_cursor = [@edit_cursor - 1, 0].max
        when :right
          @edit_cursor = [@edit_cursor + 1, @edit_buffer.chars.length].min
        when :home
          @edit_cursor = 0
        when :end
          @edit_cursor = @edit_buffer.chars.length
        else
          if printable?(raw)
            chars = @edit_buffer.chars
            chars.insert(@edit_cursor, raw)
            @edit_buffer = chars.join
            @edit_cursor += raw.length
          end
        end
      end

      def commit_form_edit
        return if @editing.nil?

        @form_inputs[@editing] = @edit_buffer.strip
        @editing = nil
        @edit_buffer = +""
        @edit_cursor = 0
      end

      def commit_settings_edit
        item = SETTINGS_ITEMS.find { |entry| entry[:key] == @settings_editing }
        return clear_edit unless item

        raw = @edit_buffer.strip
        case item[:kind]
        when :text
          if raw.empty?
            save_setting(item[:config_key], nil)
          else
            begin
              Services::Proxy.parse(raw)
            rescue ArgumentError => e
              set_flash(t("tui.settings.invalid", message: e.message), :error)
              return
            end
            save_setting(item[:config_key], raw)
          end
        when :int
          begin
            value = Integer(raw, 10)
          rescue ArgumentError
            set_flash(t("tui.settings.invalid", message: raw), :error)
            return
          end
          return set_flash(t("tui.settings.invalid", message: raw), :error) unless value.between?(item[:min], item[:max])

          save_setting(item[:config_key], value)
        when :float
          begin
            value = Float(raw)
          rescue ArgumentError
            set_flash(t("tui.settings.invalid", message: raw), :error)
            return
          end
          return set_flash(t("tui.settings.invalid", message: raw), :error) unless value.between?(item[:min], item[:max])

          save_setting(item[:config_key], value.round(1))
        else
          clear_edit
        end
      end

      def clear_edit
        @editing = nil
        @settings_editing = nil
        @edit_buffer = +""
        @edit_cursor = 0
      end

      def save_setting(key, value)
        @config.set!(key, value)
        @config.save!
        clear_edit
        set_flash(t("tui.settings.saved"), :ok)
      rescue ConfigError => e
        set_flash(t("tui.settings.invalid", message: e.message), :error)
      end

      def handle_scan_key(key, raw)
        if @scanning
          cancel_scan if key == :esc
          return
        end
        case key
        when :up then @form_cursor = (@form_cursor - 1) % FORM_ITEM_COUNT
        when :down then @form_cursor = (@form_cursor + 1) % FORM_ITEM_COUNT
        when :left
          @category_cursor = (@category_cursor - 1) % @categories.length if @form_cursor == FORM_CATEGORIES_INDEX
        when :right
          @category_cursor = (@category_cursor + 1) % @categories.length if @form_cursor == FORM_CATEGORIES_INDEX
        when :enter
          activate_form_item
        when " "
          if @form_cursor == FORM_CATEGORIES_INDEX
            toggle_category(@category_cursor)
          elsif FORM_TOGGLES.key?(@form_cursor)
            toggle_form_option(FORM_TOGGLES[@form_cursor])
          end
        when :ctrl_r
          start_scan
        else
          # 在文本字段上直接键入可进入编辑并把该字符写入缓冲，减少一次 Enter。
          if @form_cursor < FORM_FIELDS.length && printable?(raw)
            begin_form_edit(FORM_FIELDS[@form_cursor])
            @edit_buffer = raw
            @edit_cursor = raw.length
          end
        end
      end

      def activate_form_item
        if @form_cursor < FORM_FIELDS.length
          begin_form_edit(FORM_FIELDS[@form_cursor])
        elsif @form_cursor == FORM_CATEGORIES_INDEX
          toggle_category(@category_cursor)
        elsif FORM_TOGGLES.key?(@form_cursor)
          toggle_form_option(FORM_TOGGLES[@form_cursor])
        elsif @form_cursor == FORM_RUN_INDEX
          start_scan
        end
      end

      def toggle_form_option(key)
        @toggles[key] = !@toggles[key]
        set_flash(t("tui.scan.toast.offline_mode"), :warn) if key == :offline && @toggles[:offline]
      end

      def begin_form_edit(field)
        @editing = field
        @edit_buffer = @form_inputs[field].to_s.dup
        @edit_cursor = @edit_buffer.chars.length
      end

      def toggle_category(index)
        category = CATEGORIES[index]
        if @categories.include?(category)
          @categories.delete(category)
        else
          @categories << category
          @categories.sort_by! { |item| CATEGORIES.index(item) }
        end
      end

      def handle_results_key(key)
        case key
        when "/"
          start_result_search if @outcome
          return
        when "s"
          cycle_result_sort
          return
        when "e"
          export_current_run
          return
        when :esc
          clear_result_query
          return
        end

        list = filtered_results
        # 空筛选（例如 SKIPPED）时仍允许用 f 继续切换筛选，否则用户会被困在空列表里。
        return if list.empty? && !%i[pgup pgdn].include?(key) && key != "f"

        case key
        when :up, "k"
          if @result_cursor.positive?
            @result_cursor -= 1
            @detail_scroll = 0
          end
        when :down, "j"
          if @result_cursor < list.length - 1
            @result_cursor += 1
            @detail_scroll = 0
          end
        when :home
          @result_cursor = 0
          @detail_scroll = 0
        when :end
          @result_cursor = [list.length - 1, 0].max
          @detail_scroll = 0
        when :pgup
          @detail_scroll = [@detail_scroll - 8, 0].max
        when :pgdn
          @detail_scroll += 8
        when "f"
          @filter_index = (@filter_index + 1) % STATUS_FILTERS.length
          @result_cursor = 0
          @detail_scroll = 0
        when "y"
          copy_selected_link
        end
      end

      # 进入结果搜索：把已有搜索词放进编辑缓冲并定位到末尾；输入时实时过滤结果列表。
      def start_result_search
        @searching = true
        @search_buffer = @result_query.to_s.dup
        @search_cursor = @search_buffer.chars.length
      end

      def handle_search_key(key, raw)
        changed = false
        case key
        when :esc
          @searching = false
          @search_buffer = +""
          @search_cursor = 0
        when :enter
          @result_query = @search_buffer.to_s.strip
          @searching = false
          @search_buffer = +""
          @search_cursor = 0
          @result_cursor = 0
          @detail_scroll = 0
        when :backspace
          if @search_cursor.positive?
            @search_buffer = @search_buffer.chars.tap { |chars| chars.delete_at(@search_cursor - 1) }.join
            @search_cursor -= 1
            changed = true
          end
        when :delete
          chars = @search_buffer.chars
          if @search_cursor < chars.length
            chars.delete_at(@search_cursor)
            @search_buffer = chars.join
            changed = true
          end
        when :left
          @search_cursor = [@search_cursor - 1, 0].max
        when :right
          @search_cursor = [@search_cursor + 1, @search_buffer.chars.length].min
        when :home
          @search_cursor = 0
        when :end
          @search_cursor = @search_buffer.chars.length
        else
          if printable?(raw)
            chars = @search_buffer.chars
            chars.insert(@search_cursor, raw)
            @search_buffer = chars.join
            @search_cursor += raw.to_s.length
            changed = true
          end
        end
        if changed
          @result_cursor = 0
          @detail_scroll = 0
        end
      end

      def clear_result_query
        return if @result_query.to_s.empty? && !@searching

        @result_query = ""
        @search_buffer = +""
        @search_cursor = 0
        @searching = false
        @result_cursor = 0
        @detail_scroll = 0
      end

      def cycle_result_sort
        @result_sort_index = (@result_sort_index + 1) % RESULT_SORTS.length
        @result_cursor = 0
        @detail_scroll = 0
        sort_key = RESULT_SORTS[@result_sort_index]
        set_flash(t("tui.results.sort.changed", sort: t("tui.results.sort.#{sort_key}")), :ok)
      end

      def handle_graph_key(key)
        case key
        when :up, "k"
          @graph_cursor = [@graph_cursor - 1, 0].max
          @graph_scroll = 0
        when :down, "j"
          @graph_cursor = [@graph_cursor + 1, [graph_visible_nodes.length - 1, 0].max].min
          @graph_scroll = 0
        when :home
          @graph_cursor = 0
          @graph_scroll = 0
        when :end
          @graph_cursor = [graph_visible_nodes.length - 1, 0].max
          @graph_scroll = 0
        when :pgup then @graph_scroll = [@graph_scroll - 5, 0].max
        when :pgdn then @graph_scroll += 5
        end
      end

      def handle_runs_key(key)
        case key
        when :up, "k" then @run_cursor = [@run_cursor - 1, 0].max
        when :down, "j" then @run_cursor = [@run_cursor + 1, [@runs.length - 1, 0].max].min
        when :home then @run_cursor = 0
        when :end then @run_cursor = [@runs.length - 1, 0].max
        when :enter then load_selected_run
        when "e" then export_selected_run
        end
      end

      def handle_catalog_key(key)
        count = catalog_categories.length
        return if count.zero?

        case key
        when :up, "k"
          @catalog_cursor = [@catalog_cursor - 1, 0].max
          @catalog_tool_scroll = 0
        when :down, "j"
          @catalog_cursor = [@catalog_cursor + 1, count - 1].min
          @catalog_tool_scroll = 0
        when :pgup
          @catalog_tool_scroll = [@catalog_tool_scroll - 3, 0].max
        when :pgdn
          @catalog_tool_scroll = [@catalog_tool_scroll + 3, [selected_category_tools.length - 1, 0].max].min
        when :home
          @catalog_cursor = 0
          @catalog_tool_scroll = 0
        when :end
          @catalog_cursor = count - 1
          @catalog_tool_scroll = 0
        end
      end

      def handle_settings_key(key)
        item = SETTINGS_ITEMS[@settings_cursor]
        case key
        when :up, "k" then @settings_cursor = [@settings_cursor - 1, 0].max
        when :down, "j" then @settings_cursor = [@settings_cursor + 1, SETTINGS_ITEMS.length - 1].min
        when :enter
          activate_setting(item)
        when :left then adjust_setting(item, -1)
        when :right then adjust_setting(item, 1)
        when " "
          toggle_setting(item) if item[:kind] == :bool
        end
      end

      def activate_setting(item)
        case item[:kind]
        when :language
          toggle_language
        when :text
          @settings_editing = item[:key]
          @edit_buffer = @config.proxy.to_s.dup
          @edit_cursor = @edit_buffer.chars.length
        when :int, :float
          @settings_editing = item[:key]
          @edit_buffer = @config.get(item[:config_key]).to_s
          @edit_cursor = @edit_buffer.chars.length
        when :bool
          toggle_setting(item)
        when :theme
          cycle_theme(1)
        when :readonly
          set_flash(t("tui.settings.readonly"), :info)
        end
      end

      def toggle_language
        new_lang = @lang == "zh" ? "en" : "zh"
        @config.language = new_lang
        @config.set_language!(new_lang)
        @lang = new_lang
        set_flash(t("tui.settings.language_changed"), :ok)
      rescue ConfigError => e
        set_flash(t("tui.settings.invalid", message: e.message), :error)
      end

      def toggle_setting(item)
        current = @config.get(item[:config_key]) == true
        @config.set!(item[:config_key], !current)
        @config.save!
        @toggles[item[:toggle]] = !current if item[:toggle]
        set_flash(t("tui.settings.saved"), :ok)
      rescue ConfigError => e
        set_flash(t("tui.settings.invalid", message: e.message), :error)
      end

      def adjust_setting(item, direction)
        case item[:kind]
        when :language
          toggle_language
        when :int, :float
          current = @config.get(item[:config_key])
          value = current + (item[:step] * direction)
          value = value.clamp(item[:min], item[:max])
          value = value.round(1) if item[:kind] == :float
          save_setting(item[:config_key], value)
        when :bool
          toggle_setting(item)
        when :theme
          cycle_theme(direction)
        when :readonly
          set_flash(t("tui.settings.readonly"), :info)
        end
      end

      # 在 Config::THEMES 中循环切换配色并立即保存；下一次渲染自动使用新主题。
      def cycle_theme(direction)
        themes = Config::THEMES
        current = @config.get("ui.theme").to_s
        index = themes.index(current) || 0
        chosen = themes[(index + direction) % themes.length]
        @config.set!("ui.theme", chosen)
        @config.save!
        set_flash(t("tui.settings.theme_changed", theme: t("tui.themes.#{chosen}")), :ok)
      rescue ConfigError => e
        set_flash(t("tui.settings.invalid", message: e.message), :error)
      end

      def handle_live_key(key)
        case key
        when "r"
          refresh_live!(force: true)
          if offline_mode?
            set_flash(t("tui.live.toast.offline_cached_only"), :warn)
          else
            set_flash(t("tui.live.toast.refreshing"), :info)
          end
          return
        when "o"
          toggle_live_offline
          return
        when " "
          toggle_live_pause
          return
        when "f"
          cycle_live_filter
          return
        end

        items = live_filtered_items
        return if items.empty?

        case key
        when :up, "k" then @live_cursor = [@live_cursor - 1, 0].max
        when :down, "j" then @live_cursor = [@live_cursor + 1, items.length - 1].min
        when :home then @live_cursor = 0
        when :end then @live_cursor = items.length - 1
        when :pgup then @live_cursor = [@live_cursor - 8, 0].max
        when :pgdn then @live_cursor = [@live_cursor + 8, items.length - 1].min
        when :enter, "y" then copy_selected_live_link
        end
      end

      def toggle_live_offline
        new_state = !offline_mode?
        @config.set!("network.offline", new_state)
        @config.save!
        @toggles[:offline] = new_state
        @live_error = nil
        if new_state
          set_flash(t("tui.live.toast.offline_on"), :warn)
        else
          @live_last_refresh_mono = nil
          refresh_live!(force: true)
          set_flash(t("tui.live.toast.offline_off"), :info)
        end
        @dirty = true
      rescue ConfigError => e
        set_flash(t("tui.settings.invalid", message: e.message), :error)
      end

      def cycle_live_filter
        @live_filter_index = (@live_filter_index + 1) % LIVE_FILTERS.length
        @live_cursor = 0
        @dirty = true
      end

      def toggle_live_pause
        @live_paused = !@live_paused
        if @live_paused
          set_flash(t("tui.live.toast.paused"), :warn)
        else
          set_flash(t("tui.live.toast.resumed"), :ok)
          stale = @live_last_refresh_mono.nil? || (mono - @live_last_refresh_mono >= LIVE_REFRESH_SECONDS)
          refresh_live! if stale
        end
        @dirty = true
      end

      def copy_selected_live_link
        item = selected_live_item
        link = item ? item["url"].to_s : ""
        if link.empty?
          set_flash(t("tui.live.toast.no_link"), :warn)
          return
        end
        if Services::Clipboard.copy(link, env: @env)
          set_flash(t("tui.live.toast.copied"), :ok)
        else
          set_flash(t("tui.live.toast.copy_failed", message: "clipboard tool not found"), :error)
        end
      end

      def clamp_live_cursor!
        length = live_filtered_items.length
        @live_cursor = length.zero? ? 0 : [[@live_cursor, length - 1].min, 0].max
      end

      def parse_live_time(value)
        return Time.now.utc if value.nil? || value.to_s.strip.empty?

        Time.iso8601(value.to_s).utc
      rescue ArgumentError
        Time.now.utc
      end

      def drain_live_queue!
        return unless @live_queue

        loop do
          event = begin
            @live_queue.pop(true)
          rescue ThreadError
            nil
          end
          break if event.nil?

          handle_live_event(event)
        end
      end

      def handle_live_event(event)
        type, payload = event
        case type
        when :live_done
          adopt_live_payload(payload)
        when :live_error
          @live_refreshing = false
          @live_error = payload.respond_to?(:message) ? payload.message : payload.to_s
          @live_last_refresh_mono = mono
          @dirty = true
        end
      end

      def localize_error(error)
        case error
        when InvalidSeedError
          t("error.seed.invalid", field: error.field, value: error.value)
        when ScopeError
          t("error.scope.#{error.code}", value: error.value)
        when InvalidCategoryError
          t("error.category.unknown", category: error.category, valid: Collectors::CATEGORIES.join(", "))
        when NoMatchingCollectorsError
          t("error.no_collectors")
        when ConfigError
          t("error.config", message: error.message)
        when ManifestError
          t("error.manifest", message: error.message)
        else
          error.message
        end
      end
    end
  end
end
