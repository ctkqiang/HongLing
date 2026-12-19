# frozen_string_literal: true

require "json"
require "time"

module HongLing
  module Store
    # HTTP 响应缓存仓库。缓存键由请求方法、URL、正文与自定义请求头共同决定；
    # 缓存正文同时是溯源证据的一部分，因此会被完整保存为 BLOB，而不是只存解析后的字段。
    class CacheRepository
      CachedResponse = Struct.new(
        :cache_key, :method, :url, :status, :final_url, :headers, :body, :body_sha256,
        :content_type, :etag, :last_modified, :fetched_at, :expires_at, :created_at,
        keyword_init: true
      ) do
        def fresh?(now = Time.now.utc)
          expires_at && expires_at > now.utc
        end

        def stale?(now = Time.now.utc)
          !fresh?(now)
        end
      end

      def initialize(database)
        @db = database
      end

      # allow_expired 为 true 时离线模式也能读取过期缓存，由调用方在元数据里标记 stale。
      def get(cache_key, allow_expired: false, now: Time.now.utc)
        row = @db.first_row("SELECT * FROM http_cache WHERE cache_key = ?", [cache_key.to_s])
        return nil unless row

        expires_at = Time.parse(row["expires_at"]).utc
        return nil if !allow_expired && expires_at <= now.utc

        CachedResponse.new(
          cache_key: row["cache_key"],
          method: row["method"],
          url: row["url"],
          status: row["status"].to_i,
          final_url: row["final_url"].to_s,
          headers: parse_json(row["headers_json"], {}),
          body: row["body"].to_s,
          body_sha256: row["body_sha256"].to_s,
          content_type: row["content_type"].to_s,
          etag: row["etag"],
          last_modified: row["last_modified"],
          fetched_at: Time.parse(row["fetched_at"]).utc,
          expires_at: expires_at,
          created_at: Time.parse(row["created_at"]).utc
        )
      rescue ArgumentError
        nil
      end

      def put(cache_key:, method:, url:, status:, final_url: nil, headers: {}, body: "", body_sha256: nil,
              content_type: nil, etag: nil, last_modified: nil, fetched_at: Time.now.utc, expires_at:)
        now = Time.now.utc.iso8601
        fetched = fetched_at.utc.iso8601
        expires = expires_at.utc.iso8601
        etag_value = etag || headers["etag"] || headers["ETag"]
        modified_value = last_modified || headers["last-modified"] || headers["Last-Modified"]
        content_type_value = content_type || headers["content-type"] || headers["Content-Type"]
        @db.execute(
          <<~SQL,
            INSERT INTO http_cache (
              cache_key, method, url, status, final_url, headers_json, body, body_sha256,
              content_type, etag, last_modified, fetched_at, expires_at, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(cache_key) DO UPDATE SET
              method = excluded.method, url = excluded.url, status = excluded.status,
              final_url = excluded.final_url, headers_json = excluded.headers_json, body = excluded.body,
              body_sha256 = excluded.body_sha256, content_type = excluded.content_type, etag = excluded.etag,
              last_modified = excluded.last_modified, fetched_at = excluded.fetched_at,
              expires_at = excluded.expires_at, updated_at = excluded.updated_at
          SQL
          [
            cache_key, method.to_s.upcase, url.to_s, status.to_i, final_url.to_s, JSON.generate(headers || {}),
            body.to_s, body_sha256.to_s, content_type_value.to_s, etag_value, modified_value,
            fetched, expires, now, now
          ]
        )
        true
      end

      def stats
        row = @db.first_row("SELECT COUNT(*) AS entries, COALESCE(SUM(LENGTH(body)), 0) AS bytes FROM http_cache")
        { entries: row["entries"].to_i, bytes: row["bytes"].to_i }
      end

      def delete_all
        @db.execute("DELETE FROM http_cache")
      end

      private

      def parse_json(text, fallback)
        return fallback if text.nil? || text.to_s.empty?

        JSON.parse(text)
      rescue JSON::ParserError
        fallback
      end
    end
  end
end
