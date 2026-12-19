# frozen_string_literal: true

require "fileutils"

module HongLing
  module Report
    # 报告导出器：把同一个 Outcome 渲染为 JSON、CSV、Markdown 并写入输出目录，
    # 返回 { "json" => path, "md" => path, "csv" => path } 并同步写回 outcome.reports。
    class Exporter
      FORMATS = %w[json csv md].freeze
      ALIASES = { "markdown" => "md", "yml" => nil, "yaml" => nil }.freeze

      # 解析 --output 值：支持逗号分隔字符串或数组，none/空数组表示不写文件。
      def self.normalize_formats(value)
        items = value.is_a?(Array) ? value : value.to_s.split(",")
        tokens = items.map { |item| item.to_s.strip.downcase }.reject(&:empty?)
        return [] if tokens.empty? || tokens == ["none"]

        normalized = tokens.map { |token| ALIASES.fetch(token, token) }
        invalid = normalized - FORMATS
        raise UsageError, "unsupported report format: #{invalid.first}" unless invalid.empty?

        normalized.uniq
      end

      def initialize(catalog: nil, generated_at: nil)
        @catalog = catalog
        @generated_at = generated_at
      end

      # 写出指定格式；文件名以运行编号命名，例如 hongling-run_20261220T010000Z_ab12cd.md。
      def export(outcome, formats:, out_dir:)
        formats = self.class.normalize_formats(formats)
        return {} if formats.empty?

        FileUtils.mkdir_p(out_dir)
        stamp = @generated_at || Time.now.utc
        written = {}
        formats.each do |format|
          extension = format
          path = File.join(out_dir, "hongling-#{outcome.run.id}.#{extension}")
          content = case format
                    when "json" then JsonReport.render(outcome, catalog: @catalog, generated_at: stamp)
                    when "csv" then CsvReport.render(outcome)
                    when "md" then MarkdownReport.new(outcome, catalog: @catalog, generated_at: stamp).render
                    end
          File.write(path, content)
          written[format] = File.expand_path(path)
        end
        outcome.reports = written
        written
      rescue SystemCallError => e
        raise Error, "cannot write report: #{e.message}"
      end
    end
  end
end
