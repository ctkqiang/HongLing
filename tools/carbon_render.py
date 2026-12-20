#!/usr/bin/env python3
"""把 tools/tui_preview.rb 与 tools/cli_preview.rb 生成的 ANSI 帧渲染成 Carbon 风格的窗口截图。

仅依赖 Python 标准库与系统里已安装的 Google Chrome；不访问网络。
"""
import html
import json
import os
import re
import shutil
import subprocess
import sys

SGR = re.compile(r"\x1b\[([0-9;]*)m")
CHROME_CANDIDATES = [
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    shutil.which("google-chrome") or "",
    shutil.which("chromium") or "",
]

WINDOW_CSS = """
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; background: #0b0d13; }
body {
  min-height: 100vh; display: flex; align-items: center; justify-content: center;
  padding: 44px 48px;
  background:
    radial-gradient(1200px 600px at 12% 8%, rgba(255,59,92,.20), transparent 58%),
    radial-gradient(1000px 620px at 92% 92%, rgba(86,212,221,.16), transparent 55%),
    linear-gradient(145deg, #10131c 0%, #0b0d13 46%, #151b2a 100%);
}
.window {
  width: max-content; border-radius: 14px; overflow: hidden;
  background: #0B0E14;
  box-shadow: 0 42px 110px rgba(0,0,0,.62), 0 10px 28px rgba(0,0,0,.45), 0 0 0 1px rgba(255,255,255,.07);
}
.titlebar {
  height: 40px; display: flex; align-items: center; position: relative;
  background: linear-gradient(180deg, #1a2132 0%, #121826 100%);
  border-bottom: 1px solid rgba(255,255,255,.06);
}
.dots { display: flex; gap: 9px; padding-left: 18px; }
.dot { width: 12px; height: 12px; border-radius: 50%; }
.red { background: #ff5f57; } .yellow { background: #febc2e; } .green { background: #28c840; }
.title {
  position: absolute; left: 0; right: 0; text-align: center; pointer-events: none;
  font: 500 13px/1 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", Arial, sans-serif;
  color: #8b95a7; letter-spacing: .2px;
}
pre {
  margin: 0; padding: 16px 18px 18px; background: #0B0E14; color: #E6EDF3; overflow: hidden;
  font-family: "SF Mono", "JetBrains Mono", "Menlo", "Cascadia Mono", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Noto Sans Mono CJK SC", monospace;
  font-size: 12.2px; line-height: 1.36; font-variant-ligatures: none;
  tab-size: 2; white-space: pre;
}
.cell { display: inline-block; vertical-align: top; white-space: pre; overflow: hidden; line-height: 1.36; }
"""


def ansi_to_html(line: str) -> str:
    out = []
    fg = None
    bg = None
    bold = False
    dim = False
    pos = 0
    for match in SGR.finditer(line):
        text = line[pos:match.start()]
        if text:
            out.append(cells(text, fg, bg, bold, dim))
        pos = match.end()
        codes = [int(part) if part else 0 for part in match.group(1).split(";")]
        i = 0
        while i < len(codes):
            code = codes[i]
            if code == 0:
                fg = bg = None
                bold = dim = False
            elif code == 1:
                bold = True
            elif code == 2:
                dim = True
            elif code == 22:
                bold = dim = False
            elif code == 38 and i + 4 < len(codes) and codes[i + 1] == 2:
                fg = "#%02x%02x%02x" % (codes[i + 2], codes[i + 3], codes[i + 4])
                i += 4
            elif code == 48 and i + 4 < len(codes) and codes[i + 1] == 2:
                bg = "#%02x%02x%02x" % (codes[i + 2], codes[i + 3], codes[i + 4])
                i += 4
            elif code == 39:
                fg = None
            elif code == 49:
                bg = None
            i += 1
    tail = line[pos:]
    if tail:
        out.append(cells(tail, fg, bg, bold, dim))
    return "".join(out)


def cell_width(char):
    """与 lib/hongling/ui/theme.rb 的 char_width 保持一致：CJK/全角/emoji 占 2 列，组合字符 0 列。"""
    code = ord(char)
    if (0x0300 <= code <= 0x036F) or (0x200B <= code <= 0x200F) or (0xFE00 <= code <= 0xFE0F) or code == 0xFEFF:
        return 0
    if (0x1100 <= code <= 0x115F) or (0x2E80 <= code <= 0xA4CF) or (0xAC00 <= code <= 0xD7A3) \
       or (0xF900 <= code <= 0xFAFF) or (0xFE30 <= code <= 0xFE4F) or (0xFF00 <= code <= 0xFF60) \
       or (0xFFE0 <= code <= 0xFFE6) or (0x1F300 <= code <= 0x1FAFF) or (0x20000 <= code <= 0x3FFFD):
        return 2
    return 1


def cells(text, fg, bg, bold, dim):
    # 逐字符输出 inline-block 的固定列宽单元格：中日韩字符占 2ch，其余字符占 1ch。
    # 这样不依赖字体回退是否严格等于 2 倍英文字宽，中英文混排的卡片边框与背景色块也能精确对齐。
    out = []
    for char in text:
        width = cell_width(char)
        if width == 0:
            continue
        styles = [f"width:{width}ch"]
        if fg:
            styles.append(f"color:{fg}")
        if bg:
            styles.append(f"background:{bg}")
        if bold:
            styles.append("font-weight:700")
        if dim:
            styles.append("opacity:.72")
        out.append(f'<span class="cell" style="{";".join(styles)}">{html.escape(char, quote=False)}</span>')
    return "".join(out)


def render_html(frame: str, title: str) -> str:
    lines = frame.split("\r\n")
    body = "\n".join(ansi_to_html(line) for line in lines)
    return (
        "<!doctype html><html><head><meta charset='utf-8'><title>"
        + html.escape(title)
        + "</title><style>"
        + WINDOW_CSS
        + "</style></head><body><div class='window'><div class='titlebar'><div class='dots'>"
        + "<span class='dot red'></span><span class='dot yellow'></span><span class='dot green'></span>"
        + "</div><div class='title'>"
        + html.escape(title)
        + "</div></div><pre>"
        + body
        + "</pre></div></body></html>"
    )


def main():
    if len(sys.argv) < 3:
        print("usage: carbon_render.py <frames_dir> <out_dir>", file=sys.stderr)
        sys.exit(2)
    frames_dir, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    chrome = next((path for path in CHROME_CANDIDATES if path and os.path.exists(path)), None)
    if chrome is None:
        print("Chrome/Chromium not found; skipping PNG rendering", file=sys.stderr)
        sys.exit(1)
    manifest = json.load(open(os.path.join(frames_dir, "manifest.json"), encoding="utf-8"))
    for item in manifest:
        # 必须用 newline="" 保留帧内的 \r\n；否则通用换行会把整帧折叠成一行，
        # 跨行的背景 span 会被浏览器错误地分段绘制，中文截图中出现条带。
        frame = open(os.path.join(frames_dir, item["ansi"]), encoding="utf-8", newline="").read()
        doc = render_html(frame, item["title"])
        html_path = os.path.join(frames_dir, item["png"].replace(".png", ".html"))
        with open(html_path, "w", encoding="utf-8") as handle:
            handle.write(doc)
        png_path = os.path.join(out_dir, item["png"])
        subprocess.run(
            [
                chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                "--force-device-scale-factor=2", "--window-size=" + item.get("window_size", "1224,760"),
                "--default-background-color=0b0d13ff",
                f"--screenshot={png_path}", "file://" + os.path.abspath(html_path),
            ],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        print("rendered", os.path.relpath(png_path))


if __name__ == "__main__":
    main()
