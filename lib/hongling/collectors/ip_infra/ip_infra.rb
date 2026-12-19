# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module IpInfra
      # IP 基础设施收集器。根据目标类型执行两条路径：
      #
      # * IP 目标（流水线在 DNS 解析后为每个公网 IP 派生）：
      #   - RDAP（rdap.org，失败时回退 rdap.arin.net）给出网络段、注册机构与事件；
      #   - ipwho.is 给出 ASN、组织、ISP、注册域名与地理位置，失败时回退 ipinfo.io；
      #   - 结合 HostingClassifier 生成被动托管标签（cloud、hosting、cdn、telecom 等）。
      # * ASN 目标（来自种子）：RDAP autnum 给出 ASN 名称、注册机构与事件，
      #   再尝试用 HackerTarget aslookup 补充通过 BGP 宣告的前缀列表（限量保存）。
      #
      # 所有上游都是公开、免登录的接口；失败或限流时输出 GATED_MANUAL / ERROR 并保留人工入口。
      class IpInfra < Base
        def initialize
          super(
            name: "ip_infra", category: "ip_infra", inputs: %i[asn ip], source: "ip_intel", platform: "ip_infra",
            description_en: "Passive IP/ASN enrichment via public RDAP, ipwho.is/ipinfo, and BGP prefix listings",
            description_zh: "通过公开 RDAP、ipwho.is/ipinfo 与 BGP 前缀列表对 IP/ASN 做被动基础设施扩展"
          )
        end

        def collect(env, target, emit)
          case target[:type].to_s
          when "asn" then check_asn(env, target, emit)
          when "ip" then check_ip(env, target, emit)
          else
            emit.call(build_result(target, status: "SKIPPED", kind: "ip_network", title: "IP infrastructure", confidence: 0.0,
                                   evidence: { "reason" => "unsupported_target_type" }, raw_meta: { "probe_performed" => false },
                                   tags: ["ip_infra"]))
          end
        end

        private

        def check_ip(env, target, emit)
          ip = target[:value].to_s
          unless Services::Canonicalizer.public_ip?(ip)
            emit.call(build_result(target, status: "SKIPPED", kind: "ip_network", title: "IP intelligence", confidence: 0.0,
                                   evidence: { "reason" => "non_public_ip", "ip" => ip }, raw_meta: { "probe_performed" => false },
                                   tags: ["ip_infra"]))
            return
          end

          check_ip_rdap(env, target, ip, emit)
          check_ip_asn(env, target, ip, emit)
        end

        def check_ip_rdap(env, target, ip, emit)
          response = fetch_rdap_ip(env, ip)
          meta = response.meta("probe_url" => response.url, "profile_url" => "https://bgp.he.net/ip/#{ip}")
          status = response.status.to_i
          if status.between?(200, 299)
            document = JSON.parse(response.body)
            record = parse_ip_rdap(document, ip)
            emit.call(build_result(
              target, status: "FOUND", kind: "ip_network", source: "rdap", platform: "rdap",
              title: record["cidr"] ? "IP network #{record['cidr']}" : "IP network record",
              url: response.final_url.to_s, confidence: 0.95, slug: "rdap:#{ip}:network", evidence: record,
              raw_meta: meta, tags: %w[rdap ip_infra network]
            ))
          elsif [404, 410].include?(status)
            emit.call(build_result(target, status: "NOT_FOUND", kind: "ip_network", source: "rdap", platform: "rdap",
                                   title: "IP network record", confidence: 0.0, slug: "rdap:#{ip}",
                                   evidence: { "http_status" => status, "note" => "no RDAP network object returned" }, raw_meta: meta,
                                   tags: %w[rdap ip_infra]))
          elsif [401, 403, 429, 451].include?(status)
            emit.call(gated_result(target, kind: "ip_network", title: "IP RDAP manual lookup", url: "https://rdap.org/ip/#{ip}",
                                   reason: "rdap_http_#{status}", dorks: manual_ip_links(ip), evidence: { "http_status" => status },
                                   raw_meta: meta, tags: %w[rdap ip_infra]))
          else
            emit.call(build_result(target, status: "ERROR", kind: "ip_network", source: "rdap", platform: "rdap",
                                   title: "IP RDAP lookup error", confidence: 0.0, slug: "rdap:#{ip}",
                                   evidence: { "http_status" => status }, raw_meta: meta, tags: %w[rdap ip_infra]))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "ip_network", source: "rdap", platform: "rdap", title: "IP RDAP parse error", probe_performed: true))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "ip_network", source: "rdap", platform: "rdap", title: "IP RDAP lookup failed", probe_performed: true))
        end

        # 优先使用 rdap.org 引导；遇到网络异常、5xx 或限流时回退到 ARIN 的 RDAP 入口，
        # 该入口对非 ARIN 区域会返回重定向或相应的注册局对象。
        def fetch_rdap_ip(env, ip)
          headers = { "Accept" => "application/rdap+json, application/json" }
          primary = begin
            env.http.get("https://rdap.org/ip/#{ip}", headers: headers, follow_redirects: true)
          rescue HttpError
            nil
          end
          return primary if primary && primary.status.to_i < 500 && ![401, 403, 429, 451].include?(primary.status.to_i)

          fallback = begin
            env.http.get("https://rdap.arin.net/registry/ip/#{ip}", headers: headers, follow_redirects: true)
          rescue HttpError
            nil
          end
          return fallback if fallback && (primary.nil? || fallback.status.to_i < 500 || fallback.status.to_i == 404)
          return primary if primary
          raise HttpError.new("both RDAP endpoints failed for #{ip}", url: "https://rdap.org/ip/#{ip}", attempts: 1)
        end

        def parse_ip_rdap(document, ip)
          cidrs = Array(document["cidr0_cidrs"]).filter_map do |entry|
            next unless entry.is_a?(Hash)

            prefix = entry["v4prefix"] || entry["v6prefix"]
            next unless prefix

            "#{prefix}/#{entry['length']}"
          end
          entities = entity_summaries(document["entities"])
          org = entities.find { |entity| Array(entity["roles"]).any? { |role| role.to_s.match?(/registrant|administrative|technical/i) } } ||
                entities.first
          events = {}
          Array(document["events"]).each { |event| events[event["eventAction"].to_s] = event["eventDate"].to_s unless event["eventAction"].to_s.empty? }
          {
            "ip" => ip, "handle" => document["handle"], "network_name" => document["name"],
            "start_address" => document["startAddress"], "end_address" => document["endAddress"],
            "ip_version" => document["ipVersion"], "type" => document["type"], "country" => document["country"],
            "cidr" => cidrs.first, "cidrs" => cidrs, "registrant" => org && (org["name"] || org["handle"]),
            "emails" => org && org["emails"], "events" => events, "parent_handle" => document["parentHandle"]
          }.compact
        end

        def check_ip_asn(env, target, ip, emit)
          lookup = fetch_ip_asn(env, ip)
          response = lookup[:response]
          source = lookup[:source]
          meta = response.meta(
            "probe_url" => response.url, "fallback_source" => (source == "ipinfo.io" ? "ipwho.is" : nil),
            "profile_url" => "https://bgp.he.net/ip/#{ip}"
          )
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            emit.call(gated_result(target, kind: "ip_asn", title: "IP ASN manual lookup", url: "https://bgp.he.net/ip/#{ip}",
                                   reason: "ip_asn_http_#{status}", dorks: manual_ip_links(ip), evidence: { "http_status" => status },
                                   raw_meta: meta, tags: %w[ip_infra asn]))
            return
          end
          if status >= 500
            emit.call(build_result(target, status: "ERROR", kind: "ip_asn", source: source, platform: source, title: "IP ASN lookup error",
                                   confidence: 0.0, slug: "ipasn:#{ip}", evidence: { "http_status" => status }, raw_meta: meta, tags: %w[ip_infra asn]))
            return
          end

          document = JSON.parse(response.body)
          record = parse_ip_asn(document, ip, source)
          if record.nil?
            emit.call(build_result(target, status: "NOT_FOUND", kind: "ip_asn", source: source, platform: source, title: "IP ASN record",
                                   confidence: 0.0, slug: "ipasn:#{ip}", evidence: { "ip" => ip, "note" => "no ASN data returned" },
                                   raw_meta: meta, tags: %w[ip_infra asn]))
            return
          end

          title = [record["asn"], record["org"]].compact.reject(&:empty?).join(" ")
          title = "IP ASN record" if title.empty?
          emit.call(build_result(
            target, status: "FOUND", kind: "ip_asn", source: source, platform: source, title: title, url: response.url,
            confidence: 0.9, slug: "ipasn:#{ip}", evidence: record, raw_meta: meta.merge("source_provider" => source),
            tags: %w[ip_infra asn hosting]
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "ip_asn", source: "ipwho.is", platform: "ipwho.is", title: "IP ASN parse error", probe_performed: true))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "ip_asn", source: "ipwho.is", platform: "ipwho.is", title: "IP ASN lookup failed", probe_performed: true))
        end

        # 主用 ipwho.is；网络错误、5xx 或 429 时回退 ipinfo.io 的免密钥 JSON 端点。
        def fetch_ip_asn(env, ip)
          primary = begin
            env.http.get("https://ipwho.is/#{ip}", headers: { "Accept" => "application/json" }, follow_redirects: true)
          rescue HttpError
            nil
          end
          if primary && primary.status.to_i < 500 && ![401, 403, 429, 451].include?(primary.status.to_i)
            return { response: primary, source: "ipwho.is" }
          end

          fallback = begin
            env.http.get("https://ipinfo.io/#{ip}/json", headers: { "Accept" => "application/json" }, follow_redirects: true)
          rescue HttpError
            nil
          end
          if fallback && fallback.status.to_i == 200
            return { response: fallback, source: "ipinfo.io" }
          end
          return { response: primary, source: "ipwho.is" } if primary
          return { response: fallback, source: "ipinfo.io" } if fallback

          raise HttpError.new("all IP ASN providers failed for #{ip}", url: "https://ipwho.is/#{ip}", attempts: 1)
        end

        def parse_ip_asn(document, ip, source)
          if source == "ipinfo.io"
            org_line = document["org"].to_s
            match = org_line.match(/\A(AS\d+)\s+(.*)\z/i)
            asn = match ? match[1].upcase : nil
            org = match ? match[2].strip : org_line
            return nil if asn.nil? && org.empty? && document["error"]

            return {
              "ip" => ip, "asn" => asn, "org" => org.empty? ? nil : org, "isp" => nil, "domain" => nil,
              "hostname" => document["hostname"], "country" => document["country"], "region" => document["region"],
              "city" => document["city"], "postal" => document["postal"], "timezone" => document["timezone"],
              "hosting_tags" => Services::HostingClassifier.tags(org: org, country_code: document["country"]),
              "provider" => "ipinfo.io"
            }.compact
          end

          return nil if document["success"] == false

          connection = document["connection"].is_a?(Hash) ? document["connection"] : {}
          asn_number = connection["asn"].to_i
          asn = asn_number.positive? ? "AS#{asn_number}" : nil
          org = connection["org"].to_s
          isp = connection["isp"].to_s
          domain = connection["domain"].to_s
          {
            "ip" => ip, "asn" => asn, "asn_number" => (asn_number.positive? ? asn_number : nil),
            "org" => org.empty? ? nil : org, "isp" => isp.empty? ? nil : isp, "domain" => domain.empty? ? nil : domain,
            "country" => document["country"], "country_code" => document["country_code"], "region" => document["region"],
            "city" => document["city"], "postal" => document["postal"], "continent" => document["continent"],
            "timezone" => document.dig("timezone", "id"),
            "hosting_tags" => Services::HostingClassifier.tags(org: org, isp: isp, domain: domain, country_code: document["country_code"]),
            "provider" => "ipwho.is"
          }.compact
        end

        def check_asn(env, target, emit)
          asn = Services::Canonicalizer.asn(target[:value]) || target[:value].to_s.upcase
          number = asn.delete_prefix("AS")
          rdap_url = "https://rdap.arin.net/registry/autnum/#{number}"
          response = env.http.get(rdap_url, headers: { "Accept" => "application/rdap+json, application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => rdap_url, "profile_url" => "https://bgp.he.net/#{asn}")
          status = response.status.to_i

          if status == 404 || status == 410
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "asn", source: "rdap", platform: "rdap", title: "ASN record",
                                          confidence: 0.0, slug: "asn:#{asn}", evidence: { "http_status" => status, "asn" => asn },
                                          raw_meta: meta, tags: %w[rdap ip_infra asn]))
          end
          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "asn", title: "ASN manual lookup", url: "https://bgp.he.net/#{asn}",
                                          reason: "rdap_http_#{status}", dorks: manual_asn_links(asn), evidence: { "http_status" => status, "asn" => asn },
                                          raw_meta: meta, tags: %w[rdap ip_infra asn]))
          end
          if status >= 500
            return emit.call(build_result(target, status: "ERROR", kind: "asn", source: "rdap", platform: "rdap", title: "ASN lookup error",
                                          confidence: 0.0, slug: "asn:#{asn}", evidence: { "http_status" => status, "asn" => asn },
                                          raw_meta: meta, tags: %w[rdap ip_infra asn]))
          end

          document = JSON.parse(response.body)
          entities = entity_summaries(document["entities"])
          org = entities.find { |entity| Array(entity["roles"]).any? { |role| role.to_s.match?(/registrant|administrative/i) } } || entities.first
          events = {}
          Array(document["events"]).each { |event| events[event["eventAction"].to_s] = event["eventDate"].to_s unless event["eventAction"].to_s.empty? }
          name = document["name"].to_s
          prefixes, prefix_note = fetch_asn_prefixes(env, asn)
          record = {
            "asn" => asn, "name" => name, "handle" => document["handle"], "country" => document["country"],
            "start_autnum" => document["startAutnum"], "end_autnum" => document["endAutnum"],
            "org" => org && (org["name"] || org["handle"]), "emails" => org && org["emails"], "events" => events,
            "prefixes" => prefixes, "prefix_count" => prefixes.length, "prefix_note" => prefix_note,
            "hosting_tags" => Services::HostingClassifier.tags(org: "#{name} #{org && org['name']}", country_code: document["country"])
          }.compact
          emit.call(build_result(
            target, status: "FOUND", kind: "asn", source: "rdap", platform: "rdap",
            title: [asn, name].reject(&:empty?).join(" "), url: response.final_url.to_s, confidence: 0.9,
            slug: "asn:#{asn}", evidence: record, raw_meta: meta, tags: %w[rdap ip_infra asn]
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "asn", source: "rdap", platform: "rdap", title: "ASN parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "asn", source: "rdap", platform: "rdap", title: "ASN lookup blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "asn", source: "rdap", platform: "rdap", title: "ASN lookup failed", probe_performed: true))
        end

        # 尝试补充 ASN 的 BGP 前缀；此处属于增强信息，任何失败都只写入 prefix_note，不影响 ASN 主结果。
        def fetch_asn_prefixes(env, asn)
          response = env.http.get("https://api.hackertarget.com/aslookup/?q=#{asn}", headers: { "Accept" => "text/plain" }, follow_redirects: true)
          body = response.body.to_s.strip
          return [[], "http_#{response.status}"] unless response.status.to_i == 200
          return [[], body.lines.first.to_s.strip[0, 160]] if body.downcase.start_with?("error", "api count exceeded")

          tokens = body.split(/\s+/)
          tokens.shift(2) # 前两个字段是带引号的 ASN 与组织描述，前缀从第三个字段开始。
          prefixes = tokens.select { |token| token.match?(%r{\A[0-9a-fA-F:.]+/\d{1,3}\z}) }.uniq
          [prefixes.first(30), nil]
        rescue HttpError
          [[], "lookup_failed"]
        end

        def entity_summaries(entities, depth = 0)
          return [] if depth > 4

          Array(entities).flat_map do |entity|
            vcard = extract_vcard(entity["vcardArray"])
            summary = {
              "handle" => entity["handle"], "roles" => Array(entity["roles"]).map(&:to_s),
              "name" => vcard[:fn] || vcard[:org], "emails" => vcard[:emails]
            }.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
            [summary] + entity_summaries(entity["entities"], depth + 1)
          end
        end

        def extract_vcard(vcard_array)
          result = { emails: [] }
          return result unless vcard_array.is_a?(Array) && vcard_array[1].is_a?(Array)

          vcard_array[1].each do |entry|
            next unless entry.is_a?(Array) && entry.length >= 4

            case entry[0].to_s
            when "fn" then result[:fn] = entry[3].to_s
            when "org" then result[:org] = entry[3].to_s
            when "email" then result[:emails] << entry[3].to_s
            end
          end
          result
        end

        def manual_ip_links(ip)
          [
            Dorks.raw("bgp_he", "BGP.HE.NET", "https://bgp.he.net/ip/#{ip}"),
            Dorks.raw("rdap", "RDAP", "https://rdap.org/ip/#{ip}"),
            Dorks.raw("ipinfo", "ipinfo.io", "https://ipinfo.io/#{ip}"),
            Dorks.raw("ipwhois", "ipwho.is", "https://ipwho.is/#{ip}")
          ]
        end

        def manual_asn_links(asn)
          [
            Dorks.raw("bgp_he", "BGP.HE.NET", "https://bgp.he.net/#{asn}"),
            Dorks.raw("hackertarget_aslookup", "HackerTarget AS Lookup", "https://api.hackertarget.com/aslookup/?q=#{asn}"),
            Dorks.raw("rdap", "RDAP (ARIN)", "https://rdap.arin.net/registry/autnum/#{asn.delete_prefix('AS')}")
          ]
        end
      end
    end
  end
end
