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
        @db = open_database
        @db.results_as_hash = true
        @db.busy_timeout = 5000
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

      private

      # 优先使用 WAL 日志模式以提升多进程读写并发；如果底层 VFS 无法启用 WAL
      # （例如网络文件系统，或 Tebako 预编译二进制在 Linux 上的 libtfs-preload
      # 截断了 fcntl 的指针参数导致 POSIX 锁返回 EFAULT），则退回 SQLite 的
      # unix-dotfile VFS：它用独立的 .lock 文件完成进程间互斥，不依赖 fcntl，
      # 代价是失去 WAL 并发并改为 rollback journal，但读写与持久化仍然完整可用。
      def open_database
        db = nil
        begin
          db = SQLite3::Database.new(@path)
          db.execute("PRAGMA journal_mode=WAL")
          return db
        rescue SQLite3::Exception => wal_error
          db.close if db && !db.closed?
          fallback = open_dotfile_database
          return fallback if fallback

          raise wal_error
        end
      end

      # 仅当当前 sqlite3 gem 的 Database.new 支持 zvfs 参数（2.x 新增）时使用回退；
      # 老版本不支持指定 VFS，直接返回 nil 让调用方重新抛出原始 WAL 错误。
      def open_dotfile_database
        parameters = SQLite3::Database.instance_method(:initialize).parameters
        return nil unless parameters.any? { |_kind, name| name == :zvfs }

        db = SQLite3::Database.new(@path, {}, "unix-dotfile")
        db.execute("PRAGMA journal_mode=DELETE")
        db
      rescue SQLite3::Exception
        db.close if db && !db.closed?
        nil
      end
    end
  end
end
