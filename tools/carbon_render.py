#!/usr/bin/env python3
"""把 tools/tui_preview.rb 生成的 ANSI 帧渲染成 Carbon 风格的窗口截图。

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
            out.append(span(text, fg, bg, bold, dim))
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
        out.append(span(tail, fg, bg, bold, dim))
    return "".join(out)


def span(text, fg, bg, bold, dim):
    styles = []
    if fg:
        styles.append(f"color:{fg}")
    if bg:
        styles.append(f"background:{bg}")
    if bold:
        styles.append("font-weight:700")
    if dim:
        styles.append("opacity:.72")
    escaped = html.escape(text, quote=False)
    if not styles:
        return escaped
    return f'<span style="{";".join(styles)}">{escaped}</span>'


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
        frame = open(os.path.join(frames_dir, item["ansi"]), encoding="utf-8").read()
        doc = render_html(frame, item["title"])
        html_path = os.path.join(frames_dir, item["png"].replace(".png", ".html"))
        with open(html_path, "w", encoding="utf-8") as handle:
            handle.write(doc)
        png_path = os.path.join(out_dir, item["png"])
        subprocess.run(
            [
                chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                "--force-device-scale-factor=2", "--window-size=1224,760",
                "--default-background-color=0b0d13ff",
                f"--screenshot={png_path}", "file://" + os.path.abspath(html_path),
            ],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        print("rendered", os.path.relpath(png_path))


if __name__ == "__main__":
    main()
