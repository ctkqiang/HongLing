# 红绫 HongLing 文档站

在线文档（纯静态 HTML / CSS / JavaScript，部署在 GitHub Pages）：

- 中文：<https://www.ctkqiang.xin/HongLing/>
- English: <https://www.ctkqiang.xin/HongLing/en/>

站点采用近黑与猩红主色的深色界面，包含滚动显现、数字递增、关键词滚动条、标签页切换、截图灯箱、命令一键复制与移动端导航等交互；不依赖任何前端构建工具或外部 CDN，所有样式、脚本、截图与字体回退均随仓库静态托管。

## 文件结构

| 路径 | 说明 |
| --- | --- |
| `index.html` | 中文首页（包含功能特性、TUI 画廊、CLI、流水线、安装方式与支持/微信捐赠二维码） |
| `en/index.html` | 英文首页，与中文页内容对应 |
| `site.css` | 共享样式（玻璃拟态卡片、Bento 网格、背景光斑、响应式布局与动画） |
| `site.js` | 共享交互（滚动进度、移动端导航、滚动显现、数字递增、标签页、复制、灯箱与导航高亮） |
| `assets/` | 真实 TUI / CLI / CLI 帮助截图、微信捐赠二维码与 favicon（`cli-help-zh.png` 为 `make run` 输出的真实 `hongling --help` 截图） |
| `.nojekyll` | 告诉 GitHub Pages 直接按静态文件发布，跳过 Jekyll 处理 |

## 本地预览

```bash
python3 -m http.server 8000 -d docs
# 浏览器打开 http://localhost:8000/
# 英文版：http://localhost:8000/en/
```

也可以直接双击 `docs/index.html` 在浏览器打开（全部使用相对路径）。

## 更新截图

页面中的 TUI 与 CLI 截图与 README 共用 `docs/assets/`，由真实渲染器生成：

```bash
make preview
```

该命令会运行 `tools/tui_preview.rb` 与 `tools/cli_preview.rb`，再通过 `tools/carbon_render.py` 生成 Carbon 风格窗口截图。修改演示数据或 TUI/CLI 输出后重新执行即可；`docs/assets/cli-help-zh.png` 保留为 `make run` 的真实帮助输出截图，不由 `make preview` 覆盖。

## GitHub Pages 部署

仓库包含 `.github/workflows/pages.yml`：

- 推送到 `main` 且改动涉及 `docs/**` 或工作流文件时自动上传 `docs/` 目录并部署；
- 也支持在 Actions 页面手动触发 `workflow_dispatch`；
- 首次启用时在 GitHub 仓库 **Settings → Pages → Build and deployment** 将 **Source** 设为 **GitHub Actions**。

GitLab 侧同样包含 `.gitlab-ci.yml` 的 `pages` 作业：默认分支流水线成功后把 `docs/` 复制为 `public/` 并发布到 GitLab Pages（项目 `ctkqiang/hongling` 对应 `https://ctkqiang.gitlab.io/hongling/`），无需在仓库中保存构建产物。若使用其他域名或仓库名，只需确保站点继续使用相对路径即可，无需修改页面内容。

## GitLab Observability

项目已在 GitLab Observability setup 页面启用观测时，`.gitlab-ci.yml` 中的 `GITLAB_OBSERVABILITY_EXPORT=traces,metrics,logs` 会让 GitLab 在每条流水线结束后自动导出 CI/CD 的 traces、metrics 与 logs，不需要新增 job，也不影响应用运行时零遥测的边界。

- 配置与 OTLP 端点：<https://gitlab.com/ctkqiang/hongling/-/observability/setup>
- 如果开启了 ingest token 强制校验：在 GitLab 项目 **Settings → CI/CD → Variables** 添加 Masked 变量 `GITLAB_OBSERVABILITY_TOKEN`（不要提交到仓库）。
- 这是 GitLab CI/CD 的流水线遥测；HongLing 的 CLI / TUI 本身不会发送任何遥测数据。

## Gitee Release 同步

Gitee 仓库 <https://gitee.com/ctkqiang/hongling> 的发行版与 GitHub/GitLab 共用同一份 `v*` 跨平台构建产物：

- GitHub Actions 的 `release` 作业完成后，`.github/workflows/release.yml` 的 `gitee` 作业会使用仓库 Secret `GITEE_TOKEN`（Gitee 私人令牌，至少 `projects` 权限）自动创建/更新 Gitee 发行版；未配置时该作业跳过并输出 notice。可用仓库变量 `GITEE_REPO` 覆盖默认仓库 `ctkqiang/hongling`。
- 回填已有版本（如 `v0.1.0`）：在 GitHub Actions 手动运行 **Gitee Release Sync** 工作流并填写标签。
- 受 Gitee 单附件 100MB 限制，五个平台二进制统一 gzip 压缩为 `hongling-<target>.gz`，并上传 `hongling.gem`、`hongling.deb` 与对应 `SHA256SUMS`；下载后先 `gzip -d <文件名>.gz` 再 `chmod +x`。
- 仓库同时提供 `.workflow/release.yml` Gitee Go 原生流水线：在 Gitee 开通 Gitee Go 并启用该流水线后，推送 `v*` 标签会通过 `release@gitee` 插件自动发版，无需 `GITEE_TOKEN`；与 GitHub Actions 镜像路径二选一即可。

完整配置、附件清单、本地 `--dry-run` 与排查说明见 [`packaging/gitee/README.md`](../packaging/gitee/README.md)。
