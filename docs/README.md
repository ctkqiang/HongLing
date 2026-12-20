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
| `assets/` | 真实 TUI / CLI 截图、微信捐赠二维码与 favicon |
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

该命令会运行 `tools/tui_preview.rb` 与 `tools/cli_preview.rb`，再通过 `tools/carbon_render.py` 生成 Carbon 风格窗口截图。修改演示数据或 TUI/CLI 输出后重新执行即可。

## GitHub Pages 部署

仓库包含 `.github/workflows/pages.yml`：

- 推送到 `main` 且改动涉及 `docs/**` 或工作流文件时自动上传 `docs/` 目录并部署；
- 也支持在 Actions 页面手动触发 `workflow_dispatch`；
- 首次启用时在 GitHub 仓库 **Settings → Pages → Build and deployment** 将 **Source** 设为 **GitHub Actions**。

自定义域名 `www.ctkqiang.xin` 的子路径 `/HongLing/` 由 Pages 项目站点自动提供；若使用其他域名或仓库名，只需确保站点继续使用相对路径即可，无需修改页面内容。
