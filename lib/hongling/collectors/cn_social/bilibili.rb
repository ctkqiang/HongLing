# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 哔哩哔哩处理器。card/搜索接口 URL、资料页链接、状态码与错误码列表、不存在标记与 dork 模板
      # 全部来自 data/platforms.yaml。UID 输入走公开 card 接口；昵称输入走公开用户搜索接口，
      # 只有去标签后精确同名才判定 FOUND；匿名请求返回 HTTP 412 或 code=-412 时判定 GATED_MANUAL。
      class Bilibili < Platform
        UID_URL_PATTERN = %r{space\.bilibili\.com/(\d+)}i
        UID_INPUT_PATTERN = /\A(?:uid\s*[:：]\s*)?(\d+)\z/i

        def initialize(definition = nil)
          super(key: "bilibili", definition: definition)
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          uid = if (match = text.match(UID_URL_PATTERN))
                  match[1]
                elsif (match = text.match(UID_INPUT_PATTERN))
                  match[1]
                end
          vars = vars_for(uid || text, "uid" => uid.to_s)
          {
            uid: uid, handle: uid || text, mode: uid ? "uid" : "keyword",
            profile_url: uid ? url("profile", vars) : nil,
            search_url: url("search", vars)
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          ref[:uid] ? check_uid(env, target, ref) : check_keyword(env, target, ref)
        end

        private

        def not_found_codes
          Array(setting("api", "not_found_codes", default: [])).map(&:to_i)
        end

        def gated_codes
          Array(setting("api", "gated_codes", default: [])).map(&:to_i)
        end

        def gated_statuses
          Array(setting("http", "gated_statuses", default: [403, 412, 429])).map(&:to_i)
        end

        def check_uid(env, target, ref)
          probe_url = url("api_card", vars_for(ref[:uid], "uid" => ref[:uid]))
          response = env.http.get(
            probe_url,
            headers: browser_headers("Accept" => "application/json, text/plain, */*", "Referer" => url("profile", vars_for(ref[:uid], "uid" => ref[:uid]))),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => probe_url, "profile_url" => ref[:profile_url], "normalized_uid" => ref[:uid], "username_mode" => "uid")
          dorks = build_dorks(ref)
          status = response.status.to_i

          if gated_statuses.include?(status)
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
                                evidence: { "http_status" => status, "note" => "Bilibili returned a challenge instead of JSON" }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)
          return not_found_result(target, url: probe_url, evidence: { "http_status" => status }, raw_meta: meta) if status == 404

          document = JSON.parse(response.body)
          code = document["code"].to_i
          if code.zero?
            card = document.dig("data", "card")
            if card.is_a?(Hash) && card["mid"].to_s != ""
              mid = card["mid"].to_s
              profile_url = url("profile", vars_for(mid, "uid" => mid))
              evidence = {
                "http_status" => status, "mid" => mid, "name" => card["name"], "sex" => card["sex"],
                "level" => card["level_info"]&.dig("current_level"), "sign" => card["sign"],
                "fans" => card["fans"], "attention" => card["attention"],
                "archive_count" => card["archive_count"] || document.dig("data", "archive_count"),
                "likes" => card["likes"], "normalized_uid" => ref[:uid]
              }.compact
              posts = recent_posts_for(env, mid)
              evidence["recent_posts"] = posts unless posts.empty?
              return found_result(
                target, profile_url: profile_url, url: probe_url, confidence: 0.95,
                evidence: evidence, raw_meta: meta
              )
            end
            return not_found_result(target, url: probe_url, evidence: { "http_status" => status, "api_code" => code, "note" => "card payload was empty" }, raw_meta: meta)
          end

          message = document["message"].to_s
          if not_found_codes.include?(code) || markers("not_found").any? { |marker| message.include?(marker) }
            return not_found_result(target, url: probe_url, evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta)
          end

          gated_manual(
            target, reason: gated_codes.include?(code) ? "bilibili_risk_control" : "bilibili_api_refused",
            url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta
          )
        rescue JSON::ParserError
          gated_manual(
            target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => response&.status.to_i, "note" => "non-JSON response (likely verification page)" }, raw_meta: meta || {}
          )
        end

        def check_keyword(env, target, ref)
          probe_url = url("api_search", vars_for(ref[:handle]))
          response = env.http.get(
            probe_url,
            headers: browser_headers("Accept" => "application/json, text/plain, */*", "Referer" => ref[:search_url]),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => probe_url, "profile_url" => ref[:profile_url], "username_mode" => "keyword", "search_url" => ref[:search_url])
          dorks = build_dorks(ref)
          status = response.status.to_i

          if gated_statuses.include?(status)
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "note" => "Bilibili search API returned risk-control challenge" }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)
          unless response.content_type.include?("json") || response.body.lstrip.start_with?("{")
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "note" => "non-JSON search response" }, raw_meta: meta)
          end

          document = JSON.parse(response.body)
          code = document["code"].to_i
          message = document["message"].to_s
          if gated_codes.include?(code) || code == -412
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta)
          end
          if not_found_codes.include?(code) || markers("not_found").any? { |marker| message.include?(marker) }
            return not_found_result(target, url: probe_url, evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta)
          end
          unless code.zero?
            return gated_manual(target, reason: "bilibili_api_refused", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta)
          end

          results = document.dig("data", "result")
          results = [] unless results.is_a?(Array)
          match = results.find { |item| parse_html_text(item["uname"]).casecmp(ref[:handle]).zero? }
          if match
            mid = match["mid"].to_s
            profile_url = url("profile", vars_for(mid, "uid" => mid))
            evidence = {
              "http_status" => status, "mid" => mid, "name" => parse_html_text(match["uname"]),
              "fans" => match["fans"], "videos" => match["videos"], "usign" => match["usign"],
              "level" => match["level"], "note" => "exact nickname match from public user search"
            }.compact
            posts = recent_posts_for(env, mid)
            evidence["recent_posts"] = posts unless posts.empty?
            return found_result(
              target, profile_url: profile_url, url: probe_url, confidence: 0.9,
              evidence: evidence, raw_meta: meta
            )
          end

          not_found_result(
            target, url: probe_url,
            evidence: { "http_status" => status, "search_results" => results.length, "note" => "no exact nickname match in public user search" },
            raw_meta: meta
          )
        end

        def build_dorks(ref)
          target = ref[:uid] ? "space.bilibili.com/#{ref[:uid]}" : "space.bilibili.com"
          render_dorks(vars_for(ref[:handle], "uid" => ref[:uid].to_s, "dork_target" => target, "search_url" => ref[:search_url]))
        end

        def recent_posts_for(env, uid)
          uid = uid.to_s
          return [] unless uid.match?(/\A\d+\z/)

          template = setting("urls", "recent_posts")
          return [] if template.nil? || template.to_s.empty?

          Services::RecentPosts.bilibili(
            env.http, uid, url_template: template,
            headers: browser_headers("Accept" => "application/json", "Referer" => "https://space.bilibili.com/#{uid}")
          )
        end
      end
    end
  end
end
