# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module CnSocial
      # 中国平台处理器的公共基类。
      #
      # 每个平台只负责实现 run_check，并返回一条 Models::Result：
      # * FOUND：公开 API 或公开页面给出了明确的正向证据；
      # * NOT_FOUND：公开来源明确表示账号不存在（404 或平台特定的“用户不存在”文案）；
      # * GATED_MANUAL：登录墙、验证码、反爬挑战或仅支持人工搜索，附带可直接打开的链接；
      # * ERROR：网络异常、上游 5xx 或无法解析的响应。
      #
      # 平台永远不会自动登录、携带 Cookie、破解验证码或调用需要签名的私有接口。
      class Platform < Base
        BROWSER_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
                             "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
        BROWSER_ACCEPT_LANGUAGE = "zh-CN,zh;q=0.9,en;q=0.6"
        BROWSER_ACCEPT = "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8"

        attr_reader :key, :display, :strategy, :handle_note

        def initialize(key:, display:, description_en:, description_zh:, strategy:, handle_note:)
          @key = key.to_s
          @display = display.to_s
          @strategy = strategy.to_s
          @handle_note = handle_note.to_s
          super(
            name: "cn_#{@key}",
            category: "username",
            inputs: [:username],
            source: "cn_social",
            subcategory: "cn_social",
            platform: @key,
            description_en: description_en,
            description_zh: description_zh
          )
        end

        # 子类返回单条结果；公共异常转换在这里统一处理，保证平台模块不会把未捕获异常抛给工作线程。
        def collect(env, target, emit)
          emit.call(run_check(env, target))
        rescue HttpError => e
          emit.call(make_error(
            target, message: e.message, raw_meta: { "probe_performed" => true },
                         evidence: { "offline_cache_miss" => (e.is_a?(OfflineCacheMissError) ? true : nil) }.compact
          ))
        rescue ScopeError => e
          emit.call(make_error(target, message: e.message, evidence: { "scope_code" => e.code.to_s }))
        rescue JSON::ParserError => e
          emit.call(make_error(target, message: "invalid JSON from upstream: #{e.message}", raw_meta: { "probe_performed" => true }))
        end

        def platform_tags(extra = [])
          ["social", "cn_social", @key] + Array(extra)
        end

        protected

        def browser_headers(extra = {})
          {
            "User-Agent" => BROWSER_USER_AGENT,
            "Accept-Language" => BROWSER_ACCEPT_LANGUAGE,
            "Accept" => BROWSER_ACCEPT
          }.merge(extra)
        end

        def found_result(target, profile_url:, url: nil, confidence: 0.9, evidence: {}, raw_meta: {}, kind: "profile", extra_tags: [])
          build_result(
            target, status: "FOUND", kind: kind, title: @display, url: url, profile_url: profile_url,
            confidence: confidence, evidence: evidence, raw_meta: raw_meta, tags: platform_tags(extra_tags)
          )
        end

        def not_found_result(target, url: nil, evidence: {}, raw_meta: {})
          build_result(
            target, status: "NOT_FOUND", kind: "profile", title: @display, url: url, confidence: 0.0,
            evidence: evidence, raw_meta: raw_meta, tags: platform_tags
          )
        end

        def gated_manual(target, reason:, url: nil, profile_url: nil, dorks: [], evidence: {}, raw_meta: {},
                         confidence: 0.3)
          gated_result(
            target, kind: "manual", title: @display, url: url, profile_url: profile_url, confidence: confidence,
            reason: reason, evidence: evidence, dorks: dorks, tags: platform_tags, raw_meta: raw_meta
          )
        end

        def error_from_response(target, response, meta: nil, message: nil, evidence: {})
          status = response.status.to_i
          make_error(
            target, message: message || "upstream HTTP #{status}",
            evidence: { "http_status" => status }.merge(evidence),
            raw_meta: meta || response.meta
          )
        end

        def make_error(target, message:, evidence: {}, raw_meta: {})
          build_result(
            target, status: "ERROR", kind: "profile", title: @display, confidence: 0.0,
            evidence: { "error" => message }.merge(evidence), raw_meta: raw_meta, tags: platform_tags
          )
        end

        def server_error?(response)
          response.status.to_i >= 500
        end

        def strip_at(value)
          value.to_s.strip.sub(/\A@/, "")
        end

        def encode(value)
          URI.encode_www_form_component(value.to_s)
        end

        def encode_path(value)
          URI.encode_www_form_component(value.to_s).gsub("+", "%20")
        end

        def web_dorks(query, site:, extra: [])
          Dorks.site_dorks(query, site: site, engines: Dorks::CN_ENGINE_ORDER, extra: extra)
        end

        def html_title(body)
          match = body.to_s.match(%r{<title[^>]*>(.*?)</title>}im)
          return nil unless match

          match[1].gsub(/\s+/, " ").strip
        end

        def parse_html_text(text)
          text.to_s.gsub(/<[^>]+>/, "").gsub("&amp;", "&").gsub("&quot;", '"').gsub("&#39;", "'").gsub("&lt;", "<").gsub("&gt;", ">").strip
        end
      end
    end
  end
end
