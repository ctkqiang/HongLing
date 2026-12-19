# frozen_string_literal: true

require "json"

module HongLing
  module Commands
    # `hongling history`：列出历史运行、查看某次运行的完整简报，或对比它与上一次运行的差异。
    class History < Base
      def run(argv)
        json_output = false
        limit = 20
        args = []
        tokens = argv.dup
        until tokens.empty?
          token = tokens.shift
          case token
          when "--json" then json_output = true
          when "--limit"
            value = tokens.shift
            raise UsageError, t("history.usage") unless value&.match?(/\A\d+\z/)

            limit = value.to_i
          when /\A--limit=(\d+)\z/ then limit = Regexp.last_match(1).to_i
          when "-h", "--help"
            parser = OptionParser.new do |o|
              o.banner = "hongling history [list | show <run_id> | diff <run_id> [base_run_id]]"
              o.on("--limit N", t("history.opt.limit")) {}
              o.on("--json", t("history.opt.json")) {}
            end
            @help_title = "hongling history"
            return print_help(parser)
          else args << token
          end
        end

        sub = (args.shift || "list").downcase
        workspace.open
        begin
          case sub
          when "list" then list_runs(limit, json_output)
          when "show" then show_run(args.shift, json_output)
          when "diff" then diff_run(args.shift, args.shift, json_output)
          else raise UsageError, t("history.usage")
          end
        ensure
          close_workspace
        end
        0
      end

      private

      def list_runs(limit, json_output)
        runs = workspace.runs.recent(limit)
        if json_output
          say(JSON.pretty_generate(runs.map(&:to_h)))
          return
        end
        say("")
        say(ui.section(t("history.title")))
        if runs.empty?
          say("  #{theme.paint(t('history.empty'), :muted)}")
          say("")
          return
        end
        rows = runs.map do |run|
          counts = run.counts
          [run.id, run.started_at.utc.strftime("%Y-%m-%d %H:%M:%S"), run.status, ui.truncate(run.seed_summary, 34),
           counts["found"].to_s, counts["gated_manual"].to_s, counts["error"].to_s]
        end
        headers = [
          t("history.columns.run"), t("history.columns.started"), t("history.columns.status"), t("history.columns.seeds"),
          t("history.columns.found"), t("history.columns.gated"), t("history.columns.errors")
        ]
        ui.table(headers, rows, align: [:left, :left, :left, :left, :right, :right, :right]).each { |line| say(line) }
        say("")
      end

      def show_run(run_id, json_output)
        raise UsageError, t("history.usage") if run_id.nil?

        run = workspace.runs.find(run_id)
        raise UsageError, t("history.not_found", run_id: run_id) unless run

        outcome = Pipeline::OutcomeLoader.load(workspace: workspace, run: run)
        if json_output
          cat = begin
            Collectors::OsintFramework::Catalog.load_default
          rescue ManifestError
            nil
          end
          say(Report::JsonReport.render(outcome, catalog: cat))
        else
          say(Report::TerminalReport.new(theme: theme, lang: @lang).render(outcome))
          say("  #{theme.paint(t('history.show.hint'), :muted)}")
          say("")
        end
      end

      def diff_run(run_id, base_id, json_output)
        raise UsageError, t("diff.usage") if run_id.nil?

        run = workspace.runs.find(run_id)
        raise UsageError, t("history.not_found", run_id: run_id) unless run

        base = if base_id
                 workspace.runs.find(base_id) || raise(UsageError, t("history.not_found", run_id: base_id))
               elsif run.previous_run_id
                 workspace.runs.find(run.previous_run_id)
               else
                 workspace.runs.previous_for(run.identity_key, exclude_id: run.id, before: run.started_at)
               end
        current_results = workspace.results.for_run(run.id)
        previous_results = base ? workspace.results.for_run(base.id) : nil
        diff = base ? Pipeline::Diff.between(previous_results, current_results, previous_run_id: base.id) : Pipeline::Diff.between(nil, current_results, previous_run_id: nil)

        if json_output
          say(JSON.pretty_generate("run_id" => run.id, "base_run_id" => base&.id, "diff" => diff.to_summary_h))
          return
        end
        say("")
        say(ui.section(t("diff.title", run_id: run.id)))
        if base.nil? || diff.baseline?
          say("  #{theme.paint(t('diff.baseline'), :muted)}")
          say("")
          return
        end
        say("  #{theme.paint(t('diff.base', run_id: base.id), :muted)}")
        say("")
        if diff.empty? && diff.unchanged_found.positive?
          say("  #{theme.paint(t('diff.none'), :muted)}")
        end
        unless diff.new_findings.empty?
          say("  #{theme.paint(t('diff.new'), :bold_green)}")
          diff.new_findings.each { |result| say("    #{theme.paint('+', :bold_green)} #{result_line(result, result.status)}") }
        end
        unless diff.upgraded.empty?
          say("  #{theme.paint(t('diff.upgraded'), :bold_cyan)}")
          diff.upgraded.each { |entry| say("    #{theme.paint('↑', :bold_cyan)} #{result_line(entry[:result], 'GATED_MANUAL → FOUND')}") }
        end
        unless diff.downgraded.empty?
          say("  #{theme.paint(t('diff.downgraded'), :bold_yellow)}")
          diff.downgraded.each { |entry| say("    #{theme.paint('-', :bold_yellow)} #{result_line(entry[:previous], "→ #{entry[:current_status]}")}") }
        end
        say("")
      end

      def result_line(result, status)
        platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        "#{theme.paint(status.ljust(18), :bold_white)} #{theme.paint(ui.truncate(platform, 20), :bold_cyan)} #{ui.truncate(result.target_value, 24)} #{theme.paint(ui.truncate(result.primary_link, 64), :muted)}"
      end
    end
  end
end
