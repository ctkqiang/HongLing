# GitLab Release 同步说明

GitLab 仓库：<https://gitlab.com/ctkqiang/hongling>（发行版页面：<https://gitlab.com/ctkqiang/hongling/-/releases>）

## 自动同步流程

1. `main` 分支 CI 全部通过后，`.github/workflows/ci.yml` 的 `auto-tag` 作业读取 `lib/hongling/version.rb` 并自动创建 `vX.Y.Z` 标签、触发 `.github/workflows/release.yml`。
2. `release.yml` 在五个平台构建自包含二进制、gem 与 `.deb`，发布 GitHub Release，然后依次镜像到 Gitee 与 GitLab。
3. GitLab 同步作业调用 `packaging/gitlab/sync_release.sh`：
   - 若 GitLab 已有同标签 Release，直接跳过；
   - 若 GitLab 缺少标签，使用 `GITLAB_TOKEN` 推送标签，自动触发 `.gitlab-ci.yml` 的 `v*` tag pipeline；
   - 若标签存在但 Release 缺失，通过 GitLab API 重新触发 tag pipeline；
   - 等待 GitLab 的 `release:gitlab` 作业下载 GitHub Release 同标签资产、上传 Generic Package Registry 并创建 GitLab Release。
4. GitLab CI 的 `release:gitlab` 会校验标签与 `lib/hongling/version.rb` 一致，并等待 GitHub Release 资产就绪（最多 15 分钟）；因此不需要在 GitLab 手动点击发布。

## 前置配置（GitHub 仓库 Secrets）

在 GitHub 仓库 **Settings → Secrets and variables → Actions** 配置：

| 名称 | 说明 |
| --- | --- |
| `GITLAB_TOKEN` | GitLab 个人访问令牌，至少具备 `api` 与 `write_repository` 权限；用于创建/推送标签、触发 pipeline 与轮询 Release |
| `GITEE_TOKEN` | Gitee 个人访问令牌（`projects` 权限），用于同步 Gitee 发行版 |
| `RUBYGEMS_API_KEY` | 可选；配置后自动 `gem push` |

可选仓库变量：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `GITLAB_REPO` | `ctkqiang/hongling` | GitLab 项目路径（`owner/repo`） |
| `GITEE_REPO` | `ctkqiang/hongling` | Gitee 项目路径（`owner/repo`） |

未配置 `GITLAB_TOKEN` 时，发布流程输出 notice 并跳过 GitLab 同步；GitHub 与 Gitee 发布不受影响。

## 回填已有版本

打开 **Actions → Sync Releases (GitLab & Gitee) → Run workflow**，输入标签（例如 `v0.2.0`）即可同时补齐 GitLab Release 与 Gitee Release 资产；标签留空时默认使用 `lib/hongling/version.rb` 对应的 `vX.Y.Z`。旧的 **Gitee Release Sync** 工作流仍可用于仅同步 Gitee。

本地验证脚本语法：

```bash
bash -n packaging/gitlab/sync_release.sh
```

如果已有标签但 Release 缺失，也可以手动重新运行对应 tag pipeline：GitLab 项目 → **CI/CD → Pipelines → Run pipeline**，选择 `v0.2.0` 标签；正常情况由 `Sync Releases` 工作流自动完成。
