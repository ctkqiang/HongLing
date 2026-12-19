# frozen_string_literal: true

require "json"

module HongLing
  module Store
    # 实体关系图仓库。每次运行保存一份完整的节点与边快照，加载时还原成 Models::Graph。
    class GraphRepository
      def initialize(database)
        @db = database
      end

      def save(run_id, graph, stamp: Time.now.utc)
        iso = stamp.utc.iso8601
        @db.transaction do
          @db.execute("DELETE FROM edges WHERE run_id = ?", [run_id.to_s])
          @db.execute("DELETE FROM nodes WHERE run_id = ?", [run_id.to_s])
          graph.nodes.each_value do |node|
            @db.execute(
              <<~SQL,
                INSERT INTO nodes (run_id, node_id, type, label, attributes_json, first_seen, last_seen)
                VALUES (?, ?, ?, ?, ?, ?, ?)
              SQL
              [run_id.to_s, node.id, node.type, node.label, JSON.generate(node.attributes), iso, iso]
            )
          end
          graph.edges.each_value do |edge|
            @db.execute(
              <<~SQL,
                INSERT INTO edges (run_id, src, dst, type, label, confidence, evidence_json)
                VALUES (?, ?, ?, ?, ?, ?, ?)
              SQL
              [run_id.to_s, edge.src, edge.dst, edge.type, edge.label.to_s, edge.confidence.to_f, JSON.generate(edge.evidence)]
            )
          end
        end
        graph
      end

      def load(run_id)
        nodes = @db.query("SELECT * FROM nodes WHERE run_id = ? ORDER BY type, node_id", [run_id.to_s]).map do |row|
          {
            "id" => row["node_id"],
            "type" => row["type"],
            "label" => row["label"],
            "attributes" => parse_json(row["attributes_json"], {})
          }
        end
        edges = @db.query("SELECT * FROM edges WHERE run_id = ? ORDER BY id", [run_id.to_s]).map do |row|
          {
            "src" => row["src"],
            "dst" => row["dst"],
            "type" => row["type"],
            "label" => row["label"],
            "confidence" => row["confidence"].to_f,
            "evidence" => parse_json(row["evidence_json"], {})
          }
        end
        Models::Graph.new(nodes: nodes, edges: edges)
      end

      def exists?(run_id)
        @db.scalar("SELECT COUNT(*) FROM nodes WHERE run_id = ?", [run_id.to_s]).to_i.positive?
      end

      def delete_all
        @db.transaction do
          @db.execute("DELETE FROM edges")
          @db.execute("DELETE FROM nodes")
        end
      end

      private

      def parse_json(text, fallback)
        return fallback if text.nil? || text.to_s.empty?

        JSON.parse(text)
      rescue JSON::ParserError
        fallback
      end
    end
  end
end
