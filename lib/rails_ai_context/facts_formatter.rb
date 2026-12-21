# frozen_string_literal: true

module RailsAiContext
  # Renders the schema facts summary shared by the rake task (ai:facts) and
  # the standalone CLI (rails-ai-context facts) so both outputs stay in sync.
  class FactsFormatter
    class << self
      include CountPhrase

      # `full_json` is the closing line: where the caller's own commands give
      # the whole payload as JSON, since the binary prints it from inspect and
      # rake's ai:inspect prints a text summary.
      def render(context, full_json:)
        lines = []
        lines << "# #{context[:app_name] || "Rails App"} - Schema Facts"
        lines << "# Generated: #{Time.now.strftime('%Y-%m-%d %H:%M')}"
        lines << ""
        lines.concat(tables_section(context))
        lines.concat(associations_section(context))
        lines.concat(dependencies_section(context))
        lines.concat(architecture_section(context))
        lines << "---"
        lines << full_json
        lines.join("\n")
      end

      private

      def tables_section(context)
        schema = Payload.section(context, :schema)
        return [] unless schema

        tables = Payload.schema_tables(schema)
        lines = [ "## Tables (#{tables.size})" ]
        tables.each do |db, name, meta|
          cols = meta[:columns]&.size || 0
          indexes = meta[:indexes]&.size || 0
          fks = meta[:foreign_keys]&.size || 0
          lines << "- #{name} (#{"#{db}; " if db}#{count_phrase(cols, "col")}, " \
            "#{count_phrase(indexes, "index", plural: "indexes")}, " \
            "#{count_phrase(fks, "FK", plural: "FKs")})"
        end
        lines << ""
        lines
      end

      def associations_section(context)
        models = Payload.models(context)
        return [] if models.empty?

        entries = models.filter_map do |model_name, meta|
          next unless meta.is_a?(Hash) && !meta[:error]

          assocs = meta[:associations] || []
          next if assocs.empty?

          grouped = assocs.group_by { |a| a[:type] }
          parts = grouped.map do |type, list|
            "#{type} #{list.map { |a| Serializers::SectionFacts.association_name(a) }.join(', ')}"
          end
          "- #{model_name}: #{parts.join(' | ')}"
        end

        # "_none_" keeps the section honest instead of a bare dangling header
        entries = [ "_none_" ] if entries.empty?
        [ "## Associations" ] + entries + [ "" ]
      end

      def dependencies_section(context)
        notable = Payload.notable_gems(context).reject { |g| g[:category] == "other" }.first(15)
        return [] if notable.empty?

        lines = [ "## Key Dependencies" ]
        notable.each { |g| lines << "- #{g[:name]} (#{g[:category]})" }
        lines << ""
        lines
      end

      def architecture_section(context)
        conv = Payload.section(context, :conventions)
        return [] unless conv

        arch = conv[:architecture] || []
        return [] if arch.empty?

        lines = [ "## Architecture" ]
        arch.each { |a| lines << "- #{Tools::GetConventions.arch_label(a)}" }
        lines << ""
        lines
      end
    end
  end
end
