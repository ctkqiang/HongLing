# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 哔哩哔哩处理器。UID 输入走公开的 card 接口（无需登录即可返回昵称、粉丝数、签名等公开资料）；
      # 昵称输入走公开的用户搜索接口，只有返回结果里存在不区分大小写的完全同名用户才判定 FOUND。
      # 搜索接口在匿名请求下常返回 HTTP 412 与极验验证码，此时统一判定 GATED_MANUAL。
      class Bilibili < Platform
        UID_URL_PATTERN = %r{space\.bilibili\.com/(\d+)}i
        UID_INPUT_PATTERN = /\A(?:uid\s*[:：]\s*)?(\d+)\z/i
        NOT_FOUND_CODES = [-404, 62_002, 62_004].freeze
        GATED_CODES = [-412, -403, -509, -799].freeze
        NOT_FOUND_MARKERS = ["用户不存在", "账号不存在", "该用户不存在", "啥都木有"].freeze

        def initialize
          super(
            key: "bilibili",
            display: "Bilibili 哔哩哔哩",
            strategy: "public JSON API",
            handle_note: "numeric UID or nickname",
            description_en: "Bilibili public card/search APIs; numeric UIDs resolve directly, risk control is gated",
            description_zh: "哔哩哔哩公开 card/搜索接口；数字 UID 可直接确认，风控 412 降级为人工核验"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          uid = if (match = text.match(UID_URL_PATTERN))
                  match[1]
                elsif (match = text.match(UID_INPUT_PATTERN))
                  match[1]
                end
          {
            uid: uid,
            handle: uid || text,
            mode: uid ? "uid" : "keyword",
            profile_url: uid ? "https://space.bilibili.com/#{uid}" : nil,
            search_url: "https://search.bilibili.com/upuser?keyword=#{encode(uid || text)}"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          ref[:uid] ? check_uid(env, target, ref) : check_keyword(env, target, ref)
        end

        private

        def check_uid(env, target, ref)
          probe_url = "https://api.bilibili.com/x/web-interface/card?mid=#{ref[:uid]}&photo=false"
          response = env.http.get(
            probe_url,
            headers: browser_headers("Accept" => "application/json, text/plain, */*", "Referer" => "https://space.bilibili.com/#{ref[:uid]}"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => probe_url, "profile_url" => ref[:profile_url], "normalized_uid" => ref[:uid], "username_mode" => "uid")
          dorks = build_dorks(ref)
          status = response.status.to_i

          return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
                              evidence: { "http_status" => status, "note" => "Bilibili returned a challenge instead of JSON" }, raw_meta: meta) if [403, 412, 429].include?(status)
          return error_from_response(target, response, meta: meta) if server_error?(response)
          return not_found_result(target, url: probe_url, evidence: { "http_status" => status }, raw_meta: meta) if status == 404

          document = JSON.parse(response.body)
          code = document["code"].to_i
          if code.zero?
            card = document.dig("data", "card")
            if card.is_a?(Hash) && card["mid"].to_s != ""
              mid = card["mid"].to_s
              profile_url = "https://space.bilibili.com/#{mid}"
              return found_result(
                target, profile_url: profile_url, url: probe_url, confidence: 0.95,
                evidence: {
                  "http_status" => status, "mid" => mid, "name" => card["name"], "sex" => card["sex"],
                  "level" => card["level_info"]&.dig("current_level"), "sign" => card["sign"],
                  "fans" => card["fans"], "attention" => card["attention"], "archive_count" => card.dig("archive_count") || document.dig("data", "archive_count"),
                  "likes" => card["likes"], "normalized_uid" => ref[:uid]
                }.compact, raw_meta: meta
              )
            end
            return not_found_result(target, url: probe_url, evidence: { "http_status" => status, "api_code" => code, "note" => "card payload was empty" }, raw_meta: meta)
          end

          message = document["message"].to_s
          return not_found_result(target, url: probe_url, evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta) if NOT_FOUND_CODES.include?(code) || NOT_FOUND_MARKERS.any? { |marker| message.include?(marker) }

          gated_manual(
            target, reason: GATED_CODES.include?(code) ? "bilibili_risk_control" : "bilibili_api_refused",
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
          probe_url = "https://api.bilibili.com/x/web-interface/search/type?search_type=bili_user&keyword=#{encode(ref[:handle])}"
          response = env.http.get(
            probe_url,
            headers: browser_headers("Accept" => "application/json, text/plain, */*", "Referer" => "https://search.bilibili.com/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => probe_url, "profile_url" => ref[:profile_url], "username_mode" => "keyword", "search_url" => ref[:search_url])
          dorks = build_dorks(ref)
          status = response.status.to_i

          if [403, 412, 429].include?(status)
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "note" => "Bilibili search API returned risk-control challenge" }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)
          return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                              evidence: { "http_status" => status, "note" => "non-JSON search response" }, raw_meta: meta) unless response.content_type.include?("json") || response.body.lstrip.start_with?("{")

          document = JSON.parse(response.body)
          code = document["code"].to_i
          message = document["message"].to_s
          if GATED_CODES.include?(code) || code == -412
            return gated_manual(target, reason: "bilibili_risk_control", url: ref[:search_url], profile_url: ref[:search_url], dorks: dorks,
                                evidence: { "http_status" => status, "api_code" => code, "message" => message }, raw_meta: meta)
          end
          if NOT_FOUND_CODES.include?(code) || NOT_FOUND_MARKERS.any? { |marker| message.include?(marker) }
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
            profile_url = "https://space.bilibili.com/#{mid}"
            return found_result(
              target, profile_url: profile_url, url: probe_url, confidence: 0.9,
              evidence: {
                "http_status" => status, "mid" => mid, "name" => parse_html_text(match["uname"]),
                "fans" => match["fans"], "videos" => match["videos"], "usign" => match["usign"],
                "level" => match["level"], "note" => "exact nickname match from public user search"
              }.compact, raw_meta: meta
            )
          end

          not_found_result(
            target, url: probe_url,
            evidence: { "http_status" => status, "search_results" => results.length, "note" => "no exact nickname match in public user search" },
            raw_meta: meta
          )
        end

        def build_dorks(ref)
          query = ref[:uid] ? "space.bilibili.com/#{ref[:uid]}" : ref[:handle]
          extra = [Dorks.web("baidu", %(site:bilibili.com "#{ref[:handle]}"))]
          extra << Dorks.web("sogou", %(site:space.bilibili.com/#{ref[:uid]})) if ref[:uid]
          [Dorks.raw("bilibili_search", "哔哩哔哩用户搜索", ref[:search_url])] + web_dorks(query, site: "bilibili.com", extra: extra)
        end
      end
    end
  end
end
