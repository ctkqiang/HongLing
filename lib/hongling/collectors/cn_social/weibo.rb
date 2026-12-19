# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 微博处理器。支持三类输入：
      # * 纯数字 UID、uid:123456、https://weibo.com/u/123456 等 UID 形式，统一规范化为数字 UID；
      # * 普通昵称或自定义域名，生成 /n/{昵称} 形式的公开档案候选链接与站内用户搜索链接；
      # * 所有形式都会附带百度、Bing、搜狗、Google 的 site:weibo.com 搜索 dork。
      #
      # 未登录的微博请求通常会跳转到访客系统（passport.weibo.com/visitor 或
      # visitor.passport.weibo.cn）。这种响应无法证明账号存在或不存在，因此输出
      # GATED_MANUAL 并保留跳转后的 URL、HTTP 状态与上游返回的 JSON 供人工核验。
      class Weibo < Platform
        UID_PATTERN = /\A(?:uid\s*[:：]\s*)?(\d{5,})\z/i
        UID_URL_PATTERN = %r{(?:weibo\.(?:com|cn)/u/|m\.weibo\.cn/u/)(\d+)}i
        VISITOR_MARKERS = ["Sina Visitor System", "passport.weibo.com/visitor", "visitor.passport.weibo"].freeze
        NOT_FOUND_MARKERS = ["用户不存在", "该账号不存在", "该用户不存在", "抱歉，此用户不存在", "用户不存在或已注销"].freeze

        def initialize
          super(
            key: "weibo",
            display: "Weibo 微博",
            strategy: "public profile probe with visitor-wall fallback",
            handle_note: "nickname or numeric UID",
            description_en: "Weibo public profile/search probe with UID normalisation and visitor-wall gating",
            description_zh: "微博公开档案/搜索探测，支持 UID 归一化，并在访客墙处降级为人工核验"
          )
        end

        # 把用户输入解析成统一的微博引用结构；测试与界面可以直接复用该归一化结果。
        def normalize_reference(raw)
          text = strip_at(raw)
          uid = if (match = text.match(UID_URL_PATTERN))
                  match[1]
                elsif (match = text.match(UID_PATTERN))
                  match[1]
                end
          handle = text
          if uid
            {
              uid: uid,
              handle: uid,
              profile_url: "https://weibo.com/u/#{uid}",
              probe_url: "https://m.weibo.cn/api/container/getIndex?type=uid&value=#{uid}",
              search_url: "https://s.weibo.com/user?q=#{encode(uid)}",
              mode: "uid"
            }
          else
            {
              uid: nil,
              handle: handle,
              profile_url: "https://weibo.com/n/#{encode_path(handle)}",
              probe_url: "https://weibo.com/n/#{encode_path(handle)}",
              search_url: "https://s.weibo.com/user?q=#{encode(handle)}",
              mode: "nickname"
            }
          end
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:probe_url],
            headers: browser_headers("Accept" => "application/json, text/html;q=0.9, */*;q=0.8", "Referer" => "https://m.weibo.cn/"),
            follow_redirects: true
          )
          meta = response.meta(
            "probe_url" => ref[:probe_url], "profile_url" => ref[:profile_url], "normalized_uid" => ref[:uid],
            "username_mode" => ref[:mode], "search_url" => ref[:search_url]
          )
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if visitor_wall?(response, final_url, body)
            return gated_manual(
              target, reason: "weibo_visitor_wall", url: ref[:search_url], profile_url: ref[:profile_url],
              dorks: dorks, evidence: {
                "http_status" => status, "final_url" => final_url, "normalized_uid" => ref[:uid],
                "username_mode" => ref[:mode], "note" => "Weibo redirected the anonymous request to Sina Visitor System"
              }, raw_meta: meta
            )
          end

          if json_response?(response, body)
            document = JSON.parse(body)
            code = document["ok"].to_i
            if code == 1
              user = extract_user(document)
              if user
                return found_result(
                  target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.9,
                  evidence: user.merge("normalized_uid" => ref[:uid], "username_mode" => ref[:mode]), raw_meta: meta
                )
              end
              return gated_manual(
                target, reason: "weibo_unexpected_payload", url: ref[:search_url], profile_url: ref[:profile_url],
                dorks: dorks, evidence: { "http_status" => status, "note" => "ok=1 but no user object was present" }, raw_meta: meta
              )
            end

            message = document["errmsg"].to_s
            if code.zero? && NOT_FOUND_MARKERS.any? { |marker| message.include?(marker) }
              return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "errmsg" => message }, raw_meta: meta)
            end

            return gated_manual(
              target, reason: "weibo_api_refused", url: ref[:search_url], profile_url: ref[:profile_url],
              dorks: dorks, evidence: { "http_status" => status, "errmsg" => message, "api_code" => code }, raw_meta: meta
            )
          end

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end

          if status.between?(200, 299) && body.include?("screen_name")
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.8,
              evidence: { "http_status" => status, "final_url" => final_url, "normalized_uid" => ref[:uid] }, raw_meta: meta
            )
          end

          if server_error?(response)
            return error_from_response(target, response, meta: meta)
          end

          gated_manual(
            target, reason: "weibo_requires_verification", url: ref[:search_url], profile_url: ref[:profile_url],
            dorks: dorks, evidence: {
              "http_status" => status, "final_url" => final_url, "normalized_uid" => ref[:uid],
              "note" => "anonymous Weibo response did not contain a definitive profile or not-found signal"
            }, raw_meta: meta
          )
        end

        private

        def visitor_wall?(response, final_url, body)
          return true if final_url.match?(%r{passport\.weibo\.(?:com|cn)/visitor|visitor\.passport\.weibo}i)

          VISITOR_MARKERS.any? { |marker| body.include?(marker) } || response.status.to_i == 418
        end

        def json_response?(response, body)
          response.content_type.include?("json") || body.lstrip.start_with?("{")
        end

        # 微博不同端点的 JSON 结构略有差异，这里兼容 userInfo、card.userInfo 以及 cards 内的 user。
        def extract_user(document)
          data = document["data"]
          return nil unless data.is_a?(Hash)

          user = data["userInfo"] || data.dig("card", "userInfo") || data.dig("card", "user")
          user = data["cards"].filter_map { |card| card["user"] || card.dig("mblog", "user") }.first if user.nil? && data["cards"].is_a?(Array)
          return nil unless user.is_a?(Hash)

          {
            "uid" => (user["id"] || user["idstr"]).to_s,
            "screen_name" => user["screen_name"],
            "description" => user["description"],
            "followers_count" => user["followers_count"],
            "follow_count" => user["follow_count"] || user["friends_count"],
            "verified" => user["verified"],
            "verified_reason" => user["verified_reason"]
          }.compact
        end

        def build_dorks(ref)
          query = ref[:uid] ? "weibo.com/u/#{ref[:uid]}" : ref[:handle]
          extra = if ref[:uid]
                    [Dorks.web("baidu", "site:weibo.com/u/#{ref[:uid]}")]
                  else
                    [Dorks.web("baidu", %(site:weibo.com/n "#{ref[:handle]}"))]
                  end
          [
            Dorks.raw("weibo_search", "微博用户搜索", ref[:search_url])
          ] + web_dorks(query, site: "weibo.com", extra: extra)
        end
      end
    end
  end
end
