# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module EmailMetadata
      # 公开泄露检查 API 钩子（Have I Been Pwned v3）。
      #
      # HIBP 的邮箱查询接口要求付费 API Key，因此：
      # * 未配置 HIBP_API_KEY 时不发请求，输出 GATED_MANUAL 并提示密钥环境变量与人工查询入口；
      # * 配置密钥后只调用 breachedaccount 端点，密钥仅存活于请求头，不进入日志、报告或 raw_meta；
      # * 200 给出泄露事件列表（名称、标题、域名、日期、数据类别），404 表示未发现泄露；
      # * 429 降级为 GATED_MANUAL，401/403 视为密钥无效的 ERROR，5xx 视为上游错误。
      class BreachCheck < Base
        def initialize
          super(
            name: "breach_check", category: "email_metadata", inputs: [:email], source: "hibp",
            platform: "haveibeenpwned",
            description_en: "Public breach-exposure check via the Have I Been Pwned v3 API hook (requires HIBP_API_KEY)",
            description_zh: "通过 Have I Been Pwned v3 公开 API 钩子检查邮箱暴露面（需要 HIBP_API_KEY）"
          )
        end

        def collect(env, target, emit)
          email = target[:value].to_s
          env_name = env.config.enrichment["hibp_api_key_env"].to_s
          api_key = env.secret(env_name)
          manual_url = "https://haveibeenpwned.com/"
          dorks = [
            Dorks.raw("hibp", "Have I Been Pwned", manual_url),
            Dorks.web("google", %("#{email}" breach OR leaked))
          ]

          if api_key.nil?
            emit.call(gated_result(
              target, kind: "breach", title: "Breach exposure check (API key required)", url: manual_url,
              reason: "no_api_key", dorks: dorks,
              evidence: { "api_key_env" => env_name, "note" => "set #{env_name} to enable the HIBP breach lookup; otherwise check the email manually" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "no_api_key" }, tags: %w[email breach hibp]
            ))
            return
          end

          api_url = "https://haveibeenpwned.com/api/v3/breachedaccount/#{URI.encode_www_form_component(email)}?truncateResponse=false"
          response = env.http.get(
            api_url,
            headers: { "hibp-api-key" => api_key, "Accept" => "application/json", "User-Agent" => env.config.network["user_agent"].to_s },
            follow_redirects: true
          )
          meta = response.meta("probe_url" => "https://haveibeenpwned.com/api/v3/breachedaccount/[email]", "profile_url" => manual_url)
          status = response.status.to_i

          case status
          when 200
            breaches = JSON.parse(response.body)
            breaches = [] unless breaches.is_a?(Array)
            summary = breaches.first(50).map do |breach|
              {
                "name" => breach["Name"], "title" => breach["Title"], "domain" => breach["Domain"],
                "breach_date" => breach["BreachDate"], "added_date" => breach["AddedDate"],
                "pwn_count" => breach["PwnCount"], "data_classes" => breach["DataClasses"],
                "is_verified" => breach["IsVerified"], "is_sensitive" => breach["IsSensitive"]
              }.compact
            end
            emit.call(build_result(
              target, status: "FOUND", kind: "breach", title: "Breach exposure: #{breaches.length} breach(es)", url: manual_url,
              confidence: 0.98, slug: "breaches",
              evidence: { "count" => breaches.length, "breaches" => summary, "truncated" => breaches.length > summary.length },
              raw_meta: meta, tags: %w[email breach hibp]
            ))
          when 404
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "breach", title: "Breach exposure", url: manual_url, confidence: 0.0, slug: "breaches",
              evidence: { "http_status" => status, "note" => "no breach found for this account" }, raw_meta: meta, tags: %w[email breach hibp]
            ))
          when 429
            emit.call(gated_result(
              target, kind: "breach", title: "Breach exposure manual check", url: manual_url, reason: "hibp_rate_limited",
              dorks: dorks, evidence: { "http_status" => status, "retry_after" => response.headers["retry-after"] }, raw_meta: meta,
              tags: %w[email breach hibp]
            ))
          when 401, 403
            emit.call(build_result(
              target, status: "ERROR", kind: "breach", title: "Breach exposure check", url: manual_url, confidence: 0.0, slug: "breaches",
              evidence: { "http_status" => status, "note" => "HIBP rejected the API key; check #{env_name}" }, raw_meta: meta,
              tags: %w[email breach hibp]
            ))
          else
            emit.call(build_result(
              target, status: "ERROR", kind: "breach", title: "Breach exposure check", url: manual_url, confidence: 0.0, slug: "breaches",
              evidence: { "http_status" => status }, raw_meta: meta, tags: %w[email breach hibp]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "breach", title: "Breach exposure parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "breach", title: "Breach exposure blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "breach", title: "Breach exposure request failed", probe_performed: true))
        end
      end
    end
  end
end
