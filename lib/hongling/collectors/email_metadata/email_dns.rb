# frozen_string_literal: true

require "digest"

module HongLing
  module Collectors
    module EmailMetadata
      # 邮箱安全与投递元数据收集器：MX、SPF、DMARC 以及其他 TXT 记录。
      #
      # 与 domain_dns 阶段的 DnsRecords 分工：本收集器只处理与邮件相关的记录，
      # 因此启用 email_metadata 分类时即使没有提供邮箱种子（只提供企业域名）也能给出邮件基础设施画像。
      # 每条记录都标明 record_type，供图谱构建器生成“域名 -> 邮件提供商 / SPF include”的关联边。
      class EmailDns < Base
        def initialize
          super(
            name: "email_dns", category: "email_metadata", inputs: [:domain], source: "dns_email", platform: "email_dns",
            description_en: "MX, SPF, DMARC, and TXT records with mail-provider classification",
            description_zh: "查询 MX、SPF、DMARC 与其他 TXT 记录，并识别邮件服务提供商"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          dns = env.dns || Services::DnsResolver.new(config: env.config)

          collect_mx(dns, target, domain, emit)
          collect_txt_and_spf(dns, target, domain, emit)
          collect_dmarc(dns, target, domain, emit)
        end

        private

        def collect_mx(dns, target, domain, emit)
          records = dns.mx(domain)
          if records.empty?
            emit.call(dns_result(target, "NOT_FOUND", "MX records", "mx", { "record_type" => "MX", "host" => domain, "note" => "no MX records" }, domain, "MX"))
            return
          end
          records.sort_by { |record| [record[:preference], record[:host]] }.each do |record|
            emit.call(dns_result(
              target, "FOUND", "MX #{record[:preference]} #{record[:host]}", "mx:#{record[:preference]}:#{record[:host]}",
              { "record_type" => "MX", "host" => domain, "mx_host" => record[:host], "preference" => record[:preference],
                "provider" => guess_mail_provider(record[:host]) }, domain, "MX", confidence: 0.95
            ))
          end
        rescue DnsError => e
          emit.call(dns_error(target, "MX", e, domain))
        end

        def collect_txt_and_spf(dns, target, domain, emit)
          records = dns.txt(domain).map(&:to_s).reject(&:empty?)
          spf = records.select { |text| text.downcase.start_with?("v=spf1") }
          if spf.empty?
            emit.call(dns_result(target, "NOT_FOUND", "SPF policy", "spf", { "record_type" => "SPF", "host" => domain, "note" => "no SPF record" }, domain, "TXT"))
          else
            spf.each_with_index do |text, index|
              emit.call(dns_result(
                target, "FOUND", "SPF policy", index.zero? ? "spf" : "spf:#{index}",
                { "record_type" => "SPF", "host" => domain, "record" => text, "mechanisms" => text.split(/\s+/).drop(1),
                  "all_policy" => spf_all_policy(text), "includes" => spf_includes(text), "provider" => guess_spf_provider(text) },
                domain, "TXT", confidence: 0.95
              ))
            end
          end

          records.reject { |text| text.downcase.start_with?("v=spf1") }.each do |text|
            emit.call(dns_result(
              target, "FOUND", "TXT record", "txt:#{Digest::SHA256.hexdigest(text)[0, 12]}",
              { "record_type" => "TXT", "host" => domain, "text" => text[0, 500] }, domain, "TXT", confidence: 0.9
            ))
          end
        rescue DnsError => e
          emit.call(dns_error(target, "TXT", e, domain))
        end

        def collect_dmarc(dns, target, domain, emit)
          name = "_dmarc.#{domain}"
          records = dns.txt(name).map(&:to_s).reject(&:empty?)
          policy = records.find { |text| text.downcase.start_with?("v=dmarc1") }
          if policy.nil?
            emit.call(dns_result(target, "NOT_FOUND", "DMARC policy", "dmarc", { "record_type" => "DMARC", "host" => name, "note" => "no DMARC record" }, name, "TXT"))
            return
          end
          tags = policy.split(";").filter_map do |part|
            key, value = part.strip.split("=", 2)
            next if key.nil? || value.nil?

            [key.strip.downcase, value.strip]
          end.to_h
          emit.call(dns_result(
            target, "FOUND", "DMARC policy p=#{tags['p'] || 'none'}", "dmarc",
            { "record_type" => "DMARC", "host" => name, "record" => policy, "policy" => tags["p"],
              "subdomain_policy" => tags["sp"], "pct" => tags["pct"], "rua" => tags["rua"], "ruf" => tags["ruf"],
              "adkim" => tags["adkim"], "aspf" => tags["aspf"] }, name, "TXT", confidence: 0.95
          ))
        rescue DnsError => e
          emit.call(dns_error(target, "DMARC", e, name))
        end

        def dns_result(target, status, title, slug, evidence, query_name, query_type, confidence: 0.0)
          build_result(
            target, status: status, kind: "dns_record", title: title, confidence: confidence, slug: slug,
            evidence: evidence, raw_meta: { "probe_performed" => true, "dns_query" => "#{query_name} IN #{query_type}" },
            tags: %w[dns email_metadata]
          )
        end

        def dns_error(target, type, error, query_name)
          build_result(
            target, status: "ERROR", kind: "dns_record", title: "Email DNS #{type} error", confidence: 0.0, slug: "error:#{type.downcase}",
            evidence: { "record_type" => type, "error" => error.message, "error_class" => error.class.name },
            raw_meta: { "probe_performed" => true, "dns_query" => query_name }, tags: %w[dns email_metadata error]
          )
        end

        def spf_all_policy(text)
          token = text.split(/\s+/).find { |part| part.match?(/\A[+\-~?]?all\z/i) }
          token
        end

        def spf_includes(text)
          text.scan(/(?:\A|\s)[+\-~?]?include:([^\s]+)/i).flatten.map(&:downcase).uniq
        end

        def guess_mail_provider(host)
          name = host.to_s.downcase
          case name
          when /google\.com|googlemail\.com|aspmx\.l\.google/ then "Google Workspace"
          when /outlook\.com|protection\.outlook|microsoft/ then "Microsoft 365"
          when /qq\.com|tencent\.com/ then "Tencent Exmail"
          when /163\.com|126\.com|netease|ym\.163/ then "NetEase Enterprise Mail"
          when /aliyun\.com|mxhichina\.com|mxnld\.com/ then "Alibaba Mail"
          when /feishu\.cn|larksuite\.com/ then "Feishu Mail"
          when /zoho/ then "Zoho Mail"
          when /proton/ then "Proton Mail"
          when /cloudflare/ then "Cloudflare Email Routing"
          when /yandex/ then "Yandex Mail"
          when /fastmail/ then "Fastmail"
          when /icloud|apple/ then "iCloud Mail"
          else name
          end
        end

        def guess_spf_provider(text)
          value = text.to_s.downcase
          return "Google Workspace" if value.include?("_spf.google.com")
          return "Microsoft 365" if value.include?("spf.protection.outlook.com")
          return "Cloudflare" if value.include?("cloudflare")
          return "Tencent Exmail" if value.include?("spf.qq.com") || value.include?("tencent")
          return "Alibaba Mail" if value.include?("spf.aliyun.com") || value.include?("mxhichina")
          return "Mailgun" if value.include?("mailgun")
          return "SendGrid" if value.include?("sendgrid")
          return "Amazon SES" if value.include?("amazonses")
          return "Zoho" if value.include?("zoho")

          nil
        end
      end
    end
  end
end
