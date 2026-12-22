# 更新日志

本项目遵循语义化版本；所有说明以中文为主，英文版见 `README_EN.md`。

## [Unreleased]

### 新增

- 新增 6 个中国平台处理器（中国平台处理器总数 10 → 16，平台清单 492 → 498 条）：`v2ex`（公开会员 API）、`cnblogs`（博客园公开主页）、`douban`（豆瓣公开个人主页）、`ximalaya`（喜马拉雅主播数字 UID 公开 API，昵称走人工搜索）、`kuaishou`（快手不透明 ID 主页探测 + 登录壳门禁，昵称人工搜索）与 `toutiao`（今日头条 token/UID 主页探测 + 前端渲染壳门禁，昵称人工搜索）。全部 URL 模板、标记与 dork 声明在 `data/platforms.yaml`，新增 `test/cn_social_more_test.rb` 覆盖归一化、FOUND / NOT_FOUND / GATED_MANUAL / ERROR 与零探测昵称路径；TUI、CLI、MCP、文档与截图同步更新。同步修正 `data/README.md` 中 OSINT Framework 工具数为 1,167。
- 跨平台发布同步（GitHub + GitLab + Gitee）：`.github/workflows/release.yml` 新增 `gitlab` 作业，配置 `GITLAB_TOKEN` 后自动推送同标签并按需触发 GitLab tag pipeline，等待 `release:gitlab` 创建同标签 GitLab Release；新增 `.github/workflows/sync-releases.yml` 支持 `main` 变更自动检查与手动回填 GitLab/Gitee；修复 Gitee 附件上传未携带 `access_token` 表单字段导致上传挂起/0 附件的问题并增加重试与 60 分钟超时；新增 `packaging/gitlab/` 说明与同步脚本。
- 员工/团队线索自动后续调查（`person_followup`）：首轮公司调查发现 `employee_lead` 后自动进入后续阶段，按姓名精确匹配 GitHub 公开用户档案、按“姓名 + 公司”检索 Google News RSS 公开报道，输出 `person_profile` / `person_media_mention` 并连入图谱（`public_person_profile` / `possible_same_person`）；名额由 `scan.max_employee_followups` 控制（默认 5，0 关闭）。TUI 员工线索详情新增“进一步调查”区块，列出自动发现的公开档案/报道和 Google/Bing/百度/搜狗/LinkedIn/GitHub/Google News 继续搜索入口；同时过滤团队页中的奖项/商业机构标题避免误报人名。新增 `test/person_followup_test.rb` 与 TUI 详情测试，实时验证 GrandPine Capital 员工线索自动发现 GitHub 档案。
- 扩展国际与中国平台覆盖：新增 3 个中国平台处理器 `baijiahao`（百家号）、`segmentfault`（SegmentFault 思否）与 `oschina`（开源中国），中国平台处理器 16 → 19；新增 1 个全球平台规则 `sourcehut`（`https://sr.ht/~{}/`），全球规则 482 → 483；平台清单共 502 条（483 全球 + 19 中国）。新增平台继续全部免 API Key、无登录绕过，同时提供百度/必应/搜狗/Google dork 以便中国境内与国际环境人工核验；`test/cn_social_more_test.rb` 扩展至 23 个用例，文档、MCP 描述与截图同步更新。

### 变更

- 单元测试详细输出：`make test` 与 `bundle exec rake test` 默认启用 Minitest `-v`，逐条显示全部 303 个用例名、耗时与 5,597 个断言结果；`make test-file` 默认同样详细输出并支持 `TEST_ARGS` 追加参数，`QUIET=1 make test` 可切回紧凑点号输出。清理 `company_relations` 中未使用变量警告，pre-push 钩子改用 `QUIET=1` 保持推送检查输出简洁。

- 实时情报流离线模式修复与引导：Live Feed 现在遵循 TUI 离线开关（通过有效配置覆盖 `network.offline`，扫描表单关闭离线后实时流也会实时刷新）；新增 `o` 快捷键在离线缓存与实时模式间切换并立即刷新，`r` 在离线模式下给出仅读缓存提示；离线状态下顶部状态显示 `OFFLINE`、面板显示“离线模式：仅显示缓存信号 · 按 o 切换实时”，页脚/帮助/中英文文案同步补充 `o` 提示。修复前若设置页持久化 `network.offline: true`（或本地配置为离线），首次进入实时情报流会显示 0 条信号且所有来源离线。新增 TUI 测试覆盖离线切换、配置持久化与实时刷新。

- 修复公司组织全分类扫描在部分公司（例如 `grabtaxi`）上以 `failed` 结束且 0 结果的问题：`company_relations` 返回无 URL 的品牌实体时，`GraphBuilder#add_brand_entity` 对 `nil` 调用 `empty?` 抛出 `NoMethodError`，导致整个运行失败；同时修复 `company_attack_surface` 在 Shodan InternetDB 返回无端口记录时崩溃、`web_asset` URL 无效时图构建崩溃，并过滤团队页中的 `What's New` 等非人名标题。修复后 `org=grabtaxi` 扫描正常完成并从真实公开来源识别 Grab（Wikidata、官网 `grab.com/my`、新闻提及、官方子域名与社交账号），不伪造结果；新增回归测试覆盖无 URL 品牌实体、无端口 InternetDB 记录与团队页噪声过滤。

