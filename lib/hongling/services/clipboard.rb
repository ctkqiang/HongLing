# frozen_string_literal: true

module HongLing
  module Services
    # 跨平台剪贴板写入：按 Termux、macOS、Windows、Linux Wayland/X11 的顺序探测可用命令。
    # 待复制内容通过标准输入传给子进程，不经过 shell，避免链接或查询串被解释执行。
    module Clipboard
      module_function

      def copy(text, env: ENV, platform: RUBY_PLATFORM)
        value = text.to_s
        return false if value.empty?

        candidates = commands(env, platform)
        candidates.each do |command|
          next unless executable?(command.first, env)

          begin
            IO.popen(command, "w") { |io| io.write(value) }
            return true if $?.success?
          rescue SystemCallError, IOError
            next
          end
        end
        false
      end

      def commands(env, platform)
        termux = env["TERMUX_VERSION"] || env["PREFIX"].to_s.include?("com.termux")
        if termux
          [%w[termux-clipboard-set]]
        elsif platform.to_s.match?(/darwin/)
          [%w[pbcopy]]
        elsif platform.to_s.match?(/mswin|mingw|cygwin/)
          [%w[clip]]
        else
          [%w[wl-copy], %w[xclip -selection clipboard], %w[xsel --clipboard --input]]
        end
      end

      def executable?(name, env = ENV)
        paths = env["PATH"].to_s.split(File::PATH_SEPARATOR)
        paths.any? do |dir|
          candidate = File.join(dir, name)
          File.file?(candidate) && File.executable?(candidate)
        end
      end
    end
  end
end
