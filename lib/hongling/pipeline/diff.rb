# frozen_string_literal: true

module HongLing
  module Pipeline
    # 两次运行之间的差异对比。
    #
    # 指纹不含状态，因此：
    # * 第一次出现的 FOUND / GATED_MANUAL 进入 new_findings；
    # * 上次为 GATED_MANUAL、本次为 FOUND 进入 upgraded；
    # * 上次为 FOUND/GATED_MANUAL、本次降级或消失进入 downgraded；
    # * 两次都是 FOUND 且状态未变计入 unchanged_found。
    #
    # 没有任何历史运行（基线）时只返回空的差异集合与 baseline=true，而不是把所有发现都标成“新增”。
    class Diff
      attr_reader :previous_run_id, :new_findings, :upgraded, :downgraded, :unchanged_found

      def initialize(previous_run_id:, new_findings: [], upgraded: [], downgraded: [], unchanged_found: 0, baseline: false)
        @previous_run_id = previous_run_id
        @new_findings = new_findings
        @upgraded = upgraded
        @downgraded = downgraded
        @unchanged_found = unchanged_found
        @baseline = baseline
      end

      def baseline?
        @baseline
      end

      # 新增数量用于摘要与 TUI 徽标：全新发现加上从 GATED_MANUAL 升级为 FOUND 的条目。
      def new_count
        @new_findings.length + @upgraded.length
      end

      def empty?
        @baseline || (@new_findings.empty? && @upgraded.empty? && @downgraded.empty?)
      end

      def self.between(previous_results, current_results, previous_run_id: nil)
        if previous_results.nil? || previous_run_id.nil? || previous_run_id.to_s.empty?
          return new(previous_run_id: nil, baseline: true)
        end

        previous_by_fp = previous_results.each_with_object({}) { |result, map| map[result.fingerprint] = result }
        current_by_fp = current_results.each_with_object({}) { |result, map| map[result.fingerprint] = result }

        new_findings = []
        upgraded = []
        downgraded = []
        unchanged_found = 0

        current_results.each do |current|
          previous = previous_by_fp[current.fingerprint]
          if previous.nil?
            new_findings << current if current.actionable?
            next
          end

          if previous.status == current.status
            unchanged_found += 1 if current.found?
            next
          end

          if previous.gated? && current.found?
            upgraded << { result: current, previous: previous }
          elsif previous.not_found? && current.actionable?
            new_findings << current
          elsif previous.actionable? && !current.actionable?
            downgraded << { previous: previous, current: current, current_status: current.status }
          elsif previous.found? && current.gated?
            downgraded << { previous: previous, current: current, current_status: current.status }
          end
        end

        previous_results.each do |previous|
          next unless previous.actionable?
          next if current_by_fp.key?(previous.fingerprint)

          downgraded << { previous: previous, current: nil, current_status: "MISSING" }
        end

        new(
          previous_run_id: previous_run_id,
          new_findings: new_findings.sort_by(&:sort_key),
          upgraded: upgraded.sort_by { |entry| entry[:result].sort_key },
          downgraded: downgraded.sort_by { |entry| entry[:previous].sort_key },
          unchanged_found: unchanged_found
        )
      end

      # 生成适合 JSON 报告与 TUI 展示的轻量摘要，不重复嵌入完整 raw_meta。
      def to_summary_h
        {
          "previous_run_id" => @previous_run_id,
          "baseline" => baseline?,
          "new_count" => new_count,
          "unchanged_found" => @unchanged_found,
          "new" => @new_findings.map { |result| summary_entry(result, result.status) },
          "upgraded" => @upgraded.map { |entry| summary_entry(entry[:result], entry[:result].status).merge("previous_status" => entry[:previous].status) },
          "downgraded" => @downgraded.map do |entry|
            summary_entry(entry[:previous], entry[:current_status]).merge("previous_status" => entry[:previous].status)
          end
        }
      end

      private

      def summary_entry(result, current_status)
        {
          "fingerprint" => result.fingerprint,
          "status" => current_status,
          "source" => result.source,
          "category" => result.category,
          "platform" => result.platform,
          "target_type" => result.target_type,
          "target_value" => result.target_value,
          "title" => result.title,
          "profile_url" => result.profile_url.to_s.empty? ? nil : result.profile_url,
          "confidence" => result.confidence.round(3)
        }
      end
    end
  end
end
