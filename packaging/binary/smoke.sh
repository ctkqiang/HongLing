#!/usr/bin/env bash
# 预编译二进制冒烟测试：验证版本号、帮助文本，以及离线电话号码扫描与 JSON 报告导出。
# 用法：bash packaging/binary/smoke.sh <path-to-hongling-binary>
set -euo pipefail

BIN="${1:-}"
if [ -z "$BIN" ] || [ ! -f "$BIN" ]; then
  echo "[smoke] 用法：bash packaging/binary/smoke.sh <binary>" >&2
  exit 2
fi
BIN_ABS="$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN")"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/hongling-smoke.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# Windows Git Bash 下传给原生 .exe 的配置/数据路径必须是 Windows 路径；POSIX 平台直接用临时目录。
SMOKE_ROOT="$WORK"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    if command -v cygpath >/dev/null 2>&1; then
      SMOKE_ROOT="$(cygpath -w "$WORK")"
    fi
    ;;
esac
export HONGLING_CONFIG="$SMOKE_ROOT/config.yaml"
export HONGLING_DATA_DIR="$SMOKE_ROOT/data"
mkdir -p "$WORK/out"

echo "[smoke] 检查版本与帮助：$BIN"
VERSION_OUT="$("$BIN" --lang en --version 2>&1)"
echo "$VERSION_OUT" | grep -q "hongling "
HELP_OUT="$("$BIN" --lang en --no-color scan --help 2>&1)"
echo "$HELP_OUT" | grep -q -- "--phone"
echo "$HELP_OUT" | grep -q -- "hongling scan"

echo "[smoke] 运行离线 phone_metadata 扫描并导出 JSON"
SCAN_OUT="$("$BIN" --lang en --no-color scan --phone 13800138000 --categories phone_metadata --out-dir "$SMOKE_ROOT/out" --output json 2>&1)"
echo "$SCAN_OUT" | grep -q "FOUND (1)"
JSON_FILE="$(find "$SMOKE_ROOT/out" -maxdepth 1 -type f -name 'hongling-*.json' | head -n 1)"
if [ -z "$JSON_FILE" ] || [ ! -s "$JSON_FILE" ]; then
  echo "[smoke] 未生成 JSON 报告：$SMOKE_ROOT/out" >&2
  exit 1
fi
grep -q '"phone_info"' "$JSON_FILE"
grep -q '"carrier": "China Mobile"' "$JSON_FILE"
grep -q '"+8613800138000"' "$JSON_FILE"
echo "[smoke] 通过：$BIN"
