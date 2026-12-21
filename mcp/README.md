# 红绫 MCP 服务器（LLM 集成）

[English](README_EN.md) | **中文**

`mcp/` 目录与 `hongling mcp` 子命令为红绫提供 **Model Context Protocol（MCP）** 服务器，让 Claude Desktop、Cursor、VS Code、Cline、Continue 等支持 MCP 的 LLM 客户端直接调用红绫的被动 OSINT 能力：扫描、历史、差异、实体图谱、站点清单、OSINT Framework 目录、自检与配置。

- 传输：**stdio**，按行分隔的 JSON-RPC 2.0（NDJSON），日志只写 stderr。
- 协议：实现 MCP `2025-06-18` 的 tools / resources / prompts 核心能力，并兼容 `2025-03-26`、`2024-11-05` 的版本协商。
- 零额外依赖：只用 Ruby 标准库 `json` 与红绫自身代码，不需要 Node 或 Python。
- 与 CLI/TUI 共用同一套 `ScopeGuard`、`Pipeline::Engine`、SQLite 工作区和导出器，严格保持**只读公开来源、不登录、不破解验证码、不抓取私有账号**。

## 快速接入

### 方式 A：已安装 `hongling` gem（推荐）

```bash
gem install hongling          # 或从本地 gem 安装
hongling init                 # 选择中文 / English，并记住
hongling mcp --help
```

客户端配置（Claude Desktop 的 `claude_desktop_config.json`、Cursor 的 `.cursor/mcp.json` 等）：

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

- Claude Desktop（macOS）：`~/Library/Application Support/Claude/claude_desktop_config.json`
- Claude Desktop（Windows）：`%APPDATA%\Claude\claude_desktop_config.json`
- Cursor：项目内 `.cursor/mcp.json` 或全局 `~/.cursor/mcp.json`
- VS Code：`.vscode/mcp.json`，使用 `servers` 键与 `"type": "stdio"`，示例见 [`config/vscode_mcp.example.json`](config/vscode_mcp.example.json)

示例文件：[`config/claude_desktop_config.example.json`](config/claude_desktop_config.example.json)、[`config/cursor_mcp.example.json`](config/cursor_mcp.example.json)、[`config/vscode_mcp.example.json`](config/vscode_mcp.example.json)。

> 图形界面应用启动时可能找不到 Homebrew / rbenv / asdf 的 `hongling` 或 `ruby`。在终端执行 `which hongling` 或 `which ruby`，把**绝对路径**填到 `command` 中即可；同时确保 `HONGLING_CONFIG` / `HONGLING_DATA_DIR`（如需要）出现在 `env` 中。

### 方式 B：不安装 gem，直接从源码运行

```bash
cd /path/to/HongLing
bundle install
ruby mcp/server.rb   # 直接用 stdin/stdout 说 JSON-RPC；Ctrl+C 退出
```

客户端配置见 [`config/claude_desktop_config.from_source.example.json`](config/claude_desktop_config.from_source.example.json)：

```json
{
  "mcpServers": {
    "hongling": {
      "command": "ruby",
      "args": ["/absolute/path/to/HongLing/mcp/server.rb"],
      "env": { "HONGLING_LANG": "zh" }
    }
  }
}
```

`mcp/server.rb` 会自动加载仓库根目录的 `Gemfile`（通过 `bundler/setup`）并把 `lib/` 加入加载路径，因此使用 `ruby` 的绝对路径即可，不依赖当前工作目录。

### 方式 C：命令行调试

```bash
# 先初始化协议，再列出工具（每行一条 JSON-RPC 消息）
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"cli","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | hongling mcp --lang en
```

## MCP 工具（8 个）

