# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module Company
      # 免 API Key / Token 的 FOFA / Shodan 类外部资产检查：
      # * HackerTarget hostsearch 与 crt.sh 证书透明日志发现子域名；
      # * crt.sh 子域名通过本地 DNS 解析补充 IP；
      # * urlscan.io 公开搜索接口获取公开扫描到的 URL、页面、IP、ASN 与服务器指纹；
      # * 对发现的公网 IP 调用 Shodan InternetDB 免密钥官方端点，读取开放端口、CPE、标签与已知漏洞编号。
      # 所有来源均为公开、免密钥页面或接口；不登录、不绕过验证码、不进行端口扫描或漏洞利用。
      class AttackSurface < Base
        HOSTSEARCH_URL = "https://api.hackertarget.com/hostsearch/"
        CRTSH_URL = "https://crt.sh/"
        URLSCAN_SEARCH_URL = "https://urlscan.io/api/v1/search/"
        INTERNETDB_URL = "https://internetdb.shodan.io/"
        MAX_HOSTS = 80
        MAX_CRTSH_HOSTS = 15
        MAX_INTERNETDB_IPS = 10
        MAX_URLSCAN_RESULTS = 8

        def initialize
          super(
            name: "company_attack_surface", category: "company", inputs: [:org, :domain],
            source: "keyless_asset_discovery", platform: "company_assets",
            description_en: "Keyless FOFA/Shodan-style external asset check: HackerTarget + crt.sh subdomains, urlscan.io public scans and Shodan InternetDB ports/CPEs/vulns (no API keys or tokens)",
            description_zh: "免 API Key 的 FOFA/Shodan 类外部资产检查：HackerTarget + crt.sh 子域名、urlscan.io 公开扫描与 Shodan InternetDB 端口/CPE/漏洞（无需令牌）"
          )
        end

        def collect(env, target, emit)
          value = target[:value].to_s.strip
          tags = %w[company assets attack_surface]
          domain, resolution_meta, resolution_status, reason = resolve_domain(env, target)
          if domain.nil?
            case resolution_status
            when "GATED", "UNKNOWN"
              emit.call(gated_result(
                target, kind: "manual", title: "Company external asset manual search",
                reason: reason || "official_website_unknown", dorks: generic_dorks(value),
                evidence: { "company" => value, "note" => "No official domain could be resolved without guessing; use the search links to determine the company domain." },
                raw_meta: resolution_meta || {}, tags: tags
              ))
            when "ERROR"
              emit.call(error_result(
                target, RuntimeError.new(reason.to_s), kind: "attack_surface",
                title: "Company domain resolution failed", probe_performed: !resolution_meta.to_h.empty?,
                raw_meta: resolution_meta || {}, tags: tags
              ))
            end
            return
          end

          dorks = domain_dorks(domain)
          source_status = {}
          metas = {}
          host_ips = {}

          pairs, ht_status, ht_meta = hackertarget_pairs(env, domain)
          source_status["hackertarget_hostsearch"] = ht_status
          metas["hackertarget_hostsearch"] = ht_meta if ht_meta && !ht_meta.empty?
          pairs.each { |host, ip| add_host_ip(host_ips, host, ip) }

          ct_hosts, ct_status, ct_meta = crtsh_hosts(env, domain)
          source_status["crt_sh"] = ct_status
          metas["crt_sh"] = ct_meta if ct_meta && !ct_meta.empty?
          resolver = dns_resolver(env)
          ct_hosts.first(MAX_CRTSH_HOSTS).each do |host|
            add_host(host_ips, host)
            next unless resolver

            begin
              Array(resolver.resolve_ips(host)).each { |ip| add_host_ip(host_ips, host, ip.to_s) }
            rescue StandardError
              next
            end
          end

          urlscan_assets, us_status, us_meta = urlscan_search(env, domain)
          source_status["urlscan"] = us_status
          metas["urlscan"] = us_meta if us_meta && !us_meta.empty?
          urlscan_assets.each do |asset|
            host = Services::Canonicalizer.domain(asset["domain"].to_s)
            add_host(host_ips, host) if host && host.end_with?(domain)
            ip = asset["ip"].to_s
            add_host_ip(host_ips, host || domain, ip) if host && valid_public_ip?(ip)
          end

          candidate_ips = host_ips.values.flatten.uniq.select { |ip| valid_public_ip?(ip) }.first(MAX_INTERNETDB_IPS)
          exposed_assets = []
          candidate_ips.each do |ip|
            asset, db_status, db_meta = internetdb_lookup(env, ip)
            metas["internetdb_#{ip}"] = db_meta if db_meta && !db_meta.empty?
            if db_status == "FOUND"
              exposed_assets << asset
              Array(asset["hostnames"]).each do |host|
                host = Services::Canonicalizer.domain(host.to_s)
                add_host(host_ips, host) if host && host.end_with?(domain)
              end
            elsif db_status == "GATED"
              source_status["shodan_internetdb"] = "GATED"
            end
          end
          source_status["shodan_internetdb"] ||= exposed_assets.empty? ? "NOT_FOUND" : "FOUND"

          all_hosts = host_ips.keys.sort.uniq
          all_hosts = all_hosts.first(MAX_HOSTS)
          all_ips = host_ips.values.flatten.uniq.sort
          if all_hosts.empty? && all_ips.empty? && urlscan_assets.empty? && exposed_assets.empty?
            if source_status.values.include?("GATED")
              emit.call(gated_result(
                target, kind: "manual", title: "Company external asset manual review",
                url: urlscan_search_url(domain), reason: "asset_sources_unavailable", dorks: dorks,
                evidence: { "company" => value, "domain" => domain, "source_status" => source_status },
                raw_meta: metas.values.first || {}, tags: tags
              ))
            else
              emit.call(build_result(
                target, status: "NOT_FOUND", kind: "attack_surface", title: "Company external assets",
                confidence: 0.0,
                evidence: { "company" => value, "domain" => domain, "source_status" => source_status, "note" => "Keyless public asset sources returned no hosts, URLs or IP observations." },
                raw_meta: metas.values.first || {}, dorks: dorks, tags: tags
              ))
            end
            return
          end

          ports = exposed_assets.flat_map { |asset| Array(asset["ports"]) }.uniq.sort
          cpes = exposed_assets.flat_map { |asset| Array(asset["cpes"]) }.uniq.sort.first(50)
          vulns = exposed_assets.flat_map { |asset| Array(asset["vulns"]) }.uniq.sort
          summary_evidence = {
            "company" => value, "domain" => domain,
            "subdomains" => all_hosts, "subdomains_count" => all_hosts.length,
            "ips" => all_ips, "ips_count" => all_ips.length,
            "exposed_ip_assets" => exposed_assets, "ports" => ports, "cpes" => cpes, "vulns" => vulns,
            "urlscan_results_count" => urlscan_assets.length,
            "urlscan_assets" => urlscan_assets.first(MAX_URLSCAN_RESULTS),
            "source_status" => source_status,
            "source" => "Keyless public sources: HackerTarget, crt.sh, urlscan.io, Shodan InternetDB",
            "note" => "Passive keyless reconnaissance only; no login, API key, port scan or exploit attempt. Confirm scope and authorisation before further testing."
          }.compact
          emit.call(build_result(
            target, status: "FOUND", kind: "attack_surface",
            title: "#{domain} · #{all_hosts.length} hosts · #{all_ips.length} IPs",
            url: urlscan_search_url(domain), profile_url: urlscan_search_url(domain),
            confidence: 0.8, slug: "attack_surface:#{domain}",
            evidence: summary_evidence, dorks: dorks,
            raw_meta: metas["urlscan"] || metas.values.first || {}, tags: tags
          ))

          exposed_assets.each do |asset|
            ip = asset["ip"].to_s
            next if ip.empty?

            title = [ip, asset["ports"].empty? ? nil : "ports #{asset['ports'].join(',')}"].compact.join(" · ")
            emit.call(build_result(
              target, status: "FOUND", kind: "host_exposure", title: title,
              url: "https://www.shodan.io/host/#{ip}", profile_url: "https://www.shodan.io/host/#{ip}",
              platform: "shodan_internetdb", confidence: 0.85, slug: "internetdb:#{ip}",
              evidence: asset.merge(
                "company" => value, "domain" => domain,
                "source" => "Shodan InternetDB keyless public endpoint"
              ),
              raw_meta: metas["internetdb_#{ip}"] || {}, tags: %w[company assets shodan host]
            ))
          end

          urlscan_assets.first(MAX_URLSCAN_RESULTS).each do |asset|
            uuid = asset["uuid"].to_s
            url = asset["url"].to_s
            next if uuid.empty? || url.empty?

            emit.call(build_result(
              target, status: "FOUND", kind: "web_asset",
              title: asset["title"].to_s.empty? ? url : asset["title"], url: url,
              profile_url: "https://urlscan.io/result/#{uuid}/", platform: "urlscan", confidence: 0.8,
              slug: "urlscan:#{uuid}",
              evidence: asset.merge(
                "company" => value, "domain" => domain,
                "source" => "urlscan.io public search API"
              ),
              raw_meta: metas["urlscan"] || {}, tags: %w[company assets urlscan web]
            ))
          end
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "attack_surface", title: "Company asset lookup blocked",
                                 evidence: { "scope_code" => e.code.to_s }, tags: %w[company assets]))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "attack_surface", title: "Company asset lookup failed",
                                 probe_performed: true, tags: %w[company assets]))
        end

        private

        # 解析公司域名：`--domain` 或域名型 `--org` 直接使用，否则通过 Wikidata 官方站点声明解析，不猜测域名。
        def resolve_domain(env, target)
          value = target[:value].to_s.strip
          if target[:type].to_s == "domain"
            domain = Services::Canonicalizer.domain(value)
            return [domain, {}, "FOUND", nil] if domain
          end
          if (direct = direct_domain(value))
            return [direct, {}, "FOUND", nil]
          end

          lookup = Support.wikidata_lookup(env, value, include_labels: false)
          meta = Array(lookup["metas"]).last || {}
          case lookup["status"]
          when "FOUND"
            website = lookup.dig("facts", "official_website").to_s
            domain = Services::Canonicalizer.domain(website)
            domain ? [domain, meta, "FOUND", nil] : [nil, meta, "UNKNOWN", "official_website_unknown"]
          when "GATED"
            [nil, meta, "GATED", lookup["reason"]]
          when "ERROR"
            [nil, meta, "ERROR", lookup["error"].respond_to?(:message) ? lookup["error"].message : lookup["error"].to_s]
          else
            [nil, meta, "UNKNOWN", "official_website_unknown"]
          end
        end

        def direct_domain(value)
          text = value.to_s.strip
          return Services::Canonicalizer.domain(text) if text.match?(%r{\Ahttps?://}i)
          return Services::Canonicalizer.domain(text) if text.match?(/\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,}(?::\d+)?(?:\/.*)?\z/i)

          nil
        end

        def valid_public_ip?(ip)
          Services::Canonicalizer.public_ip?(ip.to_s)
        rescue StandardError
          false
        end

        def add_host(host_ips, host)
          host_ips[host] ||= []
        end

        def add_host_ip(host_ips, host, ip)
          return if host.to_s.empty? || ip.to_s.empty?

          host_ips[host] ||= []
          host_ips[host] << ip.to_s unless host_ips[host].include?(ip.to_s)
        end

        def dns_resolver(env)
          return nil if env.config.network["offline"] == true

          env.dns || Services::DnsResolver.new(config: env.config)
        rescue StandardError
          nil
        end

        def urlscan_search_url(domain)
          "https://urlscan.io/search/#domain%3A#{URI.encode_www_form_component(domain)}"
        end

        def domain_dorks(domain)
          [
            Dorks.raw("urlscan", "urlscan.io domain search", urlscan_search_url(domain)),
            Dorks.raw("hackertarget_hostsearch", "HackerTarget Host Search", "#{HOSTSEARCH_URL}?q=#{URI.encode_www_form_component(domain)}"),
            Dorks.raw("crt_sh", "crt.sh", "#{CRTSH_URL}?q=%25.#{URI.encode_www_form_component(domain)}"),
            Dorks.web("google", %(site:#{domain}))
          ]
        end

        def generic_dorks(org)
          [
            Dorks.web("google", %("#{org}" official website)),
            Dorks.raw("urlscan", "urlscan.io search", "https://urlscan.io/search/#domain%3A#{URI.encode_www_form_component(org)}"),
            Dorks.raw("hackertarget_hostsearch", "HackerTarget Host Search", "#{HOSTSEARCH_URL}?q=#{URI.encode_www_form_component(org)}")
          ]
        end

        def hackertarget_pairs(env, domain)
          url = "#{HOSTSEARCH_URL}?q=#{URI.encode_www_form_component(domain)}"
          response = env.http.get(url, headers: { "Accept" => "text/plain" }, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          body = response.body.to_s.strip
          lowered = body.downcase
          if [401, 403, 429, 451].include?(status) || lowered.start_with?("error") || lowered.include?("api count exceeded") ||
             lowered.include?("rate limit")
            return [[], "GATED", meta]
          end
          return [[], status >= 500 ? "ERROR" : "NOT_FOUND", meta] unless status.between?(200, 299)
          return [[], "NOT_FOUND", meta] if body.empty? || lowered.include?("no results")

          pairs = body.each_line.filter_map do |line|
            host, ip = line.strip.split(",", 2).map { |part| part.to_s.strip }
            host = Services::Canonicalizer.domain(host.to_s)
            next unless host && (host == domain || host.end_with?(".#{domain}")) && valid_public_ip?(ip)

            [host, ip]
          end.uniq
          [pairs, pairs.empty? ? "NOT_FOUND" : "FOUND", meta]
        rescue ScopeError, HttpError
          [[], "GATED", {}]
        end

        def crtsh_hosts(env, domain)
          url = "#{CRTSH_URL}?q=%25.#{URI.encode_www_form_component(domain)}&output=json"
          response = env.http.get(url, headers: Support::JSON_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          return [[], "GATED", meta] if Services::GateDetector.reason(response)
          return [[], status >= 500 ? "ERROR" : "NOT_FOUND", meta] unless status.between?(200, 299)

          entries = JSON.parse(response.body)
          hosts = []
          Array(entries).each do |entry|
            next unless entry.is_a?(Hash)

            [entry["common_name"], *entry["name_value"].to_s.split("\n")].each do |raw|
              host = Services::Canonicalizer.domain(raw.to_s.sub(/\A\*\./, ""))
              next unless host && host.end_with?(".#{domain}") && host != domain

              hosts << host
            end
          end
          hosts = hosts.uniq.sort
          [hosts, hosts.empty? ? "NOT_FOUND" : "FOUND", meta]
        rescue JSON::ParserError
          [[], "GATED", meta]
        rescue ScopeError, HttpError
          [[], "GATED", {}]
        end

        def urlscan_search(env, domain)
          # urlscan 的 domain: 查询范围过宽，使用 page.domain: 只匹配页面域名及其子域。
          url = "#{URLSCAN_SEARCH_URL}?q=#{URI.encode_www_form_component("page.domain:#{domain}")}&size=10"
          response = env.http.get(url, headers: Support::JSON_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          return [[], "GATED", meta] if Services::GateDetector.reason(response)
          return [[], status >= 500 ? "ERROR" : "NOT_FOUND", meta] unless status.between?(200, 299)

          document = JSON.parse(response.body)
          assets = Array(document["results"]).filter_map do |item|
            next unless item.is_a?(Hash)

            page = item["page"].is_a?(Hash) ? item["page"] : {}
            task = item["task"].is_a?(Hash) ? item["task"] : {}
            url_value = task["url"].to_s.empty? ? page["url"].to_s : task["url"].to_s
            host = Services::Canonicalizer.host_of(url_value)
            candidates = [host, page["domain"], page["apexDomain"], task["domain"], task["apexDomain"]].map(&:to_s)
            next unless candidates.any? { |entry| entry == domain || entry.end_with?(".#{domain}") }

            {
              "uuid" => item["_id"].to_s, "url" => url_value, "title" => page["title"].to_s,
              "domain" => page["domain"].to_s.empty? ? host : page["domain"].to_s,
              "ip" => page["ip"].to_s, "asn" => page["asn"].to_s, "asnname" => page["asnname"].to_s,
              "server" => page["server"].to_s, "status" => page["status"].to_s, "country" => page["country"].to_s,
              "tls_issuer" => page["tlsIssuer"].to_s, "scanned_at" => task["time"].to_s
            }.reject { |_key, val| val.to_s.empty? }
          end
          assets = assets.first(MAX_URLSCAN_RESULTS)
          [assets, assets.empty? ? "NOT_FOUND" : "FOUND", meta]
        rescue JSON::ParserError
          [[], "GATED", meta]
        rescue ScopeError, HttpError
          [[], "GATED", {}]
        end

        def internetdb_lookup(env, ip)
          url = "#{INTERNETDB_URL}#{ip}"
          response = env.http.get(url, headers: Support::JSON_HEADERS, follow_redirects: true)
          meta = response.meta("probe_url" => url)
          status = response.status.to_i
          return [nil, "GATED", meta] if [401, 403, 429, 451].include?(status)
          return [nil, "NOT_FOUND", meta] if [404, 410].include?(status)
          return [nil, status >= 500 ? "ERROR" : "NOT_FOUND", meta] unless status.between?(200, 299)

          document = JSON.parse(response.body)
          asset = {
            "ip" => ip,
            "ports" => Array(document["ports"]).map(&:to_i).uniq.sort,
            "hostnames" => Array(document["hostnames"]).map(&:to_s).uniq.first(20),
            "cpes" => Array(document["cpes"]).map(&:to_s).uniq.first(30),
            "tags" => Array(document["tags"]).map(&:to_s).uniq,
            "vulns" => Array(document["vulns"]).map(&:to_s).uniq.first(30)
          }.reject { |_key, val| val.respond_to?(:empty?) && val.empty? }
          [asset, "FOUND", meta]
        rescue JSON::ParserError
          [nil, "GATED", meta]
        rescue ScopeError, HttpError
          [nil, "GATED", {}]
        end
      end
    end
  end
end
