# HongLing MCP server (LLM integration)

[中文](README.md) | **English**

The `mcp/` directory and the `hongling mcp` subcommand expose HongLing (红绫) over the **Model Context Protocol (MCP)**, so LLM clients such as Claude Desktop, Cursor, VS Code, Cline and Continue can call its strictly passive OSINT capabilities directly: scans, history, diffs, entity graphs, site manifests, the OSINT Framework catalog, diagnostics and configuration.

- Transport: **stdio**, newline-delimited JSON-RPC 2.0; logs go to stderr only.
- Protocol: implements the MCP `2025-06-18` tools / resources / prompts core and negotiates `2025-03-26` / `2024-11-05` clients.
- Zero extra dependencies: Ruby standard library `json` plus HongLing itself; no Node or Python required.
- Shares the same `ScopeGuard`, `Pipeline::Engine`, SQLite workspace and exporters as the CLI/TUI, keeping the **public-sources-only, no login, no CAPTCHA bypass, no private-account scraping** guarantees.

## Quick setup

### Option A: installed `hongling` gem (recommended)

```bash
gem install hongling
hongling init          # choose 中文 / English and remember it
hongling mcp --help
```

Client configuration (Claude Desktop `claude_desktop_config.json`, Cursor `.cursor/mcp.json`, etc.):

```json
{
  "mcpServers": {
    "hongling": {
      "command": "hongling",
      "args": ["mcp"],
      "env": { "HONGLING_LANG": "en" }
    }
  }
}
```

- Claude Desktop (macOS): `~/Library/Application Support/Claude/claude_desktop_config.json`
- Claude Desktop (Windows): `%APPDATA%\Claude\claude_desktop_config.json`
- Cursor: `.cursor/mcp.json` in a project or `~/.cursor/mcp.json` globally
- VS Code: `.vscode/mcp.json` with a `servers` key and `"type": "stdio"`; see [`config/vscode_mcp.example.json`](config/vscode_mcp.example.json)

Examples: [`config/claude_desktop_config.example.json`](config/claude_desktop_config.example.json), [`config/cursor_mcp.example.json`](config/cursor_mcp.example.json), [`config/vscode_mcp.example.json`](config/vscode_mcp.example.json). GUI apps may not see Homebrew/rbenv/asdf shims on `PATH`; run `which hongling` or `which ruby` and put the absolute path in `command`.

### Option B: run from source without installing the gem

```bash
cd /path/to/HongLing
bundle install
ruby mcp/server.rb   # speaks JSON-RPC on stdin/stdout; Ctrl+C exits
```

```json
{
  "mcpServers": {
    "hongling": {
      "command": "ruby",
      "args": ["/absolute/path/to/HongLing/mcp/server.rb"],
      "env": { "HONGLING_LANG": "en" }
    }
  }
}
```

`mcp/server.rb` loads the repository `Gemfile` through `bundler/setup` and adds `lib/` to the load path, so an absolute Ruby path works regardless of the current working directory.

