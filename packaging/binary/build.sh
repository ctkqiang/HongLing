#!/usr/bin/env bash
# 使用 Tebako 把 HongLing 打包为单文件自包含二进制（内置 Ruby 运行时与全部运行时 gem）。
# 用法：bash packaging/binary/build.sh --target linux-x86_64 [--output-dir dist/binaries] [--ruby-version 3.3.14]
# 需要在目标操作系统/架构的机器上执行（Tebako press 为宿主平台打包）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TARGET=""
OUTPUT_DIR="$ROOT/dist/binaries"
RUBY_VERSION="${TEBAKO_RUBY:-3.3.14}"

usage() {
  cat <<'USAGE'
用法：bash packaging/binary/build.sh --target <linux-x86_64|linux-arm64|macos-x86_64|macos-arm64|windows-x86_64> [选项]
  --target NAME          目标平台标签，决定输出文件名，例如 hongling-0.1.0-linux-x86_64
  --output-dir DIR       输出目录（默认：仓库 dist/binaries）
  --ruby-version VERSION Tebako 内置 Ruby 版本（默认：$TEBAKO_RUBY 或 3.3.14）
  -h, --help             显示帮助
需要预先安装 tebako CLI（brew install tamatebako/tap/tebako 或 https://tebako.org/install.sh）。
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --target)
      [ "$#" -ge 2 ] || { echo "[binary] --target 缺少参数" >&2; exit 2; }
      TARGET="$2"; shift 2 ;;
    --output-dir)
      [ "$#" -ge 2 ] || { echo "[binary] --output-dir 缺少参数" >&2; exit 2; }
      OUTPUT_DIR="$2"; shift 2 ;;
    --ruby-version)
      [ "$#" -ge 2 ] || { echo "[binary] --ruby-version 缺少参数" >&2; exit 2; }
      RUBY_VERSION="$2"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[binary] 未知参数：$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -z "$TARGET" ]; then
  echo "[binary] 必须通过 --target 指定目标平台标签" >&2
  usage >&2
  exit 2
fi

if ! command -v tebako >/dev/null 2>&1; then
  echo "[binary] 找不到 tebako CLI；请先安装：https://tebako.org/docs/ 或 brew install tamatebako/tap/tebako" >&2
  exit 1
fi

VERSION="${HONGLING_VERSION:-$(sed -n 's/.*VERSION = "\([^"]*\)".*/\1/p' "$ROOT/lib/hongling/version.rb" | head -n 1)}"
if [ -z "$VERSION" ]; then
  echo "[binary] 无法从 lib/hongling/version.rb 读取版本号" >&2
  exit 1
fi

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR_ABS="$(cd "$OUTPUT_DIR" && pwd)"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/hongling-binary.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

# 只把运行时必需的文件放进镜像，避免把 .git、测试、文档站截图等一起塞进二进制。
cp -R "$ROOT/lib" "$ROOT/data" "$ROOT/configs" "$STAGE/"
cp "$ROOT/packaging/binary/Gemfile" "$STAGE/Gemfile"
cp "$ROOT/packaging/binary/entry.rb" "$STAGE/entry.rb"
for doc in README.md README_EN.md LICENSE.txt CHANGELOG.md; do
  [ -f "$ROOT/$doc" ] && cp "$ROOT/$doc" "$STAGE/$doc"
done

BASE_OUT="$OUTPUT_DIR_ABS/hongling-${VERSION}-${TARGET}"
EXT=""
case "$TARGET" in
  windows-*) EXT=".exe" ;;
esac
FINAL_OUT="${BASE_OUT}${EXT}"

echo "[binary] 打包 HongLing ${VERSION}（target=${TARGET}, Ruby=${RUBY_VERSION}, Tebako=$(tebako --version 2>/dev/null | head -n 1)）"
cd "$STAGE"
# -m self-contained 生成内置运行时的单文件可执行程序；--quiet-notices 避免运行时向 stdout/stderr 打印无关注释，
# 保证二进制在管道/JSON 输出时保持干净。
tebako press \
  -r "$STAGE" \
  -e entry.rb \
  -o "$BASE_OUT" \
  -R "$RUBY_VERSION" \
  -m self-contained \
  --quiet-notices \
  -l warn

if [ -s "${BASE_OUT}.exe" ]; then
  ACTUAL_OUT="${BASE_OUT}.exe"
elif [ -s "$BASE_OUT" ]; then
  ACTUAL_OUT="$BASE_OUT"
else
  echo "[binary] Tebako 未生成预期文件：$FINAL_OUT" >&2
  exit 1
fi
if [ "$ACTUAL_OUT" != "$FINAL_OUT" ]; then
  mv "$ACTUAL_OUT" "$FINAL_OUT"
fi
test -s "$FINAL_OUT"
chmod +x "$FINAL_OUT" 2>/dev/null || true
echo "[binary] 已生成：${FINAL_OUT}（$(du -h "${FINAL_OUT}" | awk '{print $1}')）"
