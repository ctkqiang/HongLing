# frozen_string_literal: true

require "optparse"

module HongLing
  module Commands
    # `hongling scan`：被动 OSINT 主命令。
    #
    # 负责解析调查种子与流水线选项、校验代理/输出格式/范围规则、覆盖配置后调用 Pipeline::Engine，
    # 写出 JSON/CSV/Markdown 报告并在终端打印分组摘要。TTY 下实时输出阶段进度与 FOUND/GATED 结果，
    # 按 Ctrl+C 会请求引擎协作取消并保存已有部分结果，而不是直接丢失进度。
    class Scan < Base
      def run(argv)
        opts = {
          username: nil, domain: nil, email: nil, phone: nil, ic: nil, org: nil, asn: nil, categories: nil,
          cn_social: nil, global_social: nil, include_nsfw: nil, proxy: nil, output: nil, out_dir: nil,
          offline: nil, refresh: nil, sites_file: nil, platforms_file: nil, sites: nil, collectors_dir: nil,
          workers: nil, timeout: nil, rps: nil, quiet: false, scope: {}
        }
        parser = build_parser(opts)
        parser.parse!(argv)
        return print_help(parser) if @show_help

        formats = normalize_formats(opts[:output])
        seed = Models::Seed.new(
          username: opts[:username], domain: opts[:domain], email: opts[:email], phone: opts[:phone],
          ic: opts[:ic], org: opts[:org], asn: opts[:asn]
        )
        raise UsageError, t("scan.validation.no_seed") if seed.empty?

        categories = opts[:categories] || config.scan["categories"]
        effective_config = build_effective_config(opts)
        guard = Services::ScopeGuard.new(effective_config.scope).merge(opts[:scope])
        # 先在启动引擎前检查种子范围，避免创建注定失败的运行记录。
        guard.check_seed!(seed)

        sites_arg = opts[:sites] ? split_list(opts[:sites]) : nil
        reports_dir = opts[:out_dir] || config.reports_dir

        workspace.open
        engine = Pipeline::Engine.new(
          config: effective_config, workspace: workspace, scope_guard: guard, locale: @lang, env: options[:env] || ENV
        )
        progress = tty? && !opts[:quiet] ? live_progress : nil
        outcome = run_engine_with_interrupt(engine, seed, categories, opts, sites_arg, progress)

        export_reports(outcome, formats, reports_dir)
        say(Report::TerminalReport.new(theme: theme, lang: @lang).render(outcome))
        if outcome.run.status == "cancelled"
          ui.callout([t("scan.cancelled", run_id: outcome.run.id)], title: t("common.cancelled"), style: :warn).each { |line| say(line) }
        end
        0
      ensure
        close_workspace
      end

      private

      def build_parser(opts)
        @show_help = false
        OptionParser.new do |o|
          o.banner = "hongling scan [options]"
          o.on("--username HANDLE", t("scan.opt.username")) { |value| opts[:username] = value }
          o.on("--domain DOMAIN", t("scan.opt.domain")) { |value| opts[:domain] = value }
          o.on("--email EMAIL", t("scan.opt.email")) { |value| opts[:email] = value }
          o.on("--phone NUMBER", t("scan.opt.phone")) { |value| opts[:phone] = value }
          o.on("--ic NUMBER", t("scan.opt.ic")) { |value| opts[:ic] = value }
          o.on("--org ORG", t("scan.opt.org")) { |value| opts[:org] = value }
          o.on("--company NAME", t("scan.opt.company")) { |value| opts[:org] = value }
          o.on("--asn ASN", t("scan.opt.asn")) { |value| opts[:asn] = value }
          o.on("--categories LIST", t("scan.opt.categories")) { |value| opts[:categories] = value }
          o.on("--cn-social", t("scan.opt.cn_social")) { opts[:cn_social] = true }
          o.on("--no-cn-social", t("scan.opt.no_cn_social")) { opts[:cn_social] = false }
          o.on("--global-social", t("scan.opt.global_social")) { opts[:global_social] = true }
          o.on("--no-global-social", t("scan.opt.no_global_social")) { opts[:global_social] = false }
          o.on("--include-nsfw", t("scan.opt.include_nsfw")) { opts[:include_nsfw] = true }
          o.on("--proxy URL", t("scan.opt.proxy")) { |value| opts[:proxy] = value }
          o.on("--output FORMATS", t("scan.opt.output")) { |value| opts[:output] = value }
          o.on("--out-dir DIR", t("scan.opt.out_dir")) { |value| opts[:out_dir] = value }
          o.on("--offline", t("scan.opt.offline")) { opts[:offline] = true }
          o.on("--refresh", "--no-cache", t("scan.opt.refresh")) { opts[:refresh] = true }
          o.on("--sites-file PATH", t("scan.opt.sites_file")) { |value| opts[:sites_file] = value }
          o.on("--platforms-file PATH", t("scan.opt.platforms_file")) { |value| opts[:platforms_file] = value }
          o.on("--sites LIST", t("scan.opt.sites")) { |value| opts[:sites] = value }
          o.on("--collectors-dir DIR", t("scan.opt.collectors_dir")) { |value| opts[:collectors_dir] = value }
          o.on("--workers N", Integer, t("scan.opt.workers")) { |value| opts[:workers] = value }
          o.on("--timeout SECONDS", Float, t("scan.opt.timeout")) { |value| opts[:timeout] = value }
          o.on("--rps RATE", Float, t("scan.opt.rps")) { |value| opts[:rps] = value }
          o.on("--allow-domain DOMAIN", t("scan.opt.allow_domain")) { |value| (opts[:scope]["allow_domains"] ||= []) << value }
          o.on("--deny-domain DOMAIN", t("scan.opt.deny_domain")) { |value| (opts[:scope]["deny_domains"] ||= []) << value }
          o.on("--allow-username NAME", t("scan.opt.allow_username")) { |value| (opts[:scope]["allow_usernames"] ||= []) << value }
          o.on("--deny-username NAME", t("scan.opt.deny_username")) { |value| (opts[:scope]["deny_usernames"] ||= []) << value }
          o.on("--allow-asn ASN", t("scan.opt.allow_asn")) { |value| (opts[:scope]["allow_asns"] ||= []) << value }
          o.on("--deny-asn ASN", t("scan.opt.deny_asn")) { |value| (opts[:scope]["deny_asns"] ||= []) << value }
          o.on("--quiet", "--no-progress", t("scan.opt.quiet")) { opts[:quiet] = true }
          o.on("-h", "--help", t("scan.opt.help")) { @show_help = true }
        end
      end

      def normalize_formats(value)
        raw = value.nil? ? Array(config.output["formats"]).join(",") : value
        Report::Exporter.normalize_formats(raw)
      rescue UsageError
        raise UsageError, t("scan.validation.bad_output", format: raw)
      end

      def split_list(value)
        value.to_s.split(",").map(&:strip).reject(&:empty?)
      end

      def positive!(value, option, integer: false)
        return if value.nil?
        valid = integer ? value.is_a?(Integer) && value.positive? : value.is_a?(Numeric) && value.positive?
        return if valid

        key = integer ? "scan.validation.no_positive_int" : "scan.validation.no_positive_number"
        raise UsageError, t(key, option: option)
      end

      def build_effective_config(opts)
        positive!(opts[:workers], "--workers", integer: true)
        positive!(opts[:rps], "--rps")
        positive!(opts[:timeout], "--timeout")
        if opts[:proxy]
          begin
            Services::Proxy.parse(opts[:proxy])
          rescue ArgumentError
            raise UsageError, t("scan.validation.bad_proxy", value: opts[:proxy])
          end
        end

        network = {}
        network["concurrency"] = opts[:workers] if opts[:workers]
        network["per_host_rps"] = opts[:rps] if opts[:rps]
        network["timeout"] = opts[:timeout].ceil if opts[:timeout]
        network["proxy"] = opts[:proxy] if opts[:proxy]
        network["offline"] = true if opts[:offline]
        network["refresh"] = true if opts[:refresh]

        scan = {}
        scan["sites_filter"] = split_list(opts[:sites]) if opts[:sites]
        scan["include_nsfw"] = true if opts[:include_nsfw] == true
        scan["include_nsfw"] = false if opts[:include_nsfw] == false
        scan["cn_social"] = opts[:cn_social] unless opts[:cn_social].nil?
        scan["global_social"] = opts[:global_social] unless opts[:global_social].nil?

        overrides = {}
        overrides["network"] = network unless network.empty?
        overrides["scan"] = scan unless scan.empty?
        overrides["sites_file"] = opts[:sites_file] if opts[:sites_file]
        overrides["platforms_file"] = opts[:platforms_file] if opts[:platforms_file]
        overrides["collectors_dir"] = opts[:collectors_dir] if opts[:collectors_dir]
        overrides.empty? ? config.with({}, env: options[:env] || ENV) : config.with(overrides, env: options[:env] || ENV)
      end

      def run_engine_with_interrupt(engine, seed, categories, opts, sites_filter, progress)
        previous_handler = nil
        begin
          previous_handler = Signal.trap("INT") { engine.cancel! }
        rescue ArgumentError, StandardError
          previous_handler = nil
        end
        engine.run(
          seed: seed, categories: categories, cn_social: opts[:cn_social], global_social: opts[:global_social],
          include_nsfw: opts[:include_nsfw], sites_filter: sites_filter, progress: progress
        )
      ensure
        begin
          Signal.trap("INT", previous_handler) if previous_handler
        rescue ArgumentError, StandardError
          nil
        end
      end

      def export_reports(outcome, formats, out_dir)
        catalog = begin
          Collectors::OsintFramework::Catalog.load_default
        rescue ManifestError
          nil
        end
        Report::Exporter.new(catalog: catalog).export(outcome, formats: formats, out_dir: out_dir)
      rescue HongLing::Error => e
        warn(t("error.export", message: e.message))
      end

      def live_progress
        lambda do |type, payload|
          case type
          when :run_started
            say("")
            say("  #{theme.paint(theme.glyph(:chevron), :accent)} #{theme.paint(t('scan.starting', run_id: payload['run'].id), :bold_white)}")
          when :phase
            stage = payload["stage"]
            line = case stage
                   when "collect" then t("scan.phase.collect", count: payload["total"], workers: payload["workers"])
                   when "enrich_subdomains" then t("scan.phase.enrich_subdomains", count: payload["total"])
                   when "ip_infra" then t("scan.phase.ip_infra", count: payload["total"])
                   else stage.to_s
                   end
            say("  #{theme.paint(theme.glyph(:bullet), :accent)} #{theme.paint(line, :muted)}")
          when :result
            result = payload["result"]
            next unless result.found? || result.gated?

            key = result.found? ? "scan.live.found" : "scan.live.gated"
            platform = result.platform.to_s.empty? ? result.source : result.platform
            detail = [result.kind, result.title].reject(&:empty?).join(" · ")
            style = result.found? ? :bold_green : :bold_yellow
            say("    #{theme.paint(t(key, platform: ui.truncate(platform, 18), target: ui.truncate(result.target_value, 22), detail: ui.truncate(detail, 52)), style)}")
          end
        end
      end
    end
  end
end
