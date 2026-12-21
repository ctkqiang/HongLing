# frozen_string_literal: true

require "cgi/escape"
require "uri"

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚公开商业目录页面检索：按机构名关键词请求公开搜索页并解析结果条目。
      # 页面由前端动态渲染或改版时无法解析结果，此时输出 GATED_MANUAL 人工核查入口。
      class Company < Base
        BASE_URL = "https://malaysiayp.com/"
        MAX_RESULTS = 5

        def initialize
          super(
            name: "my_company", category: "malaysia", inputs: [:org],
            source: "malaysia_business_directory", subcategory: "malaysia", platform: "malaysia_business_directory",
            description_en: "Public Malaysian business directory search by organisation name",
            description_zh: "马来西亚公开商业目录按机构名称检索"
          )
        end

        def collect(env, target, emit)
          query = target[:value].to_s
          url = "#{BASE_URL}?s=#{URI.encode_www_form_component(query)}&location-address=&a=true"
          response = env.http.get(url, headers: { "Accept" => "text/html,application/xhtml+xml" }, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          if (reason = Services::GateDetector.reason(response, extra_markers: ["Just a moment...", "Access Denied", "captcha"]))
            emit.call(gated_result(
              target, kind: "manual", title: "Malaysian business directory manual search", url: url, reason: reason,
              evidence: { "http_status" => status }, raw_meta: meta,
              dorks: [Dorks.raw("malaysia_business_directory", "MalaysiaYP business directory", url)],
              tags: %w[malaysia company directory]
            ))
            return
          end
          if status == 404
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "company_listing", title: "Malaysian business directory: no results",
              url: url, confidence: 0.0, evidence: { "http_status" => status, "query" => query },
              raw_meta: meta, tags: %w[malaysia company directory]
            ))
            return
          end
          unless status.between?(200, 299)
            emit.call(error_result(
              target, RuntimeError.new("business directory returned HTTP #{status}"), kind: "company_listing",
              title: "Malaysian business directory request failed", probe_performed: true, raw_meta: meta,
              tags: %w[malaysia company directory]
            ))
            return
          end

          entries = parse_entries(response.body)
          if entries.empty?
            emit.call(gated_result(
              target, kind: "manual", title: "Malaysian business directory manual search", url: url, reason: "directory_unparsed_or_empty",
              evidence: { "query" => query, "note" => "No server-rendered directory entries were found; the page may be client-rendered or have no matches." },
              raw_meta: meta, dorks: [Dorks.raw("malaysia_business_directory", "MalaysiaYP business directory", url)],
              tags: %w[malaysia company directory]
            ))
            return
          end

          entries.first(MAX_RESULTS).each do |entry|
            emit.call(build_result(
              target, status: "FOUND", kind: "company_listing",
              title: entry["name"].to_s.empty? ? query : entry["name"], url: url,
              confidence: 0.7,
              evidence: entry.merge("query" => query, "source" => "MalaysiaYP public directory"),
              raw_meta: meta, tags: %w[malaysia company directory]
            ))
          end
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "company_listing", title: "Malaysian business directory request failed",
                                 probe_performed: true, tags: %w[malaysia company directory]))
        end

        private

        def parse_entries(html)
          source = html.to_s
          chunks = source.split(/<h3[^>]*>/i).drop(1)
          chunks.filter_map do |chunk|
            name = Services::Malaysia.strip_html(chunk.split(%r{</h3>}i).first.to_s)
            next if name.empty?

            {
              "name" => name,
              "category" => Services::Malaysia.strip_html(chunk[/<span[^>]*class=["'][^"']*item-category[^"']*["'][^>]*>(.*?)<\/span>/im, 1].to_s),
              "address" => Services::Malaysia.strip_html(chunk[/<span[^>]*class=["'][^"']*value[^"']*["'][^>]*>(.*?)<\/span>/im, 1].to_s),
              "website" => Services::Malaysia.strip_html(chunk[/<div[^>]*class=["'][^"']*item-web[^"']*["'][^>]*>(.*?)<\/div>/im, 1].to_s)
            }
          end
        end
      end
    end
  end
end
