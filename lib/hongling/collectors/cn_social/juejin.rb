# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 掘金处理器。掘金个人主页使用不透明的用户 ID（24 位十六进制或数字），
      # 昵称无法直接映射到主页，因此：
      # * 传入 ID 或档案 URL 时探测公开主页，只有页面包含结构化用户字段才判定 FOUND；
      # * 传入普通昵称时直接输出 GATED_MANUAL（probe_performed=false），附站内搜索与搜索引擎 dork。
      class Juejin < Platform
        USER_URL_PATTERN = %r{juejin\.cn/user/([A-Za-z0-9]+)}i
        HEX_ID = /\A[0-9a-f]{24}\z/i
        NUMERIC_ID = /\A\d{5,}\z/
        NOT_FOUND_MARKERS = ["用户不存在", "该用户不存在", "页面不存在", "你访问的页面不存在"].freeze
        GATE_MARKERS = ["请登录", "登录后查看", "安全验证"].freeze
        PROFILE_MARKERS = ["user_name", "user_id", "userInfo", "nickname", "company", "job_title"].freeze

        def initialize
          super(
            key: "juejin",
            display: "Juejin 掘金",
            strategy: "opaque user ID probe, manual search for nicknames",
            handle_note: "24-hex / numeric user ID or nickname",
            description_en: "Juejin opaque user ID profile probe; nicknames become manual search links with dorks",
            description_zh: "掘金不透明用户 ID 的公开主页探测；昵称输入直接生成人工搜索链接与 dork"
          )
        end

        def normalize_reference(raw)
          text = strip_at(raw)
          id = if (match = text.match(USER_URL_PATTERN))
                 match[1]
               elsif text.start_with?("juejin:")
                 text.split(":", 2).last
               elsif text.match?(HEX_ID) || text.match?(NUMERIC_ID)
                 text
               end
          search_url = "https://juejin.cn/search?query=#{encode(text)}&type=1"
          {
            id: id,
            handle: text,
            profile_url: id ? "https://juejin.cn/user/#{id}" : nil,
            search_url: search_url,
            mode: id ? "user_id" : "nickname"
          }
        end

        def run_check(env, target)
          ref = normalize_reference(target[:value])
          dorks = build_dorks(ref)

          if ref[:id].nil?
            return gated_manual(
              target, reason: "juejin_search_requires_manual_verification", url: ref[:search_url], profile_url: ref[:search_url],
              dorks: dorks, evidence: {
                "note" => "Juejin profile URLs use opaque IDs; use the manual search and dorks to confirm nickname ownership"
              }, raw_meta: { "probe_performed" => false, "gate_reason" => "juejin_search_requires_manual_verification" }
            )
          end

          response = env.http.get(
            ref[:profile_url],
            headers: browser_headers("Referer" => "https://juejin.cn/"),
            follow_redirects: true
          )
          meta = response.meta("probe_url" => ref[:profile_url], "profile_url" => ref[:profile_url], "search_url" => ref[:search_url], "mapped_user_id" => ref[:id])
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s

          if status == 404 || NOT_FOUND_MARKERS.any? { |marker| body.include?(marker) }
            return not_found_result(target, url: ref[:profile_url], evidence: { "http_status" => status, "mapped_user_id" => ref[:id] }, raw_meta: meta)
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          gate = Services::GateDetector.reason(response, extra_markers: GATE_MARKERS)
          if gate || status == 401 || status == 429
            return gated_manual(target, reason: "juejin_login_or_captcha_wall", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
                                evidence: { "http_status" => status, "upstream_reason" => gate, "mapped_user_id" => ref[:id] }.compact, raw_meta: meta)
          end

          if status.between?(200, 299) && body.include?(ref[:id]) && PROFILE_MARKERS.any? { |marker| body.include?(marker) }
            return found_result(
              target, profile_url: ref[:profile_url], url: ref[:profile_url], confidence: 0.75,
              evidence: { "http_status" => status, "mapped_user_id" => ref[:id], "page_title" => html_title(body) }, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "juejin_requires_manual_verification", url: ref[:search_url], profile_url: ref[:profile_url], dorks: dorks,
            evidence: { "http_status" => status, "final_url" => final_url, "mapped_user_id" => ref[:id], "note" => "profile page is rendered client-side without a definitive server signal" },
            raw_meta: meta
          )
        end

        private

        def build_dorks(ref)
          query = ref[:id] ? "juejin.cn/user/#{ref[:id]}" : ref[:handle]
          extra = [Dorks.web("baidu", %(site:juejin.cn "#{ref[:handle]}"))]
          extra << Dorks.web("sogou", %(site:juejin.cn/user/#{ref[:id]})) if ref[:id]
          [Dorks.raw("juejin_search", "掘金搜索", ref[:search_url])] + web_dorks(query, site: "juejin.cn", extra: extra)
        end
      end
    end
  end
end