| 工具 | 作用 | 关键参数 | 只读 |
| --- | --- | --- | --- |
| `hongling_scan` | 运行一次严格被动的完整流水线，返回压缩后的摘要、FOUND / GATED_MANUAL /（可选 NOT_FOUND）发现（含 `recent_posts` 最近 5 条公开动态）、错误、身份聚类、图谱统计与可选报告文件；`phone` 种子离线解析为 E.164、国家/地区、运营商/城市与人工搜索链接；`ic` 种子支持离线 MyKad 与马来西亚公开记录查询；`org` / `company` 种子可运行免 Token 的公司调查（LinkedIn 公开公司页、成员公开档案与同公司推荐、GitHub 公开组织成员、Wikidata 高管/董事与 SPARQL 雇主声明、GLEIF LEI、官网团队页多格式解析、UK Companies House 董事/秘书、Google 网页结果与 News RSS、HackerTarget/crt.sh/urlscan.io/Shodan InternetDB 免令牌外部资产检查与人工员工搜索兜底） | `username` / `domain` / `email` / `phone` / `ic` / `org` / `company` / `asn`、`categories`（含 `phone_metadata`、`malaysia`、`company`）、`platform_handlers`、`global_platforms`、`sites`、`offline`、`refresh`、`write_reports`、`formats`、`max_findings`、`offset`、`include_not_found`、范围覆盖 `allow_*/deny_*` | 否（会访问公开来源并写缓存） |
| `hongling_history` | 读取 SQLite 历史运行：`action=list` 列表、`show`（默认最新）返回摘要/发现/关联/图谱统计、`diff` 对比上一运行或指定 `base_run_id` | `action`、`run_id`、`base_run_id`、`limit`、`max_findings`、`offset`、`include_not_found` | 是 |
| `hongling_graph` | 查看某次运行的实体-关系图（节点含 Username / Profile / Domain / Subdomain / IP / ASN / Repo / Org / Phone）：`summary` 统计与高置信度关联、`json` 受限节点/边列表、`dot` Graphviz 源码 | `run_id`、`format`、`max_nodes`、`max_edges` | 是 |
| `hongling_sites` | 查看 `platforms.yaml` 平台清单：482 个全球平台规则（481 个公开档案站点 + 人工核验的 Facebook）与已启用的中国/自定义平台处理器（默认 10 个内置 + 用户新增条目） | `scope`（`all/global/cn`）、`search`、`limit`、`include_nsfw` | 是 |
| `hongling_catalog` | 离线浏览 OSINT Framework 快照（33 个分类、1,167 个工具） | `action`（`list/show/search`）、`query`、`limit`、`include_deprecated` | 是 |
| `hongling_collectors` | 列出全部已注册收集器（内置、中国平台、声明式） | `category`（可选） | 是 |
| `hongling_doctor` | 离线环境自检（配置、数据目录、SQLite 完整性、缓存、清单、目录、收集器、代理） | 无 | 是 |
| `hongling_config` | 读取或修改 `config.yaml` 中的类型化配置（仅在用户明确要求时修改） | `action`（`get/set/keys/path`）、`key`、`value` | `get/keys/path` 只读，`set` 写配置 |

所有工具返回标准的 MCP `content[0].text`（格式化 JSON 文本）以及 `structuredContent`（同一份 JSON 对象），并带 `annotations`（`readOnlyHint`、`destructiveHint`、`idempotentHint`、`openWorldHint`）供客户端提示用户。

平台清单来自统一的 `data/platforms.yaml`，并与用户配置目录下的 `platforms.yaml`（或 `config.yaml` 的 `platforms_file`）按 `id` 深度合并。用户可以在其中调整任意平台的 `url`、`search_url`、`dorks` 或设置 `enabled: false`，也可以新增 `group: global` / `cn_social` / `custom` 的平台；`manual_gated: true` 的全球平台（如 Facebook）在扫描时不会发起 HTTP 请求，而是直接返回带站内搜索链接与 dorks 的 `GATED_MANUAL`。`hongling_sites` 与 `hongling_scan` 会立即使用这些覆盖。

`hongling_scan` 的发现默认只返回前 40 条（`max_findings`，最大 200，可用 `offset` 翻页），优先保持响应适合 LLM 上下文；`errors` 单独最多返回 10 条。`phone` 种子只做本地离线解析，不调用任何号码查询接口；已确认的 GitHub / 微博 / 哔哩哔哩 / Hacker News / Reddit 档案会在压缩发现顶层附带最多 5 条 `recent_posts`（`platform`、`type`、`title`、`summary`、`published_at`、`url`），接口失败时省略该字段而不影响主结果。返回中的 `guidance` 字段会明确提醒模型：

- `GATED_MANUAL` 不是已确认账号，只表示被登录墙、验证码/反爬或仅支持链接生成的平台拦截，必须把 `url` 与 `dorks` 交给用户在浏览器里人工核验；
- 没有登录、破解验证码、使用凭据或抓取微信私域；
- 结果被截断时如何继续读取。

## MCP 资源（4 个固定 + 3 个模板）

固定资源：

| URI | MIME | 内容 |
| --- | --- | --- |
| `hongling://guide` | `text/markdown` | 双语（跟随配置语言）LLM 调查操作指南：流程、结果解读、回复边界 |
| `hongling://config` | `application/json` | 合并默认值后的当前配置与配置文件路径（不含密钥） |
| `hongling://sites/cn` | `application/json` | 已启用的中国/自定义平台处理器（来自 `platforms.yaml`）与策略说明 |
| `hongling://catalog/categories` | `application/json` | OSINT Framework 一级分类与工具数 |

资源模板：

