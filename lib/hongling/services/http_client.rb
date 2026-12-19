# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "openssl"
require "time"
require "uri"
require "zlib"

module HongLing
  module Services
    # 被动调查流水线唯一的出站 HTTP 客户端。
    #
    # 它把行动安全（OPSEC）要求集中在一个地方实现：
    # * 每次请求（包括重定向后的每一跳）都先经过范围守卫，只允许 http/https；
    # * 同一主机通过令牌桶限速，失败请求按指数退避重试并尊重 Retry-After；
    # * 响应正文按上限截断，不保存 Cookie，不在跳转之间共享会话；
    # * 结果写入本地 SQLite 响应缓存，离线模式下只读缓存，从不打开套接字；
    # * 每个响应都附带 request_url、http_status、cache_key、body_sha256、耗时等原始元数据，
    #   供结果记录写入 raw_meta，实现“规范化记录 + 原始证据”双重溯源。
    class HttpClient
      Response = Struct.new(
        :method, :url, :status, :headers, :body, :final_url, :from_cache, :stale,
        :fetched_at, :duration_ms, :attempts, :cache_key, :body_sha256, :truncated,
        :redirects, keyword_init: true
      ) do
        def success?
          status.to_i >= 200 && status.to_i < 300
        end

        def content_type
          headers["content-type"].to_s
        end

        def json
          JSON.parse(body)
        end

        # 统一生成写入 raw_meta 的元数据哈希；调用方可以追加自定义字段。
        def meta(extra = {})
          {
            "request_url" => url,
            "method" => method,
            "http_status" => status.to_i,
            "final_url" => final_url.to_s,
            "content_type" => content_type,
            "bytes" => body.to_s.bytesize,
            "duration_ms" => duration_ms.to_i,
            "cache_hit" => from_cache ? true : false,
            "stale_cache" => stale ? true : false,
            "fetched_at" => fetched_at&.utc&.iso8601,
            "attempts" => attempts.to_i,
            "cache_key" => cache_key.to_s,
            "body_sha256" => body_sha256.to_s,
            "truncated" => truncated ? true : false,
            "redirects" => redirects || []
          }.merge(extra)
        end
      end

      # Net::HTTP 在块式读取时会阻塞在 read_body 上，这里把内部结果与重试次数分开保存。
      RawResponse = Struct.new(:status, :headers, :body, :truncated, :duration_ms, :attempts, keyword_init: true)

      RETRY_STATUSES = [408, 429, 500, 502, 503, 504].freeze
      REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
      DEFAULT_ACCEPT = "*/*"

      attr_reader :scope_guard, :limiter, :proxy

      # 缓存键覆盖方法、URL、正文以及实际发送的自定义请求头（含 User-Agent 与 Accept），
      # 这样同一个 URL 在不同探测方式下不会误用彼此的响应。
      def self.cache_key(method:, url:, body: nil, headers: {})
        normalized = headers.each_with_object({}) { |(key, value), copy| copy[key.to_s.downcase] = value.to_s }
        payload = [method.to_s.upcase, url.to_s, body.to_s, normalized.sort.to_h]
        Digest::SHA256.hexdigest(JSON.generate(payload))
      end

      def initialize(config:, store: nil, scope_guard: nil, limiter: nil, env: ENV, sleeper: nil, cancel_check: nil,
                     offline: nil, refresh: nil)
        @config = config
        @network = config.network
        @store = store
        @scope_guard = scope_guard || ScopeGuard.new(config.scope)
        @limiter = limiter || RateLimiter.new(rate: @network["per_host_rps"], burst: @network["per_host_burst"] || 1)
        @proxy = begin
          Proxy.parse(config.proxy)
        rescue ArgumentError => e
          raise UsageError, "invalid proxy URL: #{e.message}"
        end
        @offline = offline.nil? ? @network["offline"] == true : offline
        @refresh = refresh.nil? ? @network["refresh"] == true : refresh
        @timeout = @network["timeout"].to_f
        @open_timeout = @network["open_timeout"].to_f
        @retries = [@network["retries"].to_i, 0].max
        @backoff_base = @network["backoff_base"].to_f
        @backoff_max = @network["backoff_max"].to_f
        @max_body = [@network["max_body_bytes"].to_i, 1024].max
        @default_ttl = @network["cache_ttl"].to_f
        @user_agent = @network["user_agent"].to_s
        @sleeper = sleeper || ->(seconds) { sleep(seconds) }
        @cancel_check = cancel_check || -> { false }
        @random = Random.new
        @random_mutex = Mutex.new
      end

      def offline?
        @offline
      end

      def refresh?
        @refresh
      end

      # 发起一次带缓存、限速、重试和重定向处理的请求。
      # 非 2xx 的 HTTP 响应会正常返回给调用方判断；只有网络异常、重试耗尽或离线缓存缺失才抛出异常。
      def request(method, url, headers: {}, body: nil, cache_ttl: nil, follow_redirects: true, max_redirects: 5)
        method = method.to_s.upcase
        custom_headers = normalize_request_headers(headers)
        effective_headers = { "User-Agent" => @user_agent, "Accept" => DEFAULT_ACCEPT }.merge(custom_headers)
        ttl = cache_ttl.nil? ? @default_ttl : cache_ttl.to_f
        key = self.class.cache_key(method: method, url: url, body: body, headers: effective_headers)
        cache_enabled = !@store.nil? && ttl.positive?

        if cache_enabled && !@refresh
          cached = @store.cache.get(key, allow_expired: @offline)
          if cached && (@offline || cached.fresh?)
            return response_from_cache(cached, method: method, url: url, stale: cached.stale?)
          end
        end

        if @offline
          raise OfflineCacheMissError.new("offline mode: no cached response for #{url}", url: url, attempts: 0)
        end

        check_cancel!
        raw, redirects, final_url = perform_with_redirects(
          method, url, effective_headers, body, follow_redirects, max_redirects
        )
        body_text = raw.body
        sha = Digest::SHA256.hexdigest(body_text)
        response = Response.new(
          method: method,
          url: url,
          status: raw.status,
          headers: raw.headers,
          body: body_text,
          final_url: final_url,
          from_cache: false,
          stale: false,
          fetched_at: Time.now.utc,
          duration_ms: raw.duration_ms,
          attempts: raw.attempts,
          cache_key: key,
          body_sha256: sha,
          truncated: raw.truncated,
          redirects: redirects
        )

        if cache_enabled && cacheable_status?(response.status)
          @store.cache.put(
            cache_key: key, method: method, url: url, status: response.status, final_url: final_url,
            headers: response.headers, body: body_text, body_sha256: sha,
            fetched_at: response.fetched_at, expires_at: response.fetched_at + ttl
          )
        end
        response
      end

      # 轻量 GET 包装，供收集器少写重复参数。
      def get(url, headers: {}, cache_ttl: nil, follow_redirects: true)
        request("GET", url, headers: headers, cache_ttl: cache_ttl, follow_redirects: follow_redirects)
      end

      # 轻量 HEAD 包装，供只需要状态码的站点检查使用。
      def head(url, headers: {}, cache_ttl: nil, follow_redirects: true)
        request("HEAD", url, headers: headers, cache_ttl: cache_ttl, follow_redirects: follow_redirects)
      end

      private

      def normalize_request_headers(headers)
        (headers || {}).each_with_object({}) do |(key, value), copy|
          next if value.nil?

          copy[key.to_s] = value.to_s
        end
      end

      def normalize_response_headers(headers)
        (headers || {}).each_with_object({}) do |(key, value), copy|
          copy[key.to_s.downcase] = value.is_a?(Array) ? value.join(", ") : value.to_s
        end
      end

      def response_from_cache(cached, method:, url:, stale:)
        Response.new(
          method: method,
          url: url,
          status: cached.status,
          headers: normalize_response_headers(cached.headers),
          body: cached.body.to_s.dup.force_encoding(Encoding::UTF_8).scrub("�"),
          final_url: cached.final_url.to_s.empty? ? url : cached.final_url,
          from_cache: true,
          stale: stale,
          fetched_at: cached.fetched_at,
          duration_ms: 0,
          attempts: 0,
          cache_key: cached.cache_key,
          body_sha256: cached.body_sha256,
          truncated: false,
          redirects: []
        )
      end

      def cacheable_status?(status)
        status.to_i < 500 && status.to_i != 429 && status.to_i != 408
      end

      def perform_with_redirects(method, url, headers, body, follow_redirects, max_redirects)
        current_method = method
        current_url = url
        current_body = body
        current_headers = headers.dup
        redirects = []
        loop do
          check_cancel!
          @scope_guard.authorize_url!(current_url)
          raw = perform_with_retries(current_method, current_url, current_headers, current_body)
          location = raw.headers["location"]
          if follow_redirects && REDIRECT_STATUSES.include?(raw.status) && location && !location.empty? && redirects.length < max_redirects
            target = begin
              URI.join(current_url, location).to_s
            rescue URI::InvalidURIError, ArgumentError
              nil
            end
            return [raw, redirects, current_url] if target.nil?

            redirects << { "status" => raw.status, "from" => current_url, "to" => target }
            if raw.status == 303 || ([301, 302].include?(raw.status) && current_method == "POST")
              current_method = "GET"
              current_body = nil
              current_headers = current_headers.reject { |key, _| %w[content-type content-length].include?(key.downcase) }
            end
            current_url = target
            next
          end
          return [raw, redirects, current_url]
        end
      end

      def perform_with_retries(method, url, headers, body)
        attempts = 0
        max_attempts = 1 + @retries
        loop do
          check_cancel!
          uri = URI.parse(url)
          @limiter.acquire(uri.host.to_s.downcase)
          attempts += 1
          begin
            raw = perform_once(method, uri, headers, body)
            raw.attempts = attempts
          rescue Timeout::Error, SocketError, IOError, EOFError, SystemCallError, OpenSSL::SSL::SSLError,
                 Net::HTTPBadResponse, Net::ProtocolError, Zlib::Error => e
            if attempts < max_attempts
              sleep_with_cancel(backoff_delay(attempts))
              next
            end
            raise HttpError.new("#{e.class}: #{e.message}", url: url, attempts: attempts)
          end

          if RETRY_STATUSES.include?(raw.status) && attempts < max_attempts
            wait = retry_after_seconds(raw.headers["retry-after"]) || backoff_delay(attempts)
            sleep_with_cancel([wait, @backoff_max].min)
            next
          end
          return raw
        end
      end

      def perform_once(method, uri, headers, body)
        klass = transport_class(uri)
        http = klass.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = @open_timeout
        http.read_timeout = @timeout
        http.write_timeout = @timeout if http.respond_to?(:write_timeout=)
        http.max_retries = 0 if http.respond_to?(:max_retries=)

        request = build_request(method, uri, headers, body)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        status = nil
        response_headers = {}
        buffer = +""
        truncated = false

        http.start do |connection|
          connection.request(request) do |response|
            status = response.code.to_i
            response.each_header { |key, value| response_headers[key.downcase] = value.to_s }
            next if method == "HEAD"

            # 超过上限后继续读完并丢弃后续分块，而不是中途抛出：
            # 这样连接状态保持完整，既不会触发 Net::HTTP 的收尾超时，也不会让大响应占满内存。
            response.read_body do |chunk|
              if buffer.bytesize >= @max_body
                truncated = true
                next
              end
              remaining = @max_body - buffer.bytesize
              if chunk.bytesize > remaining
                buffer << chunk.byteslice(0, remaining)
                truncated = true
              else
                buffer << chunk
              end
            end
          end
        end

        elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000.0).round
        text = buffer.force_encoding(Encoding::UTF_8)
        text = text.scrub("�") unless text.valid_encoding?
        RawResponse.new(status: status.to_i, headers: response_headers, body: text, truncated: truncated, duration_ms: elapsed)
      end

      def build_request(method, uri, headers, body)
        klass = case method
                when "GET" then Net::HTTP::Get
                when "HEAD" then Net::HTTP::Head
                when "POST" then Net::HTTP::Post
                when "PUT" then Net::HTTP::Put
                when "PATCH" then Net::HTTP::Patch
                when "DELETE" then Net::HTTP::Delete
                when "OPTIONS" then Net::HTTP::Options
                else raise UsageError, "unsupported HTTP method: #{method}"
                end
        request = klass.new(uri.request_uri)
        headers.each { |key, value| request[key] = value }
        if body && !%w[GET HEAD].include?(method)
          request.body = body
          request["Content-Type"] ||= "application/json"
        end
        request
      end

      def transport_class(_uri)
        proxy = @proxy
        return Net::HTTP if proxy.nil?

        if proxy.http?
          Net::HTTP::Proxy(proxy.host, proxy.port, proxy.user, proxy.password)
        else
          require "socksify/http"
          Net::HTTP.SOCKSProxy(proxy.host, proxy.port, proxy.user, proxy.password)
        end
      end

      def backoff_delay(attempt)
        base = @backoff_base * (2**(attempt - 1))
        jitter = @random_mutex.synchronize { @random.rand * 0.25 }
        [[base * (1.0 + jitter), 0.0].max, @backoff_max].min
      end

      def retry_after_seconds(value)
        return nil if value.nil? || value.to_s.strip.empty?

        text = value.to_s.strip
        return text.to_f if text.match?(/\A\d+(?:\.\d+)?\z/)

        [Time.httpdate(text) - Time.now.utc, 0.0].max
      rescue ArgumentError
        nil
      end

      def sleep_with_cancel(seconds)
        remaining = seconds.to_f
        while remaining.positive?
          check_cancel!
          slice = [remaining, 0.05].min
          @sleeper.call(slice)
          remaining -= slice
        end
      end

      def check_cancel!
        raise ScanCancelled, "scan cancelled" if @cancel_check.call
      end
    end
  end
end
