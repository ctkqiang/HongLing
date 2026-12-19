# frozen_string_literal: true

module HongLing
  module Collectors
    module DomainDns
      # 公共 DNS 记录收集器：A、AAAA、NS、CNAME、SOA、CAA。
      # MX、SPF 与 DMARC 由 email_metadata 阶段的 EmailDns 收集器负责，避免在结果里重复出现。
      # 每条记录单独成为一条结果，并通过 slug（例如 "A:104.20.23.154"）区分指纹。
      class DnsRecords < Base
        RECORD_QUERIES = %i[a aaaa ns cname soa caa].freeze

        def initialize
          super(
            name: "dns_records", category: "domain_dns", inputs: [:domain], source: "dns", platform: "dns",
            description_en: "Passive public DNS lookups: A, AAAA, NS, CNAME, SOA, and CAA records",
            description_zh: "公共 DNS 查询：A、AAAA、NS、CNAME、SOA 与 CAA 记录"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          dns = env.dns || Services::DnsResolver.new(config: env.config)
          found = 0
          errors = 0

          RECORD_QUERIES.each do |type|
            begin
              case type
              when :a
                dns.a(domain).uniq.sort.each do |ip|
                  found += 1
                  emit.call(record_result(target, "A", ip, "ip" => ip, "value" => ip, "host" => domain, "slug" => "A:#{ip}"))
                end
              when :aaaa
                dns.aaaa(domain).uniq.sort.each do |ip|
                  found += 1
                  emit.call(record_result(target, "AAAA", ip, "ip" => ip, "value" => ip, "host" => domain, "slug" => "AAAA:#{ip}"))
                end
              when :ns
                dns.ns(domain).uniq.sort.each do |host|
                  found += 1
                  emit.call(record_result(target, "NS", host, "nameserver" => host, "value" => host, "host" => domain, "slug" => "NS:#{host}"))
                end
              when :cname
                dns.cname(domain).uniq.sort.each do |host|
                  found += 1
                  emit.call(record_result(target, "CNAME", host, "cname" => host, "value" => host, "host" => domain, "slug" => "CNAME:#{host}"))
                end
              when :soa
                soa = dns.soa(domain)
                if soa
                  found += 1
                  emit.call(record_result(target, "SOA", soa["mname"], soa.merge("soa" => soa, "value" => soa["mname"], "host" => domain, "slug" => "SOA")))
                end
              when :caa
                dns.caa(domain).each do |caa|
                  value = "#{caa['tag']} #{caa['value']}".strip
                  next if value.empty?

                  found += 1
                  emit.call(record_result(target, "CAA", value, caa.merge("caa" => caa, "value" => value, "host" => domain, "slug" => "CAA:#{value}")))
                end
              end
            rescue DnsError, StandardError => e
              errors += 1
              emit.call(build_result(
                target, status: "ERROR", kind: "dns_record", title: "DNS #{type.to_s.upcase} error", confidence: 0.0,
                slug: "error:#{type}", evidence: { "record_type" => type.to_s.upcase, "error" => e.message, "error_class" => e.class.name },
                raw_meta: { "probe_performed" => true, "dns_query" => "#{domain} IN #{type.to_s.upcase}" }, tags: %w[dns error]
              ))
            end
          end

          return unless found.zero? && errors.zero?

          emit.call(build_result(
            target, status: "NOT_FOUND", kind: "dns_record", title: "DNS records", confidence: 0.0, slug: "dns:none",
            evidence: { "note" => "no A, AAAA, NS, CNAME, SOA, or CAA records were returned" },
            raw_meta: { "probe_performed" => true, "dns_query" => domain }, tags: %w[dns]
          ))
        end

        private

        def record_result(target, type, display, evidence)
          evidence = evidence.dup
          slug = evidence.delete("slug")
          build_result(
            target, status: "FOUND", kind: "dns_record", title: "#{type} #{display}", confidence: 0.98, slug: slug,
            evidence: { "record_type" => type, "host" => target[:value] }.merge(evidence),
            raw_meta: { "probe_performed" => true, "dns_query" => "#{target[:value]} IN #{type}", "dns_provider" => "system" },
            tags: %w[dns public]
          )
        end
      end
    end
  end
end
