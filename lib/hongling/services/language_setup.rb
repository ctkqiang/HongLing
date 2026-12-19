# frozen_string_literal: true

module HongLing
  # 首次运行与 `hongling init` 共用的语言选择流程。
  # 在用户尚未选择语言之前，提示本身同时使用中文和英文；选择结果写入 config.yaml 后会一直沿用。
  module LanguageSetup
    module_function

    def prompt(stdin, stdout)
      stdout.puts ""
      stdout.puts "  ◆ HongLing 红绫 · 首次运行设置 / First-run setup"
      stdout.puts "  请选择界面语言 / Select your interface language"
      stdout.puts "    [1] 中文"
      stdout.puts "    [2] English"
      loop do
        stdout.print "  ❯ "
        stdout.flush if stdout.respond_to?(:flush)
        line = stdin.gets
        return "en" if line.nil?

        choice = parse_choice(line)
        return choice if choice

        stdout.puts "  请输入 1 或 2。 / Please enter 1 or 2."
      end
    end

    def parse_choice(line)
      text = line.to_s.strip.downcase
      return "zh" if %w[1 zh cn 中文 chinese 简体中文].include?(text)
      return "en" if %w[2 en english 英文].include?(text)

      Config.normalize_language(text)
    end
  end
end
