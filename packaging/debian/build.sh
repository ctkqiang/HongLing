#!/usr/bin/env bash
# 在 Debian / Ubuntu 上构建可被 `apt install ./hongling_<version>_all.deb` 安装的软件包。
#
# 说明：HongLing 是 Ruby 应用，脚本会在当前机器上把运行时 gem 安装到 /usr/lib/hongling/vendor/bundle，
# 因此原生扩展（sqlite3）与当前发行版的 Ruby ABI 匹配。需要在目标发行版（或同版本容器）中构建，
# 依赖：ruby >= 3.2、ruby-bundler、dpkg-deb、网络（下载 gem）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
VERSION="$(ruby -Ilib -e 'require "hongling/version"; print HongLing::VERSION')"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

APP="$STAGE/usr/lib/hongling"
mkdir -p "$APP" "$STAGE/usr/bin" "$STAGE/DEBIAN" "$ROOT/dist"
cp -R lib exe data configs "$APP/"
cp Gemfile hongling.gemspec README.md README_EN.md LICENSE.txt "$APP/"

echo "[*] 在暂存目录安装运行时 gem（不含 development/test 组）…"
(
  cd "$APP"
  BUNDLE_WITHOUT="development:test" bundle install --jobs 4 --retry 3
  rm -rf vendor/bundle/ruby/*/cache vendor/bundle/ruby/*/doc
)

cat > "$STAGE/usr/bin/hongling" <<'WRAPPER'
#!/bin/sh
# HongLing（红绫）Debian 启动器：使用打包时安装到 /usr/lib/hongling/vendor/bundle 的依赖。
export BUNDLE_GEMFILE=/usr/lib/hongling/Gemfile
export BUNDLE_PATH=/usr/lib/hongling/vendor/bundle
export BUNDLE_FROZEN=true
exec /usr/bin/ruby -rbundler/setup -I/usr/lib/hongling/lib /usr/lib/hongling/exe/hongling "$@"
WRAPPER
chmod 0755 "$STAGE/usr/bin/hongling"
chmod 0755 "$APP/exe/hongling"

SIZE="$(du -sk "$STAGE/usr" | cut -f1)"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: hongling
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: all
Depends: ruby (>= 3.2), ruby-bundler
Installed-Size: ${SIZE}
Maintainer: 哪吒网络安全的钟智强 <johnmelodymel@qq.com>
Homepage: https://github.com/ctkqiang/HongLing
Description: Passive OSINT investigation pipeline with bilingual CLI and TUI
 HongLing (红绫) is a strictly passive OSINT investigation pipeline:
 OSINT Framework catalog, Sherlock-compatible global username checks,
 dedicated Chinese social platform handlers, SQLite provenance and cache,
 entity-edge correlation, run diffing, reports and a bilingual TUI.
EOF
cp "$ROOT/LICENSE.txt" "$STAGE/usr/share/doc/hongling/copyright" 2>/dev/null || {
  mkdir -p "$STAGE/usr/share/doc/hongling"
  cp "$ROOT/LICENSE.txt" "$STAGE/usr/share/doc/hongling/copyright"
}

OUT="$ROOT/dist/hongling_${VERSION}_all.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
echo "[+] 已生成 $OUT"
