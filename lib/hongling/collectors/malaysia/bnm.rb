# frozen_string_literal: true

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚国家银行（BNM）金融消费者警示名单公开页面检索。
      # 页面受 Cloudflare 保护时按严格被动原则降级为 GATED_MANUAL，不尝试绕过挑战。
      class Bnm < Base
        URL = "https://www.bnm.gov.my/financial-consumer-alert-list"
        MAX_RESULTS = 5

        def initialize
          super(
            name: "my_bnm", category: "malaysia", inputs: [:org],
            source: "bnm_alert_list", subcategory: "malaysia", platform: "bnm_alert_list",
            description_en: "Bank Negara Malaysia financial consumer alert list search by company name or website",
            description_zh: "马来西亚国家银行（BNM）金融消费者警示名单按公司名或网站检索"
          )
        end

        def collect(env, target, emit)
          query = target[:value].to_s
          response = env.http.get(URL, headers: { "Accept" => "text/html,application/xhtml+xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => URL)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Access Denied", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "BNM consumer alert list manual check", url: URL, reason: reason,
              evidence: { "http_status" => status, "note" => "BNM public alert list is behind a browser challenge; verify manually." },
              raw_meta: meta, dorks: [Dorks.raw("bnm_alert_list", "BNM Financial Consumer Alert List", URL)],
              tags: %w[malaysia bnm alert_list]
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(gated_result(
              target, kind: "manual", title: "BNM consumer alert list manual check", url: URL, reason: "bnm_http_#{status}",
              evidence: { "http_status" => status }, raw_meta: meta,
              dorks: [Dorks.raw("bnm_alert_list", "BNM Financial Consumer Alert List", URL)],
              tags: %w[malaysia bnm alert_list]
            ))
            return
          end

          entries = parse_entries(response.body)
          if entries.empty?
            emit.call(gated_result(
              target, kind: "manual", title: "BNM consumer alert list manual check", url: URL, reason: "bnm_table_not_found",
              evidence: { "http_status" => status, "note" => "Could not locate the alert table in the public page." },
              raw_meta: meta, dorks: [Dorks.raw("bnm_alert_list", "BNM Financial Consumer Alert List", URL)],
              tags: %w[malaysia bnm alert_list]
            ))
            return
          end

          needle = query.downcase.strip
          matches = entries.select do |entry|
            entry.values.any? { |value| value.to_s.downcase.include?(needle) }
          end.first(MAX_RESULTS)
          if matches.empty?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "bnm_alert", title: "BNM alert list: no matching entry",
              url: URL, confidence: 0.0,
              evidence: { "query" => query, "entries_scanned" => entries.length,
                          "note" => "Not found in the current public alert table; verify manually." },
              raw_meta: meta, tags: %w[malaysia bnm alert_list]
            ))
            return
          end

          matches.each do |entry|
            emit.call(build_result(
              target, status: "FOUND", kind: "bnm_alert",
              title: "BNM alert: #{entry['name']}", url: URL,
              confidence: 0.85,
              evidence: entry.merge("query" => query, "source" => "BNM Financial Consumer Alert List"),
              raw_meta: meta, tags: %w[malaysia bnm alert_list]
            ))
          end
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "bnm_alert", title: "BNM alert list request failed",
                                 probe_performed: true, tags: %w[malaysia bnm alert_list]))
        end

        private

        def parse_entries(html)
          tbody = html.to_s[/<tbody[^>]*>(.*?)<\/tbody>/im, 1]
          return [] unless tbody

          tbody.split(/<tr[^>]*>/i).drop(1).filter_map do |row|
            cells = row.scan(/<td[^>]*>(.*?)<\/td>/im).flatten.map { |cell| Services::Malaysia.strip_html(cell) }
            next if cells.reject(&:empty?).empty?

            {
              "name" => cells[0].to_s, "website" => cells[1].to_s, "date" => cells[2].to_s
            }
          end
        end
      end
    end
  end
end
