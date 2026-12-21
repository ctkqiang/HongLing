# frozen_string_literal: true

module HongLing
  module MCP
    # MCP 提示词模板：给 LLM 客户端提供可直接调用的调查规划、人工核验整理与差异解读工作流。
    class Prompts
      DEFINITIONS = [
        {
          "name" => "plan_osint_investigation",
          "title" => "Plan a passive OSINT investigation",
          "description" => "Turn a target (username, domain, email, phone, org/company or ASN) into a safe, staged HongLing investigation plan: choose categories and site filters, call hongling_scan, and report confirmed vs gated findings.",
          "arguments" => [
            { "name" => "target", "description" => "The seed to investigate, e.g. 'username blue', 'domain example.com', 'email analyst@example.com' or 'phone +8613800138000'.", "required" => true },
            { "name" => "goal", "description" => "What the user wants to learn or verify (optional).", "required" => false }
          ]
        },
        {
          "name" => "review_gated_findings",
          "title" => "Review GATED_MANUAL findings",
          "description" => "Read a stored run and turn its GATED_MANUAL records into a concise human verification checklist with links and gate reasons, without claiming blocked platforms as confirmed accounts.",
          "arguments" => [
            { "name" => "run_id", "description" => "Stored run ID; omit or use 'latest'.", "required" => false }
          ]
        },
        {
          "name" => "explain_latest_diff",
          "title" => "Explain what changed since the previous run",
          "description" => "Compare a run with its previous run and explain new findings, GATED_MANUAL-to-FOUND upgrades, downgrades and disappearances for the user.",
          "arguments" => [
            { "name" => "run_id", "description" => "Stored run ID to compare; omit or use 'latest'.", "required" => false }
          ]
        }
      ].freeze

      def initialize(env: ENV)
        @env = env
      end

      def list
        DEFINITIONS
      end

      def get(name, arguments = {})
        args = (arguments || {}).transform_keys(&:to_s)
        case name.to_s
        when "plan_osint_investigation"
          target = args["target"].to_s.strip
          raise ArgumentError, "target is required" if target.empty?

          text = plan_text(target, args["goal"].to_s.strip)
          { "description" => "Plan a passive HongLing investigation for #{target}", "messages" => [user_message(text)] }
        when "review_gated_findings"
          run_id = args["run_id"].to_s.strip
          run_id = "latest" if run_id.empty?
          text = <<~TEXT
            Use the HongLing MCP tools to review manual-verification items for run `#{run_id}`.

            1. Call `hongling_history` with {"action":"show","run_id":"#{run_id}","max_findings":100,"offset":0}.
            2. Group `GATED_MANUAL` findings by platform. For each item list: platform, target, gate_reason, confidence, the primary URL and the ready-to-open dorks (keep at most 3 links per item, prioritising the platform's own search link and Baidu/Bing/Google).
            3. Never describe a GATED_MANUAL item as a confirmed account. Explain briefly why it is gated (login wall, CAPTCHA/anti-bot control, visitor system, or link-only platform such as WeChat).
            4. Do not suggest logging in with someone else's credentials, solving CAPTCHAs automatically, scraping private accounts, or bypassing access controls.
            5. Finish with a short manual checklist the user can work through in a browser, and mention that confirmed FOUND findings are listed separately in the run summary.

            Respond in the user's preferred language (Chinese or English) and stay concise.
          TEXT
          { "description" => "Review GATED_MANUAL items for run #{run_id}", "messages" => [user_message(text)] }
        when "explain_latest_diff"
          run_id = args["run_id"].to_s.strip
          run_id = "latest" if run_id.empty?
          text = <<~TEXT
            Use the HongLing MCP tools to explain what changed in run `#{run_id}`.

            1. Call `hongling_history` with {"action":"diff","run_id":"#{run_id}"}.
            2. If the diff is a baseline (no previous run), say so clearly and summarise the current FOUND and GATED_MANUAL counts using `hongling_history` action=show instead of inventing changes.
            3. Otherwise group the diff into: new FOUND findings, new GATED_MANUAL items, upgraded findings (GATED_MANUAL → FOUND, now with the same fingerprint and first_seen), downgraded or missing findings, and unchanged FOUND count.
            4. Call out identity clusters or cross-entity links when they help explain why something is new.
            5. Keep GATED_MANUAL clearly separated from confirmed findings and avoid overstating confidence.

            Respond in the user's preferred language (Chinese or English) with a compact bullet summary and at most one small table.
          TEXT
          { "description" => "Explain run diff for #{run_id}", "messages" => [user_message(text)] }
        else
          raise ArgumentError, "Unknown prompt: #{name}"
        end
      end

      private

      def user_message(text)
        { "role" => "user", "content" => { "type" => "text", "text" => text } }
      end

      def plan_text(target, goal)
        goal_line = goal.empty? ? "" : "\nUser goal: #{goal}\n"
        <<~TEXT
          Plan and run a strictly passive HongLing OSINT investigation for: #{target}.#{goal_line}
          Follow this workflow and use the HongLing MCP tools:

          1. Turn the target into the right seed fields for `hongling_scan` (username, domain, email, phone, org/company, or asn). If the target is ambiguous, state your assumption instead of guessing silently.
          2. Pick the smallest useful scope first: choose a subset of `categories` and, for global social checks, pass a `sites` filter such as ["GitHub","GitLab","Gitee"] and set `platform_handlers` as appropriate. Avoid scanning all 482 global platform rules unless the user asks for exhaustive coverage.
          3. Call `hongling_scan` with those arguments. Do not set `offline` unless the user asks for cache-only mode.
          4. Interpret the result:
             - FOUND items are evidence-backed; cite the platform, URL and the most relevant evidence fields (email, blog, company, GitHub/Gitee profile, ASN, DNS, phone country/carrier/city, etc.). If a social profile includes `recent_posts`, summarise the latest 5 public posts with their dates and links. Company `employee_lead` items are public leads (a small LinkedIn guest-page sample, opt-in GitHub public members, Wikidata executives, website team pages), not a complete employee roster.
             - GATED_MANUAL items are NOT confirmed findings. List them in a separate "manual verification" section with the primary link, 1–3 dorks and the gate reason, so the user can verify in a browser.
             - ERROR items mean an upstream failure or rate limit, not absence.
          5. If there are more findings than returned, continue with `hongling_history` action=show using `offset` / `max_findings` instead of re-running the scan.
          6. Use `hongling_graph` (summary) to describe identity clusters and high-confidence cross-entity links, and `hongling_catalog` to suggest 2–4 relevant OSINT Framework next tools for the categories that were run.
          7. Never log in, solve CAPTCHAs, use credentials, scrape private WeChat accounts, or suggest bypassing access controls. Remind the user to only investigate targets they are authorised to assess.

          Reply in the user's preferred language (Chinese or English) with: a short summary, confirmed findings, manual verification items, relationship highlights, and suggested next steps.
        TEXT
      end
    end
  end
end
