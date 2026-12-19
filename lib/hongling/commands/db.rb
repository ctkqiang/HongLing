# frozen_string_literal: true

require "optparse"

module HongLing
  module Commands
    # `hongling db`：查看数据库路径、统计信息或清空工作区（需要 --yes 确认）。
    class Db < Base
      def run(argv)
        args = argv.dup
        sub = "stats"
        if args.first == "--help" || args.first == "-h"
          parser = OptionParser.new { |o| o.banner = "hongling db <path|stats|reset> [options]"; o.on("--yes", t("db.opt.yes")) {} }
          @help_title = "hongling db"
          return print_help(parser)
        end
        sub = args.shift.downcase unless args.empty? || args.first.start_with?("-")
        yes = false
        parser = OptionParser.new do |o|
          o.banner = "hongling db <path|stats|reset> [options]"
          o.on("--yes", t("db.opt.yes")) { yes = true }
          o.on("-h", "--help", t("help.global.help")) { @show_help = true }
        end
        parser.parse!(args)
        return print_help(parser) if @show_help

        case sub
        when "path"
          say(config.db_path)
        when "stats"
          workspace.open
          begin
            stats = workspace.stats
            say("")
            say(ui.section(t("db.title")))
            say("  #{theme.paint(t('db.path', path: stats[:db_path]), :muted)}")
            say("")
            rows = [
              [t("db.stats.runs"), stats[:runs]], [t("db.stats.results"), stats[:results]],
              [t("db.stats.observations"), stats[:observations]], [t("db.stats.schema"), "v#{stats[:schema_version]}"],
              [t("db.stats.cache_entries"), stats[:cache_entries]], [t("db.stats.cache_bytes"), ui.format_bytes(stats[:cache_bytes])],
              [t("db.stats.db_bytes"), ui.format_bytes(stats[:db_bytes])]
            ]
            ui.table([t("db.title"), t("common.value")], rows.map { |k, v| [k, v.to_s] }, align: [:left, :right]).each { |line| say(line) }
            say("")
          ensure
            close_workspace
          end
        when "reset"
          raise UsageError, t("db.reset.confirm") unless yes

          workspace.open
          begin
            path = workspace.reset!
            say(t("db.reset.done", path: path))
          ensure
            close_workspace
          end
        else
          raise UsageError, t("db.usage")
        end
        0
      end
    end
  end
end
