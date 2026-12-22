# Gitee Release 发布说明

Gitee 仓库：<https://gitee.com/ctkqiang/hongling>（发行版页面：<https://gitee.com/ctkqiang/hongling/releases>）

HongLing（红绫）提供两条把同一份 `v*` 跨平台构建产物发布到 Gitee 发行版的 CI/CD 路径，**任选其一**即可，不要同时启用以免重复上传：

| 路径 | 触发方式 | 前置配置 | 适用场景 |
| --- | --- | --- | --- |
| A. GitHub Actions 镜像（推荐） | GitHub 推送 `v*` 标签/auto-tag 自动执行；或用 **Sync Releases (GitLab & Gitee)** 回填 | 在 GitHub 仓库 Secrets 添加 `GITEE_TOKEN` | 无需开通 Gitee Go，完整复用五个平台的原生产物 |
| B. Gitee Go 原生流水线 | Gitee 推送 `v*` 标签自动执行 | 在 Gitee 仓库开通 Gitee Go 并启用 `.workflow/release.yml` | 不配置 GitHub secret，CICD 完全在 Gitee 侧完成 |

## Gitee 附件与 100MB 限制

Gitee 发行版限制**单个附件不超过 100MB**、单仓库附件总容量 1GB，而 Linux 自包含二进制原始大小约 151–161MiB。因此两条路径统一这样整理附件：

| Gitee 附件名 | 来源 | 说明 |
| --- | --- | --- |
| `hongling-linux-x86_64.gz` | `hongling-<version>-linux-x86_64` | gzip 压缩，约 79MiB |
| `hongling-linux-arm64.gz` | `hongling-<version>-linux-arm64` | gzip 压缩，约 72MiB |
| `hongling-macos-x86_64.gz` | `hongling-<version>-macos-x86_64` | gzip 压缩，约 54MiB |
| `hongling-macos-arm64.gz` | `hongling-<version>-macos-arm64` | gzip 压缩，约 51MiB |
| `hongling-windows-x86_64.exe.gz` | `hongling-<version>-windows-x86_64.exe` | gzip 压缩，约 41MiB |
| `hongling.gem` | `hongling-<version>.gem` | 原样上传 |
| `hongling.deb` | `hongling_<version>_all.deb` | 原样上传（x86_64 / arm64 之外的发行版请从 GitHub Release 获取） |
| `SHA256SUMS` | 由附件重新生成 | 对应以上 Gitee 附件的 SHA-256 校验和 |

下载后先解压再运行：

```bash
gzip -d hongling-linux-x86_64.gz
chmod +x hongling-linux-x86_64
./hongling-linux-x86_64 --help

# 校验（下载全部附件与 SHA256SUMS 后）
sha256sum -c SHA256SUMS
```

全部附件合计约 310MiB，低于 Gitee 单仓库 1GB 配额；发布多个版本后如需节省空间，需要在 Gitee 发行版页面手动删除旧附件或旧发行版。

## 路径 A：GitHub Actions 镜像（推荐）

1. 在 Gitee 生成私人令牌：<https://gitee.com/profile/personal_access_tokens>（勾选 `projects` 相关权限即可）。
2. 在 GitHub 仓库 **Settings → Secrets and variables → Actions** 新建 Secret：`GITEE_TOKEN`，值为刚生成的 Gitee 私人令牌。
3. 可选：新建仓库 Variable `GITEE_REPO` 覆盖默认的 `ctkqiang/hongling`。
4. 以后推送 `v*` 标签时，`.github/workflows/release.yml` 的 `gitee` 作业会在 GitHub Release 完成后自动下载资产、压缩、生成校验和并同步到 Gitee 发行版；未配置 `GITEE_TOKEN` 时该作业会跳过并输出 notice，不影响 GitHub/GitLab 发布。
5. 回填已有版本（例如 `v0.2.0`）：打开 **Actions → Sync Releases (GitLab & Gitee) → Run workflow**，输入标签 `v0.2.0` 运行（会同时同步 GitLab 与 Gitee）；旧的手动工作流 `Gitee Release Sync` 仍可单独回填 Gitee。手动/自动同步均需要 `GITEE_TOKEN`。

底层脚本为 `packaging/gitee/publish_release.rb`：

- 使用 `Authorization: Bearer $GITEE_TOKEN` 调用 Gitee OpenAPI v5，上传附件时同时以 multipart `access_token` 表单字段提交令牌（兼容 Gitee attach_files 接口要求），并为大文件上传设置重试；
- 创建或更新同标签发行版，按附件名+大小幂等上传；同名但大小变化时先删除旧附件再上传；
- gzip 使用纯 Ruby 实现并固定 `mtime=0`，相同输入产出完全一致的字节与 `SHA256SUMS`；
- 上传前检查单附件不超过 100,000,000 字节；
- token 只通过 stdin 传给 curl 配置，不会出现在命令行参数或日志中。

本地演练（不访问 Gitee API，也不需要 token）：

```bash
# 先准备一个与 GitHub Release 资产同名的目录，例如用 gh release download 下载到 dist/github-release
ruby packaging/gitee/publish_release.rb --tag v0.2.0 --source-dir dist/github-release --work-dir dist/gitee --dry-run

# 本地正式发布（需要 Gitee 私人令牌）
GITEE_TOKEN=... ruby packaging/gitee/publish_release.rb \
  --repo ctkqiang/hongling \
  --tag v0.2.0 \
  --source-dir dist/github-release \
  --work-dir dist/gitee \
  --github-repo ctkqiang/HongLing
```

`--api-base` 可用于指向本地替身服务做离线测试；回填旧标签时可加 `--skip-version-check` 跳过与当前检出 `lib/hongling/version.rb` 的版本校验；创建发行版时必须携带 Gitee API 要求的 `target_commitish`，默认 `main`，可用 `--target-commitish REF` 或环境变量 `GITEE_TARGET_COMMITISH` 覆盖（标签已存在时 Gitee 直接使用该标签）。

## 路径 B：Gitee Go 原生流水线

仓库根目录提供 `.workflow/release.yml` 与 `packaging/gitee/prepare_assets.sh`：

1. 在 Gitee 仓库进入 **流水线 / Gitee Go** 并开通 Gitee Go；
2. 启用 `.workflow/release.yml`（流水线名 `release`，Push Tag 触发，匹配前缀 `v`）；
3. 第一阶段 `build@gcc` 运行 `prepare_assets.sh .`：下载同标签 GitHub Release 的资产并压缩到工作目录，等待 GitHub 跨平台构建完成的轮询默认最多 15 分钟（`GITEE_ASSET_WAIT_ATTEMPTS` × `GITEE_ASSET_WAIT_SECONDS`，默认 60 × 15 秒）；
4. 第二阶段使用 Gitee Go 的 `release@gitee` 插件创建/覆盖（`allowUpdate: true`）同标签 Release 并上传全部附件，无需在仓库里保存 token。

该路径依赖 Gitee Go 的云端构建时长（免费额度以 Gitee 当前政策为准），且需要 Gitee 能访问 GitHub Release 下载地址；如果 Gitee Go 未开通或下载受限，请使用路径 A。
