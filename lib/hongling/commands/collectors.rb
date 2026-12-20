# frozen_string_literal: true

require "json"
require "optparse"

module HongLing
  module Commands
    # `hongling collectors`：列出内置、中国平台、声明式收集器以及全球社交清单规模。
    class CollectorsCommand < Base
      # 类名加 Command 后缀，避免在 Commands 命名空间内遮蔽 HongLing::Collectors。
      def run(argv)
        json_output = false
        parser = OptionParser.new do |o|
          o.banner = "hongling collectors [--json]"
          o.on("--json", t("catalog.opt.json")) { json_output = true }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        registry = Collectors::Registry.build_default(config: config, env: options[:env] || ENV)
        social = manifest
        cn_count = registry.cn_social.length
        payload = {
          "count" => registry.all.length,
          "platform_handlers_count" => cn_count,
          "social_sites" => social.size,
          "errors" => registry.errors,
          "collectors" => registry.all.map do |collector|
            {
              "name" => collector.name, "category" => collector.category, "subcategory" => collector.subcategory,
              "inputs" => collector.inputs.map(&:to_s), "source" => collector.source,
              "description" => collector.description(@lang),
              "declarative" => collector.is_a?(Collectors::DeclarativeCollector)
            }
          end
        }
        if json_output
          say(JSON.pretty_generate(payload))
          return 0
        end

        say("")
        say(ui.section(t("collectors.title")))
        say("  #{theme.paint(t('collectors.summary', count: registry.all.length, social: social.size, cn: cn_count), :muted)}")
        registry.errors.each { |error| say("  #{theme.paint("▲ #{error}", :yellow)}") }
        say("")
        rows = registry.all.map do |collector|
          [
            collector.name, collector.category, collector.inputs.join(","), collector.source,
            ui.truncate(collector.description(@lang), 64)
          ]
        end
        headers = [
          t("collectors.columns.name"), t("collectors.columns.category"), t("collectors.columns.inputs"),
          t("collectors.columns.source"), t("collectors.columns.description")
        ]
        ui.table(headers, rows).each { |line| say(line) }
        say("")
        0
      end
    end
  end
end
