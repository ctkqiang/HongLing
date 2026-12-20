# frozen_string_literal: true

require "json"
require "optparse"

module HongLing
  module Commands
    # `hongling sites`：检查 Sherlock 兼容的全球站点清单与 10 个中国平台处理器。
    class Sites < Base
      def run(argv)
        opts = { search: nil, global: false, cn: false, json: false, limit: 60 }
        parser = OptionParser.new do |o|
          o.banner = "hongling sites [options]"
          o.on("--search TERM", t("sites.opt.search")) { |value| opts[:search] = value }
          o.on("--global", t("sites.opt.global")) { opts[:global] = true }
          o.on("--cn", t("sites.opt.cn")) { opts[:cn] = true }
          o.on("--limit N", Integer, t("sites.opt.limit")) { |value| opts[:limit] = value }
          o.on("--json", t("sites.opt.json")) { opts[:json] = true }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        social = manifest
        stats = social.stats
        include_global = opts[:global] || !opts[:cn]
        include_cn = opts[:cn] || !opts[:global]
        global_sites = opts[:search] ? social.search(opts[:search]) : social.sites.values
        all_cn_platforms = Collectors::CnSocial.platforms(config: config, env: options[:env] || ENV)
        cn_platforms = all_cn_platforms
        cn_platforms = cn_platforms.select { |p| "#{p.key} #{p.display} #{p.description(@lang)}".downcase.include?(opts[:search].downcase) } if opts[:search]

        if opts[:json]
          payload = {
            "source" => social.source,
            "stats" => stats,
            "global" => include_global ? global_sites.map { |s| { "name" => s.name, "url" => s.url, "url_main" => s.url_main, "error_type" => s.error_types, "nsfw" => s.is_nsfw, "regex" => s.regex_check, "probe" => s.url_probe, "method" => s.request_method, "search_url" => s.search_url, "manual_gated" => s.manual_gated } } : [],
            "platform_handlers" => include_cn ? cn_platforms.map { |p| { "platform" => p.key, "name" => p.display, "handle_note" => p.handle_note, "strategy" => p.strategy, "description" => p.description(@lang) } } : []
          }
          say(JSON.pretty_generate(payload))
          return 0
        end

        say("")
        say(ui.section(t("sites.title")))
        say("  #{theme.paint(t('sites.summary', total: stats[:total], source: social.source, nsfw: stats[:nsfw], cn: all_cn_platforms.length), :muted)}")
        say("")

        if include_global
          listed = global_sites
          shown = opts[:limit].to_i.positive? ? listed.first(opts[:limit].to_i) : listed
          if listed.empty?
            say("  #{theme.paint(t('sites.none'), :muted)}")
          else
            headers = [t("sites.columns.name"), t("sites.columns.url"), t("sites.columns.type"), t("sites.columns.nsfw"), t("sites.columns.regex")]
            rows = shown.sort_by { |site| site.name.downcase }.map do |site|
              type = site.error_types.join("+")
              type = "#{type} (manual)" if site.manual_gated
              [ui.truncate(site.name, 28), ui.truncate(site.url, 46), type, site.is_nsfw ? "yes" : "", site.regex_check ? "yes" : ""]
            end
            say("  #{theme.paint("GLOBAL SITES (#{listed.length})", :bold_cyan)}")
            ui.table(headers, rows).each { |line| say(line) }
            say("  #{theme.paint(t('common.showing', shown: shown.length, total: listed.length), :muted)}") if shown.length < listed.length
            say("")
          end
        end

        return 0 unless include_cn

        if cn_platforms.empty?
          say("  #{theme.paint(t('sites.none'), :muted)}") if opts[:cn]
          return 0
        end
        say("  #{theme.paint(t('sites.cn.title'), :bold_cyan)}")
        headers = [t("sites.columns.platform"), t("sites.columns.handle"), t("sites.columns.strategy"), t("sites.columns.notes")]
        rows = cn_platforms.map do |platform|
          [platform.key, ui.truncate(platform.handle_note, 28), ui.truncate(platform.strategy, 36), ui.truncate(platform.description(@lang), 52)]
        end
        ui.table(headers, rows).each { |line| say(line) }
        say("")
        0
      end
    end
  end
end
