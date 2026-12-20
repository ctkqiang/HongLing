# frozen_string_literal: true

require "json"
require "time"
require "uri"

module HongLing
  module Services
    # 社交平台最近公开动态的统一抓取器：只访问各平台无需登录的公开 API / JSON 端点，
    # 每个平台最多返回 5 条最新公开内容（帖子、动态、视频或 HN/Reddit 投稿）。
    # 任何失败、限流、风控或离线缓存缺失都返回空数组，不影响主档案结果。
    module RecentPosts
      LIMIT = 5

      module_function

      # 从任意结果记录的 evidence 中安全取出最近动态列表（最多 5 条），供 TUI、报告与 MCP 共享。
      def for_result(result)
        evidence = result.respond_to?(:evidence) ? result.evidence : nil
        list = evidence.is_a?(Hash) ? evidence["recent_posts"] : nil
        list.is_a?(Array) ? list.select { |post| post.is_a?(Hash) }.first(LIMIT) : []
      end

      def github(http, username, headers: {}, limit: LIMIT)
        limit = bound(limit)
        url = "https://api.github.com/users/#{encode(username)}/events/public?per_page=#{limit}"
        data = get_json(http, url, headers: headers.merge("Accept" => "application/vnd.github+json"))
        return [] unless data.is_a?(Array)

        data.first(limit).filter_map do |event|
          next unless event.is_a?(Hash)

          repo = event["repo"].is_a?(Hash) ? event["repo"]["name"].to_s : ""
          type = event["type"].to_s
          payload = event["payload"].is_a?(Hash) ? event["payload"] : {}
          title, summary = github_title_and_summary(type, payload, repo)
          next if title.empty?

          {
            "platform" => "github", "type" => type, "title" => truncate(title, 120),
            "summary" => truncate(summary, 200), "url" => github_event_url(event, payload, repo),
            "published_at" => normalize_time(event["created_at"])
          }.reject { |_key, value| value.nil? || value == "" }
        end
      end

      def weibo(http, uid, url_template: nil, headers: {}, limit: LIMIT)
        limit = bound(limit)
        uid = uid.to_s
        return [] if uid.empty?

        url = url_template.to_s.empty? ? "https://m.weibo.cn/api/container/getIndex?type=uid&value=#{uid}&containerid=107603#{uid}" : url_template.gsub("{uid}", uid)
        document = get_json(http, url, headers: { "Referer" => "https://m.weibo.cn/", "Accept" => "application/json" }.merge(headers))
        data = document.is_a?(Hash) ? document["data"] : nil
        cards = data.is_a?(Hash) && data["cards"].is_a?(Array) ? data["cards"] : []
        cards.filter_map do |card|
          next unless card.is_a?(Hash)

          mblog = card["mblog"]
          next unless mblog.is_a?(Hash)

          text = strip_html(mblog["text"])
          next if text.empty?

          id = mblog["id"].to_s
          bid = mblog["bid"].to_s
          post_url = bid.empty? ? "https://m.weibo.cn/detail/#{id}" : "https://weibo.com/#{uid}/#{bid}"
          {
            "platform" => "weibo", "type" => "post", "title" => truncate(text, 120), "summary" => truncate(text, 200),
            "url" => post_url, "published_at" => normalize_time(mblog["created_at"]),
            "stats" => {
              "reposts" => mblog["reposts_count"], "comments" => mblog["comments_count"], "likes" => mblog["attitudes_count"]
            }.compact
          }.compact
        end.first(limit)
      end

      def bilibili(http, uid, url_template: nil, headers: {}, limit: LIMIT)
        limit = bound(limit)
        uid = uid.to_s
        return [] if uid.empty?

        url = url_template.to_s.empty? ? "https://api.bilibili.com/x/space/arc/search?mid=#{uid}&ps=#{limit}&pn=1&order=pubdate" : url_template.gsub("{uid}", uid)
        document = get_json(http, url, headers: { "Referer" => "https://space.bilibili.com/#{uid}", "Accept" => "application/json" }.merge(headers))
        data = document.is_a?(Hash) ? document["data"] : nil
        list = data.is_a?(Hash) ? data["list"] : nil
        videos = list.is_a?(Hash) && list["vlist"].is_a?(Array) ? list["vlist"] : []
        videos.first(limit).filter_map do |video|
          next unless video.is_a?(Hash)

          title = strip_html(video["title"])
          next if title.empty?

          bvid = video["bvid"].to_s
          aid = video["aid"].to_s
          video_url = bvid.empty? ? "https://www.bilibili.com/video/av#{aid}" : "https://www.bilibili.com/video/#{bvid}"
          created = video["created"].to_i
          {
            "platform" => "bilibili", "type" => "video", "title" => truncate(title, 120),
            "summary" => truncate(strip_html(video["description"]), 200), "url" => video_url,
            "published_at" => created.positive? ? Time.at(created).utc.iso8601 : nil,
            "stats" => { "views" => video["play"], "comments" => video["comment"] }.compact
          }.compact
        end
      end

      def hacker_news(http, username, headers: {}, limit: LIMIT)
        limit = bound(limit)
        url = "https://hn.algolia.com/api/v1/search_by_date?tags=author_#{encode(username)}&hitsPerPage=#{limit}"
        document = get_json(http, url, headers: { "Accept" => "application/json" }.merge(headers))
        hits = document.is_a?(Hash) && document["hits"].is_a?(Array) ? document["hits"] : []
        hits.first(limit).filter_map do |hit|
          next unless hit.is_a?(Hash)

          title = hit["title"].to_s
          title = hit["story_title"].to_s if title.empty?
          title = truncate(strip_html(hit["comment_text"]), 120) if title.empty?
          next if title.empty?

          object_id = hit["objectID"].to_s
          item_url = hit["url"].to_s.empty? ? "https://news.ycombinator.com/item?id=#{object_id}" : hit["url"].to_s
          {
            "platform" => "hacker_news", "type" => (hit["_tags"].to_a.include?("story") ? "story" : "comment"),
            "title" => truncate(title, 120), "summary" => truncate(strip_html(hit["comment_text"]), 200),
            "url" => item_url, "published_at" => normalize_time(hit["created_at"]),
            "stats" => { "points" => hit["points"], "comments" => hit["num_comments"] }.compact
          }.compact
        end
      end

      def reddit(http, username, headers: {}, limit: LIMIT)
        limit = bound(limit)
        url = "https://www.reddit.com/user/#{encode(username)}/submitted.json?limit=#{limit}&raw_json=1"
        document = get_json(http, url, headers: { "Accept" => "application/json", "User-Agent" => "HongLing/#{HongLing::VERSION}" }.merge(headers))
        data = document.is_a?(Hash) ? document["data"] : nil
        children = data.is_a?(Hash) && data["children"].is_a?(Array) ? data["children"] : []
        children.first(limit).filter_map do |child|
          next unless child.is_a?(Hash)

          post = child["data"]
          next unless post.is_a?(Hash)

          title = strip_html(post["title"])
          next if title.empty?

          permalink = post["permalink"].to_s
          post_url = permalink.empty? ? "https://www.reddit.com/user/#{encode(username)}" : "https://www.reddit.com#{permalink}"
          created = post["created_utc"].to_f
          {
            "platform" => "reddit", "type" => "post", "title" => truncate(title, 120),
            "summary" => truncate(strip_html(post["selftext"]), 200), "url" => post_url,
            "published_at" => created.positive? ? Time.at(created).utc.iso8601 : nil,
            "stats" => { "score" => post["score"], "comments" => post["num_comments"] }.compact
          }.compact
        end
      end

      # 将 GitHub 公开事件转换成人类可读标题与摘要；所有嵌套字段先校验类型，避免异常载荷中断收集。
      def github_title_and_summary(type, payload, repo)
        action = payload["action"].to_s
        issue = payload["issue"].is_a?(Hash) ? payload["issue"] : {}
        comment = payload["comment"].is_a?(Hash) ? payload["comment"] : {}
        pull = payload["pull_request"].is_a?(Hash) ? payload["pull_request"] : {}
        release = payload["release"].is_a?(Hash) ? payload["release"] : {}
        case type
        when "PushEvent"
          commits = payload["commits"].is_a?(Array) ? payload["commits"] : []
          message = commits.first.is_a?(Hash) ? commits.first["message"].to_s.lines.first.to_s.strip : ""
          ["pushed to #{repo}", message]
        when "WatchEvent" then ["starred #{repo}", ""]
        when "ForkEvent" then ["forked #{repo}", ""]
        when "IssuesEvent" then ["#{action} issue ##{issue['number']} in #{repo}", issue["title"].to_s]
        when "IssueCommentEvent" then ["commented on #{repo}##{issue['number']}", strip_html(comment["body"])]
        when "PullRequestEvent" then ["#{action} pull request ##{payload['number']} in #{repo}", pull["title"].to_s]
        when "PullRequestReviewEvent" then ["reviewed pull request in #{repo}", ""]
        when "CreateEvent" then ["created #{payload['ref_type']} #{payload['ref']} in #{repo}", ""]
        when "DeleteEvent" then ["deleted #{payload['ref_type']} #{payload['ref']} in #{repo}", ""]
        when "ReleaseEvent" then ["published release #{release['tag_name']} in #{repo}", release["name"].to_s]
        else [type.to_s.sub(/Event\z/, ""), repo]
        end
      end

      def github_event_url(event, payload, repo)
        nested = %w[issue pull_request comment release].filter_map do |key|
          value = payload[key]
          value.is_a?(Hash) ? value["html_url"].to_s : nil
        end
        url = nested.find { |item| !item.empty? }
        if url.nil?
          actor = event["actor"].is_a?(Hash) ? event["actor"]["url"].to_s : ""
          url = repo.empty? ? actor : "https://github.com/#{repo}"
        end
        url
      end

      # 统一限制查询数量在 1..5，防止任何调用方绕过“最近 5 条”的上下文边界。
      def bound(limit)
        limit.to_i.clamp(1, LIMIT)
      end

      def get_json(http, url, headers: {})
        response = http.get(url, headers: headers, follow_redirects: true)
        return nil unless response.status.to_i.between?(200, 299)

        JSON.parse(response.body)
      rescue JSON::ParserError, HttpError, ScopeError, SocketError, Timeout::Error, SystemCallError
        nil
      end

      def normalize_time(value)
        return nil if value.nil? || value.to_s.empty?

        value.is_a?(Time) ? value.utc.iso8601 : Time.parse(value.to_s).utc.iso8601
      rescue ArgumentError, TypeError
        nil
      end

      def strip_html(text)
        value = text.to_s.gsub(/<br\s*\/?>/i, " ").gsub(/<[^>]+>/, "")
        value.gsub("&amp;", "&").gsub("&quot;", '"').gsub("&#39;", "'").gsub("&lt;", "<").gsub("&gt;", ">")
             .gsub(/\s+/, " ").strip
      end

      def truncate(text, limit)
        value = text.to_s.strip
        value.length > limit ? "#{value[0, limit - 1]}…" : value
      end

      def encode(value)
        URI.encode_www_form_component(value.to_s)
      end
    end
  end
end
