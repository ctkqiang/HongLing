# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 由 data/platforms.yaml（或用户覆盖文件）驱动的通用平台处理器。
      #
      # 当用户新增一个 group 为 cn_social 或 custom、且没有专用 handler 的平台时，
      # 注册表会用本类实例化它；所有 URL、探测策略、门禁/不存在标记与 dork 模板都来自 YAML。
      #
      # 支持的 probe_strategy（也可直接写在 strategy 字段，识别不了时自动推断）：
      # * link_only：不发起任何请求，直接生成带 url/search_url 与 dorks 的 GATED_MANUAL；
      # * web_probe：GET urls.probe 或 urls.profile，根据 HTTP 状态、markers 与页面特征判定结果；
      # * api_json：GET urls.api（或 probe/profile）并解析 JSON，通过 api.not_found_codes、
      #   api.gated_codes、api.success_codes 与 api.require_field 判定结果。
      class GenericPlatform < Platform
        def initialize(key:, definition:)
          super(key: key, definition: definition)
        end

        def run_check(env, target)
          handle = strip_at(target[:value])
          base_vars = vars_for(handle)
          profile_url = optional_url("profile", base_vars)
          search_url = optional_url("search", base_vars)
          vars = base_vars.merge(
            "profile_url" => profile_url.to_s,
            "search_url" => search_url.to_s,
            "dork_target" => dork_target_for(profile_url, handle)
          )
          dorks = render_dorks(vars)

          case probe_strategy(profile_url)
          when "link_only"
            link_only_result(target, profile_url, search_url, dorks, vars)
          when "api_json"
            api_json_result(env, target, handle, profile_url, search_url, vars, dorks)
          else
            web_probe_result(env, target, handle, profile_url, search_url, vars, dorks)
          end
        end

        private

        def probe_strategy(profile_url)
          declared = (setting("probe_strategy") || setting("strategy")).to_s.strip
          return declared if %w[link_only web_probe api_json].include?(declared)
          return "api_json" if optional_url("api", {}) && !optional_url("api", {}).empty?

          profile_url ? "web_probe" : "link_only"
        end

        # 读取可选的 urls.<name> 模板：缺失时返回 nil，而不是像 url() 那样抛错。
        def optional_url(name, vars)
          template = setting("urls", name)
          return nil if template.nil? || template.to_s.empty?

          render_template(template, vars)
        end

        def dork_target_for(profile_url, handle)
          host = profile_url ? Services::Canonicalizer.host_of(profile_url) : nil
          host.nil? || host.empty? ? handle : host
        end

        def link_only_result(target, profile_url, search_url, dorks, vars)
          reason = setting("gate_reason") || "#{@key}_link_only"
          note = setting("notes_en") || "Platform is declared strategy=link_only in platforms.yaml; verify manually."
          gated_manual(
            target, reason: reason, url: search_url || profile_url, profile_url: profile_url || search_url,
            dorks: dorks, evidence: {
              "note" => note,
              "profile_url" => profile_url,
              "search_url" => search_url,
              "requested_username" => vars["handle"]
            }.compact,
            raw_meta: { "probe_performed" => false, "gate_reason" => reason }
          )
        end

        def web_probe_result(env, target, handle, profile_url, search_url, vars, dorks)
          probe_url = optional_url("probe", vars) || profile_url
          raise ManifestError, "platform '#{@key}' needs urls.probe or urls.profile for web_probe" if probe_url.to_s.empty?

          response = env.http.get(probe_url, headers: browser_headers(extra_headers), follow_redirects: true)
          meta = response.meta(
            "probe_url" => probe_url, "profile_url" => profile_url || probe_url,
            "search_url" => search_url, "requested_username" => handle
          )
          status = response.status.to_i
          body = response.body.to_s
          final_url = response.final_url.to_s
          manual_url = search_url || profile_url || probe_url

          if status == 404 || not_found_statuses.include?(status) || markers("not_found").any? { |marker| body.include?(marker) }
            return not_found_result(
              target, url: probe_url,
              evidence: { "http_status" => status, "final_url" => final_url, "requested_username" => handle },
              raw_meta: meta
            )
          end

          gate = Services::GateDetector.reason(
            response, extra_markers: markers("gate") + markers("login"), treat_forbidden: gate_forbidden?
          )
          if gate || gate_statuses.include?(status)
            return gated_manual(
              target, reason: "#{@key}_gated", url: manual_url, profile_url: profile_url || probe_url, dorks: dorks,
              evidence: {
                "http_status" => status, "final_url" => final_url, "upstream_reason" => gate,
                "note" => setting("notes_en") || "Platform gate markers or HTTP status require manual verification."
              }.compact, raw_meta: meta
            )
          end

          return error_from_response(target, response, meta: meta) if server_error?(response)

          profile_markers = markers("profile")
          if status.between?(200, 299) &&
             (profile_markers.empty? || profile_markers.any? { |marker| body.include?(marker) })
            return found_result(
              target, profile_url: profile_url || probe_url, url: probe_url, confidence: 0.8,
              evidence: {
                "http_status" => status, "final_url" => final_url, "page_title" => html_title(body),
                "requested_username" => handle
              }.compact, raw_meta: meta
            )
          end

          gated_manual(
            target, reason: "#{@key}_requires_manual_verification", url: manual_url,
            profile_url: profile_url || probe_url, dorks: dorks,
            evidence: {
              "http_status" => status, "final_url" => final_url,
              "note" => "anonymous response did not contain a definitive profile signal"
            }, raw_meta: meta
          )
        end

        def api_json_result(env, target, handle, profile_url, search_url, vars, dorks)
          api_url = optional_url("api", vars) || optional_url("probe", vars) || profile_url
          raise ManifestError, "platform '#{@key}' needs urls.api for api_json" if api_url.to_s.empty?

          response = env.http.get(
            api_url, headers: browser_headers("Accept" => "application/json", "Referer" => profile_url.to_s),
                     follow_redirects: true
          )
          meta = response.meta(
            "probe_url" => api_url, "profile_url" => profile_url, "search_url" => search_url,
            "requested_username" => handle
          )
          status = response.status.to_i
          body = response.body.to_s
          manual_url = profile_url || search_url || api_url

          if status == 404 || not_found_statuses.include?(status)
            return not_found_result(
              target, url: api_url,
              evidence: { "http_status" => status, "requested_username" => handle }, raw_meta: meta
            )
          end
          return error_from_response(target, response, meta: meta) if server_error?(response)

          if gate_statuses.include?(status)
            return gated_manual(
              target, reason: "#{@key}_api_gated", url: manual_url, profile_url: profile_url || manual_url,
              dorks: dorks, evidence: { "http_status" => status, "requested_username" => handle }, raw_meta: meta
            )
          end
          unless status.between?(200, 299)
            return error_from_response(target, response, meta: meta, message: "unexpected HTTP #{status} from #{@key} API")
          end

          document = JSON.parse(body)
          code = document.is_a?(Hash) ? (document["code"] || document["status"]) : nil
          code_i = code.is_a?(Numeric) || code.to_s.match?(/\A-?\d+\z/) ? code.to_i : nil
          if code_i && api_not_found_codes.include?(code_i)
            return not_found_result(
              target, url: api_url,
              evidence: { "http_status" => status, "api_code" => code_i, "requested_username" => handle },
              raw_meta: meta
            )
          end
          if code_i && api_gated_codes.include?(code_i)
            return gated_manual(
              target, reason: "#{@key}_api_gated", url: manual_url, profile_url: profile_url || manual_url,
              dorks: dorks, evidence: { "http_status" => status, "api_code" => code_i }, raw_meta: meta
            )
          end

          success_codes = Array(setting("api", "success_codes", default: [])).map(&:to_i)
          if code_i && !success_codes.empty? && !success_codes.include?(code_i)
            return gated_manual(
              target, reason: "#{@key}_api_refused", url: manual_url, profile_url: profile_url || manual_url,
              dorks: dorks, evidence: { "http_status" => status, "api_code" => code_i }, raw_meta: meta
            )
          end

          require_field = setting("api", "require_field").to_s
          if !require_field.empty? && extract_field(document, require_field).nil?
            return not_found_result(
              target, url: api_url,
              evidence: { "http_status" => status, "missing_field" => require_field, "requested_username" => handle },
              raw_meta: meta
            )
          end

          evidence = { "http_status" => status, "requested_username" => handle }
          evidence["api_code"] = code_i unless code_i.nil?
          evidence_fields.each do |field|
            value = extract_field(document, field)
            evidence[field] = value unless value.nil? || (value.respond_to?(:empty?) && value.empty?)
          end
          found_result(
            target, profile_url: profile_url || api_url, url: api_url, confidence: 0.9,
            evidence: evidence, raw_meta: meta
          )
        end

        def extra_headers
          (setting("headers", default: {}) || {}).transform_keys(&:to_s).transform_values(&:to_s)
        end

        def not_found_statuses
          Array(setting("http", "not_found_statuses", default: [404])).map(&:to_i)
        end

        def gate_statuses
          Array(setting("http", "gate_statuses", default: [401, 403, 429, 451])).map(&:to_i)
        end

        def gate_forbidden?
          value = setting("http", "treat_forbidden", default: true)
          value != false
        end

        def api_not_found_codes
          Array(setting("api", "not_found_codes", default: [])).map(&:to_i)
        end

        def api_gated_codes
          Array(setting("api", "gated_codes", default: [])).map(&:to_i)
        end

        def evidence_fields
          configured = setting("api", "evidence_fields")
          fields = configured.is_a?(Array) ? configured.map(&:to_s) : %w[id username login name nickname display_name bio html_url]
          fields.reject(&:empty?)
        end

        # 从 JSON 中按点分路径或单层字段取值，同时兼容 {"data":{"login":"x"}} 结构。
        def extract_field(document, path)
          return nil unless document.is_a?(Hash)

          parts = path.to_s.split(".")
          value = parts.reduce(document) do |current, part|
            break nil unless current.is_a?(Hash)

            current[part]
          end
          return value unless value.nil?

          if parts.length == 1 && document["data"].is_a?(Hash)
            return document["data"][parts.first]
          end

          nil
        end
      end
    end
  end
end
