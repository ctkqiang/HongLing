# frozen_string_literal: true

module HongLing
  module Services
    # 识别“登录墙 / 反爬验证 / WAF 挑战”页面。命中这些特征时，未登录的被动请求无法得出
    # FOUND 或 NOT_FOUND 的可靠结论，必须降级为 GATED_MANUAL 并交给人工核验，
    # 从而避免把平台拦截误报成“账号不存在”。
    module GateDetector
      WAF_MARKERS = [
        "Sina Visitor System",
        "passport.weibo.com/visitor",
        "visitor.passport.weibo",
        "百度安全验证",
        "Just a moment...",
        "Attention Required! | Cloudflare",
        "cf-browser-verification",
        "challenge-platform",
        "challenge-error-text",
        "AwsWafIntegration.forceRefreshToken",
        "perimeterxIdentifiers",
        "enable JavaScript and cookies to continue",
        "Access to this page has been denied",
        "Please verify you are a human",
        "Verify you are human",
        "captcha-delivery.com",
        "geo.captcha-delivery.com"
      ].freeze

      GATE_PATH_PATTERN = %r{/(?:unhuman|signin|login|challenge|verify|captcha)(?:[/?#]|\z)}i

      # 需要人工核验而不是“账号不存在”的 HTTP 状态：
      # 401/403/406/407/409/418/421/423/425/428/429/451 往往表示登录墙、反爬、限流或 HEAD 被拒。
      # Sherlock 把未列出的非 2xx 一律当成不存在；HongLing 只把 404/410 当作明确否定，
      # 其他 4xx 保守降级为 GATED_MANUAL，避免把风控误报成 404。
      GATE_STATUSES = [401, 403, 406, 407, 409, 418, 421, 423, 425, 428, 429, 451].freeze
      NOT_FOUND_STATUSES = [404, 410].freeze

      module_function

      def gate_status?(status)
        GATE_STATUSES.include?(status.to_i)
      end

      # 返回拦截原因字符串；没有命中任何门禁特征时返回 nil。
      # treat_forbidden 为 true 时，401/403/407/429/451 等门禁状态一律视为需要人工核验。
      def reason(response, extra_markers: [], treat_forbidden: true)
        status = response.status.to_i
        body = response.body.to_s
        final_url = response.final_url.to_s

        return "rate_limited" if status == 429
        return "forbidden_or_bot_challenge" if status == 403 && treat_forbidden
        return "http_#{status}" if gate_status?(status) && !(status == 403 && !treat_forbidden)

        markers = WAF_MARKERS + Array(extra_markers).map(&:to_s).reject(&:empty?)
        return "waf_or_login_challenge" if markers.any? { |marker| body.include?(marker) }
        return "redirected_to_gate" if final_url.match?(GATE_PATH_PATTERN)

        nil
      end

      # 判断正文是否命中平台自定义的登录/验证标记，供中国平台处理器在 200 响应上做细粒度判断。
      def body_contains_any?(body, markers)
        text = body.to_s
        Array(markers).any? { |marker| !marker.to_s.empty? && text.include?(marker.to_s) }
      end
    end
  end
end
