# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module DomainDns
      # HackerTarget 公开主机搜索接口（免密钥、按日限量的被动 DNS 观测）。
      # 返回 "hostname,ip" 文本行，本收集器把它们作为子域名与 IP 关联证据输出；
      # 配额耗尽或接口报错时降级为 GATED_MANUAL，保留可人工打开的来源链接。
      class HostSearch < Base
        QuotaError = Class.new(StandardError)

        def initialize
          super(
            name: "hackertarget_hostsearch", category: "domain_dns", inputs: [:domain], source: "hackertarget",
            platform: "hackertarget",
            description_en: "Keyless passive hostname/IP observations from the HackerTarget hostsearch API",
            description_zh: "通过免密钥的 HackerTarget hostsearch 接口获取被动观测到的主机名与 IP 对应关系"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          limit = [env.config.scan["max_passive_dns"].to_i, 1].max
          api_url = "https://api.hackertarget.com/hostsearch/?q=#{URI.encode_www_form_component(domain)}"
          response = env.http.get(api_url, headers: { "Accept" => "text/plain" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url)
          status = response.status.to_i
          body = response.body.to_s.strip
          manual = [Dorks.raw("hackertarget_hostsearch", "HackerTarget Host Search", api_url)]

          if [401, 403, 429, 451].include?(status) || quota_or_error?(body)
            detail = body.empty? ? "http_#{status}" : body.lines.first.to_s.strip[0, 200]
            return emit.call(gated_result(target, kind: "subdomain", title: "Passive DNS manual lookup", url: api_url,
                                          reason: "hackertarget_quota_or_error", dorks: manual,
                                          evidence: { "http_status" => status, "response" => detail }, raw_meta: meta,
                                          tags: %w[passive_dns subdomain]))
          end
          if status >= 500
            return emit.call(build_result(target, status: "ERROR", kind: "subdomain", title: "Passive DNS observations", confidence: 0.0,
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[passive_dns subdomain]))
          end
          if body.downcase.include?("no results") || status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "subdomain", title: "Passive DNS observations", confidence: 0.0,
                                          slug: "hackertarget", evidence: { "http_status" => status, "note" => "no hostname/IP pairs returned" },
                                          raw_meta: meta, tags: %w[passive_dns subdomain]))
          end

          pairs = parse_pairs(body, domain)
          if pairs.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "subdomain", title: "Passive DNS observations", confidence: 0.0,
                                          slug: "hackertarget", evidence: { "http_status" => status, "note" => "no hostname/IP pairs returned" },
                                          raw_meta: meta, tags: %w[passive_dns subdomain]))
          end

          selected = pairs.first(limit)
          selected.each do |pair|
            emit.call(build_result(
              target, status: "FOUND", kind: "subdomain", title: "Passive DNS: #{pair[:host]}", url: "https://#{pair[:host]}",
              target_type: "subdomain", target_value: pair[:host], confidence: 0.8, slug: "hostsearch:#{pair[:host]}:#{pair[:ip]}",
              evidence: { "host" => pair[:host], "ip" => pair[:ip], "record_type" => "A", "provider" => "hackertarget" },
              raw_meta: meta.merge("pairs_total" => pairs.length, "pairs_returned" => selected.length), tags: %w[passive_dns subdomain]
            ))
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "Passive DNS blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "Passive DNS request failed", probe_performed: true))
        end

        private

        def quota_or_error?(body)
          text = body.to_s.downcase
          text.start_with?("error") || text.include?("api count exceeded") || text.include?("this api requires") ||
            text.include?("invalid domain") || text.include?("rate limit")
        end

        def parse_pairs(body, domain)
          seen = {}
          body.each_line.filter_map do |line|
            host, ip = line.strip.split(",", 2).map { |part| part.to_s.strip.downcase }
            next if host.nil? || ip.nil? || host.empty? || ip.empty?
            next unless host == domain || host.end_with?(".#{domain}")
            next if host == domain
            next if seen["#{host}|#{ip}"]

            seen["#{host}|#{ip}"] = true
            { host: host, ip: ip }
          end.sort_by { |pair| [pair[:host], pair[:ip]] }
        end
      end
    end
  end
end
