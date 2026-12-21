# frozen_string_literal: true

require "digest"
require "json"

module HongLing
  module Models
    # 一次调查的输入种子。原始值经规范化后保存，并记录域名是否由邮箱自动推导而来。
    class Seed
      FIELDS = %i[username domain email phone ic org asn].freeze

      attr_reader :username, :domain, :email, :phone, :ic, :org, :asn, :explicit_domain

      def initialize(username: nil, domain: nil, email: nil, phone: nil, ic: nil, org: nil, asn: nil)
        @username = normalize_or_raise(:username, username) { |value| Services::Canonicalizer.username(value) }
        @email = normalize_or_raise(:email, email) { |value| Services::Canonicalizer.email(value) }
        @explicit_domain = normalize_or_raise(:domain, domain) { |value| Services::Canonicalizer.domain(value) }
        @domain = @explicit_domain || (@email && Services::Canonicalizer.domain(@email.split("@", 2).last))
        @domain_derived = @explicit_domain.nil? && !@domain.nil?
        @phone = normalize_or_raise(:phone, phone) { |value| Services::Canonicalizer.phone(value) }
        @ic = normalize_or_raise(:ic, ic) { |value| Services::Canonicalizer.ic(value) }
        @org = normalize_or_raise(:org, org) { |value| Services::Canonicalizer.org(value) }
        @asn = normalize_or_raise(:asn, asn) { |value| Services::Canonicalizer.asn(value) }
      end

      # 返回普通哈希，便于写入运行记录和 JSON 报告。
      def canonical_h
        {
          "username" => @username,
          "domain" => @domain,
          "email" => @email,
          "phone" => @phone,
          "ic" => @ic,
          "org" => @org,
          "asn" => @asn
        }
      end

      def to_h
        canonical_h.merge(
          "explicit_domain" => @explicit_domain,
          "domain_derived" => @domain_derived,
          "free_mail_domain" => free_mail_domain?
        )
      end

      def self.from_h(hash)
        hash = hash.transform_keys(&:to_s)
        explicit = hash["explicit_domain"]
        # 域名由邮箱推导时，记录中的 explicit_domain 为 nil 且 domain_derived 为 true；
        # 此时不能再把 domain 当作显式种子传回去，否则免费邮箱判断会失效。
        derived_domain = hash["domain_derived"] == true
        new(
          username: hash["username"],
          domain: (explicit.nil? && derived_domain) ? nil : (explicit || hash["domain"]),
          email: hash["email"],
          phone: hash["phone"],
          ic: hash["ic"],
          org: hash["org"],
          asn: hash["asn"]
        )
      end

      def empty?
        FIELDS.all? { |field| public_send(field).nil? }
      end

      def domain_derived?
        @domain_derived
      end

      def free_mail_domain?
        @domain_derived && Services::Canonicalizer.free_mail_domain?(@domain)
      end

      # 用于区分“同一组调查对象”的稳定指纹；大小写差异不产生新的身份。
      def identity_key
        payload = {
          "username" => @username&.downcase,
          "domain" => @explicit_domain,
          "email" => @email,
          "phone" => @phone,
          "ic" => @ic,
          "org" => @org&.downcase,
          "asn" => @asn
        }
        Digest::SHA256.hexdigest(JSON.generate(payload))
      end

      # 以“字段: 值”的列表展示，未填写的字段不会出现。
      def display_pairs
        pairs = {}
        pairs[:username] = @username if @username
        pairs[:domain] = @domain if @domain
        pairs[:domain_derived] = @domain if @domain_derived && @domain
        pairs[:email] = @email if @email
        pairs[:phone] = @phone if @phone
        pairs[:ic] = @ic if @ic
        pairs[:org] = @org if @org
        pairs[:asn] = @asn if @asn
        pairs
      end

      def summary
        display_pairs.map { |key, value| "#{key}=#{value}" }.join(" ")
      end

      private

      def normalize_or_raise(field, raw)
        return nil if raw.nil? || raw.to_s.strip.empty?

        normalized = yield(raw)
        raise InvalidSeedError.new(field: field, value: raw) if normalized.nil?

        normalized
      end
    end
  end
end
