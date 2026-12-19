#!/data/data/com.termux/files/usr/bin/bash
# 在 Termux（Android）中安装 HunTian（混天绫）。
# 用法：在仓库根目录执行 bash packaging/termux/install.sh；或远程执行安装 RubyGems 上的版本。
set -euo pipefail

echo "[*] 更新 Termux 软件包索引并安装 Ruby 与 sqlite3 构建依赖…"
pkg update -y
pkg install -y ruby sqlite libffi clang make pkg-config

if [ -f "huntian.gemspec" ] && [ -d "lib/huntian" ]; then
  echo "[*] 从当前源码目录构建并安装 huntian gem…"
  gem build huntian.gemspec
  gem install --no-document ./huntian-*.gem
else
  echo "[*] 从 RubyGems 安装 huntian…"
  gem install --no-document huntian
fi

echo "[*] 完成。运行 \`huntian init\` 选择中文或 English，再运行 \`huntian tui\`。"
echo "[*] TUI 需要支持 ANSI 256 色/真彩色的终端（Termux 默认终端即可）。"
huntian --version
