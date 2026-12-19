# frozen_string_literal: true

require "json"
require "optparse"

module HongLing
  module Commands
    # `hongling graph`：输出某次运行的实体-关系图，支持表格文本、Graphviz DOT 与 JSON。
    class Graph < Base
      def run(argv)
        format = "text"
        parser = OptionParser.new do |o|
          o.banner = "hongling graph [<run_id>] [--format text|dot|json]"
          o.on("--format FORMAT", t("graph.opt.format")) { |value| format = value.to_s.downcase }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.permute!(argv)
        run_id = argv.shift
        raise UsageError, t("graph.usage") unless %w[text dot json].include?(format)

        workspace.open
        begin
          if run_id.nil?
            latest = workspace.runs.latest
            raise UsageError, t("graph.no_runs") if latest.nil?

            run_id = latest.id
          end
          run = workspace.runs.find(run_id)
          raise UsageError, t("graph.no_run", run_id: run_id) unless run

          graph = workspace.graphs.load(run.id)
          if graph.empty?
            say(t("graph.empty"))
            return 0
          end

          case format
          when "dot"
            say(graph.to_dot)
          when "json"
            say(JSON.pretty_generate("run_id" => run.id, "graph" => graph.to_h, "correlations" => Correlation::Analyzer.summarize(graph)))
          else
            render_text(run, graph)
          end
        ensure
          close_workspace
        end
        0
      end

      private

      def render_text(run, graph)
        say("")
        say(ui.section(t("graph.title", run_id: run.id)))
        say("  #{theme.paint("#{t('graph.nodes', count: graph.nodes.size)} · #{t('graph.edges', count: graph.edges.size)}", :muted)}")
        say("")
        node_rows = graph.nodes.values.sort_by { |node| [node.type, node.id] }.map do |node|
          [node.type, ui.truncate(node.id, 62), ui.truncate(node.label, 34), ui.truncate(node.attributes.map { |k, v| "#{k}=#{v}" }.join(" "), 52)]
        end
        ui.table([t("graph.node_columns.type"), t("graph.node_columns.id"), t("graph.node_columns.label"), t("common.details")], node_rows).each { |line| say(line) }
        say("")
        edge_rows = graph.edges.values.map do |edge|
          [ui.truncate(edge.src, 42), edge.type, edge.label.to_s, ui.truncate(edge.dst, 42), format("%.2f", edge.confidence)]
        end
        headers = [t("graph.edge_columns.src"), t("graph.edge_columns.type"), t("graph.edge_columns.label"), t("graph.edge_columns.dst"), t("graph.edge_columns.confidence")]
        ui.table(headers, edge_rows, align: [:left, :left, :left, :left, :right]).each { |line| say(line) }
        say("")
      end
    end
  end
end
