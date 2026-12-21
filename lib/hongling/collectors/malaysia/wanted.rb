# frozen_string_literal: true

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚皇家警察（PDRM/RMP）公开通缉名单页面查询。
      # 公开页面可能调整路径或仅展示姓名/年龄/照片；页面不可用时输出 GATED_MANUAL。
      class Wanted < Base
        URL = "https://www.rmp.gov.my/orang-dikehendaki"
        MAX_RESULTS = 5

        def initialize
          super(
            name: "my_wanted", category: "malaysia", inputs: [:ic],
            source: "pdrm_wanted", subcategory: "malaysia", platform: "pdrm_wanted",
            description_en: "PDRM/RMP public wanted-person list check for a MyKad IC number",
            description_zh: "马来西亚皇家警察（PDRM/RMP）公开通缉名单 IC 号码查询"
          )
        end

        def collect(env, target, emit)
          query = target[:value].to_s
          response = env.http.get(URL, headers: { "Accept" => "text/html,application/xhtml+xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => URL)
          status = response.status.to_i
          if status == 404 || (reason = Services::GateDetector.reason(response, extra_markers: ["Access Denied", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "PDRM wanted list manual check", url: URL,
              reason: status == 404 ? "wanted_page_not_found" : reason,
              evidence: { "http_status" => status, "note" => "Public wanted-list page is unavailable or gated; verify manually." },
              raw_meta: meta, dorks: [Dorks.raw("pdrm_wanted", "PDRM wanted list", URL)],
              tags: %w[malaysia pdrm wanted]
            ))
            return
          end
          if status >= 500 || !status.between?(200, 299)
            emit.call(error_result(
              target, RuntimeError.new("RMP wanted page returned HTTP #{status}"), kind: "wanted_record",
              title: "PDRM wanted list request failed", probe_performed: true, raw_meta: meta,
              tags: %w[malaysia pdrm wanted]
            ))
            return
          end

          entries = parse_entries(response.body)
          matches = entries.select { |entry| entry.values.any? { |value| value.to_s.downcase.include?(query.downcase) } }.first(MAX_RESULTS)
          if matches.empty?
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "wanted_record", title: "PDRM wanted list: no matching name",
              url: URL, confidence: 0.0,
              evidence: { "ic" => query, "entries_scanned" => entries.length, "note" => "Public list page does not necessarily expose IC numbers; verify manually." },
              raw_meta: meta, tags: %w[malaysia pdrm wanted]
            ))
            return
          end

          matches.each do |entry|
            emit.call(build_result(
              target, status: "FOUND", kind: "wanted_record",
              title: "PDRM wanted: #{entry['name']}", url: entry["photo_url"].to_s.empty? ? URL : entry["photo_url"],
              confidence: 0.75,
              evidence: entry.merge("query" => query, "source" => "PDRM public wanted list"),
              raw_meta: meta, tags: %w[malaysia pdrm wanted]
            ))
          end
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "wanted_record", title: "PDRM wanted list request failed",
                                 probe_performed: true, tags: %w[malaysia pdrm wanted]))
        end

        private

        def parse_entries(html)
          html.to_s.split(/<div class="wanted-person"/i).drop(1).map do |chunk|
            {
              "name" => Services::Malaysia.strip_html(chunk[/<h[1-3][^>]*>(.*?)<\/h[1-3]>/im, 1].to_s),
              "age" => Services::Malaysia.strip_html(chunk[/<span[^>]*class=["']age["'][^>]*>(.*?)<\/span>/im, 1].to_s),
              "photo_url" => chunk[/<img[^>]+src=["']([^"']+)["']/i, 1].to_s
            }
          end
        end
      end
    end
  end
end
