# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetCallbacks < BaseTool
      tool_name "rails_get_callbacks"
      description "Get ActiveRecord model callbacks grouped by type, in Rails event order: before/after/around for validation, save, create, update, destroy. " \
        "Use when: understanding side effects, debugging callback chains, or checking what happens on save/create/destroy. " \
        "Specify model:\"User\" for one model's callbacks. detail:\"full\" includes callback method source code. " \
        "The list is what the model, its base classes and its concerns declare, and within one type the order is the order Rails runs them, " \
        "a before_ or around_ callback with prepend: true first, and after_commit in the order the app's setting gives. " \
        "With the app booted it also lists what the model's callback chains hold that no source line declares, " \
        "tagged with the gem that added it or as read from the running app; Rails' own callbacks are left out."

      # `after_create_commit :x` and `after_commit :y, on: :create` run at the
      # same point and keep their own declared spellings, so the two sit
      # together here. A key this list does not name sorts to the end, which
      # put one Rails event's second spelling below after_rollback.
      CALLBACK_EXECUTION_ORDER = %w[
        before_validation
        after_validation
        before_save
        around_save
        before_create
        around_create
        after_create
        before_update
        around_update
        after_update
        after_save
        before_destroy
        around_destroy
        after_destroy
        after_commit
        after_create_commit
        after_commit_on_create
        after_update_commit
        after_commit_on_update
        after_destroy_commit
        after_commit_on_destroy
        after_save_commit
        after_rollback
        after_touch
        after_find
        after_initialize
      ].freeze

      input_schema(
        properties: {
          model: {
            type: "string",
            description: "Model class name (e.g. 'User', 'Post'). Omit to see all models with their callbacks."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level. summary: model names + callback counts. standard: callbacks by type in Rails event order (default). full: callbacks with method source code.")
        }
      )

      guide_row(
        order: 13,
        mcp: "rails_get_callbacks(model:\"X\")",
        cli_args: "model=X",
        summary: "Callbacks by type in Rails event order, with source"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(model: nil, detail: "standard", server_context: nil)
        fetch_section(:models, subject: "Model introspection") do |models|
          # Every read of the shared cache deep-copies the whole payload, so
          # the listing reads it once and hands the copy down.
          ctx = cached_context

          # Specific model - show callbacks by type
          if model
            key = fuzzy_find_key(models.keys, model) || model
            data = models[key]
            unless data
              return not_found_response("Model", model, models.keys.sort,
                recovery_tool: "Call rails_get_callbacks(detail:\"summary\") to see all models with callbacks")
            end
            return error_response("Error inspecting #{key}: #{data[:error]}") if data[:error]

            return text_response(format_model_callbacks(key, data, detail, ctx))
          end

          # List all models with callbacks
          list_all_callbacks(models, detail, ctx)
        end
      end

      private_class_method def self.format_model_callbacks(name, data, detail, ctx)
        callbacks = data[:callbacks] || {}
        association_lines = association_callback_lines(data)
        if callbacks.empty? && association_lines.empty?
          hint = next_hint(pointer("rails_get_model_details", %(model:"#{name}"), "for full model detail."))
          unread = RailsAiContext.static_tier? ? NegativeClaim.clause(NegativeClaim.macros(data), "a macro may add callbacks") : ""
          return [ "# #{name}", "No callbacks defined#{unread}.", hint ].compact.join("\n\n")
        end

        lines = [ "# #{name} - Callbacks", "" ]
        if callbacks.empty?
          lines << "No record callbacks defined."
          lines.concat(association_section(association_lines))
          add_next_hint(lines, pointer("rails_get_model_details", %(model:"#{name}"), "for associations and validations"))
          return lines.join("\n")
        end

        # Organize callbacks by type, in Rails event order
        ordered = order_callbacks(callbacks)

        if RailsAiContext::DetailLevel.full?(detail)
          # Show callback source code
          lines << "_Callbacks by type, in Rails event order, with source code:_"
          lines << ""

          ordered.each do |type, methods|
            lines << "## #{callback_type_label(type)}"
            methods.each_with_index do |method_name, index|
              origin = callback_origin(data, type, index)
              condition = callback_condition_tail(callback_conditions(data, type, index))
              source = callback_source(name, method_name, data, ctx, type, index) unless origin
              if source
                lines << "### #{callback_target(method_name)}#{condition} (#{source_location(source)})"
                lines.concat(source_block(source)) << ""
              else
                lines << "- `#{callback_target(method_name)}`#{condition}#{origin_place(origin, method_name)}#{Serializers::SectionFacts.origin_tag(origin)}"
              end
            end
          end
        else
          # Standard: show callbacks by type
          lines << "_Callbacks by type, in Rails event order:_"
          lines << ""

          ordered.each do |type, methods|
            lines << "- **#{callback_type_label(type)}** → #{format_targets(methods, data, type)}"
          end
        end

        note = commit_order_note([ name ]) if data[:commit_order_unread]
        lines << "" << note if note
        built = built_names_note(callbacks.values)
        lines << "" << built if built

        # Which concern declared what. The callbacks themselves are already in
        # the execution-order list above, with their bodies at detail:full, so
        # repeating either here prints the same declaration twice.
        concern_callbacks = find_concern_callbacks(data)
        if concern_callbacks.any?
          lines << "" << "## From Concerns"
          concern_callbacks.each do |concern_name, entries|
            # Semicolons, because a declaration can carry its own comma-joined
            # options tail.
            lines << "- **#{concern_name}:** #{entries.join('; ')}"
          end
        end

        lines.concat(association_section(association_lines))

        # Cross-reference hints
        add_next_hint(lines, pointer("rails_get_model_details", %(model:"#{name}"), "for associations and validations"),
                      pointer("rails_get_concern", %(name:"ConcernName"), "for concern-provided callbacks"), lines: true)

        lines.join("\n")
      end

      ASSOCIATION_CALLBACKS = %w[before_add after_add before_remove after_remove].freeze

      private_class_method def self.association_section(association_lines)
        return [] if association_lines.empty?

        [ "", "## Association callbacks", "_Run when a record is added to or removed from the collection:_", *association_lines ]
      end

      private_class_method def self.association_callback_lines(data)
        hooked_associations(data).map do |a, hooks|
          "- **#{a[:name]}** #{hooks.map { |hook, target| "#{hook} → #{target}" }.join(', ')}"
        end
      end

      private_class_method def self.association_list(data)
        hooked = association_callback_lines(data)
        hooked.any? ? [ "_Association callbacks:_", *hooked ] : []
      end

      private_class_method def self.hooked_associations(data)
        Array(data[:associations]).filter_map do |a|
          hooks = (a[:declared_options] || {}).slice(*ASSOCIATION_CALLBACKS)
          [ a, hooks ] if hooks.any?
        end
      end

      private_class_method def self.list_all_callbacks(models, detail, ctx)
        models_with_callbacks = models.filter_map do |name, data|
          next unless data.is_a?(Hash) && !data[:error]

          data = data.merge(callbacks: data[:callbacks].is_a?(Hash) ? data[:callbacks] : {})
          [ name, data ] if data[:callbacks].any? || hooked_associations(data).any?
        end.to_h

        unread_note = unread_macros_note(models)
        if models_with_callbacks.empty?
          return text_response([ "No models with callbacks found.", unread_note ].compact.join("\n\n"))
        end

        lines = [ "# Model Callbacks (#{count_phrase(models_with_callbacks.size, "model")})", "" ]
        # By name within a count, so a model gaining a callback moves only its own section.
        by_count = models_with_callbacks.sort_by { |name, data| [ -data[:callbacks].values.flatten.size, name.to_s ] }
        shared = detail == "summary" ? {} : shared_gem_sets(by_count)
        collapsed = ->(name, data, type, index) { shared.dig(callback_origin(data, type, index)&.dig(:added_by), :models)&.include?(name) }

        case detail
        when "summary"
          by_count.each do |name, data|
            total = data[:callbacks].values.flatten.size
            types = data[:callbacks].keys.map { |t| callback_type_label(t) }.join(", ")
            parts = []
            parts << "#{count_phrase(total, "callback")} (#{types})" if total.positive?
            hooked = hooked_associations(data).map { |a, _| a[:name] }
            parts << "association callbacks on #{hooked.join(", ")}" if hooked.any?
            lines << "- **#{name}** - #{parts.join("; ")}"
          end
          lines << "" << "_Use `model:\"Name\"` for callbacks by type._"

        when "standard"
          by_count.each do |name, data|
            ordered = order_callbacks(data[:callbacks])
            lines << "## #{name}"
            ordered.each do |type, methods|
              kept = methods.each_index.reject { |index| collapsed.call(name, data, type, index) }
              lines << "- **#{callback_type_label(type)}** → #{format_targets(methods, data, type, kept)}" if kept.any?
            end
            lines.concat(shared_notes(name, shared)).concat(association_list(data)) << ""
          end
          lines.concat(shared_section(shared))
          lines << "_Use `model:\"Name\"` with `detail:\"full\"` for callback source code._"

        when "full"
          by_count.each do |name, data|
            ordered = order_callbacks(data[:callbacks])
            lines << "## #{name}"
            ordered.each do |type, methods|
              methods.each_with_index do |method_name, index|
                next if collapsed.call(name, data, type, index)

                origin = callback_origin(data, type, index)
                condition = callback_condition_tail(callback_conditions(data, type, index))
                source = callback_source(name, method_name, data, ctx, type, index) unless origin
                if source
                  lines << "### #{callback_type_label(type)} #{callback_target(method_name)}#{condition} (#{source_location(source)})"
                  lines.concat(source_block(source)) << ""
                else
                  lines << "- **#{callback_type_label(type)}** → `#{callback_target(method_name)}`#{condition}#{origin_place(origin, method_name)}" \
                           "#{Serializers::SectionFacts.origin_tag(origin)}"
                end
              end
            end
            lines.concat(shared_notes(name, shared)).concat(association_list(data)) << ""
          end
          lines.concat(shared_section(shared))
        end

        unread = models_with_callbacks.select { |_, data| data[:commit_order_unread] }.keys
        note = commit_order_note(unread) unless detail == "summary"
        lines << "" << note if note
        built = built_names_note(models_with_callbacks.values.flat_map { |data| data[:callbacks].values }) unless detail == "summary"
        lines << "" << built if built
        lines << "" << unread_note if unread_note
        text_response(lines.join("\n"))
      end

      # Per gem, the set of callbacks most models hold from it, when more than one holds it: { gem => { set:, models: } }.
      private_class_method def self.shared_gem_sets(models)
        by_gem = Hash.new { |h, gem| h[gem] = Hash.new { |sets, set| sets[set] = [] } }
        models.each do |name, data|
          gem_callbacks(data).group_by { |entry| entry.last[:added_by] }.each { |gem, set| by_gem[gem][set] << name }
        end
        by_gem.filter_map do |gem, sets|
          set, holders = sets.max_by { |_, names| names.size }
          [ gem, { set: set, models: holders } ] if holders.size > 1
        end.to_h
      end

      private_class_method def self.gem_callbacks(data)
        order_callbacks(data[:callbacks]).flat_map do |type, methods|
          methods.each_index.filter_map do |index|
            origin = callback_origin(data, type, index)
            [ type, methods[index].to_s, origin ] if origin.is_a?(Hash) && origin[:added_by]
          end
        end
      end

      private_class_method def self.shared_notes(name, shared)
        shared.filter_map do |gem, found|
          "- _Also #{count_phrase(found[:set].size, "callback")} added by #{gem}, listed once at the end._" if found[:models].include?(name)
        end
      end

      private_class_method def self.shared_section(shared)
        return [] if shared.empty?

        lines = [ "## Callbacks a gem adds to several models", "" ]
        shared.each do |gem, found|
          lines << "### #{gem} (#{count_phrase(found[:models].size, "model")})"
          found[:set].each { |type, method, origin| lines << "- **#{callback_type_label(type)}** → `#{callback_target(method)}`#{origin_place(origin, method)}" }
          lines << ""
        end
        lines
      end

      INTERPOLATED_NAME = /\A:?"[^"]*#\{/

      # Static, a callback name built by interpolation is shown as the source writes it.
      private_class_method def self.built_names_note(method_lists)
        return unless RailsAiContext.static_tier?

        built = method_lists.flatten.map(&:to_s).grep(INTERPOLATED_NAME).uniq
        "_Built at runtime, so shown as written: #{built.map { |m| "`#{m}`" }.join(', ')}._" if built.any?
      end

      private_class_method def self.unread_macros_note(models)
        return unless RailsAiContext.static_tier?

        named = models.filter_map do |name, data|
          macros = data.is_a?(Hash) ? NegativeClaim.macros(data) : []
          "#{name} (#{macros.join(', ')})" if macros.any?
        end
        "_Not read here, so their callbacks may be missing: #{NegativeClaim.named(named)}._" if named.any?
      end

      private_class_method def self.order_callbacks(callbacks)
        ordered = []

        CALLBACK_EXECUTION_ORDER.each do |type|
          methods = callbacks[type] || callbacks[type.to_sym]
          next unless methods.is_a?(Array) && methods.any?
          ordered << [ type, methods ]
        end

        # Include any callback types not in the standard order
        callbacks.each do |type, methods|
          type_str = type.to_s
          next if CALLBACK_EXECUTION_ORDER.include?(type_str)
          next unless methods.is_a?(Array) && methods.any?
          ordered << [ type_str, methods ]
        end

        ordered
      end

      # A block, a lambda and a broadcast macro have no method to read, so the
      # payload carries their declaration in step with the names.
      private_class_method def self.callback_source(model_name, method_name, data, ctx, type, index)
        declared = Array((data[:callback_sources] || {})[type.to_s])[index]
        declared || extract_callback_source(model_name, method_name, data, ctx)
      end

      private_class_method def self.source_block(source)
        block = [ "```ruby", RailsAiContext::Redaction.redact_source(source[:code]), "```" ]
        block << "_turbo-rails runs `#{source[:runs]}` on this event._" if source[:runs]
        block
      end

      private_class_method def self.extract_callback_source(model_name, method_name, data, ctx)
        return nil unless method_name?(method_name)

        # A carried path can name a gem rather than the app, and joining that
        # to the app root opens nothing. A file a symlink carries out of the
        # app is not read.
        root = rails_app.root.to_s
        path = RailsAiContext::PortablePath.resolve(RailsAiContext::Payload.model_file(ctx, model_name), root)
        path = nil if path && RailsAiContext::PathResolver.linked_out?(path, root)
        extract_method_source_from_file(path, method_name) ||
          concern_callback_source(data, method_name, model_name)
      end

      # A concern-declared callback has no `def` in the model file: the
      # concern that declared it is the file that defines it. Resolved the way
      # the introspector resolved it, so both find the same file.
      private_class_method def self.concern_callback_source(data, method_name, model_name)
        concern = Array(data && data[:concern_callbacks])
          .find { |cb| cb.is_a?(Hash) && cb[:method].to_s == method_name.to_s }
          &.dig(:from_concern)
        return nil unless concern

        path = RailsAiContext::ConcernPaths.find_file(
          rails_app.root.to_s, concern, prefer: "model", within: model_name
        )
        source = path && extract_method_source_from_file(path, method_name)
        source&.merge(from_concern: concern)
      end

      # Line numbers are the declaring file's, so the heading names it when
      # that is not the model file.
      private_class_method def self.source_location(source)
        prefix = source[:from_concern] ? "#{source[:from_concern]} " : ""
        return "#{prefix}line #{source[:start_line]}" if source[:start_line] == source[:end_line]

        "#{prefix}lines #{source[:start_line]}-#{source[:end_line]}"
      end

      # The conditions and origins arrive in step with the names, one entry per callback.
      private_class_method def self.format_targets(methods, data = nil, type = nil, indices = methods.each_index)
        indices.map do |i|
          "`#{callback_target(methods[i].to_s)}`#{callback_condition_tail(callback_conditions(data, type, i))}#{Serializers::SectionFacts.origin_tag(callback_origin(data, type, i))}"
        end.join(", ")
      end

      # The if:/unless: one declaration carries; nil for one that always runs.
      private_class_method def self.callback_conditions(data, type, index)
        Array(((data && data[:callback_conditions]) || {})[type.to_s])[index]
      end

      # Who added a callback the source does not declare; nil for a declared one.
      private_class_method def self.callback_origin(data, type, index)
        Array(((data && data[:callback_origins]) || {})[type.to_s])[index]
      end

      # A method a gem defines is named by its file and line, which no source read here can show.
      private_class_method def self.origin_place(origin, method_name)
        origin && origin[:label] != method_name.to_s ? " (#{origin[:label]})" : ""
      end

      # The introspector already walks the concern files and tags what it
      # found, on both tiers, so the section regroups that rather than
      # reading the same files a second time and disagreeing.
      private_class_method def self.find_concern_callbacks(data)
        Array(data[:concern_callbacks])
          .select { |cb| cb.is_a?(Hash) && cb[:from_concern] }
          .group_by { |cb| cb[:from_concern] }
          # One declaration resolves to one record per `on:` event, so the
          # declarations are deduped back down to the lines the file holds.
          .transform_values { |entries| entries.map { |cb| callback_declaration(cb) }.uniq }
      end
    end
  end
end
