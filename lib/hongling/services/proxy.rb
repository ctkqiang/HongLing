# frozen_string_literal: true

require "uri"

module HongLing
  module Services
    # 解析可选的 HTTP/HTTPS/SOCKS5 代理地址。代理只从配置或命令行显式开启，
    # 不隐式读取环境变量，避免被动调查流量在意料之外改道。
    Proxy = Struct.new(:scheme, :host, :port, :user, :password, keyword_init: true) do
      SUPPORTED_SCHEMES = %w[http https socks5 socks5h].freeze

      def self.parse(value)
        text = value.to_s.strip
        return nil if text.empty?

        uri = URI.parse(text)
        scheme = uri.scheme&.downcase
        unless uri.is_a?(URI::HTTP) || %w[socks5 socks5h].include?(scheme)
          raise ArgumentError, "unsupported proxy scheme"
        end
        raise ArgumentError, "proxy host is missing" if uri.host.nil? || uri.host.empty?
        raise ArgumentError, "proxy port is missing" unless uri.port && uri.port.positive?

        new(
          scheme: scheme,
          host: uri.host,
          port: uri.port,
          user: uri.user && URI.decode_www_form_component(uri.user),
          password: uri.password && URI.decode_www_form_component(uri.password)
        )
      rescue URI::InvalidURIError
        raise ArgumentError, "invalid proxy URL"
      end

      def socks5?
        scheme == "socks5" || scheme == "socks5h"
      end

      def http?
        scheme == "http" || scheme == "https"
      end

      # 展示用地址始终隐藏代理凭据。
      def safe_label
        "#{scheme}://#{host}:#{port}"
      end
    end
  end
end
