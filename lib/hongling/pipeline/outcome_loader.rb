# frozen_string_literal: true

module HongLing
  module Pipeline
    # 从 SQLite 历史记录还原一个完整的 Outcome（结果、图谱、差异、关联），
    # 供 `hongling history show`、TUI 历史详情页与报告导出复用，避免每次重新扫描。
    module OutcomeLoader
      module_function

      def load(workspace:, run:)
        results = workspace.results.for_run(run.id)
        previous = resolve_previous(workspace, run)
        previous_results = previous ? workspace.results.for_run(previous.id) : nil
        diff = Diff.between(previous_results, results, previous_run_id: previous&.id)
        graph = workspace.graphs.load(run.id)
        correlations = Correlation::Analyzer.summarize(graph)
        Outcome.new(
          run: run, results: results, graph: graph, diff: diff, correlations: correlations,
          previous_run: previous, categories: run.categories, reports: {}
        )
      end

      def resolve_previous(workspace, run)
        if run.previous_run_id
          found = workspace.runs.find(run.previous_run_id)
          return found if found
        end
        workspace.runs.previous_for(run.identity_key, exclude_id: run.id, before: run.started_at)
      end
    end
  end
end
