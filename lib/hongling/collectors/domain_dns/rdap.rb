# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module DomainDns
      # RDAP（Registration Data Access Protocol）域名注册信息收集器。
      # 请求 rdap.org 的公开引导端点并跟随重定向到对应注册局的 RDAP 服务，不直接访问目标站点。
      class Rdap < Base
        def initialize
          super(
            name: "rdap", category: "domain_dns", inputs: [:domain], source: "rdap", platform: "rdap",
            description_en: "Public RDAP domain registration data (registrar, events, statuses, nameservers)",
            description_zh: "通过公开 RDAP 获取域名注册商、注册/到期事件、状态与名称服务器"
          )
        end

        def collect(env, target, emit)
          domain = target[:value]
          lookup_url = "https://rdap.org/domain/#{URI.encode_www_form_component(domain)}"
          response = env.http.get(lookup_url, headers: { "Accept" => "application/rdap+json, application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => lookup_url)
          status = response.status.to_i

          case status
          when 200..299
            record = parse_record(response.body, domain)
            emit.call(build_result(
              target, status: "FOUND", kind: "domain_whois", title: "RDAP record", url: response.final_url.to_s,
              confidence: 0.95, slug: "rdap", evidence: record, raw_meta: meta, tags: %w[rdap whois domain]
            ))
          when 404, 410
            emit.call(build_result(
              target, status: "NOT_FOUND", kind: "domain_whois", title: "RDAP record", confidence: 0.0,
              evidence: { "http_status" => status, "note" => "no RDAP object for this domain" }, raw_meta: meta, tags: %w[rdap domain]
            ))
          when 401, 403, 429, 451
            emit.call(gated_result(
              target, kind: "domain_whois", title: "RDAP manual lookup", url: lookup_url, reason: "http_#{status}",
              dorks: manual_links(domain), evidence: { "http_status" => status }, raw_meta: meta, tags: %w[rdap domain]
            ))
          else
            emit.call(build_result(
              target, status: "ERROR", kind: "domain_whois", title: "RDAP record", confidence: 0.0,
              evidence: { "http_status" => status }, raw_meta: meta, tags: %w[rdap domain]
            ))
          end
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "domain_whois", title: "RDAP parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "domain_whois", title: "RDAP blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "domain_whois", title: "RDAP request failed", probe_performed: true))
        end

        private

        def manual_links(domain)
          [
            Dorks.raw("rdap", "RDAP.org", "https://rdap.org/domain/#{domain}"),
            Dorks.raw("icann", "ICANN Lookup", "https://lookup.icann.org/en/lookup?q=#{URI.encode_www_form_component(domain)}")
          ]
        end

        # RDAP 实体结构允许嵌套，这里递归收集名称、角色、邮箱与电话，并单独识别注册商。
        def parse_record(body, domain)
          document = JSON.parse(body)
          events = {}
          Array(document["events"]).each do |event|
            action = event["eventAction"].to_s
            events[action] = event["eventDate"].to_s unless action.empty?
          end
          entities = entity_summaries(document["entities"])
          registrar = entities.find { |entity| Array(entity["roles"]).any? { |role| role.to_s.downcase.include?("registrar") } }
          nameservers = Array(document["nameservers"]).filter_map { |ns| ns["ldhName"]&.to_s&.downcase }.uniq
          {
            "domain" => document["ldhName"].to_s.empty? ? domain : document["ldhName"].to_s.downcase,
            "handle" => document["handle"],
            "statuses" => Array(document["status"]).map(&:to_s),
            "registrar" => registrar ? (registrar["name"] || registrar["handle"]) : nil,
            "registrar_handle" => registrar && registrar["handle"],
            "events" => events,
            "nameservers" => nameservers,
            "entities" => entities,
            "secure_dns" => document["secureDNS"] ? { "delegation_signed" => document["secureDNS"]["delegationSigned"] == true } : nil
          }.compact
        end

        def entity_summaries(entities, depth = 0)
          return [] if depth > 4

          Array(entities).flat_map do |entity|
            vcard = extract_vcard(entity["vcardArray"])
            summary = {
              "handle" => entity["handle"],
              "roles" => Array(entity["roles"]).map(&:to_s),
              "name" => vcard[:fn],
              "org" => vcard[:org],
              "emails" => vcard[:emails]
            }.compact
            summary = summary.reject { |_key, value| value.nil? || (value.respond_to?(:empty?) && value.empty?) }
            nested = entity_summaries(entity["entities"], depth + 1)
            [summary] + nested
          end
        end

        def extract_vcard(vcard_array)
          result = { emails: [] }
          return result unless vcard_array.is_a?(Array) && vcard_array[1].is_a?(Array)

          vcard_array[1].each do |entry|
            next unless entry.is_a?(Array) && entry.length >= 4

            name = entry[0].to_s
            value = entry[3]
            case name
            when "fn" then result[:fn] = value.to_s
            when "org" then result[:org] = value.to_s
            when "email" then result[:emails] << value.to_s
            end
          end
          result
        end
      end
    end
  end
end
