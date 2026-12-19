# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module EmailMetadata
      # 公开邮箱格式发现收集器。
      #
      # 它不进行任何 SMTP 探测（RCPT TO 属于主动行为），而是：
      # * 从已提供的邮箱本地部分识别常见命名模式（first.last、first_last、flast 等）；
      # * 给出候选的企业邮箱格式列表；
      # * 生成可直接打开的公开搜索链接（Google、Bing、百度、搜狗与 GitHub 代码搜索），
      #   让调查员人工核对公开页面上出现的 @domain 地址。
      # 因此结果固定为 GATED_MANUAL，probe_performed=false。
      class EmailFormat < Base
        PATTERNS = [
          ["first.last", /\A[a-z]+\.[a-z]+\z/i],
          ["first_last", /\A[a-z]+_[a-z]+\z/i],
          ["first-last", /\A[a-z]+-[a-z]+\z/i],
          ["firstlast", /\A[a-z]{6,}\z/i],
          ["f.last", /\A[a-z]\.[a-z]+\z/i],
          ["flast", /\A[a-z][a-z]{4,}\z/i],
          ["firstl", /\A[a-z]{5,}[a-z]\z/i]
        ].freeze
        CANDIDATE_PATTERNS = %w[first.last first_last firstlast f.last flast firstl first].freeze

        def initialize
          super(
            name: "email_format", category: "email_metadata", inputs: %i[email domain], source: "dork",
            platform: "email_format",
            description_en: "Public email-format discovery dorks (no SMTP probing) with observed pattern from a supplied email",
            description_zh: "通过公开搜索 dork 辅助发现企业邮箱格式（不做 SMTP 探测），并识别已知邮箱的命名模式"
          )
        end

        def collect(env, target, emit)
          raw = target[:value].to_s
          email = target[:type].to_s == "email" ? raw : nil
          domain = email ? email.split("@", 2).last : raw
          local = email ? email.split("@", 2).first : nil
          pattern = local ? detect_pattern(local) : "unknown"
          google_query = %("@"#{domain}" email)
          manual_url = Dorks.web("google", google_query)["url"]
          dorks = [
            Dorks.web("google", google_query),
            Dorks.web("bing", google_query),
            Dorks.web("baidu", %("@#{domain}")),
            Dorks.web("sogou", %("@#{domain}")),
            Dorks.web("github", %("@#{domain}")),
            Dorks.raw("hunter", "Hunter.io domain search", "https://hunter.io/search/#{URI.encode_www_form_component(domain)}")
          ]

          relevant = dorks.first(5)
          emit.call(gated_result(
            target, kind: "email_format", title: "Email format discovery", url: manual_url, reason: "public_email_format_discovery",
            dorks: dorks, confidence: 0.35,
            evidence: {
              "domain" => domain, "observed_email" => email, "observed_local_pattern" => local && pattern,
              "candidate_patterns" => CANDIDATE_PATTERNS,
              "note" => "HongLing never performs SMTP RCPT probing; verify candidate formats through the public search links and the organisation's public pages.",
              "primary_queries" => relevant.map { |dork| "#{dork['label']}: #{dork['url']}" }
            }.compact, raw_meta: { "probe_performed" => false, "gate_reason" => "public_email_format_discovery" },
            tags: %w[email email_format dork]
          ))
        end

        private

        def detect_pattern(local)
          name = local.to_s.downcase
          PATTERNS.each { |label, regex| return label if name.match?(regex) }
          "custom"
        end
      end
    end
  end
end
