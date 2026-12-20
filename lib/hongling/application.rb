# frozen_string_literal: true

require "did_you_mean"

module HongLing
  module Application
    # 命令行主入口：解析全局选项、加载并校验配置、处理首次运行的语言选择与持久化，
    # 然后把剩余参数分发给对应子命令。所有面向用户的错误都按当前语言本地化并以语义化退出码返回：
    # 0 成功、1 运行时错误、2 用法/配置/范围错误、130 用户中断。
    class Main
      COMMAND_ORDER = %w[init scan tui sites catalog history graph collectors config db doctor mcp help].freeze
      COMMANDS = {
        "init" => Commands::Init,
        "scan" => Commands::Scan,
        "tui" => Commands::Interactive,
        "interactive" => Commands::Interactive,
        "menu" => Commands::Interactive,
        "sites" => Commands::Sites,
        "catalog" => Commands::Catalog,
        "history" => Commands::History,
        "graph" => Commands::Graph,
        "collectors" => Commands::CollectorsCommand,
        "config" => Commands::ConfigCommand,
        "db" => Commands::Db,
        "doctor" => Commands::Doctor,
        "mcp" => Commands::Mcp,
        "help" => nil,
        "version" => nil
      }.freeze
      ALIASES = %w[interactive menu].freeze

      attr_reader :argv, :stdin, :stdout, :stderr, :env

      def initialize(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr, env: ENV, tty: nil)
        @argv = argv.dup
        @stdin = stdin
        @stdout = stdout
        @stderr = stderr
        @env = env
        @tty = if tty.nil?
                 stdin.respond_to?(:tty?) && stdin.tty? && stdout.respond_to?(:tty?) && stdout.tty?
               else
                 tty
               end
        @config_path = nil
        @data_dir = nil
        @lang_value = nil
        @timeout_value = nil
        @color = nil
        @global_error = nil
        @invalid_lang = nil
        @handled = false
        @command = nil
        @rest = []
        @lang = "en"
      end

      def call
        parse_globals!
        return print_version_early if @handled == :version

        begin
          @base_config = Config.new(path: @config_path, env: env)
        rescue ConfigError => e
          fallback = Config.normalize_language(@lang_value) || I18n.from_env(env)
          @lang = fallback
          @theme = UI::Theme.new(io: stderr, color: @color)
          render_error(I18n.t(@lang, "error.config", message: e.message))
          return 2
        end

        @lang = resolve_language
        @theme = UI::Theme.new(io: stdout, color: @color)
        @ui = UI::Renderer.new(theme: @theme)

        if @invalid_lang || @global_error
          message = @invalid_lang ? t("error.invalid_language", value: @invalid_lang) : t("error.invalid_option", message: @global_error)
          render_error(message)
          return 2
        end

        overrides = {}
        overrides["data_dir"] = @data_dir if @data_dir
        overrides["network"] = { "timeout" => @timeout_value } if @timeout_value
        # init 自己负责“首次询问并保存语言”；这里不能把环境推断的语言写进内存配置，
        # 否则非交互的 `hongling init` 会误以为已经初始化过。只有显式 --lang 才按 init 语义持久化。
        if @command == "init" && @lang_value
          begin
            @base_config.set_language!(@lang)
          rescue ConfigError
            nil
          end
        elsif @command != "init"
          @base_config.language = @lang unless @base_config.language
        end
        @config = overrides.empty? ? @base_config : @base_config.with(overrides, env: env)

        if @handled == :help || @command.nil?
          stdout.puts(render_help)
          return 0
        end
        return print_version if @command == "version"

        if @command == "help"
          topic = @rest.first
          if topic && COMMANDS.key?(topic) && COMMANDS[topic]
            return run_command(COMMANDS[topic], ["--help"])
          end

          stdout.puts(render_help)
          return 0
        end

        klass = COMMANDS[@command]
        unless klass
          render_unknown_command(@command)
          return 2
        end
        run_command(klass, @rest)
      rescue InvalidSeedError => e
        render_error(t("error.seed.invalid", field: e.field, value: e.value))
        2
      rescue ScopeError => e
        render_error(t("error.scope.#{e.code}", value: e.value))
        2
      rescue InvalidCategoryError => e
        render_error(t("error.category.unknown", category: e.category, valid: Collectors::CATEGORIES.join(", ")))
        2
      rescue NoMatchingCollectorsError
        render_error(t("error.no_collectors"))
        2
      rescue ConfigError => e
        render_error(t("error.config", message: e.message))
        2
      rescue ManifestError => e
        render_error(t("error.manifest", message: e.message))
        1
      rescue UsageError => e
        render_error(e.message)
        2
      rescue OptionParser::ParseError => e
        render_error(t("error.invalid_option", message: e.message))
        2
      rescue Interrupt
        stderr.puts("")
        stderr.puts(t("error.interrupted"))
        130
      rescue HongLing::Error => e
        render_error(e.message)
        1
      end

      private

      def t(key, vars = {})
        I18n.t(@lang, key, vars)
      end

      # 全局选项可以出现在命令之前或之后：这里一次性抽取 --config、--data-dir、--lang、--timeout、
      # --color/--no-color，其余 token 按顺序保留给子命令。--help/--version 只有位于命令前才由入口处理，
      # 位于命令后时留给子命令自己的帮助。
      def parse_globals!
        index = 0
        while index < argv.length
          token = argv[index]
          case token
          when "--config", "--data-dir", "--lang", "--timeout"
            value = argv[index + 1]
            if value.nil?
              @global_error = "#{token} requires a value"
            else
              assign_global(token, value)
            end
            index += 2
            next
          when /\A(--config|--data-dir|--lang|--timeout)=(.*)\z/
            assign_global(Regexp.last_match(1), Regexp.last_match(2))
          when "--color"
            @color = true
          when "--no-color"
            @color = false
          when "-h", "--help"
            if @command.nil?
              @handled = :help
            else
              @rest << token
            end
          when "-v", "--version"
            if @command.nil?
              @handled = :version
            else
              @rest << token
            end
          when "-i", "--interactive"
            if @command.nil?
              @command = "interactive"
            else
              @rest << token
            end
          else
            if @command.nil? && token.start_with?("-")
              @global_error = token
            elsif @command.nil?
              @command = token
            else
              @rest << token
            end
          end
          index += 1
        end
      end

      def assign_global(flag, value)
        case flag
        when "--config" then @config_path = value
        when "--data-dir" then @data_dir = value
        when "--lang" then @lang_value = value
        when "--timeout"
          parsed = Integer(value, 10)
          if parsed.positive?
            @timeout_value = parsed
          else
            @global_error = "--timeout must be a positive integer"
          end
        end
      rescue ArgumentError
        @global_error = "--timeout must be a positive integer"
      end

      # 语言优先级：显式 --lang（仅本次运行）> 配置文件中保存的选择 > 首次交互提示并保存 > 环境变量推断。
      def resolve_language
        if @lang_value
          normalized = Config.normalize_language(@lang_value)
          if normalized.nil?
            @invalid_lang = @lang_value
            return I18n.from_env(env)
          end
          return normalized
        end
        return @base_config.language if @base_config.language

        if @tty
          choice = LanguageSetup.prompt(@stdin, @stdout)
          begin
            @base_config.set_language!(choice)
          rescue ConfigError
            # 无法写入配置目录时仍让本次会话使用所选语言，不阻塞调查流程。
            nil
          end
          @stdout.puts("  #{I18n.t(choice, 'lang.saved', language: I18n.locale_name(choice), path: @base_config.path)}")
          return choice
        end
        I18n.from_env(env)
      end

      def run_command(klass, rest)
        command = klass.new(
          config: @config, stdout: stdout, stderr: stderr, stdin: stdin,
          options: { color: @color, lang: @lang, env: env, tty: @tty }
        )
        status = command.run(rest)
        status.is_a?(Integer) ? status : 0
      end

      def print_version_early
        stdout.puts("hongling #{HongLing::VERSION} (HongLing 红绫)")
        0
      end

      def print_version
        stdout.puts("hongling #{HongLing::VERSION} (HongLing 红绫)")
        0
      end

      def render_unknown_command(command)
        suggestions = DidYouMean::SpellChecker.new(dictionary: COMMAND_ORDER + ALIASES + ["version"]).correct(command)
        hint = if suggestions.any?
                 t("error.did_you_mean", suggestions: suggestions.join(", "))
               else
                 t("error.help_hint")
               end
        render_error("#{t('error.unknown_command', command: command)}. #{hint}")
      end

      def render_error(message)
        error_theme = UI::Theme.new(io: stderr, color: @color.nil? ? nil : @color)
        error_ui = UI::Renderer.new(theme: error_theme)
        error_ui.callout("hongling: #{message}", style: :error, indent: 0).each { |line| stderr.puts(line) }
      end

      def render_help
        out = [""]
        out << @ui.brand_header(title: "HONGLING", tagline: t("app.tagline"), badge: t("app.badge"), strip: t("app.strip"))
        out << ""
        out << "  #{@theme.paint(t('help.usage'), :bold_white)}"
        out << ""
        out << @ui.section(t("help.commands"))
        out << ""
        COMMAND_ORDER.each do |command|
          label = @theme.paint(@ui.pad_right(command, 12), :bold_red)
          out << "    #{label} #{t("help.command.#{command}")}"
        end
        out << ""
        out << @ui.section(t("help.global_options"))
        out << ""
        [
          ["--config FILE", "help.global.config"],
          ["--data-dir DIR", "help.global.data_dir"],
          ["--lang zh|en", "help.global.lang"],
          ["--timeout N", "help.global.timeout"],
          ["--color / --no-color", "help.global.color"],
          ["-i, --interactive", "help.global.interactive"],
          ["-v, --version", "help.global.version"],
          ["-h, --help", "help.global.help"]
        ].each do |flag, key|
          out << "    #{@theme.paint(@ui.pad_right(flag, 22), :yellow)} #{@theme.paint(t(key), :muted)}"
        end
        out << ""
        out << @ui.section(t("help.quick_start"))
        out << ""
        examples = [
          ["hongling init", "help.example.init"],
          ["hongling scan --username blue --domain example.com --categories all --cn-social --output json,md", "help.example.scan"],
          ["hongling scan --username blue --categories username --cn-social --sites GitHub", "help.example.quick"],
          ["hongling tui", "help.example.tui"]
        ]
        examples.each do |example, key|
          out << "    #{@theme.paint('$', :muted)} #{@theme.paint(example, :bold_white)}"
          out << "      #{@theme.paint('# ' + t(key), :muted)}"
        end
        out << ""
        out << @theme.paint("  #{t('help.language_note')}", :muted)
        out << ""
        out.concat(@ui.callout([t("help.callout")], style: :info))
        out << ""
        out.join("\n")
      end
    end
  end
end
