# frozen_string_literal: true

module RailsAiContext
  module Tools
    class PerformanceCheck < BaseTool
      tool_name "rails_performance_check"
      description "Static analysis for Rails performance anti-patterns: N+1 query risks, " \
        "missing counter_cache, Model.all in controllers, missing foreign key indexes, " \
        "eager loading candidates. " \
        "Use when: reviewing code for performance, before deploying, or investigating slow pages. " \
        "Key params: model (filter by model), category (filter by issue type), detail level."

      # Each category, once: the payload key it reads, the label the summary
      # counts print, and the heading the detail section prints. The two label
      # sets are spelled separately because they differ in case, and N+1 has no
      # heading here because render_n_plus_one_section writes its own.
      CATEGORIES = {
        "n_plus_one"    => [ :n_plus_one_risks,         "N+1 risks",             nil ],
        "counter_cache" => [ :missing_counter_cache,    "Missing counter_cache", "Missing counter_cache" ],
        "indexes"       => [ :missing_fk_indexes,       "Missing FK indexes",    "Missing FK Indexes" ],
        "model_all"     => [ :model_all_in_controllers, "Model.all in controllers", "Model.all in Controllers" ],
        "eager_load"    => [ :eager_load_candidates,    "Eager load candidates", "Eager Load Candidates" ]
      }.freeze

      input_schema(
        properties: {
          model: {
            type: "string",
            description: "Filter results to a specific model (e.g., 'User', 'Post')"
          },
          category: {
            type: "string",
            enum: CATEGORIES.keys + %w[all],
            description: "Filter by issue category (default: all)"
          },
          detail: RailsAiContext::DetailLevel.schema("Level of detail: summary (counts), standard (issues + suggestions), full (+ the controller, association and column behind each finding outside N+1)")
        }
      )

      guide_row(
        order: 23,
        mcp: "rails_performance_check(model:\"X\")",
        cli_args: "model=X",
        summary: "N+1 risks, missing indexes, Model.all anti-patterns"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(model: nil, category: "all", detail: "standard", server_context: nil)
        fetch_section(:performance, subject: "Performance introspection", unusable_message: "No performance data available. Ensure :performance introspector is enabled.") do |data|
          model = model.to_s.strip if model

          # Validate model exists if specified
          if model && !model.empty?
            models_data = Payload.models(cached_context)
            if models_data.any?
              model_names = models_data.keys.map(&:to_s)
              key = fuzzy_find_key(model_names, model)
              unless key
                return not_found_response("Model", model, model_names,
                  recovery_tool: "Call rails_performance_check() without model filter to see all issues")
              end
              model = key
            end
          end

          lines = [ "# Performance Analysis", "" ]

          kept = CATEGORIES.select { |name, _| category == "all" || category == name }
            .to_h { |name, (key, _, _)| [ name, filter_items(data[key], model) ] }
          filtered_count = kept.values.sum(&:size)

          lines << "**Total issues found:** #{filtered_count}"
          lines << ""
          unchecked = Array(data[:unchecked_databases])
          if unchecked.any?
            said = unchecked.map { |db| "#{db[:name]} (#{[ Payload.named_scope_words(cached_context, db[:name]), db[:reason] ].compact.join(', ')})" }
            lines << "**Not checked:** #{said.join(', ')}"
            lines << ""
          end

          if data[:assumed_key_order]
            lines << "**Assumed:** #{data[:assumed_key_order]}; a foreign key finding on it may name the other key"
            lines << ""
          end

          if RailsAiContext::DetailLevel.summary?(detail)
            kept.each do |name, items|
              label = CATEGORIES[name][1]
              counts = name == "n_plus_one" ? risk_summary_counts(items) : ""
              lines << "- #{label}: #{items.size}#{counts}"
            end
          else
            kept.each do |name, items|
              title = CATEGORIES[name][2]
              lines.concat(title ? render_section(title, items, detail) : render_n_plus_one_section(items))
            end
          end

          if filtered_count == 0
            scoped = []
            scoped << "for #{model}" if model && !model.empty?
            scoped << "in category '#{category}'" if category != "all"

            if scoped.empty? && unchecked.any?
              lines << "No performance issues detected in the databases checked. The ones under Not checked " \
                "were not read and may still have issues."
            elsif scoped.empty?
              lines << "No performance issues detected. Your app looks good!"
            else
              lines << "No issues found #{scoped.join(' ')}. Other categories or models may still have issues - " \
                "call rails_performance_check() without filters for the full report."
            end
          end

          text_response(lines.join("\n"))
        end
      end

      class << self
        private

        def filter_items(items, model_filter)
          return (items || []) unless model_filter && !model_filter.empty?
          return [] unless items&.any?

          filter_lower = model_filter.downcase
          tables = [ model_table(model_filter), filter_lower, model_filter.underscore ].map(&:downcase)
          items.select { |i|
            (i[:model]&.downcase == filter_lower) || tables.include?(i[:table]&.downcase)
          }
        end

        # A missing index finding names only its table. The models section holds
        # the table each model reads (self.table_name, a prefix, a namespace);
        # the name Rails derives is the guess only where it does not.
        def model_table(model_filter)
          Introspectors::TableName.of_model(model_filter, Payload.models(cached_context)).table&.to_s ||
            model_filter.underscore.pluralize
        end

        RISK_ORDER = { "high" => 0, "medium" => 1, "low" => 2 }.freeze
        RISK_BADGES = { "high" => "[HIGH]", "medium" => "[MEDIUM]", "low" => "[low]" }.freeze

        # Both renderers take the rows call already filtered into `kept`, so
        # the total and the sections count the same rows.
        def render_n_plus_one_section(items)
          return [] if items.empty?

          # Sort by risk: high → medium → low
          sorted = items.sort_by.with_index { |item, i| [ RISK_ORDER[item[:risk].to_s] || 99, i ] }

          lines = [ "## N+1 Query Risks (#{sorted.size})#{risk_summary_counts(sorted)}", "" ]

          sorted.each do |item|
            badge = RISK_BADGES[item[:risk].to_s] || ""
            lines << "- #{badge} **#{item[:model] || "Unknown"}**.#{item[:association]}#{call_site(item)}"
            lines << "  #{item[:suggestion]}" if item[:suggestion]
            lines << ""
          end

          lines
        end

        # One association can be at risk in several actions, and those are
        # different findings. Without the call site on the row they read as
        # one line printed twice, and the section count stops adding up. The
        # view is where the loop reads the association.
        def call_site(item)
          return "" unless item[:controller]

          action = item[:action] ? "##{item[:action]}" : ""
          view = item[:view] ? ", in #{item[:view]}" : ""
          " (#{item[:controller]}#{action}#{view})"
        end

        # " (queue database)", and where only another environment configures it, " (queue database, production only)".
        def database_tag(name)
          return "" unless name

          " (#{[ "#{name} database", Payload.named_scope_words(cached_context, name) ].compact.join(", ")})"
        end

        def render_section(title, items, detail)
          return [] if items.empty?

          lines = [ "## #{title} (#{items.size})", "" ]

          items.each do |item|
            lines << "- **#{item[:model] || item[:table] || "Unknown"}**#{database_tag(item[:database])}"
            lines << "  #{item[:suggestion]}" if item[:suggestion]
            if RailsAiContext::DetailLevel.full?(detail)
              lines << "  Controller: #{item[:controller]}" if item[:controller]
              lines << "  Association: #{item[:association]}" if item[:association]
              lines << "  Column: #{item[:column]}" if item[:column]
              lines << "  Associations: #{item[:associations]&.join(', ')}" if item[:associations]
            end
            lines << ""
          end

          lines
        end

        def risk_summary_counts(items)
          return "" unless items&.any? { |i| i[:risk] }
          counts = items.group_by { |i| i[:risk].to_s }
          parts = RISK_ORDER.keys.filter_map { |level| "#{counts[level].size} #{level}" if counts[level] }
          parts.any? ? " (#{parts.join(", ")})" : ""
        end
      end
    end
  end
end
