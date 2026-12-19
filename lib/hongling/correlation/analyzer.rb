# frozen_string_literal: true

module HongLing
  module Correlation
    # 从构建好的实体图谱中提炼人类可读的高置信度结论：
    #
    # * identity_clusters：每个 Username 确认到的跨平台 Profile 集合（HAS_PROFILE 边）；
    # * cross_links：档案网站命中种子域名、Gravatar 关联账号、公开邮箱、公司归属、
    #   Twitter 同名账号、仓库描述提及等“身份线索边”，只保留置信度达到阈值且标签属于身份语义的边，
    #   避免把 nameserver、MX、IP 归属等技术边混进调查结论。
    module Analyzer
      IDENTITY_LABELS = %w[
        profile_website public_email seed_email_matches linked_account gravatar_account_domain
        twitter_username same_handle_as_seed affiliated_org homepage repo_description
        gravatar_linked_handle handle_variant
      ].freeze
      MIN_CROSS_LINK_CONFIDENCE = 0.7

      module_function

      def summarize(graph)
        clusters = graph.nodes_by_type("Username").filter_map do |username_node|
          profiles = graph.outgoing(username_node.id, type: "HAS_PROFILE").filter_map do |edge|
            profile = graph.node(edge.dst)
            next unless profile && profile.type == "Profile"

            {
              "platform" => profile.attributes["platform"],
              "title" => profile.label,
              "url" => profile.attributes["url"],
              "confidence" => edge.confidence.to_f.round(3),
              "source" => edge.evidence["source"],
              "edge_label" => edge.label.to_s
            }
          end
          next if profiles.empty?

          {
            "username" => username_node.label,
            "node_id" => username_node.id,
            "profile_count" => profiles.length,
            "profiles" => profiles.sort_by { |profile| [profile["platform"].to_s, profile["url"].to_s] }
          }
        end

        links = graph.edges.values.filter_map do |edge|
          next unless IDENTITY_LABELS.include?(edge.label.to_s)
          next if edge.confidence.to_f < MIN_CROSS_LINK_CONFIDENCE

          source = graph.node(edge.src)
          target = graph.node(edge.dst)
          next unless source && target

          {
            "src" => edge.src, "src_type" => source.type, "src_label" => source.label,
            "dst" => edge.dst, "dst_type" => target.type, "dst_label" => target.label,
            "type" => edge.type, "label" => edge.label, "confidence" => edge.confidence.to_f.round(3),
            "evidence" => edge.evidence
          }
        end

        {
          "identity_clusters" => clusters.sort_by { |cluster| cluster["username"].to_s.downcase },
          "cross_links" => links.sort_by { |link| [-link["confidence"], link["src"].to_s, link["dst"].to_s] }
        }
      end
    end
  end
end
