# frozen_string_literal: true

require "json"

module HongLing
  module Collectors
    module Social
      # 全球社交站点检查器的任务编排层：根据 NSFW、站点过滤与排除平台决定要检查哪些站点，
      # 并把每个站点包装成一个独立的 Job 交给流水线的线程池并发执行。
      class Checker
        attr_reader :manifest, :include_nsfw, :sites_filter, :exclude_sites, :limit

        def initialize(manifest:, include_nsfw: false, sites_filter: [], exclude_sites: [], limit: nil)
          @manifest = manifest
          @include_nsfw = include_nsfw
          @sites_filter = Array(sites_filter).map { |item| item.to_s.strip.downcase }.reject(&:empty?)
          @exclude_sites = Array(exclude_sites).map { |item| item.to_s.strip.downcase }
          @limit = limit&.to_i
        end

        # 过滤顺序：NSFW 开关、排除平台、名称/URL 包含过滤、可选数量上限。
        def selected_sites
          sites = @manifest.sites.values.reject { |site| site.is_nsfw && !@include_nsfw }
          sites = sites.reject { |site| @exclude_sites.include?(site.name.downcase) }
          unless @sites_filter.empty?
            sites = sites.select do |site|
              haystack = "#{site.name} #{site.url} #{site.url_main}".downcase
              @sites_filter.any? { |needle| haystack.include?(needle) }
            end
          end
          sites = sites.first(@limit) if @limit && @limit.positive?
          sites
        end

        def jobs_for(username)
          selected_sites.map do |site|
            Job.new(
              collector: SiteCollector.new(site),
              target_type: "username",
              target_value: username,
              phase: :collect,
              label: site.name
            )
          end
        end
      end

      # 单个站点的并发检查单元，完整实现 Sherlock 的三种判定方式：
      # status_code（支持 errorCode）、message（支持 errorMsg 列表）与 response_url（禁止跟随重定向）。
      #
      # 额外增强：
      # * 可选的 {?} 分隔符展开：用户名里的 {?} 会替换成 _、-、. 三个候选；模板里的 {?} 同理；
      # * HEAD 遇到 405/501 时自动回退 GET；
      # * 命中登录墙、验证码或 WAF 页面时输出 GATED_MANUAL，而不是误判为 NOT_FOUND；
      # * 每个结果都附带可人工打开的站点搜索 dork 与完整的 HTTP raw_meta。
      class SiteCollector < Base
        BROWSER_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
                             "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
        BROWSER_HEADERS = {
          "User-Agent" => BROWSER_USER_AGENT,
          "Accept-Language" => "en-US,en;q=0.9,zh-CN;q=0.8"
        }.freeze
        DELIMITERS = %w[_ - .].freeze
        # 部分站点拒绝 HEAD 请求而不是返回 405/501（例如返回 403、418 "I'm a teapot" 或 406）；
        # 这些状态用 GET 重试一次，避免把纯 HEAD 限制误判成账号不存在或被拦截。
        HEAD_FALLBACK_STATUSES = [400, 403, 405, 406, 418, 501].freeze

        attr_reader :site

        def initialize(site)
          @site = site
          super(
            name: "social:#{site.name}",
            category: "username",
            inputs: [:username],
            source: "platform",
            subcategory: "social",
            platform: site.name,
            description_en: "Declarative public profile check for #{site.name} (#{site.error_types.join('+')})",
            description_zh: "声明式公开档案检查：#{site.name}（#{site.error_types.join('+')}）"
          )
        end

        def collect(env, target, emit)
          base_handle = target[:value].to_s
          handle_candidates = expand_handle(base_handle)
          delimiters = template_has_delimiter? ? DELIMITERS : [nil]
          combos = handle_candidates.product(delimiters)
          found_emitted = false
          fallback = nil

          combos.each do |handle, delimiter|
            if regex_rejects?(handle)
              fallback ||= skipped_fallback(target, handle)
              next
            end

            profile_url = interpolate(@site.url, handle, delimiter)
            probe_url = @site.url_probe && !@site.url_probe.empty? ? interpolate(@site.url_probe, handle, delimiter) : profile_url
            if probe_url.to_s.empty?
              fallback ||= error_result(target, "empty probe URL", kind: "profile")
              next
            end

            outcome = probe_one(env, target, handle, base_handle, delimiter, profile_url, probe_url, emit)
            if outcome[:state] == :found
              found_emitted = true
            elsif outcome[:state] == :gated && (fallback.nil? || fallback[:state] == :not_found || fallback[:state] == :skipped || fallback[:state] == :error)
              fallback = outcome
            elsif outcome[:state] == :error && fallback.nil?
              fallback = outcome
            elsif outcome[:state] == :not_found && fallback.nil?
              fallback = outcome
            end
          end

          return if found_emitted

          emit.call(fallback ? fallback[:result] : error_result(target, "no probe combination produced a result", kind: "profile"))
        end

        private

        def expand_handle(handle)
          return [handle] unless handle.include?("{?}")

          DELIMITERS.map { |delimiter| handle.sub("{?}", delimiter) }
        end

        def template_has_delimiter?
          @site.url.to_s.include?("{?}") || @site.url_probe.to_s.include?("{?}")
        end

        def regex_rejects?(handle)
          return false if @site.regex.nil?

          !@site.regex.match?(handle)
        rescue Regexp::TimeoutError
          true
        end

        # 在 URL 模板中替换 {} 与 {?}。查询串里的值使用表单编码，路径与主机部分使用百分号编码。
        # {?} 本身含有问号，必须先换成内部占位符再切分查询串，否则会被误认为查询分隔符。
        def interpolate(template, handle, delimiter = nil)
          sentinel = "\u0000DELIM\u0000"
          text = template.to_s.gsub("{?}", sentinel)
          head, separator, query = text.partition("?")
          encoded_path = URI.encode_www_form_component(handle).gsub("+", "%20")
          encoded_query = URI.encode_www_form_component(handle)
          head = head.gsub("{}", encoded_path).gsub("{username}", encoded_path)
          head = head.gsub(sentinel, delimiter.to_s)
          query = query.gsub("{}", encoded_query).gsub("{username}", encoded_query)
          query = query.gsub(sentinel, delimiter.to_s)
          separator.empty? ? head : "#{head}?#{query}"
        end

        # 递归替换 JSON 请求体模板里的 {}；值保持原始用户名，序列化时由 JSON.generate 负责转义。
        def deep_interpolate(value, handle)
          case value
          when Hash then value.each_with_object({}) { |(key, item), copy| copy[key] = deep_interpolate(item, handle) }
          when Array then value.map { |item| deep_interpolate(item, handle) }
          when String then value.gsub("{}", handle)
          else value
          end
        end

        def probe_one(env, target, handle, base_handle, delimiter, profile_url, probe_url, emit)
          # 清单里声明 manual_gated: true 的平台（例如 Facebook）不发起请求：
          # 直接输出 GATED_MANUAL，并附上可配置的站内搜索链接与搜索引擎 dork，交给用户人工核验。
          if @site.manual_gated
            search_url = manual_search_url(handle)
            dorks = platform_dorks(handle, profile_url)
            tags = ["social", "global"]
            tags << "nsfw" if @site.is_nsfw
            result = build_result(
              target, status: "GATED_MANUAL", kind: "profile", title: @site.name, target_value: handle,
              url: search_url || profile_url, profile_url: profile_url, confidence: 0.3,
              evidence: {
                "gate_reason" => "manual_gated_platform", "manual_verification" => true,
                "note" => "Declared as login/anti-bot gated in platforms.yaml; verify manually in a browser",
                "requested_username" => handle, "variant_of" => (handle == base_handle ? nil : base_handle)
              }.compact, dorks: dorks, tags: tags,
              raw_meta: { "probe_performed" => false, "gate_reason" => "manual_gated_platform" }
            )
            return { state: :gated, result: result }
          end

          headers = BROWSER_HEADERS.merge(@site.headers || {})
          payload = @site.request_payload.nil? ? nil : deep_interpolate(@site.request_payload, handle)
          if payload && !headers.keys.any? { |key| key.casecmp("content-type").zero? }
            headers["Content-Type"] = "application/json"
          end
          method = @site.request_method || (@site.error_types == ["status_code"] ? "HEAD" : "GET")
          body = payload.nil? ? nil : JSON.generate(payload)
          follow = !@site.error_types.include?("response_url")
          response = env.http.request(method, probe_url, headers: headers, body: body, follow_redirects: follow)
          head_fallback_from = nil
          if method == "HEAD" && HEAD_FALLBACK_STATUSES.include?(response.status.to_i)
            head_fallback_from = response.status.to_i
            response = env.http.request("GET", probe_url, headers: headers, follow_redirects: follow)
            method = "GET"
          end

          meta = response.meta(
            "probe_url" => probe_url,
            "profile_url" => profile_url,
            "probed_username" => handle,
            "delimiter" => delimiter
          )
          meta["head_fallback_from"] = head_fallback_from if head_fallback_from
          site_dorks = platform_dorks(handle, profile_url)
          tags = ["social", "global"]
          tags << "nsfw" if @site.is_nsfw

          gate_reason = Services::GateDetector.reason(response)
          if gate_reason
            result = build_result(
              target, status: "GATED_MANUAL", kind: "profile", title: @site.name, target_value: handle, url: probe_url,
              profile_url: profile_url, confidence: 0.3,
              evidence: {
                "gate_reason" => gate_reason, "manual_verification" => true, "http_status" => response.status.to_i,
                "final_url" => response.final_url.to_s, "error_type" => @site.error_types.join("+"),
                "requested_username" => handle, "variant_of" => (handle == base_handle ? nil : base_handle)
              }.compact, dorks: site_dorks, tags: tags, raw_meta: meta
            )
            return { state: :gated, result: result }
          end

          verdict = evaluate(response)
          case verdict
          when :found
            evidence = {
              "http_status" => response.status.to_i, "final_url" => response.final_url.to_s,
              "error_type" => @site.error_types.join("+"), "method" => method,
              "requested_username" => handle, "variant_of" => (handle == base_handle ? nil : base_handle),
              "delimiter" => delimiter
            }.compact
            posts = recent_posts_for(env, handle)
            evidence["recent_posts"] = posts unless posts.empty?
            result = build_result(
              target, status: "FOUND", kind: "profile", title: @site.name, target_value: handle, url: probe_url,
              profile_url: profile_url, confidence: (@site.error_types.include?("response_url") ? 0.8 : 0.85),
              evidence: evidence, tags: tags, raw_meta: meta
            )
            emit.call(result)
            { state: :found, result: result }
          when :not_found
            result = build_result(
              target, status: "NOT_FOUND", kind: "profile", title: @site.name, url: probe_url,
              confidence: 0.0,
              evidence: {
                "http_status" => response.status.to_i, "error_type" => @site.error_types.join("+"),
                "requested_username" => handle
              }, tags: tags, raw_meta: meta
            )
            { state: :not_found, result: result }
          when :gated
            result = gated_fallback(target, handle, base_handle, profile_url, probe_url, response, meta, site_dorks, tags,
                                    reason: gate_reason || "unexpected_http_status")
            { state: :gated, result: result }
          else
            result = build_result(
              target, status: "ERROR", kind: "profile", title: @site.name, url: probe_url,
              confidence: 0.0,
              evidence: {
                "http_status" => response.status.to_i, "error_type" => @site.error_types.join("+"),
                "message" => "unexpected HTTP status for configured errorType"
              }, tags: tags, raw_meta: meta
            )
            { state: :error, result: result }
          end
        rescue HttpError => e
          result = error_result(
            target, e, kind: "profile", title: @site.name, probe_performed: true,
            evidence: { "offline_cache_miss" => e.is_a?(OfflineCacheMissError) ? true : nil }.compact,
            tags: tags || ["social", "global"]
          )
          { state: :error, result: result }
        rescue ScopeError => e
          result = error_result(
            target, e, kind: "profile", title: @site.name, evidence: { "scope_code" => e.code.to_s },
            tags: ["social", "global"]
          )
          { state: :error, result: result }
        end

        def gated_fallback(target, handle, base_handle, profile_url, probe_url, response, meta, site_dorks, tags,
                           reason: "challenge_or_verification_page")
          build_result(
            target, status: "GATED_MANUAL", kind: "profile", title: @site.name, target_value: handle, url: probe_url,
            profile_url: profile_url, confidence: 0.3,
            evidence: {
              "gate_reason" => reason, "manual_verification" => true,
              "http_status" => response.status.to_i, "final_url" => response.final_url.to_s,
              "error_type" => @site.error_types.join("+"), "requested_username" => handle,
              "variant_of" => (handle == base_handle ? nil : base_handle)
            }.compact, dorks: site_dorks, tags: tags, raw_meta: meta
          )
        end

        # 对 Hacker News / Reddit 的已确认档案补充最近 5 条公开动态；其他站点返回空数组。
        def recent_posts_for(env, handle)
          case @site.name.to_s.downcase
          when "hacker news"
            Services::RecentPosts.hacker_news(env.http, handle, headers: BROWSER_HEADERS)
          when "reddit"
            Services::RecentPosts.reddit(env.http, handle, headers: BROWSER_HEADERS)
          else
            []
          end
        end

        # 把站点声明的多种 errorType 求值合并：任一类型判定“不存在”即不存在；
        # 都未命中时，任一类型判定“存在”即存在；否则视为协议不匹配的错误。
        def evaluate(response)
          verdicts = @site.error_types.map { |type| evaluate_type(type, response) }
          return :not_found if verdicts.include?(:not_found)
          return :found if verdicts.include?(:found)
          return :gated if verdicts.include?(:gated)
          return :error if verdicts.include?(:error)

          :error
        end

        def evaluate_type(type, response)
          status = response.status.to_i
          body = response.body.to_s
          case type
          when "message"
            return :not_found if @site.error_msgs.any? { |message| body.include?(message) }
            return :found if status.between?(200, 299)
            return :gated if Services::GateDetector.gate_status?(status)
            return :error if status >= 500
            return :not_found if Services::GateDetector::NOT_FOUND_STATUSES.include?(status)

            # 未在 errorMsg 中命中的其他状态不能草率判为不存在，交给人工核验。
            :gated
          when "status_code"
            if !@site.error_codes.empty?
              return :not_found if @site.error_codes.include?(status)
              return :found if status.between?(200, 299)
              return :gated if Services::GateDetector.gate_status?(status)
              return :error if status >= 500

              # 清单显式给出了 errorCode 时，未列出的 4xx 仍可能是临时拦截/接口变化；
              # 不再像 Sherlock 那样直接判为不存在。
              :gated
            else
              return :found if status.between?(200, 299)
              return :not_found if Services::GateDetector::NOT_FOUND_STATUSES.include?(status)
              return :gated if Services::GateDetector.gate_status?(status)
              return :error if status >= 500

              # 只有 404/410 是明确的“不存在”；其他未预期状态（如 400/408/412 等）保守降级为
              # GATED_MANUAL，避免把站点风控或接口变化误报成 NOT_FOUND（这是比 Sherlock 更严格的地方）。
              :gated
            end
          when "response_url"
            return :found if status.between?(200, 299)
            return :error if status >= 500
            return :gated if Services::GateDetector.gate_status?(status)
            return :not_found if Services::GateDetector::NOT_FOUND_STATUSES.include?(status)

            # response_url 规则下，3xx 重定向到主页通常表示资料不存在；保留该语义。
            status.between?(300, 399) ? :not_found : :gated
          else
            :error
          end
        end

        def skipped_fallback(target, handle)
          result = build_result(
            target, status: "SKIPPED", kind: "profile", title: @site.name, confidence: 0.0,
            evidence: {
              "reason" => "regex_mismatch", "regex" => @site.regex_check.to_s, "requested_username" => handle
            }, raw_meta: { "probe_performed" => false, "gate_reason" => "regex_mismatch" },
            tags: ["social", "global"]
          )
          { state: :skipped, result: result }
        end

        def site_search_host(profile_url)
          host = Services::Canonicalizer.host_of(@site.url_main)
          host = Services::Canonicalizer.host_of(profile_url) if host.nil? || host.empty?
          host
        end

        # 组合人工核验链接：若有 search_url 则先放站内搜索，再放 YAML 配置的 dorks；
        # 未配置 dorks 时回退到自动生成的站点搜索引擎链接。normal 与 manual_gated 共用。
        def platform_dorks(handle, profile_url)
          dorks = []
          search_url = manual_search_url(handle)
          dorks << Dorks.raw("platform_search", "#{@site.name} search", search_url) if search_url && !search_url.empty?
          configured = configured_dorks(handle)
          dorks.concat(configured.empty? ? Dorks.site_dorks(handle, site: site_search_host(profile_url)) : configured)
          dorks
        end

        # 渲染 manual_gated 平台的站内搜索模板，例如 https://www.facebook.com/search/people/?q={query}。
        def manual_search_url(handle)
          template = @site.search_url.to_s
          return nil if template.empty?

          render_platform_template(template, handle)
        end

        # 读取平台在 platforms.yaml 中声明的 dorks 列表；url 模板使用编码后的用户名，query 模板由 Dorks.web 负责编码。
        def configured_dorks(handle)
          Array(@site.dorks).filter_map do |dork|
            engine = (dork["engine"] || "web").to_s
            label = dork["label"]
            if dork["url"]
              rendered = render_platform_template(dork["url"], handle)
              next if rendered.empty?

              Dorks.raw(engine, label || Dorks::ENGINE_LABELS[engine] || engine, rendered)
            elsif dork["query"]
              raw = dork["query"].to_s
              next if raw.empty?

              query = raw.gsub("{username}", handle).gsub("{query}", handle).gsub("{}", handle)
              Dorks.web(engine, query, label: label)
            end
          end
        end

        def render_platform_template(template, handle)
          encoded = URI.encode_www_form_component(handle)
          template.to_s.gsub("{query}", encoded).gsub("{}", encoded).gsub("{username}", encoded)
        end
      end
    end
  end
end
