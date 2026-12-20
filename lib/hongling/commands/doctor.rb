# frozen_string_literal: true

require "json"
require "optparse"

module HongLing
  module Commands
    # `hongling doctor`：完全离线地检查 Ruby 版本、配置、语言、数据目录、数据库完整性、
    # 全球站点清单、中国平台处理器、OSINT Framework 目录、收集器注册表、代理与响应缓存。
    class Doctor < Base
      def run(argv)
        json_output = false
        parser = OptionParser.new do |o|
          o.banner = "hongling doctor [--json]"
          o.on("--json", t("doctor.opt.json")) { json_output = true }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        checks = []
        issues = []
        add = lambda do |name, key, value, ok: true, detail: nil|
          checks << { "name" => name, "label" => t(key), "value" => value, "ok" => ok, "detail" => detail }
          issues << "#{name}: #{detail || value}" unless ok
        end

        add.call("ruby", "doctor.ruby", "#{RUBY_VERSION} (#{RUBY_PLATFORM})")
        # 配置文件是可选的：不存在时所有设置都来自内置默认值，仍属于健康的离线诊断结果。
        add.call("config", "doctor.config", config.path)

        add.call("language", "doctor.language", "#{I18n.locale_name(@lang)} (#{@lang})")
        data_ok = File.directory?(config.data_dir) ? File.writable?(config.data_dir) : File.writable?(nearest_existing_parent(config.data_dir))
        add.call("data_dir", "doctor.data_dir", config.data_dir, ok: data_ok)

        begin
          workspace.open
          integrity = workspace.integrity
          stats = workspace.stats
          add.call("database", "doctor.database", t("doctor.db_ok", integrity: integrity, schema: stats[:schema_version]), ok: integrity == "ok")
          add.call("cache", "doctor.cache", t("doctor.cache_ok", entries: stats[:cache_entries], bytes: stats[:cache_bytes]))
        rescue StandardError => e
          add.call("database", "doctor.database", e.message, ok: false)
        ensure
          close_workspace
        end

        begin
          social = manifest
          stats = social.stats
          add.call("manifest", "doctor.manifest", t("doctor.manifest_ok", count: stats[:total], regex_errors: stats[:regex_errors]), ok: stats[:regex_errors].zero?)
        rescue StandardError => e
          add.call("manifest", "doctor.manifest", e.message, ok: false)
        end

        begin
          platforms = Collectors::CnSocial.platforms(config: config, env: options[:env] || ENV)
          add.call("platform_handlers", "doctor.cn", t("doctor.cn_ok", count: platforms.length))
        rescue StandardError => e
          add.call("platform_handlers", "doctor.cn", e.message, ok: false)
        end

        begin
          cat = catalog
          cs = cat.stats
          add.call("catalog", "doctor.catalog", t("doctor.catalog_ok", categories: cs[:categories], tools: cs[:tools]))
        rescue StandardError => e
          add.call("catalog", "doctor.catalog", e.message, ok: false)
        end

        begin
          registry = Collectors::Registry.build_default(config: config, env: options[:env] || ENV)
          ok = registry.errors.empty?
          detail = registry.errors.join("; ")
          add.call("collectors", "doctor.collectors", t("doctor.collectors_ok", count: registry.all.length), ok: ok, detail: ok ? nil : detail)
        rescue StandardError => e
          add.call("collectors", "doctor.collectors", e.message, ok: false)
        end

        proxy_value = config.proxy
        if proxy_value.nil?
          add.call("proxy", "doctor.proxy", t("doctor.proxy_none"))
        else
          begin
            proxy = Services::Proxy.parse(proxy_value)
            add.call("proxy", "doctor.proxy", t("doctor.proxy_ok", scheme: proxy.scheme, host: proxy.host, port: proxy.port))
          rescue ArgumentError => e
            add.call("proxy", "doctor.proxy", e.message, ok: false)
          end
        end

        if json_output
          say(JSON.pretty_generate("ok" => issues.empty?, "checks" => checks, "issues" => issues))
          return issues.empty? ? 0 : 1
        end

        lines = checks.map do |check|
          icon = check["ok"] ? theme.paint(theme.glyph(:ok), :bold_green) : theme.paint(theme.glyph(:err), :bold_red)
          label = theme.paint(ui.pad_right(check["label"], 22), :muted)
          "#{icon} #{label} #{check['value']}"
        end
        say("")
        say(ui.panel(lines, title: title_with_logo(t("doctor.title")), right_title: issues.empty? ? theme.paint("● OK", :bold_green) : theme.paint("▲ #{issues.length}", :bold_yellow), border_style: issues.empty? ? :green : :yellow))
        say("")
        if issues.empty?
          ui.callout([t("doctor.healthy")], style: :ok).each { |line| say(line) }
        else
          ui.callout(issues, title: t("doctor.issues", count: issues.length), style: :warn).each { |line| say(line) }
        end
        say("")
        issues.empty? ? 0 : 1
      end

      private

      def nearest_existing_parent(path)
        current = File.expand_path(path)
        current = File.dirname(current) until File.exist?(current) || current == File.dirname(current)
        current
      end
    end
  end
end
