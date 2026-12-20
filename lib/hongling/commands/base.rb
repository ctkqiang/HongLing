# frozen_string_literal: true

module HongLing
  module Commands
    # 所有子命令的基类。命令对象接收注入的标准输入输出与配置，因此测试可以完全脱离真实终端运行。
    class Base
      attr_reader :config, :stdout, :stderr, :stdin, :options, :lang, :theme, :ui

      def initialize(config:, stdout: $stdout, stderr: $stderr, stdin: $stdin, options: {})
        @config = config
        @stdout = stdout
        @stderr = stderr
        @stdin = stdin
        @options = options || {}
        @lang = options[:lang] || config.language || "en"
        @theme = UI::Theme.new(io: stdout, color: options[:color])
        @ui = UI::Renderer.new(theme: @theme)
      end

      def run(_argv)
        raise NotImplementedError, "#{self.class} must implement #run"
      end

      protected

      def t(key, vars = {})
        I18n.t(@lang, key, vars)
      end

      def say(line = "")
        stdout.puts(line)
      end

      def workspace
        @workspace ||= Store::Workspace.new(config).open
      end

      def close_workspace
        @workspace&.close
        @workspace = nil
      end

      def catalog
        @catalog ||= Collectors::OsintFramework::Catalog.load_default
      end

      def manifest
        @manifest ||= Collectors::Social::Manifest.load_default(
          path: config.sites_file, config: config, env: options[:env] || ENV
        )
      end

      def tty?
        return options[:tty] unless options[:tty].nil?

        stdout.respond_to?(:tty?) && stdout.tty?
      end

      # 子命令帮助：显示用法、全部选项与一行提示。OptionParser#summarize 会按宽度自动对齐。
      def print_help(parser)
        say("")
        say(ui.section(help_title))
        say("  #{theme.paint(t('help.subcommand_usage', command: command_name), :bold_cyan)}")
        say("")
        say(ui.section(t("common.options")))
        say("")
        parser.summarize([], 30).each { |line| say("  #{line}") }
        say("")
        0
      end

      def help_title
        @help_title ||= "hongling #{command_name}"
      end

      def command_name
        self.class.name.to_s.split("::").last.downcase
      end

      def title_with_logo(title)
        "#{theme.paint("◆ #{title}", :brand)}"
      end

      def render_callout(message, style: :error)
        err_theme = UI::Theme.new(io: stderr, color: theme.color?)
        UI::Renderer.new(theme: err_theme).callout(message, style: style, indent: 0).each { |line| stderr.puts(line) }
      end

      # 统一的错误渲染：调用方通常让异常冒泡到 Application::Main，这里只负责向 stderr 输出。
      def warn(message)
        prefix = theme.paint("hongling:", :bold_yellow)
        stderr.puts("#{prefix} #{message}")
      end
    end
  end
end
