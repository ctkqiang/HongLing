# frozen_string_literal: true

require "uri"

module HongLing
  module Services
    # 范围守卫在任何收集器执行前检查调查对象，并在 HTTP 客户端发出请求前检查目标主机。
    #
    # 规则分三层：
    # 1. 拒绝列表优先级最高，命中域名（含子域）、用户名通配符或 ASN 立即拦截；
    # 2. 允许列表非空时，种子必须落入至少一条允许规则；
    # 3. 排除的第三方 SaaS 根域只拦截调查对象与出站请求，不会阻止把公开数据提供方当作查询端点。
    class ScopeGuard
      attr_reader :allow_domains, :deny_domains, :allow_usernames, :deny_usernames,
                  :allow_asns, :deny_asns, :excluded_saas_domains

      def initialize(policy = {})
        policy = (policy || {}).transform_keys(&:to_s)
        @allow_domains = normalize_domains(policy["allow_domains"])
        @deny_domains = normalize_domains(policy["deny_domains"])
        @excluded_saas_domains = normalize_domains(policy["excluded_saas_domains"])
        @allow_usernames = normalize_patterns(policy["allow_usernames"])
        @deny_usernames = normalize_patterns(policy["deny_usernames"])
        @allow_asns = normalize_asns(policy["allow_asns"])
        @deny_asns = normalize_asns(policy["deny_asns"])
      end

      # 在创建运行记录前检查整组种子。域名种子、邮箱域名与显式 ASN 都会过一遍规则。
      def check_seed!(seed)
        check_username!(seed.username) if seed.username
        check_domain!(seed.domain) if seed.domain
        check_asn!(seed.asn) if seed.asn
        true
      end

      def check_domain!(domain)
        normalized = Canonicalizer.domain(domain)
        raise ScopeError.new(code: :domain_denied, value: domain) if matches_any_domain?(normalized, @deny_domains)
        raise ScopeError.new(code: :domain_excluded, value: normalized || domain) if matches_any_domain?(normalized, @excluded_saas_domains)

        if !@allow_domains.empty? && !matches_any_domain?(normalized, @allow_domains)
          raise ScopeError.new(code: :domain_not_allowed, value: normalized || domain)
        end

        true
      end

      def check_username!(username)
        key = username.to_s.downcase
        raise ScopeError.new(code: :username_denied, value: username) if matches_pattern?(key, @deny_usernames)

        if !@allow_usernames.empty? && !matches_pattern?(key, @allow_usernames)
          raise ScopeError.new(code: :username_not_allowed, value: username)
        end

        true
      end

      def check_asn!(asn)
        normalized = Canonicalizer.asn(asn) || asn.to_s.upcase
        raise ScopeError.new(code: :asn_denied, value: normalized) if @deny_asns.include?(normalized)

        if !@allow_asns.empty? && !@allow_asns.include?(normalized)
          raise ScopeError.new(code: :asn_not_allowed, value: normalized)
        end

        true
      end

      # HTTP 层只允许 http/https，且不得携带 URL 内嵌凭据。
      # 允许列表约束的是调查对象而不是数据提供方，因此这里只检查拒绝域名与排除的 SaaS 根域。
      def authorize_url!(raw_url)
        uri = begin
          URI.parse(raw_url.to_s)
        rescue URI::InvalidURIError
          nil
        end
        unless uri.is_a?(URI::HTTP) && uri.host && !uri.host.empty?
          raise ScopeError.new(code: :unsupported_scheme, value: raw_url.to_s)
        end
        if uri.userinfo
          raise ScopeError.new(code: :request_host_blocked, value: uri.host)
        end

        host = uri.host.downcase
        if matches_any_domain?(host, @deny_domains) || matches_any_domain?(host, @excluded_saas_domains)
          raise ScopeError.new(code: :request_host_blocked, value: host)
        end

        true
      end

      # 返回可写入运行元数据和报告的只读快照，不包含任何密钥。
      def snapshot
        {
          "allow_domains" => @allow_domains,
          "deny_domains" => @deny_domains,
          "allow_usernames" => @allow_usernames,
          "deny_usernames" => @deny_usernames,
          "allow_asns" => @allow_asns,
          "deny_asns" => @deny_asns,
          "excluded_saas_domains" => @excluded_saas_domains
        }
      end

      # 合并命令行追加的规则，生成新的守卫对象而不改动原配置。
      def merge(extra)
        extra = (extra || {}).transform_keys(&:to_s)
        merged = snapshot
        %w[allow_domains deny_domains allow_usernames deny_usernames allow_asns deny_asns].each do |key|
          extra_values = Array(extra[key]).map(&:to_s)
          merged[key] = (merged[key] + extra_values).uniq unless extra_values.empty?
        end
        self.class.new(merged)
      end

      private

      def normalize_domains(values)
        Array(values).filter_map { |value| Canonicalizer.domain(value) }.uniq
      end

      def normalize_patterns(values)
        Array(values).map { |value| value.to_s.strip.sub(/\A@/, "").downcase }.reject(&:empty?).uniq
      end

      def normalize_asns(values)
        Array(values).filter_map { |value| Canonicalizer.asn(value) }.uniq
      end

      def matches_any_domain?(host, entries)
        return false if host.nil? || host.empty?

        entries.any? { |entry| Canonicalizer.domain_matches?(host, entry) }
      end

      def matches_pattern?(value, patterns)
        patterns.any? { |pattern| File.fnmatch?(pattern, value, File::FNM_CASEFOLD) }
      end
    end
  end
end