## [0.2.0] - 2026-12-22

### 自动化发布

- GitHub Actions 主分支自动打标与发布：`.github/workflows/ci.yml` 新增 `auto-tag` 作业，在 `main` 的测试矩阵与 `.deb` 构建全部通过后读取 `lib/hongling/version.rb`；当对应 `vX.Y.Z` 标签尚不存在时创建并推送附注标签，并通过 `workflow_dispatch` 触发 `release.yml`；标签已存在但 GitHub Release 缺失且没有活跃 Release 运行时会自动重试发布，标签与 Release 都已存在则跳过（不依赖额外 PAT）。`release.yml` 新增带 `tag` 输入的 `workflow_dispatch` 入口用于按标签重跑，Homebrew 公式更新前会切换到最新 `main` 并对源码包下载增加重试，避免发布期间主分支前进或归档短暂不可用导致失败；同时修正公式类名为 `Hongling` 与首次发布占位校验和替换逻辑。主分支 CI 测试矩阵调整为 Ubuntu / Windows × Ruby 3.2 / 3.3 / 3.4（macOS 由 release 工作流在 `macos-26` / `macos-15-intel` 上构建并冒烟二进制），避免 GitHub Hosted macOS Runner 排队超时取消导致自动打标永久阻塞。当前版本升至 `0.2.0`。

### 新增

