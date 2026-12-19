# frozen_string_literal: true

require "time"

module HongLing
  module Store
    # 数据库模式定义。所有时间字段统一保存为 UTC ISO8601 字符串，便于跨时区排序与比较。
    #
    # 表职责：
    # * runs 保存每次调查的种子、分类、配置快照与摘要；
    # * results 保存单次运行的规范化记录，observations 以 (identity_key, fingerprint)
    #   跟踪同一条记录跨运行的 first_seen / last_seen；
    # * nodes 与 edges 保存该次运行生成并持久化的实体关系图；
    # * http_cache 保存完整的公开响应正文、响应头与过期时间，既用于避免重复请求，
    #   也作为 results.raw_meta_json 中 cache_key 指向的原始证据。
    class Schema
      VERSION = 1

      def initialize(database)
        @database = database
      end

      def apply!
        return if @database.schema_version >= VERSION

        @database.transaction do
          create_tables
          set_version
        end
      end

      private

      def create_tables
        @database.execute_batch(<<~SQL)
          CREATE TABLE IF NOT EXISTS schema_migrations (
            version    INTEGER PRIMARY KEY,
            applied_at TEXT NOT NULL
          );

          CREATE TABLE IF NOT EXISTS runs (
            id                TEXT PRIMARY KEY,
            schema_version    TEXT,
            app_version       TEXT,
            status            TEXT NOT NULL,
            locale            TEXT NOT NULL,
            started_at        TEXT NOT NULL,
            finished_at       TEXT,
            identity_key      TEXT NOT NULL,
            seed_json         TEXT NOT NULL,
            categories_json   TEXT NOT NULL DEFAULT '[]',
            options_json      TEXT NOT NULL DEFAULT '{}',
            previous_run_id   TEXT,
            summary_json      TEXT NOT NULL DEFAULT '{}',
            error             TEXT
          );
          CREATE INDEX IF NOT EXISTS idx_runs_identity_started ON runs (identity_key, started_at DESC);
          CREATE INDEX IF NOT EXISTS idx_runs_started ON runs (started_at DESC);

          CREATE TABLE IF NOT EXISTS observations (
            identity_key TEXT NOT NULL,
            fingerprint  TEXT NOT NULL,
            source       TEXT NOT NULL,
            category     TEXT NOT NULL,
            platform     TEXT,
            profile_url  TEXT,
            first_seen   TEXT NOT NULL,
            last_seen    TEXT NOT NULL,
            last_status  TEXT NOT NULL,
            last_run_id  TEXT NOT NULL,
            PRIMARY KEY (identity_key, fingerprint)
          );

          CREATE TABLE IF NOT EXISTS results (
            id             INTEGER PRIMARY KEY AUTOINCREMENT,
            run_id         TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
            fingerprint    TEXT NOT NULL,
            status         TEXT NOT NULL,
            kind           TEXT NOT NULL,
            source         TEXT NOT NULL,
            category       TEXT NOT NULL,
            subcategory    TEXT,
            platform       TEXT,
            target_type    TEXT NOT NULL,
            target_value   TEXT NOT NULL,
            title          TEXT NOT NULL,
            url            TEXT,
            profile_url    TEXT,
            confidence     REAL NOT NULL DEFAULT 0,
            slug           TEXT,
            snippet        TEXT,
            evidence_json  TEXT NOT NULL DEFAULT '{}',
            dorks_json     TEXT NOT NULL DEFAULT '[]',
            tags_json      TEXT NOT NULL DEFAULT '[]',
            raw_meta_json  TEXT NOT NULL DEFAULT '{}',
            first_seen     TEXT NOT NULL,
            last_seen      TEXT NOT NULL,
            UNIQUE (run_id, fingerprint)
          );
          CREATE INDEX IF NOT EXISTS idx_results_run_status ON results (run_id, status);
          CREATE INDEX IF NOT EXISTS idx_results_fingerprint ON results (fingerprint);

          CREATE TABLE IF NOT EXISTS nodes (
            run_id          TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
            node_id         TEXT NOT NULL,
            type            TEXT NOT NULL,
            label           TEXT NOT NULL,
            attributes_json TEXT NOT NULL DEFAULT '{}',
            first_seen      TEXT NOT NULL,
            last_seen       TEXT NOT NULL,
            PRIMARY KEY (run_id, node_id)
          );

          CREATE TABLE IF NOT EXISTS edges (
            id            INTEGER PRIMARY KEY AUTOINCREMENT,
            run_id        TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
            src           TEXT NOT NULL,
            dst           TEXT NOT NULL,
            type          TEXT NOT NULL,
            label         TEXT NOT NULL DEFAULT '',
            confidence    REAL NOT NULL DEFAULT 1,
            evidence_json TEXT NOT NULL DEFAULT '{}',
            UNIQUE (run_id, src, dst, type, label)
          );
          CREATE INDEX IF NOT EXISTS idx_edges_run ON edges (run_id);

          CREATE TABLE IF NOT EXISTS http_cache (
            cache_key     TEXT PRIMARY KEY,
            method        TEXT NOT NULL,
            url           TEXT NOT NULL,
            status        INTEGER NOT NULL,
            final_url     TEXT,
            headers_json  TEXT NOT NULL DEFAULT '{}',
            body          BLOB,
            body_sha256   TEXT,
            content_type  TEXT,
            etag          TEXT,
            last_modified TEXT,
            fetched_at    TEXT NOT NULL,
            expires_at    TEXT NOT NULL,
            created_at    TEXT NOT NULL,
            updated_at    TEXT NOT NULL
          );
          CREATE INDEX IF NOT EXISTS idx_http_cache_expires ON http_cache (expires_at);
        SQL
      end

      def set_version
        @database.execute("PRAGMA user_version = #{VERSION}")
        @database.execute(
          "INSERT OR REPLACE INTO schema_migrations (version, applied_at) VALUES (?, ?)",
          [VERSION, Time.now.utc.iso8601]
        )
      end
    end
  end
end
