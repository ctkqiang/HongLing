# frozen_string_literal: true

require "csv"
require "json"

module HongLing
  module Report
    # 扁平 CSV 报告，适合导入电子表格、SIEM 或自定义后处理脚本。
    # 嵌套的 evidence、dorks 与 raw_meta 以紧凑 JSON 字符串保存，列名保持英文稳定。
    class CsvReport
      HEADERS = %w[
        run_id status kind source category subcategory platform target_type target_value
        title url profile_url confidence first_seen last_seen snippet evidence dorks raw_meta
      ].freeze

      def self.render(outcome)
        CSV.generate(headers: HEADERS, write_headers: true) do |csv|
          outcome.results.each do |result|
            csv << [
              result.run_id || outcome.run.id, result.status, result.kind, result.source, result.category,
              result.subcategory.to_s, result.platform.to_s, result.target_type, result.target_value,
              result.title, result.url.to_s, result.profile_url.to_s, format("%.3f", result.confidence),
              result.first_seen&.utc&.iso8601, result.last_seen&.utc&.iso8601, result.snippet.to_s,
              JSON.generate(result.evidence), JSON.generate(result.dorks), JSON.generate(result.raw_meta)
            ]
          end
        end
      end
    end
  end
end