- 马来西亚公开记录查询（`malaysia` 分类）：新增 `--ic` 种子与 9 个收集器——`my_mykad` 与 `my_ssm` 纯离线解析 MyKad 出生日期/州属/性别与 12 位 SSM 注册号实体类型；`my_semak_mule` 直接抓取 PDRM Semak Mule 官网公开查询接口（无需 API Key，支持电话种子的马来西亚本地前导 0 / 国际格式与机构种子的公司名称分类，解析公开表格与记录条数，非 JSON 或门禁时降级 `GATED_MANUAL`）；`my_sspi`、`my_sprm`、`my_wanted`、`my_ecourt`、`my_company`、`my_bnm` 查询公开页面或公开接口，遇到验证码、Cloudflare 挑战、403/429、404 改版或无法解析的页面时统一降级为 `GATED_MANUAL`，不内置任何密钥、不绕过访问控制。CLI `--ic`、TUI 表单 IC 字段、MCP `ic` 参数、声明式收集器输入类型、配置与中英文界面同步支持；新增 `test/malaysia_test.rb` 覆盖离线解析、免 Key 公开接口抓取、HTML/JSON 解析与门禁降级。同步清理项目内全部旧站点枚举工具名称措辞，统一改为通用“公开档案站点规则/声明式平台规则”表述，并从 OSINT Framework 快照中移除相关条目（1,170 → 1,167 个工具）。
- 公司与员工调查（`company` 分类）：新增 `--company`（`--org` 的别名）、TUI 公司/机构字段、MCP `company` 参数与 9 个免 Token 收集器——`company_linkedin` 解析 LinkedIn 访客态公开公司页与 “Employees at …” 成员，并自动读取成员公开档案（当前公司、地点、职位、关注者、教育）及同公司推荐卡片扩充员工线索；`company_github` 搜索 GitHub 组织并读取最多 30 个公开组织成员；`company_wikidata` 整理官网、社交账号、员工数、总部、创始人/CEO/董事等声明，并通过 Wikidata SPARQL 雇主声明（P108）补充知名员工/前员工线索、过滤同名人物；`company_gleif` 查询 GLEIF 全球 LEI 法人注册库并按公司名词元过滤无关命中；`company_website` 解析公司官网 Organization 元数据与团队/管理层页（JSON-LD、微数据、Next.js 嵌入 JSON、HTML 团队卡片，首页无链接时读取 sitemap.xml 或探测常见团队路径）；`company_uk_companies_house` 查询英国 Companies House 公开登记册并解析匹配公司的董事/秘书（角色、任命/辞任日期、国籍、职业与居住地）；`company_google` 执行免 API Key 的 Google 检查（公开网页结果可解析时自动提取 LinkedIn 员工档案与网页结果，并读取官方 Google News RSS 输出公司媒体报道）；`company_attack_surface` 提供免令牌 FOFA/Shodan 类外部资产检查（HackerTarget + crt.sh 子域名、DNS 解析、urlscan.io 公开搜索，以及 Shodan InternetDB 免密钥端口/CPE/漏洞数据）；`company_relations` 从公司官网首页及关于/集团/产品页面通用抽取产品/品牌/关联机构（JSON-LD Product/Brand/Service/Organization、内部产品链接锚文本与 slug、文字中的机构全称与缩写）、官方社交账号与官方子域名，并对官网直链或按实体名称生成的外部候选域名抓取公开首页验证（公司名出现、回链官网、标题/缩写匹配），自动生成 `brand_entity`、`related_domain`、`social_profile` 结果并把 Org（`entity_role=brand_or_product`）、Domain、Profile 节点连入图谱；`company_wikidata` 缺少官网声明时，`company_website` / `company_attack_surface` / `company_relations` 会按公司名生成候选域名并抓取首页验证（标题/Organization 名称覆盖有效词元、正文包含公司名、拒绝停放页），不硬编码任何公司、产品或域名。所有来源均为免密钥公开页面或公开接口，不需要任何 API Token，也不自动化登录、抓取私有页面、进行端口扫描或漏洞利用；公开员工线索以 `employee_lead` 与图谱 `RELATED_TO(public_employee_lead)` 连接到种子 Org。新增 `test/company_test.rb` 覆盖离线解析、9 个收集器、LinkedIn 公开档案与同公司推荐、Wikidata SPARQL、官网多种人物提取、Companies House 官员、Google 结果与 News RSS、外部资产/InternetDB/urlscan、`--company` CLI/MCP 离线扫描与图谱；同时修复行式向导缺少 IC 与机构种子提示的问题。移除零请求的 `company_people_search` 人工搜索兜底，TUI 结果详情不再展示人工核验 dork 列表，改为直接呈现自动关联的产品/品牌/关联域名/官方社交账号结果与图谱连线；离线缓存缺失产生的 `ERROR` 结果统一在证据中标记 `offline_cache_miss` 供 TUI 显示离线未缓存提示；修复公司校验中把普通 WordPress 页面误判为验证码门禁的问题。新增 `test/company_relations_test.rb` 覆盖实体抽取、域名候选与验证、社交账号过滤、离线缓存缺失标记、候选域名官网解析与图谱连线。复查阶段进一步收紧通用噪声过滤：跳过导航/语言页、平台集成名、内容营销页与登录/支持/状态等基础设施子域名，后台脚本中的公司词元不再算作页面提及；社交账号解析保留 Facebook `profile.php?id=…` 并过滤帖子、状态、Reels、短视频短链等非资料链接；Semak Mule 对本地前导 0 号码同时尝试国际 `60…` 变体。
- TUI 实时情报流（Live Feed，第 7 页签）：新增 `Services::LiveFeed`，免 API Key 聚合 Google News RSS 全球头条 / 网络安全检索、Hacker News 首页与 USGS M2.5+ 地震公开数据并统一按时间排序；宽屏展示动态频谱、频道计数条、信号源在线状态、滚动头条 ticker、实时信号列表与信号详情，支持 `f` 切换频道（全部/全球/网络安全/科技/地震）、`r` 立即刷新、`Space` 暂停/恢复 5 分钟后台刷新（复用本地 HTTP 缓存）、`y` / `Enter` 复制链接、`↑↓` / `PgUp` / `PgDn` 浏览；页面头部在 72–95 列保留 1–7 号页签不截断，中等与窄屏自动使用全宽堆叠/紧凑布局；离线模式仅显示缓存信号，单个来源被限流或失败时按源标记 `GATED` / `OFFLINE` / `ERROR`，不绕过任何门禁。新增 `test/live_feed_test.rb` 与 TUI 实时情报流测试，重新生成全部 TUI 截图并新增 `docs/assets/live-en.png` / `live-zh.png`。

## [0.1.0] - 2026-12-20

### 新增

