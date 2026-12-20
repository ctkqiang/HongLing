# frozen_string_literal: true

module HongLing
  module Report
    # 终端摘要：顶部是运行面板与状态徽章，随后按 FOUND、GATED_MANUAL、ERROR、SKIPPED、NOT_FOUND
    # 分组展示。FOUND/GATED/ERROR 使用表格，长列表默认展示前 30 行并提示完整结果在导出报告中；
    # NOT_FOUND 与 SKIPPED 用紧凑网格列出平台名，避免 482 个全球平台规则把终端刷屏。
    class TerminalReport
      MAX_ROWS = 30

      def initialize(theme: UI::Theme.new, lang: "en")
        @theme = theme
        @ui = UI::Renderer.new(theme: theme)
        @lang = lang
      end

      def render(outcome)
        lines = []
        lines << ""
        lines << header_panel(outcome)
        lines << ""
        lines.concat(diff_section(outcome))
        lines << ""
        lines.concat(found_section(outcome))
        lines.concat(recent_posts_section(outcome))
        lines.concat(gated_section(outcome))
        lines.concat(error_section(outcome))
        lines.concat(compact_section(outcome, "SKIPPED", "skipped", icon: :empty))
        lines.concat(compact_section(outcome, "NOT_FOUND", "not_found", icon: :empty))
        lines.concat(reports_section(outcome))
        lines << ""
        lines.join("\n")
      end

      private

      def t(key, vars = {})
        I18n.t(@lang, key, vars)
      end

      def th
        @theme
      end

      def ui
        @ui
      end

      def header_panel(outcome)
        run = outcome.run
        counts = outcome.counts
        badge = th.paint(" #{th.glyph(:diamond)} #{t('terminal.title')} ", :brand)
        lines = ui.kv([
          [t("scan.terminal.labels.target"), run.seed_summary.empty? ? "—" : run.seed_summary],
          [t("scan.terminal.labels.categories"), run.categories.join(", ")],
          [t("scan.terminal.labels.run_id"), th.paint(run.id, :bold_white)],
          [t("scan.terminal.labels.status"), status_text(run.status)],
          [t("scan.terminal.labels.previous"), run.previous_run_id ? th.paint(run.previous_run_id, :bold_white) : t("terminal.previous_none")],
          [t("scan.terminal.labels.elapsed"), ui.format_duration(run.duration_seconds.to_f)],
          [t("scan.terminal.labels.results"), "#{counts['total']} (#{t('terminal.new_badge', count: counts['new_findings'])})"]
        ], indent: 0, label_width: 12)
        lines << :divider
        badges = [
          ui.status_badge("FOUND").sub("FOUND", "FOUND #{counts['found']}"),
          ui.status_badge("GATED_MANUAL").sub("GATED_MANUAL", "GATED_MANUAL #{counts['gated_manual']}"),
          ui.status_badge("NOT_FOUND").sub("NOT_FOUND", "NOT_FOUND #{counts['not_found']}"),
          ui.status_badge("ERROR").sub("ERROR", "ERROR #{counts['error']}")
        ].join(" ")
        lines << badges
        lines << th.paint("#{th.glyph(:flag)} #{t('scan.hint.dorks')}", :muted)
        ui.panel(lines, title: badge, right_title: th.paint("● #{t('terminal.badge')}", :bold_red), border_style: :accent)
      end

      def status_text(status)
        label = t("status.lower.#{status}")
        status == "completed" ? th.paint(label, :bold_green) : th.paint(label, :bold_yellow)
      rescue StandardError
        status.to_s
      end

      def diff_section(outcome)
        diff = outcome.diff
        out = [ui.section(t("scan.terminal.section.new"))]
        if diff.baseline?
          out << "  #{th.paint(t('scan.first_run'), :muted)}"
          return out
        end
        if diff.new_count.zero? && diff.downgraded.empty?
          out << "  #{th.paint(t('scan.terminal.no_new'), :muted)}"
        else
          diff.new_findings.each { |result| out << "  #{th.paint('+', :bold_green)} #{new_line(result, result.status)}" }
          diff.upgraded.each { |entry| out << "  #{th.paint('↑', :bold_cyan)} #{new_line(entry[:result], 'GATED_MANUAL → FOUND')}" }
          diff.downgraded.each do |entry|
            out << "  #{th.paint('-', :bold_yellow)} #{new_line(entry[:previous], "→ #{entry[:current_status]}")}"
          end
        end
        out << "  #{th.paint(t('diff.base', run_id: diff.previous_run_id), :muted)}"
        out
      end

      def new_line(result, status_label)
        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        link = result.primary_link.to_s
        detail = [result.title, ui.truncate(link, 72)].reject(&:empty?).join(" · ")
        "#{th.paint(status_label.ljust(18), :bold_cyan)} #{th.paint(ui.truncate(platform, 18), :bold_white)}  #{ui.truncate(result.target_value, 28)}  #{th.paint(detail, :muted)}"
      end

      def found_section(outcome)
        results = outcome.results.select(&:found?)
        out = [ui.section("FOUND (#{results.length})")]
        return out if results.empty?

        shown = results.first(MAX_ROWS)
        rows = shown.map do |result|
          [
            ui.truncate(platform_label(result), 24), ui.truncate(result.kind, 14), ui.truncate(result.target_value, 26),
            ui.truncate(result.title, 34), format("%.2f", result.confidence), ui.truncate(result.primary_link, 52)
          ]
        end
        headers = [
          t("terminal.col.platform"), t("terminal.col.kind"), t("terminal.col.target"),
          t("terminal.col.title"), t("terminal.col.confidence"), t("terminal.col.link")
        ]
        out.concat(table_with_width(headers, rows, align: [:left, :left, :left, :left, :right, :left]))
        out << "  #{th.paint(t('scan.terminal.showing', shown: shown.length, total: results.length), :muted)}" if results.length > shown.length
        out << ""
        out
      end

      # 在终端摘要中展示已确认社交档案的最近 5 条公开动态，每条包含日期、标题和链接。
      def recent_posts_section(outcome)
        entries = outcome.results.select(&:found?).filter_map do |result|
          posts = Services::RecentPosts.for_result(result)
          [result, posts] unless posts.empty?
        end
        return [] if entries.empty?

        out = [ui.section(t("report.section.recent_posts"))]
        entries.each do |result, posts|
          account = [platform_label(result), result.target_value].reject { |part| part.to_s.empty? }.join(" · ")
          out << "  #{th.paint(ui.truncate(account, 64), :bold_white)}"
          posts.each_with_index do |post, index|
            date = post["published_at"].to_s[0, 10]
            title = post["title"].to_s.empty? ? post["summary"].to_s : post["title"].to_s
            out << "    #{th.paint("#{index + 1}.", :bold_cyan)} #{th.paint(ui.truncate([date, title].reject(&:empty?).join('  '), 96), :muted)}"
            post_url = post["url"].to_s
            out << "       #{th.paint(ui.truncate(post_url, 96), :muted)}" unless post_url.empty?
          end
          out << ""
        end
        out
      end

      def gated_section(outcome)
        results = outcome.results.select(&:gated?)
        out = [ui.section("GATED_MANUAL (#{results.length})")]
        return out if results.empty?

        shown = results.first(MAX_ROWS)
        rows = shown.map do |result|
          manual = result.primary_link.to_s
          [ui.truncate(platform_label(result), 22), ui.truncate(result.target_value, 22),
           ui.truncate(result.evidence["gate_reason"].to_s, 28), ui.truncate(manual, 62)]
        end
        headers = [t("terminal.col.platform"), t("terminal.col.target"), t("terminal.col.reason"), t("terminal.col.manual")]
        out.concat(table_with_width(headers, rows))
        out << "  #{th.paint(t('scan.terminal.showing', shown: shown.length, total: results.length), :muted)}" if results.length > shown.length
        out << ""
        out
      end

      def error_section(outcome)
        results = outcome.results.select(&:error?)
        out = [ui.section("ERROR (#{results.length})")]
        return out if results.empty?

        shown = results.first(MAX_ROWS)
        rows = shown.map do |result|
          error_text = result.evidence["error"].to_s.empty? ? result.evidence["http_status"].to_s : result.evidence["error"].to_s
          [ui.truncate(platform_label(result), 22), ui.truncate(result.target_value, 24), ui.truncate(result.title, 30), ui.truncate(error_text, 56)]
        end
        headers = [t("terminal.col.platform"), t("terminal.col.target"), t("terminal.col.title"), t("terminal.col.error")]
        out.concat(table_with_width(headers, rows))
        out << "  #{th.paint(t('scan.terminal.showing', shown: shown.length, total: results.length), :muted)}" if results.length > shown.length
        out << ""
        out
      end

      def compact_section(outcome, status, locale_key, icon: nil)
        results = outcome.results.select { |result| result.status == status }
        return [] if results.empty?

        out = [ui.section("#{status} (#{results.length})")]
        names = results.map { |result| platform_label(result) }
        out.concat(ui.compact_grid(names, columns: 4, indent: 2))
        out << ""
        out
      end

      def reports_section(outcome)
        reports = outcome.reports || {}
        return [] if reports.empty?

        out = [ui.section(t("terminal.reports"))]
        reports.each { |format, path| out << "  #{th.paint(format.to_s.ljust(5), :bold_cyan)} #{path}" }
        out
      end

      def platform_label(result)
        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        source = result.source.to_s
        if !source.empty? && source != platform && source != "platform" && result.kind != "profile" && result.kind != "org_profile"
          "#{platform} (#{source})"
        else
          platform
        end
      end

      def table_with_width(headers, rows, align: [])
        widths = headers.each_with_index.map do |header, index|
          ([header] + rows.map { |row| row[index].to_s }).map { |cell| th.visible_width(cell) }.max
        end
        total = widths.sum + (2 * (headers.length - 1)) + 2
        max_width = [th.width - 2, 40].max
        if total > max_width
          # 超出终端宽度时优先压缩最后一列（链接/错误信息），保持前面标识列可读。
          overflow = total - max_width
          widths[-1] = [widths[-1] - overflow, 12].max
          rows = rows.map do |row|
            row.each_with_index.map { |cell, index| index == headers.length - 1 ? ui.truncate(cell.to_s, widths[index]) : cell }
          end
        end
        ui.table(headers, rows, align: align)
      end
    end
  end
end
