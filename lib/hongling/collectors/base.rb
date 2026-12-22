# frozen_string_literal: true

module HongLing
  module Collectors
    # 流水线支持的九个一级分类，包含 OSINT Framework 的七个调查阶段、马来西亚公开记录与公司/员工调查分类。
    CATEGORIES = %w[username domain_dns ip_infra archives public_code email_metadata phone_metadata malaysia company].freeze

    # 收集器执行时共享的只读环境。Env 不持有运行状态，所有运行期累积都在流水线引擎里完成。
    Env = Struct.new(:config, :http, :dns, :scope_guard, :social_manifest, :catalog, :locale, :env, :options,
                     keyword_init: true) do
      def t(key, vars = {})
        I18n.t(locale, key, vars)
      end

      def secret(env_name)
        return nil if env_name.nil? || env_name.to_s.empty?

        value = (self.env || ENV)[env_name.to_s].to_s
        value.empty? ? nil : value
      end
    end

    # 引擎调度的一个工作单元：某个收集器针对一个具体目标（用户名、域名、IP、邮箱、ASN 等）的一次执行。
    Job = Struct.new(:collector, :target_type, :target_value, :phase, :label, :context, keyword_init: true) do
      def key
        "#{collector.name}:#{target_type}:#{target_value}"
      end

      def platform
        collector.respond_to?(:platform_name) && collector.platform_name.to_s != "" ? collector.platform_name : collector.name
      end
    end

    # 所有收集器的抽象基类。
    #
    # 子类需要提供名称、分类、输入类型与 collect 方法；collect 通过 emit 回调输出 Models::Result。
    # 公共字段（source、category、subcategory、platform、target）由 build_result 自动补齐，
    # 收集器只需关注状态判定、证据字段与原始响应元数据。
    class Base
      attr_reader :name, :category, :subcategory, :source, :description_en, :description_zh, :inputs, :platform_name

      def initialize(name:, category:, inputs:, source: nil, subcategory: nil, description_en: nil,
                     description_zh: nil, platform: nil)
        @name = name.to_s
        @category = category.to_s
        raise ArgumentError, "unknown collector category: #{@category}" unless CATEGORIES.include?(@category)

        @inputs = Array(inputs).map(&:to_sym)
        @subcategory = subcategory&.to_s
        @source = (source || @name).to_s
        @description_en = description_en.to_s
        @description_zh = description_zh.to_s
        @platform_name = platform
      end

      def description(locale = "en")
        locale.to_s == "zh" && !@description_zh.empty? ? @description_zh : @description_en
      end

      def accepts?(input_type)
        @inputs.include?(input_type.to_sym)
      end

      def cn_social?
        @subcategory == "cn_social"
      end

      # 收集器的核心方法，必须在子类中实现。
      def collect(_env, _target, _emit)
        raise NotImplementedError, "#{self.class} must implement #collect"
      end

      protected

      # 用收集器自身的字段填充结果默认值，并合并调用方给出的覆盖项。
      def build_result(target, **attrs)
        defaults = {
          status: "FOUND",
          source: @source,
          category: @category,
          subcategory: @subcategory,
          platform: @platform_name,
          target_type: target[:type].to_s,
          target_value: target[:value].to_s
        }
        Models::Result.new(**defaults.merge(attrs))
      end

      # 把任意异常转换成 ERROR 结果，保留异常类型与消息，便于人工排查与差异对比。
      def error_result(target, error, **attrs)
        evidence = {
          "error_class" => error.class.name,
          "error" => error.respond_to?(:message) ? error.message : error.to_s
        }
        evidence["offline_cache_miss"] = true if error.is_a?(OfflineCacheMissError)
        build_result(
          target,
          status: "ERROR",
          kind: attrs.delete(:kind) || "other",
          title: attrs.delete(:title) || "#{@name} error",
          confidence: 0.0,
          evidence: evidence.merge(attrs.delete(:evidence) || {}),
          raw_meta: { "probe_performed" => attrs.delete(:probe_performed) || false }.merge(attrs.delete(:raw_meta) || {}),
          **attrs
        )
      end

      # 生成 GATED_MANUAL 结果：这不是确认发现，而是给人工调查员的可点击入口。
      def gated_result(target, kind: "manual", title: nil, url: nil, profile_url: nil, confidence: 0.3,
                       reason: nil, evidence: {}, dorks: [], tags: [], raw_meta: {})
        build_result(
          target,
          status: "GATED_MANUAL",
          kind: kind,
          title: title || "#{@name} manual verification",
          url: url,
          profile_url: profile_url,
          confidence: confidence,
          evidence: { "gate_reason" => reason, "manual_verification" => true }.compact.merge(evidence),
          dorks: dorks,
          tags: tags,
          # 如果 raw_meta 里带有 request_url，说明本次门禁判断来自真实 HTTP 响应；
          # 仅生成链接、未发起请求的结果才标记 probe_performed=false。
          raw_meta: {
            "gate_reason" => reason,
            "probe_performed" => raw_meta.key?("probe_performed") ? raw_meta["probe_performed"] : raw_meta.key?("request_url")
          }.compact.merge(raw_meta)
        )
      end
    end
  end
end