### Option C: manual debugging

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"cli","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | hongling mcp --lang en
```

## MCP tools (8)

| Tool | Purpose | Key arguments | Read-only |
| --- | --- | --- | --- |
| `hongling_scan` | Run a strictly passive pipeline scan and return a compact summary, FOUND / GATED_MANUAL / optional NOT_FOUND findings (including up to 5 `recent_posts` for confirmed social profiles), errors, identity clusters, graph statistics and optional report paths; a `phone` seed is parsed offline into E.164, country/region, carrier/city and manual lookup links; an `ic` seed enables offline MyKad parsing and Malaysian public-record lookups; an `org` / `company` seed can run keyless company OSINT (LinkedIn public guest company page, member public profiles and same-company recommendations, GitHub public organisation members, Wikidata executives/directors and SPARQL employer statements, GLEIF LEI, official website multi-format team pages, UK Companies House officers, keyless Google web/News RSS checks, keyless HackerTarget/crt.sh/urlscan.io/Shodan InternetDB external asset checks and manual employee search fallback) | `username` / `domain` / `email` / `phone` / `ic` / `org` / `company` / `asn`, `categories` (including `phone_metadata`, `malaysia`, `company`), `platform_handlers`, `global_platforms`, `sites`, `offline`, `refresh`, `write_reports`, `formats`, `max_findings`, `offset`, `include_not_found`, scope overrides `allow_*/deny_*` | No (queries public sources and writes cache) |
| `hongling_history` | Read stored runs: `action=list`, `show` (latest by default) with summary/findings/correlations/graph stats, or `diff` against the previous run or `base_run_id` | `action`, `run_id`, `base_run_id`, `limit`, `max_findings`, `offset`, `include_not_found` | Yes |
| `hongling_graph` | Inspect a run's entity-edge graph (nodes include Username / Profile / Domain / Subdomain / IP / ASN / Repo / Org / Phone): `summary` counts and high-confidence links, `json` bounded node/edge lists, `dot` Graphviz source | `run_id`, `format`, `max_nodes`, `max_edges` | Yes |
| `hongling_sites` | Inspect the `platforms.yaml` manifest: 482 global platform rules (481 public profile sites plus manual-gated Facebook) and enabled China/custom platform handlers (16 built-ins by default plus user-added entries) | `scope` (`all/global/cn`), `search`, `limit`, `include_nsfw` | Yes |
| `hongling_catalog` | Browse the offline OSINT Framework snapshot (33 categories, 1,167 tools) | `action` (`list/show/search`), `query`, `limit`, `include_deprecated` | Yes |
| `hongling_collectors` | List all registered collectors (built-in, China, declarative) | `category` (optional) | Yes |
| `hongling_doctor` | Offline diagnostics for config, data dir, SQLite integrity, cache, manifest, catalog, collectors and proxy | none | Yes |
| `hongling_config` | Read or update typed `config.yaml` settings (only when the user explicitly asks) | `action` (`get/set/keys/path`), `key`, `value` | `get/keys/path` read-only; `set` writes config |

Every tool returns standard MCP `content[0].text` (pretty-printed JSON text) plus `structuredContent` (the same JSON object) and `annotations` (`readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint`).

Platform metadata comes from the unified `data/platforms.yaml`, deep-merged by `id` with the user's `platforms.yaml` in the config directory (or `platforms_file` in `config.yaml`). Users can adjust any platform's `url`, `search_url`, `dorks` or set `enabled: false`, and add new entries with `group: global`, `cn_social` or `custom`. Global entries with `manual_gated: true` (such as Facebook) are never probed over HTTP; scans return `GATED_MANUAL` with the configured search link and dorks. `hongling_sites` and `hongling_scan` pick up these overrides immediately.

`hongling_scan` returns at most 40 findings by default (`max_findings` up to 200, paginate with `offset`) to stay LLM-context friendly, with at most 10 errors separately. A `phone` seed is parsed entirely offline with no caller-identity lookup; confirmed GitHub / Weibo / Bilibili / Hacker News / Reddit profiles carry up to 5 top-level `recent_posts` items (`platform`, `type`, `title`, `summary`, `published_at`, `url`), omitted silently when the public endpoint fails or is gated. The `guidance` field explicitly tells the model that `GATED_MANUAL` is not a confirmed account, that gated links/dorks must be handed to the user for browser verification, and how to fetch more findings.

## MCP resources (4 fixed + 3 templates)

| URI | MIME | Content |
| --- | --- | --- |
| `hongling://guide` | `text/markdown` | Bilingual LLM investigation playbook (follows configured language) |
| `hongling://config` | `application/json` | Effective configuration and path (no secrets) |
| `hongling://sites/cn` | `application/json` | Enabled China/custom platform handlers from `platforms.yaml` with strategies |
| `hongling://catalog/categories` | `application/json` | OSINT Framework top-level categories and counts |
| `hongling://runs/{run_id}` | `application/json` | Stored run summary, findings, correlations and graph stats (`latest` allowed) |
| `hongling://runs/{run_id}/graph` | `application/json` | Node and edge lists for the run |
| `hongling://runs/{run_id}/markdown` | `text/markdown` | Full Markdown brief rendered on demand from SQLite |

## MCP prompts (3)

| Prompt | Arguments | Purpose |
| --- | --- | --- |
| `plan_osint_investigation` | `target` (required), `goal` (optional) | Guides the model through seed selection, a focused scan, FOUND vs GATED_MANUAL separation, graph highlights and OSINT Framework next pivots |
| `review_gated_findings` | `run_id` (optional, default `latest`) | Turns `GATED_MANUAL` records into a concise manual verification checklist with links, gate reasons and at most 3 dorks each |
| `explain_latest_diff` | `run_id` (optional, default `latest`) | Explains new findings, `GATED_MANUAL → FOUND` upgrades, downgrades/disappearances and identity-cluster changes since the previous run |

## Protocol and errors

- Methods: `initialize`, `notifications/initialized`, `notifications/cancelled`, `ping`, `logging/setLevel`, `tools/list`, `tools/call`, `resources/list`, `resources/templates/list`, `resources/read`, `prompts/list`, `prompts/get`.
- Codes: `-32700` parse error, `-32600` invalid request, `-32601` unknown method, `-32602` invalid params/unknown tool/unknown prompt, `-32002` unknown resource, `-32603` internal error.
- Expected tool errors (empty seeds, scope denial, unknown category, unknown config key, etc.) return `result.isError = true` with `{"ok":false,"error":"..."}` in `content[0].text`, localised to the configured language, so the model can correct itself.
- Notifications (messages without `id`) produce no response; JSON-RPC batch arrays are supported.
- Logs go to stderr only when `HONGLING_MCP_DEBUG=1`; stdout carries JSON-RPC messages only.

## Safety boundaries

- MCP exposes only HongLing's passive capabilities; there is **no** arbitrary shell, SQL or file-read tool.
- Scans always pass through `ScopeGuard`; extra scope arguments can only tighten or explicitly authorise the current target.
- `hongling_config` `set` writes `~/.config/hongling/config.yaml` and should only be used when the user asks; it never reads or returns secret environment values.
- Results clearly distinguish `FOUND`, `GATED_MANUAL`, `NOT_FOUND` and `ERROR`; guidance and prompts forbid presenting gated platforms as confirmed accounts or suggesting bypasses of logins, CAPTCHAs, paywalls or access controls.
- Use only for lawful, authorised passive investigation and public-information verification.

## Tests

```bash
bundle exec ruby -Ilib -Itest test/mcp_test.rb
```

Coverage: initialisation and protocol negotiation, notification silence, unknown method/tool/parse error codes, 8 tool definitions and JSON Schemas, resources/templates/prompts listing and reads, catalog/sites/collectors/doctor/config tools, an offline end-to-end scan from a prefilled cache (including report writing), history/diff/graph/run resources/Markdown resources, the standalone `mcp/server.rb` subprocess and `hongling mcp --help`.
