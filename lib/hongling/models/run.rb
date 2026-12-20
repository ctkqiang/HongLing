# frozen_string_literal: true

require "json"
require "securerandom"
require "time"

module HongLing
  module Models
    # 一次调查运行的元数据。运行时先以 running 状态落库，结束后更新状态、摘要与耗时，
    # 这样即使进程被中断，历史列表里仍能看到未完成的运行。
    class Run
      SCHEMA = "hongling.run.v1"
      SUMMARY_KEYS = %w[total found gated_manual not_found error skipped new_findings].freeze

      attr_accessor :id, :started_at, :finished_at, :status, :locale, :seed, :categories, :options,
                    :previous_run_id, :summary, :error, :app_version, :identity_key

      def initialize(id: nil, started_at: nil, finished_at: nil, status: "running", locale: "en", seed: nil,
                     categories: [], options: {}, previous_run_id: nil, summary: {}, error: nil,
                     app_version: HongLing::VERSION, identity_key: nil)
        @id = id || self.class.generate_id
        @started_at = (started_at || Time.now.utc).utc
        @finished_at = finished_at&.utc
        @status = status.to_s
        @locale = locale.to_s
        @seed = seed.is_a?(Seed) ? seed : Seed.from_h(seed || {})
        @categories = Array(categories).map(&:to_s)
        @options = (options || {}).transform_keys(&:to_s)
        @previous_run_id = previous_run_id
        @summary = summary.transform_keys(&:to_s)
        @error = error
        @app_version = app_version || HongLing::VERSION
        @identity_key = identity_key || @seed.identity_key
      end

      def self.generate_id(now: Time.now.utc)
        "run_#{now.utc.strftime('%Y%m%dT%H%M%SZ')}_#{SecureRandom.hex(3)}"
      end

      def duration_seconds
        return nil unless @finished_at

        [@finished_at - @started_at, 0.0].max
      end

      def seed_summary
        @seed.summary
      end

      def completed?
        @status == "completed"
      end

      def cancelled?
        @status == "cancelled"
      end

      def failed?
        @status == "failed"
      end

      def counts
        base = SUMMARY_KEYS.to_h { |key| [key, 0] }
        base.merge(@summary.transform_keys(&:to_s).slice(*SUMMARY_KEYS).transform_values(&:to_i))
      end

      def to_h
        {
          "id" => @id,
          "schema" => SCHEMA,
          "app_version" => @app_version,
          "status" => @status,
          "locale" => @locale,
          "started_at" => @started_at.utc.iso8601,
          "finished_at" => @finished_at&.utc&.iso8601,
          "duration_seconds" => duration_seconds&.round(3),
          "identity_key" => @identity_key,
          "seed" => @seed.to_h,
          "canonical_seed" => @seed.canonical_h,
          "categories" => @categories,
          "options" => public_options,
          "previous_run_id" => @previous_run_id,
          "summary" => counts,
          "error" => @error
        }
      end

      # 兼容旧运行记录：旧字段名只在内部/历史数据库出现，导出的运行信息统一使用 platform_handlers/global_platforms。
      def public_options
        options = @options.transform_keys(&:to_s)
        options["platform_handlers"] = options.delete("cn_social") if options.key?("cn_social") && !options.key?("platform_handlers")
        options["global_platforms"] = options.delete("global_social") if options.key?("global_social") && !options.key?("global_platforms")
        options
      end

      def self.from_row(row)
        new(
          id: row["id"],
          started_at: parse_time(row["started_at"]),
          finished_at: parse_time(row["finished_at"]),
          status: row["status"],
          locale: row["locale"],
          seed: parse_json(row["seed_json"], {}),
          categories: parse_json(row["categories_json"], []),
          options: parse_json(row["options_json"], {}),
          previous_run_id: row["previous_run_id"],
          summary: parse_json(row["summary_json"], {}),
          error: row["error"],
          app_version: row["app_version"],
          identity_key: row["identity_key"]
        )
      end

      def self.parse_time(value)
        return nil if value.nil? || value.to_s.empty?

        value.is_a?(Time) ? value.utc : Time.parse(value.to_s).utc
      end

      def self.parse_json(text, fallback)
        return fallback if text.nil? || text.to_s.empty?

        JSON.parse(text)
      rescue JSON::ParserError
        fallback
      end
    end
  end
end