| URI 模板 | MIME | 内容 |
| --- | --- | --- |
| `hongling://runs/{run_id}` | `application/json` | 某次运行的摘要、发现、关联与图谱统计（`run_id` 可用 `latest`） |
| `hongling://runs/{run_id}/graph` | `application/json` | 某次运行的节点与边列表 |
| `hongling://runs/{run_id}/markdown` | `text/markdown` | 按需从 SQLite 重新渲染的完整中文/英文 Markdown 调查简报 |

## MCP 提示词（3 个）

| 提示词 | 参数 | 用途 |
| --- | --- | --- |
| `plan_osint_investigation` | `target`（必填）、`goal`（可选） | 让模型按“确认种子 → 小范围扫描 → 区分 FOUND / GATED_MANUAL → 图谱关联 → OSINT Framework 下一步”的流程规划并执行调查 |
| `review_gated_findings` | `run_id`（可选，默认 `latest`） | 把某次运行的 `GATED_MANUAL` 整理成人工核验清单（平台、原因、链接、最多 3 个 dork），不冒充已确认账号 |
| `explain_latest_diff` | `run_id`（可选，默认 `latest`） | 解释与上一运行相比的新增、升级（`GATED_MANUAL → FOUND`）、降级/消失，以及身份聚类变化 |

## 推荐的 LLM 使用方式

1. 在客户端里直接说：“用红绫查一下用户名 `blue`，先只看 GitHub、GitLab 和中国平台，告诉我哪些是确认的、哪些需要我手动打开。”
2. 模型应先调用 `hongling_scan`，参数例如：

```json
{
  "username": "blue",
  "categories": ["username"],
  "platform_handlers": true,
  "global_platforms": true,
  "sites": ["GitHub", "GitLab"],
  "write_reports": true,
  "formats": ["md", "json"]
}
```

3. 模型读取返回的 `findings`：`FOUND` 作为确认结果并引用 `evidence`；`GATED_MANUAL` 单独列为“人工核验”，附 `url` 与 `dorks`。
4. 需要更多结果时用 `hongling_history` 的 `action=show` 配 `offset`，不要重复扫描。
5. 第二次扫描后让模型用 `hongling_history` 的 `action=diff` 解释变化，或用 `explain_latest_diff` 提示词。
6. 需要实体关联时用 `hongling_graph`，需要下一步工具建议时用 `hongling_catalog`。

## 协议与错误处理

- 支持方法：`initialize`、`notifications/initialized`、`notifications/cancelled`、`ping`、`logging/setLevel`、`tools/list`、`tools/call`、`resources/list`、`resources/templates/list`、`resources/read`、`prompts/list`、`prompts/get`。
- 错误码：`-32700` JSON 解析失败、`-32600` 无效请求、`-32601` 未知方法、`-32602` 参数错误/未知工具/未知提示词、`-32002` 资源不存在、`-32603` 内部错误。
- 工具执行期的参数/业务错误（空种子、范围守卫拒绝、未知分类、未知配置键等）以 `result.isError = true` 与 `content[0].text` 中的 `{"ok":false,"error":"..."}` 返回，方便模型自行纠正；错误消息按配置语言本地化。
- 通知（没有 `id` 的消息）不产生响应；支持 JSON-RPC 批量数组。
- 所有日志只写 stderr；只有设置 `HONGLING_MCP_DEBUG=1` 时才输出调试日志。stdout 始终只有 JSON-RPC 消息。

## 安全与边界

- MCP 只暴露红绫既有的被动能力，**没有**任意 shell、SQL 执行或文件读取工具。
- 扫描工具始终经过 `ScopeGuard`（允许/拒绝列表与默认排除的 SaaS 根域）；额外范围参数只能进一步收紧或显式授权本次目标。
- `hongling_config` 的 `set` 会写入 `~/.config/hongling/config.yaml`，仅应在用户明确要求时调用；它不读取也不返回任何环境变量密钥值。
- 工具输出明确区分 `FOUND`、`GATED_MANUAL`、`NOT_FOUND` 与 `ERROR`，并通过 `guidance` 与提示词约束模型不得把被拦截的平台说成已确认账号，也不得建议绕过登录、验证码、付费墙或访问控制。
- 仅用于合法授权的被动调查与公开信息核查；请遵守目标平台条款与所在地法律。

## 测试

```bash
bundle exec ruby -Ilib -Itest test/mcp_test.rb
```

测试覆盖：初始化与协议版本协商、通知不返回响应、未知方法/未知工具/解析错误码、8 个工具定义与 JSON Schema、资源与模板读取、提示词生成、目录/站点/收集器/自检/配置工具、预填缓存后的离线端到端扫描（含报告写出）、历史/差异/图谱/运行资源/Markdown 资源，以及独立 `mcp/server.rb` 子进程和 `hongling mcp --help`。
