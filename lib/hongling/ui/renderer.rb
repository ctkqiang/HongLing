# frozen_string_literal: true

module HongLing
  module UI
    # 面向人类读者的终端排版原语：品牌标题、圆角面板、键值行、表格、徽章、提示块和紧凑网格。
    # 所有宽度计算都走 Theme 的显示宽度，支持中英文混排且不破坏 ANSI 转义序列。
    class Renderer
      BANNER_FONT = {
        "H" => ["█  █", "█  █", "████", "█  █", "█  █"],
        "O" => ["████", "█  █", "█  █", "█  █", "████"],
        "N" => ["█  █", "██ █", "█ ██", "█  █", "█  █"],
        "G" => ["████", "█   ", "█ ██", "█  █", "████"],
        "L" => ["█   ", "█   ", "█   ", "█   ", "████"],
        "I" => ["████", " ██ ", " ██ ", " ██ ", "████"],
        " " => ["   ", "   ", "   ", "   ", "   "]
      }.freeze
      BANNER_INK = %i[bold_red blood blood accent bold_red].freeze

      attr_reader :theme

      def initialize(theme: Theme.new)
        @theme = theme
      end

      def t
        @theme
      end

      def brand_header(title: "HONGLING", tagline: nil, badge: "PASSIVE OSINT", strip: nil)
        g = ->(key) { t.glyph(key) }
        badge_text = t.paint(" #{g.call(:diamond)} #{title} ", :pill_brand)
        version = t.paint("v#{HongLing::VERSION}", :muted)
        ops = t.paint(" #{badge} ", :ops)
        lines = []
        banner_lines = banner(title)
        lines.concat(banner_lines) if banner_lines
        lines << "  #{badge_text}  #{version}  #{ops}".rstrip
        lines << "  #{t.paint(tagline, :muted)}" if tagline && !tagline.empty?
        if strip && !strip.empty?
          lines << "  #{strip.split(/\s+/).map { |token| t.paint(token, :bold_red) }.join(" ")}"
        end
        lines << "  #{t.paint(g.call(:h) * (t.width - 2), :muted)}"
        lines.join("\n")
      end

      # 块状字母横幅只在真实终端且宽度至少 60 列时绘制，管道与测试输出保持纯文本。
      def banner(word = "HONGLING")
        return nil unless t.tty? && t.width >= 60

        chars = word.to_s.upcase.each_char.to_a
        return nil if chars.empty?

        glyphs = chars.map { |char| BANNER_FONT[char] }
        return nil if glyphs.any?(&:nil?)

        Array.new(5) do |row|
          art = glyphs.map { |glyph| glyph[row] }.join(" ").rstrip
          "  #{t.paint(art, BANNER_INK[row])}"
        end
      end

      def section(title, indent: 2)
        pad = " " * indent
        bullet = t.paint(t.glyph(:bullet), :accent)
        label = t.paint(title, :bold_red)
        used = indent + 2 + t.visible_width(title) + 1
        remaining = [t.width - used, 6].max
        line = t.paint(t.glyph(:h) * remaining, :muted)
        "#{pad}#{bullet} #{label} #{line}"
      end

      # 绘制圆角面板；每行内容会按内部可见宽度截断或补齐，保证边框对齐。
      def panel(lines, title: nil, right_title: nil, border_style: :muted, width: nil, indent: 2)
        pad = " " * indent
        box_width = (width || (t.width - indent)).clamp(40, 120)
        inner_width = box_width - 4

        tl = t.paint(t.glyph(:tl), border_style)
        tr = t.paint(t.glyph(:tr), border_style)
        bl = t.paint(t.glyph(:bl), border_style)
        br = t.paint(t.glyph(:br), border_style)
        v = t.paint(t.glyph(:v), border_style)
        h = t.glyph(:h)

        top_inner = box_width - 2
        left_title = title ? "#{h} #{title} " : h
        right_part = right_title ? "#{h} #{right_title} #{h}" : h
        used = t.visible_width(left_title) + t.visible_width(right_part)
        fill = [top_inner - used, 1].max
        top = "#{tl}#{left_title}#{t.paint(h * fill, border_style)}#{right_part}#{tr}"
        bottom = "#{bl}#{t.paint(h * (box_width - 2), border_style)}#{br}"

        body = Array(lines).map do |line|
          if line == :divider
            "#{pad}#{t.paint(t.glyph(:ml), border_style)}#{t.paint(h * (box_width - 2), border_style)}#{t.paint(t.glyph(:mr), border_style)}"
          else
            content = fit_line(line.to_s, inner_width)
            "#{pad}#{v} #{content} #{v}"
          end
        end
        (["#{pad}#{top}"] + body + ["#{pad}#{bottom}"]).join("\n")
      end

      def fit_line(text, width)
        clipped = t.truncate_ansi(text.to_s, width)
        padding = width - t.visible_width(clipped)
        padding.positive? ? "#{clipped}#{" " * padding}" : clipped
      end

      def status_badge(status)
        style = t.status_style(status)
        label = " #{t.glyph(style[:icon])} #{status.to_s.upcase} "
        t.paint(label, style[:pill])
      end

      def pill(text, style = :pill_brand)
        t.paint(" #{text} ", style)
      end

      def kv(pairs, indent: 2, label_width: nil, separator: " : ")
        visible = pairs.reject { |_key, value| value.nil? || value.to_s.empty? }
        return [] if visible.empty?

        width = label_width || visible.map { |key, _value| t.visible_width(key.to_s) }.max
        pad = " " * indent
        visible.map do |key, value|
          label = pad_right(key.to_s, width)
          "#{pad}#{t.paint(label, :muted)}#{t.paint(separator, :muted)}#{value}"
        end
      end

      # 终端表格：列宽按显示宽度计算；调用方应提前用 truncate 控制长单元格。
      def table(headers, rows, align: [], indent: 2, gap: 2, max_width: nil)
        return [] if headers.empty?

        widths = headers.each_with_index.map do |header, index|
          cells = [header] + rows.map { |row| row[index].to_s }
          cells.map { |cell| t.visible_width(cell) }.max
        end
        pad = " " * indent
        spacer = " " * gap
        last = headers.length - 1

        header_cells = headers.each_with_index.map do |header, index|
          cell = index == last && (align[index] || :left) == :left ? header.to_s : align_cell(header.to_s, widths[index], align[index] || :left)
          t.paint(cell, :bold, :muted)
        end
        rule_width = [widths.sum + (gap * last), max_width || (t.width - indent)].min
        rule = t.paint(t.glyph(:h) * [rule_width, 4].max, :muted)

        body = rows.map do |row|
          cells = headers.each_index.map do |index|
            value = row[index].to_s
            if index == last && (align[index] || :left) == :left
              value
            else
              align_cell(value, widths[index], align[index] || :left)
            end
          end
          "#{pad}#{cells.join(spacer)}"
        end
        ["#{pad}#{header_cells.join(spacer)}", "#{pad}#{rule}", *body]
      end

      def callout(messages, title: nil, style: :warn, indent: 2)
        items = Array(messages).reject { |message| message.nil? || message.to_s.empty? }
        return [] if items.empty?

        color, icon = case style
                      when :error then [:red, t.glyph(:err)]
                      when :ok then [:green, t.glyph(:ok)]
                      when :info then [:cyan, t.glyph(:info)]
                      else [:yellow, t.glyph(:warn)]
                      end
        pad = " " * indent
        bar = t.paint(t.glyph(:v), color)
        lines = []
        lines << "#{pad}#{bar} #{t.paint("#{icon} #{title}", :bold, color)}" if title
        items.each { |message| lines << "#{pad}#{bar} #{message}" }
        lines
      end

      # 把名称列表按列宽排成多列网格，用于压缩展示大量 NOT_FOUND/SKIPPED 平台名。
      def compact_grid(items, columns: 4, indent: 2, gap: 2)
        values = Array(items).map(&:to_s)
        return [] if values.empty?

        columns = [[columns, values.length].min, 1].max
        col_width = (values.map { |value| t.visible_width(value) }.max || 0) + gap
        max_cols = [(t.width - indent + gap) / [col_width, 1].max, 1].max
        columns = [columns, max_cols].min
        pad = " " * indent
        spacer = " " * gap
        values.each_slice(columns).map do |slice|
          cells = slice.map { |value| pad_right(value, col_width) }
          "#{pad}#{cells.join(spacer).rstrip}"
        end
      end

      def pad_right(text, width)
        t.pad_right(text.to_s, width)
      end

      def pad_left(text, width)
        t.pad_left(text.to_s, width)
      end

      def truncate(text, width)
        t.truncate(text.to_s, width)
      end

      def format_duration(seconds)
        value = seconds.to_f
        return "#{value.round(1)}s" if value < 60

        minutes = (value / 60).floor
        remainder = (value % 60).round
        "#{minutes}m#{format('%02d', remainder)}s"
      end

      def format_bytes(bytes)
        value = bytes.to_f
        units = %w[B KB MB GB]
        unit = 0
        while value >= 1024 && unit < units.length - 1
          value /= 1024.0
          unit += 1
        end
        unit.zero? ? "#{value.to_i} B" : format("%.1f %s", value, units[unit])
      end

      private

      def align_cell(text, width, align)
        padding = width - t.visible_width(text)
        return text if padding <= 0

        align == :right ? (" " * padding) + text : text + (" " * padding)
      end
    end
  end
end
