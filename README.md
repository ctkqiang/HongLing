# HongLing 红绫

[![License](https://img.shields.io/badge/license-MIT-FF3B5C)](LICENSE.txt)
[![Ruby](https://img.shields.io/badge/ruby-3.2%2B-CC342D)](https://www.ruby-lang.org/)
[![Passive](https://img.shields.io/badge/passive-only-4ADE80)](#范围守卫被动原则与-opsec)
[![TUI](https://img.shields.io/badge/interface-CLI%20%2B%20TUI-FFC857)](#tui-全屏控制台)
[![Bilingual](https://img.shields.io/badge/language-中文%20%2F%20English-56D4DD)](README_EN.md)
[![GitLab CI](https://img.shields.io/badge/CI-GitLab%20CI-FC6D26?logo=gitlab&logoColor=white)](https://gitlab.com/ctkqiang/hongling/-/pipelines)

**中文** | [English](README_EN.md)

> **红绫（HongLing）** 是一个严格被动、纯 Ruby 实现的 OSINT 调查与关联侦察流水线：它把 **OSINT Framework** 的分类化情报来源、由 **`data/platforms.yaml`** 声明的全球平台规则（482 个公开档案站点规则 + `manual_gated` 的 Facebook，共 483 个）、**19 个中国平台专用处理器**、**9 个马来西亚公开记录收集器**、SQLite 原始证据与响应缓存、实体-关系图谱、运行差异对比，以及一个中英双语的全屏终端控制台，收束成私家侦探式的一条调查链路。

不同于只回答“这个用户名在哪些站点存在”的扫描器，红绫会把每个发现背后的**网站、公司、邮箱、Twitter 账号、Gravatar 关联账号、代码仓库、域名、DNS、IP、ASN、邮件服务商与归档快照**连接成同一张图，并在下一次运行时告诉你**新增了什么、什么从人工核验升级为已确认、什么消失了**。它同时支持**中国大陆与国际电话号码的离线元数据解析**、**马来西亚 MyKad/SSM 离线解析与公开记录查询**，并为已确认的社交档案展示**最近 5 条公开动态**。

![HongLing TUI 结果页（中文）](docs/assets/results-zh.png)

---

## 目录

- [设计定位与通用用户名枚举工具的差异](#设计定位与通用用户名枚举工具的差异)
- [功能特性](#功能特性)
- [TUI 全屏控制台](#tui-全屏控制台)
- [CLI 命令行](#cli-命令行)
- [文档站](#文档站)
- [安装](#安装)
- [快速开始](#快速开始)
- [语言与首次运行](#语言与首次运行)
- [命令行参考](#命令行参考)
- [数据源与收集器](#数据源与收集器)
- [中国平台模块](#中国平台模块)
- [流水线架构与目录结构](#流水线架构与目录结构)
- [数据模型与-SQLite-模式](#数据模型与-sqlite-模式)
- [关联图谱与差异对比](#关联图谱与差异对比)
- [报告导出](#报告导出)
- [配置说明](#配置说明)
- [声明式收集器开发](#声明式收集器开发)
- [范围守卫、被动原则与-OPSEC](#范围守卫被动原则与-opsec)
- [MCP（LLM 集成）](#mcp-llm-集成)
- [开发与测试](#开发与测试)
- [打包与发布](#打包与发布)
- [已知限制](#已知限制)

---

## 设计定位与通用用户名枚举工具的差异

| 能力 | 通用用户名枚举工具 | HongLing 红绫 |
| --- | --- | --- |
| 用户名站点枚举 | 全球站点规则（硬编码在 JSON） | 483 个全球平台规则（含 482 个公开档案站点规则与 Facebook）+ 中国 19 平台处理器，全部由 `data/platforms.yaml` 声明，可被用户覆盖或扩展 |
| 情报分类 | 仅用户名 | 九个调查阶段：OSINT Framework 的 username / domain_dns / ip_infra / archives / public_code / email_metadata / phone_metadata，加上 malaysia 与 company |
| 马来西亚公开记录 | 无 | MyKad/SSM 离线解析、PDRM Semak Mule、移民局 SSPI、SPRM、通缉名单、E-Judgment、BNM 警示名单与商业目录；门禁或改版时降级为 `GATED_MANUAL` |
| 公司与员工调查 | 无 | LinkedIn 访客态公开公司页与公开员工样本、GitHub 组织公开成员、Wikidata 高管/董事、GLEIF LEI 法人记录、公司官网团队页、产品/品牌/关联机构、经验证的产品域名与官方社交账号自动关联（不硬编码）；全部免 Token、不登录 |
| 中国平台 | 仅少量通用规则 | 微博 UID 归一化、微信搜狗链接、小红书 ID 映射、抖音 sec_uid、哔哩哔哩公开 API、知乎、贴吧、掘金、CSDN、Gitee、V2EX、博客园、豆瓣、喜马拉雅、快手、今日头条、百家号、SegmentFault、开源中国 |
| 电话号码 | 无 | 中国大陆手机号/座机与国际 E.164 号码离线规范化，识别国家/地区、运营商、归属城市与号码类型，并生成被动人工搜索链接 |
| 社交媒体动态 | 无 | 已确认的 GitHub、微博、哔哩哔哩、Hacker News、Reddit 档案附带最近 5 条公开动态（标题、摘要、时间与链接），在 TUI 详情、报告与 MCP 中展示 |
| 被登录墙拦截时 | 可能误判 | 结构化 `GATED_MANUAL`：保留原因、HTTP 元数据与可直接打开的搜索 dork，不伪造结论 |
| 溯源 | 结果列表 | SQLite 保存原始响应正文、响应头、缓存键、`raw_meta`、`first_seen` / `last_seen` |
| 关联分析 | 无 | 实体-关系图（9 种节点、5 种边）、身份聚类、高置信度跨实体线索 |
| 多次运行 | 无状态 | 每次运行生成 `run_id`，自动与同一身份的上一次运行做差异对比 |
| 界面 | CLI | 双语 CLI + 全屏 TUI（纯 Ruby，tty-reader/tty-screen）+ 行式回退控制台 |
| 报告 | CSV/TXT 等 | JSON（`hongling.report.v1`）、CSV、双语 Markdown 简报、终端分组摘要（含最近 5 条社交动态） |

> **严格被动**：红绫只访问公开页面、公开 API、公共 DNS、证书透明日志与网页归档。它不会自动登录、保存或重放 Cookie、使用窃取凭据、破解验证码、调用需要签名的私有接口，也不会抓取微信私域账号。

---

## 功能特性

- **六阶段解耦流水线**：输入与范围守卫 → 并发收集器引擎 → 全局社交任务 → 中国平台任务 → 规范化/去重/图谱关联 → 报告与差异；支持用户名、域名、邮箱、电话、IC、机构/公司与 ASN 种子。
- **电话号码离线元数据（中国 + 国际）**：新增 `--phone` 种子与 `phone_metadata` 分类；支持中国大陆手机号（`13800138000`、`8613800138000`、`+86 138-0013-8000`、`0086 …` 等，自动归一化为 `+86` E.164 并识别移动/联通/电信/广电/虚拟运营商）、主要城市区号座机（如 `010-12345678`、`0755-12345678`）以及国际 E.164 号码（`+1`、`+44`、`+81`、`+852` 等，覆盖 205 个主区号）。解析国家/地区、号码类型、区号/运营商与归属城市，并生成百度/Bing/搜狗/Google、WhatsApp、Truecaller 等被动人工搜索链接；全程离线，不调用任何号码查询接口，也不查询机主身份。
- **社交媒体最近 5 条公开动态**：对已确认的 GitHub、微博、哔哩哔哩、Hacker News 与 Reddit 公开档案，追加访问各平台无需登录的公开 JSON 端点，在 `evidence.recent_posts` 中保存最新 5 条动态（标题、摘要、发布时间、链接与公开计数）。TUI 结果详情、Markdown/终端报告与 MCP 压缩发现同步展示；接口限流、风控、离线缺失或解析失败时静默跳过，不影响主档案结果，也绝不尝试登录或绕过访问控制。
- **并发与可靠性**：固定大小工作线程池、`Thread::Queue` 任务队列、每主机令牌桶限速、指数退避与 `Retry-After`、HTTP/HTTPS/SOCKS5 代理、`Ctrl+C` 协作取消并保存部分结果。
- **响应缓存与离线模式**：`http_cache` 保存完整正文与响应头；`--offline` 完全不打开套接字，只读缓存（可将过期条目标记为 `stale_cache`）；`--refresh` 忽略未过期缓存重新获取。
- **范围守卫**：域名/用户名/ASN 的允许与拒绝列表、默认排除的第三方 SaaS 根域（`github.io`、`amazonaws.com` 等）、URL 协议与内嵌凭据检查，全部在发出请求前执行。
- **OSINT Framework 内置目录**：33 个一级分类、1,167 个工具（2026-12-20 快照），`hongling catalog` 可离线浏览/搜索，Markdown 报告会按已启用分类推荐下一步工具。
- **统一平台清单 `data/platforms.yaml`**：全部 502 个平台条目都在同一个 YAML 中 —— 483 个全球规则（482 个公开档案站点规则 + 声明为 `manual_gated` 的 Facebook）、19 个中国平台处理器，以及任意用户自定义平台。每个条目的 `url` / `url_main` / `probe_url` / `search_url`、`dorks`、`error_type`、门禁/不存在/资料标记、显示名与说明都可直接在 YAML 调整；在 `~/.config/hongling/platforms.yaml` 写同 `id` 条目即按字段深度合并覆盖，写新 `id` 即追加，`enabled: false` 可停用，无需改 Ruby 代码。`--platforms-file` / `config.yaml` 的 `platforms_file` 可指定其他清单。
- **平台规则字段兼容**：全球规则保留通用声明式字段与判定语义，支持 `status_code`、`message`、`response_url`、POST JSON 请求体、`regexCheck`、`isNSFW`、`{?}` 分隔符与 `{username}` 占位符；`manual_gated: true` 的站点（如 Facebook）不发起探测，直接生成带站内搜索链接与 dorks 的 `GATED_MANUAL`。
- **马来西亚公开记录（`malaysia` 分类）**：新增 `--ic` 种子与 9 个收集器——`my_mykad` 与 `my_ssm` 纯离线解析 MyKad 出生日期/州属/性别与 12 位 SSM 注册号实体类型；`my_semak_mule` 直接抓取 PDRM Semak Mule 官网公开查询接口（无需 API Key，支持马来西亚电话号码本地/国际格式与公司名称查询并解析结果表格）；`my_sspi`、`my_sprm`、`my_wanted`、`my_ecourt`、`my_company`、`my_bnm` 查询公开页面或公开接口。遇到登录墙、验证码、Cloudflare 挑战、404 改版或无法解析页面时统一降级为 `GATED_MANUAL`；不内置任何密钥、不绕过访问控制。
- **公司与员工调查（`company` 分类）**：新增 `--company`（`--org` 的别名）与 9 个免 Token 收集器——`company_linkedin` 解析 LinkedIn 访客态公开公司页（公司简介、官网、员工数、行业、总部）与页面公开展示的 “Employees at …” 成员，并自动读取这些成员的公开个人档案（当前公司、地点、职位、关注者、教育）及其同公司推荐卡片，自动扩充员工线索；`company_github` 搜索 GitHub 组织并读取最多 30 个公开组织成员；`company_wikidata` 整理官网、社交账号、员工数、总部、创始人/CEO/董事等声明，并通过 Wikidata SPARQL 雇主声明（P108）补充知名员工/前员工线索，同时过滤同名人物；`company_gleif` 查询 GLEIF 全球 LEI 法人注册库；`company_website` 解析公司官网 Organization 元数据、团队/管理层页面的 JSON-LD、微数据、Next.js 嵌入式 JSON 与 HTML 团队卡片人物，并在首页无链接时读取 sitemap.xml 或探测少量常见团队路径；当 Wikidata 没有官网声明时按公司名生成候选域名并抓取首页验证；`company_uk_companies_house` 查询英国 Companies House 公开登记册并解析匹配公司的董事/秘书（角色、任命日期、国籍、职业与居住地）；`company_google` 执行免 API Key 的 Google 检查（Google 公开网页结果可解析时自动提取 LinkedIn 员工档案，并读取官方 Google News RSS 自动输出公司媒体报道）；`company_attack_surface` 提供免令牌的 FOFA/Shodan 类外部资产检查（HackerTarget + crt.sh 子域名、本地 DNS 解析、urlscan.io 公开搜索与 Shodan InternetDB 免密钥端口/CPE/漏洞数据）；`company_relations` 从官网首页与关于/集团/产品页面自动抽取产品/品牌/关联机构（JSON-LD、内部产品链接、文字中的机构全称与缩写）、官方社交账号、官方子域名，并对按名称生成或官网直链的外部候选域名抓取公开首页验证（公司名出现、回链官网、标题/缩写匹配），自动把产品、品牌、关联机构、域名与社交账号连入图谱——不硬编码任何公司、产品或域名。全部来源均为免密钥公开页面或公开接口，不要求任何 API Token、不自动化登录；LinkedIn 完整 People 标签页仍需人工登录查看，工具只使用访客态公开页面与公开推荐卡片。
- **声明式扩展**：把 YAML/JSON 放进收集器目录即可新增公开 API 收集器，无需改 Ruby 代码或重新安装。
- **双语且记住选择**：首次交互运行询问中文或 English 并写入 `config.yaml`，之后 CLI、TUI、终端报告与 Markdown 简报都沿用该语言；TUI 设置页可即时切换。
- **全尺寸自适应 TUI**：完整双栏 → 单栏紧凑 → 极简信息帧三级自适应布局；5 套可即时切换并持久化的配色主题；六边形关联图谱、**赛博朋克风格实时情报流（Live Feed）**、最近动态详情、实时进度、已确认结果筛选、`/` 实时搜索、`s` 排序、`e` 导出、离线/受阻提示、随内容自适应的快捷键帮助与全键盘操作。
- **实时情报流（Live Feed，TUI 第 7 页签）**：免 API Key 聚合 Google News RSS 全球头条、网络安全检索、Hacker News 首页与 USGS 地震（M2.5+）公开数据，自动按时间排序为统一信号流；宽屏显示动态频谱、频道计数条、信号源在线状态与滚动头条 ticker，右侧为实时列表 + 信号详情；支持 `↑↓`/`PgUp/PgDn` 浏览、`f` 切换频道（全部/全球/网络安全/科技/地震）、`r` 立即刷新、`o` 切换离线缓存/实时模式、`Space` 暂停/恢复自动刷新（默认每 5 分钟后台更新并复用 HTTP 缓存）、`y`/`Enter` 复制链接；离线模式下只显示缓存信号，来源受限或失败时按源降级并展示状态，不绕过任何门禁。
- **动态自适应 / Termux 友好 TUI**：按窗口尺寸与当前页签实时选择布局——≥ 96×28 使用完整双栏；72–95 列且 ≥ 28 行时使用精简页头（隐藏长副标题但完整保留 1–7 号页签），扫描/历史/目录保留双栏，结果/关系图/情报流自动切换为全宽上下堆叠，避免窄双栏截断；< 72 列或 < 28 行使用紧凑单栏（竖屏表单下方展示范围与工作区摘要卡，软键盘压缩高度时自动退回可滚动表单），< 36×10 输出极简信息帧。窄双栏按内容动态计算右侧范围/工作区面板高度与标签宽度，列表行缩短平台/目标列以保留标题；提示按中英文混排自动折行，分类芯片按当前语言最长标签自动选择两列或单列；紧凑结果页与关系图正常拼接详情面板（修复手机竖屏详情乱码与大片空白），状态摘要按终端宽度自动换行不再截断错误/跳过计数，列表较短时把剩余高度让给详情，底部栏按宽度切换为窄屏精简按键提示。
- **MCP 服务器（LLM 集成）**：`hongling mcp`（或 `mcp/server.rb`）通过 stdio 暴露 8 个工具、7 个资源与 3 个提示词，让 Claude Desktop、Cursor、VS Code 等 LLM 客户端直接调用红绫完成扫描、历史差异、图谱关联与人工核验整理，同时用 `guidance` 约束模型不得把 `GATED_MANUAL` 当成确认结果。

---

## TUI 全屏控制台

`hongling tui`（别名 `interactive`、`menu`、`-i`）启动纯 Ruby 全屏控制台。界面默认采用高对比深色猩红主题：近黑背景、象牙白正文、猩红强调色、方角面板与红色 `▸` 标题定位符、条码式品牌栏、`▰/▱` 分段进度与置信度条；可在设置页切换 5 套配色主题（见下文「设置页与配色主题」）。下面的截图由真实的 `Model` + `Renderer` 渲染帧（112×34，演示数据）经 `tools/carbon_render.py` 生成 Carbon 风格窗口，可用 `make preview` 复现。

### 新建被动调查

![TUI 扫描页（中文）](docs/assets/scan-zh.png)

左侧是调查表单：用户名/账号（必填）与带“（可选）”标记和“例如 …”占位提示的域名、邮箱、电话号码、马来西亚 IC、公司/机构、ASN；九个分类芯片可单独勾选；可切换中国/自定义平台、全球社交平台、NSFW 站点与仅离线缓存；底部是运行按钮。编辑输入框时实时显示输入内容与金色光标，长输入自动向左滚动。右侧显示范围与行动安全提示、工作区统计（缓存、历史运行、483 个全球站点、19 个中国/自定义平台、1,167 个工具、代理状态）与最近一次运行。

扫描开始后左侧自动切换为**本次调查摘要**（只列出真实填写的目标、已选分类、平台范围与实时/离线模式，不再显示容易误认成输入值的占位符）；右侧切换为实时进度卡片：猩红色 `▰/▱` 分段进度条与百分比、按界面语言显示的状态计数（已找到 / 受阻 / 未找到 / 错误）以及精简的实时发现流（站点名 + 状态，不再重复用户名）。

### 调查结果与人工核验

![TUI 结果页（中文）](docs/assets/results-zh.png)

结果页顶部是运行编号、种子、新增徽标与上一运行，以及按语言显示的状态计数与筛选器。**默认筛选为「已确认」（仅 FOUND）**，不会把 `GATED_MANUAL`（登录墙/反爬导致的受阻未判定状态，不是发现结果）或数百条 `NOT_FOUND`（站点返回 404/410、用户名未注册的正常否定结果）混进结果列表；按 `f` 依次切换 `已确认 → 受阻未判定 → 未找到 → 错误 → 已跳过 → 全部`（空筛选时仍可继续按 `f` 切走）。左侧结果列表用语义色区分状态；右侧详情展示状态、平台（内部来源统一显示为 `platform`，不再追加旧来源后缀）、链接、类型、置信度条、证据字段、最近动态（最新 5 条，含日期、标题、摘要与链接）与原始 HTTP 元数据；TUI 不再展示人工核验 dork 列表，自动关联的产品/品牌/域名/社交账号直接进入结果与图谱；员工线索（`employee_lead`）详情会显示基于姓名/公司/职位自动发现的后续公开档案与报道，并列出 Google / Bing / 百度 / 搜狗 / LinkedIn / GitHub / Google News 继续搜索入口。查看「受阻未判定」会明确说明该项未确认且工具不绕过访问控制，查看「未找到」会说明这是 404 否定结果而非请求失败；详情超过一屏时标题栏显示滚动位置（如 `profile · 8/42`）。`y` 复制当前主链接到剪贴板。结果页支持按 `/` 实时搜索（匹配平台、标题、目标、类型、分类、证据与最近动态，支持中文与多关键词，Enter 提交、Esc 取消或清除）、按 `s` 在默认 / 置信度 / 平台排序间循环、按 `e` 直接把当前运行导出为 Markdown + JSON 报告；搜索编辑期间边输入边过滤且保留状态筛选条件。

### 身份聚类与实体关系

![TUI 关系图页（中文）](docs/assets/graph-zh.png)

上方是**六边形关联图谱（Hexagon link chart）**：中心 `⬢` 是本次调查的用户名种子，外环 `⬡` 围绕最多 6 个代表性实体（Domain / Org / Repo / Profile / Subdomain / IP / ASN / Username / Phone），用 `─ │ ╱ ╲` 连线连接可见节点，并按节点类型着色；选中节点的连线以青色高亮。下方左侧显示身份聚类与高置信度跨实体线索，右侧显示当前选中节点的类型、ID、属性与关联关系（如 `→ HAS_PROFILE GitHub 90%`）。按 `↑↓` / `j k` 在六边形节点间切换选中（中心 → 外环），`PgUp/PgDn` 滚动节点详情。

### OSINT Framework 目录

![TUI 工具目录页（中文）](docs/assets/catalog-zh.png)

左侧 33 个一级分类与工具数，右侧显示当前分类的工具名称、定价标签、URL 与说明，`PgUp/PgDn` 滚动工具列表。

### 实时情报流（Live Feed）

![TUI 实时情报流（中文）](docs/assets/live-zh.png)

按 `7`（或 `Tab` 循环）打开赛博朋克风格的实时全球信号面板（配合设置页 `终端绿` / 其他主题效果更佳）。信号来自四个免密钥公开来源：**Google News RSS 全球头条**（world）、**Google News 网络安全检索**（cyber）、**Hacker News 首页**（tech）与 **USGS M2.5+ 地震**（quake），后台每 5 分钟自动刷新并复用本地 HTTP 缓存；`r` 可立即刷新，`o` 可在离线缓存与实时模式间切换（离线模式只显示缓存信号并提示如何恢复实时刷新）。宽屏左侧为**全球信号矩阵**：动画频谱条、频道计数进度条、来源在线状态；顶部为滚动头条 ticker（实时/同步中/暂停状态、UTC 时钟、下次刷新倒计时、当前/全部信号数）；右侧为实时信号列表与**信号详情**（频道徽标、来源、发布时间、标题、摘要、标签、链接与更新时间）。`↑↓` / `j k` / `PgUp/PgDn` / `Home/End` 移动与滚动，`f` 循环频道筛选（全部 / 全球 / 网络安全 / 科技 / 地震），`Space` 暂停/恢复自动刷新（暂停时保留当前列表与倒计时），`y` 或 `Enter` 复制选中信号链接。中等宽度自动切换为全宽上下堆叠，窄屏使用紧凑单栏；离线模式只显示缓存信号（缺失来源标为 `OFFLINE`），单个来源被限流或失败时仅标记为 `GATED` / `ERROR`，不影响其他来源，绝不绕过验证码或登录墙。

### 历史运行与导出

按 `4` 打开历史页：`↑↓` 选择运行，`Enter` 把该运行载入结果页（默认仍为「已确认」筛选），`e` 将 Markdown 与 JSON 报告导出到数据目录的 `reports/`。行式控制台（`--plain` 或非 TTY）同样提供最近报告、历史、关系图、目录搜索、站点清单与语言切换。

### 设置页与配色主题

按 `6` 打开设置页：`↑↓` 选择设置项，`Enter` 编辑/切换，`←→` 调整数值或循环配色主题，修改立即保存到 `config.yaml`。可配置界面语言、代理 URL、并发线程数、单主机速率、请求超时、默认包含 NSFW、中国/自定义平台开关、默认离线缓存，以及 5 套配色主题：`猩红行动`（默认）、`终端绿`、`琥珀屏`、`冰蓝`、`黑白`；Data directory 与 Config path 为只读展示。命令行等价操作：`hongling config set ui.theme matrix`。

### 按键说明

| 范围 | 按键 | 作用 |
| --- | --- | --- |
| 全局 | `Tab` / `Shift+Tab`、`1`–`7` | 切换页面（扫描、结果、关系图、历史、工具目录、设置、情报流） |
| 全局 | `?`、`q` / `Ctrl+C` | 打开快捷键帮助；退出（扫描中先请求取消） |
| 扫描表单（导航模式） | `↑↓`、`Enter`、`Space`、`←→`、`Ctrl+R` | 选择字段；进入编辑/切换开关/点击运行；在分类行用 `←→` 选分类、`Space` 勾选；`Ctrl+R` 直接运行；在文本字段上直接键入可进入编辑 |
| 编辑模式 | 字符、`Backspace`、`Delete`、`←→`、`Home/End`、`Enter`、`Esc` | 输入/删除文本；保存并退出；取消 |
| 扫描进行中 | `Esc` | 协作取消扫描；已发现的部分结果仍会保存为 `cancelled` 运行 |
| 结果页 | `↑↓` / `j k`、`PgUp/PgDn`、`f`、`/`、`s`、`e`、`y`、`Esc`、`Home/End` | 移动列表、滚动详情、循环筛选（已确认 → 受阻未判定 → 未找到 → 错误 → 已跳过 → 全部）、实时搜索（Enter 提交 / Esc 取消或清除）、切换排序（默认 / 置信度 / 平台）、导出 Markdown + JSON、复制链接、跳到首尾 |
| 关系图 | `↑↓` / `j k`、`Home/End`、`PgUp/PgDn` | 在六边形节点间切换选中；跳到首个/最后一个节点；滚动选中节点详情 |
| 历史页 | `↑↓`、`Enter`、`e` | 选择运行；在结果页打开该运行；导出 Markdown + JSON 到报告目录 |
| 工具目录 | `↑↓`、`PgUp/PgDn` | 切换分类、滚动工具列表 |
| 实时情报流 | `↑↓` / `j k`、`PgUp/PgDn`、`Home/End`、`f`、`r`、`o`、`Space`、`y` / `Enter` | 移动/滚动信号；循环频道筛选；立即刷新；切换离线缓存/实时模式；暂停/恢复自动刷新；复制选中信号链接 |
| 设置页 | `↑↓`、`Enter`、`←→`、`Space` | 选择设置；编辑代理、语言、主题或数值项；切换布尔项；修改立即保存到 `config.yaml` |

扫描表单里的「仅使用本地缓存（离线）」默认关闭；开启后不会发起任何实时请求，缺少缓存的站点/API 会返回 `ERROR`。TUI 会在开关开启时于表单内显示橙色警告，若本地缓存为空则直接阻止离线扫描并提示关闭开关；结果页会把离线缺失单独显示为琥珀色 `⊘ OFFLINE MISS` 计数与图标（而非满屏红色 `ERROR`），并在顶部说明这些请求因离线模式被跳过、不是站点或网络故障。关闭该开关后重新运行即可实时抓取。

TUI 会按窗口尺寸与当前页签动态选择布局：宽度 ≥ 96 列且高度 ≥ 28 行时使用完整双栏界面；72–95 列且高度 ≥ 28 行时使用精简页头（省略长副标题与冗长统计但保留全部 1–7 号页签），其中扫描、历史与工具目录保持双栏，结果、关系图与实时情报流自动切换为全宽上下堆叠（常见 76×57 手机终端上列表/详情、图谱/节点关系互不挤压）；更窄或更矮的窗口自动切换为单栏紧凑布局（两行紧凑标题栏、可滚动且保持焦点可见的表单，竖屏高度充足时在表单下方展示范围与工作区摘要卡；结果列表/详情动态分配高度、六边形图谱自动缩放、历史与目录单栏列表，最低 36×10 仍可操作）；更极端的极小窗口（< 36 列或 < 10 行）输出极简信息帧（品牌、当前页、模式、摘要、底部提示），不再出现“终端窗口过小”的硬性错误。

当标准输入/输出不是真实 TTY、传入 `--plain`，或环境变量 `NO_COLOR` 生效时，`hongling tui` 会退化为同一语言的行式控制台（扫描向导、查看最近报告、关系图、历史、OSINT Framework 搜索、站点清单、语言切换、帮助），同样可通过管道脚本驱动。

---

## CLI 命令行

除了全屏 TUI，红绫同时提供完整的非交互式命令行界面：可直接接入 shell 脚本、CI、cron 与管道，不需要 TTY；CLI 与 TUI 共用同一条流水线、范围守卫、SQLite 工作区、运行差异与报告导出，支持中文 / English 输出以及明确退出码（`0` 成功、`1` 运行时错误、`2` 用法 / 范围 / 种子错误、`130` 中断）。

![HongLing CLI 终端摘要（中文）](docs/assets/cli-scan-zh.png)

`hongling --help`（或 `make run`）会打印完整的命令列表、全局选项与快速开始示例：

![HongLing CLI 帮助与快速开始（中文）](docs/assets/cli-help-zh.png)

### 典型工作流

```bash
# 首次初始化：询问并保存界面语言（中文 / English）
hongling init

# 用户名 + 域名调查：启用中国平台与统一平台清单，导出 JSON 与 Markdown 报告
hongling scan --username blue --domain example.com --categories all --cn-social --output json,md

# 快速只检查 GitHub 与 GitLab（关闭中国平台处理器）
hongling scan --username blue --categories username --no-cn-social --sites GitHub,GitLab --output json,md

# 电话号码离线元数据：支持中国大陆手机号、座机与国际 E.164 号码
hongling scan --phone 13800138000 --categories phone_metadata --output json,md
hongling scan --phone "+44 20 7946 0958" --categories phone_metadata --output json,md

# 公司调查：LinkedIn 公开公司页、GitHub 公开成员、Wikidata、GLEIF 与官网团队页（免 Token）
hongling scan --company Stripe --categories company --output json,md

# 扫描后的历史简报、差异对比、关系图与离线自检
hongling history show "$(hongling history --json | ruby -rjson -e 'puts JSON.parse(STDIN.read).first["id"]')"
hongling history diff <run_id>
hongling graph <run_id> --format dot | dot -Tsvg > graph.svg
hongling doctor
```

一次 `hongling scan` 会依次输出：运行面板与 `FOUND / GATED_MANUAL / NOT_FOUND / ERROR` 状态徽章、“自上次运行以来的新增发现”（全新发现与 `GATED_MANUAL → FOUND` 升级）、`FOUND` 结果表、社交媒体最近 5 条公开动态、`GATED_MANUAL` 人工核验表、`ERROR` / `NOT_FOUND` / `SKIPPED` 汇总以及报告文件路径；`--output json,md,csv` 可同步落盘完整证据与人工核验 dork。完整的子命令与选项表见[命令行参考](#命令行参考)。

### 脚本与自动化

- **稳定退出码**：`0` 成功；`1` 运行时错误（如校验和、清单损坏）；`2` 用法 / 配置 / 范围 / 种子 / 分类错误；`130` 中断。
- **非交互友好**：非 TTY 或 `--quiet` 时不打印实时进度行，适合管道、CI 与 cron；响应默认写入本地 SQLite 缓存，可用 `--offline` 仅读缓存复现结果。
- **机器可读输出**：`hongling sites --json`、`hongling collectors --json`、`hongling history --json`、`hongling doctor --json` 与 `scan --output json` 提供稳定 JSON 字段，便于二次处理。
- **离线与可复现**：`--offline` 不打开任何套接字，`--refresh` 忽略未过期缓存；电话号码元数据与最近动态采集失败时保持主结果稳定。
- **与 MCP 联动**：`hongling mcp` 通过 stdio 暴露 8 个工具、7 个资源与 3 个提示词，供 LLM 客户端调用同一套调查能力（见 [MCP](#mcp-llm-集成)）。

---

## 文档站

在线文档（纯静态 HTML / CSS / JavaScript，部署在 GitHub Pages）：
<https://www.ctkqiang.xin/HongLing/>

英文文档：<https://www.ctkqiang.xin/HongLing/en/>

站点以近黑与猩红主色呈现红绫的功能特性、TUI 画廊、CLI 终端摘要、六阶段流水线、安装方式与支持/捐赠入口，包含滚动显现、数字递增、关键词滚动条、标签页切换、截图灯箱、命令复制与移动端导航等交互；不依赖前端构建工具或外部 CDN。源码在 [`docs/`](docs/)，本地预览：

```bash
python3 -m http.server 8000 -d docs
# 打开 http://localhost:8000/ （英文版 http://localhost:8000/en/）
```

推送到 `main` 且改动涉及 `docs/**` 时，`.github/workflows/pages.yml` 会自动上传并部署 `docs/` 目录；首次启用需在仓库 **Settings → Pages** 将 **Source** 设为 **GitHub Actions**。默认分支上的 `.gitlab-ci.yml` `pages` 作业也会把 `docs/` 复制为 `public/` 发布到 GitLab Pages。站点与 README 共用 `docs/assets/` 下的真实 TUI/CLI 截图与帮助截图，可用 `make preview` 重新生成 Carbon 风格终端截图。详见 [`docs/README.md`](docs/README.md)。

---

## 安装

**环境要求**：Ruby `>= 3.2`（在 Ruby 3.4 / 4.0 上开发与测试）、RubyGems、Bundler；运行时依赖 `sqlite3`、`csv`、`socksify`、`tty-reader`、`tty-screen`、`tty-cursor`。Linux 上安装 `sqlite3` gem 时可能需要编译工具链（`build-essential`、`libsqlite3-dev`），Windows/macOS 通常直接使用预编译包。

### 从源码安装（本地验证方式）

```bash
git clone https://github.com/ctkqiang/HongLing.git
cd HongLing
make setup          # 安装 Ruby 依赖（bundle install）并启用仓库内置 Git hooks
bundle exec ruby -Ilib exe/hongling --help
# 或者构建并安装本地 gem 到当前 Ruby 环境
make install
hongling --help
# 也可以手动构建后安装
make build
gem install ./hongling-0.2.0.gem
```

### RubyGems（`gem install`）

```bash
gem install hongling
hongling init
```

发布流水线 `.github/workflows/release.yml` 会在推送 `v*` 标签后（或由 `main` 分支自动打标作业通过 `workflow_dispatch` 触发后）运行测试、构建 gem、在配置了 `RUBYGEMS_API_KEY` 时执行 `gem push`，并创建附带 `.gem`、`.deb` 与跨平台二进制和 `SHA256SUMS` 的 GitHub Release；GitLab 与 Gitee 发行版随后镜像同一份跨平台资产。`main` 分支 push 的测试矩阵与 `.deb` 构建全部通过后，`ci.yml` 的 `auto-tag` 作业会读取 `lib/hongling/version.rb`：若对应的 `vX.Y.Z` 标签尚不存在则自动创建并推送附注标签且触发 `release.yml`，已存在则跳过；不需要额外 PAT。

### 预编译二进制（GitHub / GitLab / Gitee Releases）

推送 `v*` 标签后，GitHub Release、GitLab Release 与 Gitee Release 都会附带 **自包含跨平台二进制**（使用 [Tebako](https://tebako.org/) 打包，内置 Ruby 3.3.14 运行时、SQLite 驱动与全部依赖，无需安装 Ruby/Bundler）：

| 平台 | 资产文件名示例 |
| --- | --- |
| Linux x86_64 (glibc) | `hongling-0.2.0-linux-x86_64` |
| Linux arm64 (glibc) | `hongling-0.2.0-linux-arm64` |
| macOS Apple Silicon | `hongling-0.2.0-macos-arm64` |
| macOS Intel | `hongling-0.2.0-macos-x86_64` |
| Windows x86_64 | `hongling-0.2.0-windows-x86_64.exe` |

```bash
# Linux / macOS：下载后加执行权限并直接运行（CLI / TUI / MCP 均可使用）
chmod +x hongling-0.2.0-linux-x86_64
./hongling-0.2.0-linux-x86_64 --help

# macOS
xattr -dr com.apple.quarantine ./hongling-0.2.0-macos-arm64 2>/dev/null || true
./hongling-0.2.0-macos-arm64 --help
```

```powershell
# Windows PowerShell
.\hongling-0.2.0-windows-x86_64.exe --help
```

- **GitHub Release**：`binaries` 矩阵在 Linux x86_64 / Linux arm64 / macOS x86_64 / macOS arm64 / Windows x86_64 五个 Runner 上分别用 Tebako 原生构建并执行二进制冒烟测试（版本、帮助、离线 `phone_metadata` 扫描与 JSON 导出），随后与 gem、`.deb` 一起上传，并发布 `SHA256SUMS`。
- **GitLab Release**：GitLab.com 共享 Runner 不提供 macOS/Windows/ARM64 原生环境，因此 `build:binary:linux-x86_64` 在 GitLab 上原生构建并冒烟测试 Linux x86_64 二进制；`release:gitlab` 汇总本地 gem、`.deb`、Linux 二进制，并等待/下载**同一 `v*` 标签 GitHub Release** 的其余四个平台二进制（最多等待 15 分钟），生成 `SHA256SUMS`、上传到 GitLab Generic Package Registry，并创建附带全部资产的 GitLab Release 链接。发布时请把同一标签同时推送到 GitHub 和 GitLab；可用 GitLab CI 变量 `GITHUB_RELEASE_REPO` 覆盖 GitHub 仓库（默认 `ctkqiang/HongLing`）。
- **Gitee Release**：`.github/workflows/release.yml` 的 `gitee` 作业在 GitHub Release 完成后，使用仓库 Secret `GITEE_TOKEN`（Gitee 私人令牌，至少具备 `projects` 权限）把全部资产同步到 Gitee 发行版（<https://gitee.com/ctkqiang/hongling/releases>，可用仓库变量 `GITEE_REPO` 覆盖默认仓库）。受 Gitee 单附件 100MB 限制，五个平台二进制统一 gzip 压缩为 `hongling-<target>.gz`，gem/deb 为 `hongling.gem`/`hongling.deb`，并生成对应 `SHA256SUMS`（下载后 `gzip -d <文件名>.gz` 再 `chmod +x`）；未配置 `GITEE_TOKEN` 时该作业跳过并输出提示，不影响其他平台。回填已有版本可在 GitHub Actions 手动运行 **Sync Releases (GitLab & Gitee)** 或旧的 **Gitee Release Sync** 工作流（如输入 `v0.2.0`）。Gitee 上传附件同时携带 `Authorization: Bearer` 与 multipart `access_token` 表单字段，并对单文件上传做重试与 60 分钟作业超时保护。仓库同时提供 `.workflow/release.yml` Gitee Go 原生流水线作为备选（开通 Gitee Go 并启用后由 `release@gitee` 插件创建发行版，无需 token）。配置步骤、附件清单与本地 `--dry-run` 说明见 [`packaging/gitee/README.md`](packaging/gitee/README.md)。
- 标签必须与 `lib/hongling/version.rb` 一致（`v0.2.0` ↔ `0.2.0`），各平台的 release 作业都会提前校验；二进制未做 OpenPGP 签名，请用发布页的 `SHA256SUMS` 校验完整性。打包脚本、本机构建与冒烟测试说明见 [`packaging/binary/README.md`](packaging/binary/README.md)。

### Homebrew（macOS / Linuxbrew）

仓库提供 [`Formula/hongling.rb`](Formula/hongling.rb)。Release 工作流会在打 tag 后把源码包 `sha256` 写入公式；维护者把公式放入 `ctkqiang/homebrew-tap` 后即可：

```bash
brew tap ctkqiang/tap
brew install hongling
```

在首次发布前，若已把占位校验和替换为真实 `sha256`，也可以直接 `brew install --build-from-source ./Formula/hongling.rb`。公式依赖 `ruby`，通过 `gem build` 与 `gem install --install-dir libexec` 安装并生成包装脚本。

### Debian / Ubuntu（`apt` 安装 `.deb`）

```bash
sudo apt-get install -y ruby ruby-bundler dpkg-dev   # 构建依赖
bash packaging/debian/build.sh                        # 生成 dist/hongling_0.2.0_all.deb
sudo apt install ./dist/hongling_0.2.0_all.deb
hongling init
```

脚本在目标发行版上把运行时 gem 安装到 `/usr/lib/hongling/vendor/bundle`，`/usr/bin/hongling` 通过 Bundler 启动。GitHub Release 工作流会在 Ubuntu 上自动构建并附带 `.deb`。细节见 [`packaging/debian/README.md`](packaging/debian/README.md)。

### Windows（Chocolatey）

[`packaging/chocolatey`](packaging/chocolatey) 提供 `hongling.nuspec`、`chocolateyinstall.ps1` 与卸载脚本：依赖 `ruby` 包，先执行 `choco install ruby`，再通过 RubyGems 安装 `hongling` 并创建 `hongling` 垫片。

```powershell
choco install ruby
choco pack packaging/chocolatey/hongling.nuspec
choco install hongling -s . --version 0.2.0
# 社区仓库上架后可直接：choco install hongling
```

包作者需在发布新版本时更新 `hongling.nuspec` 与 `chocolateyinstall.ps1` 中的版本号并推送到 Chocolatey Community Repository。

### Android / Termux

```bash
pkg install git ruby
git clone https://github.com/ctkqiang/HongLing.git
cd HongLing
bash packaging/termux/install.sh
# 或远程安装已发布版本：gem install hongling
```

Termux 脚本会安装 `ruby sqlite libffi clang make pkg-config`，然后从当前源码构建或从 RubyGems 安装。Termux 默认终端支持真彩色 TUI。

---

## 快速开始

```bash
# 1. 首次初始化：询问并保存界面语言（中文 / English）
hongling init

# 2. 启动全屏 TUI（推荐）
hongling tui

# 3. 或直接运行一次用户名 + 域名调查，同时启用中国平台与全球站点规则
hongling scan --username blue --domain example.com --categories all --cn-social --output json,md

# 4. 仅快速排查用户名（只检查 GitHub 与 GitLab，关闭中国模块）
hongling scan --username blue --categories username --no-cn-social --sites GitHub,GitLab --output json,md

# 5. 电话号码离线元数据（中国大陆手机号、座机或国际 E.164 号码）
hongling scan --phone 13800138000 --categories phone_metadata --output json,md
hongling scan --phone "+44 20 7946 0958" --categories phone_metadata --output json,md

# 6. 马来西亚公开记录（离线 MyKad/SSM 与公开页面查询；受门禁时输出 GATED_MANUAL）
hongling scan --ic 900808011235 --categories malaysia --output json,md
hongling scan --org 202001012345 --categories malaysia --output json,md

# 7. 公司与员工调查（LinkedIn 公开公司页、GitHub 公开成员、Wikidata、GLEIF、官网与人工员工搜索）
hongling scan --company Stripe --categories company --output json,md

# 8. 查看最近一次运行的终端简报、差异与关系图
hongling history show "$(hongling history --json | ruby -rjson -e 'puts JSON.parse(STDIN.read).first["id"]')"
hongling history diff <run_id>
hongling graph <run_id> --format dot | dot -Tsvg > graph.svg
```

扫描结束时终端会打印分组摘要：顶部是运行面板与状态徽章，随后依次是“自上次运行以来的新增发现”（全新发现、`GATED_MANUAL → FOUND` 升级、降级或消失）、`FOUND` 表、社交媒体最近动态（如本次确认的档案含有公开动态，每平台最多 5 条）、`GATED_MANUAL` 表（含主要原因与主人工链接）、`ERROR` 表、`SKIPPED` / `NOT_FOUND` 紧凑网格，以及报告文件路径。完整的人工核验 dork 链接在 Markdown 与 JSON 报告中。

---

## 语言与首次运行

- **首次交互运行**（裸 `hongling`、`hongling tui`、`hongling scan ...` 等）：若 `config.yaml` 中没有 `language`，会显示双语的“首次运行设置 / First-run setup”提示，接受 `1`/`2` 或 `中文`/`en` 等写法，并将选择以 `0600` 权限保存到 `config.yaml`。
- **之后每次运行**：直接读取保存的语言，不再询问；CLI 输出、帮助、错误提示、TUI、终端报告标题与 Markdown 简报全部使用该语言（状态名与字段名保持规范英文值，便于跨语言与机器解析）。
- **显式覆盖**：`hongling --lang en ...` 只覆盖本次运行；`hongling init --lang zh` 或 `hongling config set language en` 持久化修改；TUI 设置页第一项 `Enter` / `←→` 即时切换并保存。
- **非交互环境**（管道、CI、定时任务）：不会阻塞等待输入，也不会自动写配置；按 `HONGLING_LANG` → `LC_ALL` → `LC_MESSAGES` → `LANG` 推断，中文区域设置使用中文，其余回退英文。
- **配置路径**：默认 `~/.config/hongling/config.yaml`（Windows 为 `%APPDATA%\hongling\config.yaml`），可用 `--config` 或 `HONGLING_CONFIG` 指定；数据目录优先 `--data-dir` / `HONGLING_DATA_DIR`，否则为配置目录下一层的 `data/`。

---

## 命令行参考

全局选项可放在命令前或命令后：

| 选项 | 说明 |
| --- | --- |
| `--config FILE` | 指定 `config.yaml`（环境变量 `HONGLING_CONFIG`） |
| `--data-dir DIR` | SQLite 与报告的存放目录（环境变量 `HONGLING_DATA_DIR`） |
| `--lang zh\|en` | 仅本次运行覆盖语言 |
| `--timeout N` | 覆盖 `network.timeout`（秒） |
| `--color` / `--no-color` | 强制启用/关闭 ANSI 颜色（遵循 `NO_COLOR`、`TERM=dumb`、管道自动去色） |
| `-i`, `--interactive` | 启动交互控制台（`tui` 别名） |
| `-v`, `--version` / `-h`, `--help` | 版本 / 帮助 |

| 命令 | 作用 |
| --- | --- |
| `hongling init [--lang zh\|en]` | 首次设置并持久化界面语言 |
| `hongling scan [选项]` | 运行被动调查流水线，写出报告并打印终端摘要 |
| `hongling tui [--plain]` | 全屏 TUI；非 TTY 或 `--plain` 时退化为行式控制台 |
| `hongling sites [--global\|--cn] [--search 词] [--limit N] [--json]` | 查看统一平台清单（483 个全球规则与已启用的中国/自定义平台处理器） |
| `hongling catalog [list \| show <分类> \| search <词>] [--limit N] [--json]` | 离线浏览/搜索 OSINT Framework 目录 |
| `hongling history [list \| show <run_id> \| diff <run_id> [基准]] [--limit N] [--json]` | 历史运行列表、详情简报与差异对比 |
| `hongling graph [<run_id>] [--format text\|dot\|json]` | 输出实体-关系图（文本表格、Graphviz DOT 或 JSON） |
| `hongling collectors [--json]` | 列出内置、平台、社交与声明式收集器及清单规模 |
| `hongling config <path\|show\|get\|set\|keys>` | 查看或修改持久化配置 |
| `hongling db <path\|stats\|reset --yes>` | 查看或重置本地工作区 |
| `hongling doctor [--json]` | 离线环境自检（配置、数据目录、数据库完整性、清单、目录、收集器、代理） |
| `hongling mcp [--help]` | 在 stdin/stdout 上运行 stdio Model Context Protocol 服务器，供 LLM 客户端调用工具、资源与提示词 |
| `hongling help [<命令>]` | 总帮助或子命令帮助 |

### `hongling scan` 主要选项

| 选项 | 说明 |
| --- | --- |
| `--username` / `--domain` / `--email` / `--phone` / `--ic` / `--org` / `--company` / `--asn` | 调查种子，可组合提供；提供邮箱时会自动推导域名（免费邮箱域名不会继续做域名/DNS 扩展）；`--phone` 接受中国大陆手机号/座机或国际 E.164 并规范化为 `+86…` / `+…`；`--ic` 接受 12 位马来西亚 MyKad 号码（可含连字符）；`--org` 可用于机构名、姓名、SSM 注册号或公司名称；`--company` 是 `--org` 的别名，配合 `--categories company` 查询公司公开档案与员工线索 |
| `--categories LIST` | `all` 或 `username, domain_dns, ip_infra, archives, public_code, email_metadata, phone_metadata, malaysia, company` 的组合 |
| `--cn-social` / `--no-cn-social` | 启用/关闭中国与自定义平台处理器（默认读取配置，默认开启） |
| `--global-social` / `--no-global-social` | 启用/关闭统一平台清单 `platforms.yaml` 的全球站点检查 |
| `--include-nsfw` | 包含清单中 `isNSFW: true` 的站点（默认排除） |
| `--proxy URL` | `http://`、`https://`、`socks5://` 或 `socks5h://` |
| `--output json,md,csv` | 报告格式，`none` 表示不写文件；默认读取 `output.formats`（`md,json`） |
| `--out-dir DIR` | 报告输出目录，默认 `<数据目录>/reports` |
| `--offline` / `--refresh`（`--no-cache`） | 仅读缓存 / 忽略未过期缓存重新请求 |
| `--platforms-file PATH` | 指定统一平台清单（`platforms.yaml` / JSON），与内置清单按 `id` 深度合并 |
| `--sites-file PATH` | 兼容旧版 JSON/YAML 站点清单（设置后替代平台清单的全球部分） |
| `--sites LIST` | 只用名称或 URL 包含给定子串的全球站点（如 `GitHub,GitLab`） |
| `--collectors-dir DIR` | 声明式收集器目录 |
| `--workers N` / `--timeout SEC` / `--rps RATE` | 覆盖并发线程数、请求超时、单主机速率 |
| `--allow-domain` / `--deny-domain` / `--allow-username` / `--deny-username` / `--allow-asn` / `--deny-asn` | 追加范围规则（可重复） |
| `--quiet` / `--no-progress` | 关闭 TTY 实时进度行 |

退出码：`0` 成功；`1` 运行时错误（如校验和、清单损坏）；`2` 用法/配置/范围/种子/分类错误；`130` 中断。

结构化 JSON 输出字段：`sites --json` 使用 `platform_handlers`（已启用平台处理器），`collectors --json` 使用 `platform_handlers_count`，`doctor --json` 的处理器检查名称为 `platform_handlers`；MCP 工具对应参数为 `platform_handlers` / `global_platforms`（旧参数 `cn_social` / `global_social` 仍兼容）。

---

## 数据源与收集器

### 一级分类与内置收集器（46 个，OTX 可选时 47 个）

| 分类 | 收集器 | 来源与说明 |
| --- | --- | --- |
| `username` | `cn_weibo`、`cn_wechat`、`cn_xiaohongshu`、`cn_douyin`、`cn_bilibili`、`cn_zhihu`、`cn_tieba`、`cn_juejin`、`cn_csdn`、`cn_gitee`、`cn_v2ex`、`cn_cnblogs`、`cn_douban`、`cn_ximalaya`、`cn_kuaishou`、`cn_toutiao`、`cn_baijiahao`、`cn_segmentfault`、`cn_oschina` | 19 个中国平台处理器，详见下一节 |
| `username` | `social:<站点名>` × 483 | 由 `Social::Checker` 根据 `platforms.yaml` 展开的并发任务（482 个公开档案站点规则 + `manual_gated` 的 Facebook；排除 NSFW，可在启用中国模块时跳过与 `cn_gitee` 重复的 Gitee 站点） |
| `domain_dns` | `rdap` | `rdap.org/domain/{domain}`：注册商、状态、事件、NS、DNSSEC |
| `domain_dns` | `dns_records` | 公共 DNS：A、AAAA、NS、CNAME、SOA、CAA（逐条结果、稳定 slug） |
| `domain_dns` | `crt_sh` | `crt.sh` 证书透明日志：唯一子域名、证书数量、签发者、有效期范围 |
| `domain_dns` | `hackertarget_hostsearch` | HackerTarget 免密钥被动主机/IP 观测，配额耗尽时 `GATED_MANUAL` |
| `domain_dns` | `otx_passive_dns`（可选） | 仅 `enrichment.otx_enabled=true` 时注册；缺少 `OTX_API_KEY` 时输出 `GATED_MANUAL` 且不发请求 |
| `ip_infra` | `ip_infra` | IP：RDAP（`rdap.org`，失败回退 ARIN）+ `ipwho.is`（回退 `ipinfo.io`）+ 托管标签；ASN：RDAP autnum + HackerTarget 前缀列表 |
| `archives` | `wayback` | Wayback Machine CDX：状态 200 快照、UTC 时间戳、回放链接 |
| `public_code` | `github` | 公开档案 + 最近更新的公开仓库 + 最近 5 条公开事件动态（可选 `GITHUB_TOKEN` 提高配额，不泄露到证据） |
| `public_code` | `gitlab` | 精确用户名匹配 + 公开项目 |
| `public_code` | `gitee_repos` | Gitee 公开仓库（档案由 `cn_gitee` 负责，共享响应缓存） |
| `public_code` | `npm`、`crates_io`、`dockerhub` | npm 维护者搜索、crates.io 用户接口、Docker Hub v2 用户接口 |
| `public_code` | `github_org` | `--org` 种子对应的 GitHub 组织档案 |
| `email_metadata` | `email_dns` | MX、SPF、DMARC、其余 TXT，识别 Google Workspace、Microsoft 365、腾讯企业邮、网易、阿里、飞书、Zoho、Proton、Cloudflare 等 |
| `email_metadata` | `email_format` | 识别已知邮箱命名模式并给出候选格式；只输出 `GATED_MANUAL` 搜索 dork，从不做 SMTP 探测 |
| `email_metadata` | `breach_check` | Have I Been Pwned v3 钩子；未配置 `HIBP_API_KEY` 时 `GATED_MANUAL` 并提示人工入口 |
| `email_metadata` | `gravatar` | 通过邮箱 MD5 查询公开 Gravatar 档案，提取关联账号与平台 |
| `phone_metadata` | `phone_intel` | 纯离线 E.164 规范化与元数据：国家/地区、国际区号、中国大陆运营商/号段、座机区号与城市、号码类型；生成被动人工搜索链接（OSINT Framework 的 `Telephone Numbers` 分类会自动映射为下一步线索），不发起任何网络请求 |
| `malaysia` | `my_mykad` | 纯离线解析马来西亚 MyKad（12 位 IC）：出生日期、州属/联邦直辖区、性别与序号；不查询任何政府数据库 |
| `malaysia` | `my_ssm` | 纯离线解析 12 位 SSM 注册号并推导本地/外国公司、商业实体、LLP 等实体类型；非 12 位输入自动跳过 |
| `malaysia` | `my_semak_mule` | PDRM Semak Mule 公开查询接口（免 API Key）：电话种子自动尝试马来西亚本地前导 0 与国际格式查询 `telefon`，机构种子查询 `namasyarikat`，解析公开记录条数与表格行；非 JSON/门禁时降级 `GATED_MANUAL` |
| `malaysia` | `my_sspi` | 马来西亚移民局 SSPI 公开页面 IC 状态查询；解析 `lblStatuscode`，遇到挑战/改版降级为 `GATED_MANUAL` |
| `malaysia` | `my_sprm` | SPRM 公开腐败罪犯数据库页面查询（按 IC 或脱敏前缀匹配）；页面不可用时 `GATED_MANUAL` |
| `malaysia` | `my_wanted` | PDRM/RMP 公开通缉名单页面查询；页面 404 或改版时 `GATED_MANUAL`，不伪造命中 |
| `malaysia` | `my_ecourt` | 马来西亚 E-Judgment 公开法庭案件检索（按 `--org` 姓名或机构名）；响应结构不匹配时 `GATED_MANUAL` |
| `malaysia` | `my_company` | 马来西亚公开商业目录按机构名检索；页面未服务端渲染或改版时 `GATED_MANUAL` |
| `malaysia` | `my_bnm` | 马来西亚国家银行金融消费者警示名单查询；Cloudflare 挑战或表格缺失时 `GATED_MANUAL` |
| `company` | `company_linkedin` | LinkedIn 访客态公开公司页：JSON-LD 公司档案（简介、官网、员工数、行业、规模、成立年份、总部）与 “Employees at …” 成员；自动读取成员公开档案（当前公司、地点、职位、关注者、教育）及同公司推荐卡片，自动扩充员工线索；404/authwall/429/999 降级为 `GATED_MANUAL` |
| `company` | `company_github` | 免密钥 GitHub 公开接口：按公司名搜索组织、读取组织档案与最多 30 个公开组织成员（工程师/维护者线索）；限流时 `GATED_MANUAL`（可选 `GITHUB_TOKEN` 仅提高配额） |
| `company` | `company_wikidata` | Wikidata 公开实体：官网、LinkedIn/GitHub/X 账号、员工数、成立时间、总部、行业、母公司/子公司与创始人/CEO/董事线索，并通过 SPARQL 雇主声明（P108）补充知名员工/前员工线索；同名人物不会被误报为公司 |
| `company` | `company_gleif` | GLEIF 全球 LEI 法人标识注册库：法定名称、司法辖区、注册号、登记状态与地址；按公司名词元过滤无关全文命中 |
| `company` | `company_website` | 公司官网（`--domain`、域名型 `--org`、Wikidata 官网声明，或按公司名生成候选域名并抓取公开首页验证标题/Organization 名称）：Organization 元数据、公开邮箱/电话/地址、团队/管理层页面（首页链接、sitemap.xml 或常见路径探测）中的 JSON-LD、微数据、嵌入 JSON 与 HTML 团队卡片人物；官网未知或页面受阻时 `GATED_MANUAL` |
| `company` | `company_uk_companies_house` | 英国 Companies House 公开登记册：按公司名搜索并排序匹配公司，读取 officers 页面解析董事/秘书姓名、角色、任命/辞任日期、国籍、职业与居住地；页面受阻时 `GATED_MANUAL` |
| `company` | `company_google` | 免 API Key 的 Google 公开检查：Google 公开网页搜索结果可解析时自动提取 LinkedIn 员工档案与网页结果；读取官方 Google News RSS 输出公司媒体报道（标题、来源、日期与链接）；全部受阻时 `GATED_MANUAL` 并给出 Google 搜索 dork |
| `company` | `company_attack_surface` | 免令牌 FOFA/Shodan 类外部资产检查：HackerTarget + crt.sh 发现子域名、DNS 解析 IP、urlscan.io 公开搜索获取 URL/页面/IP/ASN/服务器指纹，并对公网 IP 查询 Shodan InternetDB 免密钥端点获取开放端口、CPE、标签与漏洞编号；结果汇总为 `attack_surface`、逐 IP `host_exposure` 与逐扫描 `web_asset` |
| `company` | `company_relations` | 从官网自动抽取产品/品牌/关联机构（JSON-LD Product/Brand/Service/Organization 关系、内部产品链接锚文本+slug 匹配、文字中的机构全称与缩写如 `Global Entrepreneur Xchange (GEX)`）、官方社交账号、官方子域名；对官网直链或按实体名称生成的外部候选域名抓取首页验证（公司名出现/回链官网/标题与缩写匹配）后输出 `brand_entity`、`related_domain`、`social_profile` 并连入图谱；不硬编码任何公司、产品或域名 |

**马来西亚公开记录规则**：`--ic` / MCP `ic` / TUI 的“IC”字段必须为 12 位数字（可含连字符）；`my_mykad` 与 `my_ssm` 全程离线，其余收集器只访问公开页面或公开接口。Semak Mule 直接抓取官网公开查询接口（无需 API Key），电话种子自动匹配本地前导 0 格式与国际格式，机构种子查询公司名称分类；所有公开页面遇到验证码、Cloudflare、403/429、404 改版或无法解析的结构时统一返回 `GATED_MANUAL`，绝不尝试绕过。行业目录、BNM 名单与法庭检索的命中结果仍需人工在官方来源复核。

**公司调查规则**：`--company NAME` 是 `--org` 的别名；也可用 `--org`、TUI 的“公司/机构”字段或 MCP 的 `company` / `org` 参数，配合 `--categories company` 运行。全部 9 个收集器都只访问免密钥公开页面或公开接口，不需要任何 API Token。Google 使用公开网页搜索与官方 Google News RSS（无 API Key，遇 JS/consent/验证码不绕过）；外部资产检查使用 HackerTarget、crt.sh、urlscan.io 与 Shodan InternetDB 免密钥官方端点，不进行端口扫描或漏洞利用。LinkedIn 自动读取访客态公司页成员、成员公开档案及同公司推荐卡片（不是完整员工名册；完整 People 标签页需登录，本工具不自动化登录）；GitHub 组织成员是用户主动公开的成员；Wikidata P108 雇主声明可能包含前员工；公司官网人物来自公开团队页面的 JSON-LD/微数据/嵌入 JSON/HTML 卡片；Companies House 只列出法定董事/秘书。所有 `employee_lead` 都属于“公开员工线索”而非完整员工名单，图谱以 `RELATED_TO(public_employee_lead)` 连接到种子 Org，需要人工核验当前职位。`company_relations` 会把产品/品牌/关联机构建立为带 `entity_role=brand_or_product` 属性的 Org 节点、把经验证的相关域名/子域名建立为 Domain 节点、把官方社交账号建立为 Profile 节点，并分别以 `RELATED_TO`（product/brand/joint_venture 等关系）、`related_domain`/`official_subdomain`、`official_social_account` 连接到种子公司；例如搜索公司名时会自动发现并关联其官网导航/文本中的产品品牌与独立产品站点、关联机构缩写、官方社交账号与子域名，不依赖任何硬编码映射。首轮发现 `employee_lead` 后流水线会自动进入 `person_followup` 阶段（默认最多 5 条，`scan.max_employee_followups` 可调整，设为 0 关闭）：按姓名精确匹配 GitHub 公开用户档案、按“姓名 + 公司”检索 Google News RSS 公开报道，并输出 `person_profile` / `person_media_mention` 结果与图谱边 `public_person_profile` / `possible_same_person`。

**电话号码规则**：`--phone` / MCP `phone` / TUI/行式向导的“电话号码”字段都会先经 `Services::PhoneNumber.normalize` 校验并写入 E.164。中国大陆手机号识别中国移动、中国联通、中国电信、中国广电与虚拟运营商号段；座机识别北京（010）、上海（021）、广州（020）、深圳（0755）等 40 个主要城市区号；国际号码按 205 个主区号识别国家/地区与 ISO2。未知区号、长度不符或含多余字符的输入会直接作为种子校验错误拒绝（CLI 退出码 2）；离线元数据不包含机主姓名或实名信息。

**社交媒体最近 5 条公开动态**：已确认档案会尝试补充 `evidence.recent_posts`（最多 5 条），来源均为公开 JSON 端点：GitHub `/users/{login}/events/public`（Push/Star/Fork/Issue/PR/Release 等事件）、微博 `m.weibo.cn` 公开时间线卡片、哔哩哔哩公开投稿列表（按发布时间倒序）、Hacker News Algolia `search_by_date?tags=author_{username}`、Reddit `user/{username}/submitted.json`。每条包含 `platform`、`type`、`title`、`summary`、`url`、`published_at` 与可选 `stats`；仅作用于 `FOUND` 的社交档案，`GATED_MANUAL`/`NOT_FOUND`/`ERROR` 不会触发额外抓取。

### 统一平台清单 `data/platforms.yaml`（声明式规则）

- `data/platforms.yaml` 是运行时唯一的平台声明文件（2026-12-20 快照）：共 **502** 个条目，其中 **483** 个全球规则（**482** 个公开档案站点规则 + `manual_gated: true` 的 Facebook）、**19** 个中国平台处理器。全球规则保持 **19** 个 NSFW、**328** 个 `status_code`、**127** 个 `message`、**27** 个 `response_url`、**52** 个 `urlProbe`、**3** 个 POST JSON 请求体的统计；内置 `regexCheck` 在当前 Ruby 下全部可编译（0 个异常）。
- 每个平台条目可声明：`id`、`name`、`group`（`global` / `cn_social` / `custom`）、`enabled`、`url`（全球站点用 `{}` 或 `{username}`）、`url_main`、`probe_url`、`search_url`（如 Facebook 的 `https://www.facebook.com/search/people/?q={query}`）、`dorks`（`engine` + `label` + `url` 或 `query`）、`error_type`、`error_msg` / `error_code`、`regex`、`nsfw`、`manual_gated` 等。中国平台另有 `handler`、`strategy`、`urls`、`markers`、`http`、`api` 与 `dorks` 模板（占位符 `{handle}`、`{handle_enc}` / `{query}`、`{handle_path}`、`{uid}`、`{user_id}` 等，见文件顶部注释）。
- **用户覆盖与扩展**：把只含改动条目的 YAML 放到配置目录的 `platforms.yaml`（通常为 `~/.config/hongling/platforms.yaml`），或在 `config.yaml` 设置 `platforms_file` / 命令行传 `--platforms-file PATH`。相同 `id` 按字段深度合并（数组整体替换，只改 `search_url` 不会丢掉其它字段），新 `id` 追加，`enabled: false` 停用；解析失败会给出明确的 `ManifestError`（重复 `id`、缺少 `id`、YAML 语法错误等），`hongling doctor` 与 `hongling sites` 可立即验证。配置目录下的文件会被自动发现，显式 `platforms_file` 存在时只使用显式文件。
- **无需改代码新增平台**：`group: global` 的新条目作为全球站点进入并发检查；`group: cn_social` / `custom` 且没有专用 `handler` 的新条目由 `GenericPlatform` 按 `strategy` 执行：`link_only`（零请求，生成带 URL/search_url 与 dorks 的 `GATED_MANUAL`）、`web_probe`（公开页面探测，按 HTTP 状态与 `markers` 判定 FOUND / GATED_MANUAL / NOT_FOUND）或 `api_json`（公开 JSON 接口，按 `code`、`api.not_found_codes`、`api.gated_codes`、`api.require_field` 判定）。`group: custom` 的平台在 username 分类下常规运行；`cn_social` 平台受 `--cn-social` / `--no-cn-social` 开关控制。
- `data/sites.json` 保留为 2026-12-20 的全球站点规则原始快照与许可凭证，仅由维护者脚本 `ruby tools/build_platforms_yaml.rb` 用于重建 `platforms.yaml` 的全球站点部分；运行时不再读取它。

示例 `~/.config/hongling/platforms.yaml`：

```yaml
platforms:
  # 覆盖 Facebook 的 URL / 搜索链接与 dorks（其余字段自动继承内置定义）
  - id: facebook
    url: "https://www.facebook.com/{username}"
    search_url: "https://www.facebook.com/search/people/?q={query}"
    dorks:
      - engine: google
        label: "Google"
        query: 'site:facebook.com "{username}"'
  # 停用某个内置平台
  - id: github
    enabled: false
  # 新增全球站点：manual_gated 不发起探测，直接给出搜索入口与 dorks
  - id: threads
    name: Threads
    group: global
    url: "https://www.threads.net/@{}"
    url_main: "https://www.threads.net/"
    error_type: [gated]
    manual_gated: true
    search_url: "https://www.threads.net/search?q={query}"
  # 新增中国/自定义平台（无专用 handler 时由 GenericPlatform 执行）
  - id: example_forum
    name: Example Forum
    group: cn_social
    strategy: web_probe
    display_name: "Example Forum 示例论坛"
    handle_note: "username"
    urls:
      profile: "https://forum.example.cn/u/{handle_path}"
      search: "https://forum.example.cn/search?q={query}"
    markers:
      not_found: ["用户不存在"]
      gate: ["请登录"]
      profile: ["user-profile"]
    dorks:
      - engine: baidu
        label: "百度"
        query: 'site:forum.example.cn "{username}"'
```
- 支持的判定：`status_code`（含 `errorCode` 列表）、`message`（`errorMsg` 字符串或数组）、`response_url`（禁止跟随重定向）；可同时声明多种 `errorType`。
- 方法选择：仅 `status_code` 时使用 HEAD，遇到 405/501 自动回退 GET；其余使用 GET；清单声明 `request_method` 时优先使用。
- `{?}` 展开：用户名或 URL 模板里的 `{?}` 会展开为 `_`、`-`、`.` 三个候选；命中时 `target_value` 为实际变体并记录 `variant_of`，全部未命中时只输出一条聚合结果。
- **更严格的 HTTP 状态分级**：只有 **404 / 410** 才判定为 `NOT_FOUND`；401/403/406/407/409/418/421/423/425/428/429/451 等风控、限流或 HEAD 限制状态降级为 `GATED_MANUAL`；5xx 为 `ERROR`；其他未预期 4xx（如 400/408/412）也保守进入人工核验，而不是一律当作“账号不存在”。
- **HEAD 受限自动回退 GET**：`status_code` 站点优先使用 HEAD；当返回 400/405/406/418/501 时自动改用 GET 重试一次，并在 `raw_meta.head_fallback_from` 记录原始状态。例如对 HEAD 返回 `418 I'm a teapot`、但 GET 正常返回 200 的站点（如 chaos.social）现在会正确判为 `FOUND`，不再被误报成 404。
- 命中 Cloudflare/PerimeterX/AWS WAF 页面、Sina Visitor System、百度安全验证或登录跳转路径时，同样降级为 `GATED_MANUAL` 并附搜索 dork，而不是误报 `NOT_FOUND`。

### 中国平台模块

19 个内置平台的显示名、说明、账号形式、所有 URL 模板（档案/探测/API/搜索）、不存在/访客/登录/风控标记、HTTP 门禁状态码、API 错误码与 dork 模板全部来自 [`data/platforms.yaml`](data/platforms.yaml)；处理器只保留各平台特有的输入解析与状态判断逻辑。修改 YAML 即可调整搜索链接或标记，写新 `id` 即可追加平台（没有专用 `handler` 时由 `GenericPlatform` 执行）；`hongling sites --cn --json` 会展示当前生效的处理器与策略。

| 平台 | 输入与归一化 | 策略与状态 |
| --- | --- | --- |
| 微博 Weibo | 昵称、纯数字 UID、`uid:123`、`weibo.com/u/ID` | UID 探测 `m.weibo.cn/api/container/getIndex`，昵称探测公开 `/n/{昵称}`；`ok=1` 资料为 `FOUND`，访客系统跳转/`errmsg` 拒绝为 `GATED_MANUAL`，`404` 或明确“用户不存在”为 `NOT_FOUND` |
| 微信 WeChat | 公众号名、文章关键词、`gh_` 开头 ID | **零网络请求**；只生成搜狗微信 `type=1`（公众号）与 `type=2`（文章）搜索链接及 `site:mp.weixin.qq.com` dork，恒为 `GATED_MANUAL`；不抓取私域账号 |
| 小红书 Xiaohongshu | 昵称、24 位十六进制用户 ID、`xhs:`、档案 URL | ID 映射到 `/user/profile/{id}`；仅页面暴露结构化用户数据时 `FOUND`；登录弹窗/验证码/JS 壳为 `GATED_MANUAL`；`user_not_found`/404 为 `NOT_FOUND` |
| 抖音 Douyin | 昵称、数字 UID、`sec_uid:`、`/user/{sec_uid}`、`MS4wLjABAAAA...` | ID 类映射到公开档案 URL，昵称走 `/search/{q}?type=user`；JS 虚拟机壳/验证页为 `GATED_MANUAL`，明确不存在文案为 `NOT_FOUND` |
| 哔哩哔哩 Bilibili | 数字 UID 或昵称 | UID 走公开 `card` API（昵称、粉丝、等级、签名）；昵称走公开用户搜索，只有去标签后精确同名才 `FOUND`；HTTP 412 / `code=-412` 风控为 `GATED_MANUAL` |
| 知乎 Zhihu | `url_token` 或 `/people/{token}` | 403、`need_login`、`unhuman`、安全验证页 → `GATED_MANUAL`；仅无登录墙且含 `js-initialData` 等主页标记时 `FOUND` |
| 百度贴吧 Tieba | 贴吧用户名 | `/home/main?un=...`；403/百度安全验证 → `GATED_MANUAL`；明确“用户不存在”→ `NOT_FOUND`；重定向到数字 `id=` 主页 → `FOUND` |
| 掘金 Juejin | 昵称、24 位十六进制/数字 ID、`juejin:` | 昵称不探测，直接 `GATED_MANUAL` 并附搜索 dork；ID 探测主页，仅含结构化用户字段时 `FOUND` |
| CSDN | 博客 slug | `blog.csdn.net/{slug}`；521/522/523/429/JS 反爬脚本（`lu(...)`、`__jsl_clearance` 等）→ `GATED_MANUAL`；明确 404/不存在文案 → `NOT_FOUND` |
| Gitee 码云 | 用户名或 `gitee.com/{user}` | 公开 API v5 `GET /api/v5/users/{login}`，精确匹配 login 才 `FOUND`；404 → `NOT_FOUND`；403/429 → 限流 `GATED_MANUAL` |
| V2EX | 用户名、`v2ex:`、`v2ex.com/member/{user}` | 公开会员 API `GET /api/members/show.json?username=...`，`status=found` 且用户名匹配为 `FOUND`；404 → `NOT_FOUND`；403/429 → 限流 `GATED_MANUAL` |
| 博客园 CNBlogs | 博客 slug、`cnblogs:`、`cnblogs.com/{user}` | 公开博客主页，标题/资料标记命中为 `FOUND`；404 或“页面不存在”→ `NOT_FOUND`；安全验证/验证码/403/429 → `GATED_MANUAL` |
| 豆瓣 Douban | 个人主页 slug、`douban:`、`douban.com/people/{id}` | 公开个人主页探测，完整页面含主页标记为 `FOUND`；404/“页面不存在”/“账号不存在”→ `NOT_FOUND`；403/418/429 或异常请求拦截页 → `GATED_MANUAL` |
| 喜马拉雅 Ximalaya | 数字主播 UID、`ximalaya:UID`、`/zhubo/{uid}` | 公开 API `GET /revision/user/basic?uid=...`，`ret=200` 且 UID 匹配为 `FOUND`；`ret=400`/“该用户不存在”→ `NOT_FOUND`；昵称不探测，直接 `GATED_MANUAL` 并附搜索 dork |
| 快手 Kuaishou | 不透明用户 ID、`kuaishou:`、`/profile/{id}` | 昵称不探测，直接 `GATED_MANUAL`；ID 探测公开主页，仅结构化用户字段为 `FOUND`；登录/验证壳或 401/403/429 → `GATED_MANUAL`；404 → `NOT_FOUND` |
| 今日头条 Toutiao | token、数字 UID、`toutiao:`、`/c/user/token/{token}`、`/c/user/{uid}` | 昵称直接 `GATED_MANUAL`；token/UID 探测主页，仅结构化字段（`user_name`/`screen_name`/`media_name`）为 `FOUND`；前端渲染壳/验证页 → `GATED_MANUAL`；404 → `NOT_FOUND` |
| 百家号 Baijiahao | 数字 `app_id`、`baijiahao:ID`、`author.baidu.com/home?...app_id=…` | 昵称直接 `GATED_MANUAL` 并附搜索 dork；`app_id` 探测作者主页，仅结构化作者字段为 `FOUND`；百度安全验证/前端壳 → `GATED_MANUAL`；404/“页面不存在”→ `NOT_FOUND` |
| SegmentFault 思否 | slug、`sf:` / `segmentfault:`、`segmentfault.com/u/{slug}` | 公开主页资料标记命中为 `FOUND`；404/不存在 → `NOT_FOUND`；403/429/468 或安全验证风控页 → `GATED_MANUAL` |
| 开源中国 OSChina | 数字用户 ID、`oschina:ID`、`my.oschina.net/u/{id}` | 用户名/昵称不探测，直接 `GATED_MANUAL` 并附搜索 dork；数字 ID 探测个人空间，仅结构化用户字段为 `FOUND`；前端壳/403/429 → `GATED_MANUAL`；404 → `NOT_FOUND` |

每个 `GATED_MANUAL` 记录都包含 `gate_reason`、原始 HTTP 状态（若发起了探测）以及结构化 `dorks`（`engine`、`label`、`url`），可直接复制打开人工核验。已确认的微博与哔哩哔哩档案还会调用各自公开 JSON 接口，补充最近 5 条公开动态到 `evidence.recent_posts`。

---

## 流水线架构与目录结构

```
种子 (username / domain / email / phone / org / asn)
  │
  ▼ ① 规范化 + ScopeGuard 检查 + 生成 run_id 与 Phase 1 任务
  ▼ ②③④ 固定工作线程池消费 Thread::Queue
        ├─ 静态收集器（电话号码离线元数据 / RDAP / DNS / CT / IP / Wayback / 代码 / 邮箱 / 中国平台）
        ├─ Social::SiteCollector × 选定站点
        └─ 声明式 YAML/JSON 收集器
  ▼ 结果回传：补全字段 → 重算指纹 → 去重合并 → 立即推导子域名与公网 IP
  ▼ ⑤ Phase 2：对 CT/被动 DNS 发现的子域名做公共 DNS 解析（最多 max_subdomain_resolves）
  ▼     Phase 3：对公网 IP 运行 ip_infra（最多 max_ips）
  ▼ 排序 → 与上次运行 Diff → 构建实体图 → 提取高置信度关联
  ▼ ⑥ 保存 SQLite（runs/results/observations/nodes/edges）→ 发出 finished 事件
  ▼ CLI / TUI 导出 JSON / CSV / Markdown 并展示终端摘要
```

目录结构沿用 `ctkqiang/spectre` 的 Ruby gem 分层方式：

```text
HongLing/
├── exe/hongling                         # gem 可执行入口
├── hongling.gemspec / Gemfile / Rakefile / Makefile
├── lib/hongling.rb                      # HongLing.call 与全部 require
├── lib/hongling/
│   ├── application.rb                  # CLI 主入口、全局选项、首次运行语言、分发
│   ├── commands/                       # init scan sites catalog collectors config db doctor history graph interactive base
│   ├── config.rb / errors.rb / i18n.rb / version.rb
│   ├── locales/en.rb / zh.rb           # 全部界面、报告与 TUI 文案
│   ├── models/                         # seed result run graph
│   ├── services/                       # canonicalizer scope_guard rate_limiter proxy http_client gate_detector
│   │                                   # phone_number recent_posts dns_resolver hosting_classifier language_setup clipboard
│   ├── collectors/
│   │   ├── base.rb dorks.rb declarative.rb registry.rb
│   │   ├── platforms/                  # manifest.rb（platforms.yaml 加载、深度合并与校验）
│   │   ├── social/                     # manifest.rb checker.rb（声明式站点规则，读取 platforms.yaml）
│   │   ├── malaysia/                   # 9 个马来西亚公开记录收集器（离线 MyKad/SSM 与公开页面查询）
│   │   ├── cn_social/                  # platform.rb generic_platform.rb + 19 个平台处理器 + registry.rb
│   │   ├── osint_framework/catalog.rb  # 内置目录加载、搜索、下一步线索
│   │   ├── phone_metadata/             # intel.rb（电话号码离线元数据）
│   │   ├── domain_dns/ ip_infra/ archives/ public_code/ email_metadata/
│   ├── pipeline/                       # engine.rb diff.rb outcome_loader.rb
│   ├── correlation/                    # graph_builder.rb analyzer.rb
│   ├── store/                          # database schema run/result/graph/cache repositories workspace
│   ├── report/                         # json_report csv_report markdown_report exporter terminal_report
│   ├── ui/                             # theme.rb renderer.rb（CJK 宽度、圆角面板、表格、徽章）
│   ├── tui/                            # model.rb renderer.rb app.rb（全屏控制台）
│   └── mcp/                            # tools.rb resources.rb prompts.rb server.rb（LLM 用 MCP stdio 服务器）
├── mcp/                                # 独立启动脚本 server.rb、客户端配置示例、中英文 MCP 文档
├── data/                               # platforms.yaml osint_framework.json phone_countries.yaml sites.json（上游快照） README.md
├── configs/                            # config.yaml collectors.d/example.yaml
├── docs/assets/                        # Carbon 风格 TUI 截图（中英文）
├── tools/                              # tui_preview.rb carbon_render.py build_platforms_yaml.rb
├── packaging/ + Formula/               # Debian / Chocolatey / Termux / Homebrew
├── test/                               # 全部离线的 Minitest 测试
└── .github/workflows/                  # ci.yml release.yml
```

- 所有面向用户的 Ruby 注释均为中文，解释不变量与设计取舍，不使用装饰性分隔横幅。
- 核心抽象：`Collectors::Base`（`collect(env, target, emit)`）、`Collectors::Job`、`Services::HttpClient`、`Store::Workspace`、`Pipeline::Engine`。新增内置收集器只需继承 `Base` 并在 `Registry.build_default` 注册。

---

## 数据模型与 SQLite 模式

工作区数据库默认位于 `<数据目录>/hongling.sqlite3`（WAL 模式、外键开启、`PRAGMA user_version` 版本管理）。

| 表 | 作用 |
| --- | --- |
| `runs` | 每次运行：`id`、状态（running/completed/cancelled/failed）、语言、开始/结束时间、身份指纹、种子与选项快照（含范围规则、安全代理标签）、上一运行、摘要与错误 |
| `results` | 规范化结果：`run_id`、`fingerprint`、`status`、`kind`、`source`、`category`、`subcategory`、`platform`、`target_type/value`、`title`、`url`、`profile_url`、`confidence`、`slug`、`snippet`、`evidence_json`、`dorks_json`、`tags_json`、`raw_meta_json`、`first_seen`、`last_seen` |
| `observations` | 以 `(identity_key, fingerprint)` 跟踪同一条观测跨运行的 `first_seen` / `last_seen` / `last_status` / `last_run_id` |
| `nodes` / `edges` | 每次运行保存的图谱快照（节点属性 JSON、边证据 JSON 与置信度） |
| `http_cache` | 原始响应缓存：请求方法、URL、状态码、最终 URL、响应头、完整正文 BLOB、SHA-256、ETag、Last-Modified、获取/过期时间 |

**结果状态机**：`FOUND`、`GATED_MANUAL`、`NOT_FOUND`、`ERROR`、`SKIPPED`（例如 `regexCheck` 不匹配时不会发请求）。

**指纹**：`SHA-256(source, category, platform, target_type, target_value, slot)`。状态不参与指纹，`slot` 优先取 `slug`，否则取规范化后的 `profile_url`（仅 FOUND / GATED_MANUAL）；因此 `GATED_MANUAL → FOUND` 保留同一指纹与 `first_seen`，否定结果不会被随机查询参数扰动。

**双重溯源**：每条结果的 `raw_meta_json` 记录 `request_url`、`method`、`http_status`、`final_url`、`content_type`、`bytes`、`duration_ms`、`cache_hit`、`stale_cache`、`attempts`、`cache_key`、`body_sha256`、`truncated`、`redirects` 等字段；对应的完整正文保存在 `http_cache`，通过 `cache_key` 关联。纯链接生成类结果（微信、邮箱格式、无密钥 HIBP/OTX、掘金昵称）明确标记 `probe_performed: false`。

---

## 关联图谱与差异对比

### 图谱模式

- **节点（9 种）**：`Username`、`Profile`、`Domain`、`Subdomain`、`IP`、`ASN`、`Repo`、`Org`、`Phone`。电话号码种子与 `phone_info` 结果会合并为 `Phone` 节点，属性保留 E.164、国家/地区、号码类型、运营商、区号/城市与数据来源。
- **边（5 种）**：`HAS_PROFILE`、`RESOLVES_TO`、`HOSTED_IN`、`MENTIONS`、`RELATED_TO`，具体语义放在 `label`。
- 仅 `FOUND` 结果进入图谱；`GATED_MANUAL` 不会污染已确认实体。
- 跨平台关联示例：
  - `Username -[HAS_PROFILE]-> Profile(github)`、`Profile(gitee)`、`Profile(bilibili)`…形成身份聚类；
  - GitHub 档案的 `blog` 命中种子域名 → `Profile -[MENTIONS:profile_website]-> Domain`；其他博客域名 → `RELATED_TO` 供继续扩展；
  - `company` → `Profile -[RELATED_TO:affiliated_org]-> Org`；
  - `twitter_username` → `Profile -[RELATED_TO:twitter_username|same_handle_as_seed]-> Username`；
  - 公开邮箱 → `MENTIONS:public_email|seed_email_matches`；Gravatar 关联账号 → `Profile -[RELATED_TO:linked_account]-> Profile`，若账号用户名等于种子用户名，还连接 `Username -[HAS_PROFILE:gravatar_linked_handle]-> Profile`；
  - 仓库：`owned_repo`、`homepage`、`repo_description`；
  - 域名：`certificate_transparency`、`passive_dns`、`RESOLVES_TO`（A/AAAA/子域名解析）、`nameserver`、`mx`、`mail_provider`、`spf_include`、`spf_provider`、`registrar`；
  - IP：`HOSTED_IN:announced_by -> ASN`，`ASN -[RELATED_TO:operated_by|registered_org]-> Org`；归档快照汇总为 Domain 节点属性 `archives_count` 与最新回放链接。
- `Correlation::Analyzer` 从图谱提炼 `identity_clusters`（每个用户名的已确认档案）与 `cross_links`（仅限身份语义标签且置信度 ≥ 0.7），避免把 nameserver、MX、IP 归属等技术边混入调查结论。

### 运行差异

每次运行都会按 `identity_key`（规范化种子的哈希，用户名/机构名大小写不敏感）找到最近一次已完成或已取消的运行作为基准：

- `new`：首次出现的 FOUND / GATED_MANUAL；
- `upgraded`：上次 `GATED_MANUAL`、本次 `FOUND`（同一指纹）；
- `downgraded`：上次 FOUND / GATED_MANUAL，本次降级为 ERROR / NOT_FOUND / GATED_MANUAL，或本次不再出现（`MISSING`）；
- `new_findings = new + upgraded`，显示在终端徽标、TUI 徽标、JSON `summary.new_findings` 与 Markdown “新增发现”章节。

---

## 报告导出

`--output` 支持 `json`、`csv`、`md`（`markdown` 为别名）与 `none`，文件名形如 `hongling-<run_id>.<ext>`。

- **JSON**（`schema: hongling.report.v1`）：`generated_at`、`app_version`、`locale`、`run`（种子含 `phone`、分类、选项、范围快照、耗时）、`summary`、`diff`、`results`（含 `evidence`（电话号码元数据与 `recent_posts` 最近动态）、`dorks`、`raw_meta`、`first_seen`、`last_seen`）、`graph`、`correlations`、`next_steps`（OSINT Framework 推荐工具）。
- **CSV**：固定英文表头 `run_id,status,kind,source,category,subcategory,platform,target_type,target_value,title,url,profile_url,confidence,first_seen,last_seen,snippet,evidence,dorks,raw_meta`，嵌套字段为紧凑 JSON 字符串。
- **Markdown**：跟随运行语言。包含元数据表、结果摘要、自上次运行以来的新增/升级/降级、身份聚类与跨实体线索表、FOUND 表、**社交媒体最近动态（每平台最新 5 条，含日期、标题链接、类型与摘要）**、GATED_MANUAL 表（含完整人工核验与 dork 链接）、ERROR 表、SKIPPED/NOT_FOUND 汇总、图谱边列表、OSINT Framework 下一步线索（工具链接与说明）以及范围/被动原则/溯源声明。
- **终端摘要**：分组标题 `FOUND (N)`、`GATED_MANUAL (N)`、`ERROR (N)`、`SKIPPED (N)`、`NOT_FOUND (N)`；FOUND/GATED/ERROR 使用表格，超过 30 行提示查看完整报告；确认档案有公开动态时在 FOUND 之后展示 `Recent social posts`（每平台最新 5 条的日期、标题与链接）；NOT_FOUND/SKIPPED 以紧凑网格列出平台名。CJK 宽度与 ANSI 截断保证中英文对齐。
- **内部来源名清理**：全球平台与平台处理器结果的 `source`/`subcategory` 统一为 `platform`，Markdown / 终端 / CSV / JSON 与 TUI 不再追加旧内部来源后缀；`run.options` 使用 `platform_handlers` / `global_platforms`；读取旧记录时自动归一化并重算旧指纹；OSINT Framework 下一步推荐会过滤上游同名工具。

---

## 配置说明

完整带注释示例见 [`configs/config.yaml`](configs/config.yaml)。常用键：

| 键 | 默认值 | 说明 |
| --- | --- | --- |
| `language` | `null` | `zh` / `en`；首次交互询问后保存 |
| `ui.theme` | `crimson` | TUI 配色主题：`crimson` / `matrix` / `amber` / `ice` / `mono`（设置页 `←/→` 即时切换） |
| `data_dir` | `<配置目录>/data` | SQLite、报告与缓存的根目录 |
| `collectors_dir` | `<配置目录>/collectors` | 声明式收集器目录 |
| `platforms_file` | 自动探测 `<配置目录>/platforms.yaml` | 显式指定统一平台清单；同 `id` 深度合并，新 `id` 追加 |
| `sites_file` | `null` | 兼容旧版 JSON/YAML 站点清单；设置后替代平台清单的全球部分 |
| `network.concurrency` | `12` | 工作线程数（1–64） |
| `network.per_host_rps` | `1.0` | 单主机令牌桶速率（次/秒） |
| `network.timeout` / `open_timeout` | `10` / `5` | 读取 / 连接超时（秒） |
| `network.retries` / `backoff_base` / `backoff_max` | `2` / `0.4` / `8.0` | 重试与指数退避 |
| `network.proxy` | `null` | `http://`、`https://`、`socks5://`、`socks5h://` |
| `network.offline` / `refresh` | `false` | 仅离线缓存 / 强制刷新 |
| `network.cache_ttl` | `43200` | 响应缓存有效期（秒） |
| `network.max_body_bytes` | `2097152` | 响应正文读取上限（超出标记 `truncated`） |
| `scan.categories` / `cn_social` / `global_social` / `include_nsfw` | `all` / `true` / `true` / `false` | 扫描默认开关 |
| `scan.max_ct_subdomains` / `max_subdomain_resolves` / `max_passive_dns` / `max_ips` / `max_archive_urls` / `max_repos` / `max_employee_followups` | `80` / `25` / `20` / `8` / `20` / `8` / `5` | 各阶段结果上限；`max_employee_followups=0` 关闭员工线索后续调查 |
| `scan.sites_filter` | `[]` | 全球站点名称/URL 子串过滤 |
| `scope.allow_*` / `deny_*` | 见示例 | 允许/拒绝域名、用户名（支持通配符）、ASN |
| `scope.excluded_saas_domains` | 27 个共享托管根域 | 默认排除的第三方 SaaS 根域 |
| `enrichment.github_token_env` / `hibp_api_key_env` / `otx_api_key_env` | 环境变量名 | 只读取对应环境变量，密钥不写入配置、缓存、证据或报告 |
| `enrichment.otx_enabled` | `false` | 是否注册 OTX 被动 DNS 收集器 |
| `output.formats` / `dir` | `[md, json]` / `reports` | 报告格式与相对数据目录的输出目录 |

`hongling config set <key> <value>` 支持的类型化键包括 `language`、`ui.theme`、`network.*`、`scan.*`、`scope.*` 列表、`enrichment.*`、`output.*`；`hongling config keys` 列出全部可设置键。

---

## 声明式收集器开发

把 YAML/JSON 文件放到 `~/.config/hongling/collectors/`（或 `--collectors-dir` / `config.collectors_dir`）即可新增收集器，无需修改代码。完整示例见 [`configs/collectors.d/example.yaml`](configs/collectors.d/example.yaml)（Hacker News Algolia 公开搜索）。

```yaml
name: hackernews_mentions
category: public_code
enabled: true
passive: true
inputs: [username]
method: GET
description:
  en: "Hacker News stories matching the username via the public Algolia API"
  zh: "通过公开 Algolia API 检索与用户名相关的 Hacker News 帖子"
url: "https://hn.algolia.com/api/v1/search?query={{username}}&tags=story&hitsPerPage=5"
headers:
  Accept: application/json
response:
  format: json
  items_path: hits
  mappings:
    title: title
    url: url
    evidence: author
  profile_url_template: "https://news.ycombinator.com/item?id={{objectID}}"
  title_template: "HN: {{title}}"
  found_if:
    field: objectID
    exists: true
confidence: 0.7
max_results: 5
dorks:
  - engine: google
    label: Google
    url: "https://www.google.com/search?q=site%3Anews.ycombinator.com+%22{{target}}%22"
```

- 占位符：`{{username}}`、`{{domain}}`、`{{email}}`、`{{phone}}`、`{{org}}`、`{{asn}}`、`{{target}}`；URL 中自动编码，模板/dork 中按原值替换。
- `response.format` 支持 `json` 与 `text`；JSON 支持 `items_path`、字段 `mappings`、`found_if`（`exists` / `equals` / `contains`）；文本支持 `must_contain_any`。
- 仅允许 `GET` / `HEAD` 与 `passive: true`；`404/410 → NOT_FOUND`，`401/403/429/451 → GATED_MANUAL`（附 dorks），`5xx` 或解析失败 → `ERROR`。单个文件解析失败只记录在 `hongling collectors` / `hongling doctor` 的错误列表里，不影响其他收集器。

---

## 范围守卫、被动原则与 OPSEC

- **只访问公开来源**：公开页面、公开 JSON API、公共 DNS、证书透明日志、Wayback 归档。没有登录自动化、Cookie 重放、凭据使用、验证码破解或认证绕过。
- **范围守卫**：`deny_*` 优先级最高；`allow_*` 非空时种子必须落入允许范围；默认排除共享托管/SaaS 根域；出站请求只允许 `http`/`https`，拒绝 URL 内嵌凭据，并在每次重定向跳转后再次检查。允许列表约束的是调查对象，不会阻止查询 RDAP、crt.sh 等公开数据提供方。
- **限速与礼貌抓取**：每主机令牌桶（默认 1 次/秒），全局并发受限；429/5xx 指数退避并尊重 `Retry-After`；响应正文超过上限即截断丢弃。
- **代理**：仅在显式配置 `network.proxy` 或 `--proxy` 时使用，不隐式读取环境代理；报告中只记录隐藏凭据后的 `scheme://host:port`。
- **离线与缓存**：`--offline` 不打开任何套接字，缺少缓存时返回明确的离线缺失错误；过期缓存在离线模式下可继续使用并标记 `stale_cache`。5xx/408/429 不写入缓存。
- **人工核验队列**：`GATED_MANUAL` 是给人类调查员的入口，不是确认结论；请遵守目标平台条款与所在地法律，仅用于合法授权的调查、防御性研究或公开信息核查。

---

## MCP（LLM 集成）

红绫提供零额外依赖的 **Model Context Protocol（MCP）stdio 服务器**，让 Claude Desktop、Cursor、VS Code、Cline、Continue 等 LLM 客户端把红绫当作调查工具调用。详细说明、客户端配置与协议细节见 [`mcp/README.md`](mcp/README.md)（English: [`mcp/README_EN.md`](mcp/README_EN.md)）。

```bash
hongling mcp        # 已安装 gem 时：在 stdin/stdout 上运行 MCP 服务器
ruby mcp/server.rb  # 从源码目录直接运行（自动加载 Bundler 与 lib/）
```

Claude Desktop / Cursor 配置示例（完整文件见 [`mcp/config/`](mcp/config)）：

```json
{
  "mcpServers": {
    "hongling": {
      "command": "hongling",
      "args": ["mcp"],
      "env": { "HONGLING_LANG": "zh" }
    }
  }
}
```

- **8 个工具**：`hongling_scan`（完整被动扫描，支持 username/domain/email/phone/org/asn 种子，返回压缩摘要、FOUND / GATED_MANUAL / 可选 NOT_FOUND、错误、身份聚类、图谱统计与可选报告路径；压缩发现含 `recent_posts` 最近动态）、`hongling_history`（列表 / 详情 / 差异）、`hongling_graph`（summary / json / dot）、`hongling_sites`、`hongling_catalog`、`hongling_collectors`、`hongling_doctor`、`hongling_config`（get / set / keys / path；仅在用户明确要求时修改配置）。
- **7 个资源**：`hongling://guide`（双语操作指南）、`hongling://config`、`hongling://sites/cn`、`hongling://catalog/categories`，以及模板 `hongling://runs/{run_id}`、`/graph`、`/markdown`。
- **3 个提示词**：`plan_osint_investigation`、`review_gated_findings`、`explain_latest_diff`，把 LLM 引导到“小范围扫描 → 区分已确认与待人工核验 → 图谱关联 → 差异解读 → OSINT Framework 下一步”的流程。
- **对模型的约束**：工具结果同时返回文本 JSON 与 `structuredContent`，并在 `guidance` 中明确说明 `GATED_MANUAL` 不是已确认账号、必须把 `url` 与 `dorks` 交给用户人工核验，禁止建议登录自动化、绕过验证码/付费墙或抓取私有账号。MCP 不暴露任意 shell、SQL 或文件读取工具；所有扫描仍经过 `ScopeGuard`。
- **适合 LLM 上下文**：`hongling_scan` 默认最多返回 40 条发现（`max_findings` 最大 200，可用 `offset` 翻页），错误单独最多 10 条；更多结果用 `hongling_history show` 读取，避免把 483 个平台规则和全部原始响应塞进上下文。
- **协议**：按行分隔 JSON-RPC 2.0（stdio），支持 `initialize`、`tools/*`、`resources/*`、`prompts/*`、`ping`、`logging/setLevel`；协议版本 `2025-06-18`，兼容 `2025-03-26` / `2024-11-05`；`-32700/-32600/-32601/-32602/-32002/-32603` 错误码；通知不写响应；日志只写 stderr（`HONGLING_MCP_DEBUG=1` 时）。

---

## 开发与测试

```bash
bundle install
make test                      # 详细模式运行全部离线单元测试：逐条输出每个用例名与耗时，共 303 个用例、5,597 个断言
QUIET=1 make test              # 同一测试套件的紧凑点号输出
make test-file FILE=test/tui_test.rb  # 单个测试文件默认详细输出（可用 TEST_ARGS 追加参数）
make hooks                     # 启用仓库内置 Git hooks（pre-commit 语法/YAML/空白检查、pre-push 离线测试）
make lint                      # 对 lib/exe/tools/test 全部 Ruby 文件执行 ruby -c
make check                     # 语法 + 测试 + gem build
make preview                   # 用真实 TUI / CLI 渲染器重新生成 docs/assets/*.png（需要 Chrome/Chromium）
bundle exec ruby -Ilib exe/hongling --lang en --no-color doctor
```

仓库内置 `.githooks/`：`make hooks`（`make setup` 会自动调用）通过 `core.hooksPath=.githooks` 启用两个本地钩子——`pre-commit` 检查暂存区空白/冲突标记、暂存 Ruby 文件语法与暂存 YAML 解析；`pre-push` 运行完整离线测试套件并检查全部已跟踪 Ruby 文件语法。紧急情况下可用 `HONGLING_SKIP_HOOKS=1 git commit/push` 临时跳过；CI 默认不依赖本地 hooks。

测试覆盖：规范化/种子（含中国大陆与国际电话号码、马来西亚 MyKad IC）/配置/语言键一致性、电话号码离线解析与收集器、最近 5 条公开动态抓取与展示、TUI 多尺寸自适应布局与配色主题切换、SQLite 存储与生命周期、HTTP 客户端（本地 WEBrick 服务器验证重定向、重试、Retry-After、超时、截断、缓存、离线/过期、取消）、统一平台清单 `platforms.yaml` 的加载/深度合并/校验与用户覆盖、Facebook `manual_gated`、`GenericPlatform` 三种策略、声明式平台规则加载与三种判定、WAF 门禁、`{?}` 展开、声明式收集器、19 个中国平台处理器（含 V2EX、博客园、豆瓣、喜马拉雅、快手与今日头条）、OSINT Framework 目录、Malaysia 离线 MyKad/SSM 与公开记录收集器（含 `--ic` CLI 端到端）、公司调查服务解析与 9 个公司收集器（LinkedIn 访客态公司页/公开档案/同公司推荐、GitHub 公开成员、Wikidata 实体与 SPARQL 雇主声明、GLEIF、官网 JSON-LD/微数据/嵌入 JSON/HTML 团队卡片与 sitemap/常见路径探测、候选域名验证、UK Companies House 董事/秘书、Google 网页结果与 News RSS、免令牌外部资产/urlscan/InternetDB、官网产品/品牌/关联机构/域名/社交账号关系抽取与图谱连线）、`--company` CLI 与 MCP `company` 离线扫描、MCP `ic` 离线扫描、RDAP/DNS/CT/HostSearch/OTX/Wayback/GitHub/GitLab/Gitee/包注册表/邮件 DNS/邮箱格式/HIBP/Gravatar、IP/ASN 情报与托管分类、图谱关联、差异对比、真实流水线（含两轮升级/降级差异与子域名解析到 IP 的链路）、JSON/CSV/Markdown/终端报告、全部 CLI 子命令（包括从预填 SQLite 缓存离线完成端到端扫描并导出报告）、TUI 帧几何与全部页面交互（含结果实时搜索、排序、导出、实时情报流解析/渲染/筛选/暂停/离线与错误状态以及完整快捷键帮助）；MCP 服务器另有独立测试文件 `test/mcp_test.rb`，覆盖协议握手、工具/资源/提示词、预填缓存的离线端到端扫描与独立 `mcp/server.rb` 子进程。TUI 另外在伪终端中做过真实按键冒烟测试。

---

## 打包与发布

- **gem**：`hongling.gemspec` 通过 `git ls-files` 收集文件；从源码压缩包构建时自动退回文件系统扫描，排除测试、文档、打包脚本与截图。运行时依赖：`sqlite3`、`csv`、`socksify`、`tty-reader`、`tty-screen`、`tty-cursor`。
- **CI/CD**（`.github/workflows/ci.yml`、`.github/workflows/pages.yml` + `.gitlab-ci.yml`）：GitHub Actions 在 Ubuntu / Windows × Ruby 3.2 / 3.3 / 3.4 运行离线测试、gem build 与 CLI 冒烟，Ubuntu 额外构建 `.deb` 工件并部署 GitHub Pages（macOS 由 `release.yml` 在 `macos-26` / `macos-15-intel` 上构建并冒烟自包含二进制；主分支 CI 不依赖易排队的 macOS Runner，避免阻塞自动打标）；GitLab CI 在 `ruby:3.2-bookworm` / `ruby:3.3-bookworm` / `ruby:3.4-bookworm` 上执行 Ruby 语法与文档资产检查、离线测试矩阵、gem build、CLI 冒烟、`.deb` 打包，并在默认分支通过 `pages` 作业发布 GitLab Pages。两套流水线都在 MR / push / tag 时触发并与本地离线测试保持一致。GitHub `main` 分支在测试与 `.deb` 全部通过后自动执行 `auto-tag`：读取 `lib/hongling/version.rb`，若 `vX.Y.Z` 标签不存在则创建附注标签并通过 `workflow_dispatch` 触发 `release.yml`；若标签已存在但 Release 缺失且没有活跃 Release 运行则自动重试发布，标签与 Release 都齐全时跳过。`release.yml` 也支持手动传入 `tag` 输入按标签重跑。
- **GitLab Observability（流水线遥测）**：`.gitlab-ci.yml` 设置 `GITLAB_OBSERVABILITY_EXPORT=traces,metrics,logs`，当 GitLab 项目启用 Observability 后自动导出 CI/CD 流水线的 traces / metrics / logs，无需额外 job 或应用代码改动；观测配置与 OTLP 端点由 [GitLab Observability setup](https://gitlab.com/ctkqiang/hongling/-/observability/setup) 管理。若实例开启 ingest token 强制校验，在项目 **Settings → CI/CD → Variables** 添加 Masked 的 `GITLAB_OBSERVABILITY_TOKEN` 即可（仓库内绝不保存 token）。该遥测只针对 CI/CD 流水线，红绫 CLI / TUI 运行时仍保持零遥测。
- **Release**（`.github/workflows/release.yml`、`.github/workflows/gitee-sync.yml`、`.gitlab-ci.yml` 与 `.workflow/release.yml`）：由 `main` 自动打标触发或推送 `v*` 标签后运行测试，在五个平台构建 Tebako 自包含二进制并冒烟测试，构建 gem 与 `.deb`；配置 `RUBYGEMS_API_KEY` 时执行 `gem push`；GitHub Release 附带 gem、`.deb`、五个平台的二进制与 `SHA256SUMS`，并计算源码包 `sha256` 更新 `Formula/hongling.rb`；`release.yml` 的 `gitlab` 作业在配置 `GITLAB_TOKEN` 时推送同标签并按需触发 GitLab tag pipeline，GitLab CI 的 `release:gitlab` 原生构建 Linux x86_64 二进制、镜像同标签 GitHub Release 的其余四个平台二进制，上传 GitLab Generic Package Registry 并创建带全部资产的 GitLab Release；`gitee` 作业与 `gitlab` 同级镜像/触发，Gitee Release 在配置 `GITEE_TOKEN` 时压缩 Linux 等全部平台二进制并创建/更新 Gitee 发行版（也可用 **Sync Releases (GitLab & Gitee)** / `Gitee Release Sync` 手动回填，或开通 Gitee Go 后使用 `.workflow/release.yml` 原生流水线）。`.github/workflows/sync-releases.yml` 在 `main` 推送同步脚本/版本变更或手动触发时检查并回填缺失的 Gitee 附件与 GitLab Release。配置 `GITLAB_TOKEN`（GitLab PAT，`api` + `write_repository` 权限）后即可实现 GitHub → GitLab → Gitee 全平台同步；未配置对应 token 时对应平台输出 notice 跳过，详见 [`packaging/gitlab/README.md`](packaging/gitlab/README.md)。
- **Homebrew / Chocolatey / Termux**：公式与脚本已随仓库提供，首次发布前请按上文使用本地构建；发布到公共仓库需要维护者账号与 token，不依赖任何 AI 生成或自动署名。

---

## 已知限制

- 受登录墙、验证码、反爬策略保护的平台（微博访客墙、小红书、抖音、知乎、贴吧、CSDN、掘金昵称）有意只输出 `GATED_MANUAL` 与人工链接；这是被动设计，不是缺陷。
- 微信个人账号没有公开检索入口；模块只生成搜狗微信的公众号/文章搜索链接。
- 电话号码元数据完全离线，仅覆盖公开区号/号段与主要城市座机区号，不查询机主身份、不保证携号转网后的当前运营商归属；未知国家/地区区号会被判为格式非法。最近动态仅覆盖 GitHub、微博、哔哩哔哩、Hacker News 与 Reddit 的公开 JSON 端点，受平台配额、访客墙或接口变更影响时会静默跳过该平台的动态，不影响主档案发现。
- 公共接口存在配额与稳定性差异：GitHub 匿名 60 次/小时（可用 `GITHUB_TOKEN` 提高）、Gitee、HackerTarget、crt.sh、Wayback 可能限流或返回维护页，此时会得到 `GATED_MANUAL` 或 `ERROR`。
- `data/platforms.yaml`（483 个全球规则 + 19 个中国平台）与 `data/osint_framework.json` 为 2026-12-20 快照，平台页面结构与站点清单会随时间变化；可通过用户配置目录的 `platforms.yaml` 或 `platforms_file` 调整/新增平台。`data/sites.json` 仅为全球站点规则原始快照，供维护者重建清单使用。
- PyPI 用户页对所有匿名请求统一返回 JavaScript 挑战，无法可靠区分存在/不存在，因此未内置 PyPI 收集器；包注册表覆盖 npm、crates.io 与 Docker Hub。
- 首次发布到 RubyGems / Homebrew tap / Chocolatey 社区 / 发行版仓库需要仓库维护者完成账号配置；仓库已包含全部打包配置与自动化流程。

---

<div align="center">

<h2>支持</h2>

<p>如果您觉得本项目对您有帮助，欢迎请我喝杯咖啡</p>
<p><sub>您的支持是我持续维护和改进的动力</sub></p>

<br/>

<strong>微信扫码捐赠</strong><br/><br/>
<img src="docs/assets/wechat-donation.png"
     alt="微信扫码捐赠"
     width="240"
     style="border-radius: 12px; box-shadow: 0 4px 12px rgba(0,0,0,0.15);" />

<br/>
<br/>

</div>

---

## 许可

[MIT](LICENSE.txt) © 2027 哪吒网络安全的钟智强
