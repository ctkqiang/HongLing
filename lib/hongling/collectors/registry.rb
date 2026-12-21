# frozen_string_literal: true

module HongLing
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

      # 构建包含全部内置收集器的默认注册表。OTX 被动 DNS 默认关闭，
      # 只有配置 enrichment.otx_enabled=true 时才会注册，避免每次扫描都产生“缺少密钥”的 GATED 记录。
      def self.build_default(config: nil, env: ENV)
        registry = new
        CnSocial.platforms(config: config, env: env).each { |platform| registry.register(platform) }

        [
          PhoneMetadata::Intel.new,
          Malaysia::SemakMule.new, Malaysia::MyKad.new, Malaysia::Sspi.new, Malaysia::Sprm.new,
          Malaysia::Wanted.new, Malaysia::Ecourt.new, Malaysia::Ssm.new, Malaysia::Company.new,
          Malaysia::Bnm.new,
          Company::LinkedIn.new, Company::GitHub.new, Company::Wikidata.new, Company::Google.new,
          Company::Gleif.new, Company::Website.new, Company::UkCompaniesHouse.new,
          Company::AttackSurface.new, Company::PeopleSearch.new,
          DomainDns::Rdap.new, DomainDns::DnsRecords.new, DomainDns::CrtSh.new, DomainDns::HostSearch.new,
          IpInfra::IpInfra.new, Archives::Wayback.new,
          PublicCode::Github.new, PublicCode::Gitlab.new, PublicCode::GiteeRepos.new, PublicCode::Npm.new,
          PublicCode::CratesIo.new, PublicCode::DockerHub.new, PublicCode::GithubOrg.new,
          EmailMetadata::EmailDns.new, EmailMetadata::EmailFormat.new, EmailMetadata::BreachCheck.new,
          EmailMetadata::Gravatar.new
        ].each { |collector| registry.register(collector) }

        if config && config.enrichment["otx_enabled"] == true
          registry.register(DomainDns::OtxPassiveDns.new)
        end

        registry.load_declarative(config.collectors_dir) if config
        registry
      end
    end
  end
end
