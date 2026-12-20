# frozen_string_literal: true

require "fileutils"

module HongLing
  module Store
    # 工作区把数据库连接与四类仓库组合在一起，命令、流水线与 TUI 都通过它访问持久化层。
    class Workspace
      attr_reader :config, :database, :runs, :results, :graphs, :cache, :db_path

      def initialize(config, db_path: nil)
        @config = config
        @db_path = db_path || config.db_path
        @opened = false
      end

      # 幂等打开：Commands::Base#workspace 会在首次访问时打开工作区，调用方又会显式调用一次
      # workspace.open；若重复创建 Database 会覆盖旧连接并泄漏 SQLite 文件句柄（Windows 上会
      # 导致临时目录清理报 EACCES），因此已打开时直接返回自身。
      def open
        return self if @opened && @database && !@database.closed?

        @database = Database.new(@db_path)
        @runs = RunRepository.new(@database)
        @results = ResultRepository.new(@database)
        @graphs = GraphRepository.new(@database)
        @cache = CacheRepository.new(@database)
        @opened = true
        self
      end

      def close
        @database&.close
        @opened = false
      end

      def opened?
        @opened
      end

      # 收尾顺序：先更新运行状态，再写入结果与观测，最后保存图谱。
      # 这样即使进程在保存图谱前崩溃，历史记录里仍然能看到已经完成的结果。
      def finalize_run(run:, results:, graph:)
        @runs.update(run)
        @results.save_all(run, results)
        @graphs.save(run.id, graph, stamp: run.finished_at || Time.now.utc)
        run
      end

      def stats
        file_bytes = File.file?(@db_path) ? File.size(@db_path) : 0
        %w[-wal -shm].each do |suffix|
          sidecar = "#{@db_path}#{suffix}"
          file_bytes += File.size(sidecar) if File.file?(sidecar)
        end
        {
          db_path: @db_path,
          schema_version: @database.schema_version,
          runs: @runs.count,
          results: @results.count,
          observations: @results.observation_count,
          cache_entries: @cache.stats[:entries],
          cache_bytes: @cache.stats[:bytes],
          db_bytes: file_bytes,
          latest_run: @runs.latest
        }
      end

      def integrity
        @database.integrity_check
      end

      # 清空所有业务表并压缩数据库文件；保留数据库本身，避免正在使用它的 TUI 或测试持有失效连接。
      def reset!
        @database.transaction do
          @database.execute("DELETE FROM edges")
          @database.execute("DELETE FROM nodes")
          @database.execute("DELETE FROM results")
          @database.execute("DELETE FROM observations")
          @database.execute("DELETE FROM http_cache")
          @database.execute("DELETE FROM runs")
        end
        @database.execute("VACUUM")
        @db_path
      end
    end
  end
end
