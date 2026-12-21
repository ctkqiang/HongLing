# frozen_string_literal: true

require "cgi/escape"
require "digest"
require "json"
require "time"
require "uri"

module HongLing
  module Services
    # TUI 实时情报流（Live Feed）的数据抓取与解析：
    # 只访问免 API Key、免登录的公开来源，把全球新闻、网络安全新闻、科技头条与地震事件
    # 归一化为统一信号条目，供 TUI 实时流标签页展示。
    #
    # 数据来源：
    # * Google News RSS 头条（world）与网络安全检索（cyber）——公开 RSS，无 API Key；
    # * Hacker News Algolia 首页接口（tech）——公开 JSON，无 API Key；
    # * USGS 地震 GeoJSON（quake，M2.5+ 最近一天）——公开 JSON，无 API Key。
    #
    # 单个来源失败、被限流或离线缓存缺失时只把该来源标为 gated/offline/error，
    # 不影响其他来源；不会尝试绕过验证码或登录墙。
    module LiveFeed
      GOOGLE_WORLD_URL = "https://news.google.com/rss?hl=en-US&gl=US&ceid=US:en"
      GOOGLE_CYBER_QUERY = 'cybersecurity OR ransomware OR breach OR "zero-day" OR malware'
      GOOGLE_CYBER_URL = "https://news.google.com/rss/search?q=#{URI.encode_www_form_component(GOOGLE_CYBER_QUERY)}&hl=en-US&gl=US&ceid=US:en"
      HN_FRONT_URL = "https://hn.algolia.com/api/v1/search?tags=front_page&hitsPerPage=12"
      USGS_QUAKE_URL = "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson"
      CACHE_TTL = 300.0
      MAX_ITEMS = 60
      DEFAULT_LIMIT_PER_SOURCE = 12

      SOURCES = [
        {
          "id" => "google_world", "category" => "world", "label" => "Google News · World",
          "url" => GOOGLE_WORLD_URL, "kind" => "rss"
        },
        {
          "id" => "google_cyber", "category" => "cyber", "label" => "Google News · Cyber",
          "url" => GOOGLE_CYBER_URL, "kind" => "rss"
        },
        {
          "id" => "hn_front", "category" => "tech", "label" => "Hacker News · Front",
          "url" => HN_FRONT_URL, "kind" => "hn"
        },
        {
          "id" => "usgs_quake", "category" => "quake", "label" => "USGS · M2.5+",
          "url" => USGS_QUAKE_URL, "kind" => "usgs"
        }
      ].freeze
      CATEGORIES = %w[world cyber tech quake].freeze

      module_function

      # 抓取全部来源并返回 {"items"=>[...], "sources"=>[...], "fetched_at"=>ISO8601}。
      def fetch(http, lang: "en", limit_per_source: DEFAULT_LIMIT_PER_SOURCE)
        items = []
        sources = SOURCES.map do |source|
          fetched, status = fetch_source(http, source, limit_per_source)
          items.concat(fetched)
          {
            "id" => source["id"], "category" => source["category"], "label" => source["label"],
            "status" => status, "count" => fetched.length
          }
        end
        items = items.sort_by { |item| [-item["timestamp"].to_i, item["category"].to_s, item["title"].to_s] }.first(MAX_ITEMS)
        {
          "items" => items, "sources" => sources, "categories" => CATEGORIES.dup,
          "fetched_at" => Time.now.utc.iso8601, "locale" => lang.to_s
        }
      end

      def fetch_source(http, source, limit)
        url = source["url"]
        headers = if source["kind"] == "rss"
                    { "Accept" => "application/rss+xml, application/xml, text/xml;q=0.9" }
                  else
                    { "Accept" => "application/json" }
                  end
        response = http.get(url, headers: headers, cache_ttl: CACHE_TTL)
        status = response.status.to_i
        return [[], gate_status(status)] unless status.between?(200, 299)

        entries = case source["kind"]
                  when "rss" then parse_rss(response.body.to_s, source, limit)
                  when "hn" then parse_hn(response.body.to_s, source, limit)
                  when "usgs" then parse_usgs(response.body.to_s, source, limit)
                  else []
                  end
        [entries, entries.empty? ? "empty" : "ok"]
      rescue OfflineCacheMissError
        [[], "offline"]
      rescue ScopeError
        [[], "gated"]
      rescue HttpError
        [[], "error"]
      rescue JSON::ParserError
        [[], "error"]
      end

      def gate_status(status)
        case status.to_i
        when 401, 403, 406, 407, 418, 421, 423, 425, 428, 429, 451 then "gated"
        when 404, 410 then "empty"
        else status >= 500 ? "error" : "error"
        end
      end

      def strip_html(text)
        CGI.unescapeHTML(text.to_s.gsub(/<[^>]*>/, " ")).gsub(/\s+/, " ").strip
      end

      def parse_rss(body, source, limit)
        body.scan(%r{<item\b[^>]*>(.*?)</item>}im).flatten.first(limit).filter_map do |item|
          title = strip_html(item[%r{<title\b[^>]*>(.*?)</title>}im, 1].to_s)
          link = CGI.unescapeHTML(item[%r{<link\b[^>]*>(.*?)</link>}im, 1].to_s.strip)
          next if title.empty? || link.empty?

          source_name = strip_html(item[%r{<source\b[^>]*>(.*?)</source>}im, 1].to_s)
          title = title.sub(/\s+-\s+#{Regexp.escape(source_name)}\z/i, "").strip unless source_name.empty?
          published = parse_rfc2822(item[%r{<pubDate\b[^>]*>(.*?)</pubDate>}im, 1].to_s.strip)
          {
            "id" => "rss:#{Digest::SHA256.hexdigest(link)[0, 16]}",
            "category" => source["category"],
            "title" => title,
            "url" => link,
            "source" => source_name.empty? ? source["label"] : source_name,
            "source_id" => source["id"],
            "published_at" => published&.iso8601,
            "timestamp" => published ? published.to_i : 0,
            "summary" => source_name.empty? ? "" : "Reported by #{source_name}",
            "tags" => [source["category"]]
          }.compact
        end
      end

      def parse_usgs(body, source, limit)
        document = JSON.parse(body)
        features = Array(document["features"])
        features.filter_map do |feature|
          properties = feature["properties"] || {}
          title = properties["title"].to_s.strip
          place = properties["place"].to_s.strip
          magnitude = properties["mag"]
          next if place.empty? && title.empty?

          time_ms = properties["time"].to_i
          published = time_ms.positive? ? Time.at(time_ms / 1000.0).utc : nil
          magnitude_text = magnitude.nil? ? nil : format("%.1f", magnitude.to_f)
          label = [magnitude_text ? "M#{magnitude_text}" : nil, place.empty? ? title : place].compact.join(" · ")
          depth = feature.dig("geometry", "coordinates", 2)
          tags = []
          tags << "M#{magnitude_text}" if magnitude_text
          tags << "tsunami" if properties["tsunami"].to_i == 1
          {
            "id" => "usgs:#{feature['id'] || Digest::SHA256.hexdigest(label)[0, 12]}",
            "category" => source["category"],
            "title" => label,
            "url" => properties["url"].to_s,
            "source" => "USGS Earthquake Hazards",
            "source_id" => source["id"],
            "published_at" => published&.iso8601,
            "timestamp" => published ? published.to_i : 0,
            "summary" => [
              magnitude_text ? "Magnitude #{magnitude_text}" : nil,
              depth.is_a?(Numeric) ? format("depth %.1f km", depth.to_f) : nil,
              properties["tsunami"].to_i == 1 ? "tsunami flag" : nil
            ].compact.join(" · "),
            "magnitude" => magnitude, "place" => place, "depth_km" => depth,
            "tags" => tags.empty? ? ["quake"] : tags
          }.compact
        end.first(limit)
      end

      def parse_hn(body, source, limit)
        document = JSON.parse(body)
        Array(document["hits"]).first(limit).filter_map do |hit|
          title = strip_html(hit["title"].to_s)
          next if title.empty?

          object_id = hit["objectID"].to_s
          url = hit["url"].to_s.strip
          url = "https://news.ycombinator.com/item?id=#{object_id}" if url.empty?
          published = begin
            Time.iso8601(hit["created_at"].to_s)
          rescue ArgumentError
            nil
          end
          points = hit["points"].to_i
          comments = hit["num_comments"].to_i
          author = hit["author"].to_s
          {
            "id" => "hn:#{object_id}",
            "category" => source["category"],
            "title" => title,
            "url" => url,
            "source" => "Hacker News",
            "source_id" => source["id"],
            "published_at" => published&.iso8601,
            "timestamp" => published ? published.to_i : 0,
            "summary" => [points.positive? ? "#{points} points" : nil, "#{comments} comments", author.empty? ? nil : "by #{author}"].compact.join(" · "),
            "points" => points, "comments" => comments,
            "tags" => ["front_page", "hn"]
          }.compact
        end
      end

      def parse_rfc2822(value)
        return nil if value.nil? || value.empty?

        Time.rfc2822(value).utc
      rescue ArgumentError
        begin
          Time.parse(value).utc
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