- 完整的 Ruby 3.2+ 被动式 OSINT 调查流水线：七大一级分类（username、domain_dns、ip_infra、archives、public_code、email_metadata、phone_metadata）、并发工作线程池、协作取消与阶段式扩展。
- 电话号码离线元数据（中国大陆 + 国际）：新增 `--phone` 种子、`Services::PhoneNumber`、`data/phone_countries.yaml`（205 个国际主区号、55 个中国大陆手机号段与 40 个主要城市座机区号）与 `phone_metadata` / `phone_intel` 收集器；支持手机号多种写法归一化为 `+86` E.164 并识别移动/联通/电信/广电/虚拟运营商，支持城市区号座机与国际 E.164 号码解析国家/地区、ISO2、号码类型、区号/城市，生成百度/Bing/搜狗/Google、WhatsApp、Truecaller 被动人工搜索链接。全程不发网络请求，不查询机主身份；OSINT Framework `Telephone Numbers` 分类自动映射为下一步线索；图谱新增 `Phone` 节点并在 TUI/JSON/DOT/CLI 中展示。
- 社交媒体最近 5 条公开动态：新增 `Services::RecentPosts`，对已确认的 GitHub（公开事件）、微博（公开时间线卡片）、哔哩哔哩（公开投稿列表）、Hacker News（Algolia 公开搜索）与 Reddit（公开 submitted JSON）档案补充最多 5 条动态到 `evidence.recent_posts`（标题、摘要、发布时间、链接与公开计数）。TUI 结果详情、Markdown/终端报告、MCP 压缩发现同步展示；接口失败、限流、风控或离线缓存缺失时静默跳过，不影响主结果。`--categories`、TUI 分类芯片、扫描表单、行式向导、声明式收集器（`phone` 输入与 `{{phone}}` 占位符）与 MCP 参数/分类枚举均同步支持电话号码与 `phone_metadata`。
- 兼容通用站点清单字段的全球平台规则加载器与并发检查引擎：读取 `data/platforms.yaml` 中的 482 个全球规则（481 个公开档案站点规则 + `manual_gated` 的 Facebook）、三种判定方式、POST/JSON 请求体、HEAD 回退 GET、`{?}` 分隔符与 `{username}` 占位符展开、WAF/登录墙降级为 `GATED_MANUAL`。
- 统一平台清单 `data/platforms.yaml`：全球平台、中国平台与自定义平台的 URL 模板、`search_url`、dorks、判定类型、门禁/不存在/资料标记、显示名与说明全部声明化（492 个条目 = 482 个全球规则 + 10 个中国平台处理器）。用户可在配置目录放置 `platforms.yaml`（或设置 `platforms_file` / `--platforms-file`）按 `id` 深度合并覆盖、用 `enabled: false` 停用、追加 `group: global` 站点或 `cn_social`/`custom` 平台；无专用 handler 的新平台由 `GenericPlatform` 按 `link_only` / `web_probe` / `api_json` 策略执行。Facebook 声明为 `manual_gated`，扫描时不发起任何 HTTP 请求，直接返回带站内搜索链接（`https://www.facebook.com/search/people/?q=...`）与 dorks 的 `GATED_MANUAL`。`data/sites.json` 保留为维护者脚本 `tools/build_platforms_yaml.rb` 使用的上游快照，运行时不再读取。
- 中国平台模块：微博（UID 归一化与访客墙识别）、微信（仅生成搜狗微信链接，不抓取私域账号）、小红书（24 位 ID 映射与登录墙识别）、抖音（sec_uid/UID 映射与网页门禁）、哔哩哔哩（公开 card/搜索 API）、知乎、百度贴吧、掘金、CSDN、Gitee；所有平台元数据、URL、搜索链接、标记与 dork 模板均来自 `platforms.yaml`。
- 声明式 YAML/JSON 收集器加载器，无需重新编译即可新增公开 API 查询。
- 内置 OSINT Framework 快照（33 个分类、1,167 个工具）与离线目录浏览、报告下一步线索推荐。
- SQLite 溯源工作区：运行、结果、跨运行观测（first_seen/last_seen）、实体关系图、原始 HTTP 响应缓存。
- 实体-关系关联引擎：9 种节点（含 `Phone`）、5 种关系边、身份聚类与高置信度跨实体线索（个人网站、公司、Twitter、公开邮箱、Gravatar 关联账号、仓库首页与描述等）。
- 运行差异对比：全新发现、`GATED_MANUAL → FOUND` 升级、降级或消失。
- 报告导出：JSON（`hongling.report.v1`）、CSV、双语 Markdown 简报、终端分组摘要。
- 双语 CLI：`init`、`scan`、`tui`、`sites`、`catalog`、`history`、`graph`、`collectors`、`config`、`db`、`doctor`；首次交互运行询问中文/English 并持久化，后续界面自动沿用。
- 全屏 TUI：扫描表单、实时进度与发现流、结果筛选与详情、高置信度关联图谱、历史运行加载与导出、OSINT Framework 目录浏览、设置页与语言即时切换；非 TTY 自动退化为行式控制台。
- MCP（Model Context Protocol）stdio 服务器：`hongling mcp` 或独立入口 `mcp/server.rb`，零额外依赖，提供 8 个工具（扫描、历史、差异、图谱、站点清单、OSINT Framework 目录、收集器、自检、配置）、7 个资源（双语操作指南、配置、中国平台、目录分类、运行摘要/图谱/Markdown 模板）与 3 个提示词（调查规划、人工核验整理、运行差异解读）；协议版本 2025-06-18 并兼容 2025-03-26 / 2024-11-05，返回 `structuredContent` 与 `guidance` 约束模型正确区分 FOUND 与 GATED_MANUAL，不暴露任意 shell/SQL/文件工具。`mcp/` 目录包含中英文接入文档与 Claude Desktop / Cursor / VS Code 配置示例。
- 行动安全：按主机令牌桶限速、指数退避与 Retry-After、HTTP/HTTPS/SOCKS5 代理、响应正文截断、离线模式只读缓存、范围守卫允许/拒绝列表与默认排除的第三方 SaaS 根域。
- 跨平台分发材料：gem 构建、Homebrew 公式、Debian 打包脚本、Chocolatey 包定义、Termux 安装脚本、GitHub Actions CI 与发布工作流。
- TUI 六边形关联图谱：Graph 页上方以 `⬢`（中心/选中）与 `⬡`（外环节点）绘制警方情报板风格的终端关系图，中心取调查用户名种子，外环按实体类型优先级最多展示 6 个代表性节点（Domain / Org / Repo / Profile / Subdomain / IP / ASN / Username / Phone），用 `─ │ ╱ ╲` 连线并按类型着色、青色高亮当前节点关系；`↑↓`/`j k`/`Home`/`End` 切换选中节点，`PgUp/PgDn` 滚动详情；下方左侧保留身份聚类与高置信度跨实体线索，右侧显示选中节点类型、ID、属性与逐条关联关系（含置信度）。
- TUI 视觉主题刷新：近黑背景与高对比红/象牙白配色、方角面板与红色 `▸` 标题定位符、条码式品牌栏与红色分段强调线、`▰`/`▱` 进度条与置信度条、深红选中行与页脚红色定位条；CLI 面板同步改用方角边框，并重新生成全部中英文 TUI 截图。

