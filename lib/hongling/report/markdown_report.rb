# frozen_string_literal: true

require "time"

module HongLing
  module Report
    # 中文/英文 Markdown 调查简报。标题与说明跟随运行语言，状态名、字段名与枚举值保持英文规范值，
    # 方便机器解析与跨语言协作。简报突出“自上次运行以来的新增发现”、高置信度关联、
    # 待人工核验队列（含完整可点击 dork）以及 OSINT Framework 的下一步工具线索。
    class MarkdownReport
      def initialize(outcome, catalog: nil, generated_at: Time.now.utc)
        @outcome = outcome
        @run = outcome.run
        @catalog = catalog
        @generated_at = generated_at.utc
        @lang = @run.locale.to_s
      end

      def render
        @lines = []
        lines << "# #{t('report.title')} · `#{@run.id}`"
        lines << ""
        lines.concat(metadata_table)
        lines << ""
        lines.concat(summary_section)
        lines << ""
        lines.concat(new_findings_section)
        lines << ""
        lines.concat(correlations_section)
        lines << ""
        lines.concat(results_section)
        lines << ""
        lines.concat(recent_posts_section)
        lines << ""
        lines.concat(graph_section)
        lines << ""
        lines.concat(next_steps_section)
        lines << ""
        lines.concat(compliance_section)
        lines << ""
        lines << "_#{t('report.footer', version: HongLing::VERSION)}_"
        lines << ""
        lines.join("\n")
      end

      private

      attr_reader :lines, :outcome, :run, :catalog

      def t(key, vars = {})
        I18n.t(@lang, key, vars)
      end

      def metadata_table
        scope = (run.options["scope"] || {})
        previous = run.previous_run_id ? "`#{run.previous_run_id}`" : t("report.baseline")
        rows = [
          [t("report.generated"), @generated_at.iso8601],
          [t("report.run_id"), "`#{run.id}`"],
          [t("report.status"), "`#{run.status}`"],
          [t("report.locale"), "`#{run.locale}`"],
          [t("report.seeds"), run.seed_summary.empty? ? "—" : "`#{run.seed_summary}`"],
          [t("report.categories"), run.categories.map { |category| "`#{category}`" }.join(", ")],
          [t("report.duration"), format("%.2fs", run.duration_seconds.to_f)],
          [t("report.previous_run"), previous],
          [t("report.scope"), scope_line(scope)]
        ]
        table(["", ""], rows)
      end

      def scope_line(scope)
        return "—" if scope.empty?

        t(
          "report.scope_summary",
          allow: list_value(scope["allow_domains"]), deny: list_value(scope["deny_domains"]),
          excluded: list_value(scope["excluded_saas_domains"]), usernames: list_value(scope["allow_usernames"]),
          deny_users: list_value(scope["deny_usernames"]), allow_asns: list_value(scope["allow_asns"]),
          deny_asns: list_value(scope["deny_asns"])
        )
      end

      def list_value(value)
        items = Array(value)
        items.empty? ? "∅" : items.join(",")
      end

      def summary_section
        counts = outcome.counts
        diff = outcome.diff
        new_found = diff.baseline? ? 0 : diff.new_findings.count(&:found?) + diff.upgraded.length
        new_gated = diff.baseline? ? 0 : diff.new_findings.count(&:gated?)
        rows = [
          ["FOUND", counts["found"], new_found],
          ["GATED_MANUAL", counts["gated_manual"], new_gated],
          ["NOT_FOUND", counts["not_found"], 0],
          ["ERROR", counts["error"], 0],
          ["SKIPPED", counts["skipped"], 0],
          ["**#{t('terminal.total')}**", "**#{counts['total']}**", "**#{diff.new_count}**"]
        ]
        out = ["## #{t('report.summary')}", ""]
        out.concat(table([t("report.col.status"), t("report.col.count"), t("report.col.new")], rows, align: [:left, :right, :right]))
        out
      end

      def new_findings_section
        diff = outcome.diff
        out = ["## #{t('report.section.new')}", ""]
        if diff.baseline?
          out << t("report.no_previous")
          return out
        end
        previous_line = "**#{t('diff.base', run_id: diff.previous_run_id)}**"
        out << previous_line
        out << ""
        if diff.new_findings.empty? && diff.upgraded.empty?
          out << t("report.no_new")
        else
          unless diff.new_findings.empty?
            rows = diff.new_findings.map do |result|
              [status_cell(result.status), platform_cell(result), code(result.target_value), md_cell(result.title), result_link(result)]
            end
            out.concat(table([t("report.col.status"), t("report.col.source"), t("report.col.target"), t("report.col.title"), t("report.col.link")], rows))
            out << ""
          end
          unless diff.upgraded.empty?
            out << "### #{t('report.section.upgraded')}"
            out << ""
            rows = diff.upgraded.map do |entry|
              result = entry[:result]
              [status_cell("GATED_MANUAL → FOUND"), platform_cell(result), code(result.target_value), md_cell(result.title), result_link(result)]
            end
            out.concat(table([t("report.col.status"), t("report.col.source"), t("report.col.target"), t("report.col.title"), t("report.col.link")], rows))
            out << ""
          end
        end
        unless diff.downgraded.empty?
          out << "### #{t('report.section.downgraded')}"
          out << ""
          rows = diff.downgraded.map do |entry|
            prev = entry[:previous]
            [status_cell(prev.status), platform_cell(prev), code(prev.target_value), md_cell(prev.title), "`#{entry[:current_status]}`"]
          end
          out.concat(table([t("report.col.status"), t("report.col.source"), t("report.col.target"), t("report.col.title"), t("report.col.current")], rows))
        end
        out.pop while out.last == ""
        out
      end

      def correlations_section
        data = outcome.correlations || {}
        clusters = data["identity_clusters"] || []
        links = data["cross_links"] || []
        out = ["## #{t('report.section.correlations')}", "", "### #{t('report.section.identity_clusters')}", ""]
        if clusters.empty?
          out << t("report.no_identity_clusters")
        else
          clusters.each do |cluster|
            out << "- #{t('report.cluster_line', username: cluster['username'], count: cluster['profile_count'] || cluster['profiles'].length)}"
            cluster["profiles"].each do |profile|
              url = profile["url"].to_s
              title = profile["title"].to_s.empty? ? (profile["platform"] || url) : profile["title"]
              confidence = (profile["confidence"].to_f * 100).round
              out << "  " + t("report.cluster_profile", platform: profile["platform"], title: title, url: url, confidence: confidence)
            end
          end
        end
        out << ""
        out << "### #{t('report.section.cross_links')}"
        out << ""
        if links.empty?
          out << t("report.no_cross_links")
        else
          rows = links.map do |link|
            [
              "#{md_cell(link['src_label'])} `#{link['src_type']}`",
              "`#{link['type']}` · `#{link['label']}`",
              "#{md_cell(link['dst_label'])} `#{link['dst_type']}`",
              format("%.2f", link["confidence"].to_f)
            ]
          end
          out.concat(table([t("report.col.source"), t("report.col.kind"), t("report.col.target"), t("report.col.confidence")], rows, align: [:left, :left, :left, :right]))
        end
        out
      end

      def results_section
        out = ["## #{t('report.section.results')}", ""]
        grouped = outcome.results.group_by(&:status)
        out << "### FOUND (#{grouped.fetch('FOUND', []).length})"
        out << ""
        found = grouped.fetch("FOUND", [])
        if found.empty?
          out << "—"
        else
          rows = found.map do |result|
            [platform_cell(result), "`#{result.kind}`", code(result.target_value), md_cell(result.title), format("%.2f", result.confidence), result_link(result)]
          end
          out.concat(table([t("report.col.source"), t("report.col.kind"), t("report.col.target"), t("report.col.title"), t("report.col.confidence"), t("report.col.link")], rows, align: [:left, :left, :left, :left, :right, :left]))
        end
        out << ""

        gated = grouped.fetch("GATED_MANUAL", [])
        out << "### GATED_MANUAL (#{gated.length})"
        out << ""
        if gated.empty?
          out << t("report.manual.none")
        else
          rows = gated.map do |result|
            [
              platform_cell(result), code(result.target_value), md_cell(result.title),
              code(result.evidence["gate_reason"] || "manual_verification"), gated_links(result)
            ]
          end
          out.concat(table([t("report.col.source"), t("report.col.target"), t("report.col.title"), t("report.col.reason"), t("report.col.manual")], rows))
        end
        out << ""

        errors = grouped.fetch("ERROR", [])
        unless errors.empty?
          out << "### ERROR (#{errors.length})"
          out << ""
          rows = errors.map do |result|
            [platform_cell(result), code(result.target_value), md_cell(result.title), md_cell(result.evidence["error"].to_s[0, 180])]
          end
          out.concat(table([t("report.col.source"), t("report.col.target"), t("report.col.title"), t("report.col.error")], rows))
          out << ""
        end

        skipped = grouped.fetch("SKIPPED", [])
        unless skipped.empty?
          out << "### SKIPPED (#{skipped.length})"
          out << ""
          names = skipped.map { |result| "#{result.platform.empty? ? result.source : result.platform}(#{result.target_value})" }
          out << t("report.skipped", count: skipped.length, names: names.join(", "))
          out << ""
        end

        negatives = grouped.fetch("NOT_FOUND", [])
        out << "### NOT_FOUND (#{negatives.length})"
        out << ""
        if negatives.empty?
          out << "—"
        else
          names = negatives.map { |result| "#{result.platform.empty? ? result.source : result.platform}(#{result.target_value})" }
          out << t("report.not_found", count: negatives.length, names: names.join(", "))
        end
        out.pop while out.last == ""
        out
      end

      # 汇总已确认社交档案的最近公开动态（每个平台最多 5 条），按结果顺序展示标题、日期、链接与摘要。
      def recent_posts_section
        out = ["## #{t('report.section.recent_posts')}", ""]
        entries = outcome.results.select(&:found?).filter_map do |result|
          posts = Services::RecentPosts.for_result(result)
          [result, posts] unless posts.empty?
        end
        if entries.empty?
          out << t("report.no_recent_posts")
          return out
        end

        entries.each do |result, posts|
          platform = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
          label = platform.empty? ? result.target_value.to_s : "#{platform} · #{result.target_value}"
          out << "### #{md_cell(label)}"
          out << ""
          posts.each_with_index do |post, index|
            title = post["title"].to_s.empty? ? post["summary"].to_s[0, 80] : post["title"].to_s
            link = post["url"].to_s.empty? ? md_cell(title) : md_link(title, post["url"])
            meta = [post["published_at"].to_s[0, 10], post["type"].to_s].reject(&:empty?)
            line = "#{index + 1}. #{link}"
            line += " `#{meta.join(' · ')}`" unless meta.empty?
            summary = post["summary"].to_s.strip
            line += " — #{md_cell(summary)}" unless summary.empty? || summary == post["title"].to_s
            out << line
          end
          out << ""
        end
        out.pop while out.last == ""
        out
      end

      def graph_section
        graph = outcome.graph
        nodes_by_type = graph.nodes.values.group_by(&:type).transform_values(&:length)
        edges_by_type = graph.edges.values.group_by(&:type).transform_values(&:length)
        out = ["## #{t('report.section.graph')}", ""]
        out << "- #{t('report.graph_summary', nodes: graph.nodes.size, edges: graph.edges.size, types: nodes_by_type.keys.sort.join(', '))}"
        out << "- #{t('report.node_counts', types: format_counts(nodes_by_type))}" unless nodes_by_type.empty?
        out << "- #{t('report.edge_counts', types: format_counts(edges_by_type))}" unless edges_by_type.empty?
        out << ""
        out << "```text"
        graph.edges.each_value do |edge|
          out << "#{edge.src} -[#{edge.type}#{edge.label.empty? ? '' : ":#{edge.label}"}]-> #{edge.dst}"
        end
        out << "```" unless graph.edges.empty?
        out
      end

      def next_steps_section
        steps = catalog ? catalog.next_steps_for(outcome.categories, limit: 5) : []
        out = ["## #{t('report.section.next_steps')}", ""]
        if steps.empty?
          out << "—"
          return out
        end
        steps.each do |entry|
          out << "### #{t('report.next_steps_category', category: entry['category'], count: entry['total'], shown: entry['tools'].length)}"
          out << ""
          entry["tools"].each do |tool|
            description = tool["description"].to_s.gsub(/\s+/, " ").strip
            description = " — #{description[0, 170]}" unless description.empty?
            out << "- [#{md_cell(tool['name'])}](#{tool['url']}) #{md_cell(description)}"
          end
          out << ""
        end
        out.pop while out.last == ""
        out
      end

      def compliance_section
        out = ["## #{t('report.section.compliance')}", ""]
        out << t("report.compliance.body")
        out
      end

      def format_counts(map)
        map.sort_by { |type, _count| type }.map { |type, count| "#{type}=#{count}" }.join(" · ")
      end

      def platform_cell(result)
        base = result.platform.to_s.empty? ? result.source.to_s : result.platform.to_s
        source = result.source.to_s
        source.empty? || source == base || source == "platform" ? md_cell(base) : "#{md_cell(base)} (`#{source}`)"
      end

      def status_cell(status)
        "`#{status}`"
      end

      def code(text)
        "`#{text.to_s.gsub('`', 'ˋ').gsub('|', '\\|')}`"
      end

      def md_cell(text)
        text.to_s.gsub("|", "\\|").gsub("\n", " ").strip
      end

      def md_link(label, url)
        return "—" if url.nil? || url.to_s.empty?

        "[#{md_cell(label)}](#{url.to_s.gsub(' ', '%20').gsub('(', '%28').gsub(')', '%29')})"
      end

      def result_link(result)
        if !result.profile_url.to_s.empty?
          md_link("Open", result.profile_url)
        elsif !result.url.to_s.empty?
          md_link("Open", result.url)
        else
          "—"
        end
      end

      def gated_links(result)
        links = []
        links << md_link(t("report.col.link"), result.profile_url) unless result.profile_url.to_s.empty?
        result.dorks.each do |dork|
          label = dork["label"].to_s.empty? ? dork["engine"].to_s : dork["label"].to_s
          links << md_link(label, dork["url"])
        end
        links.empty? ? "—" : links.join(" · ")
      end

      def table(headers, rows, align: [])
        widths = headers.each_with_index.map do |header, index|
          cells = [header] + rows.map { |row| row[index].to_s }
          cells.map { |cell| plain_width(cell) }.max
        end
        out = []
        out << "| #{headers.each_with_index.map { |header, index| align_cell(header.to_s, widths[index], align[index]) }.join(' | ')} |"
        out << "| #{widths.map { |width| align == :right ? "#{'-' * [width, 3].max}:" : ":#{'-' * [width + 1, 3].max}" }.join(' | ')} |"
        rows.each do |row|
          cells = headers.each_index.map do |index|
            align_cell(row[index].to_s, widths[index], align[index])
          end
          out << "| #{cells.join(' | ')} |"
        end
        out
      end

      def plain_width(text)
        text.to_s.gsub(/\e\[[0-9;]*m/, "").length
      end

      def align_cell(text, width, align)
        return text unless align == :right

        padding = width - plain_width(text)
        padding.positive? ? "#{' ' * padding}#{text}" : text
      end
    end
  end
end
