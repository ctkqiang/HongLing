# frozen_string_literal: true

require "json"

module HongLing
  module Models
    # 实体与关系组成的调查图谱。节点类型与边类型在项目规范中是封闭集合，
    # 具体语义（例如“github 档案”“MX 记录”）放在 label 与 attributes 中，避免图谱模式随平台膨胀。
    class Graph
      NODE_TYPES = %w[Username Profile Domain Subdomain IP ASN Repo Org Phone].freeze
      EDGE_TYPES = %w[HAS_PROFILE RESOLVES_TO HOSTED_IN MENTIONS RELATED_TO].freeze

      Node = Struct.new(:id, :type, :label, :attributes, keyword_init: true) do
        def to_h
          {
            "id" => id,
            "type" => type,
            "label" => label,
            "attributes" => attributes
          }
        end
      end

      Edge = Struct.new(:src, :dst, :type, :label, :confidence, :evidence, keyword_init: true) do
        def to_h
          {
            "src" => src,
            "dst" => dst,
            "type" => type,
            "label" => label.to_s,
            "confidence" => confidence.to_f.round(3),
            "evidence" => evidence
          }
        end
      end

      attr_reader :nodes, :edges

      def initialize(nodes: [], edges: [])
        @nodes = {}
        @edges = {}
        nodes.each do |node|
          node = Node.new(**node.transform_keys(&:to_sym)) if node.is_a?(Hash)
          add_node(id: node.id, type: node.type, label: node.label, attributes: node.attributes)
        end
        edges.each do |edge|
          edge = Edge.new(**edge.transform_keys(&:to_sym)) if edge.is_a?(Hash)
          add_edge(src: edge.src, dst: edge.dst, type: edge.type, label: edge.label,
                   confidence: edge.confidence, evidence: edge.evidence)
        end
      end

      # 节点已存在时合并属性，保留更完整的标签与最早写入的类型。
      def add_node(id:, type:, label: nil, attributes: {})
        id = id.to_s
        type = type.to_s
        raise ArgumentError, "unsupported node type: #{type}" unless NODE_TYPES.include?(type)

        attributes = normalize_legacy_source_attributes(stringify(attributes))
        existing = @nodes[id]
        if existing
          existing.attributes = existing.attributes.merge(attributes)
          existing.label = label.to_s if existing.label.to_s.empty? && !label.to_s.empty?
          return existing
        end

        node = Node.new(id: id, type: type, label: label.to_s.empty? ? id : label.to_s, attributes: attributes)
        @nodes[id] = node
        node
      end

      # 同一对节点之间允许多种 label（例如既有 HAS_PROFILE 又有 RELATED_TO），
      # 因此用 src、dst、type、label 四元组去重；重复添加时保留更高置信度并合并证据。
      def add_edge(src:, dst:, type:, label: "", confidence: 1.0, evidence: {})
        src = src.to_s
        dst = dst.to_s
        type = type.to_s
        label = label.to_s
        raise ArgumentError, "unsupported edge type: #{type}" unless EDGE_TYPES.include?(type)

        return nil if src == dst || src.empty? || dst.empty?

        key = [src, dst, type, label]
        evidence = normalize_legacy_source_attributes(stringify(evidence))
        existing = @edges[key]
        if existing
          existing.confidence = [existing.confidence.to_f, confidence.to_f].max
          existing.evidence = existing.evidence.merge(evidence)
          return existing
        end

        edge = Edge.new(src: src, dst: dst, type: type, label: label, confidence: confidence.to_f,
                        evidence: evidence)
        @edges[key] = edge
        edge
      end

      def node(id)
        @nodes[id.to_s]
      end

      def nodes_by_type(type)
        @nodes.values.select { |node| node.type == type.to_s }
      end

      def edges_from(id)
        @edges.values.select { |edge| edge.src == id.to_s }
      end

      def edges_to(id)
        @edges.values.select { |edge| edge.dst == id.to_s }
      end

      def outgoing(id, type: nil, label: nil)
        edges_from(id).select do |edge|
          (type.nil? || edge.type == type) && (label.nil? || edge.label == label)
        end
      end

      def empty?
        @nodes.empty? && @edges.empty?
      end

      def to_h
        {
          "nodes" => @nodes.values.map(&:to_h),
          "edges" => @edges.values.map(&:to_h)
        }
      end

      def self.from_h(hash)
        hash = hash.transform_keys(&:to_s)
        new(nodes: hash["nodes"] || [], edges: hash["edges"] || [])
      end

      # 生成 Graphviz DOT，供 `hongling graph --format dot` 直接管道给 dot 渲染。
      def to_dot
        colors = {
          "Username" => "#ff4d6d", "Profile" => "#ffc857", "Domain" => "#5eead4", "Subdomain" => "#7dd3fc",
          "IP" => "#c084fc", "ASN" => "#f97316", "Repo" => "#a3e635", "Org" => "#f472b6",
          "Phone" => "#fb7185"
        }
        lines = ["digraph hongling {", "  rankdir=LR;", "  graph [bgcolor=\"#0b0e14\", fontname=\"Helvetica\", fontcolor=\"#e6edf3\"];",
                 "  node [shape=box, style=\"rounded,filled\", fontname=\"Helvetica\", fontsize=10, color=\"#2a3348\", fontcolor=\"#0b0e14\"];",
                 "  edge [fontname=\"Helvetica\", fontsize=9, color=\"#7c8598\", fontcolor=\"#cbd5e1\"];"]
        @nodes.each_value do |node|
          label = "#{node.type}\\n#{escape_dot(node.label)}"
          lines << "  \"#{escape_dot(node.id)}\" [label=\"#{label}\", fillcolor=\"#{colors.fetch(node.type, '#94a3b8')}\"];"
        end
        @edges.each_value do |edge|
          text = [edge.type, edge.label].reject(&:empty?).join(" · ")
          lines << "  \"#{escape_dot(edge.src)}\" -> \"#{escape_dot(edge.dst)}\" [label=\"#{escape_dot(text)}\"];"
        end
        lines << "}"
        lines.join("\n")
      end

      private

      def normalize_legacy_source_attributes(attributes)
        return attributes unless attributes.is_a?(Hash)

        source = attributes["source"].to_s
        mapped = { "sherlock" => "platform", "cn_social" => "platform", "chinese_social" => "platform" }.fetch(source, source)
        mapped == source ? attributes : attributes.merge("source" => mapped)
      end

      def stringify(value)
        case value
        when Hash then value.each_with_object({}) { |(key, item), copy| copy[key.to_s] = stringify(item) }
        when Array then value.map { |item| stringify(item) }
        else value
        end
      end

      def escape_dot(text)
        text.to_s.gsub("\\", "\\\\\\\\").gsub("\"", "\\\"").gsub("\n", "\\n")
      end
    end
  end
end
