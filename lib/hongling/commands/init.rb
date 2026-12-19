# frozen_string_literal: true

require "optparse"

module HongLing
  module Commands
    # `hongling init`：交互式首次设置。询问并保存界面语言（中文 / English），
    # 后续所有命令与 TUI 都会读取 config.yaml 中的 language 字段并沿用同一语言。
    class Init < Base
      def run(argv)
        lang_option = nil
        parser = OptionParser.new do |o|
          o.banner = "hongling init [--lang zh|en]"
          o.on("--lang LANG", t("init.opt.lang")) { |value| lang_option = value }
          o.on("-h", "--help", t("help.global.help")) { return print_help(o) }
        end
        parser.parse!(argv)

        chosen = nil
        if lang_option
          chosen = Config.normalize_language(lang_option)
          raise UsageError, t("error.invalid_language", value: lang_option) if chosen.nil?

          config.set_language!(chosen)
        elsif tty? || (stdin.respond_to?(:tty?) && stdin.tty? && stdout.respond_to?(:tty?) && stdout.tty?)
          chosen = LanguageSetup.prompt(stdin, stdout)
          config.set_language!(chosen)
        elsif config.language
          chosen = config.language
        else
          raise UsageError, t("init.non_interactive")
        end

        render_result(chosen)
        0
      end

      private

      def render_result(chosen)
        lines = ui.kv([
          [t("common.language"), "#{I18n.locale_name(chosen)} (#{chosen})"],
          [t("config.path"), config.path],
          [t("doctor.data_dir"), config.data_dir]
        ], indent: 0, label_width: 14)
        say("")
        say(ui.panel(lines, title: title_with_logo(t("init.title")), border_style: :accent))
        say("")
        ui.callout([t("init.saved", path: config.path), t("init.next_steps")], title: t("init.done"), style: :ok).each { |line| say(line) }
        say("")
      end
    end
  end
end
