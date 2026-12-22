#!/usr/bin/env bash
# 将 GitHub Release 对应标签同步到 GitLab 并等待 GitLab Release 发布：
# 1. 若 GitLab 已存在同标签 Release，直接成功返回；
# 2. 若 GitLab 缺少标签，则用 GITLAB_TOKEN 推送当前检出标签（触发 .gitlab-ci.yml 的 v* tag pipeline）；
# 3. 若标签已存在但 Release 缺失，则通过 API 重新触发 tag pipeline；
# 4. 轮询 GitLab Releases API，确认同标签 Release 已由 release:gitlab 作业创建。
#
# 环境变量：
#   GITLAB_TOKEN   必填，GitLab 个人访问令牌（api + write_repository 权限）
#   GITLAB_REPO    可选，默认 ctkqiang/hongling
#   RELEASE_TAG    必填，例如 v0.2.0（当前检出目录需位于该标签对应提交）
#   GITLAB_HOST    可选，默认 https://gitlab.com
#   GITLAB_WAIT_ATTEMPTS / GITLAB_WAIT_SECONDS  等待重试参数（默认 90 × 20 秒）
set -euo pipefail

REPO="${GITLAB_REPO:-ctkqiang/hongling}"
TAG="${RELEASE_TAG:?RELEASE_TAG is required}"
TOKEN="${GITLAB_TOKEN:?GITLAB_TOKEN is required}"
HOST="${GITLAB_HOST:-https://gitlab.com}"
HOST="${HOST%/}"
ENCODED_REPO="$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$REPO")"
API="${HOST}/api/v4/projects/${ENCODED_REPO}"

release_exists() {
  curl -fsSL --connect-timeout 20 --max-time 60 \
    --header "PRIVATE-TOKEN: ${TOKEN}" \
    "${API}/releases/${TAG}" >/dev/null 2>&1
}

tag_exists() {
  curl -fsSL --connect-timeout 20 --max-time 60 \
    --header "PRIVATE-TOKEN: ${TOKEN}" \
    "${API}/repository/tags/${TAG}" >/dev/null 2>&1
}

if release_exists; then
  echo "[gitlab] Release ${TAG} already exists on ${REPO}; nothing to do."
  exit 0
fi

if tag_exists; then
  echo "[gitlab] Tag ${TAG} exists but Release is missing; triggering tag pipeline via API."
  payload="$(python3 -c 'import json,sys; print(json.dumps({"ref": sys.argv[1]}))' "$TAG")"
  status="$(curl -sS --connect-timeout 20 --max-time 60 -o /tmp/gitlab-pipeline.json -w '%{http_code}' \
    --request POST \
    --header "PRIVATE-TOKEN: ${TOKEN}" \
    --header "Content-Type: application/json" \
    --data "${payload}" \
    "${API}/pipeline")"
  echo "[gitlab] pipeline trigger HTTP ${status}: $(head -c 400 /tmp/gitlab-pipeline.json || true)"
  if [ "${status}" -lt 200 ] || [ "${status}" -ge 300 ]; then
    echo "[gitlab] Failed to trigger pipeline for ${TAG}." >&2
    exit 1
  fi
else
  echo "[gitlab] Pushing tag ${TAG} to https://gitlab.com/${REPO}.git"
  refspec="refs/tags/${TAG}"
  if ! git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
    refspec="HEAD:refs/tags/${TAG}"
  fi
  git -c credential.helper='!f() { echo username=oauth2; echo "password=${GITLAB_TOKEN}"; }; f' \
    push "https://gitlab.com/${REPO}.git" "${refspec}"
fi

ATTEMPTS="${GITLAB_WAIT_ATTEMPTS:-90}"
DELAY="${GITLAB_WAIT_SECONDS:-20}"
for attempt in $(seq 1 "${ATTEMPTS}"); do
  if release_exists; then
    echo "[gitlab] Release ${TAG} is published on ${REPO}."
    exit 0
  fi
  echo "[gitlab] Waiting for GitLab Release ${TAG} (${attempt}/${ATTEMPTS})…"
  sleep "${DELAY}"
done

echo "::error::GitLab Release ${TAG} was not published within $((ATTEMPTS * DELAY)) seconds." >&2
exit 1
