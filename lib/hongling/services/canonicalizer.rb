# frozen_string_literal: true

require "ipaddr"
require "uri"

module HongLing
  module Services
    # 把用户输入整理成稳定、可比较、可安全放进 URL 的规范形式。
    # 这里刻意不依赖外部公共后缀库，而是内置常见多级后缀，保证离线与跨平台行为一致。
    module Canonicalizer
      DOMAIN_LABEL = /\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/
      MULTI_LEVEL_SUFFIXES = %w[
        co.uk org.uk ac.uk gov.uk me.uk com.cn net.cn org.cn gov.cn edu.cn ac.cn
        com.hk org.hk edu.hk gov.hk com.tw org.tw edu.tw gov.tw com.au net.au org.au
        co.jp ne.jp or.jp ac.jp go.jp co.kr or.kr go.kr com.sg com.my com.br com.mx
        com.ar com.tr co.in net.in org.in co.nz co.za com.ua com.ru
      ].freeze

      FREE_MAIL_DOMAINS = %w[
        gmail.com googlemail.com outlook.com hotmail.com live.com msn.com yahoo.com
        icloud.com me.com mac.com proton.me protonmail.com pm.me gmx.com gmx.net
        mail.com zoho.com yandex.com yandex.ru qq.com foxmail.com 163.com 126.com
        yeah.net sina.com sina.cn sohu.com aliyun.com 139.com 189.cn 21cn.com
        tom.com hey.com fastmail.com tutanota.com
      ].freeze

      module_function

      # 将 URL、带路径的域名或普通域名统一成小写根主机名。
      # 通配符前缀会被去掉，末尾的点也会清理，非法标签返回 nil。
      def domain(value)
        text = value.to_s.strip
        return nil if text.empty?

        host = if text.include?("://")
                 begin
                   URI.parse(text).host
                 rescue URI::InvalidURIError
                   nil
                 end
               else
                 text.split(%r{[/?#]}, 2).first
               end
        host = host.to_s.strip.downcase
        host = host.sub(/\A\*\./, "").sub(/\.\z/, "")
        return nil if host.empty? || host.length > 253
        return nil if host.include?(":") || host.include?(" ") || host.include?("@")

        labels = host.split(".")
        return nil if labels.length < 2
        return nil unless labels.all? { |label| label.match?(DOMAIN_LABEL) }

        host
      end

      # 提取可注册域名（例如 www.example.co.uk 得到 example.co.uk）。
      # 这一步只用于范围匹配与归属判断，不追求覆盖全部公共后缀，遇到未知后缀退回最后两段。
      def root_domain(host)
        normalized = domain(host)
        return nil unless normalized

        labels = normalized.split(".")
        return normalized if labels.length <= 2

        last_two = labels.last(2).join(".")
        return labels.last(3).join(".") if MULTI_LEVEL_SUFFIXES.include?(last_two)

        labels.last(2).join(".")
      end

      # 判断主机是否命中某个域名条目，子域名会随根域一起命中。
      def domain_matches?(host, entry)
        normalized_host = domain(host)
        normalized_entry = domain(entry)
        return false unless normalized_host && normalized_entry

        normalized_host == normalized_entry || normalized_host.end_with?(".#{normalized_entry}")
      end

      # 用户名允许中英文、数字及常见连接符，去掉最前面的 @；出现路径或控制字符时视为非法。
      def username(value)
        text = value.to_s.strip.sub(/\A@/, "")
        return nil if text.empty? || text.length > 80

        # 部分平台清单允许用 {?} 表示分隔符占位（会展开成 _、-、.），它虽然是问号但不是路径/查询注入，
        # 校验时先替换成普通字符，再拒绝任何其他空白、路径分隔符或裸问号。
        candidate = text.gsub("{?}", "_")
        return nil if candidate.match?(%r{[\s/\\?#%]}) || candidate.match?(/[[:cntrl:]]/)

        text
      end

      # 邮箱统一小写，保留原始本地部分语义时会由调用方另行记录；这里只做合法性校验。
      def email(value)
        text = value.to_s.strip.sub(/\Amailto:/i, "").downcase
        return nil if text.empty? || text.length > 254

        local, host = text.split("@", 2)
        return nil if local.nil? || local.empty? || host.nil? || host.include?("@")
        return nil unless local.match?(/\A[a-z0-9.!#$%&'*+\/=?^_`{|}~-]+\z/)
        return nil if domain(host).nil?

        "#{local}@#{host}"
      end

      # ASN 支持纯数字或 AS 前缀，统一存成 AS 加数字的大写形式。
      def asn(value)
        text = value.to_s.strip.upcase
        return nil if text.empty?

        match = text.match(/\A(?:AS)?\s*(\d{1,10})\z/)
        return nil unless match

        number = match[1].to_i
        return nil if number <= 0

        "AS#{number}"
      end

      # 电话号码统一成 E.164（例如 +8613800138000）；支持中国大陆手机/座机与国际号码。
      def phone(value)
        Services::PhoneNumber.normalize(value)
      end

      # 马来西亚 MyKad/IC 号码：去掉常见分隔符后必须是 12 位数字。
      def ic(value)
        digits = value.to_s.gsub(/[^0-9]/, "")
        digits.length == 12 ? digits : nil
      end

      # 机构名只做空白折叠和长度限制，保留原始大小写便于展示。
      def org(value)
        text = value.to_s.strip.gsub(/\s+/, " ")
        return nil if text.empty? || text.length > 160

        text
      end

      # 判断字符串是否为合法 IP 地址。
      def ip?(value)
        IPAddr.new(value.to_s.strip)
        true
      rescue IPAddr::InvalidAddressError
        false
      end

      # 只有可公开路由的单播地址才会进入被动 IP 情报阶段，避免对回环、私网和保留段发起查询。
      def public_ip?(value)
        address = IPAddr.new(value.to_s.strip)
        return false if address.loopback? || address.private? || address.link_local?
        return false if address.to_i.zero?

        if address.ipv4?
          # 组播、100.64.0.0/10 运营商级 NAT、协议保留与文档网段都不属于可调查的公网资产。
          reserved = %w[100.64.0.0/10 192.0.0.0/24 192.0.2.0/24 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4 255.255.255.255/32]
          return false if reserved.any? { |cidr| IPAddr.new(cidr).include?(address) }
        else
          reserved = %w[2001:db8::/32 fc00::/7 ff00::/8]
          return false if reserved.any? { |cidr| IPAddr.new(cidr).include?(address) }
        end

        true
      rescue IPAddr::InvalidAddressError
        false
      end

      # 免费邮箱域名不适合作为企业域名继续做 DNS、WHOIS 或归档扩展。
      def free_mail_domain?(host)
        normalized = domain(host)
        return false unless normalized

        FREE_MAIL_DOMAINS.include?(normalized) || FREE_MAIL_DOMAINS.include?(root_domain(normalized))
      end

      # 返回用于展示的短主机名，去掉协议、路径和端口。
      def host_of(url)
        URI.parse(url.to_s).host&.downcase
      rescue URI::InvalidURIError
        nil
      end

      # 规范化档案链接用于节点去重：主机小写、去掉片段、去掉末尾斜杠，保留路径与必要查询参数。
      def normalize_profile_url(url)
        text = url.to_s.strip
        return "" if text.empty?

        uri = URI.parse(text)
        return text unless uri.is_a?(URI::HTTP)

        uri.scheme = uri.scheme.downcase
        # 去掉开头的 www.，让平台清单里的 www.github.com/blue 与 API 返回的 github.com/blue
        # 指向同一个 Profile 节点，避免跨来源重复建档。
        uri.host = uri.host.downcase.sub(/\Awww\./, "")
        uri.fragment = nil
        if uri.query
          kept = uri.query.split("&").reject { |pair| pair.start_with?("utm_") }
          uri.query = kept.empty? ? nil : kept.join("&")
        end
        uri.port = nil if (uri.scheme == "http" && uri.port == 80) || (uri.scheme == "https" && uri.port == 443)
        normalized = uri.to_s.sub(%r{/\z}, "")
        normalized
      rescue URI::InvalidURIError
        text
      end
    end
  end
end
