# frozen_string_literal: true

module HongLing
  module UI
    # 终端能力检测、ANSI 调色板与显示宽度计算。
    #
    # 与只按字符数排版不同，这里按东亚宽字符（中文、全角符号、emoji）的真实列宽计算，
    # 确保中英文混排的面板、表格和徽章在任何语言下都能对齐。
    class Theme
      RESET = "\e[0m"
      ANSI_RE = /\e\[[0-9;]*m/

      STYLES = {
        bold: "\e[1m", dim: "\e[2m", italic: "\e[3m", underline: "\e[4m",
        red: "\e[91m", green: "\e[92m", yellow: "\e[93m", blue: "\e[94m",
        magenta: "\e[95m", cyan: "\e[96m", white: "\e[97m", muted: "\e[90m",
        brand: "\e[1;91m", accent: "\e[91m", gold: "\e[93m", blood: "\e[31m",
        ops: "\e[1;97;41m", bold_red: "\e[1;91m", bold_green: "\e[1;92m",
        bold_yellow: "\e[1;93m", bold_cyan: "\e[1;96m", bold_magenta: "\e[1;95m",
        bold_white: "\e[1;97m", bold_gold: "\e[1;93m",
        pill_found: "\e[1;30;42m", pill_gated: "\e[1;30;43m", pill_not_found: "\e[1;97;100m",
        pill_error: "\e[1;97;41m", pill_skipped: "\e[1;30;47m", pill_new: "\e[1;30;46m",
        pill_brand: "\e[1;97;41m"
      }.freeze

      UNICODE_GLYPHS = {
        tl: "╭", tr: "╮", bl: "╰", br: "╯", h: "─", v: "│", ml: "├", mr: "┤",
        ok: "✔", err: "✖", warn: "▲", info: "●", empty: "○", bullet: "▸",
        bar_full: "█", bar_empty: "░", flag: "⚑", chevron: "❯", diamond: "◆", plus: "＋"
      }.freeze

      ASCII_GLYPHS = {
        tl: "+", tr: "+", bl: "+", br: "+", h: "-", v: "|", ml: "+", mr: "+",
        ok: "+", err: "x", warn: "!", info: "*", empty: "o", bullet: ">",
        bar_full: "#", bar_empty: "-", flag: "|", chevron: ">", diamond: "*", plus: "+"
      }.freeze

      STATUS_STYLES = {
        "FOUND" => { pill: :pill_found, text: :bold_green, icon: :ok },
        "GATED_MANUAL" => { pill: :pill_gated, text: :bold_yellow, icon: :warn },
        "NOT_FOUND" => { pill: :pill_not_found, text: :muted, icon: :empty },
        "ERROR" => { pill: :pill_error, text: :bold_red, icon: :err },
        "SKIPPED" => { pill: :pill_skipped, text: :muted, icon: :empty }
      }.freeze

      attr_reader :io

      # 颜色启用顺序：显式 force、NO_COLOR、CLICOLOR、FORCE_COLOR、CLICOLOR_FORCE、TTY 检测。
      def self.color_enabled?(io: $stdout, force: nil)
        return force unless force.nil?
        return false if ENV["NO_COLOR"] && !ENV["NO_COLOR"].empty?
        return false if ENV["TERM"].to_s == "dumb"
        return false if ENV["CLICOLOR"] == "0"
        return true if ENV["FORCE_COLOR"] && !ENV["FORCE_COLOR"].empty? && ENV["FORCE_COLOR"] != "0"
        return true if ENV["CLICOLOR_FORCE"] && !ENV["CLICOLOR_FORCE"].empty? && ENV["CLICOLOR_FORCE"] != "0"

        io.respond_to?(:tty?) && io.tty?
      end

      # 终端或输出编码不是 UTF-8 时退回 ASCII 字形，避免方框乱码。
      def self.unicode_enabled?(io: $stdout)
        enc = io.respond_to?(:external_encoding) && io.external_encoding
        return true if enc == Encoding::UTF_8

        lang = ENV["LC_ALL"] || ENV["LC_CTYPE"] || ENV["LANG"] || ""
        return true if lang.match?(/utf-?8/i)

        Encoding.default_external == Encoding::UTF_8
      end

      # 单个字符在等宽终端中占用的列数：组合字符为 0，CJK/全角/emoji 为 2，其余为 1。
      def self.char_width(char)
        code = char.ord
        return 0 if (0x0300..0x036F).cover?(code) || (0x200B..0x200F).cover?(code) || (0xFE00..0xFE0F).cover?(code) || code == 0xFEFF
        return 2 if (0x1100..0x115F).cover?(code) || (0x2E80..0xA4CF).cover?(code) || (0xAC00..0xD7A3).cover?(code) ||
                    (0xF900..0xFAFF).cover?(code) || (0xFE30..0xFE4F).cover?(code) || (0xFF00..0xFF60).cover?(code) ||
                    (0xFFE0..0xFFE6).cover?(code) || (0x1F300..0x1FAFF).cover?(code) || (0x20000..0x3FFFD).cover?(code)

        1
      end

      def self.display_width(text)
        strip_ansi(text.to_s).each_char.sum { |char| char_width(char) }
      end

      def self.strip_ansi(text)
        text.to_s.gsub(ANSI_RE, "")
      end

      def initialize(io: $stdout, color: nil, unicode: nil)
        @io = io
        @color = self.class.color_enabled?(io: io, force: color)
        @unicode = unicode.nil? ? self.class.unicode_enabled?(io: io) : unicode
      end

      def color?
        @color
      end

      def unicode?
        @unicode
      end

      def tty?
        @io.respond_to?(:tty?) && @io.tty?
      end

      def glyph(name)
        (@unicode ? UNICODE_GLYPHS : ASCII_GLYPHS).fetch(name, "?")
      end

      def paint(text, *styles)
        value = text.to_s
        return value unless @color

        codes = styles.flatten.compact.map { |style| STYLES[style.to_sym] }.compact.join
        return value if codes.empty?

        "#{codes}#{value}#{RESET}"
      end

      def strip_ansi(text)
        self.class.strip_ansi(text)
      end

      def visible_width(text)
        self.class.display_width(text)
      end

      def truncate(text, max_width, ellipsis: "…")
        value = text.to_s
        return value if max_width <= 0
        return value if visible_width(value) <= max_width

        ellipsis_width = visible_width(ellipsis)
        budget = [max_width - ellipsis_width, 0].max
        result = +""
        used = 0
        value.each_char do |char|
          width = self.class.char_width(char)
          break if used + width > budget

          result << char
          used += width
        end
        "#{result}#{ellipsis}"
      end

      # 截断可能包含 ANSI 转义序列的字符串，保留样式并在末尾补 RESET，避免颜色泄漏到后续列。
      def truncate_ansi(text, max_width, ellipsis: "…")
        value = text.to_s
        return value if visible_width(value) <= max_width
        return "" if max_width <= 0
        return truncate(value, max_width, ellipsis: ellipsis) unless @color && value.include?("\e[")

        budget = [max_width - visible_width(ellipsis), 0].max
        result = +""
        used = 0
        truncated = false
        value.scan(/#{ANSI_RE}|./m).each do |token|
          if token.match?(/\A#{ANSI_RE}\z/)
            result << token
            next
          end
          next if truncated

          width = self.class.char_width(token)
          if used + width > budget
            truncated = true
            next
          end
          result << token
          used += width
        end
        "#{result}#{ellipsis}#{RESET}"
      end

      def pad_right(text, width)
        value = text.to_s
        padding = width - visible_width(value)
        padding.positive? ? "#{value}#{" " * padding}" : value
      end

      def pad_left(text, width)
        value = text.to_s
        padding = width - visible_width(value)
        padding.positive? ? "#{" " * padding}#{value}" : value
      end

      def status_style(status)
        STATUS_STYLES.fetch(status.to_s.upcase, STATUS_STYLES["NOT_FOUND"])
      end

      # 用于 TUI 的 24 位真彩色辅助：始终只包装前景色，背景由调用方按整行处理。
      def hex(text, hex_color, bold: false)
        return text.to_s unless @color

        r, g, b = hex_color.delete_prefix("#").scan(/../).map { |part| part.to_i(16) }
        "#{"\e[1m" if bold}\e[38;2;#{r};#{g};#{b}m#{text}#{RESET}"
      end

      def width(min: 68, max: 96, default: 78)
        cols = detected_columns
        return default unless cols && cols.positive?

        cols.clamp(min, max)
      end

      def detected_columns
        if @io.respond_to?(:winsize) && tty?
          _, cols = @io.winsize
          return cols if cols && cols.positive?
        end
        env_cols = ENV["COLUMNS"].to_i
        env_cols.positive? ? env_cols : nil
      rescue StandardError
        nil
      end
    end
  end
end
