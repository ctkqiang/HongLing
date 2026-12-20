#!/usr/bin/env bash
# 启用仓库内置 Git hooks：通过 core.hooksPath 指向 .githooks/，不覆盖其他仓库配置。
# 用法：bash tools/install_git_hooks.sh 或 make hooks
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[hooks] 当前目录不是 Git 仓库：$ROOT" >&2
  exit 1
fi

if [ ! -f "$ROOT/.githooks/pre-commit" ] || [ ! -f "$ROOT/.githooks/pre-push" ]; then
  echo "[hooks] 未找到 .githooks/pre-commit 或 .githooks/pre-push" >&2
  exit 1
fi

chmod +x "$ROOT/.githooks/pre-commit" "$ROOT/.githooks/pre-push"
git config core.hooksPath .githooks

echo "[hooks] 已启用仓库内置 Git hooks（core.hooksPath=.githooks）"
echo "        pre-commit：暂存区空白检查、暂存 Ruby 语法、暂存 YAML 解析"
echo "        pre-push：完整离线测试套件与全部已跟踪 Ruby 文件语法检查"
echo "        临时跳过：HONGLING_SKIP_HOOKS=1 git commit / git push"
