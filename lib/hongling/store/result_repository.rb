# frozen_string_literal: true

require "json"
require "time"

module HongLing
  module Store
    # 结果与跨运行观测仓库。
    #
    # 每条结果在写入 results 表之前都会查询 observations：
    # * 第一次见到相同 (identity_key, fingerprint) 时，first_seen 取本次运行完成时间；
    # * 再次见到时沿用旧的 first_seen，并把 last_seen 推进到本次运行完成时间。
    # 这样即使一次运行被取消，已收集到的部分结果也拥有正确的生命周期字段。
    class ResultRepository
      def initialize(database)
        @db = database
      end

      def save_all(run, results)
        stamp = (run.finished_at || Time.now.utc).utc.iso8601
        @db.transaction do
          results.each do |result|
            result.run_id = run.id
            result.first_seen ||= Time.parse(stamp)
            result.last_seen = Time.parse(stamp)
            observation = @db.first_row(
              "SELECT first_seen, last_seen FROM observations WHERE identity_key = ? AND fingerprint = ?",
              [run.identity_key, result.fingerprint]
            )
            first_seen = observation ? observation["first_seen"] : stamp
            result.first_seen = Time.parse(first_seen)

            @db.execute(
              <<~SQL,
                INSERT INTO observations (
                  identity_key, fingerprint, source, category, platform, profile_url,
                  first_seen, last_seen, last_status, last_run_id
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(identity_key, fingerprint) DO UPDATE SET
                  source = excluded.source,
                  category = excluded.category,
                  platform = excluded.platform,
                  profile_url = excluded.profile_url,
                  first_seen = excluded.first_seen,
                  last_seen = excluded.last_seen,
                  last_status = excluded.last_status,
                  last_run_id = excluded.last_run_id
              SQL
              [
                run.identity_key, result.fingerprint, result.source, result.category, result.platform.to_s,
                result.profile_url.to_s, first_seen, stamp, result.status, run.id
              ]
            )

            @db.execute(
              <<~SQL,
                INSERT INTO results (
                  run_id, fingerprint, status, kind, source, category, subcategory, platform,
                  target_type, target_value, title, url, profile_url, confidence, slug, snippet,
                  evidence_json, dorks_json, tags_json, raw_meta_json, first_seen, last_seen
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(run_id, fingerprint) DO UPDATE SET
                  status = excluded.status, kind = excluded.kind, source = excluded.source,
                  category = excluded.category, subcategory = excluded.subcategory, platform = excluded.platform,
                  target_type = excluded.target_type, target_value = excluded.target_value, title = excluded.title,
                  url = excluded.url, profile_url = excluded.profile_url, confidence = excluded.confidence,
                  slug = excluded.slug, snippet = excluded.snippet, evidence_json = excluded.evidence_json,
                  dorks_json = excluded.dorks_json, tags_json = excluded.tags_json,
                  raw_meta_json = excluded.raw_meta_json, first_seen = excluded.first_seen,
                  last_seen = excluded.last_seen
              SQL
              [
                run.id, result.fingerprint, result.status, result.kind, result.source, result.category,
                result.subcategory.to_s, result.platform.to_s, result.target_type, result.target_value,
                result.title, result.url.to_s, result.profile_url.to_s, result.confidence, result.slug.to_s,
                result.snippet.to_s, JSON.generate(result.evidence), JSON.generate(result.dorks),
                JSON.generate(result.tags), JSON.generate(result.raw_meta), first_seen, stamp
              ]
            )
          end
        end
        results
      end

      def for_run(run_id)
        rows = @db.query("SELECT * FROM results WHERE run_id = ?", [run_id.to_s])
        rows.map { |row| Models::Result.from_row(row) }.sort_by(&:sort_key)
      end

      def count
        @db.scalar("SELECT COUNT(*) FROM results").to_i
      end

      def observation_count
        @db.scalar("SELECT COUNT(*) FROM observations").to_i
      end

      def status_counts(run_id)
        @db.query("SELECT status, COUNT(*) AS total FROM results WHERE run_id = ? GROUP BY status", [run_id.to_s])
           .to_h { |row| [row["status"], row["total"].to_i] }
      end

      def delete_all
        @db.transaction do
          @db.execute("DELETE FROM results")
          @db.execute("DELETE FROM observations")
        end
      end
    end
  end
end
