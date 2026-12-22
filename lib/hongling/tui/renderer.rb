# frozen_string_literal: true

require "json"
require "stringio"
require "time"

module HongLing
  module TUI
    # 全屏 TUI 渲染器：把 Model 的当前状态画成固定宽高的字符帧。
    #
    # 视觉语言：深墨色背景、猩红强调、金色高亮、青色辅助；卡片带圆角边框与内边距，
    # 状态颜色保持语义（FOUND 绿、GATED_MANUAL 琥珀、NOT_FOUND 灰、ERROR 红）。
    # 所有行最终都套上整行背景色，保证终端窗口任何位置都不会露出默认底色；
    # 宽度计算复用 UI::Theme 的东亚宽字符与 ANSI 安全截断逻辑。
    class Renderer
      BG = "#050607"
      SURFACE = "#0B0D0F"
      SURFACE_ALT = "#111417"
      SELECTED_BG = "#2A0B10"
      BORDER = "#35272A"
      TEXT = "#F3EFE7"
      MUTED = "#8C9097"
      DIM = "#4A4F56"
      RED = "#FF1F3D"
      GOLD = "#E5C15A"
      CYAN = "#57D3E0"
      GREEN = "#58F08A"
      AMBER = "#FFB020"
      ERROR_RED = "#FF5555"
      VIOLET = "#B58CFF"
      BLUE = "#6FB7FF"
      PINK = "#FF6B9D"
      ORANGE = "#FF7A3D"
      RESET = "\e[0m"
      THEME_NAMES = Config::THEMES

      # 主题调色板：键为默认配色里的基础色值，值为该主题替换后的真彩色值。
      THEME_COLORS = {
        "crimson" => {},
        "matrix" => {
          "#050607" => "#020503", "#0B0D0F" => "#041008", "#111417" => "#07150C", "#2A0B10" => "#0A2A15",
          "#35272A" => "#184A2D", "#F3EFE7" => "#D8FFE4", "#8C9097" => "#5E9E75", "#4A4F56" => "#2E6A45",
          "#FF1F3D" => "#2BFF6A", "#E5C15A" => "#9DFFB8", "#57D3E0" => "#45FFE1", "#58F08A" => "#5CFF8A",
          "#FFB020" => "#C8FF3D", "#FF5555" => "#FF5C7A", "#B58CFF" => "#86FFB5", "#6FB7FF" => "#5CFFD8",
          "#FF6B9D" => "#9DFF6A", "#FF7A3D" => "#D4FF4A", "#334155" => "#123B25", "#475569" => "#1B4A33",
          "#34D399" => "#3DFF9A", "#A3E635" => "#8CFF3C", "#3A465C" => "#1F5A3A"
        },
        "amber" => {
          "#050607" => "#070502", "#0B0D0F" => "#0E0B03", "#111417" => "#151006", "#2A0B10" => "#2A1C05",
          "#35272A" => "#4A3614", "#F3EFE7" => "#FFE9B8", "#8C9097" => "#B7925A", "#4A4F56" => "#6E5632",
          "#FF1F3D" => "#FFB000", "#E5C15A" => "#FFD166", "#57D3E0" => "#FFE08A", "#58F08A" => "#FFD166",
          "#FFB020" => "#FF9F1C", "#FF5555" => "#FF5A36", "#B58CFF" => "#E0A458", "#6FB7FF" => "#FFC857",
          "#FF6B9D" => "#FF8C42", "#FF7A3D" => "#FF7A2F", "#334155" => "#3A2C14", "#475569" => "#4A3A1A",
          "#34D399" => "#FFD166", "#A3E635" => "#FFE08A", "#3A465C" => "#4A3A1A"
        },
        "ice" => {
          "#050607" => "#03070D", "#0B0D0F" => "#06101B", "#111417" => "#0A1726", "#2A0B10" => "#0E2A3E",
          "#35272A" => "#1E4258", "#F3EFE7" => "#E6F7FF", "#8C9097" => "#7EA6BC", "#4A4F56" => "#41627A",
          "#FF1F3D" => "#FF4D7D", "#E5C15A" => "#8BE9FD", "#57D3E0" => "#5DE4FF", "#58F08A" => "#5CFFC7",
          "#FFB020" => "#FFD166", "#FF5555" => "#FF5C7A", "#B58CFF" => "#B8A1FF", "#6FB7FF" => "#6FB7FF",
          "#FF6B9D" => "#FF8FC7", "#FF7A3D" => "#FFA45C", "#334155" => "#183246", "#475569" => "#254A64",
          "#34D399" => "#5CFFC7", "#A3E635" => "#9BF6FF", "#3A465C" => "#244A63"
        },
        "mono" => {
          "#050607" => "#000000", "#0B0D0F" => "#0A0A0A", "#111417" => "#141414", "#2A0B10" => "#2A2A2A",
          "#35272A" => "#3D3D3D", "#F3EFE7" => "#F5F5F5", "#8C9097" => "#9B9B9B", "#4A4F56" => "#555555",
          "#FF1F3D" => "#FFFFFF", "#E5C15A" => "#E8E8E8", "#57D3E0" => "#C8C8C8", "#58F08A" => "#FFFFFF",
          "#FFB020" => "#D0D0D0", "#FF5555" => "#FFFFFF", "#B58CFF" => "#D8D8D8", "#6FB7FF" => "#D8D8D8",
          "#FF6B9D" => "#E0E0E0", "#FF7A3D" => "#C0C0C0", "#334155" => "#262626", "#475569" => "#333333",
          "#34D399" => "#DCDCDC", "#A3E635" => "#EEEEEE", "#3A465C" => "#4A4A4A"
        }
      }.freeze

      # 动态布局阈值：≥ 96×28 使用完整双栏；72～95 列且高度 ≥ 28 行时使用精简页头的
      # 自适应布局（扫描/历史/目录保持双栏，结果与关系图按页签改为全宽上下堆叠，避免窄双栏截断）；
      # 更窄或高度不足 28 行退回紧凑单栏；< 36×10 输出极简信息帧。
      MIN_COLS = 72
      MIN_ROWS = 28
      WIDE_COLS = 96
      COMPACT_MIN_COLS = 36
      COMPACT_MIN_ROWS = 10
      STACKED_TABS = %i[results graph live].freeze
      LIVE_CATEGORY_COLORS = {
        "all" => GOLD, "world" => GREEN, "cyber" => PINK, "tech" => CYAN, "quake" => AMBER
      }.freeze
      LIVE_CATEGORY_ICONS = { "all" => "◈", "world" => "◉", "cyber" => "◆", "tech" => "▲", "quake" => "≋" }.freeze
      LIVE_SOURCE_STATUS_COLORS = {
        "ok" => GREEN, "empty" => MUTED, "gated" => AMBER, "offline" => AMBER, "error" => ERROR_RED
      }.freeze
      LIVE_SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏].freeze

      STATUS_COLORS = {
        "FOUND" => [GREEN, :solid], "GATED_MANUAL" => [AMBER, :solid], "NOT_FOUND" => ["#334155", :solid],
        "ERROR" => [ERROR_RED, :solid], "SKIPPED" => ["#475569", :solid]
      }.freeze
      NODE_COLORS = {
        "Username" => GOLD, "Profile" => CYAN, "Domain" => "#34D399", "Subdomain" => BLUE,
        "IP" => VIOLET, "ASN" => ORANGE, "Repo" => "#A3E635", "Org" => PINK, "Phone" => RED
      }.freeze

      attr_reader :model, :cols, :rows

      def initialize(model, cols: nil, rows: nil, color: true)
        @model = model
        @cols = cols || model.cols
        @rows = rows || model.rows
        @color = color
        @theme_helper = UI::Theme.new(io: StringIO.new, color: color, unicode: true)
        requested_theme = @model.config.respond_to?(:ui) && @model.config.ui.is_a?(Hash) ? @model.config.ui["theme"].to_s : "crimson"
        @theme_name = THEME_NAMES.include?(requested_theme) ? requested_theme : "crimson"
        @bg_code = bg_code(BG)
      end

      # 按窗口尺寸与当前页签动态选择布局：
      # :minimal → :compact → :stacked（结果/关系图在中等宽度下全宽堆叠）→ :wide。
      def layout_mode
        return :minimal if @cols < COMPACT_MIN_COLS || @rows < COMPACT_MIN_ROWS
        return :compact if @cols < MIN_COLS || @rows < MIN_ROWS
        return :stacked if @cols < WIDE_COLS && STACKED_TABS.include?(@model.tab)

        :wide
      end

      def render
        case layout_mode
        when :minimal then render_minimal
        when :compact then render_compact
        when :stacked then render_stacked
        else render_wide
        end
      end

      def render_wide
        header = render_header
        footer = render_footer
        body_h = @rows - 4
        body = @model.help_open ? render_help(body_h) : render_tab(body_h)
        body = body.first(body_h)
        body += [""] * (body_h - body.length)
        lines = header + body + [footer]
        # 统一按终端列数补齐/裁剪每一行，空白行也拥有完整背景，保证整帧严格为 cols×rows。
        lines.first(@rows).map { |line| paint_frame_line(fit(line.to_s, @cols)) }.join("\r\n")
      end

      # 中等宽度（72～95 列）的结果/关系图使用三行精简页头 + 全宽上下堆叠内容：
      # 列表/图表与详情不再挤在 28～40 列的窄栏里，同时保留全部 1～7 号页签。
      def render_stacked
        header = render_header
        footer = render_footer
        body_h = [@rows - header.length - 1, 1].max
        body = if @model.help_open
                 render_help(body_h)
               else
                 case @model.tab
                 when :results then render_results_compact(body_h)
                 when :graph then render_graph_compact(body_h)
                 when :live then render_live_compact(body_h)
                 else render_tab(body_h)
                 end
               end
        body = body.first(body_h)
        body += [""] * (body_h - body.length)
        lines = header + body + [footer]
        lines.first(@rows).map { |line| paint_frame_line(fit(line.to_s, @cols)) }.join("\r\n")
      end

      # 单栏自适应布局：终端宽度或高度小于完整双栏布局阈值时使用，保证窄屏/小窗口仍然可操作。
      def render_compact
        header = render_header_compact
        footer = render_footer
        body_h = [@rows - header.length - 1, 1].max
        body = @model.help_open ? render_help(body_h) : render_compact_tab(body_h)
        body = body.first(body_h)
        body += [""] * (body_h - body.length)
        lines = header + body + [footer]
        lines.first(@rows).map { |line| paint_frame_line(fit(line.to_s, @cols)) }.join("\r\n")
      end

      # 极端小窗口（列数 < 36 或行数 < 10）的极简信息行，不再显示硬性“窗口过小”错误。
      def render_minimal
        tab_label = t("tui.tab.#{@model.tab}")
        mode = @model.toggles[:offline] ? t("tui.pill.offline") : t("tui.pill.live")
        mode_color = @model.toggles[:offline] ? AMBER : GREEN
        lines = []
        lines << "#{sgr('▌▌', fg: RED, bold: true)} #{sgr('红绫', fg: GOLD, bold: true)} #{sgr('//', fg: RED, bold: true)} #{sgr('HONGLING', fg: TEXT, bold: true)}"
        lines << "#{sgr('▌ ', fg: RED, bold: true)}#{sgr(tab_label, fg: TEXT, bold: true)}  #{sgr("● #{mode}", fg: mode_color)}"
        if @rows > 2
          summary = minimal_summary
          lines << sgr(summary, fg: TEXT) unless summary.empty?
        end
        lines = lines.first([@rows - 1, 1].max)
        lines << sgr(t("tui.footer.#{@model.tab}"), fg: MUTED) if @rows > lines.length
        lines += [""] * [@rows - lines.length, 0].max
        lines.first(@rows).map { |line| paint_frame_line(fit(line.to_s, @cols)) }.join("\r\n")
      end

      def minimal_summary
        case @model.tab
        when :results
          return t("tui.results.empty_title") unless @model.outcome

          counts = @model.outcome.counts
          "#{status_label('FOUND')} #{counts['found']} · #{status_label('GATED_MANUAL')} #{counts['gated_manual']} · #{counts['total']} total"
        when :graph
          return t("tui.graph.empty_title") unless @model.outcome

          t("tui.graph.nodes_total", count: @model.outcome.graph.nodes.size)
        when :scan
          @model.scanning ? t("tui.scan.progress.title") : t("tui.scan.form_title")
        when :live
          t("tui.live.minimal", count: @model.live_items.length)
        else
          ""
        end
      end

      def render_header_compact
        brand = "#{sgr('▌▌▌▌▌', fg: RED, bold: true)} #{sgr('红绫', fg: GOLD, bold: true)} #{sgr('//', fg: RED, bold: true)} #{sgr('HONGLING', fg: TEXT, bold: true)}"
        mode = @model.toggles[:offline] ? t("tui.pill.offline") : t("tui.pill.live")
        mode_color = @model.toggles[:offline] ? AMBER : GREEN
        right = "#{sgr('●', fg: mode_color, bold: true)} #{sgr(mode, fg: MUTED)}"
        line1 = left_right(brand, right, @cols)
        active_index = @model.tabs.index(@model.tab) || 0
        label = "#{active_index + 1} #{t("tui.tab.#{@model.tab}")}"
        left = sgr("▌ #{label}", fg: TEXT, bg: RED, bold: true)
        line2 = left_right(left, sgr(t("tui.compact.tab_hint"), fg: MUTED), @cols)
        [line1, line2]
      end

      def render_compact_tab(body_h)
        case @model.tab
        when :scan then render_scan_compact(body_h)
        when :results then render_results_compact(body_h)
        when :graph then render_graph_compact(body_h)
        when :runs then render_runs_compact(body_h)
        when :catalog then render_catalog_compact(body_h)
        when :settings then render_settings(body_h)
        when :live then render_live_compact(body_h)
        else blank_lines(body_h)
        end
      end

      def render_scan_compact(body_h)
        return progress_box(body_h, @cols) if @model.scanning

        inner_w = @cols - 4
        entries = compact_form_entries(inner_w)
        hint_lines = wrap_text(t("tui.scan.hint"), inner_w)
        natural_h = entries.length + 1 + hint_lines.length
        # 高而窄的屏幕（如竖屏 Termux）在表单下方增加范围与工作区信息卡，避免整屏大片空白；
        # 高度不足以完整显示表单时仍使用滚动表单，保持焦点控件可见。
        if body_h >= natural_h + 2 + 8
          form_lines = build_compact_form_lines(inner_w, natural_h)
          form_h = form_lines.length + 2
          info_h = body_h - form_h - 1
          info_lines = compact_scan_info_lines(inner_w, [info_h - 2, 1].max)
          out = box(title: t("tui.scan.form_title"), width: @cols, height: form_h, lines: form_lines, active: true, bg: SURFACE)
          out << ""
          out.concat(box(title: t("tui.scan.compact_context_title"), width: @cols, height: info_h, lines: info_lines, bg: SURFACE))
          return out.first(body_h)
        end

        inner_h = [body_h - 2, 1].max
        lines = build_compact_form_lines(inner_w, inner_h)
        box(title: t("tui.scan.form_title"), width: @cols, height: body_h, lines: lines, active: true, bg: SURFACE)
      end

      def compact_form_entries(inner_w)
        label_w = [18, [inner_w / 3, 8].max].max
        entries = []
        Model::FORM_FIELDS.each_with_index { |field, index| entries << [form_field_line(field, index, inner_w, label_w), index] }
        form_category_lines(inner_w).each { |line| entries << [line, Model::FORM_CATEGORIES_INDEX] }
        Model::FORM_TOGGLES.each { |slot, key| entries << [form_toggle_line(slot, key, inner_w), slot] }
        entries << [form_run_line(inner_w), FORM_RUN_INDEX]
        entries
      end

      def build_compact_form_lines(inner_w, max_h)
        entries = compact_form_entries(inner_w)
        focus = entries.index { |_line, owner| owner == @model.form_cursor } || 0
        if entries.length <= max_h
          lines = entries.map(&:first)
          hint_lines = wrap_text(t("tui.scan.hint"), inner_w).map { |part| fit(sgr(part, fg: MUTED), inner_w) }
          available = max_h - lines.length
          if available >= 2
            lines << ""
            lines.concat(hint_lines.first(available - 1))
          end
          return lines.first(max_h)
        end
        start = [[focus - max_h / 2, 0].max, [entries.length - max_h, 0].max].min
        entries[start, max_h].to_a.map(&:first)
      end

      # 竖屏紧凑布局下的范围与工作区摘要：把安全边界与关键统计压缩成几行可读提示。
      def compact_scan_info_lines(inner_w, max_h)
        lines = []
        [1, 2, 3].each do |index|
          wrap_text(t("tui.scan.side.scope_#{index}"), [inner_w - 4, 1].max).each_with_index do |part, idx|
            prefix = idx.zero? ? "◆ " : "  "
            lines << sgr("#{prefix}#{part}", fg: TEXT)
          end
        end
        lines << ""
        proxy = @model.config.proxy ? @model.config.proxy.to_s : t("tui.scan.side.proxy_none")
        pairs = [
          [t("tui.scan.side.cached"), "#{@model.stats[:cache_entries].to_i} (#{format_bytes(@model.stats[:cache_bytes].to_i)})"],
          [t("tui.scan.side.runs"), @model.stats[:runs].to_i.to_s],
          [t("tui.scan.side.global_sites"), (@model.manifest ? @model.manifest.size : "—").to_s],
          [t("tui.scan.side.cn_platforms"), @model.cn_platforms.length.to_s],
          [t("tui.scan.side.framework_tools"), (@model.catalog ? @model.catalog.tools.length : "—").to_s],
          [t("tui.scan.side.proxy"), proxy]
        ]
        pairs.each do |label, value|
          wrap_text("#{label}: #{value}", [inner_w - 2, 1].max).each { |part| lines << sgr("  #{part}", fg: MUTED) }
        end
        lines.first(max_h)
      end

      def render_results_compact(body_h)
        outcome = @model.outcome
        return empty_state(body_h, "tui.results.empty_title", "tui.results.empty_body", "tui.results.empty_hint") unless outcome

        counts = outcome.counts
        list = @model.filtered_results
        misses = @model.offline_cache_miss_count(outcome)
        filter = filter_label(Model::STATUS_FILTERS[@model.filter_index])
        fixed = []
        fixed << fit(" #{sgr(t('tui.results.header.filter'), fg: MUTED)} #{sgr("‹ #{filter} ›", fg: CYAN, bold: true)}  #{sgr(t('tui.results.count', shown: list.length, total: outcome.results.length), fg: MUTED)}", @cols)
        # 紧凑布局按终端宽度自动换行状态摘要，50 列手机终端不再把错误/跳过计数截成省略号。
        summary_chip_lines([@cols - 2, 10].max, counts, offline_misses: misses, short: true).each do |line|
          fixed << fit(" #{line}", @cols)
        end
        if results_search_active?
          fixed << results_toolbar_line(@cols)
        elsif misses.positive? && body_h - fixed.length >= 8
          fixed << fit(" ⚠ #{sgr(t('tui.results.offline_notice', count: misses), fg: AMBER, bold: true)}", @cols)
        else
          fixed << results_toolbar_line(@cols)
        end
        remaining = body_h - fixed.length
        return fixed.first(body_h) if remaining < 4

        # 列表较短时按实际行数收缩列表卡片，把剩余高度交给详情面板；结果很多时最多占 55%，
        # 保证详情面板在手机竖屏上始终可见（至少 5 行）而不是把整屏都留给列表。
        detail_h = 0
        list_h = remaining
        if remaining >= 12
          max_list_h = [[(remaining * 0.55).round, 5].max, remaining - 6].min
          desired_list_h = [list.length + 2, 5].max
          list_h = [desired_list_h, max_list_h].min
          detail_h = remaining - 1 - list_h
        end
        list_h = [list_h, 3].max
        list_inner_h = [list_h - 2, 1].max
        list_lines = []
        if list.empty?
          list_lines << ""
          empty_text = if results_search_active?
                         t("tui.results.search.no_matches", query: results_search_text)
                       else
                         t("tui.sites.none")
                       end
          list_lines << sgr(center_text(empty_text, [@cols - 4, 1].max), fg: MUTED)
        else
          start = window_start(@model.result_cursor, list.length, list_inner_h)
          list[start, list_inner_h].to_a.each_with_index do |result, offset|
            selected = start + offset == @model.result_cursor
            list_lines << result_row(result, selected, @cols - 4)
          end
        end
        out = fixed + box(title: t("tui.tab.results"), width: @cols, height: list_h, lines: list_lines, active: true, bg: SURFACE,
                          extra: "#{list.length}/#{outcome.results.length}")
        if detail_h.positive?
          selected = @model.selected_result
          detail_inner = [detail_h - 2, 1].max
          detail_lines = if selected
                           all = detail_lines_for(selected, @cols - 4)
                           scroll = [[@model.detail_scroll, 0].max, [all.length - detail_inner, 0].max].min
                           visible = all[scroll, detail_inner].to_a
                           if visible.any? && scroll + detail_inner < all.length
                             rest = all.length - scroll - detail_inner
                             visible[-1] = sgr(t("tui.results.more", count: rest), fg: MUTED)
                           end
                           visible
                         else
                           [sgr(t("tui.results.no_selection"), fg: MUTED)]
                         end
          out << ""
          out.concat(box(title: t("tui.results.detail_title"), width: @cols, height: detail_h, lines: detail_lines, bg: SURFACE,
                         extra: selected && @cols >= 42 ? selected.kind : nil))
        end
        out.first(body_h)
      end

      def render_graph_compact(body_h)
        outcome = @model.outcome
        return empty_state(body_h, "tui.graph.empty_title", "tui.graph.empty_body") unless outcome

        graph = outcome.graph
        nodes = @model.graph_visible_nodes
        selected = @model.selected_graph_node
        # 手机竖屏高窗口下图谱卡片最多保留 22 行（足够放下六边形画布与图例），
        # 其余高度交给选中节点详情，避免图谱下方大片空白或详情被挤到屏幕外。
        if body_h >= 16
          max_chart_h = [22, body_h - 7].min
          chart_h = [[(body_h * 0.40).round, 10].max, max_chart_h].min
          detail_h = body_h - chart_h - 1
        else
          chart_h = body_h
          detail_h = 0
        end
        chart_lines = hexagon_chart_lines(graph, @cols - 4, [chart_h - 2, 1].max, nodes: nodes, selected_id: selected&.id)
        out = box(title: t("tui.graph.chart_title"), width: @cols, height: chart_h, lines: chart_lines, active: true, bg: SURFACE,
                  extra: "#{t('tui.graph.nodes_total', count: graph.nodes.size)} · #{t('tui.graph.edges_total', count: graph.edges.size)}")
        if detail_h >= 5
          detail = graph_node_detail_lines(graph, @cols - 4, [detail_h - 2, 1].max)
          out << ""
          out.concat(box(title: t("tui.graph.node_title"), width: @cols, height: detail_h, lines: detail, bg: SURFACE,
                         extra: selected ? "#{@model.graph_cursor + 1}/#{nodes.length}" : nil))
        end
        out.first(body_h)
      end

      def render_runs_compact(body_h)
        return empty_state(body_h, "tui.runs.detail_title", "tui.runs.empty", "tui.runs.detail_hint") if @model.runs.empty?

        inner_h = [body_h - 2, 1].max
        start = window_start(@model.run_cursor, @model.runs.length, inner_h)
        rows = @model.runs[start, inner_h].to_a.each_with_index.map do |run, offset|
          selected = start + offset == @model.run_cursor
          prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
          color, icon = run_status_style(run.status)
          line = "#{prefix}#{sgr(icon, fg: color, bold: true)} #{sgr(run.id, fg: selected ? TEXT : CYAN, bold: selected)} #{sgr(fit(run.seed_summary, 16), fg: MUTED)}"
          fitted = fit(line, @cols - 4)
          selected ? pane_line(SELECTED_BG, fitted) : fitted
        end
        box(title: t("tui.tab.runs"), width: @cols, height: body_h, lines: rows, active: true, bg: SURFACE, extra: "#{@model.runs.length}")
      end

      def render_catalog_compact(body_h)
        return empty_state(body_h, "tui.tab.catalog", "catalog.no_results") unless @model.catalog

        categories = @model.catalog_categories
        category = @model.selected_category
        tools = @model.selected_category_tools
        inner_h = [body_h - 2, 1].max
        lines = []
        lines << fit("#{sgr('▸', fg: RED, bold: true)} #{sgr(category ? category.name : "", fg: GOLD, bold: true)} #{sgr("· #{@model.catalog_cursor + 1}/#{categories.length}", fg: MUTED)}", [@cols - 4, 1].max)
        visible_tools = [inner_h - 1, 1].max
        scroll = [[@model.selected_catalog_tool_scroll, 0].max, [tools.length - visible_tools, 0].max].min
        tools[scroll, visible_tools].to_a.each do |tool|
          lines << fit("  #{sgr('·', fg: CYAN)} #{sgr(fit(tool.name, [@cols - 24, 8].max), fg: TEXT)} #{sgr(@theme_helper.truncate(tool.url.to_s, 30), fg: MUTED)}", [@cols - 4, 1].max)
        end
        box(title: t("tui.tab.catalog"), width: @cols, height: body_h, lines: lines, active: true, bg: SURFACE, extra: "#{tools.length}")
      end

      private

      def t(key, vars = {})
        I18n.t(@model.lang, key, vars)
      end

      def color?
        @color
      end

      def theme_color(hex)
        value = hex.to_s
        return value unless value.start_with?("#")

        THEME_COLORS.fetch(@theme_name, {}).fetch(value.upcase, value)
      end

      def rgb(hex)
        theme_color(hex).delete_prefix("#").scan(/../).map { |part| part.to_i(16) }.join(";")
      end

      def bg_code(hex)
        "\e[48;2;#{rgb(hex)}m"
      end

      def sgr(text, fg: nil, bg: nil, bold: false, dim: false)
        value = text.to_s
        return value unless @color

        codes = []
        codes << "1" if bold
        codes << "2" if dim
        codes << "38;2;#{rgb(fg)}" if fg
        codes << "48;2;#{rgb(bg)}" if bg
        return value if codes.empty?

        "\e[#{codes.join(';')}m#{value}#{RESET}"
      end

      def visible_width(text)
        @theme_helper.visible_width(text)
      end

      def fit(text, width, align: :left)
        return "" if width <= 0

        clipped = @theme_helper.truncate_ansi(text.to_s, width)
        padding = width - visible_width(clipped)
        return clipped if padding <= 0

        align == :right ? (" " * padding) + clipped : clipped + (" " * padding)
      end

      def center_text(text, width)
        padded = width - visible_width(text)
        left = [padded / 2, 0].max
        (" " * left) + text
      end

      # 把已含 ANSI 的片段补成固定宽度；片段内的重置会被替换为“重置 + 恢复指定背景”，
      # 这样选中行、卡片表面与整屏底色可以逐层叠加而不会互相抹掉。
      def pane_line(bg, line, width = nil)
        value = width ? fit(line, width) : line.to_s
        return value unless @color

        code = bg_code(bg)
        "#{code}#{value.gsub(RESET, "#{RESET}#{code}")}#{RESET}"
      end

      def paint_frame_line(line)
        return line.to_s unless @color

        value = line.to_s.gsub(RESET, "#{RESET}#{@bg_code}")
        "#{@bg_code}#{value}#{RESET}"
      end

      def wrap_text(text, width)
        return [""] if width <= 0

        lines = []
        current = +""
        text.to_s.split(/\s+/).each do |word|
          next if word.empty?

          wide_word = word.each_char.any? { |char| UI::Theme.char_width(char) == 2 }
          if visible_width(word) > width || (wide_word && !current.empty? && visible_width("#{current} #{word}") > width)
            # 中文长句没有空格，按字符折行；若当前行已有英文单词，先把中文开头填入剩余宽度，
            # 避免出现一行只有 "Enter"、下一行才开始中文的碎片化断行。
            unless current.empty?
              candidate = "#{current} "
              if visible_width(candidate) < width
                current = candidate
              else
                lines << current
                current = +""
              end
            end
            word.each_char do |char|
              if visible_width(current + char) > width
                lines << current unless current.empty?
                current = char.dup
              else
                current << char
              end
            end
          elsif current.empty?
            current = word.dup
          elsif visible_width("#{current} #{word}") <= width
            current << " " << word
          else
            lines << current
            current = word.dup
          end
        end
        lines << current unless current.empty?
        lines.empty? ? [""] : lines
      end

      def left_right(left, right, width)
        left = left.to_s
        right = right.to_s
        available = width - visible_width(right) - 2
        left = fit(left, available) if available.positive? && visible_width(left) > available
        left = "" if available <= 0
        gap = [width - visible_width(left) - visible_width(right), 0].max
        "#{left}#{' ' * gap}#{right}"
      end

      def hcat(left_lines, right_lines, left_width, right_width, gap: 2)
        height = [left_lines.length, right_lines.length].max
        Array.new(height) do |index|
          left = left_lines[index]
          right = right_lines[index]
          left = " " * left_width if left.nil? || left.empty?
          right = " " * right_width if right.nil? || right.empty?
          "#{left}#{' ' * gap}#{right}"
        end
      end

      def box(title:, width:, height:, lines:, active: false, bg: SURFACE, extra: nil)
        return [] if height <= 0 || width < 4

        inner_w = width - 4
        inner_h = [height - 2, 0].max
        border = active ? RED : BORDER
        top = box_top(title.to_s, width, border, extra)
        content = Array(lines).first(inner_h)
        content += [""] * (inner_h - content.length)
        body = content.map do |line|
          fitted = fit(line.to_s, inner_w)
          pane_line(bg, "#{sgr('│', fg: border)} #{fitted} #{sgr('│', fg: border)}")
        end
        bottom = pane_line(bg, sgr("└#{'─' * (width - 2)}┘", fg: border))
        [pane_line(bg, top)] + body + [bottom]
      end

      # 顶边由左侧圆角、标题文字（亮色加粗）、填充线、右侧计数标签与右侧圆角组成。
      # 标题与边框分开着色，既保留卡片轮廓又让每个面板的名称清晰可读。
      def box_top(title, width, border, extra)
        inner = width - 2
        right_plain = extra ? "─ #{extra} ─" : "─"
        # 标题前缀使用红色 ‑ 风格定位符，配合方角边框形成高对比的战术终端卡片。
        prefix = "▸ "
        allowed_title = inner - 6 - visible_width(right_plain)
        title = fit(title, [allowed_title, 1].max)
        left_width = 2 + visible_width(prefix) + visible_width(title) + 1
        fill = [inner - left_width - visible_width(right_plain), 1].max
        left = "#{sgr('─ ', fg: border)}#{sgr(prefix, fg: RED, bold: true)}#{sgr(title, fg: TEXT, bold: true)} "
        right = if extra
                  "#{sgr('─ ', fg: border)}#{sgr(extra, fg: MUTED)}#{sgr(' ─', fg: border)}"
                else
                  sgr('─', fg: border)
                end
        "#{sgr('┌', fg: border)}#{left}#{sgr('─' * fill, fg: border)}#{right}#{sgr('┐', fg: border)}"
      end

      def blank_lines(count)
        Array.new([count, 0].max, "")
      end

      def center_block(box_lines, width, box_width, bg: BG)
        pad = [((width - box_width) / 2), 0].max
        right_pad = [width - pad - box_width, 0].max
        box_lines.map { |line| (" " * pad) + line + pane_line(bg, " " * right_pad) }
      end

      def status_icon(status)
        case status
        when "FOUND" then "●"
        when "GATED_MANUAL" then "◐"
        when "ERROR" then "✖"
        when "SKIPPED" then "–"
        else "○"
        end
      end

      def status_color(status)
        (STATUS_COLORS[status] || [MUTED, :solid]).first
      end

      def status_label(status, short: false)
        key = short ? "tui.status.short.#{status.to_s.downcase}" : "tui.status.#{status.to_s.downcase}"
        t(key)
      end

      def status_pill(status)
        color = status_color(status)
        sgr(" #{status_icon(status)} #{status_label(status)} ", fg: BG, bg: color, bold: true)
      end

      # 离线模式下缺少缓存的 ERROR 并不是站点故障：用琥珀色“离线缺失”呈现，避免结果列表满屏红色。
      def offline_miss_result?(result)
        evidence = result.evidence
        evidence.is_a?(Hash) && evidence["offline_cache_miss"] == true
      end

      def result_status_pill(result)
        return sgr(" ⊘ #{t('tui.status.offline_miss')} ", fg: BG, bg: AMBER, bold: true) if offline_miss_result?(result)

        status_pill(result.status)
      end

      def run_status_style(status)
        case status.to_s
        when "completed" then [GREEN, "●"]
        when "cancelled" then [AMBER, "◐"]
        when "failed" then [ERROR_RED, "✖"]
        else [CYAN, "◌"]
        end
      end

      def confidence_bar(value, width = 8)
        filled = (value.to_f.clamp(0.0, 1.0) * width).round
        sgr("▰" * filled, fg: GREEN) + sgr("▱" * (width - filled), fg: DIM)
      end

      def render_too_small
        message = t("tui.error.too_small", width: MIN_COLS, height: MIN_ROWS, cols: @cols, rows: @rows)
        lines = Array.new(@rows, "")
        wrapped = wrap_text(message, [@cols - 4, 10].max)
        start = [(@rows - wrapped.length) / 2, 0].max
        wrapped.each_with_index { |line, index| lines[start + index] = sgr(center_text(line, @cols), fg: GOLD, bold: true) }
        lines.map { |line| paint_frame_line(fit(line, @cols)) }.join("\r\n")
      end

      def render_header
        # 72～95 列的中等宽度终端省略长副标题和冗长统计，保留品牌、状态胶囊与全部页签，
        # 页签之间不额外插入空格（未选中页签自带前导空格），让手机终端也能完整看到 1～7 号页签。
        medium = @cols < WIDE_COLS
        brand = "#{sgr('▌▌▌▌▌', fg: RED, bold: true)} #{sgr('红绫', fg: GOLD, bold: true)} #{sgr('//', fg: RED, bold: true)} #{sgr('HONGLING', fg: TEXT, bold: true)}"
        brand_left = medium ? brand : "#{brand}  #{sgr(t('app.tagline'), fg: MUTED)}"
        lang_pill = sgr(" #{t("tui.pill.#{@model.lang}")} ", fg: BG, bg: TEXT, bold: true)
        passive_pill = sgr(" #{t('tui.pill.passive')} ", fg: TEXT, bg: RED, bold: true)
        proxy_pill = if @model.config.proxy
                       sgr(" #{t('tui.pill.proxy')} ", fg: TEXT, bg: SELECTED_BG, bold: true)
                     else
                       sgr(" #{t('tui.pill.direct')} ", fg: MUTED, bg: SURFACE_ALT, bold: true)
                     end
        line1 = left_right(brand_left, [lang_pill, passive_pill, proxy_pill].join(" "), @cols)

        tabs = @model.tabs.each_with_index.map do |tab, index|
          label = "#{index + 1} #{t("tui.tab.#{tab}")}"
          if tab == @model.tab
            sgr("▌ #{label}", fg: TEXT, bg: RED, bold: true)
          else
            sgr(" #{label}", fg: MUTED, bg: SURFACE)
          end
        end.join(medium ? "" : " ")
        global_count = @model.manifest ? @model.manifest.size : 0
        cn_count = @model.cn_platforms.length
        tool_count = @model.catalog ? @model.catalog.tools.length : 0
        mode_pill = @model.toggles[:offline] ? t("tui.pill.offline") : t("tui.pill.live")
        status_dot = sgr("●", fg: @model.toggles[:offline] ? AMBER : GREEN, bold: true)
        right_info = if medium
                       "#{status_dot} #{sgr(mode_pill, fg: MUTED)}"
                     else
                       "#{status_dot} #{sgr(t("tui.header.stats", mode: mode_pill, global: global_count, cn: cn_count, tools: tool_count), fg: MUTED)}"
                     end
        line2 = left_right(" #{tabs}", right_info, @cols)

        accent = [@cols, 12].min
        line3 = "#{sgr('━' * accent, fg: RED, bold: true)}#{sgr('─' * [@cols - accent, 0].max, fg: BORDER)}"
        [line1, line2, line3]
      end

      def render_footer
        hint = if @model.help_open
                 t("tui.footer.help")
               elsif @model.searching || @model.editing || @model.settings_editing
                 t(@model.searching ? "tui.footer.searching" : "tui.footer.editing")
               elsif @cols < WIDE_COLS || layout_mode == :compact
                 t("tui.footer.compact.#{@model.tab}")
               else
                 t("tui.footer.#{@model.tab}")
               end
        flash = @model.flash
        right = if flash
                  color = { ok: GREEN, warn: AMBER, error: ERROR_RED, info: CYAN }.fetch(flash[:kind], TEXT)
                  sgr("▸ #{flash[:text]}", fg: color, bg: SURFACE_ALT, bold: true)
                elsif @model.scanning
                  sgr("#{@model.spinner} #{t('tui.scan.status.' + (@model.scan_status == :cancelling ? 'cancelled' : 'running'))}", fg: GOLD, bg: SURFACE_ALT, bold: true)
                else
                  ""
                end
        left = "#{sgr('▌', fg: RED, bold: true)} #{sgr(hint, fg: MUTED, bg: SURFACE_ALT)}"
        line = left_right(left, right, @cols)
        pane_line(SURFACE_ALT, fit(line, @cols))
      end

      def render_help(body_h)
        box_w = [[@cols - 4, 96].min, 34].max
        inner_w = box_w - 4
        lines = []
        [
          ["tui.help.nav_title", "tui.help.line.nav"],
          ["tui.help.scan_title", "tui.help.line.scan"],
          ["tui.help.results_title", "tui.help.line.results"],
          ["tui.help.live_title", "tui.help.line.live"],
          ["tui.help.settings_title", "tui.help.line.settings"]
        ].each do |heading, body|
          lines << sgr(t(heading), fg: GOLD, bold: true)
          wrap_text(t(body), inner_w).each { |part| lines << sgr(part, fg: TEXT) }
          lines << ""
        end
        wrap_text(t("tui.help.line.legal"), inner_w).each { |part| lines << sgr(part, fg: MUTED) }
        lines << ""
        close_line = sgr(t("tui.help.close"), fg: CYAN, bold: true)
        lines << close_line
        # 高度随内容自适应（标准 112×34 可完整显示法律声明与关闭提示）；小窗口保留关闭提示并折叠中间内容。
        available = [body_h - 2, 1].max
        display_lines = if lines.length <= available
                          lines
                        else
                          head_count = [available - 2, 0].max
                          lines.first(head_count) + [sgr("…", fg: MUTED), close_line]
                        end
        height = [display_lines.length + 2, body_h].min
        box_lines = box(title: t("tui.help.title"), width: box_w, height: height, lines: display_lines, active: true, bg: SURFACE, extra: "? / ESC")
        block = center_block(box_lines, @cols, box_w)
        top_pad = [(body_h - block.length) / 2, 0].max
        block = blank_lines(top_pad) + block
        block.first(body_h)
      end

      def render_tab(body_h)
        case @model.tab
        when :scan then render_scan(body_h)
        when :results then render_results(body_h)
        when :graph then render_graph(body_h)
        when :runs then render_runs(body_h)
        when :catalog then render_catalog(body_h)
        when :settings then render_settings(body_h)
        when :live then render_live(body_h)
        else blank_lines(body_h)
        end
      end

      def empty_state(body_h, title_key, body_key, extra_key = nil)
        box_w = [[@cols - 4, 86].min, 34].max
        height = [body_h, 12].min
        inner_w = box_w - 4
        lines = ["", "", sgr(center_text(t(title_key), inner_w), fg: GOLD, bold: true), ""]
        wrap_text(t(body_key), inner_w).each { |part| lines << sgr(center_text(part, inner_w), fg: TEXT) }
        if extra_key
          lines << ""
          lines << sgr(center_text(t(extra_key), inner_w), fg: MUTED)
        end
        box_lines = box(title: "◆ HONGLING", width: box_w, height: height, lines: lines, bg: SURFACE)
        block = center_block(box_lines, @cols, box_w)
        top_pad = [(body_h - block.length) / 2, 0].max
        block = blank_lines(top_pad) + block
        block = block.first(body_h)
        block += blank_lines(body_h - block.length)
        block
      end

      # 扫描页：左侧表单（文本字段、分类芯片、开关与运行按钮），右侧为范围/工作区/最近运行信息，
      # 扫描进行中时右侧切换为实时进度、计数与发现流。
      def render_scan(body_h)
        left_w = [[(@cols * 0.46).round, 44].max, 58].min
        right_w = @cols - left_w - 2
        left_title = @model.scanning ? t("tui.scan.summary_title") : t("tui.scan.form_title")
        left_lines = @model.scanning ? scan_summary_lines(left_w - 4) : build_form_lines(left_w - 4)
        left_box = box(title: left_title, width: left_w, height: body_h, lines: left_lines,
                       active: !@model.scanning && @model.form_cursor < FORM_RUN_INDEX, bg: SURFACE,
                       extra: @model.scanning ? "#{@model.spinner}" : nil)
        right_lines = if @model.scanning
                        progress_box(body_h, right_w)
                      else
                        idle_right_column(body_h, right_w)
                      end
        hcat(left_box, right_lines, left_w, right_w).first(body_h)
      end

      FORM_RUN_INDEX = Model::FORM_RUN_INDEX

      # 扫描进行中左侧不再显示看似可编辑、却用占位符冒充字段值的表单，而是列出本次调查的真实摘要：
      # 实际种子、已选分类、启用的平台范围与实时/离线模式，避免用户误以为 example.com 等占位符是输入。
      def scan_summary_lines(inner_w)
        lines = [sgr(t("tui.scan.summary.targets"), fg: GOLD, bold: true)]
        label_w = [18, inner_w / 3].max
        shown = 0
        Model::FORM_FIELDS.each do |field|
          value = @model.form_inputs[field].to_s.strip
          next if value.empty?

          shown += 1
          label = fit(t("tui.scan.target.#{field}"), label_w)
          lines << fit("  #{sgr(label, fg: MUTED)} #{sgr(value, fg: TEXT, bold: true)}", inner_w)
        end
        lines << sgr("  —", fg: MUTED) if shown.zero?
        lines << ""
        lines << sgr(t("tui.scan.summary.categories"), fg: GOLD, bold: true)
        selected = Model::CATEGORIES.select { |category| @model.categories.include?(category) }
        categories = selected.map { |category| t("tui.scan.cat.#{category}") }
        wrap_text(categories.join(" · "), inner_w - 2).each { |part| lines << sgr("  #{part}", fg: TEXT) }
        lines << ""
        lines << sgr(t("tui.scan.summary.platforms"), fg: GOLD, bold: true)
        platform_lines = []
        if @model.toggles[:global_social]
          nsfw = @model.toggles[:include_nsfw] ? t("tui.scan.summary.nsfw_included") : t("tui.scan.summary.nsfw_excluded")
          platform_lines << t("tui.scan.summary.global_on", count: @model.manifest ? @model.manifest.size : 0, nsfw: nsfw)
        else
          platform_lines << t("tui.scan.summary.global_off")
        end
        platform_lines << if @model.toggles[:cn_social]
                            t("tui.scan.summary.cn_on", count: @model.cn_platforms.length)
                          else
                            t("tui.scan.summary.cn_off")
                          end
        platform_lines.each do |line|
          wrap_text(line, inner_w - 2).each { |part| lines << sgr("  #{part}", fg: TEXT) }
        end
        if @model.toggles[:offline]
          wrap_text(t("tui.scan.summary.mode_offline"), inner_w - 2).each { |part| lines << sgr("  #{part}", fg: AMBER, bold: true) }
        else
          wrap_text(t("tui.scan.summary.mode_live"), inner_w - 2).each { |part| lines << sgr("  #{part}", fg: GREEN, bold: true) }
        end
        lines << ""
        wrap_text(t("tui.scan.summary.note"), inner_w - 2).first(3).each { |part| lines << sgr("  #{part}", fg: MUTED) }
        lines
      end

      def build_form_lines(inner_w)
        lines = []
        label_w = [18, inner_w / 3].max
        Model::FORM_FIELDS.each_with_index do |field, index|
          lines << form_field_line(field, index, inner_w, label_w)
        end
        lines << ""
        lines.concat(form_category_lines(inner_w))
        lines << ""
        Model::FORM_TOGGLES.each do |slot, key|
          lines << form_toggle_line(slot, key, inner_w)
        end
        if @model.toggles[:offline]
          lines << fit(" ⚠ #{sgr(t('tui.scan.form.offline_warning'), fg: AMBER, bold: true)}", inner_w)
        else
          lines << ""
        end
        lines << form_run_line(inner_w)
        lines << ""
        wrap_text(t("tui.scan.hint"), inner_w).first(4).each { |part| lines << sgr(part, fg: MUTED) }
        lines
      end

      def form_field_line(field, index, inner_w, label_w)
        active = @model.form_cursor == index && !@model.scanning
        editing = @model.editing == field
        prefix = active || editing ? sgr("▸ ", fg: RED, bold: true) : "  "
        label = fit(t("tui.scan.field.#{field}"), label_w)
        label_styled = sgr(label, fg: active || editing ? TEXT : MUTED, bold: active || editing)
        value_w = [inner_w - 2 - label_w - 1 - 2, 4].max
        # 编辑中的实时输入保存在 edit_buffer 中，尚未提交到 form_inputs；
        # 若这里读取 form_inputs，用户打字时输入框会一直显示旧值或占位符，看不到自己输入的内容。
        value = (editing ? @model.edit_buffer : @model.form_inputs[field]).to_s
        if editing
          content = edit_visible(@model.edit_buffer, @model.edit_cursor, value_w)
          border_fg = RED
        elsif value.empty?
          content = fit(t("tui.scan.placeholder.#{field}"), value_w)
          border_fg = active ? GOLD : BORDER
        else
          content = fit(value, value_w)
          # 已填写的字段使用更清晰的边框色，避免在深色背景上看不清输入框边界。
          border_fg = active ? GOLD : MUTED
        end
        fg = editing || !value.empty? ? TEXT : DIM
        fg = MUTED if @model.scanning
        input = "#{sgr('[', fg: border_fg)}#{sgr(fit(content, value_w, align: :left), fg: fg, bold: editing)}#{sgr(']', fg: border_fg)}"
        fit("#{prefix}#{label_styled} #{input}", inner_w)
      end

      # 编辑框的可视窗口：按终端显示宽度（CJK 宽字符占 2 列）保留光标前的尾部文本和光标后的文本，
      # 始终把光标画成金色块；输入超过宽度时窗口向左滚动，确保用户始终能看到刚输入的字符。
      def edit_visible(buffer, cursor, width)
        return "" if width <= 0

        chars = buffer.to_s.chars
        cursor = [[cursor, 0].max, chars.length].min
        at = chars[cursor]
        cursor_width = at ? [UI::Theme.char_width(at), 1].max : 1
        left_budget = [width - cursor_width, 0].max

        visible_before = +""
        used = 0
        chars[0...cursor].reverse_each do |char|
          char_width = UI::Theme.char_width(char)
          break if used + char_width > left_budget

          visible_before.prepend(char)
          used += char_width
        end

        right_budget = [width - used - cursor_width, 0].max
        visible_after = +""
        chars[(cursor + 1)..].to_s.each_char do |char|
          char_width = UI::Theme.char_width(char)
          break if char_width > right_budget

          visible_after << char
          right_budget -= char_width
        end

        cursor_cell = sgr(at || " ", fg: BG, bg: GOLD, bold: true)
        "#{sgr(visible_before, fg: TEXT)}#{cursor_cell}#{sgr(visible_after, fg: TEXT)}"
      end

      def form_category_lines(inner_w)
        active_row = @model.form_cursor == Model::FORM_CATEGORIES_INDEX && !@model.scanning
        prefix = active_row ? sgr("▸ ", fg: RED, bold: true) : "  "
        lines = ["#{prefix}#{sgr(t('tui.scan.field.categories'), fg: active_row ? GOLD : MUTED, bold: active_row)}"]
        # 每个芯片占 chip_w 列（含两侧空格），两列时 2 缩进 + 2*chip_w + 1 间隔 <= inner_w；
        # 只有当前语言下最长分类名能完整放入两列时才用两列，否则改用单列，避免截断中文/英文标签。
        labels = Collectors::CATEGORIES.map { |category| "✓ #{t("tui.scan.cat.#{category}")}" }
        max_label_w = labels.map { |label| visible_width(label) }.max
        two_col_w = (inner_w - 3) / 2
        columns = two_col_w - 2 >= max_label_w ? 2 : 1
        chip_w = [((inner_w - (columns + 1)) / columns), 8].max
        Collectors::CATEGORIES.each_slice(columns).with_index do |slice, row_index|
          cells = slice.each_with_index.map do |category, col_index|
            index = row_index * columns + col_index
            selected = @model.categories.include?(category)
            focused = active_row && @model.category_cursor == index
            mark = selected ? "✓" : "○"
            text = fit("#{mark} #{t("tui.scan.cat.#{category}")}", chip_w - 2)
            if focused
              sgr(" #{text} ", fg: BG, bg: GOLD, bold: true)
            elsif selected
              sgr(" #{text} ", fg: TEXT, bg: SELECTED_BG)
            else
              sgr(" #{text} ", fg: MUTED, bg: SURFACE_ALT)
            end
          end
          cells << pane_line(SURFACE, " " * chip_w) while cells.length < columns
          lines << fit("  #{cells.join(' ')}", inner_w)
        end
        lines
      end

      def form_toggle_line(slot, key, inner_w)
        active = @model.form_cursor == slot && !@model.scanning
        prefix = active ? sgr("▸ ", fg: RED, bold: true) : "  "
        enabled = @model.toggles[key] == true
        if key == :offline && enabled
          mark = sgr("▣", fg: AMBER, bold: true)
          label_fg = active ? GOLD : AMBER
        else
          mark = enabled ? sgr("▣", fg: GREEN, bold: true) : sgr("▢", fg: DIM)
          label_fg = active ? GOLD : (enabled ? TEXT : MUTED)
        end
        fit("#{prefix}#{mark} #{sgr(t("tui.scan.field.#{key}"), fg: label_fg, bold: active)}", inner_w)
      end

      def form_run_line(inner_w)
        active = @model.form_cursor == FORM_RUN_INDEX && !@model.scanning
        label = "▶ #{t('tui.scan.field.run')}"
        if @model.scanning
          fit("  #{sgr(" #{label} ", fg: MUTED, bg: SURFACE_ALT)}", inner_w)
        elsif active
          fit("  #{sgr(" #{label} ", fg: BG, bg: RED, bold: true)}", inner_w)
        else
          fit("  #{sgr(" #{label} ", fg: GOLD, bg: SURFACE_ALT, bold: true)}", inner_w)
        end
      end

      def progress_box(body_h, width)
        inner_w = width - 4
        inner_h = body_h - 2
        stage = @model.phase_stage.to_s
        phase_text = case stage
                     when "collect" then t("scan.phase.collect", count: @model.phase_total, workers: @model.config.network["concurrency"])
                     when "enrich_subdomains" then t("scan.phase.enrich_subdomains", count: @model.phase_total)
                     when "ip_infra" then t("scan.phase.ip_infra", count: @model.phase_total)
                     else t("tui.scan.progress.starting")
                     end
        lines = []
        lines << fit("#{sgr(@model.spinner, fg: GOLD, bold: true)} #{sgr(phase_text, fg: TEXT, bold: true)}", inner_w)
        done = [@model.tasks_done, @model.phase_total].min
        total = @model.phase_total
        percent = total.positive? ? ((done.to_f / total) * 100).round.clamp(0, 100) : 0
        bar_w = [inner_w - 16, 8].max
        filled = total.positive? ? ((done.to_f / total) * bar_w).round.clamp(0, bar_w) : 0
        # 进度条使用金色而非错误红，红色只保留给真正的 ERROR 状态。
        bar = sgr("▰" * filled, fg: RED) + sgr("▱" * (bar_w - filled), fg: DIM)
        lines << "#{bar} #{sgr("#{done}/#{total}", fg: TEXT, bold: true)} #{sgr("#{percent}%", fg: MUTED)}"
        counts = @model.live_counts
        chip = lambda do |status|
          sgr(" #{status_icon(status)} #{status_label(status, short: true)} #{counts[status].to_i} ", fg: BG, bg: status_color(status), bold: true)
        end
        if inner_w < 52
          %w[FOUND GATED_MANUAL NOT_FOUND ERROR].each { |status| lines << fit(chip.call(status), inner_w) }
        else
          lines << fit("#{chip.call('FOUND')} #{chip.call('GATED_MANUAL')}", inner_w)
          lines << fit("#{chip.call('NOT_FOUND')} #{chip.call('ERROR')}", inner_w)
        end
        lines << ""
        lines << sgr(t("tui.scan.progress.live_feed"), fg: GOLD, bold: true)

        cancelling = @model.scan_status == :cancelling
        reserved = 4 + (cancelling ? 1 : 0)
        max_feed = [inner_h - lines.length - reserved, 1].max
        feed = @model.live_results.first(max_feed)
        if feed.empty?
          lines << sgr(t("tui.scan.progress.none"), fg: MUTED)
        else
          feed.each do |result|
            color = status_color(result.status)
            fallback = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
            title = result.title.to_s.empty? ? fallback : result.title.to_s
            label = status_label(result.status)
            lines << fit("#{sgr(status_icon(result.status), fg: color, bold: true)} #{sgr(title, fg: TEXT)} #{sgr("· #{label}", fg: color)}", inner_w)
          end
        end
        lines << sgr(t("tui.scan.progress.stopping"), fg: AMBER, bold: true) if cancelling
        lines << ""
        lines << sgr(t("tui.scan.progress.cancel"), fg: MUTED)
        box(title: t("tui.scan.progress.title"), width: width, height: body_h, lines: lines, active: true, bg: SURFACE)
      end

      def idle_right_column(body_h, width)
        inner_w = width - 4
        scope_lines = []
        [1, 2, 3].each do |index|
          wrap_text(t("tui.scan.side.scope_#{index}"), [inner_w - 2, 1].max).each_with_index do |part, idx|
            prefix = idx.zero? ? sgr("◆ ", fg: RED, bold: true) : "  "
            scope_lines << fit("#{prefix}#{sgr(part, fg: TEXT)}", inner_w)
          end
        end
        scope_h = scope_lines.length + 2
        scope_box = box(title: t("tui.scan.side.scope_title"), width: width, height: scope_h, lines: scope_lines, bg: SURFACE)

        proxy_value = @model.config.proxy ? @model.config.proxy.to_s : t("tui.scan.side.proxy_none")
        pairs = [
          [t("tui.scan.side.cached"), "#{@model.stats[:cache_entries].to_i} (#{format_bytes(@model.stats[:cache_bytes].to_i)})"],
          [t("tui.scan.side.runs"), @model.stats[:runs].to_i.to_s],
          [t("tui.scan.side.global_sites"), (@model.manifest ? @model.manifest.size : "—").to_s],
          [t("tui.scan.side.cn_platforms"), @model.cn_platforms.length.to_s],
          [t("tui.scan.side.framework_tools"), (@model.catalog ? @model.catalog.tools.length : "—").to_s],
          [t("tui.scan.side.proxy"), proxy_value]
        ]
        # 宽布局对齐数值列；窄双栏（如 72～80 列）按每行自然宽度排版，让
        # "China platform handlers 10" 这类长标签短数值的组合仍能完整显示。
        max_label_w = pairs.map { |label, _value| visible_width(label) }.max
        max_value_w = pairs.map { |_label, value| visible_width(value) }.max
        aligned = max_label_w + 1 + max_value_w <= inner_w
        work_lines = pairs.map do |label, value|
          label_cell = if aligned
                         fit(label, max_label_w)
                       else
                         fit(label, [inner_w - 1 - visible_width(value), 1].max)
                       end
          value_cell = fit(value, [inner_w - visible_width(label_cell) - 1, 1].max)
          fit("#{sgr(label_cell, fg: MUTED)} #{sgr(value_cell, fg: TEXT, bold: true)}", inner_w)
        end
        work_h = work_lines.length + 2
        work_box = box(title: t("tui.scan.side.workspace_title"), width: width, height: work_h, lines: work_lines, bg: SURFACE)

        latest_lines = []
        latest = @model.stats[:latest_run]
        latest_h = [body_h - scope_h - 1 - work_h - 1, 5].max
        if latest
          status_color_run, icon = run_status_style(latest.status)
          latest_lines << fit("#{sgr(icon, fg: status_color_run, bold: true)} #{sgr(latest.id, fg: GOLD, bold: true)}", inner_w)
          latest_lines << fit(sgr(latest.started_at.utc.strftime("%Y-%m-%d %H:%M UTC"), fg: MUTED), inner_w)
          counts = latest.counts
          latest_lines << fit("#{sgr('● FOUND', fg: GREEN, bold: true)} #{counts['found']}  #{sgr('◐ GATED', fg: AMBER, bold: true)} #{counts['gated_manual']}  #{sgr('✖ ERR', fg: ERROR_RED, bold: true)} #{counts['error']}", inner_w)
          wrap_text(latest.seed_summary, inner_w).first(2).each { |part| latest_lines << sgr(part, fg: TEXT) }
          wrap_text(t("tui.scan.side.latest_hint"), inner_w).first(2).each { |part| latest_lines << sgr(part, fg: MUTED) }
        else
          latest_lines << sgr(t("tui.scan.side.latest_none"), fg: MUTED)
          wrap_text(t("tui.scan.side.latest_hint"), inner_w).each { |part| latest_lines << sgr(part, fg: MUTED) }
        end
        latest_box = box(title: t("tui.scan.side.latest_title"), width: width, height: latest_h, lines: latest_lines, bg: SURFACE)

        scope_box + [""] + work_box + [""] + latest_box
      end

      def format_bytes(bytes)
        UI::Renderer.new.format_bytes(bytes)
      end

      def filter_label(filter)
        case filter
        when nil then t("tui.results.filter.all")
        when "FOUND" then t("tui.results.filter.confirmed")
        else status_label(filter)
        end
      end

      def summary_chip_items(counts, offline_misses: 0, short: false)
        label = lambda { |status| status_label(status, short: short) }
        chips = [
          sgr("● #{label.call('FOUND')} #{counts['found']}", fg: GREEN, bold: true),
          sgr("◐ #{label.call('GATED_MANUAL')} #{counts['gated_manual']}", fg: AMBER, bold: true),
          sgr("○ #{label.call('NOT_FOUND')} #{counts['not_found']}", fg: MUTED, bold: true)
        ]
        if offline_misses.positive?
          chips << sgr("⊘ #{t('tui.status.offline_miss')} #{offline_misses}", fg: AMBER, bold: true)
          chips << sgr("✖ #{label.call('ERROR')} #{[counts['error'].to_i - offline_misses, 0].max}", fg: ERROR_RED, bold: true)
        else
          chips << sgr("✖ #{label.call('ERROR')} #{counts['error']}", fg: ERROR_RED, bold: true)
        end
        # 窄屏/紧凑布局下省略为 0 的 SKIPPED 以腾出宽度，非零时仍然完整显示。
        chips << sgr("– #{label.call('SKIPPED')} #{counts['skipped']}", fg: MUTED) unless short && counts["skipped"].to_i.zero?
        chips
      end

      def summary_chips(counts, offline_misses: 0, short: false)
        summary_chip_items(counts, offline_misses: offline_misses, short: short).join("  ")
      end

      # 把状态摘要按可用宽度拆成多行：每个 chip 保持完整颜色与文字，行间不切断 ANSI 序列。
      def summary_chip_lines(width, counts, offline_misses: 0, short: false)
        lines = []
        current = +""
        summary_chip_items(counts, offline_misses: offline_misses, short: short).each do |chip|
          if current.empty?
            current = chip.dup
          elsif visible_width("#{current}  #{chip}") <= width
            current << "  " << chip
          else
            lines << current
            current = chip.dup
          end
        end
        lines << current unless current.empty?
        lines
      end

      def render_results(body_h)
        outcome = @model.outcome
        return empty_state(body_h, "tui.results.empty_title", "tui.results.empty_body", "tui.results.empty_hint") unless outcome

        run = outcome.run
        counts = outcome.counts
        new_badge = sgr(" #{t('tui.results.new_badge', count: counts['new_findings'])} ", fg: BG, bg: CYAN, bold: true)
        prev_text = run.previous_run_id ? "← #{run.previous_run_id}" : t("tui.results.no_previous")
        top1 = left_right(" #{sgr("◆ #{t('tui.results.header.run', run_id: run.id)}", fg: GOLD, bold: true)}  #{sgr(run.seed_summary, fg: TEXT)}",
                          "#{new_badge}  #{sgr(prev_text, fg: MUTED)} ", @cols)
        filter_name = filter_label(Model::STATUS_FILTERS[@model.filter_index])
        total_results = outcome.results.length
        list = @model.filtered_results
        misses = @model.offline_cache_miss_count(outcome)
        filter_right = if @cols < 90
                         "#{sgr("‹ #{filter_name} ›", fg: CYAN, bold: true)}  #{sgr("#{list.length}/#{total_results}", fg: MUTED)} "
                       else
                         "#{sgr(t('tui.results.header.filter'), fg: MUTED)} #{sgr("‹ #{filter_name} ›", fg: CYAN, bold: true)}  #{sgr(t('tui.results.count', shown: list.length, total: total_results), fg: MUTED)} "
                       end
        top2 = left_right(" #{summary_chips(counts, offline_misses: misses, short: @cols < 96)}", filter_right, @cols)

        panes_h = body_h - 3
        left_w = [[(@cols * 0.50).round, 42].max, 60].min
        right_w = @cols - left_w - 2
        left_inner = left_w - 4
        list_h = panes_h - 2
        list_lines = []
        if list.empty?
          list_lines << ""
          if results_search_active?
            wrap_text(t("tui.results.search.no_matches", query: results_search_text), left_inner).first(3).each do |part|
              list_lines << sgr(center_text(part, left_inner), fg: MUTED)
            end
          else
            list_lines << sgr(center_text(t("tui.sites.none"), left_inner), fg: MUTED)
          end
        else
          start = window_start(@model.result_cursor, list.length, list_h)
          list[start, list_h].to_a.each_with_index do |result, offset|
            index = start + offset
            selected = index == @model.result_cursor
            list_lines << result_row(result, selected, left_inner)
          end
        end
        left_box = box(title: t("tui.tab.results"), width: left_w, height: panes_h, lines: list_lines, active: true, bg: SURFACE,
                       extra: "#{list.length}/#{total_results}")

        detail_h = panes_h - 2
        detail_inner = right_w - 4
        selected = @model.selected_result
        all_detail = selected ? detail_lines_for(selected, detail_inner) : []
        detail_lines = if selected
                         if all_detail.length > detail_h
                           scroll = [@model.detail_scroll, all_detail.length - detail_h].min
                           visible_count = [detail_h - 1, 1].max
                           visible = all_detail[scroll, visible_count].to_a
                           rest = all_detail.length - scroll - visible.length
                           visible << sgr(t("tui.results.more", count: rest), fg: MUTED) if rest.positive?
                           visible
                         else
                           all_detail
                         end
                       else
                         ["", sgr(t("tui.results.no_selection"), fg: MUTED)]
                       end
        detail_extra = selected ? selected.kind : nil
        if selected && all_detail.length > detail_h
          scroll_pos = [@model.detail_scroll, [all_detail.length - detail_h, 0].max].min
          detail_extra = "#{selected.kind} · #{scroll_pos + 1}/#{all_detail.length}"
        end
        # 极窄双栏（右侧不足 36 列）省略详情标题栏的附加标签，优先完整显示 "Finding detail / 结果详情"。
        right_box = box(title: t("tui.results.detail_title"), width: right_w, height: panes_h, lines: detail_lines, bg: SURFACE,
                        extra: right_w >= 36 ? detail_extra : nil)
        third_line = if results_search_active?
                       results_toolbar_line(@cols)
                     elsif misses.positive?
                       fit(" #{sgr('⚠', fg: AMBER, bold: true)} #{sgr(t('tui.results.offline_notice', count: misses), fg: AMBER, bold: true)}", @cols)
                     else
                       results_toolbar_line(@cols)
                     end
        [top1, top2, third_line] + hcat(left_box, right_box, left_w, right_w)
      end

      # 结果页工具栏：搜索编辑框、当前查询/排序状态，或默认的 / 搜索 · s 排序 · e 导出提示。
      def results_toolbar_line(width)
        sort_key = Model::RESULT_SORTS[@model.result_sort_index] || :default
        sort_text = t("tui.results.sort.label", sort: t("tui.results.sort.#{sort_key}"))
        if @model.searching
          label = " #{sgr('▸', fg: RED, bold: true)} #{sgr(t('tui.results.search.label'), fg: GOLD, bold: true)} "
          hint = t("tui.results.search.editing_hint")
          field_w = [width - visible_width(label) - visible_width(hint) - 8, 10].max
          editor = edit_visible(@model.search_buffer, @model.search_cursor, field_w)
          fit("#{label}#{sgr('[', fg: RED, bold: true)}#{editor}#{sgr(']', fg: RED, bold: true)}  #{sgr(hint, fg: MUTED)}", width)
        elsif !@model.result_query.to_s.empty?
          line = " #{sgr('▸', fg: GOLD, bold: true)} #{sgr(t('tui.results.search.active', query: @model.result_query), fg: GOLD, bold: true)}  " \
                 "#{sgr('s', fg: CYAN, bold: true)} #{sgr(sort_text, fg: MUTED)}  #{sgr('Esc', fg: CYAN, bold: true)} #{sgr(t('tui.results.toolbar.clear'), fg: MUTED)}"
          fit(line, width)
        else
          line = " #{sgr('/', fg: CYAN, bold: true)} #{sgr(t('tui.results.toolbar.search'), fg: MUTED)}  " \
                 "#{sgr('s', fg: CYAN, bold: true)} #{sgr(sort_text, fg: MUTED)}  #{sgr('e', fg: CYAN, bold: true)} #{sgr(t('tui.results.toolbar.export'), fg: MUTED)}"
          fit(line, width)
        end
      end

      def results_search_active?
        @model.searching || !@model.result_query.to_s.empty?
      end

      def results_search_text
        (@model.searching ? @model.search_buffer : @model.result_query).to_s
      end

      def window_start(cursor, length, visible)
        return 0 if length <= visible

        start = cursor - (visible / 2)
        start = [[start, 0].max, length - visible].min
        start
      end

      def result_row(result, selected, width)
        offline_miss = offline_miss_result?(result)
        color = offline_miss ? AMBER : status_color(result.status)
        icon = offline_miss ? "⊘" : status_icon(result.status)
        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
        # 窄双栏列表只有约 36～40 列时缩短平台与目标列，把空间留给标题而不是让标题只剩省略号。
        platform_w = width >= 48 ? 17 : 12
        target_w = width >= 48 ? 15 : 8
        body = "#{sgr(icon, fg: color, bold: true)} #{sgr(fit(platform, platform_w), fg: selected ? TEXT : CYAN, bold: selected)} #{sgr(fit(result.target_value, target_w), fg: MUTED)} #{sgr(result.title, fg: selected ? TEXT : TEXT, bold: selected)}"
        line = fit("#{prefix}#{body}", width)
        selected ? pane_line(SELECTED_BG, line) : line
      end

      def detail_lines_for(result, width)
        lines = []
        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        source = result.source.to_s
        source_suffix = source.empty? || source == platform || source == "platform" ? "" : " #{sgr("(#{source})", fg: MUTED)}"
        lines << fit("#{result_status_pill(result)} #{sgr(platform, fg: TEXT, bold: true)}#{source_suffix}", width)
        lines << fit(sgr(result.title, fg: TEXT, bold: true), width)
        link = result.primary_link.to_s
        unless link.empty?
          wrap_text(link, width).first(2).each { |part| lines << sgr(part, fg: CYAN) }
        end
        lines << fit("#{sgr(result.kind, fg: GOLD)} · #{sgr(result.category, fg: MUTED)} · #{sgr(result.target_type, fg: MUTED)}=#{sgr(result.target_value, fg: TEXT)}", width)
        lines << "#{sgr(t('common.confidence'), fg: MUTED)} #{confidence_bar(result.confidence, 10)} #{sgr(format('%.2f', result.confidence), fg: TEXT, bold: true)}"
        if result.not_found?
          wrap_text(t("tui.results.not_found_hint"), width).first(4).each { |part| lines << sgr(part, fg: MUTED) }
        elsif result.gated? && !offline_miss_result?(result)
          wrap_text(t("tui.results.gated_hint"), width).first(4).each { |part| lines << sgr(part, fg: AMBER) }
        end

        evidence = result.evidence || {}
        unless evidence.empty? || (evidence.keys - ["recent_posts"]).empty?
          lines << ""
          lines << sgr(t("tui.results.evidence"), fg: GOLD, bold: true)
          evidence.keys.reject { |key| key.to_s == "recent_posts" }.sort.first(18).each do |key|
            value = format_evidence(evidence[key])
            lines << fit("#{sgr(key, fg: MUTED)}: #{sgr(value, fg: TEXT)}", width)
          end
        end

        lines.concat(further_investigation_lines(result, width)) if result.kind == "employee_lead"

        posts = recent_posts_for(result)
        unless posts.empty?
          lines << ""
          lines << sgr(t("tui.results.recent_posts", count: posts.length), fg: GOLD, bold: true)
          posts.each do |post|
            published = post["published_at"].to_s[0, 10]
            title = post["title"].to_s.empty? ? post["summary"].to_s : post["title"].to_s
            lines << fit("#{sgr('•', fg: RED, bold: true)} #{sgr(published, fg: MUTED)} #{sgr(title, fg: TEXT)}", width)
            summary = post["summary"].to_s
            if !summary.empty? && summary != title
              wrap_text(summary, [width - 2, 10].max).first(2).each { |part| lines << fit("  #{sgr(part, fg: MUTED)}", width) }
            end
            post_url = post["url"].to_s
            lines << fit("  #{sgr(post_url, fg: CYAN)}", width) unless post_url.empty?
          end
        end

        raw = result.raw_meta || {}
        unless raw.empty?
          lines << ""
          lines << sgr(t("tui.results.raw"), fg: GOLD, bold: true)
          raw_keys = %w[http_status method attempts cache_hit stale_cache gate_reason probe_performed final_url request_url]
          raw_keys.each do |key|
            next unless raw.key?(key)

            value = format_evidence(raw[key])
            next if value.empty?

            lines << fit("#{sgr(key, fg: MUTED)}: #{sgr(value, fg: TEXT)}", width)
          end
        end
        lines
      end

      def further_investigation_lines(result, width)
        evidence = result.evidence || {}
        company = evidence["company"].to_s
        job_title = (evidence["job_title"] || evidence["role"]).to_s
        followups = followup_results_for(result)
        lines = []
        lines << ""
        lines << sgr(t("tui.results.further_heading", count: followups.length), fg: GOLD, bold: true)
        if followups.empty?
          wrap_text(t("tui.results.further_empty"), width).first(2).each { |part| lines << sgr(part, fg: MUTED) }
        else
          followups.first(6).each do |item|
            kind_label = item.kind == "person_profile" ? t("tui.results.further_profile") : t("tui.results.further_mention")
            lines << fit("#{sgr('•', fg: RED, bold: true)} #{sgr(kind_label, fg: CYAN)} #{sgr(item.title.to_s, fg: TEXT, bold: true)}", width)
            url = item.profile_url.to_s.empty? ? item.url.to_s : item.profile_url.to_s
            wrap_text("  #{url}", width).first(2).each { |part| lines << sgr(part, fg: CYAN) } unless url.empty?
          end
          lines << sgr(t("tui.results.further_more", count: followups.length - 6), fg: MUTED) if followups.length > 6
        end
        lines << sgr(t("tui.results.further_links"), fg: GOLD, bold: true)
        Services::PersonFollowup.search_links(name: result.title.to_s, company: company, title: job_title, locale: @model.lang).first(6).each do |entry|
          wrapped = wrap_text("#{entry['label']}: #{entry['url']}", [width - 2, 10].max).first(2)
          wrapped.each_with_index do |part, index|
            prefix = index.zero? ? "  " : "    "
            lines << fit("#{sgr(prefix, fg: MUTED)}#{sgr(part, fg: index.zero? ? TEXT : CYAN)}", width)
          end
        end
        lines
      end

      def followup_results_for(result)
        outcome = @model.outcome
        return [] unless outcome && result.kind == "employee_lead"

        company = result.evidence["company"].to_s
        outcome.results.select do |item|
          next false if item.equal?(result)
          next false unless %w[person_profile person_media_mention].include?(item.kind)

          evidence = item.evidence || {}
          Services::PersonFollowup.same_name?(evidence["lead_name"], result.title) &&
            (company.empty? || evidence["company"].to_s.empty? || Services::PersonFollowup.same_name?(evidence["company"], company))
        end
      end

      def recent_posts_for(result)
        Services::RecentPosts.for_result(result)
      end

      def format_evidence(value)
        case value
        when nil then ""
        when Hash, Array then JSON.generate(value)
        when Float then value.round(3).to_s
        else value.to_s
        end
      end

      def render_graph(body_h)
        outcome = @model.outcome
        return empty_state(body_h, "tui.graph.empty_title", "tui.graph.empty_body") unless outcome

        graph = outcome.graph
        nodes = @model.graph_visible_nodes
        selected = @model.selected_graph_node
        chart_h = [[(body_h * 0.60).round, 12].max, [body_h - 6, 8].max].min
        bottom_h = [body_h - chart_h - 1, 5].max
        chart_lines = hexagon_chart_lines(graph, @cols - 4, chart_h - 2, nodes: nodes, selected_id: selected&.id)
        chart_box = box(
          title: t("tui.graph.chart_title"), width: @cols, height: chart_h, lines: chart_lines,
          active: true, bg: SURFACE,
          extra: "#{t('tui.graph.nodes_total', count: graph.nodes.size)} · #{t('tui.graph.edges_total', count: graph.edges.size)}"
        )

        left_w = [[(@cols * 0.52).round, 44].max, @cols - 28].min
        right_w = @cols - left_w - 2
        overview = graph_overview_lines(outcome, left_w - 4, [bottom_h - 2, 1].max)
        detail = graph_node_detail_lines(graph, right_w - 4, [bottom_h - 2, 1].max)
        left_box = box(title: t("tui.graph.clusters_title"), width: left_w, height: bottom_h, lines: overview, bg: SURFACE)
        right_extra = selected ? "#{@model.graph_cursor + 1}/#{nodes.length}" : nil
        right_box = box(title: t("tui.graph.node_title"), width: right_w, height: bottom_h, lines: detail, bg: SURFACE, extra: right_extra)
        chart_box + [""] + hcat(left_box, right_box, left_w, right_w)
      end

      # 六边形关系画布：用 ⬢/⬡ 节点、方向感知连线字符与类型配色呈现“警方情报板”式关联图。
      # 布局固定为中心目标 + 最多 6 个外环实体（近似六边形环），始终只画可见节点之间的边，避免 90+ 节点过载。
      def hexagon_chart_lines(graph, width, height, nodes:, selected_id:)
        return [""] * [height, 0].max if height <= 1 || width < 20

        drawing_h = height - 1
        if nodes.empty?
          lines = blank_lines(drawing_h)
          lines << fit(sgr(t("tui.graph.chart_empty"), fg: MUTED), width)
          return lines.first(height)
        end

        grid = Array.new(drawing_h) { Array.new(width) { [" ", nil, nil, false] } }
        cx = width / 2
        cy = drawing_h / 2
        outer = nodes[1..] || []
        rx = [width / 2 - 20, 16].max
        rx = [rx, [width / 2 - 10, 4].max].min
        # 高度充足的大窗口（如 119×60）把外环椭圆纵向拉开，避免关联图缩在中间、上下大片空白。
        ry_cap = drawing_h >= 22 ? 10 : 7
        ry = [[drawing_h / 2 - 2, 3].max, ry_cap].min
        positions = { nodes.first.id => [cx, cy] }
        outer.each_with_index do |node, index|
          angle = (-90 + (360.0 / outer.length) * index) * Math::PI / 180.0
          x = (cx + rx * Math.cos(angle)).round.clamp(1, width - 2)
          y = (cy + ry * Math.sin(angle)).round.clamp(0, drawing_h - 1)
          positions[node.id] = [x, y]
        end

        pairs = {}
        graph.edges.each_value do |edge|
          next unless positions.key?(edge.src) && positions.key?(edge.dst)

          pairs[[edge.src, edge.dst].sort] = true
        end
        pairs.each_key do |key|
          a, b = key
          x0, y0 = positions[a]
          x1, y1 = positions[b]
          highlight = selected_id && (a == selected_id || b == selected_id)
          draw_grid_line(grid, x0, y0, x1, y1, fg: highlight ? CYAN : "#3A465C")
        end

        nodes.each_with_index do |node, index|
          x, y = positions[node.id]
          center = index.zero?
          selected = node.id == selected_id
          color = NODE_COLORS[node.type] || TEXT
          marker = center || selected ? "⬢" : "⬡"
          marker_color = center || selected ? GOLD : color
          grid[y][x] = [marker, marker_color, nil, center || selected]
          label = node.label.to_s
          label_color = center || selected ? GOLD : color
          label_bg = selected ? SELECTED_BG : nil
          if center
            grid[y][x + 1] = [" ", nil, nil, false] if x + 1 < width
            draw_grid_label(grid, x + 2, y, label, fg: label_color, bg: label_bg, bold: true, max_width: width - x - 2)
          elsif x >= cx
            avail = width - (x + 2)
            if avail >= 4
              grid[y][x + 1] = [" ", nil, nil, false] if x + 1 < width
              draw_grid_label(grid, x + 2, y, label, fg: label_color, bg: label_bg, bold: selected, max_width: avail)
            else
              max_w = [x - 2, 1].max
              clipped = @theme_helper.truncate(label, max_w)
              grid[y][x - 1] = [" ", nil, nil, false] if x - 1 >= 0
              draw_grid_label(grid, [x - 2 - visible_width(clipped), 0].max, y, clipped, fg: label_color, bg: label_bg, bold: selected)
            end
          else
            max_w = [x - 2, 1].max
            clipped = @theme_helper.truncate(label, max_w)
            grid[y][x - 1] = [" ", nil, nil, false] if x - 1 >= 0
            draw_grid_label(grid, [x - 2 - visible_width(clipped), 0].max, y, clipped, fg: label_color, bg: label_bg, bold: selected)
          end
        end

        lines = grid.map { |row| grid_row_to_ansi(row) }
        lines << hexagon_chart_legend(width, nodes)
        lines.first(height)
      end

      def draw_grid_label(grid, x, y, text, fg:, bg: nil, bold: false, max_width: nil)
        return if y.negative? || y >= grid.length || x.negative? || x >= grid.first.length

        clipped = max_width ? @theme_helper.truncate(text.to_s, max_width) : text.to_s
        cursor = x
        clipped.each_char do |char|
          char_width = UI::Theme.char_width(char)
          break if cursor + char_width > grid.first.length

          grid[y][cursor] = [char, fg, bg, bold]
          grid[y][cursor + 1] = ["", fg, bg, bold] if char_width == 2 && cursor + 1 < grid.first.length
          cursor += char_width
        end
      end

      def draw_grid_line(grid, x0, y0, x1, y1, fg:)
        dx = x1 - x0
        dy = y1 - y0
        steps = [dx.abs, dy.abs].max
        return if steps.zero?

        char = if dx.abs > dy.abs * 2
                 "─"
               elsif dy.abs > dx.abs * 2
                 "│"
               elsif dx * dy >= 0
                 "╲"
               else
                 "╱"
               end
        (1...steps).each do |step|
          x = (x0 + (dx * step.to_f / steps)).round
          y = (y0 + (dy * step.to_f / steps)).round
          next unless y.between?(0, grid.length - 1) && x.between?(0, grid[y].length - 1)

          grid[y][x] = [char, fg, nil, false]
        end
      end

      def grid_row_to_ansi(cells)
        out = +""
        buffer = +""
        style = nil
        flush = lambda do
          unless buffer.empty?
            out << if style && @color
                     fg, bg, bold = style
                     sgr(buffer, fg: fg, bg: bg, bold: bold)
                   else
                     buffer
                   end
            buffer = +""
          end
        end
        cells.each do |char, fg, bg, bold|
          next if char == ""

          cell_style = fg ? [fg, bg, bold] : nil
          if cell_style != style
            flush.call
            style = cell_style
          end
          buffer << char
        end
        flush.call
        out
      end

      def hexagon_chart_legend(width, nodes)
        parts = [
          sgr("⬢ #{t('tui.graph.legend_center')}", fg: GOLD, bold: true),
          sgr("⬡ #{t('tui.graph.legend_related')}", fg: CYAN)
        ]
        nodes.map(&:type).uniq.each do |type|
          parts << sgr("● #{type}", fg: NODE_COLORS[type] || TEXT)
        end
        parts << sgr(t("tui.graph.select_hint"), fg: MUTED)
        fit(parts.join("  "), width)
      end

      def graph_overview_lines(outcome, width, max_h)
        clusters = outcome.correlations["identity_clusters"] || []
        links = outcome.correlations["cross_links"] || []
        lines = []
        if clusters.empty?
          lines << sgr(t("tui.graph.clusters_empty"), fg: MUTED)
        else
          reserve = links.empty? ? 3 : 3
          budget = [max_h - reserve, 1].max
          clusters.each do |cluster|
            break if lines.length >= budget

            lines << fit("#{sgr('◆', fg: GOLD, bold: true)} #{sgr(cluster['username'].to_s, fg: GOLD, bold: true)} #{sgr("· #{cluster['profile_count']}", fg: MUTED)}", width)
            (cluster["profiles"] || []).each do |profile|
              break if lines.length >= budget

              title = profile["title"].to_s.empty? ? profile["platform"].to_s : profile["title"].to_s
              pct = (profile["confidence"].to_f * 100).round
              lines << fit("  #{sgr('·', fg: CYAN)} #{sgr(fit(profile['platform'].to_s, 12), fg: CYAN)} #{sgr(title, fg: TEXT)} #{sgr("#{pct}%", fg: MUTED)}", width)
            end
          end
        end
        lines << "" if lines.any? && lines.length < max_h
        if lines.length < max_h
          lines << sgr(t("tui.graph.links_title"), fg: GOLD, bold: true)
        end
        if links.empty?
          lines << sgr(t("tui.graph.links_empty"), fg: MUTED) if lines.length < max_h
        else
          links.each do |link|
            break if lines.length >= max_h

            pct = (link["confidence"].to_f * 100).round
            line = "#{sgr(link['src_label'].to_s, fg: TEXT, bold: true)} #{sgr("→ #{link['type']}·#{link['label']}", fg: GOLD)} #{sgr(link['dst_label'].to_s, fg: CYAN)} #{sgr("#{pct}%", fg: MUTED)}"
            lines << fit(line, width)
          end
        end
        lines.first(max_h)
      end

      def graph_node_detail_lines(graph, width, max_h)
        node = @model.selected_graph_node
        return [sgr(t("tui.graph.no_selection"), fg: MUTED)] unless node

        color = NODE_COLORS[node.type] || TEXT
        lines = []
        lines << fit("#{sgr('⬢', fg: color, bold: true)} #{sgr(node.label.to_s, fg: TEXT, bold: true)} #{sgr("· #{node.type}", fg: color)}", width)
        lines << fit(sgr("id: #{node.id}", fg: MUTED), width)
        (node.attributes || {}).first(2).each do |key, value|
          lines << fit("#{sgr(key.to_s, fg: MUTED)}: #{sgr(truncate_value(value), fg: TEXT)}", width)
        end
        edges = graph.edges.values.select { |edge| edge.src == node.id || edge.dst == node.id }
        lines << ""
        lines << sgr("#{t('tui.graph.node_edges')} (#{edges.length})", fg: GOLD, bold: true)
        if edges.empty?
          lines << sgr(t("tui.graph.node_edges_empty"), fg: MUTED)
        else
          edges.each do |edge|
            outgoing = edge.src == node.id
            other_id = outgoing ? edge.dst : edge.src
            other = graph.node(other_id)
            label = [edge.type, edge.label].reject { |part| part.to_s.empty? }.join("·")
            arrow = outgoing ? "→" : "←"
            pct = (edge.confidence.to_f * 100).round
            lines << fit("#{sgr(arrow, fg: CYAN, bold: true)} #{sgr(label, fg: GOLD)} #{sgr(other ? other.label.to_s : other_id.to_s, fg: TEXT)} #{sgr("#{pct}%", fg: MUTED)}", width)
          end
        end
        if lines.length > max_h
          scroll = [[@model.graph_scroll, 0].max, [lines.length - max_h, 0].max].min
          visible = lines[scroll, max_h].to_a
          if visible.any? && scroll + max_h < lines.length
            hidden = lines.length - scroll - max_h + 1
            visible[-1] = sgr("… +#{hidden} more (PgUp/PgDn)", fg: MUTED)
          end
          visible
        else
          lines
        end
      end

      def truncate_value(value, limit = 36)
        text = value.is_a?(Hash) || value.is_a?(Array) ? JSON.generate(value) : value.to_s
        text.length > limit ? "#{text[0, limit - 1]}…" : text
      end

      def short_node(id)
        value = id.to_s
        return value if value.length <= 34

        "#{value[0, 14]}…#{value[-16..]}"
      end

      def render_runs(body_h)
        return empty_state(body_h, "tui.runs.detail_title", "tui.runs.empty", "tui.runs.detail_hint") if @model.runs.empty?

        left_w = [[(@cols * 0.46).round, 42].max, 58].min
        right_w = @cols - left_w - 2
        left_inner = left_w - 4
        list_h = body_h - 2
        runs = @model.runs
        start = window_start(@model.run_cursor, runs.length, list_h)
        rows = runs[start, list_h].to_a.each_with_index.map do |run, offset|
          index = start + offset
          selected = index == @model.run_cursor
          color, icon = run_status_style(run.status)
          counts = run.counts
          prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
          line = "#{prefix}#{sgr(icon, fg: color, bold: true)} #{sgr(run.started_at.utc.strftime('%m-%d %H:%M'), fg: MUTED)} #{sgr(fit(run.seed_summary, 26), fg: selected ? TEXT : TEXT, bold: selected)} #{sgr("F#{counts['found']} G#{counts['gated_manual']} E#{counts['error']}", fg: MUTED)}"
          fitted = fit(line, left_inner)
          selected ? pane_line(SELECTED_BG, fitted) : fitted
        end
        extra = "#{@model.run_cursor + 1}/#{runs.length}"
        left_box = box(title: t("history.title"), width: left_w, height: body_h, lines: rows, active: true, bg: SURFACE, extra: extra)

        run = @model.selected_run
        lines = []
        if run
          counts = run.counts
          color, icon = run_status_style(run.status)
          pill = sgr(" #{icon} #{run.status} ", fg: BG, bg: color, bold: true)
          lines << fit(sgr(run.id, fg: GOLD, bold: true), right_w - 4)
          lines << "#{pill}  #{sgr(run.started_at.utc.strftime('%Y-%m-%d %H:%M:%S UTC'), fg: MUTED)}"
          lines << ""
          lines << fit("#{sgr(t('report.duration'), fg: MUTED)}: #{sgr(format('%.2fs', run.duration_seconds.to_f), fg: TEXT, bold: true)}", right_w - 4)
          lines << fit("#{sgr(t('history.columns.seeds'), fg: MUTED)}: #{sgr(run.seed_summary, fg: TEXT)}", right_w - 4)
          lines << fit("#{sgr(t('report.categories'), fg: MUTED)}: #{sgr(run.categories.join(', '), fg: TEXT)}", right_w - 4)
          lines << ""
          lines << fit("#{sgr('● FOUND', fg: GREEN, bold: true)} #{counts['found']}  #{sgr('◐ GATED_MANUAL', fg: AMBER, bold: true)} #{counts['gated_manual']}", right_w - 4)
          lines << fit("#{sgr('○ NOT_FOUND', fg: MUTED, bold: true)} #{counts['not_found']}  #{sgr('✖ ERROR', fg: ERROR_RED, bold: true)} #{counts['error']}  #{sgr('– SKIPPED', fg: MUTED)} #{counts['skipped']}", right_w - 4)
          lines << fit("#{sgr(t('report.col.new'), fg: MUTED)}: #{sgr(counts['new_findings'].to_s, fg: CYAN, bold: true)}   #{sgr(t('scan.terminal.labels.previous'), fg: MUTED)}: #{sgr(run.previous_run_id || t('tui.runs.previous_none'), fg: TEXT)}", right_w - 4)
          lines << ""
          wrap_text(t("tui.runs.detail_hint"), right_w - 4).each { |part| lines << sgr(part, fg: CYAN, bold: true) }
          wrap_text(t("tui.help.line.legal"), right_w - 4).first(3).each { |part| lines << sgr(part, fg: MUTED) }
        else
          lines << sgr(t("tui.runs.empty"), fg: MUTED)
        end
        right_box = box(title: t("tui.runs.detail_title"), width: right_w, height: body_h, lines: lines, bg: SURFACE)
        hcat(left_box, right_box, left_w, right_w).first(body_h)
      end

      def render_catalog(body_h)
        return empty_state(body_h, "tui.tab.catalog", "catalog.no_results") unless @model.catalog

        left_w = [[(@cols * 0.30).round, 28].max, 36].min
        right_w = @cols - left_w - 2
        categories = @model.catalog_categories
        left_inner = left_w - 4
        list_h = body_h - 2
        start = window_start(@model.catalog_cursor, categories.length, list_h)
        rows = categories[start, list_h].to_a.each_with_index.map do |category, offset|
          index = start + offset
          selected = index == @model.catalog_cursor
          prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
          line = "#{prefix}#{sgr(fit(category.name, left_inner - 10), fg: selected ? GOLD : TEXT, bold: selected)}#{sgr(fit(category.count.to_s, 6, align: :right), fg: MUTED)}"
          fitted = fit(line, left_inner)
          selected ? pane_line(SELECTED_BG, fitted) : fitted
        end
        left_box = box(title: t("tui.tab.catalog"), width: left_w, height: body_h, lines: rows, active: true, bg: SURFACE,
                       extra: "#{@model.catalog_cursor + 1}/#{categories.length}")

        category = @model.selected_category
        tools = @model.selected_category_tools
        inner_w = right_w - 4
        inner_h = body_h - 2
        per_tool = 4
        visible_tools = [inner_h / per_tool, 1].max
        tool_scroll = [@model.selected_catalog_tool_scroll, [tools.length - visible_tools, 0].max].min
        slice = tools[tool_scroll, visible_tools].to_a
        tool_lines = []
        slice.each do |tool|
          price_color = case tool.pricing.downcase
                        when "free" then GREEN
                        when "freemium" then AMBER
                        else MUTED
                        end
          price = tool.pricing.to_s.empty? ? "" : sgr(" #{tool.pricing} ", fg: BG, bg: price_color, bold: true)
          tool_lines << fit("#{sgr('▸', fg: RED, bold: true)} #{sgr(tool.name, fg: CYAN, bold: true)} #{price}", inner_w)
          tool_lines << fit(sgr(tool.url, fg: MUTED), inner_w)
          desc_lines = wrap_text(tool.description.empty? ? tool.best_for : tool.description, inner_w).first(2)
          desc_lines << "" while desc_lines.length < 2
          desc_lines.each { |part| tool_lines << sgr(part, fg: TEXT) }
        end
        if slice.empty?
          tool_lines << ""
          tool_lines << sgr(t("tui.catalog.no_tools"), fg: MUTED)
        end
        extra = if tools.empty?
                  nil
                else
                  from = tool_scroll + 1
                  to = [tool_scroll + slice.length, tools.length].min
                  t("tui.catalog.tools_range", from: from, to: to, total: tools.length)
                end
        right_box = box(title: t("tui.catalog.tools_title", category: category ? category.name : ""), width: right_w, height: body_h,
                        lines: tool_lines, bg: SURFACE, extra: extra)
        hcat(left_box, right_box, left_w, right_w).first(body_h)
      end

      # 实时情报流（Live Feed）：赛博朋克风格的全屏全球信号面板。
      # 宽屏为双栏：左侧信号矩阵（动态频谱、频道计数条、来源在线状态），右侧实时列表 + 选中信号详情；
      # 中等/紧凑布局自动退化为单栏全宽列表 + 详情，窄屏仍保证几何尺寸与可读性。
      def render_live(body_h)
        return blank_lines(body_h) if body_h <= 0

        ticker = fit(live_ticker_line(@cols - 2), @cols - 2)
        columns_h = [body_h - 1, 4].max
        left_w = [[(@cols * 0.36).round, 34].max, 46].min
        right_w = [@cols - left_w - 2, 20].max
        left_box = box(
          title: t("tui.live.matrix_title"), width: left_w, height: columns_h,
          lines: live_sidebar_lines(left_w - 4, columns_h - 2), active: true, bg: SURFACE
        )
        detail_h = [[columns_h / 3, 7].max, 9].min
        detail_h = [columns_h - 4, detail_h].min
        list_h = [columns_h - detail_h - 1, 3].max
        list_box = box(
          title: t("tui.live.feed_title"), width: right_w, height: list_h,
          lines: live_list_lines(right_w - 4, list_h - 2), bg: SURFACE, extra: live_feed_counter
        )
        detail_box = box(
          title: t("tui.live.detail_title"), width: right_w, height: detail_h,
          lines: live_detail_lines(right_w - 4), bg: SURFACE
        )
        right = list_box + [""] + detail_box
        columns = hcat(left_box, right, left_w, right_w).first(columns_h)
        ([ticker] + columns).first(body_h)
      end

      def render_live_compact(body_h)
        return blank_lines(body_h) if body_h <= 0

        ticker = fit(live_ticker_line(@cols - 2), @cols - 2)
        filter_line = fit(live_filter_bar(@cols - 2), @cols - 2)
        remaining = [body_h - 2, 2].max
        detail_h = remaining >= 15 ? [[remaining / 3, 6].max, 9].min : 0
        list_h = detail_h.positive? ? [remaining - detail_h - 1, 3].max : remaining
        list_box = box(
          title: t("tui.live.feed_title"), width: @cols, height: list_h,
          lines: live_list_lines(@cols - 4, list_h - 2), active: true, bg: SURFACE, extra: live_feed_counter
        )
        lines = [ticker, filter_line] + list_box
        if detail_h.positive?
          lines << ""
          lines.concat(box(
            title: t("tui.live.detail_title"), width: @cols, height: detail_h,
            lines: live_detail_lines(@cols - 4), bg: SURFACE
          ))
        end
        lines.first(body_h)
      end

      def live_ticker_line(width)
        status = if @model.live_paused
                   sgr("⏸ #{t('tui.live.paused')}", fg: AMBER, bold: true)
                 elsif @model.live_refreshing
                   sgr("#{live_spinner} #{t('tui.live.syncing')}", fg: CYAN, bold: true)
                 elsif @model.offline_mode?
                   sgr("◌ #{t('tui.live.status.offline')}", fg: AMBER, bold: true)
                 else
                   dot = @model.live_tick.even? ? "●" : "◉"
                   sgr("#{dot} #{t('tui.live.live')}", fg: GREEN, bold: true)
                 end
        clock = sgr("UTC #{Time.now.utc.strftime('%H:%M:%S')}", fg: CYAN, bold: true)
        countdown = if @model.offline_mode?
                      ""
                    elsif @model.live_paused
                      sgr(t("tui.live.paused"), fg: AMBER)
                    elsif (seconds = @model.live_next_refresh_seconds)
                      sgr(t("tui.live.refresh_in", time: format("%02d:%02d", seconds.to_i / 60, seconds.to_i % 60)), fg: MUTED)
                    else
                      ""
                    end
        prefix = [status, clock, countdown, sgr("◈ #{@model.live_filtered_items.length}/#{@model.live_items.length}", fg: GOLD, bold: true)].reject(&:empty?).join("  ")
        available = [width - visible_width(prefix) - 4, 8].max
        headline = @model.live_items.first(12).map { |item| item["title"].to_s }.reject(&:empty?).join("  ◆  ")
        headline = t("tui.live.loading") if headline.empty? && @model.live_refreshing
        headline = t("tui.live.empty") if headline.empty?
        span = [headline.length + 7, 1].max
        offset = @model.live_items.empty? ? 0 : (@model.live_tick * 2) % span
        scroll = (headline + "   ◆   " + headline)[offset, 600].to_s
        fit("#{prefix}  #{sgr('▸', fg: RED, bold: true)} #{sgr(fit(scroll, available), fg: TEXT)}", width)
      end

      def live_clock_text
        "UTC #{Time.now.utc.strftime('%H:%M:%S')}"
      end

      def live_spinner
        LIVE_SPINNER[@model.live_tick % LIVE_SPINNER.length]
      end

      def live_feed_counter
        "#{@model.live_filtered_items.length}/#{@model.live_items.length} · #{t("tui.live.cat.#{@model.live_filter}")}"
      end

      def live_filter_bar(width)
        parts = Model::LIVE_FILTERS.map do |filter|
          label = t("tui.live.cat.#{filter}")
          if @model.live_filter == filter
            sgr(" #{label} ", fg: BG, bg: LIVE_CATEGORY_COLORS.fetch(filter, GOLD), bold: true)
          else
            sgr(" #{label} ", fg: MUTED)
          end
        end.join(" ")
        left = "#{sgr('▸', fg: RED, bold: true)} #{parts}"
        right = sgr("#{@model.live_filtered_items.length}/#{@model.live_items.length}", fg: MUTED)
        fit(left_right(left, right, width), width)
      end

      def live_sidebar_lines(width, height)
        width = [width, 12].max
        lines = []
        lines << fit(sgr("▚▞▚▞  #{t('tui.live.stream_label')}  ▞▚▞▚", fg: GREEN, bold: true), width)
        lines << live_spectrum_line(width)
        lines << ""
        lines << fit(sgr("▸ #{t('tui.live.channels')}", fg: CYAN, bold: true), width)
        counts = @model.live_category_counts
        total = [@model.live_items.length, 1].max
        lines << live_channel_line("all", @model.live_items.length, total, @model.live_filter == "all", width)
        Services::LiveFeed::CATEGORIES.each do |category|
          lines << live_channel_line(category, counts[category].to_i, total, @model.live_filter == category, width)
        end
        lines << ""
        lines << fit(sgr("▸ #{t('tui.live.sources')}", fg: CYAN, bold: true), width)
        if @model.live_sources.empty?
          lines << fit(sgr("  · #{t('tui.live.loading')}", fg: MUTED), width)
        else
          @model.live_sources.each do |source|
            status = source["status"].to_s
            color = LIVE_SOURCE_STATUS_COLORS.fetch(status, MUTED)
            icon = status == "ok" ? "●" : (status == "empty" ? "○" : "◌")
            label = source["label"].to_s
            label_w = [width - 15, 8].max
            line = " #{sgr(icon, fg: color, bold: true)} #{sgr(fit(label, label_w), fg: TEXT)} #{sgr(fit(source['count'].to_i.to_s, 3, align: :right), fg: MUTED)} #{sgr(live_status_label(status), fg: color, bold: status == "ok")}"
            lines << fit(line, width)
          end
        end
        lines << ""
        if @model.live_paused
          wrap_text(t("tui.live.paused_hint"), width).each { |part| lines << sgr(part, fg: AMBER, bold: true) }
        elsif @model.live_error
          wrap_text("#{live_status_label('error')}: #{@model.live_error}", width).each { |part| lines << sgr(part, fg: ERROR_RED) }
        end
        wrap_text(t("tui.live.filter_hint"), width).each { |part| lines << sgr(part, fg: MUTED) }
        lines.first([height, 1].max)
      end

      def live_spectrum_line(width)
        bars = %w[▁ ▂ ▃ ▄ ▅ ▆ ▇ █]
        count = [width, 6].max
        chars = Array.new(count) do |index|
          phase = (@model.live_tick + (index * 3) + (@model.live_items.length % 5)) % 16
          height_index = ((phase <= 7 ? phase : 15 - phase) * (bars.length - 1) / 7.0).round
          bars[height_index]
        end.join
        sgr(chars, fg: @model.live_tick.even? ? GREEN : CYAN, bold: true)
      end

      def live_channel_line(category, count, total, selected, width)
        color = LIVE_CATEGORY_COLORS.fetch(category, GOLD)
        icon = LIVE_CATEGORY_ICONS.fetch(category, "◈")
        label = t("tui.live.cat.#{category}")
        label_w = 8
        bar_w = [[width - 19, 5].max, 12].min
        ratio = total.positive? ? (count.to_f / total) : 0.0
        filled = (ratio * bar_w).round
        bar = sgr("█" * filled, fg: color, bold: true) + sgr("░" * (bar_w - filled), fg: DIM)
        prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
        line = "#{prefix}#{sgr(icon, fg: color, bold: true)} #{sgr(fit(label, label_w), fg: selected ? color : TEXT, bold: selected)} #{sgr(fit(count.to_s, 3, align: :right), fg: TEXT)} #{bar}"
        selected ? pane_line(SELECTED_BG, fit(line, width)) : fit(line, width)
      end

      def live_list_lines(width, height)
        rows = [height, 1].max
        items = @model.live_filtered_items
        if items.empty?
          lines = []
          if @model.live_refreshing
            lines << sgr("#{live_spinner} #{t('tui.live.loading')}", fg: CYAN, bold: true)
          elsif @model.live_error
            lines << fit(sgr("✖ #{@model.live_error}", fg: ERROR_RED), width)
            lines << fit(sgr(t("tui.live.filter_hint"), fg: MUTED), width)
          elsif @model.offline_mode? || @model.live_sources.any? { |source| source["status"].to_s == "offline" }
            lines << fit(sgr(t("tui.live.offline"), fg: AMBER, bold: true), width)
          elsif @model.live_paused
            lines << fit(sgr(t("tui.live.paused_hint"), fg: AMBER, bold: true), width)
          else
            lines << fit(sgr(t("tui.live.empty"), fg: MUTED), width)
          end
          return lines.first(rows)
        end

        start = window_start(@model.live_cursor, items.length, rows)
        items[start, rows].to_a.each_with_index.map do |item, offset|
          index = start + offset
          selected = index == @model.live_cursor
          category = item["category"].to_s
          color = LIVE_CATEGORY_COLORS.fetch(category, GOLD)
          timestamp = item["timestamp"].to_i
          time = timestamp.positive? ? Time.at(timestamp).utc.strftime("%H:%M") : "--:--"
          badge = fit(t("tui.live.cat.#{category}").upcase, 8, align: :center)
          prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
          line = "#{prefix}#{sgr(time, fg: selected ? GOLD : MUTED, bold: selected)} #{sgr(badge, fg: BG, bg: color, bold: true)} #{sgr(item['title'].to_s, fg: TEXT, bold: selected)}"
          fitted = fit(line, width)
          selected ? pane_line(SELECTED_BG, fitted) : fitted
        end
      end

      def live_detail_lines(width)
        item = @model.selected_live_item
        return [fit(sgr(t("tui.live.no_selection"), fg: MUTED), width)] unless item

        category = item["category"].to_s
        color = LIVE_CATEGORY_COLORS.fetch(category, GOLD)
        lines = []
        badge = sgr(" #{t("tui.live.cat.#{category}")} ", fg: BG, bg: color, bold: true)
        time = item["published_at"].to_s.empty? ? "—" : format_live_time(item["published_at"])
        lines << fit("#{badge} #{sgr(item['source'].to_s, fg: CYAN, bold: true)} #{sgr("· #{time}", fg: MUTED)}", width)
        wrap_text(item["title"].to_s, width).first(2).each { |part| lines << sgr(part, fg: TEXT, bold: true) }
        summary = item["summary"].to_s
        unless summary.empty?
          lines << fit(sgr(summary, fg: MUTED), width)
        end
        tags = Array(item["tags"]).map(&:to_s).reject(&:empty?)
        unless tags.empty?
          lines << fit("#{sgr("#{t('tui.live.tag')}:", fg: MUTED)} #{sgr(tags.map { |tag| "##{tag}" }.join(' '), fg: VIOLET)}", width)
        end
        url = item["url"].to_s
        unless url.empty?
          lines << fit("#{sgr('↗', fg: GREEN, bold: true)} #{sgr(url, fg: CYAN)}", width)
        end
        if @model.live_fetched_at
          lines << fit(sgr(t("tui.live.updated", time: @model.live_fetched_at.utc.strftime("%H:%M:%S")), fg: MUTED), width)
        end
        lines
      end

      def format_live_time(value)
        Time.iso8601(value.to_s).utc.strftime("%m-%d %H:%M UTC")
      rescue ArgumentError
        value.to_s
      end

      def live_status_label(status)
        key = "tui.live.status.#{status}"
        label = t(key)
        label == key ? status.to_s.upcase : label
      end

      def render_settings(body_h)
        box_w = [[@cols - 8, 96].min, 60].max
        lines = []
        label_w = [[box_w - 4 - 28, 30].max, 44].min
        Model::SETTINGS_ITEMS.each_with_index do |item, index|
          selected = index == @model.settings_cursor
          editing = @model.settings_editing == item[:key]
          prefix = selected ? sgr("▸ ", fg: RED, bold: true) : "  "
          label = sgr(fit(t(item[:label]), label_w), fg: selected || editing ? GOLD : TEXT, bold: selected || editing)
          value = setting_value(item, editing, box_w - 4 - label_w - 4)
          line = fit("#{prefix}#{label}  #{value}", box_w - 4)
          lines << (selected ? pane_line(SELECTED_BG, line) : line)
          lines << "" if selected && index == 0
        end
        lines << ""
        wrap_text(t("tui.help.line.settings"), box_w - 4).each { |part| lines << sgr(part, fg: MUTED) }
        lines << ""
        wrap_text(t("tui.help.line.legal"), box_w - 4).first(2).each { |part| lines << sgr(part, fg: MUTED) }
        box_lines = box(title: t("tui.settings.title"), width: box_w, height: body_h, lines: lines, active: true, bg: SURFACE,
                        extra: "#{@model.settings_cursor + 1}/#{Model::SETTINGS_ITEMS.length}")
        center_block(box_lines, @cols, box_w).first(body_h)
      end

      def setting_value(item, editing, width)
        if editing
          return edit_visible(@model.edit_buffer, @model.edit_cursor, [width, 8].max)
        end

        case item[:kind]
        when :language
          sgr(I18n.locale_name(@model.lang), fg: GOLD, bold: true) + sgr("  ↻", fg: CYAN)
        when :text
          value = @model.config.proxy
          value.nil? ? sgr(t("tui.settings.placeholder.proxy"), fg: DIM) : sgr(fit(value, [width, 8].max), fg: TEXT, bold: true)
        when :int, :float
          sgr(@model.config.get(item[:config_key]).to_s, fg: TEXT, bold: true) + sgr("  ←→", fg: MUTED)
        when :bool
          enabled = @model.config.get(item[:config_key]) == true
          if enabled
            sgr("▣ #{t('common.yes')}", fg: GREEN, bold: true)
          else
            sgr("▢ #{t('common.no')}", fg: MUTED)
          end
        when :theme
          current = @model.config.get(item[:config_key]).to_s
          sgr("◈ #{t("tui.themes.#{current}")}", fg: GOLD, bold: true) + sgr("  ←→", fg: MUTED)
        when :readonly
          value = item[:key] == :data_dir ? @model.config.data_dir : @model.config.path
          sgr(fit(value.to_s, [width, 8].max), fg: MUTED, dim: true)
        else
          ""
        end
      end
    end
  end
end
