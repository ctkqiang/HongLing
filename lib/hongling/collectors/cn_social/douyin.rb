# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 抖音处理器。公开网页端由登录弹窗、验证码与 JavaScript 虚拟机壳组成，
      # 因此只做一次匿名公开探测，并把绝大多数响应归入 GATED_MANUAL：
      # * URL /user/{sec_uid}、sec_uid:... 或 uid:... 会被映射为公开档案链接；
      # * 普通昵称生成 /search/{keyword}?type=user 搜索链接；
      # * 只有响应里出现明确的不存在文案才判定 NOT_FOUND，只有拿到结构化用户资料才判定 FOUND。
      class Douyin < Platform
        USER_URL_PATTERN = %r{douyin\.com/user/([A-Za-z0-9_\-]+)}i
        SEC_UID_PREFIX = /\A(?:sec_uid|secuid|uid)\s*[:：]\s*([A-Za-z0-9_\-]+)\z/i
        SEC_UID_VALUE = /\A(MS4wLjABAAAA[A-Za-z0-9_\-]+)\z/
        NUMERIC_UID = /\A(?:uid\s*[:：]\s*)?(\d{5,})\z/i
        NOT_FOUND_MARKERS = ["用户不存在", "该用户不存在", "账号不存在", "该账号不存在", "unique_id_not_found"].freeze

        def initialize
          super(
            key: "douyin",
            display: "Douyin 抖音",
            strategy: "public probe with web-gated fallback",
            handle_note: "nickname, numeric UID, or sec_uid",
            description_en: "Douyin handle/UID profile mapping with web-gated fallback and manual search dorks",
            description_zh: "抖音昵称/UID/sec_uid 档案映射，遇到网页登录或脚本壳时降级为人工核验"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(USER_URL_PATTERN))
                 match[1]
               elsif (match = text.match(SEC_UID_PREFIX))
                 match[1]
               elsif text.match?(SEC_UID_VALUE)
                 text
               end
          numeric = text.match(NUMERIC_UID)
          if id.nil? && numeric
            id = numeric[1]
            mode = "numeric_uid"
          elsif id
            mode = "user_id"
          else
            mode = "keyword"
          end
          search_url = "https://www.douyin.com/search/#{encode_path(text)}?type=user"
          profile_url = id ? "https://www.douyin.com/user/#{id}" : nil
          {
            id: id,
            handle: text,
            profile_url: profile_url,
            search_url: search_url,
            probe_url: profile_url || search_url,
            mode: mode
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          response = env.http.get(
            ref[:probe_url],
            headers: browser_headers("Referer" => "https://www.douyin.com/"),
            follow_redirects: true
          )
          meta = response.meta(
            "probe_url" => ref[:probe_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url],
            "mapped_user_id" => ref[:id], "username_mode" => ref[:mode]
          )
          dorks = build_dorks(ref)
          status = response.status.to_i
          body = response.body.to_s
          manual_url = ref[:profile_url] || ref[:search_url]

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          if server_error?(response)
            return error_from_response(target, response, meta: meta)
          end

          if status.between?(200, 299) && structured_profile?(body, ref)
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:probe_url], confidence: 0.75,
              evidence: {
                "http_status" => status, "user_id" => ref[:id],
                "nickname" => body[/"nickname"\s*:\s*"([^"]+)"/, 1],
                "note" => "public page exposed structured user fields without authentication"
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "douyin_web_gate", url: ref[:search_url], profile_url: manual_url, dorks: dorks,
            evidence: {
              "http_status" => status, "final_url" => response.final_url.to_s, "mapped_user_id" => ref[:id],
              "note" => "Douyin web pages are rendered behind a login/verification shell; open the manual links"
            }.compact, raw_meta: meta
          )
        end

        private

        def structured_profile?(body, ref)
          return false unless body.include?("nickname") || body.include?("unique_id")
          return false if body.include?("_$jsvmprt") || body.include?("verify")

          return true if ref[:id] && body.include?(ref[:id]) && (body.include?("aweme_count") || body.include?("follower_count"))
          return true if body.include?(%("unique_id":"#{ref[:handle]}")) && body.include?("nickname")

          false
        end

        def build_dorks(ref)
          query = ref[:id] ? "douyin.com/user/#{ref[:id]}" : ref[:handle]
          extra = [Dorks.web("baidu", %(site:douyin.com "#{ref[:handle]}"))]
          extra << Dorks.web("sogou", %(site:douyin.com/user/#{ref[:id]})) if ref[:id]
          [
            Dorks.raw("douyin_search", "抖音用户搜索", ref[:search_url])
          ] + web_dorks(query, site: "douyin.com", extra: extra)
        end
      end
    end
  end
end
