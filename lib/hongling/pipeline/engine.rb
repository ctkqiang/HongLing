# frozen_string_literal: true

require "json"
require "thread"

module HongLing
  module Pipeline
    # 一次调查的完整结果包，命令行、TUI、报告导出器都消费该对象。
    Outcome = Struct.new(
      :run, :results, :graph, :diff, :correlations, :previous_run, :categories, :reports,
      keyword_init: true
    ) do
      def counts
        run.counts
      end
    end

    # 被动 OSINT 流水线引擎，负责把六个阶段串成一次可取消、可恢复、可审计的运行：
    #
    # 1. 输入与范围守卫：分类规范化、ScopeGuard 检查种子、构建 Phase 1 任务；
    # 2. OSINT Framework 收集器引擎：固定大小的工作线程池消费任务队列，收集器通过 emit 回传结果；
    # 3. 全球社交任务：Social::Checker 把选定站点展开成独立 Job 混入同一队列并发执行；
    # 4. 中国平台任务：cn_social 处理器作为静态收集器在同一队列中并发执行；
    # 5. 规范化、去重与关联：结果在入库前按指纹去重，随后由 GraphBuilder 生成实体-关系图，
    #    Analyzer 提炼身份聚类与高置信度线索；
    # 6. 报告与差异：对比同一身份上一次运行生成 Diff，保存 SQLite 并发出 finished 事件。
    #
    # 线程模型：
    # * 工作线程只做网络请求与结果回传，所有共享集合由 @state_mutex 保护；
    # * 每个阶段通过 ConditionVariable 等待 @phase_pending 归零，阶段之间复用同一批线程；
    # * cancel! 设置取消标志并唤醒等待，工作线程跳过队列中尚未开始的任务，正在进行的请求
    #   由 HttpClient 的 cancel_check 在重试与退避间隙中止，已经收集到的结果仍会作为部分结果落库。
    class Engine
      attr_reader :config, :workspace, :registry, :scope_guard, :locale

      def self.normalize_categories(value)
        tokens = (value.is_a?(Array) ? value : value.to_s.split(","))
                 .map { |item| item.to_s.strip.downcase }.reject(&:empty?)
        raise InvalidCategoryError.new("") if tokens.empty?
        return Collectors::CATEGORIES.dup if tokens.include?("all")

        invalid = tokens - Collectors::CATEGORIES
        raise InvalidCategoryError.new(invalid.first) unless invalid.empty?

        Collectors::CATEGORIES.select { |category| tokens.include?(category) }
      end

      def initialize(config:, workspace:, registry: nil, scope_guard: nil, social_manifest: nil, catalog: nil,
                     http_client: nil, dns: nil, env: ENV, locale: nil)
        @config = config
        @workspace = workspace
        @registry = registry || Collectors::Registry.build_default(config: config, env: env)
        @scope_guard = scope_guard || Services::ScopeGuard.new(config.scope)
        @social_manifest = social_manifest
        @catalog = catalog
        @injected_http = http_client
        @dns = dns
        @env = env
        @locale = locale || config.language || "en"

        @state_mutex = Mutex.new
        @cancel_requested = false
        @results = []
        @seen_results = {}
        @derived_subdomains = []
        @derived_ips = []
        @progress = nil
        @run = nil
        @queue = nil
        @workers = []
        @phase_mutex = nil
        @phase_cv = nil
        @phase_pending = 0
        @worker_count = 1
      end

      # 线程安全地请求取消当前运行。
      def cancel!
        @state_mutex.synchronize { @cancel_requested = true }
      end

      def cancelled?
        @state_mutex.synchronize { @cancel_requested }
      end

      # 执行一次调查并返回 Outcome。progress 接收 (type, payload) 形式的事件回调：
      # :run_started、:phase、:job_done、:result、:finished。
      def run(seed:, categories: nil, cn_social: nil, global_social: nil, include_nsfw: nil, sites_filter: nil,
              progress: nil)
        raise NoMatchingCollectorsError, "seed is empty" if seed.nil? || seed.empty?

        categories = self.class.normalize_categories(categories.nil? ? @config.scan["categories"] : categories)
        cn_social = @config.scan["cn_social"] == true if cn_social.nil?
        global_social = @config.scan["global_social"] == true if global_social.nil?
        include_nsfw = @config.scan["include_nsfw"] == true if include_nsfw.nil?
        sites_filter = sites_filter.nil? ? Array(@config.scan["sites_filter"]) : Array(sites_filter)
        @progress = progress
        reset_run_state

        @scope_guard.check_seed!(seed)
        jobs = build_initial_jobs(seed, categories, cn_social: cn_social, global_social: global_social,
                                                include_nsfw: include_nsfw, sites_filter: sites_filter)
        raise NoMatchingCollectorsError, "no jobs for the supplied seeds and categories" if jobs.empty?

        previous = @workspace.runs.previous_for(seed.identity_key)
        @run = Models::Run.new(
          started_at: Time.now.utc, status: "running", locale: @locale, seed: seed, categories: categories,
          options: options_snapshot(cn_social: cn_social, global_social: global_social, include_nsfw: include_nsfw,
                                    sites_filter: sites_filter),
          previous_run_id: previous&.id
        )
        @workspace.runs.create(@run)
        emit(:run_started, { "run" => @run, "total_jobs" => jobs.length })

        @http = @injected_http || Services::HttpClient.new(
          config: @config, store: @workspace, scope_guard: @scope_guard, env: @env, cancel_check: -> { cancelled? }
        )
        @env_obj = Collectors::Env.new(
          config: @config, http: @http, dns: @dns, scope_guard: @scope_guard, social_manifest: @social_manifest,
          catalog: @catalog, locale: @locale, env: @env, options: {}
        )
        @worker_count = [[@config.network["concurrency"].to_i, 1].max, 64].min
        start_workers

        run_phase(jobs, stage: "collect")
        enrich_employee_leads unless cancelled?
        enrich_subdomains(seed) unless cancelled?
        enrich_ip_infrastructure unless cancelled?
        stop_workers

        finalize_run(seed, categories, previous)
      rescue StandardError, Interrupt => e
        if @run && @run.status == "running"
          @run.status = "failed"
          @run.finished_at = Time.now.utc
          @run.error = "#{e.class}: #{e.message}"
          begin
            @workspace.runs.update(@run)
          rescue StandardError
            nil
          end
        end
        raise
      ensure
        stop_workers
      end

      private

      def reset_run_state
        @state_mutex.synchronize do
          @cancel_requested = false
          @results = []
          @seen_results = {}
          @derived_subdomains = []
          @derived_ips = []
        end
        @run = nil
        @queue = nil
        @workers = []
      end

      def social_manifest
        @social_manifest ||= Collectors::Social::Manifest.load_default(
          path: @config.sites_file, config: @config, env: @env
        )
      end

      def build_initial_jobs(seed, categories, cn_social:, global_social:, include_nsfw:, sites_filter:)
        jobs = []
        @registry.all.each do |collector|
          next unless categories.include?(collector.category)
          next if collector.cn_social? && !cn_social

          target = first_seed_target(collector, seed)
          next unless target

          jobs << Collectors::Job.new(
            collector: collector, target_type: target[:type].to_s, target_value: target[:value].to_s,
            phase: :collect, label: collector.name
          )
        end

        if categories.include?("username") && global_social && seed.username
          checker = Collectors::Social::Checker.new(
            manifest: social_manifest, include_nsfw: include_nsfw, sites_filter: sites_filter,
            exclude_sites: (cn_social ? ["Gitee"] : [])
          )
          jobs.concat(checker.jobs_for(seed.username))
        end
        jobs
      end

      # 每个静态收集器只挑选其 inputs 列表里第一个在当前种子中存在的类型：
      # 例如 email_format 声明 [:email, :domain]，同时提供邮箱和域名时只按邮箱执行一次。
      def first_seed_target(collector, seed)
        collector.inputs.each do |type|
          target = seed_target_for(seed, type)
          return target if target
        end
        nil
      end

      def seed_target_for(seed, type)
        case type.to_sym
        when :username
          seed.username ? { type: :username, value: seed.username } : nil
        when :domain
          return nil if seed.domain.nil?
          return nil if seed.domain_derived? && seed.free_mail_domain?

          { type: :domain, value: seed.domain }
        when :email
          seed.email ? { type: :email, value: seed.email } : nil
        when :phone
          seed.phone ? { type: :phone, value: seed.phone } : nil
        when :ic
          seed.ic ? { type: :ic, value: seed.ic } : nil
        when :org
          seed.org ? { type: :org, value: seed.org } : nil
        when :asn
          seed.asn ? { type: :asn, value: seed.asn } : nil
        when :ip
          nil
        end
      end

      def options_snapshot(cn_social:, global_social:, include_nsfw:, sites_filter:)
        proxy = begin
          parsed = Services::Proxy.parse(@config.proxy)
          parsed ? parsed.safe_label : nil
        rescue ArgumentError
          nil
        end
        {
          "platform_handlers" => cn_social, "global_platforms" => global_social, "include_nsfw" => include_nsfw,
          "sites_filter" => Array(sites_filter), "offline" => @config.network["offline"] == true,
          "refresh" => @config.network["refresh"] == true, "proxy" => proxy,
          "scope" => @scope_guard.snapshot, "collectors" => @registry.all.map(&:name)
        }
      end

      def start_workers
        @queue = Thread::Queue.new
        @phase_mutex = Mutex.new
        @phase_cv = ConditionVariable.new
        @phase_pending = 0
        @workers = Array.new(@worker_count) do
          Thread.new do
            loop do
              job = @queue.pop
              break if job == :stop

              begin
                process_job(job)
              ensure
                phase_job_finished
                emit(:job_done, { "stage" => job.phase.to_s, "job" => job.key })
              end
            end
          end
        end
      end

      def stop_workers
        return if @workers.nil? || @workers.empty?

        workers = @workers
        @workers = []
        workers.length.times { @queue.push(:stop) } if @queue
        workers.each { |thread| thread.join(5) }
      rescue StandardError
        nil
      end

      def run_phase(jobs, stage:)
        return if jobs.empty? || cancelled?

        emit(:phase, { "stage" => stage, "total" => jobs.length, "workers" => @worker_count })
        @phase_mutex.synchronize { @phase_pending = jobs.length }
        jobs.each { |job| @queue.push(job) }
        @phase_mutex.synchronize do
          @phase_cv.wait(@phase_mutex) while @phase_pending.positive?
        end
      end

      def phase_job_finished
        @phase_mutex.synchronize do
          @phase_pending -= 1 if @phase_pending.positive?
          @phase_cv.broadcast if @phase_pending <= 0
        end
      end

      def process_job(job)
        return if cancelled?

        target = { type: job.target_type.to_sym, value: job.target_value.to_s }
        target[:context] = job.context if job.respond_to?(:context) && job.context
        emitted = 0
        emitter = lambda do |result|
          next if cancelled?

          recorded = record_result(job, result)
          emitted += 1 if recorded
        end
        job.collector.collect(@env_obj, target, emitter)
      rescue ScanCancelled
        nil
      rescue ScopeError => e
        record_error_result(job, target, e, scope_code: e.code.to_s) unless cancelled?
      rescue StandardError => e
        record_error_result(job, target, e) unless cancelled?
      end

      # 填充结果默认字段、去重、推导后续阶段线索，并把结果加入本次运行。
      # 返回 true 表示这是该指纹首次出现；重复指纹只合并证据，不重复计数。
      def record_result(job, result, emit_event: true)
        return false unless result.is_a?(Models::Result)

        result = normalize_result_defaults(job, result)
        emit_this = false
        @state_mutex.synchronize do
          existing = @seen_results[result.fingerprint]
          if existing
            existing.evidence = existing.evidence.merge(result.evidence)
            existing.dorks = (existing.dorks + result.dorks).uniq { |dork| [dork["engine"], dork["url"]] }
            existing.tags = (existing.tags + result.tags).uniq
            return false
          end

          @seen_results[result.fingerprint] = result
          @results << result
          derive_from_result(result)
          emit_this = true
        end
        emit(:result, { "result" => result }) if emit_event && emit_this
        emit_this
      end

      def normalize_result_defaults(job, result)
        if job
          result.run_id ||= @run.id
          result.source = job.collector.source if result.source.to_s.empty?
          result.category = job.collector.category if result.category.to_s.empty?
          result.subcategory = job.collector.subcategory if result.subcategory.to_s.empty?
          if result.platform.to_s.empty?
            result.platform = (job.collector.platform_name || job.collector.name).to_s
          end
          result.target_type = job.target_type.to_s if result.target_type.to_s.empty?
          result.target_value = job.target_value.to_s if result.target_value.to_s.empty?
        else
          result.run_id ||= @run.id
        end
        result.refresh_fingerprint!
        result
      end

      # 结果到达时立即提取后续阶段需要的线索：CT/被动 DNS 发现的子域名与所有公开 IP。
      def derive_from_result(result)
        return unless result.found?

        evidence = result.evidence || {}
        if result.kind == "subdomain" || result.target_type == "subdomain"
          host = (evidence["host"] || result.target_value).to_s.downcase
          if valid_subdomain_of_seed?(host)
            @derived_subdomains << host unless @derived_subdomains.include?(host)
          end
        end
        ip = evidence["ip"].to_s
        if !ip.empty? && Services::Canonicalizer.public_ip?(ip) && !@derived_ips.include?(ip)
          @derived_ips << ip
        end
      end

      def valid_subdomain_of_seed?(host)
        seed_domain = @run&.seed&.domain
        return false if seed_domain.nil? || host.empty? || host == seed_domain

        host.end_with?(".#{seed_domain}") && host.match?(/\A[a-z0-9.-]+\z/)
      end

      def record_error_result(job, target, error, scope_code: nil)
        evidence = {
          "error_class" => error.class.name,
          "error" => error.respond_to?(:message) ? error.message : error.to_s
        }
        evidence["scope_code"] = scope_code if scope_code
        evidence["offline_cache_miss"] = true if error.is_a?(OfflineCacheMissError)
        result = Models::Result.new(
          status: "ERROR", kind: "other",
          source: job.collector.source, category: job.collector.category, subcategory: job.collector.subcategory,
          platform: (job.collector.platform_name || job.collector.name).to_s,
          target_type: job.target_type.to_s, target_value: job.target_value.to_s,
          title: "#{job.label} error", confidence: 0.0, evidence: evidence,
          raw_meta: { "probe_performed" => false, "gate_reason" => "collector_exception" },
          tags: ["error"]
        )
        record_result(job, result)
      end

      # 对首轮公司调查发现的员工/团队公开线索继续做被动后续调查：
      # 使用姓名、公司、职位与来源页面作为上下文，自动调度 PersonFollowup 收集器
      # （GitHub 公开用户搜索精确匹配 + Google News RSS 公开提及）；数量受 scan.max_employee_followups 限制。
      def enrich_employee_leads
        return unless @run.categories.include?("company")

        limit = @config.scan["max_employee_followups"].to_i
        return if limit <= 0

        leads = @state_mutex.synchronize do
          @results.select { |result| result.found? && result.kind == "employee_lead" }
        end
        leads = leads.uniq do |result|
          evidence = result.evidence || {}
          company = evidence["company"].to_s.strip.empty? ? result.target_value.to_s : evidence["company"].to_s
          [Services::PersonFollowup.normalize_name(result.title), Services::PersonFollowup.normalize_name(company)]
        end
        leads = leads.reject { |result| Services::PersonFollowup.normalize_name(result.title).empty? }.first(limit)
        return if leads.empty?

        collector = Collectors::Company::PersonFollowup.new
        jobs = leads.map do |result|
          evidence = result.evidence || {}
          company = evidence["company"].to_s.strip
          company = result.target_value.to_s.strip if company.empty?
          context = {
            "name" => result.title.to_s.strip,
            "company" => company,
            "job_title" => (evidence["job_title"] || evidence["role"] || evidence["title"]).to_s.strip,
            "lead_url" => (result.profile_url.to_s.empty? ? result.url.to_s : result.profile_url.to_s),
            "source_lead_url" => result.url.to_s,
            "lead_platform" => result.platform.to_s,
            "lead_source" => result.source.to_s,
            "lead_evidence" => evidence.slice("name", "job_title", "role", "email", "linkedin_url", "same_as", "github_login", "wikidata_id", "url", "profile_url", "source_page", "extraction")
          }
          Collectors::Job.new(
            collector: collector, target_type: "org", target_value: company.empty? ? result.title.to_s : company,
            phase: :person_followup, label: "person:#{result.title}", context: context
          )
        end
        run_phase(jobs, stage: "person_followup")
      end

      # 对 Phase 1 中发现的子域名做一轮受限的公共 DNS 解析，为图谱补充 Subdomain -> IP 的 RESOLVES_TO 边，
      # 同时为后续 IP 基础设施阶段提供公网 IP 线索。解析失败不会产生错误噪声，直接跳过。
      def enrich_subdomains(seed)
        return unless @run.categories.include?("domain_dns")
        return if seed.domain.nil? || seed.free_mail_domain? && seed.domain_derived?

        limit = @config.scan["max_subdomain_resolves"].to_i
        return if limit <= 0

        subs = @state_mutex.synchronize { @derived_subdomains.dup }
        subs = subs.uniq.sort.first(limit)
        return if subs.empty?

        emit(:phase, { "stage" => "enrich_subdomains", "total" => subs.length, "workers" => 1 })
        resolver = @dns || Services::DnsResolver.new(config: @config)
        subs.each do |sub|
          break if cancelled?

          begin
            ips = resolver.resolve_ips(sub)
            Array(ips).uniq.each do |ip|
              next unless Services::Canonicalizer.public_ip?(ip)

              record_type = ip.include?(":") ? "AAAA" : "A"
              result = Models::Result.new(
                run_id: @run.id, status: "FOUND", kind: "dns_record", source: "dns_resolve", category: "domain_dns",
                platform: "dns", target_type: "subdomain", target_value: sub, title: "#{record_type} #{ip}",
                confidence: 0.9, slug: "resolve:#{sub}:#{ip}",
                evidence: {
                  "record_type" => record_type, "host" => sub, "ip" => ip, "value" => ip,
                  "resolved_from" => "discovered_subdomain"
                },
                raw_meta: { "probe_performed" => true, "dns_query" => "#{sub} IN #{record_type}", "dns_provider" => "system" },
                tags: %w[dns subdomain resolve]
              )
              record_result(nil, result)
            end
          rescue DnsError, StandardError
            # 单个子域名解析失败不影响整体扫描；其余子域名继续解析。
            nil
          end
          emit(:job_done, { "stage" => "enrich_subdomains", "job" => "dns:#{sub}" })
        end
      end

      def enrich_ip_infrastructure
        return unless @run.categories.include?("ip_infra")

        limit = @config.scan["max_ips"].to_i
        return if limit <= 0

        collector = @registry.find("ip_infra")
        return if collector.nil?

        ips = @state_mutex.synchronize { @derived_ips.dup }
        ips = ips.select { |ip| Services::Canonicalizer.public_ip?(ip) }.uniq.sort.first(limit)
        return if ips.empty?

        jobs = ips.map do |ip|
          Collectors::Job.new(collector: collector, target_type: "ip", target_value: ip, phase: :ip_infra, label: "ip_infra:#{ip}")
        end
        run_phase(jobs, stage: "ip_infra")
      end

      def finalize_run(seed, categories, previous)
        results = @state_mutex.synchronize { @results.dup }.sort_by(&:sort_key)
        previous_results = previous ? @workspace.results.for_run(previous.id) : nil
        diff = Diff.between(previous_results, results, previous_run_id: previous&.id)

        summary = {
          "total" => results.length,
          "found" => results.count(&:found?),
          "gated_manual" => results.count(&:gated?),
          "not_found" => results.count(&:not_found?),
          "error" => results.count(&:error?),
          "skipped" => results.count(&:skipped?),
          "new_findings" => diff.new_count
        }

        graph = Correlation::GraphBuilder.new(seed: seed, results: results).build
        correlations = Correlation::Analyzer.summarize(graph)

        @run.status = cancelled? ? "cancelled" : "completed"
        @run.finished_at = Time.now.utc
        @run.summary = summary
        @workspace.finalize_run(run: @run, results: results, graph: graph)

        outcome = Outcome.new(
          run: @run, results: results, graph: graph, diff: diff, correlations: correlations,
          previous_run: previous, categories: categories, reports: {}
        )
        emit(:finished, { "outcome" => outcome })
        outcome
      end

      # 进度回调由界面层提供，任何回调异常都不应中断或破坏调查流水线。
      def emit(type, payload)
        return if @progress.nil?

        @progress.call(type, payload)
      rescue StandardError
        nil
      end
    end
  end
end
