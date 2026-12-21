# frozen_string_literal: true

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚反贪污委员会（SPRM）公开腐败罪犯数据库页面查询。
      # 仅解析公开页面中 div-pesalah 区块；不登录、不提交表单、不绕过任何校验。
      class Sprm < Base
        URL = "https://www.sprm.gov.my/index.php?page_id=96"
        MAX_RESULTS = 5

        def initialize
          super(
            name: "my_sprm", category: "malaysia", inputs: [:ic],
            source: "sprm", subcategory: "malaysia", platform: "sprm",
            description_en: "SPRM public corruption-offender database check for a MyKad IC number",
            description_zh: "马来西亚反贪污委员会（SPRM）公开腐败罪犯数据库 IC 号码查询"
          )
        end

        def collect(env, target, emit)
          query = target[:value].to_s
          response = env.http.get(URL, headers: { "Accept" => "text/html,application/xhtml+xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => URL)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Access Denied", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "SPRM manual verification", url: URL, reason: reason,
              evidence: { "http_status" => status, "note" => "SPRM public page was blocked or required verification." },
              raw_meta: meta, dorks: [Dorks.raw("sprm", "SPRM corruption database", URL)],
              tags: %w[malaysia sprm corruption]
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(gated_result(
              target, kind: "manual", title: "SPRM manual verification", url: URL, reason: "sprm_http_#{status}",
              evidence: { "http_status" => status }, raw_meta: meta,
              dorks: [Dorks.raw("sprm", "SPRM corruption database", URL)], tags: %w[malaysia sprm corruption]
            ))
            return
          end

          matches = records(response.body).select { |record| matches_query?(record, query) }.first(MAX_RESULTS)
          if matches.empty?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "sprm_record", title: "SPRM: no matching public record",
              url: URL, confidence: 0.0,
              evidence: { "ic" => query, "note" => "Not found in the current first public list page; verify manually because the list is paginated." },
              raw_meta: meta, tags: %w[malaysia sprm corruption]
            ))
            return
          end

          matches.each do |record|
            emit.call(build_result(
              target, status: "FOUND", kind: "sprm_record",
              title: "SPRM: #{record['name'].to_s.empty? ? query : record['name']}", url: URL,
              confidence: 0.85,
              evidence: record.merge("query" => query, "source" => "SPRM public page"),
              raw_meta: meta, tags: %w[malaysia sprm corruption]
            ))
          end
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "sprm_record", title: "SPRM request failed",
                                 probe_performed: true, tags: %w[malaysia sprm corruption]))
        end

        private

        def records(html)
          chunks = html.to_s.split(/<div class="col-md-3 div-pesalah"/i).drop(1)
          chunks.map do |chunk|
            text = Services::Malaysia.strip_html(chunk.gsub(/<[^>]+>/, " | ")).gsub(/(?:\s*\|)+\s*/, " | ")
            {
              "name" => field(text, "Tertuduh"),
              "ic_masked" => field(text, "No Pengenalan Diri"),
              "state" => field(text, "Negeri"),
              "employer" => field(text, "Majikan"),
              "position" => field(text, "Jawatan"),
              "sentence" => field(text, "Hukuman"),
              "charge" => field(text, "Ringkasan Pertuduhan"),
              "law" => field(text, "Kesalahan"),
              "image_url" => chunk[/<img[^>]+src=["']([^"']+)["']/i, 1].to_s
            }.compact
          end
        end

        def field(text, label)
          match = text.match(/\|\s*#{Regexp.escape(label)}\s*\|\s*([^|]+)/i)
          value = match && match[1].strip
          value.to_s.empty? ? nil : value
        end

        def matches_query?(record, query)
          text = Services::Malaysia.strip_html(record.values.compact.join(" ")).downcase
          normalized = query.to_s.downcase.strip
          return true if !normalized.empty? && text.include?(normalized)

          ic = Services::Malaysia.normalize_ic(query)
          return false unless ic

          masked = record["ic_masked"].to_s
          prefix = ic[0, 8]
          masked.match?(/#{Regexp.escape(prefix)}X{2,}/i)
        end
      end
    end
  end
end
