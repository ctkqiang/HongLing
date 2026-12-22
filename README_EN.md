# HongLing 红绫

[![License](https://img.shields.io/badge/license-MIT-FF3B5C)](LICENSE.txt)
[![Ruby](https://img.shields.io/badge/ruby-3.2%2B-CC342D)](https://www.ruby-lang.org/)
[![Passive](https://img.shields.io/badge/passive-only-4ADE80)](#scope-guard-passivity-and-opsec)
[![TUI](https://img.shields.io/badge/interface-CLI%20%2B%20TUI-FFC857)](#tui-console)
[![Bilingual](https://img.shields.io/badge/language-English%20%2F%20中文-56D4DD)](README.md)
[![GitLab CI](https://img.shields.io/badge/CI-GitLab%20CI-FC6D26?logo=gitlab&logoColor=white)](https://gitlab.com/ctkqiang/hongling/-/pipelines)

[中文](README.md) | **English**

> **HongLing (红绫)** is a strictly passive, pure-Ruby OSINT investigation and link-analysis pipeline. It combines the **OSINT Framework** category model, a single **`data/platforms.yaml`** manifest of global platform rules (482 public profile site rules plus manual-gated Facebook, **483 global entries**), **19 dedicated Chinese platform handlers**, **9 Malaysian public-record collectors**, SQLite provenance and raw-response caching, an entity-edge correlation graph, run-to-run diffing, and a bilingual English/Chinese full-screen terminal console into one private-investigator-style workflow.

Unlike a username scanner that only answers “where does this handle exist?”, HongLing connects the **websites, companies, emails, Twitter handles, linked Gravatar accounts, repositories, domains, DNS records, IPs, ASNs, mail providers and archived snapshots** behind each finding into a single graph, then tells you on the next run **what is new, what was upgraded from manual verification to confirmed, and what disappeared**. It also parses **Chinese mainland and international phone numbers offline**, provides **offline Malaysian MyKad/SSM parsing and Malaysian public-record lookups**, and enriches confirmed social profiles with their **latest 5 public posts**.

![HongLing TUI results view (English)](docs/assets/results-en.png)

---

## Contents

- [Design positioning vs generic username enumeration tools](#design-positioning-vs-generic-username-enumeration-tools)
- [Features](#features)
- [TUI console](#tui-console)
- [CLI console](#cli-console)
- [Documentation site](#documentation-site)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Language and first run](#language-and-first-run)
- [CLI reference](#cli-reference)
- [Data sources and collectors](#data-sources-and-collectors)
- [Chinese platform module](#chinese-platform-module)
- [Pipeline architecture and project layout](#pipeline-architecture-and-project-layout)
- [Data model and SQLite schema](#data-model-and-sqlite-schema)
- [Correlation graph and diffing](#correlation-graph-and-diffing)
- [Reports](#reports)
- [Configuration](#configuration)
- [Declarative collectors](#declarative-collectors)
- [Scope guard, passivity and OPSEC](#scope-guard-passivity-and-opsec)
- [MCP server for LLM assistants](#mcp-server-for-llm-assistants)
- [Development and testing](#development-and-testing)
- [Packaging and release](#packaging-and-release)
- [Known limitations](#known-limitations)

---

## Design positioning vs generic username enumeration tools

| Capability | Generic username enumerators | HongLing |
| --- | --- | --- |
| Username enumeration | Global site rules (hard-coded JSON) | 483 global platform rules (482 public profile site rules + Facebook) + 19 Chinese platform handlers, all declared in `data/platforms.yaml` and user-overridable/extensible |
| Intelligence categories | Username only | Nine investigation stages: the seven OSINT Framework stages username, domain_dns, ip_infra, archives, public_code, email_metadata, phone_metadata, plus malaysia and company |
| Malaysian public records | None | Offline MyKad/SSM parsing, PDRM Semak Mule, Immigration SSPI, SPRM, wanted list, E-Judgment, BNM alert list and business directory; gates or layout changes become `GATED_MANUAL` |
| Company & employee OSINT | None | Public LinkedIn guest company pages with a small public employee sample, GitHub organisation public members, Wikidata executives/directors, GLEIF LEI legal-entity records, official-website team pages, automatic product/brand/related-organisation, verified product-domain and official social-account linking (no hardcoding) — no tokens and no logins |
| Chinese platforms | Only a few generic rules | Weibo UID normalisation, WeChat Sogou links, Xiaohongshu IDs, Douyin sec_uid, Bilibili public API, Zhihu, Tieba, Juejin, CSDN, Gitee, V2EX, CNBlogs, Douban, Ximalaya, Kuaishou, Toutiao, Baijiahao, SegmentFault, OSChina |
| Phone numbers | None | Offline normalisation of Chinese mainland mobile/landline and international E.164 numbers, with country/region, carrier, city and line type plus passive manual lookup links |
| Social recent posts | None | Confirmed GitHub, Weibo, Bilibili, Hacker News and Reddit profiles include their latest 5 public posts (title, summary, date, link) in the TUI detail pane, reports and MCP output |
| Login walls / CAPTCHAs | May be misclassified | Structured `GATED_MANUAL` with reason, HTTP metadata and ready-to-open dorks; no invented verdicts |
| Provenance | Flat result list | SQLite stores raw response bodies, headers, cache keys, `raw_meta`, `first_seen` / `last_seen` |
| Correlation | None | Entity-edge graph (9 node types, 5 edge types), identity clusters, high-confidence cross-entity links |
| Repeated runs | Stateless | Every run has a `run_id` and is diffed against the previous run for the same identity |
| Interface | CLI | Bilingual CLI + pure-Ruby full-screen TUI (tty-reader/tty-screen) + line-console fallback |
| Reports | CSV/TXT etc. | JSON (`hongling.report.v1`), CSV, bilingual Markdown brief, grouped terminal summary (including the latest 5 social posts) |

> **Strictly passive**: HongLing only accesses public pages, public APIs, public DNS, Certificate Transparency logs and web archives. It never automates logins, stores or replays cookies, uses stolen credentials, solves CAPTCHAs, calls signed private endpoints, or scrapes private WeChat accounts.

---

## Features

- **Six decoupled pipeline stages**: input + scope guard → concurrent collector engine → global social jobs → China platform jobs → normalisation/dedupe/graph correlation → reports and diffing; supports username, domain, email, phone, IC, company/organisation and ASN seeds.
- **Offline phone metadata (China + international)**: adds the `--phone` seed and `phone_metadata` category; normalises Chinese mainland mobile numbers (`13800138000`, `8613800138000`, `+86 138-0013-8000`, `0086 …`) to `+86` E.164 and identifies China Mobile / Unicom / Telecom / Broadnet / MVNO prefixes, Chinese landlines with major city area codes (`010-12345678`, `0755-12345678`) and international E.164 numbers (`+1`, `+44`, `+81`, `+852`, … across 205 primary calling codes). It reports country/region, line type, area code or carrier and city, and generates passive manual search links (Baidu/Bing/Sogou/Google, WhatsApp, Truecaller). Everything runs offline: no paid lookup API, no caller-identity query.
- **Latest 5 public social posts**: for confirmed GitHub, Weibo, Bilibili, Hacker News and Reddit profiles, HongLing additionally reads each platform's unauthenticated public JSON endpoint and stores up to 5 recent items in `evidence.recent_posts` (title, summary, published time, URL and public counts). The TUI detail pane, Markdown/terminal reports and compact MCP findings render them. Rate limits, bot gates, offline cache misses or malformed payloads are silently skipped without affecting the main profile result; no login or access-control bypass is ever attempted.
- **Concurrency and reliability**: fixed worker pool, `Thread::Queue` job queue, per-host token-bucket rate limits, exponential backoff with `Retry-After`, HTTP/HTTPS/SOCKS5 proxies, cooperative `Ctrl+C` cancellation that still saves partial results.
- **Response cache and offline mode**: `http_cache` stores full bodies and headers; `--offline` opens zero sockets and only reads cached entries (expired entries may be served with `stale_cache`); `--refresh` bypasses fresh cache entries.
- **Scope guard**: allow/deny lists for domains, usernames and ASNs, a default excluded-SaaS root list (`github.io`, `amazonaws.com`, …), URL scheme checks and embedded-credential refusal — all enforced before any request.
- **Bundled OSINT Framework catalog**: 33 top-level categories and 1,167 tools (2026-12-20 snapshot). `hongling catalog` browses/searches it offline; Markdown reports recommend next tools per enabled category.
- **Unified `data/platforms.yaml` manifest**: all 502 platform entries live in one YAML file — 483 global rules (482 public profile site rules plus `manual_gated` Facebook), 19 Chinese platform handlers and any user-defined platforms. Every entry's `url` / `url_main` / `probe_url` / `search_url`, `dorks`, `error_type`, gate/not-found/profile markers, display name and description can be edited in YAML. Add an entry with the same `id` in `~/.config/hongling/platforms.yaml` to deep-merge fields (or set `enabled: false` to disable), add a new `id` to append a platform — no Ruby changes needed. `--platforms-file` / `platforms_file` selects another manifest.
- **Declarative platform field compatibility**: global rules keep generic declarative fields and triage semantics: `status_code`, `message`, `response_url`, POST JSON payloads, `regexCheck`, `isNSFW`, `{?}` delimiter expansion and `{username}` placeholders. Sites with `manual_gated: true` (such as Facebook) are never probed; they produce `GATED_MANUAL` with the configured in-site search link and dorks.
- **Malaysian public records (`malaysia` category)**: adds the `--ic` seed and 9 collectors — `my_mykad` and `my_ssm` parse MyKad birth date/state/gender and 12-digit SSM entity types fully offline; `my_semak_mule` scrapes the official PDRM Semak Mule public lookup endpoint directly (no API key; supports Malaysian phone numbers in local/international formats and company-name lookup); `my_sspi`, `my_sprm`, `my_wanted`, `my_ecourt`, `my_company` and `my_bnm` query public pages or endpoints. Login walls, CAPTCHAs, Cloudflare challenges, 404 layout moves and unparseable responses all degrade to `GATED_MANUAL`; no bundled keys and no access-control bypass.
- **Company & employee OSINT (`company` category)**: adds `--company` (an alias of `--org`) and 9 keyless collectors — `company_linkedin` parses the public LinkedIn guest company page (description, website, employee count, industry, headquarters) plus its public "Employees at …" sample, then automatically reads those members' public profiles (current companies, location, title, followers, education) and same-company similar-profile cards to expand employee leads; `company_github` searches GitHub organisations and reads up to 30 public organisation members; `company_wikidata` gathers official website, social accounts, employee count, headquarters, founders/CEO/directors and adds notable employee/former-employee leads from Wikidata SPARQL employer statements (P108) while filtering same-name humans; `company_gleif` queries the GLEIF global LEI registry; `company_website` parses official-website Organization metadata and team/leadership pages via JSON-LD, microdata, Next.js embedded JSON and HTML team cards, reading sitemap.xml or probing a few common team paths when the homepage links nothing, and falls back to candidate-domain homepage verification when Wikidata has no official website; `company_uk_companies_house` queries the UK Companies House public register and parses matching companies' directors/secretaries (role, appointment date, nationality, occupation and residence); `company_google` runs keyless Google checks (parsing LinkedIn employee profiles and web results from public Google pages when accessible, plus official Google News RSS mentions); `company_attack_surface` provides keyless FOFA/Shodan-style external asset checks (HackerTarget + crt.sh subdomains, local DNS resolution, urlscan.io public search and the Shodan InternetDB keyless ports/CPE/vulns endpoint); `company_relations` automatically extracts products/brands/related organisations (JSON-LD, internal product links, full names with acronyms in text), official social accounts, official subdomains, and verifies candidate external domains from links or entity names by fetching their public homepages (company mention, backlink, title/acronym match), linking them all into the graph — no hardcoded companies, products or domains. After the first collection pass, discovered `employee_lead` rows automatically trigger a `person_followup` phase (default cap 5, configurable via `scan.max_employee_followups`, set 0 to disable): exact-name GitHub public user profiles and `"name" + "company"` Google News RSS coverage, emitted as `person_profile` / `person_media_mention` results with `public_person_profile` / `possible_same_person` graph edges. Every source is a keyless public page or API, no API token is required and no login is automated; the full LinkedIn People tab still requires a human login, while HongLing uses only public guest pages and public recommendation cards.
- **Declarative extension**: drop a YAML/JSON file into the collectors directory to add a public-API collector without editing Ruby or reinstalling.
- **Bilingual and persistent**: the first interactive run asks for 中文 or English and saves the choice to `config.yaml`; CLI, TUI, terminal reports and Markdown briefs follow it. The TUI Settings tab switches language live.
- **Responsive TUI for every window size**: three-tier adaptive layout (full dual-column → single-column compact → minimal status frame), five instantly switchable persisted colour themes, hexagon link chart, **cyberpunk-inspired Live Feed**, recent-post details, live scan progress, confirmed-only default result filter, `/` live search, `s` sorting, `e` export, offline/blocked guidance, auto-sized keyboard help and full keyboard control.
- **Live Feed (TUI tab 7)**: keyless aggregation of Google News RSS world headlines, Google News cyber search, Hacker News front page and USGS M2.5+ earthquakes into one time-sorted signal stream. The wide layout shows an animated spectrum, channel count bars, source uplink status and a scrolling headline ticker on the left, with the live list and signal detail on the right; `↑↓` / `PgUp` / `PgDn` browse, `f` cycles channels (All/World/Cyber/Tech/Quake), `r` refreshes immediately, `o` toggles offline-cache/live mode, `Space` pauses/resumes the 5-minute background refresh (cached through the local HTTP cache) and `y` / `Enter` copies the selected link. Offline mode shows cached signals only; gated or failed sources degrade per source without bypassing any access control.
- **Dynamic responsive / Termux-friendly TUI**: layout is chosen live from window size and the active tab — ≥ 96×28 uses the full dual-column interface; 72–95 columns with ≥ 28 rows use a condensed header (no long tagline, all 1–7 tabs kept), where Scan, Runs and Catalog stay dual-column while Results, Graph and Live Feed automatically switch to full-width vertical stacking to avoid narrow-column truncation; < 72 columns or < 28 rows uses the compact single-column layout (Scope & workspace summary card below the form on tall portraits, scrollable form fallback when the soft keyboard shrinks height), and < 36×10 renders the minimal status frame. Narrow dual-column side panels compute heights and label widths from content, and list rows shorten platform/target columns so titles stay readable; hints wrap mixed Chinese/English properly and category chips choose one or two columns based on the longest localized label; compact Results and Graph panes compose their detail panels correctly (fixing garbled output and blank space on phone portrait screens), status chips wrap to terminal width instead of truncating error/skipped counts, short result lists yield spare height to the detail pane, and the footer switches to concise narrow-screen hints.
- **MCP server for LLMs**: `hongling mcp` (or `mcp/server.rb`) exposes 8 tools, 7 resources and 3 prompts over stdio MCP so Claude Desktop, Cursor, VS Code and other LLM clients can run scans, read diffs and graphs, and organise manual verification while guidance forbids presenting `GATED_MANUAL` as confirmed accounts.

---

## TUI console

`hongling tui` (aliases `interactive`, `menu`, `-i`) launches a pure-Ruby full-screen console. The default look is a high-contrast dark crimson operator terminal: near-black background, warm ivory text, crimson accents, square panels with a red `▸` title locator, barcode-style brand row and `▰/▱` segmented progress/confidence bars; five colour themes can be switched in Settings (see "Settings and colour themes" below). The screenshots below are real frames (112×34, demo data) rendered by the actual `Model` + `Renderer` and wrapped in Carbon-style windows by `tools/carbon_render.py`; regenerate with `make preview`.

### New passive investigation

![TUI scan view (English)](docs/assets/scan-en.png)

The left pane is the investigation form: username/handle (required) plus optional domain, email, phone, Malaysian IC, company/org and ASN fields marked "(optional)" with "e.g. …" placeholder examples; nine toggleable category chips; switches for China/custom platforms, global social platforms, NSFW sites and offline-cache mode; and the run button. While editing, inputs render live text with a gold cursor and scroll left for long values. The right pane shows Scope & OPSEC guidance, Workspace statistics (cached responses, saved runs, 483 global sites, 19 China/custom platforms, 1,167 tools, proxy) and the latest run.

Once a scan starts the left pane switches to a **This investigation** summary listing only real targets, selected stages, platform scope and live/offline mode (no misleading placeholder values); the right pane becomes a live progress card with a crimson `▰/▱` segmented progress bar and percentage, localized status counters (found / blocked / not found / error) and a concise live feed (site name + status without repeating the target).

### Results and manual verification

![TUI results view (English)](docs/assets/results-en.png)

The results header shows run ID, seeds, new-findings badge, previous run, localized status counters and the active filter. **The default filter is "CONFIRMED" (FOUND only)**, so `GATED_MANUAL` rows (blocked by login walls / anti-bot controls; unverified, not findings) and hundreds of negative `NOT_FOUND` rows (normal 404/410 responses) do not pollute the results list; `f` cycles `CONFIRMED → GATED_MANUAL → NOT_FOUND → ERROR → SKIPPED → ALL` (and still works from an empty filter). The left list is colour-coded by semantic status; the right detail pane shows status, platform (internal source names are normalised to `platform` with no legacy suffix), links, kind, a confidence bar, evidence fields, recent posts (latest 5 with date, title, summary and link) and raw HTTP metadata; the TUI no longer renders manual dork lists — automatically linked products, brands, domains and social profiles go straight into results and the graph; for `employee_lead` rows the detail pane also shows automatically discovered follow-up public profiles/coverage based on name/company/title plus Google / Bing / Baidu / Sogou / LinkedIn / GitHub / Google News search pivots — plus explanations that GATED_MANUAL is unverified because HongLing does not bypass access controls and that a 404 NOT_FOUND is a normal negative result rather than a request failure. When detail overflows, the title bar shows the scroll position (e.g. `profile · 8/42`). `y` copies the primary link with a cross-platform clipboard helper. Results also support `/` live search (platform, title, target, kind, category, evidence and recent posts; CJK and multi-word queries; Enter applies, Esc cancels or clears), `s` to cycle default / confidence / platform sorting, and `e` to export the current run to Markdown + JSON; filtering happens live while typing and respects the active status filter.

### Identity clusters and entity graph

![TUI graph view (English)](docs/assets/graph-en.png)

The top pane is a **hexagon link chart**: the centre `⬢` is the investigated username seed and the outer ring `⬡` holds up to six representative entities (Domain / Org / Repo / Profile / Subdomain / IP / ASN / Username / Phone), connected by `─ │ ╱ ╲` lines and coloured by node type; edges incident to the selected node highlight in cyan. The lower-left card lists identity clusters and high-confidence cross-links, while the lower-right card inspects the selected node (type, ID, attributes and connections such as `→ HAS_PROFILE GitHub 90%`). Use `↑↓` / `j k` to move selection around the hex chart (centre → outer ring) and `PgUp/PgDn` to scroll the node detail.

### OSINT Framework catalog

![TUI catalog view (English)](docs/assets/catalog-en.png)

All 33 top-level categories with recursive tool counts on the left; the selected category's tools with pricing badges, URLs and descriptions on the right; `PgUp`/`PgDn` scroll the tool list.

### Live Feed

![TUI Live Feed (English)](docs/assets/live-en.png)

Press `7` (or cycle with `Tab`) to open the cyberpunk-style global signal panel (pair it with the `Terminal Green` or other themes in Settings for extra contrast). Signals come from four keyless public sources: **Google News RSS world headlines** (world), **Google News cyber search** (cyber), **Hacker News front page** (tech) and **USGS M2.5+ earthquakes** (quake). They refresh in the background every 5 minutes through the local HTTP cache, or immediately with `r`; press `o` to toggle between offline-cache and live mode (offline mode shows cached signals only with a hint to resume live updates). On wide terminals the left pane is the **Global signal matrix** with an animated spectrum, channel count bars and source uplink status; the top ticker shows live/sync/paused state, UTC clock, next-refresh countdown and signal counts; the right side holds the signal list and **Signal detail** (channel badge, source, publish time, title, summary, tags, link and update time). Use `↑↓` / `j k` / `PgUp` / `PgDn` / `Home/End` to move and scroll, `f` to cycle channels (All / World / Cyber / Tech / Quake), `Space` to pause/resume auto-refresh and `y` or `Enter` to copy the selected link. Medium widths stack everything full-width; narrow terminals use the compact single-column layout. In offline mode only cached signals are shown (missing sources are marked `OFFLINE`), and a gated or failed source is marked `GATED` / `ERROR` without affecting the others or attempting any bypass.

### Run history and export

Press `4` to open Runs: `↑↓` selects a run, `Enter` loads it into Results (still defaulting to the CONFIRMED filter), and `e` exports Markdown + JSON reports into the data directory's `reports/`. The line console (`--plain` or non-TTY) offers the latest report, history, graph, catalog search, sites and language switch as well.

### Settings and colour themes

Press `6` to open Settings: `↑↓` selects an item, `Enter` edits/toggles, `←→` adjusts numbers or cycles the palette; every change persists immediately to `config.yaml`. Configurable items include interface language, proxy URL, worker concurrency, per-host rate, request timeout, default NSFW inclusion, China/custom platform switch, default offline cache mode, and five colour themes: `Crimson Ops` (default), `Terminal Green`, `Amber CRT`, `Ice Blue` and `Monochrome`; Data directory and Config path are read-only. CLI equivalent: `hongling config set ui.theme matrix`.

### Key reference

| Scope | Keys | Action |
| --- | --- | --- |
| Global | `Tab` / `Shift+Tab`, `1`–`7` | Switch views (Scan, Results, Graph, Runs, Catalog, Settings, Live Feed) |
| Global | `?`, `q` / `Ctrl+C` | Help overlay; quit (requests scan cancellation first while scanning) |
| Scan form (navigation) | `↑↓`, `Enter`, `Space`, `←→`, `Ctrl+R` | Move fields; edit/toggle/press Run; pick category with `←→` and toggle with `Space`; `Ctrl+R` runs from anywhere; typing on a text field enters edit mode |
| Editing | characters, `Backspace`, `Delete`, `←→`, `Home/End`, `Enter`, `Esc` | Insert/delete; save; cancel |
| While scanning | `Esc` | Cooperative cancel; partial results are saved as a `cancelled` run |
| Results | `↑↓` / `j k`, `PgUp/PgDn`, `f`, `/`, `s`, `e`, `y`, `Esc`, `Home/End` | Move list, scroll detail, cycle filter (CONFIRMED → GATED_MANUAL → NOT_FOUND → ERROR → SKIPPED → ALL), live search (Enter apply / Esc cancel or clear), cycle sort (Default / Confidence / Platform), export Markdown + JSON, copy link, jump to first/last |
| Graph | `↑↓` / `j k`, `Home/End`, `PgUp/PgDn` | Move selection between hexagon nodes; jump to first/last node; scroll selected-node detail |
| Runs | `↑↓`, `Enter`, `e` | Select run; open it in Results; export Markdown + JSON |
| Catalog | `↑↓`, `PgUp/PgDn` | Switch category, scroll tools |
| Live Feed | `↑↓` / `j k`, `PgUp/PgDn`, `Home/End`, `f`, `r`, `o`, `Space`, `y` / `Enter` | Move/scroll signals; cycle channels; refresh now; toggle offline-cache/live mode; pause/resume auto-refresh; copy selected link |
| Settings | `↑↓`, `Enter`, `←→`, `Space` | Select; edit language/theme/proxy/numbers or toggle booleans; changes persist immediately to `config.yaml` |

The "Offline cache only" switch in the scan form is off by default; when enabled, no live requests are sent and uncached sites/APIs return `ERROR`. The TUI shows an inline amber warning while the switch is on and blocks an offline scan entirely when the local cache is empty, prompting you to turn the switch off. Results render offline cache misses with an amber `⊘ OFFLINE MISS` counter and icon instead of a wall of red `ERROR` rows, with a top notice explaining that these requests were skipped by offline mode, not failed. Turn the switch off and re-run to fetch live data.

The TUI picks its layout dynamically from window size and the active tab: at ≥ 96 columns and ≥ 28 rows it renders the full two-column interface; at 72–95 columns and ≥ 28 rows it uses a condensed header (no long tagline, all 1–7 tabs kept) where Scan, Runs and Catalog stay dual-column while Results, Graph and Live Feed automatically switch to full-width vertical stacking (so list/detail and chart/node detail do not squeeze each other on a 76×57 phone terminal); narrower or shorter windows switch to a single-column compact layout (two-line compact header, scrollable form keeping the focused control visible, plus a Scope & workspace summary card below the form when portrait height allows; results list/detail with dynamic height allocation, auto-scaled hexagon chart, single-column runs/catalog lists, usable down to 36×10); extremely tiny windows (< 36 columns or < 10 rows) render a minimal status frame (brand, active tab, mode, summary, footer) instead of a hard "terminal too small" error.

When stdin/stdout is not a real TTY, `--plain` is passed, or `NO_COLOR` is honoured, `hongling tui` falls back to a bilingual line console (scan wizard, latest report, graph, history, OSINT Framework search, sites, language switch, help) that is equally scriptable.

---

## CLI console

Alongside the full-screen TUI, HongLing ships a complete non-interactive CLI that plugs directly into shell scripts, CI, cron and pipes without a TTY. The CLI shares the same pipeline, scope guard, SQLite workspace, run diffing and report exporter as the TUI, outputs Chinese or English, and uses explicit exit codes (`0` success, `1` runtime error, `2` usage / scope / seed error, `130` interrupted).

![HongLing CLI terminal summary (English)](docs/assets/cli-scan-en.png)

`hongling --help` (or `make run`) prints the complete command list, global options and quick-start examples. The screenshot below shows the Chinese help output; pass `--lang en` for English:

![HongLing CLI help and quick start (Chinese output)](docs/assets/cli-help-zh.png)

### Typical workflow

```bash
# First-run setup: choose and persist 中文 or English
hongling init

# Username + domain scan with China handlers and the unified platform manifest
hongling scan --username blue --domain example.com --categories all --cn-social --output json,md

# Fast username-only scan against GitHub and GitLab (China handlers disabled)
hongling scan --username blue --categories username --no-cn-social --sites GitHub,GitLab --output json,md

# Offline phone metadata for Chinese mainland mobile/landline or international E.164 numbers
hongling scan --phone 13800138000 --categories phone_metadata --output json,md
hongling scan --phone "+44 20 7946 0958" --categories phone_metadata --output json,md

# Company OSINT: LinkedIn public company page, GitHub public members, Wikidata, GLEIF and official website team pages (no token)
hongling scan --company Stripe --categories company --output json,md

# Inspect history, diff the previous run, export the graph and check diagnostics offline
hongling history show "$(hongling history --json | ruby -rjson -e 'puts JSON.parse(STDIN.read).first["id"]')"
hongling history diff <run_id>
hongling graph <run_id> --format dot | dot -Tsvg > graph.svg
hongling doctor
```

A single `hongling scan` prints the run header panel and `FOUND / GATED_MANUAL / NOT_FOUND / ERROR` badges, “new since previous run” (new findings and `GATED_MANUAL → FOUND` upgrades), the `FOUND` table, the latest 5 public posts for confirmed social profiles, the `GATED_MANUAL` manual-verification table, `ERROR` / `NOT_FOUND` / `SKIPPED` summaries and report paths. Pass `--output json,md,csv` to write the complete evidence and ready-to-open dorks. See the [CLI reference](#cli-reference) for every subcommand and option.

### Scripting and automation

- **Stable exit codes**: `0` success; `1` runtime error (validation checksum, corrupt manifest); `2` usage / config / scope / seed / category error; `130` interrupted.
- **Non-interactive friendly**: no live progress lines when stdout is not a TTY or `--quiet` is passed, making it safe for pipes, CI and cron. Responses are cached in local SQLite; `--offline` reproduces a run from cache only.
- **Machine-readable output**: `hongling sites --json`, `hongling collectors --json`, `hongling history --json`, `hongling doctor --json` and `scan --output json` expose stable JSON fields for downstream tooling.
- **Offline and reproducible**: `--offline` opens zero sockets and `--refresh` bypasses fresh cache entries; failed phone metadata or recent-post lookups never destabilise the main result.
- **MCP integration**: `hongling mcp` exposes the same investigation capabilities as 8 tools, 7 resources and 3 prompts over stdio for LLM clients (see [MCP server](#mcp-server-for-llm-assistants)).

---

## Documentation site

Online docs (static HTML / CSS / JavaScript, deployed with GitHub Pages):
<https://www.ctkqiang.xin/HongLing/en/>

Chinese docs: <https://www.ctkqiang.xin/HongLing/>

The site presents HongLing's features, TUI gallery, CLI terminal summary, six-stage pipeline, installation methods and support/donation entry in the same near-black and crimson palette, with scroll-reveal, animated counters, a keyword marquee, tabbed showcases, a screenshot lightbox, one-click command copy and mobile navigation. It needs no frontend build tool or external CDN. Source lives in [`docs/`](docs/); preview locally with:

```bash
python3 -m http.server 8000 -d docs
# open http://localhost:8000/en/ (Chinese: http://localhost:8000/)
```

Pushing to `main` with changes under `docs/**` triggers `.github/workflows/pages.yml` to upload and deploy the `docs/` directory. On first use, set **Settings → Pages → Source** to **GitHub Actions**. The `pages` job in `.gitlab-ci.yml` also copies `docs/` into `public/` and deploys it to GitLab Pages on the default branch. The site and README share the real TUI/CLI screenshots and help screenshot under `docs/assets/`; regenerate the Carbon-style terminal captures with `make preview`. See [`docs/README.md`](docs/README.md).

---

## Installation

**Requirements**: Ruby `>= 3.2` (developed and tested on Ruby 3.4 and 4.0), RubyGems, Bundler. Runtime gems: `sqlite3`, `csv`, `socksify`, `tty-reader`, `tty-screen`, `tty-cursor`. Installing the `sqlite3` gem on Linux may require a toolchain (`build-essential`, `libsqlite3-dev`); Windows and macOS usually use precompiled gems.

### From source (verified locally)

```bash
git clone https://github.com/ctkqiang/HongLing.git
cd HongLing
make setup          # install Ruby dependencies (bundle install) and enable repo Git hooks
bundle exec ruby -Ilib exe/hongling --help
# or build and install the local gem into the current Ruby
make install
hongling --help
# or build and install manually
make build
gem install ./hongling-0.2.0.gem
```

### RubyGems (`gem install`)

```bash
gem install hongling
hongling init
```

`.github/workflows/release.yml` runs tests on a `v*` tag (or after the `main` auto-tag job dispatches it through `workflow_dispatch`), builds the gem, performs `gem push` when `RUBYGEMS_API_KEY` is configured, and creates a GitHub Release carrying the `.gem`, `.deb`, cross-platform binaries and `SHA256SUMS`; GitLab and Gitee releases then mirror the same cross-platform assets. After every successful `main` push (test matrix + `.deb`), the `auto-tag` job in `ci.yml` reads `lib/hongling/version.rb`: if the matching `vX.Y.Z` tag does not exist it creates and pushes an annotated tag and dispatches `release.yml`, otherwise it skips without creating duplicate releases; no extra PAT is required.

### Prebuilt binaries (GitHub / GitLab / Gitee Releases)

On a `v*` tag push, GitHub Releases, GitLab Releases and Gitee Releases all carry **self-contained cross-platform binaries** packaged with [Tebako](https://tebako.org/) (Ruby 3.3.14 runtime, SQLite driver and all runtime gems bundled — no Ruby/Bundler installation required):

| Platform | Example asset name |
| --- | --- |
| Linux x86_64 (glibc) | `hongling-0.2.0-linux-x86_64` |
| Linux arm64 (glibc) | `hongling-0.2.0-linux-arm64` |
| macOS Apple Silicon | `hongling-0.2.0-macos-arm64` |
| macOS Intel | `hongling-0.2.0-macos-x86_64` |
| Windows x86_64 | `hongling-0.2.0-windows-x86_64.exe` |

```bash
# Linux / macOS: make executable and run (CLI / TUI / MCP all work)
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

- **GitHub Release**: the `binaries` matrix builds natively with Tebako and smoke-tests (version, help, offline `phone_metadata` scan and JSON export) on five runners — Linux x86_64, Linux arm64, macOS x86_64, macOS arm64 and Windows x86_64 — then uploads the binaries, gem, `.deb` and `SHA256SUMS`.
- **GitLab Release**: GitLab.com shared runners do not provide native macOS/Windows/ARM64 hosts, so `build:binary:linux-x86_64` builds and smoke-tests the Linux x86_64 binary natively on GitLab, while `release:gitlab` collects the local gem, `.deb` and Linux binary and downloads the other four platform binaries from the **GitHub Release for the same `v*` tag** (waiting up to 15 minutes), generates `SHA256SUMS`, uploads everything to the GitLab Generic Package Registry and creates a GitLab Release linking all assets. Push the same tag to both GitHub and GitLab; override the GitHub repository with the GitLab CI variable `GITHUB_RELEASE_REPO` (default `ctkqiang/HongLing`).
- **Gitee Release**: after the GitHub Release completes, the `gitee` job in `.github/workflows/release.yml` mirrors every asset to the Gitee release (<https://gitee.com/ctkqiang/hongling/releases>, overridable with the repository variable `GITEE_REPO`) using the repository secret `GITEE_TOKEN` (a Gitee personal access token with `projects` scope). Because Gitee limits each attachment to 100MB, the five platform binaries are gzip-compressed as `hongling-<target>.gz`, while the gem and deb are uploaded as `hongling.gem` and `hongling.deb`, together with a matching `SHA256SUMS` (run `gzip -d <file>.gz` then `chmod +x` after downloading). If `GITEE_TOKEN` is not configured the job is skipped with a notice and does not affect other platforms. Backfill an existing release by running the **Sync Releases (GitLab & Gitee)** or legacy **Gitee Release Sync** workflow manually (for example with `v0.2.0`). Gitee attachment uploads now send both `Authorization: Bearer` and the multipart `access_token` form field, with per-file retries and a 60-minute job timeout. An optional `.workflow/release.yml` Gitee Go native pipeline is also included (enable Gitee Go and the pipeline to publish via the `release@gitee` plugin without a token). See [`packaging/gitee/README.md`](packaging/gitee/README.md) for setup, asset lists and local `--dry-run` usage.
- Tags must match `lib/hongling/version.rb` (`v0.2.0` ↔ `0.2.0`); every platform's release job verifies this first. Binaries are not OpenPGP-signed; verify downloads with `SHA256SUMS`. See [`packaging/binary/README.md`](packaging/binary/README.md) for build and smoke-test details.

### Homebrew (macOS / Linuxbrew)

[`Formula/hongling.rb`](Formula/hongling.rb) is included. The release workflow writes the source-tarball `sha256` after a tag is pushed; once the formula is copied into a tap:

```bash
brew tap ctkqiang/tap
brew install hongling
```

Before the first release, replace the checksum placeholder and run `brew install --build-from-source ./Formula/hongling.rb`. The formula depends on `ruby` and installs the gem into `libexec` with a wrapper script.

### Debian / Ubuntu (`apt` install of `.deb`)

```bash
sudo apt-get install -y ruby ruby-bundler dpkg-dev
bash packaging/debian/build.sh
sudo apt install ./dist/hongling_0.2.0_all.deb
hongling init
```

The script vendors runtime gems into `/usr/lib/hongling/vendor/bundle`; `/usr/bin/hongling` launches through Bundler. CI builds the `.deb` on Ubuntu and attaches it to the release. See [`packaging/debian/README.md`](packaging/debian/README.md).

### Windows (Chocolatey)

[`packaging/chocolatey`](packaging/chocolatey) contains `hongling.nuspec`, `chocolateyinstall.ps1` and an uninstall script. It depends on the `ruby` Chocolatey package, installs `hongling` via RubyGems and creates a shim:

```powershell
choco install ruby
choco pack packaging/chocolatey/hongling.nuspec
choco install hongling -s . --version 0.2.0
# once published: choco install hongling
```

Update the version in the nuspec and install script before pushing to the Chocolatey Community Repository.

### Android / Termux

```bash
pkg install git ruby
git clone https://github.com/ctkqiang/HongLing.git
cd HongLing
bash packaging/termux/install.sh
# or from RubyGems once published: gem install hongling
```

The script installs `ruby sqlite libffi clang make pkg-config`, then builds the local gem or installs the released gem. Termux's default terminal supports true-colour TUI rendering.

---

## Quick start

```bash
# 1. First-run setup: asks for 中文 or English and remembers the choice
hongling init

# 2. Launch the full-screen TUI (recommended)
hongling tui

# 3. Or run a username + domain scan with China platforms and global platform rules
hongling scan --username blue --domain example.com --categories all --cn-social --output json,md

# 4. Fast username-only scan against two global sites
hongling scan --username blue --categories username --no-cn-social --sites GitHub,GitLab --output json,md

# 5. Offline phone metadata (Chinese mainland mobile/landline or international E.164)
hongling scan --phone 13800138000 --categories phone_metadata --output json,md
hongling scan --phone "+44 20 7946 0958" --categories phone_metadata --output json,md

# 6. Malaysian public records (offline MyKad/SSM and public-page lookups; gated pages become GATED_MANUAL)
hongling scan --ic 900808011235 --categories malaysia --output json,md
hongling scan --org 202001012345 --categories malaysia --output json,md

# 7. Company & employee OSINT (LinkedIn public company page, GitHub public members, Wikidata, GLEIF, official website, relations and verified related domains)
hongling scan --company Stripe --categories company --output json,md

# 8. Inspect the latest run, diff it, or export the graph
hongling history show <run_id>
hongling history diff <run_id>
hongling graph <run_id> --format dot | dot -Tsvg > graph.svg
```

At the end of a scan the terminal prints a grouped summary: a run header panel with status badges, “new since previous run” (new findings, `GATED_MANUAL → FOUND` upgrades, downgrades/disappearances), a `FOUND` table, recent social posts (up to 5 per confirmed profile when available), a `GATED_MANUAL` table (reason + primary manual link), an `ERROR` table, compact `SKIPPED` / `NOT_FOUND` grids, and the report paths. Full ready-to-open dork links live in the Markdown and JSON reports.

---

## Language and first run

- **First interactive run** (bare `hongling`, `hongling tui`, `hongling scan ...`, etc.): when `config.yaml` has no `language`, a bilingual “首次运行设置 / First-run setup” prompt accepts `1`/`2` or `中文`/`en` and persists the choice to `config.yaml` with mode `0600`.
- **Every later run** reads the saved language without prompting; CLI output, help, errors, TUI, terminal report headings and Markdown briefs follow it. Canonical status names and field keys remain English for machine readability.
- **Overrides**: `hongling --lang en ...` overrides one run; `hongling init --lang zh` or `hongling config set language en` persists; the first item in TUI Settings toggles and saves live.
- **Non-interactive contexts** (pipes, CI, cron) never block or write config; language is inferred from `HONGLING_LANG` → `LC_ALL` → `LC_MESSAGES` → `LANG` (Chinese locales select `zh`, everything else falls back to `en`).
- **Paths**: config defaults to `~/.config/hongling/config.yaml` (`%APPDATA%\hongling\config.yaml` on Windows), overridable by `--config` / `HONGLING_CONFIG`; the data directory comes from `--data-dir` / `HONGLING_DATA_DIR`, otherwise `<config_dir>/data`.

---

## CLI reference

Global options may appear before or after the command:

| Option | Description |
| --- | --- |
| `--config FILE` | Config file path (env `HONGLING_CONFIG`) |
| `--data-dir DIR` | SQLite and report directory (env `HONGLING_DATA_DIR`) |
| `--lang zh\|en` | Override language for this run only |
| `--timeout N` | Override `network.timeout` (seconds) |
| `--color` / `--no-color` | Force or disable ANSI colour (honours `NO_COLOR`, `TERM=dumb`, pipes) |
| `-i`, `--interactive` | Launch the interactive console (alias of `tui`) |
| `-v`, `--version` / `-h`, `--help` | Version / help |

| Command | Purpose |
| --- | --- |
| `hongling init [--lang zh\|en]` | First-run setup and persistent language selection |
| `hongling scan [options]` | Run the passive pipeline, write reports, print the terminal summary |
| `hongling tui [--plain]` | Full-screen TUI; line console when not a TTY or with `--plain` |
| `hongling sites [--global\|--cn] [--search TERM] [--limit N] [--json]` | Inspect the unified platform manifest (483 global rules and enabled China/custom handlers) |
| `hongling catalog [list \| show <category> \| search <term>] [--limit N] [--json]` | Offline OSINT Framework browser |
| `hongling history [list \| show <run_id> \| diff <run_id> [base]] [--limit N] [--json]` | Run history, stored briefs and diffs |
| `hongling graph [<run_id>] [--format text\|dot\|json]` | Stored entity-edge graph as tables, Graphviz DOT or JSON |
| `hongling collectors [--json]` | Built-in platform, social and declarative collectors plus manifest totals |
| `hongling config <path\|show\|get\|set\|keys>` | Read or modify persistent settings |
| `hongling db <path\|stats\|reset --yes>` | Inspect or reset the SQLite workspace |
| `hongling doctor [--json]` | Offline diagnostics: config, data dir, DB integrity, manifest, catalog, collectors, proxy |
| `hongling mcp [--help]` | Run the stdio Model Context Protocol server exposing tools, resources and prompts to LLM clients |
| `hongling help [<command>]` | Global or per-command help |

### `hongling scan` options

| Option | Description |
| --- | --- |
| `--username` / `--domain` / `--email` / `--phone` / `--ic` / `--org` / `--company` / `--asn` | Seeds (any combination). Email seeds derive a domain when none is given; derived free-mail domains skip domain/DNS expansion; `--phone` accepts Chinese mainland mobile/landline formats or international E.164 and normalises them to `+86…` / `+…`; `--ic` accepts a 12-digit Malaysian MyKad number (hyphens allowed); `--org` accepts an organisation/person name, SSM number or company name; `--company` is an alias of `--org` for `--categories company` company profiles and public employee leads |
| `--categories LIST` | `all` or a combination of `username, domain_dns, ip_infra, archives, public_code, email_metadata, phone_metadata, malaysia, company` |
| `--cn-social` / `--no-cn-social` | Enable/disable China & custom platform handlers (default from config, enabled) |
| `--global-social` / `--no-global-social` | Enable/disable global platform checks from `platforms.yaml` |
| `--include-nsfw` | Include manifest sites marked `isNSFW: true` (excluded by default) |
| `--proxy URL` | `http://`, `https://`, `socks5://` or `socks5h://` |
| `--output json,md,csv` | Report formats; `none` writes no files; default `output.formats` (`md,json`) |
| `--out-dir DIR` | Report directory (default `<data_dir>/reports`) |
| `--offline` / `--refresh` (`--no-cache`) | Cache-only mode / bypass fresh cache entries |
| `--platforms-file PATH` | Select a unified platform manifest (`platforms.yaml` / JSON) deep-merged by `id` with the bundled manifest |
| `--sites-file PATH` | Legacy JSON/YAML site manifest override (replaces the global part of the platform manifest when set) |
| `--sites LIST` | Only global sites whose name or URL contains any given substring (e.g. `GitHub,GitLab`) |
| `--collectors-dir DIR` | Declarative collector directory |
| `--workers N` / `--timeout SEC` / `--rps RATE` | Worker count, request timeout, per-host rate overrides |
| `--allow-domain`, `--deny-domain`, `--allow-username`, `--deny-username`, `--allow-asn`, `--deny-asn` | Append scope rules (repeatable) |
| `--quiet` / `--no-progress` | Disable TTY live progress lines |

Exit codes: `0` success, `1` runtime error (checksum, broken manifest), `2` usage/config/scope/seed/category error, `130` interrupted.

Structured JSON fields: `sites --json` exposes `platform_handlers` (enabled platform handlers), `collectors --json` uses `platform_handlers_count`, and the `doctor --json` handler check is named `platform_handlers`; MCP tools use `platform_handlers` / `global_platforms` (legacy `cn_social` / `global_social` arguments remain accepted).

---

## Data sources and collectors

### Categories and built-in collectors (46, or 47 with optional OTX)

| Category | Collector | Source and behaviour |
| --- | --- | --- |
| `username` | `cn_weibo`, `cn_wechat`, `cn_xiaohongshu`, `cn_douyin`, `cn_bilibili`, `cn_zhihu`, `cn_tieba`, `cn_juejin`, `cn_csdn`, `cn_gitee`, `cn_v2ex`, `cn_cnblogs`, `cn_douban`, `cn_ximalaya`, `cn_kuaishou`, `cn_toutiao`, `cn_baijiahao`, `cn_segmentfault`, `cn_oschina` | 19 China platform handlers, detailed below |
| `username` | `social:<site>` × 483 | Concurrent jobs built by `Social::Checker` from `platforms.yaml` (482 public profile site rules + `manual_gated` Facebook; NSFW excluded; the duplicate Gitee site is skipped when the China module is enabled) |
| `domain_dns` | `rdap` | `rdap.org/domain/{domain}`: registrar, statuses, events, nameservers, DNSSEC |
| `domain_dns` | `dns_records` | Public DNS: A, AAAA, NS, CNAME, SOA, CAA as individual results with stable slugs |
| `domain_dns` | `crt_sh` | `crt.sh` Certificate Transparency: unique subdomains, certificate counts, issuers, validity ranges |
| `domain_dns` | `hackertarget_hostsearch` | Keyless HackerTarget passive host/IP observations; quota exhaustion becomes `GATED_MANUAL` |
| `domain_dns` | `otx_passive_dns` (optional) | Registered only with `enrichment.otx_enabled=true`; without `OTX_API_KEY` it returns `GATED_MANUAL` without any request |
| `ip_infra` | `ip_infra` | IPs: RDAP (`rdap.org`, ARIN fallback) + `ipwho.is` (`ipinfo.io` fallback) + hosting tags; ASNs: RDAP autnum + HackerTarget prefix list |
| `archives` | `wayback` | Wayback Machine CDX: status-200 snapshots, UTC timestamps, replay links |
| `public_code` | `github` | Public profile + recently updated public repos + latest 5 public event posts (optional `GITHUB_TOKEN` raises quota, never leaks into evidence) |
| `public_code` | `gitlab` | Exact username match + public projects |
| `public_code` | `gitee_repos` | Gitee public repositories (profile belongs to `cn_gitee`; shares the response cache) |
| `public_code` | `npm`, `crates_io`, `dockerhub` | npm maintainer search, crates.io user API, Docker Hub v2 user API |
| `public_code` | `github_org` | GitHub organisation profile for `--org` seeds |
| `email_metadata` | `email_dns` | MX, SPF, DMARC and other TXT records with mail-provider classification (Google Workspace, Microsoft 365, Tencent Exmail, NetEase, Alibaba Mail, Feishu, Zoho, Proton, Cloudflare, …) |
| `email_metadata` | `email_format` | Detects the naming pattern of a supplied email and proposes candidate formats; emits `GATED_MANUAL` dorks only and never performs SMTP probing |
| `email_metadata` | `breach_check` | Have I Been Pwned v3 hook; without `HIBP_API_KEY` returns `GATED_MANUAL` with a manual entry point |
| `email_metadata` | `gravatar` | MD5 email hash lookup of the public Gravatar profile, extracting linked accounts and platforms |
| `phone_metadata` | `phone_intel` | Fully offline E.164 normalisation and metadata: country/region, calling code, Chinese carrier/prefix, landline area code and city, line type; generates passive manual lookup links (OSINT Framework's `Telephone Numbers` category is mapped to next pivots) and makes zero network requests |
| `malaysia` | `my_mykad` | Offline MyKad (12-digit IC) parser: birth date, state/federal territory, gender and sequence; no government database is queried |
| `malaysia` | `my_ssm` | Offline 12-digit SSM registration number parser mapping entity code to local/foreign company, business entity, LLP and related types; non-12-digit input is skipped |
| `malaysia` | `my_semak_mule` | PDRM Semak Mule public lookup endpoint (no API key): phone seeds try local leading-0 and international formats under `telefon`, organisation seeds query `namasyarikat`, and public table rows/counts are parsed; non-JSON or gated responses become `GATED_MANUAL` |
| `malaysia` | `my_sspi` | Malaysian Immigration SSPI public page IC status lookup; parses `lblStatuscode`, degrades to `GATED_MANUAL` on challenges or layout changes |
| `malaysia` | `my_sprm` | SPRM public corruption-offender database page lookup by IC or masked prefix; unavailable pages become `GATED_MANUAL` |
| `malaysia` | `my_wanted` | PDRM/RMP public wanted list page lookup; 404 or layout changes become `GATED_MANUAL`, never a fabricated hit |
| `malaysia` | `my_ecourt` | Malaysian E-Judgment public court case search by `--org` name; unrecognised response shapes become `GATED_MANUAL` |
| `malaysia` | `my_company` | Malaysian public business directory search by organisation name; client-rendered or changed pages become `GATED_MANUAL` |
| `malaysia` | `my_bnm` | Bank Negara Malaysia financial consumer alert list lookup; Cloudflare challenges or missing tables become `GATED_MANUAL` |
| `company` | `company_linkedin` | Public LinkedIn guest company page: JSON-LD company profile (description, website, employees, industry, size, founded, HQ) and the "Employees at …" sample; automatically reads members' public profiles (current companies, location, title, followers, education) and same-company similar-profile cards to expand employee leads; 404/authwall/429/999 become `GATED_MANUAL` |
| `company` | `company_github` | Keyless GitHub public APIs: organisation search by company name, organisation profile and up to 30 public organisation members (engineer/maintainer leads); rate limits become `GATED_MANUAL` (optional `GITHUB_TOKEN` only raises quota) |
| `company` | `company_wikidata` | Wikidata public entity: official website, LinkedIn/GitHub/X accounts, employee count, inception, headquarters, industry, parent/subsidiaries and founder/CEO/director leads, plus notable employee/former-employee leads from SPARQL employer statements (P108); same-name humans are not misreported as companies |
| `company` | `company_gleif` | GLEIF global LEI registry: legal name, jurisdiction, registration number, status and addresses; unrelated full-text hits are filtered by company-name tokens |
| `company` | `company_website` | Official company website (`--domain`, domain-like `--org`, Wikidata official-website statement, or candidate domains generated from the company name and verified against public homepage title/Organization name): Organization metadata, public emails/phones/address and team/leadership pages (homepage links, sitemap.xml or common-path probes) parsed via JSON-LD, microdata, embedded JSON and HTML team cards; unknown websites or blocked pages become `GATED_MANUAL` |
| `company` | `company_uk_companies_house` | UK Companies House public register: searches and ranks matching companies, then reads officers pages for directors/secretaries with names, roles, appointment/resignation dates, nationality, occupation and residence; blocked pages become `GATED_MANUAL` |
| `company` | `company_google` | Keyless Google public checks: parses LinkedIn employee profiles and web results when public Google search pages return parseable results, and reads official Google News RSS for company media mentions (title, source, date, link); when everything is blocked it emits `GATED_MANUAL` with Google search dorks |
| `company` | `company_attack_surface` | Keyless FOFA/Shodan-style external asset check: HackerTarget + crt.sh subdomains, DNS resolution, urlscan.io public search for URLs/pages/IP/ASN/server fingerprints, and the Shodan InternetDB keyless endpoint for open ports/CPE/tags/vulns per public IP; emits an `attack_surface` summary, per-IP `host_exposure` and per-scan `web_asset` results |
| `company` | `company_relations` | Extracts products/brands/related organisations from official website JSON-LD Product/Brand/Service/Organization relations, internal product links (anchor + slug), and full names/acronyms in text; extracts official social accounts and subdomains; verifies external candidate domains (linked or derived from entity names) by fetching public homepages (company mention, backlink, title/acronym match); emits `brand_entity`, `related_domain` and `social_profile` results and links them into the graph — no hardcoded companies, products or domains |

**Malaysian public-record rules**: `--ic`, MCP `ic` and the TUI IC field require 12 digits (hyphens allowed); `my_mykad` and `my_ssm` are fully offline, while the remaining collectors only request public pages or public endpoints. Semak Mule scrapes the official public lookup endpoint directly (no API key); phone seeds try the local leading-0 format and international format automatically, and organisation seeds query the company-name category. CAPTCHA walls, Cloudflare, 403/429, moved 404 pages and unparseable layouts all become `GATED_MANUAL` without any bypass attempt. Directory, BNM and court matches still need manual verification on the official source.

**Company investigation rules**: `--company NAME` is an alias of `--org`; you can also use `--org`, the TUI "Company" field or the MCP `company` / `org` argument together with `--categories company`. All nine collectors read only keyless public pages or public APIs and never require an API token. Google uses public web search and the official Google News RSS (no API key, no CAPTCHA/JS bypass); external asset checks use HackerTarget, crt.sh, urlscan.io and the official keyless Shodan InternetDB endpoint, with no port scanning or exploitation. LinkedIn automatically reads the public guest company page, the public profiles of its member sample and same-company similar-profile cards (not a complete roster; the full People tab needs login and HongLing never automates login). GitHub members are opt-in public members; Wikidata P108 employer statements may include former employees; official-website people come from public team pages (JSON-LD/microdata/embedded JSON/HTML cards); Companies House lists only statutory directors/secretaries. Every `employee_lead` is a public lead rather than a complete employee list, and the graph links it to the seed Org via `RELATED_TO(public_employee_lead)` for verification of current roles. `company_relations` creates product/brand/related-organisation Org nodes (`entity_role=brand_or_product`), verified related-domain/subdomain Domain nodes and official social Profile nodes, connecting them to the seed company with `RELATED_TO` (product/brand/joint_venture etc.), `related_domain`/`official_subdomain` and `official_social_account` edges — searching a company name surfaces products, brands, affiliated organisations/acronyms, independent product sites, official social accounts and subdomains generically with no hardcoded mappings.

**Phone rules**: `--phone`, MCP `phone` and the "Phone" field in the TUI/line wizard all pass through `Services::PhoneNumber.normalize` and are stored as E.164. Chinese mainland mobile numbers recognise China Mobile, China Unicom, China Telecom, China Broadnet and MVNO ranges; landlines recognise 40 major city area codes including Beijing (010), Shanghai (021), Guangzhou (020) and Shenzhen (0755); international numbers resolve country/region and ISO2 via 205 primary calling codes. Unknown calling codes, invalid lengths or stray characters are rejected as seed validation errors (CLI exit code 2). Offline metadata never includes a subscriber's name or real-identity information.

**Latest 5 public social posts**: confirmed profiles attempt to attach `evidence.recent_posts` (at most 5 items) using only unauthenticated public JSON endpoints: GitHub `/users/{login}/events/public` (Push/Star/Fork/Issue/PR/Release events), Weibo `m.weibo.cn` public timeline cards, Bilibili public video submissions (newest first), Hacker News Algolia `search_by_date?tags=author_{username}` and Reddit `user/{username}/submitted.json`. Each item carries `platform`, `type`, `title`, `summary`, `url`, `published_at` and optional `stats`. Only `FOUND` social profiles trigger the follow-up request; `GATED_MANUAL` / `NOT_FOUND` / `ERROR` results do not.

### Unified `data/platforms.yaml` manifest (declarative rules)

- `data/platforms.yaml` is the single runtime platform declaration file (2026-12-20 snapshot): **502** entries — **483** global rules (the **482** public profile site rules plus `manual_gated: true` Facebook) and **19** Chinese platform handlers. Global rules keep **19** NSFW sites, **328** `status_code`, **127** `message`, **27** `response_url`, **52** `urlProbe` and **3** POST JSON payloads; all built-in `regexCheck` rules compile under the current Ruby (0 errors).
- Every entry can declare `id`, `name`, `group` (`global` / `cn_social` / `custom`), `enabled`, `url` (`{}` or `{username}` for global sites), `url_main`, `probe_url`, `search_url` (e.g. Facebook's `https://www.facebook.com/search/people/?q={query}`), `dorks` (`engine` + `label` + `url` or `query`), `error_type`, `error_msg` / `error_code`, `regex`, `nsfw`, `manual_gated`, and more. Chinese platforms also support `handler`, `strategy`, `urls`, `markers`, `http`, `api` and `dorks` templates (`{handle}`, `{handle_enc}` / `{query}`, `{handle_path}`, `{uid}`, `{user_id}`, …; see the header of the YAML file).
- **User overrides and extensions**: drop a partial YAML file at `<config_dir>/platforms.yaml` (usually `~/.config/hongling/platforms.yaml`), set `platforms_file` in `config.yaml`, or pass `--platforms-file PATH`. Entries with the same `id` are deep-merged field-by-field (arrays are replaced, so overriding just `search_url` keeps every other field), new `id` values are appended, and `enabled: false` disables an entry. Invalid files raise a clear `ManifestError` (duplicate `id`, missing `id`, YAML syntax errors) and can be checked immediately with `hongling doctor` and `hongling sites`. The config-dir file is auto-discovered; an explicit `platforms_file` replaces auto-discovery.
- **Add platforms without touching Ruby**: new `group: global` entries join the concurrent global checks. New `group: cn_social` / `custom` entries without a dedicated `handler` run through `GenericPlatform` according to `strategy`: `link_only` (zero requests; `GATED_MANUAL` with URL/search link and dorks), `web_probe` (public page probe using HTTP status and `markers` for FOUND / GATED_MANUAL / NOT_FOUND) or `api_json` (public JSON API using `code`, `api.not_found_codes`, `api.gated_codes`, `api.require_field`). `group: custom` platforms run normally in the username category; `cn_social` platforms follow `--cn-social` / `--no-cn-social`.
- `data/sites.json` remains as the raw 2026-12-20 global site-rule snapshot and licence record, used only by the maintainer script `ruby tools/build_platforms_yaml.rb` to rebuild the global section of `platforms.yaml`; it is no longer read at runtime.

Example `~/.config/hongling/platforms.yaml`:

```yaml
platforms:
  # Override Facebook URL / search link / dorks; other fields inherit the bundled entry
  - id: facebook
    url: "https://www.facebook.com/{username}"
    search_url: "https://www.facebook.com/search/people/?q={query}"
    dorks:
      - engine: google
        label: "Google"
        query: 'site:facebook.com "{username}"'
  # Disable a bundled platform
  - id: github
    enabled: false
  # Add a global platform: manual_gated never probes; it returns a search entry and dorks
  - id: threads
    name: Threads
    group: global
    url: "https://www.threads.net/@{}"
    url_main: "https://www.threads.net/"
    error_type: [gated]
    manual_gated: true
    search_url: "https://www.threads.net/search?q={query}"
  # Add a China/custom platform (GenericPlatform is used when no dedicated handler exists)
  - id: example_forum
    name: Example Forum
    group: cn_social
    strategy: web_probe
    display_name: "Example Forum"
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
- Detection modes: `status_code` (with optional `errorCode` list), `message` (`errorMsg` string or array), `response_url` (redirects disabled); multiple `errorType` values are supported per site.
- Method selection: HEAD for pure `status_code` checks with GET fallback on 405/501; GET otherwise; manifest `request_method` wins when present.
- `{?}` expansion: `{?}` in a username or URL/probe template expands to `_`, `-`, `.`. Found variants use the actual handle as `target_value` and record `variant_of`; if none are found one aggregated result is emitted.
- **Stricter HTTP status triage**: only **404 / 410** are reported as `NOT_FOUND`; 401/403/406/407/409/418/421/423/425/428/429/451 (auth walls, anti-bot, rate limits, rejected HEAD) become `GATED_MANUAL`; 5xx becomes `ERROR`; any other unexpected 4xx (400/408/412, …) is conservatively sent to manual verification instead of being blindly reported as "does not exist".
- **Automatic GET fallback when HEAD is rejected**: `status_code` sites use HEAD first; on 400/405/406/418/501 HongLing retries once with GET and records the original status in `raw_meta.head_fallback_from`. Sites that answer HEAD with `418 I'm a teapot` but return 200 to GET (e.g. chaos.social) are now correctly reported as `FOUND` instead of a false 404.
- Cloudflare/PerimeterX/AWS WAF pages, Sina Visitor System, Baidu security verification and login-gate redirect paths also become `GATED_MANUAL` with search dorks instead of false `NOT_FOUND`.

### Chinese platform module

For all 19 built-in platforms, display names, descriptions, handle forms, every URL template (profile/probe/API/search), not-found/visitor/login/risk-control markers, HTTP gate statuses, API error codes and dork templates come from [`data/platforms.yaml`](data/platforms.yaml); Ruby keeps only each platform's input parsing and state logic. Edit the YAML to adjust search links or markers, or add a new `id` to append a platform (handled by `GenericPlatform` unless a dedicated `handler` matches); `hongling sites --cn --json` shows the active handlers and strategies.

| Platform | Inputs and normalisation | Strategy and states |
| --- | --- | --- |
| Weibo 微博 | Nickname, numeric UID, `uid:123`, `weibo.com/u/ID` | UIDs probe `m.weibo.cn/api/container/getIndex`, nicknames probe `/n/{nickname}`; `ok=1` user payload → `FOUND`; visitor-system redirect or refused `errmsg` → `GATED_MANUAL`; 404 or explicit “用户不存在” → `NOT_FOUND` |
| WeChat 微信 | Official account name, article keyword, `gh_` id | **Zero network requests**: generates Sogou WeChat `type=1` (accounts) and `type=2` (articles) links plus `site:mp.weixin.qq.com` dorks; always `GATED_MANUAL`; never scrapes private accounts |
| Xiaohongshu 小红书 | Nickname, 24-hex user ID, `xhs:`, profile URL | IDs map to `/user/profile/{id}`; `FOUND` only when a public page exposes structured user data; login modal/CAPTCHA/JS shell → `GATED_MANUAL`; `user_not_found`/404 → `NOT_FOUND` |
| Douyin 抖音 | Nickname, numeric UID, `sec_uid:`, `/user/{sec_uid}`, `MS4wLjABAAAA...` | ID inputs map to public profile URLs, nicknames use `/search/{q}?type=user`; JS VM shell/verification → `GATED_MANUAL`; explicit not-found text → `NOT_FOUND` |
| Bilibili 哔哩哔哩 | Numeric UID or nickname | UID via public `card` API (name, fans, level, signature); nicknames via public user search with exact case-insensitive match after stripping highlight tags; HTTP 412 / `code=-412` risk control → `GATED_MANUAL` |
| Zhihu 知乎 | `url_token` or `/people/{token}` | 403, `need_login`, `unhuman`, security verification → `GATED_MANUAL`; `FOUND` only for a 200 profile page with SSR markers and no login wall |
| Baidu Tieba 百度贴吧 | Tieba username | `/home/main?un=...`; 403/Baidu security verification → `GATED_MANUAL`; explicit non-existent user → `NOT_FOUND`; redirect to numeric `id=` home → `FOUND` |
| Juejin 掘金 | Nickname, 24-hex/numeric ID, `juejin:` | Nicknames are not probed: immediate `GATED_MANUAL` with search dorks; IDs probe the profile and require structured user fields for `FOUND` |
| CSDN | Blog slug | `blog.csdn.net/{slug}`; 521/522/523/429 and JS anti-bot challenges (`lu(...)`, `__jsl_clearance`, …) → `GATED_MANUAL`; explicit 404/not-found → `NOT_FOUND` |
| Gitee 码云 | Username or `gitee.com/{user}` | Public API v5 `GET /api/v5/users/{login}`; exact login match required for `FOUND`; 404 → `NOT_FOUND`; 403/429 → rate-limit `GATED_MANUAL` |
| V2EX | Username, `v2ex:`, `v2ex.com/member/{user}` | Public member API `GET /api/members/show.json?username=...`; `status=found` with matching username → `FOUND`; 404 → `NOT_FOUND`; 403/429 → rate-limit `GATED_MANUAL` |
| CNBlogs 博客园 | Blog slug, `cnblogs:`, `cnblogs.com/{user}` | Public blog profile; matching title/profile marker → `FOUND`; 404 or missing-page markers → `NOT_FOUND`; verification/CAPTCHA/403/429 → `GATED_MANUAL` |
| Douban 豆瓣 | People slug, `douban:`, `douban.com/people/{id}` | Public people profile probe; full page with profile markers → `FOUND`; 404/missing-page/account-not-found markers → `NOT_FOUND`; 403/418/429 or abnormal-request gate → `GATED_MANUAL` |
| Ximalaya 喜马拉雅 | Numeric anchor UID, `ximalaya:UID`, `/zhubo/{uid}` | Public API `GET /revision/user/basic?uid=...`; `ret=200` with matching UID → `FOUND`; `ret=400`/user-not-found → `NOT_FOUND`; nicknames are not probed and return `GATED_MANUAL` with search dorks |
| Kuaishou 快手 | Opaque user ID, `kuaishou:`, `/profile/{id}` | Nicknames are not probed and return `GATED_MANUAL`; IDs probe the public profile and require structured user fields for `FOUND`; login/verification shell or 401/403/429 → `GATED_MANUAL`; 404 → `NOT_FOUND` |
| Toutiao 今日头条 | Token, numeric UID, `toutiao:`, `/c/user/token/{token}`, `/c/user/{uid}` | Nicknames return `GATED_MANUAL`; token/UID inputs probe the profile and require structured fields (`user_name`/`screen_name`/`media_name`) for `FOUND`; client-render shell/verification → `GATED_MANUAL`; 404 → `NOT_FOUND` |
| Baijiahao 百家号 | Numeric `app_id`, `baijiahao:ID`, `author.baidu.com/home?...app_id=…` | Nickname returns `GATED_MANUAL` with search dorks; `app_id` probes the author page and requires structured author fields for `FOUND`; Baidu security gate/client shell → `GATED_MANUAL`; 404/missing page → `NOT_FOUND` |
| SegmentFault 思否 | Slug, `sf:` / `segmentfault:`, `segmentfault.com/u/{slug}` | `FOUND` on a public profile page with profile markers; 404/not-found markers → `NOT_FOUND`; 403/429/468 or verification gates → `GATED_MANUAL` |
| OSChina 开源中国 | Numeric user ID, `oschina:ID`, `my.oschina.net/u/{id}` | Usernames/nicknames are not probed and return `GATED_MANUAL` with search dorks; numeric IDs probe the personal space and require structured user fields for `FOUND`; client shell/403/429 → `GATED_MANUAL`; 404 → `NOT_FOUND` |

Every `GATED_MANUAL` record includes `gate_reason`, raw HTTP status when a probe occurred, and structured `dorks` (`engine`, `label`, `url`). Confirmed Weibo and Bilibili profiles additionally fetch their latest 5 public items from each platform's public JSON endpoint into `evidence.recent_posts`.

---

## Pipeline architecture and project layout

```
Seeds (username / domain / email / phone / org / asn)
  │
  ▼ ① canonicalise + ScopeGuard checks + create run_id and Phase 1 jobs
  ▼ ②③④ fixed worker pool consumes Thread::Queue
        ├─ static collectors (offline phone metadata / RDAP / DNS / CT / IP / Wayback / code / email / China platforms)
        ├─ Social::SiteCollector × selected sites
        └─ declarative YAML/JSON collectors
  ▼ results: fill defaults → recompute fingerprint → dedupe/merge → derive subdomains and public IPs
  ▼ ⑤ Phase 2: passive DNS resolution for discovered subdomains (max_subdomain_resolves)
  ▼     Phase 3: ip_infra for public IPs (max_ips)
  ▼ sort → diff vs previous run → build entity graph → extract high-confidence links
  ▼ ⑥ persist SQLite (runs/results/observations/nodes/edges) → emit finished
  ▼ CLI / TUI exports JSON / CSV / Markdown and prints the terminal summary
```

The directory layout follows the Ruby-gem layering of `ctkqiang/spectre`:

```text
HongLing/
├── exe/hongling                         # gem executable
├── hongling.gemspec / Gemfile / Rakefile / Makefile
├── lib/hongling.rb                      # HongLing.call + requires
├── lib/hongling/
│   ├── application.rb                  # CLI entry, global flags, first-run language, dispatch
│   ├── commands/                       # init scan sites catalog collectors config db doctor history graph interactive base
│   ├── config.rb / errors.rb / i18n.rb / version.rb
│   ├── locales/en.rb / zh.rb           # all CLI, report and TUI strings
│   ├── models/                         # seed result run graph
│   ├── services/                       # canonicalizer scope_guard rate_limiter proxy http_client gate_detector
│   │                                   # phone_number recent_posts dns_resolver hosting_classifier language_setup clipboard
│   ├── collectors/
│   │   ├── base.rb dorks.rb declarative.rb registry.rb
│   │   ├── platforms/                  # manifest.rb (platforms.yaml loading, deep merge, validation)
│   │   ├── social/                     # manifest.rb checker.rb (declarative site rules, reads platforms.yaml)
│   │   ├── malaysia/                   # 9 Malaysian public-record collectors (offline MyKad/SSM + public pages)
│   │   ├── cn_social/                  # platform.rb generic_platform.rb + 19 platform handlers + registry.rb
│   │   ├── osint_framework/catalog.rb  # bundled catalog loader, search, next pivots
│   │   ├── phone_metadata/             # intel.rb (offline phone metadata)
│   │   ├── domain_dns/ ip_infra/ archives/ public_code/ email_metadata/
│   ├── pipeline/                       # engine.rb diff.rb outcome_loader.rb
│   ├── correlation/                    # graph_builder.rb analyzer.rb
│   ├── store/                          # database schema run/result/graph/cache repositories workspace
│   ├── report/                         # json_report csv_report markdown_report exporter terminal_report
│   ├── ui/                             # theme.rb renderer.rb (CJK widths, rounded panels, tables, badges)
│   ├── tui/                            # model.rb renderer.rb app.rb (full-screen console)
│   └── mcp/                            # tools.rb resources.rb prompts.rb server.rb (LLM stdio MCP server)
├── mcp/                                # standalone server.rb, client config examples, Chinese/English MCP docs
├── data/                               # platforms.yaml osint_framework.json phone_countries.yaml sites.json (upstream snapshot) README.md
├── configs/                            # config.yaml collectors.d/example.yaml
├── docs/assets/                        # Carbon-style TUI screenshots (English and Chinese)
├── tools/                              # tui_preview.rb carbon_render.py build_platforms_yaml.rb
├── packaging/ + Formula/               # Debian / Chocolatey / Termux / Homebrew
├── test/                               # offline Minitest suite
└── .github/workflows/                  # ci.yml release.yml
```

- Every human-facing code comment is written in Chinese and explains invariants/trade-offs; there are no decorative banner separators.
- Core abstractions: `Collectors::Base` (`collect(env, target, emit)`), `Collectors::Job`, `Services::HttpClient`, `Store::Workspace`, `Pipeline::Engine`. Adding a built-in collector means subclassing `Base` and registering it in `Registry.build_default`.

---

## Data model and SQLite schema

The workspace database defaults to `<data_dir>/hongling.sqlite3` (WAL mode, foreign keys on, `PRAGMA user_version` migrations).

| Table | Purpose |
| --- | --- |
| `runs` | Per-run metadata: `id`, status (running/completed/cancelled/failed), locale, timestamps, identity key, seed and option snapshots (scope rules, safe proxy label), previous run, summary, error |
| `results` | Normalised records: `run_id`, `fingerprint`, `status`, `kind`, `source`, `category`, `subcategory`, `platform`, `target_type/value`, `title`, `url`, `profile_url`, `confidence`, `slug`, `snippet`, `evidence_json`, `dorks_json`, `tags_json`, `raw_meta_json`, `first_seen`, `last_seen` |
| `observations` | Tracks `(identity_key, fingerprint)` across runs: `first_seen`, `last_seen`, `last_status`, `last_run_id` |
| `nodes` / `edges` | Stored graph snapshot per run (node attributes JSON, edge evidence JSON and confidence) |
| `http_cache` | Raw response cache: method, URL, status, final URL, headers, full body BLOB, SHA-256, ETag, Last-Modified, fetch/expiry timestamps |

**Result states**: `FOUND`, `GATED_MANUAL`, `NOT_FOUND`, `ERROR`, `SKIPPED` (e.g. a `regexCheck` mismatch with no request).

**Fingerprint**: `SHA-256(source, category, platform, target_type, target_value, slot)`. Status is excluded; `slot` is `slug` when present, otherwise the normalised `profile_url` (only for FOUND/GATED_MANUAL). A `GATED_MANUAL → FOUND` upgrade therefore keeps the fingerprint and `first_seen`, and negative results are not perturbed by changing query strings.

**Dual provenance**: `raw_meta_json` records `request_url`, `method`, `http_status`, `final_url`, `content_type`, `bytes`, `duration_ms`, `cache_hit`, `stale_cache`, `attempts`, `cache_key`, `body_sha256`, `truncated`, `redirects`, etc.; the complete body lives in `http_cache` under the same `cache_key`. Link-only results (WeChat, email format, keyless HIBP/OTX, Juejin nicknames) explicitly set `probe_performed: false`.

---

## Correlation graph and diffing

### Graph schema

- **Nodes (9)**: `Username`, `Profile`, `Domain`, `Subdomain`, `IP`, `ASN`, `Repo`, `Org`, `Phone`. A phone seed and `phone_info` result merge into a `Phone` node carrying E.164, country/region, line type, carrier, area code/city and source attributes.
- **Edges (5)**: `HAS_PROFILE`, `RESOLVES_TO`, `HOSTED_IN`, `MENTIONS`, `RELATED_TO`, with concrete semantics in `label`.
- Only `FOUND` results enter the graph; `GATED_MANUAL` never pollutes confirmed entities.
- Cross-platform examples:
  - `Username -[HAS_PROFILE]-> Profile(github)`, `Profile(gitee)`, `Profile(bilibili)`… form identity clusters;
  - a GitHub profile `blog` matching the seed domain → `Profile -[MENTIONS:profile_website]-> Domain`; other blog domains → `RELATED_TO` for further pivoting;
  - `company` → `Profile -[RELATED_TO:affiliated_org]-> Org`;
  - `twitter_username` → `Profile -[RELATED_TO:twitter_username|same_handle_as_seed]-> Username`;
  - public emails → `MENTIONS:public_email|seed_email_matches`; Gravatar linked accounts → `Profile -[RELATED_TO:linked_account]-> Profile`, and when a linked account's username equals the seed username, `Username -[HAS_PROFILE:gravatar_linked_handle]-> Profile` as well;
  - repositories: `owns_repo`, `homepage`, `repo_description`;
  - domains: `certificate_transparency`, `passive_dns`, `RESOLVES_TO` (A/AAAA/subdomain resolution), `nameserver`, `mx`, `mail_provider`, `spf_include`, `spf_provider`, `registrar`;
  - IPs: `HOSTED_IN:announced_by -> ASN`, `ASN -[RELATED_TO:operated_by|registered_org]-> Org`; archived snapshots aggregate into Domain attributes `archives_count` and the latest replay link.
- `Correlation::Analyzer` extracts `identity_clusters` (confirmed profiles per username) and `cross_links` limited to identity-bearing labels with confidence ≥ 0.7, keeping nameserver/MX/IP-ownership edges out of the narrative.

### Run diffing

Each run locates the most recent completed or cancelled run with the same `identity_key` (hash of canonical seeds; username/organisation case-insensitive):

- `new`: actionable FOUND / GATED_MANUAL findings seen for the first time;
- `upgraded`: previous `GATED_MANUAL`, current `FOUND` (same fingerprint);
- `downgraded`: previously FOUND / GATED_MANUAL now ERROR / NOT_FOUND / GATED_MANUAL or absent (`MISSING`);
- `new_findings = new + upgraded`, shown in terminal/TUI badges, JSON `summary.new_findings` and the Markdown “new findings” section.

---

## Reports

`--output` accepts `json`, `csv`, `md` (`markdown` alias) and `none`; files are named `hongling-<run_id>.<ext>`.

- **JSON** (`schema: hongling.report.v1`): `generated_at`, `app_version`, `locale`, `run` (seeds including `phone`, categories, options, scope snapshot, duration), `summary`, `diff`, `results` (with `evidence` containing phone metadata and `recent_posts`, `dorks`, `raw_meta`, `first_seen`, `last_seen`), `graph`, `correlations`, `next_steps` (OSINT Framework tool suggestions).
- **CSV**: stable English headers `run_id,status,kind,source,category,subcategory,platform,target_type,target_value,title,url,profile_url,confidence,first_seen,last_seen,snippet,evidence,dorks,raw_meta`; nested values are compact JSON strings.
- **Markdown**: follows the run locale. Metadata table, summary counts, new/upgraded/downgraded sections, identity clusters and cross-entity link tables, FOUND table, **recent social posts (latest 5 per platform with date, linked title, type and summary)**, GATED_MANUAL table with complete manual and dork links, ERROR table, SKIPPED/NOT_FOUND summaries, graph edge list, OSINT Framework next pivots with links/descriptions, and the scope/passivity/provenance statement.
- **Terminal summary**: grouped sections `FOUND (N)`, `GATED_MANUAL (N)`, `ERROR (N)`, `SKIPPED (N)`, `NOT_FOUND (N)`; tables for FOUND/GATED/ERROR (capped at 30 rows with a pointer to the full reports); confirmed profiles with public activity show a `Recent social posts` section after FOUND (date, title and link for the latest 5 items per platform); compact grids for NOT_FOUND/SKIPPED. CJK widths and ANSI-safe truncation keep both languages aligned.
- **Clean internal source names**: global platform and platform-handler results expose `source`/`subcategory` as `platform`; Markdown, terminal, CSV, JSON and TUI no longer append legacy internal source suffixes; `run.options` uses `platform_handlers` / `global_platforms`; old stored runs are normalised on load with fingerprints recomputed; OSINT Framework next-step suggestions filter out upstream-named tools.

---

## Configuration

See [`configs/config.yaml`](configs/config.yaml) for the fully commented sample. Key settings:

| Key | Default | Description |
| --- | --- | --- |
| `language` | `null` | `zh` / `en`; saved after the first interactive prompt |
| `ui.theme` | `crimson` | TUI colour theme: `crimson` / `matrix` / `amber` / `ice` / `mono` (cycle with `←/→` in Settings) |
| `data_dir` | `<config_dir>/data` | Root for SQLite, reports and cache |
| `collectors_dir` | `<config_dir>/collectors` | Declarative collector directory |
| `platforms_file` | auto-discovers `<config_dir>/platforms.yaml` | Explicit unified platform manifest; same `id` deep-merges, new `id` appends |
| `sites_file` | `null` | Legacy JSON/YAML site manifest override; replaces the global part of the platform manifest when set |
| `network.concurrency` | `12` | Worker threads (1–64) |
| `network.per_host_rps` | `1.0` | Per-host token-bucket rate |
| `network.timeout` / `open_timeout` | `10` / `5` | Read / connect timeout (seconds) |
| `network.retries` / `backoff_base` / `backoff_max` | `2` / `0.4` / `8.0` | Retry count and exponential backoff |
| `network.proxy` | `null` | `http://`, `https://`, `socks5://`, `socks5h://` |
| `network.offline` / `refresh` | `false` | Cache-only / bypass fresh cache |
| `network.cache_ttl` | `43200` | Response cache TTL (seconds) |
| `network.max_body_bytes` | `2097152` | Body read cap (marked `truncated` beyond it) |
| `scan.categories` / `cn_social` / `global_social` / `include_nsfw` | `all` / `true` / `true` / `false` | Scan defaults |
| `scan.max_ct_subdomains` / `max_subdomain_resolves` / `max_passive_dns` / `max_ips` / `max_archive_urls` / `max_repos` / `max_employee_followups` | `80` / `25` / `20` / `8` / `20` / `8` / `5` | Stage result caps; `max_employee_followups=0` disables employee-lead follow-up |
| `scan.sites_filter` | `[]` | Global site name/URL substring filter |
| `scope.allow_*` / `deny_*` | see sample | Allowed/denied domains, usernames (glob), ASNs |
| `scope.excluded_saas_domains` | 27 shared-hosting roots | Excluded third-party SaaS roots |
| `enrichment.github_token_env` / `hibp_api_key_env` / `otx_api_key_env` | env names | Only read from those environment variables; secrets never reach config, cache, evidence or reports |
| `enrichment.otx_enabled` | `false` | Register the OTX passive DNS collector |
| `output.formats` / `dir` | `[md, json]` / `reports` | Report formats and directory relative to data dir |

`hongling config set <key> <value>` handles typed keys across `language`, `ui.theme`, `network.*`, `scan.*`, `scope.*` lists, `enrichment.*` and `output.*`; `hongling config keys` lists every settable key.

---

## Declarative collectors

Drop a YAML/JSON file into `~/.config/hongling/collectors/` (or `--collectors-dir` / `config.collectors_dir`) to add a collector without touching code. A complete Hacker News Algolia example lives in [`configs/collectors.d/example.yaml`](configs/collectors.d/example.yaml):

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

- Placeholders: `{{username}}`, `{{domain}}`, `{{email}}`, `{{phone}}`, `{{org}}`, `{{asn}}`, `{{target}}`; URL-encoded in URLs, raw in templates, dorks and headers.
- `response.format` supports `json` and `text`; JSON supports `items_path`, field `mappings` and `found_if` (`exists`, `equals`, `contains`); text supports `must_contain_any`.
- Only `GET`/`HEAD` and `passive: true` are allowed. `404/410 → NOT_FOUND`; `401/403/429/451 → GATED_MANUAL` with dorks; `5xx` or parse failures → `ERROR`. A broken file is reported by `hongling collectors` / `hongling doctor` without affecting other collectors.

---

## Scope guard, passivity and OPSEC

- **Public sources only**: public pages, public JSON APIs, public DNS, Certificate Transparency and Wayback archives. No login automation, cookie replay, credential use, CAPTCHA solving, or auth bypass.
- **Scope guard**: `deny_*` wins; non-empty `allow_*` requires the seed to match; shared-hosting/SaaS roots are excluded by default; outbound requests allow only `http`/`https`, refuse embedded credentials, and are re-checked after every redirect hop. Allow lists constrain investigation targets, not public data providers such as RDAP or crt.sh.
- **Rate limits and polite fetching**: per-host token bucket (default 1 req/s) and bounded global concurrency; 429/5xx use exponential backoff and honour `Retry-After`; bodies beyond the cap are discarded and marked truncated.
- **Proxies**: used only when explicitly configured via `network.proxy` or `--proxy`, never implicitly from environment proxies; reports store only the credential-free `scheme://host:port`.
- **Offline and cache**: `--offline` opens no sockets and raises a clear offline-miss error when an entry is absent; expired entries may be served offline with `stale_cache`. 5xx, 408 and 429 responses are not cached.
- **Manual verification queue**: `GATED_MANUAL` is a pointer for a human investigator, not a confirmed finding. Respect platform terms and applicable law; use only for lawful, authorised investigation, defensive research or public-information verification.

---

## MCP server for LLM assistants

HongLing includes a zero-extra-dependency **Model Context Protocol (MCP) stdio server** so Claude Desktop, Cursor, VS Code, Cline, Continue and other LLM clients can use it as an investigation tool. Full client setup, tool reference and protocol details live in [`mcp/README_EN.md`](mcp/README_EN.md) (Chinese: [`mcp/README.md`](mcp/README.md)).

```bash
hongling mcp        # installed gem: run the MCP server on stdin/stdout
ruby mcp/server.rb  # run directly from a source checkout (loads Bundler and lib/)
```

Claude Desktop / Cursor configuration example (more in [`mcp/config/`](mcp/config)):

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

- **8 tools**: `hongling_scan` (full passive scan accepting username/domain/email/phone/org/asn seeds and returning a compact summary, FOUND / GATED_MANUAL / optional NOT_FOUND findings including `recent_posts`, errors, identity clusters, graph statistics and optional report paths), `hongling_history` (list / show / diff), `hongling_graph` (summary / json / dot), `hongling_sites`, `hongling_catalog`, `hongling_collectors`, `hongling_doctor`, and `hongling_config` (get / set / keys / path; change settings only when the user asks).
- **7 resources**: `hongling://guide` (bilingual playbook), `hongling://config`, `hongling://sites/cn`, `hongling://catalog/categories`, plus templates `hongling://runs/{run_id}`, `/graph` and `/markdown`.
- **3 prompts**: `plan_osint_investigation`, `review_gated_findings`, `explain_latest_diff`, steering the model through a focused scan, separation of confirmed vs manual-verification findings, graph highlights, diff explanations and OSINT Framework next pivots.
- **Model guardrails**: tool results provide both text JSON and `structuredContent`; `guidance` states that `GATED_MANUAL` is not a confirmed account and that `url` and `dorks` belong in a manual browser checklist. No login automation, CAPTCHA bypass, paywall bypass or private-account scraping is suggested. MCP exposes no arbitrary shell, SQL or file-read tool; every scan still passes through `ScopeGuard`.
- **Context-friendly**: `hongling_scan` returns at most 40 findings by default (`max_findings` up to 200, paginate with `offset`), with up to 10 errors separately; use `hongling_history show` for more instead of flooding the model with 483 platform rules and raw bodies.
- **Protocol**: newline-delimited JSON-RPC 2.0 over stdio with `initialize`, `tools/*`, `resources/*`, `prompts/*`, `ping`, `logging/setLevel`; protocol `2025-06-18` with `2025-03-26` / `2024-11-05` negotiation; error codes `-32700/-32600/-32601/-32602/-32002/-32603`; notifications receive no response; logs go to stderr only (`HONGLING_MCP_DEBUG=1`).

---

## Development and testing

```bash
bundle install
make test                      # verbose offline unit tests: prints every test name and timing (303 tests, 5,597 assertions)
QUIET=1 make test              # compact dot output for the same suite
make test-file FILE=test/tui_test.rb  # one test file in verbose mode by default (use TEST_ARGS to add flags)
make hooks                     # enable repo Git hooks (pre-commit syntax/YAML/whitespace, pre-push offline tests)
make lint                      # ruby -c over lib, exe, tools and test
make check                     # lint + tests + gem build
make preview                   # regenerate docs/assets/*.png with the real TUI / CLI renderers (needs Chrome/Chromium)
bundle exec ruby -Ilib exe/hongling --lang en --no-color doctor
```

Repo-local `.githooks/`: `make hooks` (invoked automatically by `make setup`) enables them through `core.hooksPath=.githooks`. `pre-commit` checks staged whitespace/conflict markers, Ruby syntax for staged `.rb` files and YAML parsing for staged `.yml/.yaml` files; `pre-push` runs the full offline test suite and Ruby syntax checks for all tracked Ruby files. For emergencies use `HONGLING_SKIP_HOOKS=1 git commit/push`; CI does not depend on local hooks.

Coverage includes canonicalisation/seeds (including Chinese mainland/international phone numbers and Malaysian MyKad)/config/locale key parity, offline phone parsing and collector, Malaysian offline MyKad/SSM and public-record collectors (including keyless Semak Mule public-endpoint scraping), company parsing and all nine company collectors (LinkedIn guest company page/public profiles/same-company recommendations, GitHub public members, Wikidata entity and SPARQL employer statements, GLEIF, official website JSON-LD/microdata/embedded JSON/HTML team cards/sitemap and path probes, candidate-domain verification, UK Companies House officers, Google web results and News RSS, keyless external assets/urlscan/InternetDB, website product/brand/related-organisation/domain/social relation extraction and graph edges), `--company` CLI and MCP `company` offline scans, latest-5 public post fetching and presentation, TUI responsive layouts across window sizes and colour-theme switching, SQLite storage and lifecycle, HTTP client behaviour against a local WEBrick server (redirects, retries, Retry-After, timeout, truncation, cache, offline/stale, cancellation), unified `platforms.yaml` loading/deep-merge/validation and user overrides, Facebook `manual_gated`, all three `GenericPlatform` strategies, declarative platform rule loading and all three evaluation modes, WAF gating, `{?}` expansion, declarative collectors, the 19 China platform handlers (including V2EX, CNBlogs, Douban, Ximalaya, Kuaishou and Toutiao), OSINT Framework catalog, RDAP/DNS/CT/HostSearch/OTX/Wayback/GitHub/GitLab/Gitee/package registries/email DNS/email format/HIBP/Gravatar, IP/ASN intelligence and hosting classification, graph correlation, diffing, real pipeline runs (two-run upgrade/downgrade diff and subdomain-to-IP enrichment), JSON/CSV/Markdown/terminal reports, every CLI subcommand (including an end-to-end offline scan from a prefilled SQLite cache that writes reports and then drives history/graph), and TUI frame geometry plus every tab interaction (including live result search, sorting, export, Live Feed parsing/rendering/filtering/pause/offline and error states, and the complete keyboard-help overlay); the MCP server has its own `test/mcp_test.rb` covering handshake, tools/resources/prompts, an offline end-to-end scan from a prefilled cache and the standalone `mcp/server.rb` subprocess. The TUI was additionally smoke-tested with real keypresses in a pseudo-terminal.

---

## Packaging and release

- **gem**: `hongling.gemspec` uses `git ls-files` and falls back to a filesystem scan when built from a source archive, excluding tests, docs, packaging scripts and screenshots. Runtime dependencies: `sqlite3`, `csv`, `socksify`, `tty-reader`, `tty-screen`, `tty-cursor`.
- **CI/CD** (`.github/workflows/ci.yml`, `.github/workflows/pages.yml` + `.gitlab-ci.yml`): GitHub Actions runs the offline suite, gem build and CLI smoke tests on Ubuntu / Windows × Ruby 3.2 / 3.3 / 3.4, builds a `.deb` artifact on Ubuntu and deploys GitHub Pages (macOS is covered by `release.yml`, which builds and smoke-tests the self-contained binaries on `macos-26` / `macos-15-intel`; main CI does not depend on the easily queued macOS hosted runner, so auto-tagging is not blocked). GitLab CI runs Ruby syntax and docs asset checks, the offline test matrix on `ruby:3.2-bookworm` / `ruby:3.3-bookworm` / `ruby:3.4-bookworm`, gem build, CLI smoke, `.deb` packaging and a `pages` job that deploys GitLab Pages on the default branch. Both pipelines trigger on merge requests, pushes and tags and match the local offline test suite. On GitHub, once the `main` test matrix and `.deb` build pass, the `auto-tag` job reads `lib/hongling/version.rb`: if `vX.Y.Z` does not exist it creates and pushes an annotated tag and dispatches `release.yml` through `workflow_dispatch`; if the tag exists but its GitHub Release is missing and no release run is active it retries the release dispatch; when both exist it skips. `release.yml` also accepts a manual `tag` workflow-dispatch input for re-running a release by tag.
- **GitLab Observability (pipeline telemetry)**: `.gitlab-ci.yml` sets `GITLAB_OBSERVABILITY_EXPORT=traces,metrics,logs`, so once Observability is enabled for the GitLab project, CI/CD traces, metrics and logs are exported automatically with no extra job or application code changes. The endpoint and ingestion settings are managed from [GitLab Observability setup](https://gitlab.com/ctkqiang/hongling/-/observability/setup). If the instance enforces ingest tokens, add a Masked `GITLAB_OBSERVABILITY_TOKEN` under **Settings → CI/CD → Variables**; no token is ever stored in the repository. This telemetry covers the CI/CD pipeline only — the HongLing CLI/TUI runtime remains zero-telemetry.
- **Release** (`.github/workflows/release.yml`, `.github/workflows/gitee-sync.yml`, `.gitlab-ci.yml` and `.workflow/release.yml`): when dispatched by the `main` auto-tag job or on `v*` tags, runs tests, builds and smoke-tests Tebako self-contained binaries on five platforms, builds the gem and `.deb`, runs `gem push` when `RUBYGEMS_API_KEY` is set, creates a GitHub Release with the gem, `.deb`, five platform binaries and `SHA256SUMS`, computes the source-tarball `sha256` and updates `Formula/hongling.rb`; the `gitlab` job in `release.yml` pushes the matching tag and triggers the GitLab tag pipeline when `GITLAB_TOKEN` is configured; GitLab CI `release:gitlab` then builds Linux x86_64 natively, mirrors the other four binaries from the same GitHub tag, uploads all assets to the GitLab Generic Package Registry and creates a GitLab Release; the `gitee` job mirrors assets when `GITEE_TOKEN` is configured (gzip-compressing platform binaries for Gitee's 100MB limit). The **Sync Releases (GitLab & Gitee)** workflow (and legacy `Gitee Release Sync`) backfills missing assets/releases, and `.github/workflows/sync-releases.yml` checks on `main` changes to sync scripts or `version.rb`. Configure `GITLAB_TOKEN` (GitLab PAT with `api` + `write_repository`) for full GitHub → GitLab → Gitee synchronization; missing tokens skip the corresponding platform with a notice. See [`packaging/gitlab/README.md`](packaging/gitlab/README.md).
- **Homebrew / Chocolatey / Termux**: formulas and scripts are included in the repository. Use local builds before the first release; publishing to public registries requires maintainer accounts/tokens.

---

## Known limitations

- Platforms behind login walls, CAPTCHAs or anti-bot gates (Weibo visitor wall, Xiaohongshu, Douyin, Zhihu, Tieba, CSDN, Juejin nicknames) intentionally return `GATED_MANUAL` with manual links; this is passive-by-design, not a defect.
- Personal WeChat accounts have no public lookup; the module only generates Sogou WeChat account/article search links.
- Public APIs differ in quota and stability: GitHub anonymous 60 req/h (`GITHUB_TOKEN` raises it), Gitee, HackerTarget, crt.sh and Wayback may rate-limit or serve maintenance pages, producing `GATED_MANUAL` or `ERROR`.
- Phone metadata is fully offline and covers only public calling codes, mobile allocation prefixes and major-city landline area codes; it never looks up caller identity and cannot guarantee current carrier ownership after mobile number portability. Unknown international calling codes are rejected as invalid. Recent posts cover only the public JSON endpoints of GitHub, Weibo, Bilibili, Hacker News and Reddit; rate limits, visitor walls or API changes silently skip that platform's posts without affecting the main profile finding.
- `data/platforms.yaml` (483 global rules + 19 Chinese platforms) and `data/osint_framework.json` are 2026-12-20 snapshots; site structures and site lists drift over time. Adjust or add platforms via `platforms.yaml` in the config directory or `platforms_file`. `data/sites.json` is only the raw global site-rule snapshot used to rebuild the manifest.
- PyPI user pages return a JavaScript challenge for all anonymous requests, making existence indistinguishable, so no PyPI collector is bundled; package registries cover npm, crates.io and Docker Hub.
- Publishing to RubyGems, a Homebrew tap, Chocolatey Community or distro repositories requires the repository owner's accounts and tokens; all packaging configuration and automation are already included.

---

<div align="center">

<h2>Support</h2>

<p>If you find this project useful, you are welcome to buy me a coffee</p>
<p><sub>Your support keeps this project maintained and improving</sub></p>

<br/>

<strong>WeChat donation QR code</strong><br/><br/>
<img src="docs/assets/wechat-donation.png"
     alt="WeChat donation QR code"
     width="240"
     style="border-radius: 12px; box-shadow: 0 4px 12px rgba(0,0,0,0.15);" />

<br/>
<br/>

</div>

---

## Licence

[MIT](LICENSE.txt) © 2027 哪吒网络安全的钟智强
