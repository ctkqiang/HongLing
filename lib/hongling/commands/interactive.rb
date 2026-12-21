# frozen_string_literal: true

require "optparse"

module HongLing
  module Commands
    # `hongling tui` / `hongling interactive` / `hongling -i` 的入口。
    # 在真实终端上优先启动全屏 TUI（lib/hongling/tui）；当标准输入输出被重定向、传入 --plain
    # 或 TUI 依赖不可用时，退化为同样双语、可脚本驱动的行式控制台。
    class Interactive < Base
      def run(argv)
        plain = false
        parser = OptionParser.new do |o|
          o.banner = "hongling tui [--plain]"
          o.on("--plain", "Force the line-based console even on a TTY") { plain = true }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        if !plain && tui_available?
          return run_tui
        end
        line_console
      end

      private

      def tui_available?
        tty? && defined?(HongLing::TUI::App)
      end

      def run_tui
        workspace.open
        begin
          app = HongLing::TUI::App.new(config: config, workspace: workspace, lang: @lang, env: options[:env] || ENV)
          app.run
        ensure
          close_workspace
        end
      end

      # 行式控制台：每个菜单项都调用与独立子命令相同的命令对象，保证两种入口行为一致。
      def line_console
        @current_outcome = latest_outcome
        say("")
        say(ui.brand_header(title: "HONGLING", tagline: t("app.tagline"), badge: t("app.badge"), strip: t("app.strip")))
        say("")
        loop do
          render_menu
          choice = prompt_line(t("menu.choose"))
          break if choice.nil? || %w[0 q quit exit].include?(choice.downcase)

          begin
            handle_choice(choice.downcase)
          rescue HongLing::UsageError, HongLing::Error, HongLing::ConfigError => e
            say("")
            ui.callout(e.message, style: :error).each { |line| say(line) }
          end
        end
        say("")
        say("  #{theme.paint('◆', :accent)} #{theme.paint(t('menu.goodbye'), :muted)}")
        0
      ensure
        # menu_status_lines 会通过 workspace 打开数据库；退出时必须关闭，否则 Windows 无法清理临时工作区。
        close_workspace
      end

      def render_menu
        say("")
        status_lines = menu_status_lines
        say(ui.panel(status_lines, title: title_with_logo(t("menu.title")), right_title: theme.paint("● #{t('terminal.badge')}", :bold_red), border_style: :accent))
        say("")
        items = [
          ["1", "menu.scan", t("scan.opt.username")],
          ["2", "menu.latest", t("tui.tab.results")],
          ["3", "menu.graph", t("tui.tab.graph")],
          ["4", "menu.history", t("tui.tab.runs")],
          ["5", "menu.catalog", t("tui.tab.catalog")],
          ["6", "menu.sites", t("sites.title")],
          ["7", "menu.language", t("tui.tab.settings")],
          ["8", "menu.help", t("tui.help.title")],
          ["0", "menu.exit", t("menu.goodbye")]
        ]
        items.each do |num, title_key, hint|
          marker = theme.paint(theme.glyph(:flag), num == "0" ? :muted : :accent)
          key = theme.paint("[#{num}]", num == "0" ? :muted : :bold_red)
          label = theme.paint(ui.pad_right(t(title_key), 40), num == "0" ? :muted : :bold_white)
          say("    #{marker} #{key} #{label} #{theme.paint(hint, :muted)}")
        end
        say("")
      end

      def menu_status_lines
        stats = workspace.stats
        latest = stats[:latest_run]
        lines = ui.kv([
          [t("tui.scan.side.runs"), stats[:runs].to_s],
          [t("tui.scan.side.cached"), stats[:cache_entries].to_s],
          [t("tui.scan.side.latest_title"), latest ? "#{latest.id} (#{latest.status})" : t("tui.scan.side.latest_none")],
          [t("common.language"), "#{I18n.locale_name(@lang)} (#{@lang})"]
        ], indent: 0, label_width: 12)
        lines
      end

      def prompt_line(question)
        stdout.print("  #{theme.paint(theme.glyph(:chevron), :accent)} #{question}: ")
        stdout.flush if stdout.respond_to?(:flush)
        line = stdin.gets
        line&.chomp
      end

      def handle_choice(choice)
        case choice
        when "1" then run_scan_wizard
        when "2" then show_latest
        when "3" then show_graph
        when "4" then dispatch(History, [])
        when "5" then run_catalog
        when "6" then dispatch(Sites, ["--limit", "15"])
        when "7" then switch_language
        when "8" then print_local_help
        else
          ui.callout(t("menu.invalid"), style: :warn).each { |line| say(line) }
        end
      end

      def run_scan_wizard
        username = prompt_line(t("menu.prompt.username"))
        domain = prompt_line(t("menu.prompt.domain"))
        email = prompt_line(t("menu.prompt.email"))
        phone = prompt_line(t("menu.prompt.phone"))
        ic = prompt_line(t("menu.prompt.ic"))
        org = prompt_line(t("menu.prompt.org"))
        asn = prompt_line(t("menu.prompt.asn"))
        seed = Models::Seed.new(username: username, domain: domain, email: email, phone: phone, ic: ic, org: org, asn: asn)
        if seed.empty?
          ui.callout(t("scan.validation.no_seed"), style: :warn).each { |line| say(line) }
          return
        end
        categories = prompt_line(t("menu.prompt.categories"))
        categories = "all" if categories.to_s.strip.empty?
        cn_answer = prompt_line(t("menu.prompt.cn_social"))
        offline_answer = prompt_line(t("menu.prompt.offline"))
        cn_social = !%w[n no 否].include?(cn_answer.to_s.strip.downcase)
        offline = %w[y yes 是].include?(offline_answer.to_s.strip.downcase)

        effective = config.with({ "network" => { "offline" => offline } }, env: options[:env] || ENV)
        workspace.open
        begin
          engine = Pipeline::Engine.new(config: effective, workspace: workspace, locale: @lang, env: options[:env] || ENV)
          progress = lambda do |type, payload|
            case type
            when :phase
              say("  #{theme.paint(theme.glyph(:bullet), :accent)} #{theme.paint(phase_text(payload), :muted)}")
            when :result
              result = payload["result"]
              next unless result.found? || result.gated?

              style = result.found? ? :bold_green : :bold_yellow
              platform = result.platform.to_s.empty? ? result.source : result.platform
              say("    #{theme.paint("#{result.status.ljust(12)} #{ui.truncate(platform, 18)} #{ui.truncate(result.target_value, 24)}", style)}")
            end
          end
          outcome = engine.run(seed: seed, categories: categories, cn_social: cn_social, progress: progress)
          export_console_reports(outcome)
          @current_outcome = outcome
          say(Report::TerminalReport.new(theme: theme, lang: @lang).render(outcome))
        ensure
          close_workspace
        end
      end

      def phase_text(payload)
        case payload["stage"]
        when "collect" then t("scan.phase.collect", count: payload["total"], workers: payload["workers"])
        when "enrich_subdomains" then t("scan.phase.enrich_subdomains", count: payload["total"])
        when "ip_infra" then t("scan.phase.ip_infra", count: payload["total"])
        else payload["stage"].to_s
        end
      end

      def export_console_reports(outcome)
        cat = begin
          Collectors::OsintFramework::Catalog.load_default
        rescue ManifestError
          nil
        end
        Report::Exporter.new(catalog: cat).export(outcome, formats: config.output["formats"], out_dir: config.reports_dir)
      rescue HongLing::Error => e
        warn(t("error.export", message: e.message))
      end

      def show_latest
        outcome = @current_outcome || latest_outcome
        if outcome.nil?
          ui.callout(t("menu.no_results"), style: :info).each { |line| say(line) }
          return
        end
        @current_outcome = outcome
        say(Report::TerminalReport.new(theme: theme, lang: @lang).render(outcome))
      end

      def show_graph
        workspace.open
        latest = workspace.runs.latest
        run_id = latest&.id
        workspace.close
        @workspace = nil
        if run_id.nil?
          ui.callout(t("graph.no_runs"), style: :info).each { |line| say(line) }
          return
        end
        dispatch(Graph, [run_id])
      end

      def run_catalog
        term = prompt_line(t("menu.prompt.catalog"))
        args = term.to_s.strip.empty? ? ["list"] : ["search", *term.strip.split(/\s+/)]
        dispatch(Catalog, args)
      end

      def switch_language
        answer = prompt_line(t("menu.language_prompt"))
        chosen = LanguageSetup.parse_choice(answer)
        unless chosen
          ui.callout(t("lang.prompt.invalid"), style: :warn).each { |line| say(line) }
          return
        end
        config.set_language!(chosen)
        @lang = chosen
        say("  #{theme.paint(theme.glyph(:ok), :bold_green)} #{t('menu.language_saved', language: I18n.locale_name(chosen))}")
      end

      def print_local_help
        Application::Main.new(["--help", "--no-color"], stdin: stdin, stdout: stdout, stderr: stderr, env: options[:env] || ENV, tty: false).call
      end

      def dispatch(klass, args)
        command = klass.new(config: config, stdout: stdout, stderr: stderr, stdin: stdin,
                            options: options.merge(lang: @lang))
        command.run(args.dup)
      end

      def latest_outcome
        workspace.open
        latest = workspace.runs.latest
        return nil if latest.nil?

        Pipeline::OutcomeLoader.load(workspace: workspace, run: latest)
      rescue StandardError
        nil
      ensure
        close_workspace
      end
    end
  end
end
