# frozen_string_literal: true

require "resolv"

module HongLing
  module Services
    # 公共 DNS 查询的薄封装。DNS 查询属于被动公开数据来源，不会访问目标 Web 服务；
    # 每次查询新建 Resolv::DNS 实例，确保多线程工作池中互不共享可变状态。
    class DnsResolver
      # Ruby 3.2 / 3.3 的 resolv 标准库尚未内置 CAA（RFC 8659，类型 257）资源类，这里补一个
      # 最小实现并注册到 Resolv 的资源表；Ruby 4.0 起标准库已自带时直接复用。
      unless Resolv::DNS::Resource::IN.const_defined?(:CAA, false)
        caa_resource = Class.new(Resolv::DNS::Resource) do
          const_set(:TypeValue, 257)
          const_set(:ClassValue, 1)

          attr_reader :flags, :tag, :value

          def initialize(flags, tag, value)
            @flags = flags
            @tag = tag
            @value = value
          end

          def encode_rdata(msg)
            msg.put_pack("C", @flags)
            msg.put_string(@tag)
            msg.put_bytes(@value)
          end

          def self.decode_rdata(msg)
            flags, = msg.get_unpack("C")
            tag = msg.get_string
            value = msg.get_bytes
            new(flags, tag, value)
          end
        end
        Resolv::DNS::Resource::IN.const_set(:CAA, caa_resource)
        if Resolv::DNS::Resource.const_defined?(:ClassHash)
          Resolv::DNS::Resource::ClassHash[[257, 1]] = caa_resource
        end
      end

      TYPE_CLASSES = {
        a: Resolv::DNS::Resource::IN::A,
        aaaa: Resolv::DNS::Resource::IN::AAAA,
        mx: Resolv::DNS::Resource::IN::MX,
        ns: Resolv::DNS::Resource::IN::NS,
        txt: Resolv::DNS::Resource::IN::TXT,
        cname: Resolv::DNS::Resource::IN::CNAME,
        soa: Resolv::DNS::Resource::IN::SOA,
        caa: Resolv::DNS::Resource::IN::CAA
      }.freeze

      def initialize(config: nil, timeout: 5.0, nameservers: nil)
        @timeout = timeout.to_f
        if config
          @timeout = [config.network["timeout"].to_f, 10.0].min
          nameservers = config.network["dns_servers"] if nameservers.nil?
        end
        @nameservers = Array(nameservers).map(&:to_s).reject(&:empty?)
      end

      def a(name)
        resources(name, :a).map { |record| record.address.to_s }
      end

      def aaaa(name)
        resources(name, :aaaa).map { |record| record.address.to_s }
      end

      def mx(name)
        resources(name, :mx).map do |record|
          { preference: record.preference.to_i, host: normalize_name(record.exchange.to_s) }
        end
      end

      def ns(name)
        resources(name, :ns).map { |record| normalize_name(record.name.to_s) }
      end

      # TXT 记录可能被拆成多个字符串片段，这里按 DNS 约定直接拼接。
      def txt(name)
        resources(name, :txt).map { |record| Array(record.strings).map(&:to_s).join }
      end

      def cname(name)
        resources(name, :cname).map { |record| normalize_name(record.name.to_s) }
      end

      def soa(name)
        record = resources(name, :soa).first
        return nil unless record

        {
          "mname" => normalize_name(record.mname.to_s),
          "rname" => normalize_name(record.rname.to_s),
          "serial" => record.serial.to_i,
          "refresh" => record.refresh.to_i,
          "retry" => record.retry.to_i,
          "expire" => record.expire.to_i,
          "minimum" => record.minimum.to_i
        }
      end

      def caa(name)
        resources(name, :caa).filter_map do |record|
          {
            "flags" => record.respond_to?(:flags) ? record.flags : nil,
            "tag" => record.respond_to?(:tag) ? record.tag.to_s : nil,
            "value" => record.respond_to?(:value) ? record.value.to_s : nil
          }.compact
        end
      rescue NoMethodError, NameError
        []
      end

      # 汇总 A 与 AAAA 结果并保持稳定顺序，用于子域名解析与 IP 基础设施阶段。
      def resolve_ips(host)
        (a(host) + aaaa(host)).uniq
      end

      def resources(name, type)
        klass = TYPE_CLASSES.fetch(type.to_sym)
        dns = build_resolver
        dns.getresources(name.to_s, klass)
      rescue Resolv::ResolvError, Timeout::Error, SocketError, SystemCallError => e
        raise DnsError, "#{type.to_s.upcase} lookup for #{name} failed: #{e.class}: #{e.message}"
      rescue Resolv::DNS::Config::ConfigError => e
        raise DnsError, "DNS resolver configuration error: #{e.message}"
      ensure
        dns&.close
      end

      private

      def build_resolver
        dns = if @nameservers.empty?
                Resolv::DNS.new
              else
                Resolv::DNS.new(nameserver: @nameservers)
              end
        dns.timeouts = @timeout if dns.respond_to?(:timeouts=)
        dns
      end

      def normalize_name(name)
        name.to_s.sub(/\.\z/, "").downcase
      end
    end
  end
end
