# frozen_string_literal: true

require "tty-cursor"
require "tty-reader"
require "tty-screen"

module HongLing
  module TUI
    # 全屏终端应用外壳：进入备用屏幕、保持原始模式、轮询键盘与模型事件、按需重绘整帧。
    # 渲染委托给 Renderer，交互逻辑全部在 Model 中，App 只负责终端生命周期。
    class App
      ALT_SCREEN_ON = "\e[?1049h\e[?25l\e[2J\e[H"
      ALT_SCREEN_OFF = "\e[0m\e[?25h\e[?1049l"

      def initialize(config:, workspace:, lang: "en", env: ENV, stdin: $stdin, stdout: $stdout)
        @config = config
        @workspace = workspace
        @lang = lang
        @env = env
        @stdin = stdin
        @stdout = stdout
        @model = Model.new(config: config, workspace: workspace, lang: lang, env: env, cols: screen_size[0], rows: screen_size[1])
        @reader = TTY::Reader.new(input: stdin, output: stdout, interrupt: :noop, env: env, track_history: false)
      end

      def run
        with_raw_mode do
          enter_screen
          loop do
            cols, rows = screen_size
            @model.resize(cols, rows) if cols != @model.cols || rows != @model.rows
            @model.tick
            if @model.dirty?
              frame = Renderer.new(@model, cols: cols, rows: rows, color: true).render
              @stdout.print("\e[H#{frame}\e[0J")
              @stdout.flush
              @model.mark_clean!
            end
            break if @model.quit

            key = begin
              @reader.read_keypress(echo: false, raw: true, nonblock: true)
            rescue IOError, Errno::EIO, TTY::Reader::InputInterrupt
              nil
            end
            if key
              @model.handle_key(key)
            else
              sleep 0.04
            end
          end
          0
        end
      rescue Interrupt, TTY::Reader::InputInterrupt
        0
      ensure
        leave_screen
      end

      private

      def screen_size
        cols = TTY::Screen.width.to_i
        rows = TTY::Screen.height.to_i
        cols = @env["COLUMNS"].to_i if cols <= 0
        rows = @env["LINES"].to_i if rows <= 0
        cols = 108 if cols <= 0
        rows = 32 if rows <= 0
        [[cols, 20].max, [rows, 10].max]
      rescue StandardError
        [108, 32]
      end

      def with_raw_mode
        if @stdin.respond_to?(:raw) && @stdin.tty?
          begin
            @stdin.raw { yield }
          rescue IOError, Errno::ENOTTY, NotImplementedError, LoadError
            yield
          end
        else
          yield
        end
      end

      def enter_screen
        @stdout.print(ALT_SCREEN_ON)
        @stdout.flush
      end

      def leave_screen
        @stdout.print(ALT_SCREEN_OFF)
        @stdout.flush
      rescue StandardError
        nil
      end
    end
  end
end
