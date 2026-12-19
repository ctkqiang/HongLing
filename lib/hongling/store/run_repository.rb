# frozen_string_literal: true

require "json"

module HongLing
  module Store
    # 运行记录的读写仓库。运行开始时先写入 running 行，结束或取消时再补齐摘要与 finished_at。
    class RunRepository
      def initialize(database)
        @db = database
      end

      def create(run)
        @db.execute(
          <<~SQL,
            INSERT INTO runs (
              id, schema_version, app_version, status, locale, started_at, finished_at,
              identity_key, seed_json, categories_json, options_json, previous_run_id, summary_json, error
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          SQL
          [
            run.id, Models::Run::SCHEMA, run.app_version, run.status, run.locale,
            run.started_at.utc.iso8601, run.finished_at&.utc&.iso8601, run.identity_key,
            JSON.generate(run.seed.to_h), JSON.generate(run.categories), JSON.generate(run.options),
            run.previous_run_id, JSON.generate(run.summary), run.error
          ]
        )
        run
      end

      # 收尾时更新状态、摘要、耗时与错误信息；种子等不可变字段不会被覆盖。
      def update(run)
        @db.execute(
          <<~SQL,
            UPDATE runs
               SET status = ?, finished_at = ?, summary_json = ?, error = ?,
                   previous_run_id = ?, categories_json = ?, options_json = ?
             WHERE id = ?
          SQL
          [
            run.status, run.finished_at&.utc&.iso8601, JSON.generate(run.summary), run.error,
            run.previous_run_id, JSON.generate(run.categories), JSON.generate(run.options), run.id
          ]
        )
        run
      end

      def find(id)
        row = @db.first_row("SELECT * FROM runs WHERE id = ?", [id.to_s])
        row ? Models::Run.from_row(row) : nil
      end

      def latest
        row = @db.first_row("SELECT * FROM runs ORDER BY started_at DESC, rowid DESC LIMIT 1")
        row ? Models::Run.from_row(row) : nil
      end

      def recent(limit = 30)
        rows = @db.query("SELECT * FROM runs ORDER BY started_at DESC, rowid DESC LIMIT ?", [limit.to_i])
        rows.map { |row| Models::Run.from_row(row) }
      end

      # 找到同一身份（相同规范化种子）下最近一次已经收尾的运行，用于“与上次对比”。
      def previous_for(identity_key, exclude_id: nil, before: nil)
        # 只把正常完成或被取消（含部分结果）的运行当作对比基准；崩溃失败的运行通常没有可用结果。
        sql = +"SELECT * FROM runs WHERE identity_key = ? AND finished_at IS NOT NULL AND status IN ('completed', 'cancelled')"
        binds = [identity_key]
        if exclude_id
          sql << " AND id != ?"
          binds << exclude_id
        end
        if before
          sql << " AND started_at < ?"
          binds << before.utc.iso8601
        end
        sql << " ORDER BY started_at DESC, rowid DESC LIMIT 1"
        row = @db.first_row(sql, binds)
        row ? Models::Run.from_row(row) : nil
      end

      def count
        @db.scalar("SELECT COUNT(*) FROM runs").to_i
      end
    end
  end
end
