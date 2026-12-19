# frozen_string_literal: true

module HunTian
  module Collectors
    # 收集器注册表。静态收集器（内置、中国平台、声明式）在此登记；
    # 全球社交站点数量大，由 Social::Checker 按需展开为并发任务，不直接塞进静态列表。
    class Registry
      attr_reader :collectors, :errors

      def initialize
        @collectors = []
        @errors = []
      end

      def register(collector)
        existing = find(collector.name)
        raise ManifestError, "duplicate collector name: #{collector.name}" if existing

        @collectors << collector
        collector
      end

      def all
        @collectors.dup
      end

      def find(name)
        @collectors.find { |collector| collector.name == name.to_s }
      end

      def for_category(category)
        @collectors.select { |collector| collector.category == category.to_s }
      end

      def cn_social
        @collectors.select(&:cn_social?)
      end

      def declarative
        @collectors.select { |collector| collector.is_a?(DeclarativeCollector) }
      end

      # 加载声明式收集器目录；单个文件出错时记录错误而不是让整个 CLI 崩溃，
      # doctor 与 collectors 命令会把 @errors 展示出来。
      def load_declarative(dir)
        return self if dir.nil? || dir.to_s.empty?

        Dir.glob(File.join(dir.to_s, "*.{yml,yaml,json}")).sort.each do |path|
          begin
            DeclarativeCollector.load_file(path).each { |collector| register(collector) }
          rescue ManifestError => e
            @errors << "#{File.basename(path)}: #{e.message}"
          end
        end
        self
      end
    end
  end
end
