# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 微博处理器。URL 模板、搜索链接、访客墙/不存在标记与 dork 模板全部来自 data/platforms.yaml。
      # 支持昵称、纯数字 UID、uid:123456 与 https://weibo.com/u/123456 形式，统一规范化为 UID 或昵称；
      # 未登录请求跳转到访客系统（passport.weibo.com/visitor 或 visitor.passport.weibo.cn）时，
      # 输出 GATED_MANUAL 并保留跳转后的 URL、HTTP 状态与上游 JSON 供人工核验。
      class Weibo < Platform
        UID_PATTERN = /\A(?:uid\s*[:：]\s*)?(\d{5,})\z/i
        UID_URL_PATTERN = %r{(?:weibo\.(?:com|cn)/u/|m\.weibo\.cn/u/)(\d+)}i

        def initialize(definition = nil)
          super(key: "weibo", definition: definition)
        end

        # 把用户输入解析成统一的微博引用结构；URL 来自 platforms.yaml 的 urls.* 模板。
        def normalize_reference(raw)
          text = strip_at(raw)
          vars = vars_for(text)
          uid = if (match = text.match(UID_URL_PATTERN))
                  match[1]
                elsif (match = text.match(UID_PATTERN))
                  match[1]
                end
          if uid
            uid_vars = vars.merge("uid" => uid)
            {
              uid: uid, handle: uid,
              profile_url: url("uid_profile", uid_vars),
              probe_url: url("probe_uid", uid_vars),
              search_url: url("search", vars.merge("q" => encode(uid))),
              mode: "uid"
            }
          else
            {
              uid: nil, handle: text,
              profile_url: url("profile", vars),
              probe_url: url("probe_profile", vars),
              search_url: url("search", vars.merge("q" => encode(text))),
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
                evidence = user.merge("normalized_uid" => ref[:uid], "username_mode" => ref[:mode])
                posts = recent_posts_for(env, user["uid"] || ref[:uid])
                evidence["recent_posts"] = posts unless posts.empty?
                return found_result(
                  target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.9,
                  evidence: evidence, raw_meta: meta
                )
              end
              return gated_manual(
                target, reason: "weibo_unexpected_payload", url: ref[:search_url], profile_url: ref[:profile_url],
                dorks: dorks, evidence: { "http_status" => status, "note" => "ok=1 but no user object was present" }, raw_meta: meta
              )
            end

            message = document["errmsg"].to_s
            if code.zero? && markers("not_found").any? { |marker| message.include?(marker) }
              return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "errmsg" => message }, raw_meta: meta)
            end

            return gated_manual(
              target, reason: "weibo_api_refused", url: ref[:search_url], profile_url: ref[:profile_url],
              dorks: dorks, evidence: { "http_status" => status, "errmsg" => message, "api_code" => code }, raw_meta: meta
            )
          end

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "final_url" => final_url }, raw_meta: meta)
          end

          if status.between?(200, 299) && body.include?("screen_name")
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.8,
              evidence: { "http_status" => status, "final_url" => final_url, "normalized_uid" => ref[:uid] }, raw_meta: meta
            )
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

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

          markers("visitor").any? { |marker| body.include?(marker) } || response.status.to_i == 418
        end

        def json_response?(response, body)
          response.content_type.include?("json") || body.lstrip.start_with?("{")
        end

        def extract_user(document)
          data = document["data"]
          return nil unless data.is_a?(Hash)

          user = data["userInfo"] || data.dig("card", "userInfo") || data.dig("card", "user")
          user = data["cards"].filter_map { |card| card["user"] || card.dig("mblog", "user") }.first if user.nil? && data["cards"].is_a?(Array)
          return nil unless user.is_a?(Hash)

          {
            "uid" => (user["id"] || user["idstr"]).to_s, "screen_name" => user["screen_name"],
            "description" => user["description"], "followers_count" => user["followers_count"],
            "follow_count" => user["follow_count"] || user["friends_count"],
            "verified" => user["verified"], "verified_reason" => user["verified_reason"]
          }.compact
        end

        def build_dorks(ref)
          vars = vars_for(ref[:handle],
                          "uid" => ref[:uid].to_s, "search_url" => ref[:search_url],
                          "dork_target" => (ref[:uid] ? "weibo.com/u/#{ref[:uid]}" : "weibo.com"))
          render_dorks(vars)
        end

        def recent_posts_for(env, uid)
          uid = uid.to_s
          return [] unless uid.match?(/\A\d+\z/)

          template = setting("urls", "recent_posts")
          return [] if template.nil? || template.to_s.empty?

          Services::RecentPosts.weibo(
            env.http, uid, url_template: template,
            headers: browser_headers("Accept" => "application/json", "Referer" => "https://m.weibo.cn/")
          )
        end
      end
    end
  end
end
