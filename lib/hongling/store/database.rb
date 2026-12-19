# frozen_string_literal: true

require "fileutils"
require "monitor"
require "sqlite3"

module HongLing
  module Store
    # SQLite 连接的薄封装。Monitor 是可重入锁，允许仓库方法在事务块内继续调用同一连接，
    # 同时保证 HTTP 缓存写入（工作线程）与流水线收尾写入（主线程）不会互相踩踏连接。
    class Database
      attr_reader :path, :db

      def initialize(path)
        @path = path
        @monitor = Monitor.new
        FileUtils.mkdir_p(File.dirname(path))
        @db = SQLite3::Database.new(path)
        @db.results_as_hash = true
        @db.busy_timeout = 5000
        @db.execute("PRAGMA journal_mode=WAL")
        @db.execute("PRAGMA synchronous=NORMAL")
        @db.execute("PRAGMA foreign_keys=ON")
        Schema.new(self).apply!
      end

      def execute(sql, binds = [])
        @monitor.synchronize { @db.execute(sql, binds) }
      end

      def query(sql, binds = [])
        @monitor.synchronize { @db.execute(sql, binds) }
      end

      def first_row(sql, binds = [])
        query(sql, binds).first
      end

      def scalar(sql, binds = [])
        row = first_row(sql, binds)
        row&.values&.first
      end

      def last_insert_row_id
        @monitor.synchronize { @db.last_insert_row_id }
      end

      def transaction
        @monitor.synchronize do
          @db.transaction { yield }
        end
      end

      def execute_batch(sql)
        @monitor.synchronize { @db.execute_batch(sql) }
      end

      def schema_version
        scalar("PRAGMA user_version").to_i
      end

      def integrity_check
        scalar("PRAGMA integrity_check").to_s
      end

      def close
        @monitor.synchronize do
          @db.close unless @db.closed?
        end
      end

      def closed?
        @monitor.synchronize { @db.closed? }
      end
    end
  end
end