- Makefile 提供 `make install`（构建并安装 gem 到当前 Ruby 环境，`make install-gem` 作为兼容别名）并写入中英文安装文档；Carbon 风格 TUI 截图生成工具与中英文完整技术文档。
- README 新增独立的 CLI 命令行章节（对应 TUI 章节的完整展示）：提供 `docs/assets/cli-scan-zh.png` 与 `cli-scan-en.png` 真实 CLI 终端摘要截图、典型工作流命令、脚本/自动化说明与退出码；新增 `tools/cli_preview.rb`，`make preview` 同时重新生成 TUI 与 CLI 的 Carbon 风格窗口截图（`tools/carbon_render.py` 支持按帧指定窗口高度）。README 保留原有“命令行参考”作为完整子命令与选项表。
- 新增静态文档站 `docs/`（纯 HTML/CSS/JavaScript，无前端构建依赖）：`docs/index.html` 中文首页、`docs/en/index.html` 英文首页、`docs/site.css` 与 `docs/site.js`，包含近黑猩红主题、滚动显现、数字递增、关键词滚动条、标签页 TUI 画廊、CLI 展示、六阶段流水线、安装方式标签页、MCP 集成、截图灯箱、命令一键复制、移动端导航与支持/微信捐赠二维码；配套 `.nojekyll`、`docs/README.md` 与 `.github/workflows/pages.yml`（推送 `docs/**` 自动部署 GitHub Pages）。README 中英文版新增“文档站”章节与在线地址。
- README 中英文版末尾新增“支持 / Support”微信扫码捐赠区块，使用与 PwnCamera 相同的微信捐赠二维码图片（本地保存为 `docs/assets/wechat-donation.png`），并移除“第三方数据与许可 / Third-party data and licences”章节。
- 新增 `.gitlab-ci.yml` GitLab CI/CD 流水线：与 GitHub Actions 对齐在合并请求、默认分支 push、tag 与手动触发时运行；在 `ruby:3.2-bookworm` / `ruby:3.3-bookworm` / `ruby:3.4-bookworm` 上执行 Ruby 语法检查、CI YAML 与文档资产完整性检查、离线 Minitest 矩阵、gem 构建、CLI 冒烟（版本、帮助、目录搜索、离线自检）和 `.deb` 打包产物；默认分支通过 `pages` 作业把 `docs/` 复制到 `public/` 发布 GitLab Pages。README 中英文版新增 GitLab CI 徽章、CI/CD 说明与 `docs/README.md` GitLab Pages 部署指引。
- 新增 `docs/assets/cli-help-zh.png`（真实 `make run` / `hongling --help` 截图）并加入 README 中英文版 CLI 章节与文档站 CLI 区块（可点击放大灯箱），帮助截图与终端摘要、TUI 画廊一起展示完整命令行入口。
- Gitee Release 发布支持：新增 `packaging/gitee/publish_release.rb`、`packaging/gitee/prepare_assets.sh` 与 `packaging/gitee/README.md`，以及 `.github/workflows/gitee-sync.yml` 手动回填工作流和 `.workflow/release.yml` Gitee Go 原生流水线。`.github/workflows/release.yml` 新增 `gitee` 作业：在 GitHub Release 完成后使用仓库 Secret `GITEE_TOKEN` 调用 Gitee OpenAPI v5 创建/更新发行版（可用仓库变量 `GITEE_REPO` 覆盖仓库），按附件名+大小幂等上传，已存在且大小一致则跳过、大小变化则先删后传；未配置 token 时跳过并输出 notice。受 Gitee 单附件 100MB 与单仓库 1GB 限制，五个平台二进制统一用确定性 gzip 压缩为 `hongling-<target>.gz`，gem/deb 上传为 `hongling.gem`/`hongling.deb`，并生成对应 `SHA256SUMS`。Gitee Go 路径推送 `v*` 标签后下载同标签 GitHub Release 资产（默认等待最多 15 分钟），再用 `release@gitee` 插件发布。README 中英文版、文档站、`docs/README.md`、`packaging/binary/README.md` 与 `.gitignore` 同步说明，新增 `test/gitee_publish_test.rb` 覆盖压缩、可复现校验和、缺失资产与发布说明生成。
- GitHub / GitLab 跨平台二进制发布：新增 `packaging/binary/`（显式运行时依赖 Gemfile、Tebako 入口脚本、`build.sh`、`smoke.sh` 与说明文档），使用 Tebako v2 将 HongLing 打包为内置 Ruby 3.3.14 运行时的单文件自包含可执行程序（Linux x86_64 / arm64、macOS x86_64 / arm64、Windows x86_64）。GitHub `release.yml` 新增五平台 `binaries` 矩阵并在各 Runner 上原生构建与冒烟测试，`release` 作业汇总 gem、`.deb`、二进制与 `SHA256SUMS` 上传 GitHub Release 并校验标签与版本一致；`.gitlab-ci.yml` 新增 `build:binary:linux-x86_64` 与 `release:gitlab` 作业，在 GitLab 原生构建 Linux 二进制并镜像同标签 GitHub Release 的其余平台资产，上传 GitLab Generic Package Registry 并创建附带全平台资产的 GitLab Release；README 中英文版安装章节、文档站、`.gitignore` 与 `packaging/binary/README.md` 同步说明。
- 仓库内置 Git hooks：新增 `.githooks/pre-commit`（检查暂存区空白/冲突标记、暂存 `.rb` 文件语法、暂存 `.yml/.yaml` 文件解析）与 `.githooks/pre-push`（运行完整离线测试并检查全部已跟踪 Ruby 文件语法）；新增 `tools/install_git_hooks.sh` 与 `make hooks` 目标（`make setup` 自动启用，通过 `core.hooksPath=.githooks` 生效），并支持 `HONGLING_SKIP_HOOKS=1` 临时跳过；README 中英文版与文档站同步安装说明。
- GitLab Observability 流水线遥测：`.gitlab-ci.yml` 设置 `GITLAB_OBSERVABILITY_EXPORT=traces,metrics,logs`，项目启用 Observability 后自动导出 CI/CD traces / metrics / logs，无需额外 job；文档说明 [Observability setup](https://gitlab.com/ctkqiang/hongling/-/observability/setup) 配置、ingest token 强制校验时通过 Masked CI/CD 变量 `GITLAB_OBSERVABILITY_TOKEN` 注入且不写入仓库，应用运行时仍保持零遥测。README 中英文版、`docs/README.md` 与文档站流水线区块同步说明。
- TUI 结果页交互与可读性升级：按 `/` 进入实时搜索（边输入边过滤，匹配平台、标题、目标、类型、分类、状态、人工核验原因、证据与最近动态，支持中文与多关键词，Enter 提交，Esc 取消或清除，并与状态筛选组合）；按 `s` 在默认 / 置信度 / 平台排序间循环；按 `e` 直接导出当前运行的 Markdown + JSON 报告；详情超过一屏时标题栏显示滚动位置（如 `profile · 8/42`）；结果页新增搜索/排序/导出工具栏，底部栏与帮助面板同步新按键并支持搜索编辑态提示。
- TUI 修复与视觉打磨：`?` 快捷键帮助面板高度随内容自适应（标准窗口完整显示法律声明与关闭提示，小窗口折叠中间内容保留关闭提示）；修复扫描表单分类芯片右侧多余的 `…` 截断符与占位对齐；已填写输入框边框更清晰；扫描提示最多完整显示 4 行。同步更新 TUI 截图、README 中英文版按键表与文档站文案。

### 修复

- Gitee 发行版创建请求：Gitee OpenAPI v5 的 `POST /repos/{owner}/{repo}/releases` 强制要求 `target_commitish` 字段，缺失时返回 HTTP 400 `{"messages":["target_commitish is missing"]}`。`packaging/gitee/publish_release.rb` 的创建请求现在携带 `target_commitish`（默认 `main`，支持 `--target-commitish REF` 与 `GITEE_TARGET_COMMITISH` 覆盖；更新已有发行版时仍按 gitee-cli 约定不发送该字段），并在 `test/gitee_publish_test.rb` 中增加创建/更新 payload 测试。
- GitLab Release 创建步骤：GitLab.com 共享 Runner 的 `release` 关键字步骤优先调用镜像内的 `glab` / `release-cli`，而 `ruby:3.3-bookworm` 两者都不包含，导致 v0.1.0 标签流水线的 `release:gitlab` 在上传完 8 个 Generic Package 文件后以 `release-cli: command not found` 失败、发布页仍为空。`release:gitlab` 改为直接在脚本中调用 GitLab Releases REST API（`JOB-TOKEN: $CI_JOB_TOKEN`）创建 Release 并附带全部资产链接，移除对 `release-cli`/`glab` 的依赖；上传 Generic Package 前先用 `HEAD` 检查同名文件是否已存在，存在则跳过，使失败重试保持幂等且不产生重复文件。`packaging/binary/README.md` 同步说明。
- Linux 预编译二进制 SQLite 兼容：Tebako v2 的 `libtfs-preload` 会把 Linux 上的 `fcntl` 指针参数截断为 32 位，导致 SQLite 初始化 WAL 时 POSIX 锁返回 `EFAULT` 并报 `disk I/O error`。`Store::Database` 现在在 WAL 初始化失败时自动回退到 SQLite `unix-dotfile` VFS（`.lock` 文件互斥、rollback journal），保留读写与完整性检查能力；新增 `DatabaseVfsFallbackTest` 覆盖回退建表/写入/读取/完整性检查。`packaging/binary/smoke.sh` 改为捕获并打印失败命令输出、使用字面量匹配避免管道提前关闭；`.gitlab-ci.yml` 的 `TEBAKO_VERSION` 修正为安装脚本要求的 `v2.8.106`；`packaging/binary/README.md` 补充该已知限制与迁移说明。
- 兼容 Ruby 3.2 / 3.3：`Resolv::DNS::Resource::IN::CAA` 在这些版本的标准库中不存在，`dns_resolver.rb` 现在会在缺失时注册一个最小 CAA（RFC 8659，类型 257）资源类与解码器，Ruby 4.0+ 已有原生类时直接复用；修复 GitHub Actions 在 Ruby 3.2.11 上 `require "hongling"` 时的 `NameError`。
- TUI 离线模式提示与防误操作：开启「仅使用本地缓存（离线）」开关时表单内直接显示琥珀色警告；本地缓存为空时阻止离线扫描并提示先关闭开关；结果页把离线缓存缺失从红色 `ERROR` 中拆分显示为琥珀色 `⊘ OFFLINE MISS` 计数/图标，并在顶部说明这些请求因离线模式被跳过（不是站点或网络故障），关闭开关重新扫描即可实时抓取。
- GitHub Actions：CI 的 CLI smoke test 改用 `bundle exec ruby` 以加载 Bundler 缓存中的 `sqlite3` 等依赖；`release.yml` 将 `RUBYGEMS_API_KEY` 提升为作业级环境变量后再在步骤 `if` 中判断，避免 GitHub 禁止在 `if` 直接引用 `secrets` 导致的 workflow 校验失败。
- Windows 测试兼容：CLI 首次运行测试不再在 Windows 上断言 POSIX 的 `0600` 权限位（`File.chmod` 在 Windows 只映射只读标志）；HTTP 客户端测试改为轮询本地 WEBrick 端口就绪而不是固定 `sleep 0.05`；`Config#save!` 在 Windows rename 失败时回退为先删除目标再重命名。
- 修复 SQLite 连接泄漏：`Store::Workspace#open` 改为幂等，避免 `Commands::Base#workspace` 首次访问已打开连接后调用方再次 `workspace.open` 覆盖并泄漏旧连接；行式控制台退出时在 `ensure` 中关闭 `menu_status_lines` 打开的工作区；TUI 中文帧测试关闭第二个工作区。此前在 Windows 上这些未关闭的 SQLite 句柄会导致临时目录清理报 `Errno::EACCES`。CI 另增加失败注解步骤（`tools/ci_annotate.rb`），把 Minitest 失败直接显示在 Actions 运行页面。

- TUI 扫描表单输入框（用户名/账号、域名、邮箱、电话号码、机构、ASN）在编辑时改为渲染实时的 `edit_buffer` 而不是已提交的 `form_inputs`，修复打字时输入框仍显示占位符/旧值、用户看不到输入内容的问题；`edit_visible` 现在按终端显示宽度（CJK 宽字符占 2 列）计算可视窗口，长输入向左滚动并始终保留金色光标，新增编辑中实时显示、中文输入与长用户名尾部可见的 TUI 测试。

- TUI 扫描与进度界面可读性重做：扫描表单的可选种子字段标注“（可选）”并使用“例如 …”占位符，避免把 example.com 等示例误认为真实输入；扫描进行中左侧改为“本次调查”摘要，只显示真实目标、已选分类、平台范围与实时/离线模式；右侧进度条改为金色并显示百分比，进度/结果状态计数按界面语言本地化（已找到 / 待人工核验 / 未找到 / 错误 / 已跳过），实时发现流精简为“站点名 · 状态”；顶部统计与页签宽度修正，中文界面不再混用 `global / CN / tools`。重新生成全部 TUI 截图，并增加中文扫描进度本地化测试。

- TUI 结果页只把已确认结果当结果：默认筛选改为「已确认」（仅 `FOUND`），不再把 `GATED_MANUAL`（登录墙/反爬阻断、未确认，不算发现）与 271 条 `NOT_FOUND`（404/410 正常否定结果）混入主列表；中文状态标签改称「受阻未判定」，`f` 依次切换 已确认 → 受阻未判定 → 未找到 → 错误 → 已跳过 → 全部，并修复空筛选（如 SKIPPED）时无法按 `f` 继续切换的问题；查看 `GATED_MANUAL` 时明确说明“未确认，工具不绕过访问控制”，查看 `NOT_FOUND` 时说明是 404 否定结果而非请求失败。重新生成结果页截图并更新文档。

- 全球站点 HTTP 状态分级升级（不再照搬传统规则）：只有 404/410 判为 `NOT_FOUND`；401/403/406/407/409/418/421/423/425/428/429/451 等状态降级为 `GATED_MANUAL`；其他未预期 4xx 也保守进入人工核验而不是误报不存在；5xx 仍为 `ERROR`。`status_code` 站点 HEAD 返回 400/403/405/406/418/501 时自动回退 GET 并在 `raw_meta.head_fallback_from` 记录原因，修复 chaos.social（HEAD 418 / GET 200）以及对 HEAD 返回 403 但 GET 返回 200 的站点被误判为 NOT_FOUND/受阻的问题。新增对应单元测试并更新中英文文档。

- 报告与界面清理内部来源名：`SiteCollector` 与平台处理器统一输出 `source/subcategory = platform`，`Result` 在加载旧记录时自动把旧版平台来源名（`cn_social` / `chinese_social` 等）归一化为 `platform` 并重算旧指纹；Markdown、终端、CSV、JSON 报告与 TUI 不再显示内部旧来源后缀，运行 options 导出改为 `platform_handlers` / `global_platforms`；CLI/MCP 输出字段改为 `platform_handlers` / `platform_handlers_count` / `global_platforms`（MCP 旧参数 `cn_social` / `global_social` 仍兼容），帮助与收集器描述去掉上游名称。

- TUI 自适应布局与主题系统：完整双栏布局要求调整为 ≥ 72×28（72–95 列使用精简页头，隐藏长副标题与冗长统计但保留全部 1–6 号页签）；窄屏或小窗口自动切换单栏紧凑布局（紧凑标题栏、可滚动表单、列表/详情上下排列、六边形图谱自适应缩放，最低 36×10 仍可用），极小窗口输出极简信息帧而不是“终端窗口过小”报错。新增 5 套配色主题 `crimson` / `matrix` / `amber` / `ice` / `mono`，在设置页用 `←/→` 即时切换并持久化到 `ui.theme`（`hongling config set ui.theme matrix` 同样生效）；新增自适应尺寸与主题切换测试。
- Termux / 窄终端适配改进：完整双栏下探到 72 列，右侧范围/工作区面板按内容动态计算高度与标签宽度（窄双栏完整显示“中国平台处理器 10”“OSINT Framework 工具 1167”等），状态摘要使用短标签并省略为 0 的 SKIPPED；窄双栏列表缩短平台/目标列以保留标题、右侧详情标题完整显示；竖屏紧凑布局在表单下方增加“范围与工作区”摘要卡，提示按中英文混排折行（修复 “Enter” 单独一行及单行省略号截断）；分类芯片按当前语言最长标签自动选择两列或单列，40 列窄屏也不截断分类名；补充 76×57、50×40、40×34 Termux 典型窗口测试。
- TUI 动态布局引擎：新增 `Renderer#layout_mode` 按窗口尺寸与当前页签实时选择 `:wide`（≥ 96×28 完整双栏）、`:stacked`（72–95 列且高度充足：精简页头，扫描/历史/目录保持双栏，结果与关系图改为全宽上下堆叠）、`:compact`（< 72 列或 < 28 行：两行紧凑页头与单栏布局，含范围/工作区摘要卡）与 `:minimal`（< 36×10 极简信息帧）；宽屏关系图按高度动态放大外环椭圆（高窗口最多 10 行半径）避免上下大片空白，宽屏下结果页脚/底栏按 96 列阈值切换紧凑按键提示，紧凑结果页默认显示搜索/排序/导出工具栏。新增按尺寸与页签验证四种布局模式的测试。
- 修复紧凑布局结果页/关系图详情面板的严重显示问题：此前在单栏紧凑布局中把 `box(...)` 返回的行数组直接推入行列表，导致手机竖屏上详情框变成 `["\e[...` 字面量乱码且下方大片空白；现改为 `concat` 正确拼接，结果详情与图谱选中节点详情均可正常显示。紧凑结果页状态摘要按终端宽度自动拆成多行（不再截断错误/跳过计数），列表较短时按实际行数收缩列表卡片并把剩余高度让给详情面板，详情标题栏在 50 列下保留完整“结果详情”；图谱卡片在竖屏下限制为最多 22 行，把更多高度留给节点关系详情；底部栏在 <72 列切换为窄屏精简按键提示；新增紧凑结果/关系图详情、摘要换行和窄屏底栏测试。

### 已知限制

- 受登录墙、验证码或反爬机制保护的平台（微博访客墙、小红书、抖音、知乎、贴吧、CSDN、掘金昵称等）只能给出 `GATED_MANUAL` 与人工核验链接，这是有意的被动设计，不是缺陷。
- 微信个人账号没有公开检索入口，模块只生成搜狗微信的公众号/文章搜索链接。
- GitHub、Gitee、HackerTarget、HIBP 等公开接口存在匿名配额；可选环境变量密钥只从环境读取，不写入配置或报告。
- OSINT Framework 与全球站点规则数据为 2026-12-20 快照，平台页面结构变化可能导致个别站点需要人工核验。
