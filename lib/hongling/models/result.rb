# frozen_string_literal: true

require "digest"
require "json"
require "time"

module HongLing
  module Models
    # 规范化后的单条调查记录。状态机固定为 FOUND、GATED_MANUAL、NOT_FOUND、ERROR、SKIPPED 五种，
    # 所有收集器都必须产出该结构，这样存储、图谱、差异对比和报告只需要面向一种数据形状。
    class Result
      STATUSES = %w[FOUND GATED_MANUAL NOT_FOUND ERROR SKIPPED].freeze
      STATUS_ORDER = STATUSES.each_with_index.to_h.freeze
      # 兼容旧版本落库/导出的内部来源名；对用户呈现统一使用 platform，不再出现上游清单或内部模块名。
      LEGACY_SOURCE_ALIASES = {
        "sherlock" => "platform", "cn_social" => "platform", "chinese_social" => "platform"
      }.freeze
      LEGACY_SUBCATEGORY_ALIASES = {
        "cn_social" => "platform", "chinese_social" => "platform"
      }.freeze
      LEGACY_TAG_ALIASES = {
        "sherlock" => "platform", "cn_social" => "platform", "chinese_social" => "platform"
      }.freeze
      ASSIGNED_ATTRIBUTES = %i[
        run_id status kind source category subcategory platform target_type target_value
        title url profile_url confidence slug snippet evidence dorks tags raw_meta
        first_seen last_seen fingerprint
      ].freeze

      attr_accessor(*ASSIGNED_ATTRIBUTES)

      # 同时接受关键字参数和单个哈希，方便收集器与测试用各自习惯的方式构造记录。
      def initialize(attrs = nil, **kwargs)
        attrs = (attrs || {}).merge(kwargs)
        raw_source = (attrs[:source] || attrs["source"]).to_s
        raw_subcategory = (attrs[:subcategory] || attrs["subcategory"]).to_s
        raw_tags = Array(attrs[:tags] || attrs["tags"]).map(&:to_s)
        legacy_identity = LEGACY_SOURCE_ALIASES.key?(raw_source) ||
                          LEGACY_SUBCATEGORY_ALIASES.key?(raw_subcategory) ||
                          raw_tags.any? { |tag| LEGACY_TAG_ALIASES.key?(tag) }
        attrs[:source] = LEGACY_SOURCE_ALIASES.fetch(raw_source, raw_source)
        attrs[:subcategory] = LEGACY_SUBCATEGORY_ALIASES.fetch(raw_subcategory, raw_subcategory)
        attrs[:tags] = raw_tags.map { |tag| LEGACY_TAG_ALIASES.fetch(tag, tag) }.uniq
        ASSIGNED_ATTRIBUTES.each { |name| public_send("#{name}=", attrs[name] || attrs[name.to_s]) }
        @status = @status.to_s.upcase
        raise ArgumentError, "unknown result status: #{@status.inspect}" unless STATUSES.include?(@status)

        @confidence = (@confidence || 0.0).to_f.clamp(0.0, 1.0)
        @kind = (@kind || "other").to_s
        @source = @source.to_s
        @category = @category.to_s
        @target_type = @target_type.to_s
        @target_value = @target_value.to_s
        @title = @title.to_s
        @url = @url.to_s
        @profile_url = @profile_url.to_s
        @slug = @slug.to_s
        @snippet = @snippet.to_s
        @evidence = normalize_hash(@evidence)
        @raw_meta = normalize_hash(@raw_meta)
        @dorks = normalize_dorks(@dorks)
        @tags = Array(@tags).map(&:to_s).uniq
        @first_seen = normalize_time(@first_seen)
        @last_seen = normalize_time(@last_seen)
        # 旧记录的指纹包含旧来源名；忽略它并重新计算，保证迁移后与同名新扫描结果仍能正确做差异匹配。
        stored_fingerprint = legacy_identity ? nil : (@fingerprint || attrs[:fingerprint] || attrs["fingerprint"])
        @fingerprint = (stored_fingerprint || compute_fingerprint).to_s
      end

      def found?
        @status == "FOUND"
      end

      def gated?
        @status == "GATED_MANUAL"
      end

      def not_found?
        @status == "NOT_FOUND"
      end

      def error?
        @status == "ERROR"
      end

      def skipped?
        @status == "SKIPPED"
      end

      # 已确认或需要人工确认的状态才算“有调查价值的结果”，差异对比与图谱主要关心这两类。
      def actionable?
        found? || gated?
      end

      def primary_link
        return @profile_url if !@profile_url.empty?
        return @url if !@url.empty?

        first_dork = @dorks.first
        first_dork ? first_dork["url"].to_s : ""
      end

      def sort_key
        [
          STATUS_ORDER.fetch(@status, 99),
          @category.to_s,
          @platform.to_s.downcase,
          @source.to_s,
          @target_value.to_s.downcase,
          @title.to_s
        ]
      end

      # 指纹决定“同一条观测”的身份：来源、分类、平台、目标与稳定槽位相同即视为同一条记录。
      # 状态不参与指纹，这样 GATED_MANUAL 升级为 FOUND 时仍沿用同一个观测的 first_seen，
      # 差异对比也能把两次状态关联起来；否定结果没有档案链接，槽位为空，不会被随机查询参数扰动。
      def compute_fingerprint
        slot = @slug
        if slot.empty? && (@status == "FOUND" || @status == "GATED_MANUAL")
          slot = Services::Canonicalizer.normalize_profile_url(@profile_url)
        end
        payload = [
          @source, @category, @platform.to_s.downcase, @target_type, @target_value.downcase, slot
        ]
        Digest::SHA256.hexdigest(JSON.generate(payload))
      end

      def refresh_fingerprint!
        @fingerprint = compute_fingerprint
      end

      def to_h
        {
          "run_id" => @run_id,
          "fingerprint" => @fingerprint,
          "status" => @status,
          "kind" => @kind,
          "source" => @source,
          "category" => @category,
          "subcategory" => @subcategory.to_s.empty? ? nil : @subcategory,
          "platform" => @platform.to_s.empty? ? nil : @platform,
          "target_type" => @target_type,
          "target_value" => @target_value,
          "title" => @title,
          "url" => @url.empty? ? nil : @url,
          "profile_url" => @profile_url.empty? ? nil : @profile_url,
          "confidence" => @confidence.round(3),
          "snippet" => @snippet.empty? ? nil : @snippet,
          "evidence" => @evidence,
          "dorks" => @dorks,
          "tags" => @tags,
          "raw_meta" => @raw_meta,
          "first_seen" => iso(@first_seen),
          "last_seen" => iso(@last_seen)
        }
      end

      # 从 SQLite 行记录恢复对象，JSON 字段在写入时已序列化，这里负责反序列化。
      def self.from_row(row)
        new(
          run_id: row["run_id"],
          fingerprint: row["fingerprint"],
          status: row["status"],
          kind: row["kind"],
          source: row["source"],
          category: row["category"],
          subcategory: row["subcategory"],
          platform: row["platform"],
          target_type: row["target_type"],
          target_value: row["target_value"],
          title: row["title"],
          url: row["url"],
          profile_url: row["profile_url"],
          confidence: row["confidence"],
          slug: row["slug"],
          snippet: row["snippet"],
          evidence: parse_json(row["evidence_json"], {}),
          dorks: parse_json(row["dorks_json"], []),
          tags: parse_json(row["tags_json"], []),
          raw_meta: parse_json(row["raw_meta_json"], {}),
          first_seen: row["first_seen"],
          last_seen: row["last_seen"]
        )
      end

      def dup_for_storage(run_id:, first_seen:, last_seen:)
        copy = self.class.new(**to_h.transform_keys(&:to_sym).merge(
          run_id: run_id, slug: @slug, status: @status, first_seen: first_seen, last_seen: last_seen
        ))
        copy.fingerprint = @fingerprint
        copy
      end

      private

      def normalize_hash(value)
        case value
        when Hash then value.transform_keys(&:to_s)
        else {}
        end
      end

      def normalize_dorks(value)
        Array(value).filter_map do |dork|
          next unless dork.respond_to?(:to_h)

          hash = dork.to_h.transform_keys(&:to_s)
          url = hash["url"].to_s
          next if url.empty?

          {
            "engine" => hash["engine"].to_s.empty? ? "web" : hash["engine"].to_s,
            "label" => hash["label"].to_s,
            "url" => url
          }
        end
      end

      def normalize_time(value)
        case value
        when Time then value.utc
        when String then value.empty? ? nil : Time.parse(value).utc
        else nil
        end
      rescue ArgumentError
        nil
      end

      def iso(time)
        time&.utc&.iso8601
      end

      def self.parse_json(text, fallback)
        return fallback if text.nil? || text.to_s.empty?

        JSON.parse(text)
      rescue JSON::ParserError
        fallback
      end
    end
  end
end
