#!/usr/bin/env bash
# 为 Gitee Go 原生流水线准备 Gitee Release 附件：
#   1. 从同一标签的 GitHub Release 下载五个平台二进制、gem 与 .deb；
#   2. 五个平台二进制统一 gzip -9 -n 压缩（受 Gitee 单附件 100MB 限制）；
#   3. 输出与 GitHub Actions 镜像脚本一致的稳定附件名和 SHA256SUMS。
# 用法：bash packaging/gitee/prepare_assets.sh [OUT_DIR]（默认 dist/gitee）
# 标签触发时 GitHub Release 的二进制可能仍在其他平台构建中，脚本会轮询等待（默认最多 15 分钟）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_DIR="${1:-dist/gitee}"
GITHUB_REPO="${GITHUB_REPO:-ctkqiang/HongLing}"
GITHUB_RELEASE_BASE="${GITHUB_RELEASE_BASE:-https://github.com/${GITHUB_REPO}/releases/download}"
MAX_ATTACHMENT_BYTES=100000000
WAIT_ATTEMPTS="${GITEE_ASSET_WAIT_ATTEMPTS:-60}"
WAIT_SECONDS="${GITEE_ASSET_WAIT_SECONDS:-15}"

VERSION="$(sed -n 's/.*VERSION = "\([^"]*\)".*/\1/p' "$ROOT/lib/hongling/version.rb" | head -n 1)"
if [ -z "$VERSION" ]; then
  echo "[gitee-prepare] 无法从 lib/hongling/version.rb 读取版本号" >&2
  exit 1
fi
TAG="v${VERSION}"
BASE_URL="${GITHUB_RELEASE_BASE%/}/${TAG}"

mkdir -p "$OUT_DIR"
OUT_DIR_ABS="$(cd "$OUT_DIR" && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hongling-gitee.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

fetch() {
  local url="$1"
  local dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 20 --max-time 900 -o "$dest" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=2 --timeout=30 -O "$dest" "$url"
  else
    echo "[gitee-prepare] 需要 curl 或 wget 才能下载 GitHub Release 资产" >&2
    exit 1
  fi
}

download_all() {
  local target src_name
  local targets=(linux-x86_64 linux-arm64 macos-x86_64 macos-arm64 windows-x86_64.exe)
  rm -rf "${TMP_DIR:?}"/*
  rm -f "${OUT_DIR_ABS}"/hongling-*.gz "${OUT_DIR_ABS}/hongling.gem" "${OUT_DIR_ABS}/hongling.deb"
  for target in "${targets[@]}"; do
    src_name="hongling-${VERSION}-${target}"
    echo "[gitee-prepare] 下载 ${src_name}"
    fetch "${BASE_URL}/${src_name}" "${TMP_DIR}/${src_name}" || return 1
    gzip -9 -n -c "${TMP_DIR}/${src_name}" > "${OUT_DIR_ABS}/hongling-${target}.gz" || return 1
  done
  echo "[gitee-prepare] 下载 gem 与 deb"
  fetch "${BASE_URL}/hongling-${VERSION}.gem" "${OUT_DIR_ABS}/hongling.gem" || return 1
  fetch "${BASE_URL}/hongling_${VERSION}_all.deb" "${OUT_DIR_ABS}/hongling.deb" || return 1
}

downloaded=0
attempt=1
while [ "$attempt" -le "$WAIT_ATTEMPTS" ]; do
  if download_all; then
    downloaded=1
    break
  fi
  if [ "$attempt" -lt "$WAIT_ATTEMPTS" ]; then
    echo "[gitee-prepare] GitHub Release ${TAG} 资产尚未就绪或下载失败，${WAIT_SECONDS} 秒后重试（${attempt}/${WAIT_ATTEMPTS}）"
    sleep "$WAIT_SECONDS"
  fi
  attempt=$((attempt + 1))
done
if [ "$downloaded" -ne 1 ]; then
  echo "[gitee-prepare] 等待 GitHub Release ${TAG} 资产超时，请确认 GitHub Actions 已完成跨平台构建" >&2
  exit 1
fi

for file in "${OUT_DIR_ABS}"/hongling-*.gz "${OUT_DIR_ABS}/hongling.gem" "${OUT_DIR_ABS}/hongling.deb"; do
  size="$(wc -c < "$file" | tr -d ' ')"
  if [ "$size" -gt "$MAX_ATTACHMENT_BYTES" ]; then
    echo "[gitee-prepare] 附件 $(basename "$file") 大小 ${size} 字节超过 Gitee 单附件上限 ${MAX_ATTACHMENT_BYTES} 字节" >&2
    exit 1
  fi
done

(
  cd "$OUT_DIR_ABS"
  sha256sum \
    hongling-linux-x86_64.gz \
    hongling-linux-arm64.gz \
    hongling-macos-x86_64.gz \
    hongling-macos-arm64.gz \
    hongling-windows-x86_64.exe.gz \
    hongling.gem \
    hongling.deb > SHA256SUMS
)
echo "[gitee-prepare] 已准备 ${TAG} 的 Gitee 附件（${OUT_DIR_ABS}）："
ls -lh "$OUT_DIR_ABS"
cat "${OUT_DIR_ABS}/SHA256SUMS"
