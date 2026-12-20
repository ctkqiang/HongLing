#!/usr/bin/env bash
# 预编译二进制冒烟测试：验证版本号、帮助文本，以及离线电话号码扫描与 JSON 报告导出。
# 用法：bash packaging/binary/smoke.sh <path-to-hongling-binary>
set -euo pipefail

BIN="${1:-}"
if [ -z "$BIN" ] || [ ! -f "$BIN" ]; then
  echo "[smoke] 用法：bash packaging/binary/smoke.sh <binary>" >&2
  exit 2
fi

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

fail() {
  echo "[smoke] 失败：$*" >&2
  exit 1
}

# 运行二进制并捕获全部输出；非零退出时打印输出尾部，便于在 CI 日志里直接定位失败原因。
run_bin() {
  local desc="$1"; shift
  local out rc
  set +e
  out="$("$@" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "[smoke] 失败：${desc}（exit ${rc}）" >&2
    printf '%s\n' "$out" | tail -n 80 >&2
    exit "$rc"
  fi
  printf '%s' "$out"
}

contains() {
  case "$1" in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}

echo "[smoke] 检查版本与帮助：$BIN"
VERSION_OUT="$(run_bin "读取版本号" "$BIN" --lang en --version)"
contains "$VERSION_OUT" "hongling " || {
  echo "[smoke] 版本输出不符合预期：" >&2
  printf '%s\n' "$VERSION_OUT" >&2
  exit 1
}
HELP_OUT="$(run_bin "读取 scan 帮助" "$BIN" --lang en --no-color scan --help)"
contains "$HELP_OUT" "--phone" || {
  echo "[smoke] scan 帮助中缺少 --phone：" >&2
  printf '%s\n' "$HELP_OUT" >&2
  exit 1
}
contains "$HELP_OUT" "hongling scan" || {
  echo "[smoke] scan 帮助中缺少 hongling scan 用法：" >&2
  printf '%s\n' "$HELP_OUT" >&2
  exit 1
}

echo "[smoke] 运行离线 phone_metadata 扫描并导出 JSON"
SCAN_OUT="$(run_bin "执行离线 phone_metadata 扫描" "$BIN" --lang en --no-color scan --phone 13800138000 --categories phone_metadata --out-dir "$SMOKE_ROOT/out" --output json)"
contains "$SCAN_OUT" "FOUND (1)" || {
  echo "[smoke] 扫描输出未包含 FOUND (1)：" >&2
  printf '%s\n' "$SCAN_OUT" >&2
  exit 1
}
JSON_FILE="$(find "$WORK/out" -maxdepth 1 -type f -name 'hongling-*.json' -print -quit)"
if [ -z "$JSON_FILE" ] || [ ! -s "$JSON_FILE" ]; then
  echo "[smoke] 未生成 JSON 报告：$WORK/out" >&2
  ls -la "$WORK/out" >&2 || true
  exit 1
fi
grep -qF '"phone_info"' "$JSON_FILE" || fail "JSON 报告缺少 phone_info"
grep -qF '"carrier": "China Mobile"' "$JSON_FILE" || fail "JSON 报告缺少 China Mobile 运营商信息"
grep -qF '"+8613800138000"' "$JSON_FILE" || fail "JSON 报告缺少 +8613800138000"
echo "[smoke] 通过：$BIN"
