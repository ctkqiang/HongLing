# frozen_string_literal: true

require "json"
require "time"
require "uri"

module HongLing
  module Collectors
    module Archives
      # Wayback Machine CDX 归档快照收集器。
      # 通过公开的 CDX API 查询某个域名下返回 200 的历史 URL，按 urlkey 折叠后取最新配置的上限条数，
      # 为每条快照生成可直接打开的 web.archive.org 回放链接与时间戳证据。
      class Wayback < Base
        def initialize
          super(
            name: "wayback", category: "archives", inputs: [:domain], source: "wayback", platform: "wayback_machine",
            description_en: "Wayback Machine CDX archived snapshots with replay links and timestamps",
            description_zh: "通过 Wayback Machine CDX 接口查询归档快照，并生成回放链接与时间戳证据"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          limit = [env.config.scan["max_archive_urls"].to_i, 1].max
          query_url = "https://web.archive.org/cdx/search/cdx?url=#{URI.encode_www_form_component("#{domain}/*")}" \
                      "&output=json&fl=timestamp,original,statuscode,mimetype,digest&filter=statuscode:200" \
                      "&collapse=urlkey&limit=#{limit}"
          manual_url = "https://web.archive.org/web/*/#{domain}/*"
          response = env.http.get(query_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => query_url, "profile_url" => manual_url)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "archive", title: "Wayback snapshots manual lookup", url: manual_url,
                                          reason: "wayback_http_#{status}", dorks: [Dorks.raw("wayback", "Wayback Machine", manual_url)],
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[archive wayback]))
          end
          if status >= 500
            return emit.call(build_result(target, status: "ERROR", kind: "archive", title: "Wayback snapshots", confidence: 0.0,
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[archive wayback]))
          end
          if status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "archive", title: "Wayback snapshots", confidence: 0.0,
                                          slug: "wayback", evidence: { "http_status" => status }, raw_meta: meta, tags: %w[archive wayback]))
          end

          rows = begin
            JSON.parse(response.body)
          rescue JSON::ParserError
            return emit.call(gated_result(target, kind: "archive", title: "Wayback snapshots manual lookup", url: manual_url,
                                          reason: "wayback_non_json_response", dorks: [Dorks.raw("wayback", "Wayback Machine", manual_url)],
                                          evidence: { "http_status" => status, "note" => "Wayback CDX returned a non-JSON page" },
                                          raw_meta: meta, tags: %w[archive wayback]))
          end
          rows = [] unless rows.is_a?(Array)

          snapshots = normalize_rows(rows)
          if snapshots.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "archive", title: "Wayback snapshots", confidence: 0.0,
                                          slug: "wayback", evidence: { "http_status" => status, "note" => "no archived snapshots returned" },
                                          raw_meta: meta, tags: %w[archive wayback]))
          end

          snapshots.first(limit).each do |snapshot|
            playback = "https://web.archive.org/web/#{snapshot['timestamp']}/#{snapshot['original']}"
            emit.call(build_result(
              target, status: "FOUND", kind: "archive", title: "Archived: #{snapshot['original']}", url: playback,
              confidence: 0.85, slug: "wayback:#{snapshot['timestamp']}:#{snapshot['original']}",
              evidence: snapshot.merge("playback_url" => playback, "archived_at" => parse_timestamp(snapshot["timestamp"])).compact,
              raw_meta: meta.merge("snapshots_returned" => [snapshots.length, limit].min), tags: %w[archive wayback]
            ))
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "archive", title: "Wayback blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "archive", title: "Wayback request failed", probe_performed: true))
        end

        private

        # CDX 默认输出二维数组，第一行可能是列名；这里兼容带表头与不带表头两种形式。
        def normalize_rows(rows)
          return [] if rows.empty?

          first = rows.first
          if first.is_a?(Array) && first.first.to_s == "timestamp"
            headers = first.map(&:to_s)
            rows.drop(1).filter_map do |row|
              next unless row.is_a?(Array)

              hash = headers.zip(row.map(&:to_s)).to_h
              format_snapshot(hash)
            end
          else
            rows.filter_map do |row|
              next unless row.is_a?(Array) && row.length >= 2

              format_snapshot(
                "timestamp" => row[0].to_s, "original" => row[1].to_s, "statuscode" => row[2].to_s,
                "mimetype" => row[3].to_s, "digest" => row[4].to_s
              )
            end
          end
        end

        def format_snapshot(hash)
          timestamp = hash["timestamp"].to_s
          original = hash["original"].to_s
          return nil if timestamp.empty? || original.empty?

          {
            "timestamp" => timestamp, "original" => original, "status_code" => hash["statuscode"] || hash["status_code"],
            "mime_type" => hash["mimetype"] || hash["mime_type"], "digest" => hash["digest"]
          }.compact
        end

        # CDX 时间戳是 UTC 的无分隔数字串，直接按 UTC 构造，避免受本机时区影响。
        def parse_timestamp(timestamp)
          match = timestamp.to_s.match(/\A(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})\z/)
          return nil unless match

          Time.utc(*match.captures.map(&:to_i)).iso8601
        end
      end
    end
  end
end
