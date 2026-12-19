# frozen_string_literal: true

require "json"
require "time"

module HongLing
  module Report
    # 机器可读 JSON 报告（schema: hongling.report.v1）。
    # 包含运行元数据、状态计数、差异摘要、全部规范化结果（含 raw_meta 与 dorks）、
    # 实体关系图、高置信度关联、OSINT Framework 下一步线索与范围快照。
    class JsonReport
      SCHEMA = "hongling.report.v1"

      def self.build(outcome, catalog: nil, generated_at: Time.now.utc)
        run = outcome.run
        counts = outcome.counts
        {
          "schema" => SCHEMA,
          "generated_at" => generated_at.utc.iso8601,
          "app_version" => HongLing::VERSION,
          "locale" => run.locale,
          "run" => run.to_h,
          "summary" => {
            "total" => counts["total"],
            "FOUND" => counts["found"],
            "GATED_MANUAL" => counts["gated_manual"],
            "NOT_FOUND" => counts["not_found"],
            "ERROR" => counts["error"],
            "SKIPPED" => counts["skipped"],
            "new_findings" => counts["new_findings"],
            "previous_run_id" => run.previous_run_id
          },
          "diff" => outcome.diff.to_summary_h,
          "results" => outcome.results.map(&:to_h),
          "graph" => outcome.graph.to_h,
          "correlations" => outcome.correlations,
          "next_steps" => catalog ? catalog.next_steps_for(outcome.categories, limit: 5) : []
        }
      end

      def self.render(outcome, catalog: nil, generated_at: Time.now.utc)
        JSON.pretty_generate(build(outcome, catalog: catalog, generated_at: generated_at))
      end
    end
  end
end
