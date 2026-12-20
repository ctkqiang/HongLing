# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 抖音处理器。档案/搜索 URL、不存在标记与 dork 模板来自 data/platforms.yaml。
      # * URL /user/{sec_uid}、sec_uid:...、uid:... 会被映射为公开档案链接；
      # * 普通昵称生成搜索链接；
      # * 绝大多数匿名响应是登录弹窗或 JavaScript 虚拟机壳，统一归入 GATED_MANUAL。
      class Douyin < Platform
        USER_URL_PATTERN = %r{douyin\.com/user/([A-Za-z0-9_\-]+)}i
        SEC_UID_PREFIX = /\A(?:sec_uid|secuid|uid)\s*[:：]\s*([A-Za-z0-9_\-]+)\z/i
        SEC_UID_VALUE = /\A(MS4wLjABAAAA[A-Za-z0-9_\-]+)\z/
        NUMERIC_UID = /\A(?:uid\s*[:：]\s*)?(\d{5,})\z/i

        def initialize(definition = nil)
          super(key: "douyin", definition: definition)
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
          vars = vars_for(text, "user_id" => id.to_s)
          search_url = url("search", vars)
          profile_url = id ? url("profile", vars) : nil
          {
            id: id, handle: text, profile_url: profile_url, search_url: search_url,
            probe_url: profile_url || search_url, mode: mode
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

          if status == 404 || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:probe_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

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
          render_dorks(vars_for(ref[:handle], "user_id" => ref[:id].to_s, "search_url" => ref[:search_url]))
        end
      end
    end
  end
end
