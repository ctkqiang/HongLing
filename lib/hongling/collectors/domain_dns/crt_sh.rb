# frozen_string_literal: true

require "json"
require "time"
require "uri"

module HongLing
  module Collectors
    module DomainDns
      # 证书透明日志（Certificate Transparency）子域名发现收集器。
      # 使用 crt.sh 的公开 JSON 输出接口查询 %.domain 的全部证书记录，提取唯一子域名，
      # 合并签发者、首次/最近观察时间与证书数量，并按配置上限截断，避免一次扫描产生数百条记录。
      class CrtSh < Base
        HOST_PATTERN = /\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+\z/

        def initialize
          super(
            name: "crt_sh", category: "domain_dns", inputs: [:domain], source: "crt.sh", platform: "crt.sh",
            description_en: "Certificate Transparency subdomain enumeration via the public crt.sh JSON endpoint",
            description_zh: "通过 crt.sh 公开 JSON 接口枚举证书透明日志中的子域名"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          limit = [env.config.scan["max_ct_subdomains"].to_i, 1].max
          lookup_url = "https://crt.sh/?q=%25.#{URI.encode_www_form_component(domain)}&output=json"
          response = env.http.get(lookup_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => lookup_url)
          status = response.status.to_i

          if status == 404 || status == 410
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "subdomain", title: "CT subdomains", confidence: 0.0,
                                          slug: "ct", evidence: { "http_status" => status }, raw_meta: meta, tags: %w[ct subdomain]))
          end
          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "subdomain", title: "CT manual lookup", url: lookup_url, reason: "http_#{status}",
                                          dorks: [Dorks.raw("crt_sh", "crt.sh", lookup_url)], evidence: { "http_status" => status },
                                          raw_meta: meta, tags: %w[ct subdomain]))
          end
          if status >= 500
            return emit.call(build_result(target, status: "ERROR", kind: "subdomain", title: "CT subdomains", confidence: 0.0,
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: %w[ct subdomain]))
          end

          entries = begin
            JSON.parse(response.body)
          rescue JSON::ParserError
            return emit.call(gated_result(target, kind: "subdomain", title: "CT manual lookup", url: lookup_url, reason: "crt_sh_non_json_response",
                                          dorks: [Dorks.raw("crt_sh", "crt.sh", lookup_url)],
                                          evidence: { "http_status" => status, "note" => "crt.sh returned a non-JSON page (often a maintenance or challenge page)" },
                                          raw_meta: meta, tags: %w[ct subdomain]))
          end
          entries = [] unless entries.is_a?(Array)

          hosts = {}
          entries.each do |entry|
            next unless entry.is_a?(Hash)

            names = [entry["common_name"], *entry["name_value"].to_s.split("\n")]
            # 同一张证书的 common_name 与 name_value 经常重复列出同一主机，先按证书去重再累加，
            # 这样 certificate_count 表示“包含该主机的证书数量”，而不是字符串出现次数。
            entry_hosts = names.filter_map { |raw_name| normalize_host(raw_name, domain) }.uniq
            entry_hosts.each do |host|
              next if host == domain

              record = hosts[host] ||= { count: 0, issuers: [], first: nil, last: nil, common_name: entry["common_name"].to_s }
              record[:count] += 1
              issuer = entry["issuer_name"].to_s
              record[:issuers] << issuer unless issuer.empty? || record[:issuers].include?(issuer)
              not_before = parse_time(entry["not_before"])
              not_after = parse_time(entry["not_after"])
              record[:first] = not_before if not_before && (record[:first].nil? || not_before < record[:first])
              record[:last] = not_after if not_after && (record[:last].nil? || not_after > record[:last])
            end
          end

          if hosts.empty?
            emit.call(build_result(target, status: "NOT_FOUND", kind: "subdomain", title: "CT subdomains", confidence: 0.0, slug: "ct",
                                   evidence: { "certificates_scanned" => entries.length, "note" => "no subdomains found in CT logs" },
                                   raw_meta: meta, tags: %w[ct subdomain]))
            return
          end

          ordered = hosts.keys.sort
          selected = ordered.first(limit)
          selected.each do |host|
            record = hosts[host]
            emit.call(build_result(
              target, status: "FOUND", kind: "subdomain", title: host, url: "https://#{host}",
              target_type: "subdomain", target_value: host, confidence: 0.9, slug: "ct:#{host}",
              evidence: {
                "host" => host, "certificate_count" => record[:count], "issuers" => record[:issuers].first(3),
                "not_before" => record[:first]&.iso8601, "not_after" => record[:last]&.iso8601,
                "source" => "crt.sh"
              }.compact, raw_meta: meta.merge("subdomains_total" => ordered.length, "subdomains_returned" => selected.length,
                                              "subdomains_truncated" => ordered.length > selected.length),
              tags: %w[ct subdomain]
            ))
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "CT blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "subdomain", title: "CT request failed", probe_performed: true))
        end

        private

        def normalize_host(raw_name, domain)
          host = raw_name.to_s.strip.downcase.sub(/\A\*\./, "").sub(/\.\z/, "")
          return nil if host.empty? || host.include?(" ") || host.include?("@") || host.include?("/") || host.include?("*")
          return nil if host.length > 253 || !host.match?(HOST_PATTERN)
          return nil unless host == domain || host.end_with?(".#{domain}")

          host
        end

        def parse_time(value)
          return nil if value.nil? || value.to_s.empty?

          Time.parse(value.to_s).utc
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
