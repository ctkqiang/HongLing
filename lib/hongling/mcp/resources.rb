# frozen_string_literal: true

require "json"

module HongLing
  module MCP
    # 读取不存在的 MCP 资源时抛出，Server 会返回 -32002。
    class UnknownResourceError < StandardError; end

    # MCP 资源：把常用只读上下文（操作指南、配置、中国平台、OSINT Framework 分类、历史运行简报）
    # 以 URI 形式暴露给 LLM 客户端，客户端可以把它们作为上下文附件而不是工具输出。
    class Resources
      STATIC = [
        {
          "uri" => "hongling://guide", "name" => "operator-guide", "title" => "HongLing operator guide",
          "description" => "Bilingual playbook for LLM assistants: passive-only rules, recommended workflow, how to interpret FOUND vs GATED_MANUAL and how to present manual verification links.",
          "mimeType" => "text/markdown"
        },
        {
          "uri" => "hongling://config", "name" => "config", "title" => "Current configuration",
          "description" => "Effective HongLing configuration with defaults merged. Secrets are never stored in config; only environment variable names appear.",
          "mimeType" => "application/json"
        },
        {
          "uri" => "hongling://sites/cn", "name" => "sites-cn", "title" => "China platform handlers",
          "description" => "Enabled China/custom platform handlers from platforms.yaml (19 built-in handlers plus user-added entries) with handle normalisation notes and private/gated behaviour.",
          "mimeType" => "application/json"
        },
        {
          "uri" => "hongling://catalog/categories", "name" => "catalog-categories", "title" => "OSINT Framework categories",
          "description" => "Top-level categories and recursive tool counts from the bundled OSINT Framework snapshot.",
          "mimeType" => "application/json"
        }
      ].freeze

      TEMPLATES = [
        {
          "uriTemplate" => "hongling://runs/{run_id}", "name" => "run-summary", "title" => "Stored run summary",
          "description" => "Run summary, findings, correlations and graph statistics for a stored run_id. Use 'latest' for the newest run.",
          "mimeType" => "application/json"
        },
        {
          "uriTemplate" => "hongling://runs/{run_id}/graph", "name" => "run-graph", "title" => "Stored run entity graph",
          "description" => "Bounded node and edge lists for a stored run.",
          "mimeType" => "application/json"
        },
        {
          "uriTemplate" => "hongling://runs/{run_id}/markdown", "name" => "run-markdown", "title" => "Stored run Markdown brief",
          "description" => "The full bilingual Markdown operator brief rendered on demand from stored results and graph.",
          "mimeType" => "text/markdown"
        }
      ].freeze

      def initialize(env: ENV, tools: nil, lang: nil)
        @env = env
        @lang_override = lang.nil? ? nil : I18n.normalize(lang)
        @tools = tools || Tools.new(env: env, lang: lang)
      end

      def list
        STATIC
      end

      def templates
        TEMPLATES
      end

      def read(uri)
        uri = uri.to_s
        config = Config.new(env: @env)
        lang = @lang_override || config.language || I18n.from_env(@env)
        case uri
        when "hongling://guide"
          { "uri" => uri, "mimeType" => "text/markdown", "text" => guide(lang) }
        when "hongling://config"
          payload = { "path" => config.path, "exists" => config.exists?, "config" => config.to_h }
          { "uri" => uri, "mimeType" => "application/json", "text" => JSON.pretty_generate(payload) }
        when "hongling://sites/cn"
          payload = @tools.call("hongling_sites", { "scope" => "cn" })
          { "uri" => uri, "mimeType" => "application/json", "text" => JSON.pretty_generate(payload) }
        when "hongling://catalog/categories"
          payload = @tools.call("hongling_catalog", { "action" => "list" })
          { "uri" => uri, "mimeType" => "application/json", "text" => JSON.pretty_generate(payload) }
        when %r{\Ahongling://runs/([A-Za-z0-9_\-]+)/graph\z}
          payload = @tools.call("hongling_graph", { "run_id" => Regexp.last_match(1), "format" => "json" })
          { "uri" => uri, "mimeType" => "application/json", "text" => JSON.pretty_generate(payload) }
        when %r{\Ahongling://runs/([A-Za-z0-9_\-]+)/markdown\z}
          { "uri" => uri, "mimeType" => "text/markdown", "text" => render_markdown(config, lang, Regexp.last_match(1)) }
        when %r{\Ahongling://runs/([A-Za-z0-9_\-]+)\z}
          payload = @tools.call("hongling_history", { "action" => "show", "run_id" => Regexp.last_match(1), "max_findings" => 80 })
          { "uri" => uri, "mimeType" => "application/json", "text" => JSON.pretty_generate(payload) }
        else
          raise UnknownResourceError, "Unknown resource: #{uri}"
        end
      rescue ToolError => e
        raise UnknownResourceError, e.message
      end

      private

      def render_markdown(config, lang, run_id)
        workspace = Store::Workspace.new(config).open
        begin
          run = if run_id == "latest"
                  workspace.runs.latest
                else
                  workspace.runs.find(run_id)
                end
          raise ToolError, "No runs saved yet." if run.nil?

          outcome = Pipeline::OutcomeLoader.load(workspace: workspace, run: run)
          catalog = begin
            Collectors::OsintFramework::Catalog.load_default
          rescue ManifestError
            nil
          end
          Report::MarkdownReport.new(outcome, catalog: catalog, generated_at: Time.now.utc).render
        ensure
          workspace.close
        end
      end

      def guide(lang)
        if lang.to_s == "zh"
          <<~GUIDE
            # 红绫（HongLing）LLM 调查指南

            红绫是严格被动的 OSINT 调查流水线：只查询公开页面、公开 API、公共 DNS、证书透明日志、网页归档和已缓存的公开响应。它不会登录账号、保存 Cookie、使用凭据、破解验证码或抓取微信私域账号。使用这些 MCP 工具时，你也必须遵守同样的边界。

            ## 推荐流程

            1. 先确认种子与授权：明确要调查的用户名、域名、邮箱、电话号码、机构/公司或 ASN，以及调查目的；只调查你有合法授权或正当公开信息核查需求的对象。
            2. 快速试探：调用 `hongling_scan`，优先用 `sites`（如 `["GitHub","GitLab"]`）和较小的 `categories` 子集，避免第一次就跑 483 个全球平台规则。
            3. 解读结果：
               - `FOUND`：来自公开接口或公开页面的明确正向证据，可结合 `evidence` 与 `url` 说明依据。电话号码结果（`phone_metadata`）仅是离线 E.164 元数据；社交档案可能带最多 5 条 `recent_posts`，请按日期与链接概述最近动态；公司调查的 `employee_lead` 是公开线索（LinkedIn 访客页少量公开样例、GitHub 主动公开的组织成员、Wikidata 高管/董事、官网团队页），不是完整员工名册；发现后会自动执行 `person_followup` 后续公开调查并输出 `person_profile` / `person_media_mention`（GitHub 精确同名公开档案与 Google News 姓名+公司报道，数量受 `scan.max_employee_followups` 限制）。
               - `GATED_MANUAL`：被登录墙、验证码、反爬策略拦截，或属于仅生成链接的平台（微信、邮箱格式、无密钥 HIBP/OTX、掘金昵称）。**它不是已确认发现**，必须把 `url` 与 `dorks` 交给用户在浏览器中人工核验，不要写成“已找到账号”。
               - `NOT_FOUND` / `ERROR`：分别代表否定结果与上游错误/限流，不要把错误说成不存在。
            4. 继续读取：需要更多结果时，用 `hongling_history` 的 `show`（配合 `offset` / `max_findings`）或 `hongling_graph` 查看完整图谱与关联。
            5. 对比变化：再次扫描同一组种子后，用 `hongling_history` 的 `diff` 解释新增、`GATED_MANUAL → FOUND` 升级与降级/消失。
            6. 工具线索：用 `hongling_catalog` 按已启用的分类推荐 OSINT Framework 中的下一步工具，用 `hongling_sites` 查看平台策略。
            7. 报告：需要落盘时传 `write_reports: true`，并在回复中给出报告文件名。

            ## 回复要求

            - 使用用户的语言（中文或 English）回复，保持简洁、可操作。
            - 把已确认发现与待人工核验项分开列出；人工核验项附上链接与阻塞原因。
            - 说明隐私与合规边界，不提供绕过登录、验证码、付费墙或访问控制的建议。
            - 不要把 GATED_MANUAL、猜测或传闻写成事实。
          GUIDE
        else
          <<~GUIDE
            # HongLing LLM investigation guide

            HongLing is a strictly passive OSINT pipeline: it only reads public pages, public APIs, public DNS, Certificate Transparency logs, web archives and previously cached public responses. It never logs in, stores cookies, uses credentials, solves CAPTCHAs or scrapes private WeChat accounts. You must follow the same boundaries when using these MCP tools.

            ## Recommended workflow

            1. Confirm seeds and authorisation: identify the username, domain, email, phone, organisation/company or ASN, the investigative goal, and make sure the investigation is lawful and authorised.
            2. Start small: call `hongling_scan`, preferably with a `sites` filter (e.g. `["GitHub","GitLab"]`) and a focused `categories` subset, before running all 483 global platform rules.
            3. Interpret results:
               - `FOUND`: positive evidence from a public API or public page; cite `evidence` and `url`. Phone results (`phone_metadata`) are offline E.164 metadata only; social profiles may include up to 5 `recent_posts` to summarise with dates and links. Company `employee_lead` results are public leads (a small LinkedIn guest-page sample, opt-in GitHub public members, Wikidata executives/directors, website team pages), not a complete employee roster; discovered leads automatically trigger `person_followup` checks that emit `person_profile` / `person_media_mention` results (exact-name GitHub profiles and Google News name+company coverage, capped by `scan.max_employee_followups`).
               - `GATED_MANUAL`: blocked by a login wall, CAPTCHA/anti-bot gate, or a link-only platform (WeChat, email format, keyless HIBP/OTX, Juejin/Ximalaya/Kuaishou/Toutiao nicknames). It is **not a confirmed finding**: give the user the `url` and `dorks` for manual browser verification and never describe it as a confirmed account.
               - `NOT_FOUND` / `ERROR`: negative checks versus upstream errors/rate limits; never present an error as “does not exist”.
            4. Read more: use `hongling_history` with `action=show` (`offset` / `max_findings`) or `hongling_graph` for full correlations.
            5. Compare changes: after re-running the same seeds, use `hongling_history` `action=diff` to explain new findings, `GATED_MANUAL → FOUND` upgrades, downgrades and disappearances.
            6. Next pivots: use `hongling_catalog` to recommend OSINT Framework tools for the enabled stages, and `hongling_sites` to inspect platform behaviour.
            7. Reports: pass `write_reports: true` when the user wants files, then mention the report filenames.

            ## Response rules

            - Reply in the user's language (Chinese or English), concisely and actionably.
            - Separate confirmed findings from items needing manual verification; include links and the gate reason for the latter.
            - State privacy and compliance boundaries; never suggest bypassing logins, CAPTCHAs, paywalls or access controls.
            - Never present GATED_MANUAL items, guesses or rumours as facts.
          GUIDE
        end
      end
    end
  end
end
