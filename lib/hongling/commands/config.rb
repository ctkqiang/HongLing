# frozen_string_literal: true

require "json"
require "yaml"

module HongLing
  module Commands
    # `hongling config`：查看、读取或设置持久化配置。language 的修改会立即影响下一次启动的界面语言。
    class ConfigCommand < Base
      # 类名加 Command 后缀，避免在 Commands 命名空间内遮蔽 HongLing::Config。
      def run(argv)
        args = argv.dup
        if args.first == "--help" || args.first == "-h"
          parser = OptionParser.new { |o| o.banner = t("config.usage") }
          @help_title = "hongling config"
          return print_help(parser)
        end
        sub = (args.shift || "show").downcase
        case sub
        when "path"
          say(config.path)
        when "show"
          say("")
          say(ui.section(t("config.title")))
          say("  #{theme.paint(t('config.path', path: config.path), :muted)}")
          say("")
          say(YAML.dump(config.to_h).lines.map { |line| "  #{line}" }.join.chomp)
          say("")
        when "get"
          key = args.shift
          raise UsageError, t("config.usage") if key.nil?

          value = config.get(key)
          say(format_value(value)) unless value.nil?
        when "set"
          key = args.shift
          value = args.join(" ")
          raise UsageError, t("config.usage") if key.nil? || args.empty?
          raise UsageError, t("config.unknown_key", key: key) unless HongLing::Config::SETTABLE_KEYS.key?(key)

          converted = config.set!(key, value)
          config.save!
          say(t("config.updated", key: key, value: format_value(converted)))
        when "keys"
          HongLing::Config::SETTABLE_KEYS.each_key { |key| say(key) }
        else
          raise UsageError, t("config.usage")
        end
        0
      end

      private

      def format_value(value)
        case value
        when Array then value.join(",")
        when Hash then JSON.generate(value)
        when nil then ""
        else value.to_s
        end
      end
    end
  end
end
