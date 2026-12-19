# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module DomainDns
      # AlienVault OTX 被动 DNS 历史记录（可选收集器，默认关闭）。
      #
      # OTX 当前要求 API Key 才能访问被动 DNS 接口，因此：
      # * 未配置密钥时不发起请求，直接输出 GATED_MANUAL，提示人工打开 OTX 页面；
      # * 配置了密钥时把它放在 X-OTX-API-KEY 请求头中（只从环境变量读取，不写入配置或日志）；
      # * 结果按 hostname + address 去重，保留首次/最近观测时间、记录类型与 ASN。
      class OtxPassiveDns < Base
        def initialize
          super(
            name: "otx_passive_dns", category: "domain_dns", inputs: [:domain], source: "otx", platform: "otx",
            description_en: "Optional AlienVault OTX passive DNS history (requires OTX_API_KEY; gated manual without a key)",
            description_zh: "可选的 AlienVault OTX 被动 DNS 历史记录（需要 OTX_API_KEY，缺少密钥时转人工核验）"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          limit = [env.config.scan["max_passive_dns"].to_i, 1].max
          manual_url = "https://otx.alienvault.com/indicator/domain/#{URI.encode_www_form_component(domain)}"
          env_name = env.config.enrichment["otx_api_key_env"].to_s
          api_key = env.secret(env_name)

          if api_key.nil?
            return emit.call(gated_result(
              target, kind: "subdomain", title: "OTX passive DNS (API key required)", url: manual_url,
              reason: "otx_api_key_missing", dorks: [Dorks.raw("otx", "AlienVault OTX", manual_url)],
              evidence: { "api_key_env" => env_name, "note" => "set #{env_name} to enable passive DNS history from OTX" },
              raw_meta: { "probe_performed" => false, "gate_reason" => "otx_api_key_missing" }, tags: %w[passive_dns subdomain otx]
            ))
          end

          api_url = "https://otx.alienvault.com/api/v1/indicators/domain/#{URI.encode_www_form_component(domain)}/passive_dns"
          response = env.http.get(
            api_url,
            headers: { "Accept" => "application/json", "X-OTX-API-KEY" => api_key },
            follow_redirects: true
          )
          meta = response.meta("probe_url" => api_url.gsub(api_key, "[redacted]"), "api_key_redacted" => true)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "subdomain", title: "OTX passive DNS manual lookup", url: manual_url,
                                          reason: "otx_http_#{status}", dorks: [Dorks.raw("otx", "AlienVault OTX", manual_url)],
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[passive_dns subdomain otx]))
          end
          if status >= 500
            return emit.call(build_result(target, status: "ERROR", kind: "subdomain", title: "OTX passive DNS", confidence: 0.0,
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[passive_dns subdomain otx]))
          end

          document = JSON.parse(response.body)
          records = Array(document["passive_dns"])
          pairs = records.filter_map do |record|
            next unless record.is_a?(Hash)

            host = record["hostname"].to_s.downcase.sub(/\.\z/, "")
            next unless host == domain || host.end_with?(".#{domain}")

            { host: host, ip: record["address"].to_s, record_type: record["record_type"].to_s, first: record["first"].to_s, last: record["last"].to_s, asn: record["asn"].to_s }
          end.uniq { |pair| [pair[:host], pair[:ip], pair[:record_type]] }

          if pairs.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "subdomain", title: "OTX passive DNS", confidence: 0.0,
                                          slug: "otx", evidence: { "records" => records.length }, raw_meta: meta, tags: %w[passive_dns subdomain otx]))
          end

          pairs.first(limit).each do |pair|
            emit.call(build_result(
              target, status: "FOUND", kind: "subdomain", title: "OTX passive DNS: #{pair[:host]}", url: "https://#{pair[:host]}",
              target_type: "subdomain", target_value: pair[:host], confidence: 0.85,
              slug: "otx:#{pair[:host]}:#{pair[:ip]}:#{pair[:record_type]}",
              evidence: { "host" => pair[:host], "ip" => pair[:ip], "value" => pair[:ip], "record_type" => pair[:record_type],
                          "first_seen" => pair[:first], "last_seen" => pair[:last], "asn" => pair[:asn], "provider" => "otx" }.compact,
              raw_meta: meta.merge("pairs_total" => pairs.length), tags: %w[passive_dns subdomain otx]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "OTX parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "OTX blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "OTX request failed", probe_performed: true))
        end
      end
    end
  end
end
