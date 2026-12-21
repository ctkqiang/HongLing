# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module Malaysia
      # 马来西亚移民局 SSPI 公开查询页面（无登录、无验证码绕过）。
      # 页面返回 lblStatuscode 时记录状态；遇到风控、验证码或无法解析页面时降级为 GATED_MANUAL。
      class Sspi < Base
        URL = "https://sspi.imi.gov.my/sspi/index.php?page=sspi/bm"
        GATE_MARKERS = [
          "captcha", "reCAPTCHA", "hCaptcha", "cloudflare", "Just a moment", "Access Denied",
          "security check", "Too Many Requests", "blocked"
        ].freeze

        def initialize
          super(
            name: "my_sspi", category: "malaysia", inputs: [:ic],
            source: "sspi", subcategory: "malaysia", platform: "sspi",
            description_en: "Malaysian Immigration SSPI public status check for a MyKad IC number",
            description_zh: "马来西亚移民局 SSPI 公开页面 MyKad 身份证状态查询"
          )
        end

        def collect(env, target, emit)
          ic = Services::Malaysia.normalize_ic(target[:value])
          if ic.nil?
            emit.call(error_result(target, RuntimeError.new("invalid Malaysian IC number"), kind: "sspi_status",
                                   title: "SSPI invalid IC", tags: %w[malaysia sspi immigration]))
            return
          end

          body = URI.encode_www_form("txtIcNo" => ic, "btnSemak" => "Semak")
          headers = {
            "Content-Type" => "application/x-www-form-urlencoded",
            "Origin" => "https://sspi.imi.gov.my",
            "Referer" => URL
          }
          response = env.http.request("POST", URL, headers: headers, body: body, follow_redirects: true)
          meta = response.meta("probe_url" => URL)
          status_code = response.status.to_i
          gate = Services::GateDetector.reason(response, extra_markers: GATE_MARKERS)
          if gate || !status_code.between?(200, 299)
            emit.call(gated_result(
              target, kind: "manual", title: "SSPI manual verification", url: URL, reason: gate || "sspi_http_#{status_code}",
              evidence: { "http_status" => status_code, "ic" => ic, "note" => "SSPI public page requires manual verification or changed its form." },
              raw_meta: meta, dorks: [Dorks.raw("sspi", "Malaysian Immigration SSPI", URL)],
              tags: %w[malaysia sspi immigration]
            ))
            return
          end

          text = extract_status(response.body)
          if text.nil? || text.empty?
            emit.call(gated_result(
              target, kind: "manual", title: "SSPI manual verification", url: URL, reason: "sspi_status_not_found",
              evidence: { "http_status" => status_code, "ic" => ic, "note" => "Could not parse lblStatuscode from the public page." },
              raw_meta: meta, dorks: [Dorks.raw("sspi", "Malaysian Immigration SSPI", URL)],
              tags: %w[malaysia sspi immigration]
            ))
            return
          end

          eligible = text.downcase.include?("tiada halangan")
          emit.call(build_result(
            target, status: "FOUND", kind: "sspi_status", title: "SSPI: #{text}", url: URL,
            confidence: 0.85,
            evidence: { "ic" => ic, "status" => text, "tiada_halangan" => eligible, "source" => "SSPI public page" },
            raw_meta: meta, tags: %w[malaysia sspi immigration]
          ))
        rescue HttpError, ScopeError => e
          emit.call(error_result(target, e, kind: "sspi_status", title: "SSPI request failed",
                                 probe_performed: true, tags: %w[malaysia sspi immigration]))
        end

        private

        def extract_status(body)
          html = body.to_s
          match = html.match(/<span[^>]*id=["']lblStatuscode["'][^>]*>(.*?)<\/span>/im)
          return Services::Malaysia.strip_html(match[1]) if match

          match = html.match(/lblStatuscode[^>]*>(.*?)</im)
          match ? Services::Malaysia.strip_html(match[1]) : nil
        end
      end
    end
  end
end
