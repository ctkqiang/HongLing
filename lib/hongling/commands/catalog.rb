# frozen_string_literal: true

require "json"
require "optparse"

module HongLing
  module Commands
    # `hongling catalog`：离线浏览 OSINT Framework 目录。支持 list、show <分类>、search <关键词>。
    class Catalog < Base
      def run(argv)
        opts = { json: false, limit: 25 }
        parser = OptionParser.new do |o|
          o.banner = "hongling catalog [list | show <category> | search <term>] [options]"
          o.on("--limit N", Integer, t("catalog.opt.limit")) { |value| opts[:limit] = value }
          o.on("--json", t("catalog.opt.json")) { opts[:json] = true }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.permute!(argv)
        mode = (argv.shift || "list").downcase
        cat = catalog
        stats = cat.stats
        limit = [opts[:limit].to_i, 0].max

        case mode
        when "list"
          categories = cat.categories
          if opts[:json]
            say(JSON.pretty_generate("source" => cat.source, "retrieved_at" => cat.retrieved_at, "stats" => stats, "categories" => categories.map(&:to_h)))
            return 0
          end
          say("")
          say(ui.section(t("catalog.title")))
          say("  #{theme.paint(t('catalog.summary', source: cat.source, categories: stats[:categories], tools: stats[:tools], retrieved: cat.retrieved_at), :muted)}")
          say("")
          rows = categories.map { |category| [category.name, category.count.to_s, category.children.length.to_s] }
          ui.table([t("catalog.columns.name"), t("catalog.columns.tools"), t("catalog.columns.subfolders")], rows, align: [:left, :right, :right]).each { |line| say(line) }
          say("")
        when "show"
          name = argv.join(" ")
          category = cat.find_category(name)
          if category.nil?
            say("  #{theme.paint(t('catalog.no_results'), :muted)}")
            return 0
          end
          all = cat.tools_in(category, include_deprecated: false)
          shown = limit.positive? ? all.first(limit) : all
          if opts[:json]
            say(JSON.pretty_generate("category" => category.name, "path" => category.path, "total" => all.length, "tools" => shown.map(&:to_h)))
            return 0
          end
          say("")
          say(ui.section(t("catalog.show.title", name: category.name)))
          say("  #{theme.paint(t('catalog.path', path: category.path), :muted)}")
          say("  #{theme.paint(t('catalog.tools', total: all.length, shown: shown.length), :muted)}")
          say("")
          rows = shown.map { |tool| [ui.truncate(tool.name, 30), ui.truncate(tool.url, 44), ui.truncate(tool.description, 64)] }
          ui.table([t("catalog.columns.name"), t("catalog.columns.url"), t("catalog.columns.description")], rows).each { |line| say(line) }
          say("")
        when "search"
          term = argv.join(" ")
          results = cat.search(term)
          shown = limit.positive? ? results.first(limit) : results
          if opts[:json]
            say(JSON.pretty_generate("query" => term, "total" => results.length, "tools" => shown.map(&:to_h)))
            return 0
          end
          say("")
          say(ui.section("#{t('catalog.title')} · #{term}"))
          if results.empty?
            say("  #{theme.paint(t('catalog.no_results'), :muted)}")
            return 0
          end
          say("  #{theme.paint(t('common.showing', shown: shown.length, total: results.length), :muted)}")
          say("")
          rows = shown.map { |tool| [ui.truncate(tool.name, 28), ui.truncate(tool.category, 22), ui.truncate(tool.url, 42), ui.truncate(tool.description, 48)] }
          ui.table([t("catalog.columns.name"), t("catalog.columns.category"), t("catalog.columns.url"), t("catalog.columns.description")], rows).each { |line| say(line) }
          say("")
        else
          raise UsageError, t("catalog.usage")
        end
        0
      end
    end
  end
end
