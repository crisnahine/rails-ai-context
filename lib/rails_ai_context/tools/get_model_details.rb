# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetModelDetails < BaseTool
      tool_name "rails_get_model_details"
      description "Get ActiveRecord model details: associations, validations, scopes, enums, callbacks, concerns. " \
        "Use when: understanding model relationships, adding validations, checking existing scopes/callbacks. " \
        "Specify model:\"User\" for full detail, or omit for a list. detail:\"full\" shows association lists."

      input_schema(
        properties: {
          model: {
            type: "string",
            description: "Model class name (e.g. 'User', 'Post'). Omit to list all models."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level for model listing. summary: names only. standard: names + association/validation counts (default). full: names + full association list. Ignored when specific model is given (always returns full)."),
          limit: {
            type: "integer",
            description: "Max models to return when listing. Default: 50."
          },
          offset: {
            type: "integer",
            description: "Skip this many models for pagination. Default: 0."
          }
        }
      )

      guide_row(
        order: 7,
        mcp: "rails_get_model_details(model:\"X\")",
        cli_args: "model=X",
        summary: "Associations, validations, scopes, enums, macros, delegations"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(model: nil, detail: "standard", limit: nil, offset: 0, server_context: nil)
        fetch_section(:models, subject: "Model introspection") do |models|
          # Specific model - always full detail (strip whitespace for fuzzy input)
          if model
            model = model.strip
            key = fuzzy_find_key(models.keys, model) || model
            data = models[key]
            unless data
              reason = RailsAiContext::AppKind.without_active_record(rails_app.root)
              return empty_response("No Active Record model named #{echo_input(model)}: #{reason}.") if reason && models.empty?

              return gem_lookup_response("Model", model, runtime_constant_path(model)) ||
                not_found_response("Model", model, models.keys.sort,
                  recovery_tool: "Call rails_get_model_details(detail:\"summary\") to see all models", note: static_gem_note(model, kind: "model"))
            end
            return error_response("Error inspecting #{key}: #{data[:error]}") if data[:error]
            return text_response(format_model(key, data))
          end

          # Most connected first, the one ranking every key-model list uses.
          all_names = Payload.models_by_connection(models)
          page = paginate(all_names, offset: offset, limit: limit, default_limit: 50)
          paginated = page[:items]

          if paginated.empty? && page[:total] > 0
            return text_response(page[:hint])
          end

          pagination_hint = page[:hint].empty? ? "" : "\n#{page[:hint]}"

          # Listing mode
          case detail
          when "summary"
            model_list = paginated.map { |m| "- #{m}" }.join("\n")
            text_response("# Available models (#{page[:total]})\n\n#{model_list}\n\n_Use `model:\"Name\"` for full detail._#{pagination_hint}")

          when "standard"
            lines = [ "# Models (#{page[:total]})", "" ]
            paginated.each do |name|
              data = models[name]
              if data[:error]
                lines << unavailable_row(name, data)
                next
              end
              assoc_count = (data[:associations] || []).size
              val_count = (data[:validations] || []).size
              line = "- **#{name}**"
              line += " - #{count_phrase(assoc_count, "association")}, #{count_phrase(val_count, "validation")}" if assoc_count > 0 || val_count > 0
              lines << line
            end
            lines << "" << STATIC_ASSOCIATIONS if RailsAiContext.static_tier?
            lines << "" << "_Use `model:\"Name\"` for full detail, or `detail:\"full\"` for association lists._#{pagination_hint}"
            text_response(lines.join("\n"))

          when "full"
            lines = [ "# Models (#{page[:total]})", "" ]
            paginated.each do |name|
              data = models[name]
              if data[:error]
                lines << unavailable_row(name, data)
                next
              end
              assocs = Serializers::SectionFacts.associations_list(data).join(", ")
              note = Serializers::SectionFacts.table_note(Payload.section(cached_context, :schema), data)
              line = "- **#{name}**"
              line += note ? " (table #{note})" : (" (table: #{data[:table_name]})" if data[:table_name]).to_s
              line += " - #{assocs}" unless assocs.empty?
              lines << line
            end
            lines << "" << STATIC_ASSOCIATIONS if RailsAiContext.static_tier?
            lines << "" << "_Use `model:\"Name\"` for validations, scopes, callbacks, and more._#{pagination_hint}"
            text_response(lines.join("\n"))
          end
        end
      end

      STATIC_ASSOCIATIONS = "_Static tier: only the associations the source declares; a gem that adds associations at boot is not listed._"

      # How many methods this page prints. The payload caps its own list
      # before this one does, which is why the heading counts what was
      # printed against the list it printed from, and says the model's own
      # total separately.
      PAGE_METHOD_CAP = 25

      OWN_SOURCE = "this list is the ones its source defines"

      # Devise's class methods, left out of a model's list. Its finders are named
      # in full, so an app's own `find_or_` or `find_for_` method stays.
      DEVISE_CLASS_METHODS = /\A(?:find_for_(?:database_)?authentication\z|find_first_by_auth_conditions\z|find_or_initialize_with_error(?:s|_by)\z|find_by_unconfirmed_email_with_errors\z|devise_|new_with_session|http_auth|params_auth|case_insensitive|expire_all|extend_remember|strip_whitespace|email_regexp|omniauth_providers)/

      # One method list: the heading counts what this page prints against the
      # list it printed from, and the model's own total - a wider set, taken
      # by reflection before the payload's cap and this page's filter - is
      # said on its own line rather than used as the denominator of a
      # different number.
      #
      # @param reflected [Array(Integer, String, String), nil] the payload's
      #   count, the noun it counts, and what this list is beside that count
      private_class_method def self.method_section(methods, kind:, reflected: nil, model: nil)
        listed = methods.first(PAGE_METHOD_CAP)
        heading = methods.size > listed.size ? "## #{kind} (#{listed.size} of #{methods.size})" : "## #{kind}"
        lines = [ "", heading ] + listed.map { |m| "- `#{m}`" }

        total, noun, omitted = reflected
        if total.is_a?(Integer) && total > methods.size
          source = RailsAiContext.static_tier? ? "The source defines" : "Reflection reports"
          lines << "" << "_#{source} #{count_phrase(total, noun)} on #{model}; #{omitted}._"
        end
        lines
      end

      # The list the model's file defines; booted, the count reflection reports and the names it holds beyond the file.
      # @param locate [Proc, nil] a name's `source_location` on the running class, nil when there is no class to ask
      private_class_method def self.source_method_sections(source, reflected_names, kind:, reflected:, model:, beyond: kind, locate: nil)
        return method_section(source, kind: kind) if RailsAiContext.static_tier?

        own = source.map { |sig| sig[/\A[^(\s]+/] }
        groups = origin_groups(reflected_names.reject { |m| own.include?(m) }, locate)
        lines = method_section(source, kind: kind, reflected: reflected, model: model)
        groups.any? ? lines + beyond_section(groups, "#{beyond} reflection reports beyond the source") : lines
      end

      # The names a gem or the app's own files define, grouped by who defined them; Rails' own and an unreadable place's left out.
      private_class_method def self.origin_groups(names, locate)
        return {} unless locate

        root = rails_app.root.to_s
        names.each_with_object({}) do |name, groups|
          origin = RuntimeOrigin.of(locate.call(name), root)
          next unless origin.is_a?(Hash)

          (groups[origin[:added_by] ? { added_by: origin[:added_by] } : { reflection_only: true }] ||= []) << name
        end
      end

      # One line per origin, the page's cap counted across them.
      private_class_method def self.beyond_section(groups, kind)
        total = groups.values.sum(&:size)
        left = PAGE_METHOD_CAP
        rows = groups.filter_map do |origin, names|
          shown = names.first(left)
          left -= shown.size
          "- #{shown.map { |m| "`#{m}`" }.join(', ')}#{Serializers::SectionFacts.origin_tag(origin)}" if shown.any?
        end
        [ "", total > PAGE_METHOD_CAP ? "## #{kind} (#{PAGE_METHOD_CAP} of #{total})" : "## #{kind}", *rows ]
      end

      # The running model class, read without loading anything; nil on the static tier.
      private_class_method def self.live_model(name)
        return nil if RailsAiContext.static_tier? || !defined?(ActiveRecord::Base)

        klass = Introspectors::EagerLoad.constant(name)
        klass if klass.is_a?(Class) && klass < ActiveRecord::Base
      end

      private_class_method def self.locator(klass, reader)
        klass && lambda do |name|
          klass.public_send(reader, name).source_location
        rescue NameError
          nil
        end
      end

      private_class_method def self.sti_line(sti)
        place = sti[:sti_parent] ? "subclass of `#{sti[:sti_parent]}`" : "base of #{sti[:sti_children].map { |c| "`#{c}`" }.join(', ')}"
        "**STI:** #{place}#{", type column `#{sti[:type_column]}`" if sti[:type_column]}"
      end

      private_class_method def self.tenancy_line(tenancy)
        file = tenancy[:declared_in]
        case tenancy[:scope]
        when "shared" then "**Tenancy:** shared schema: Apartment's `excluded_models` lists it (`#{file}`)"
        when "per_tenant" then "**Tenancy:** one table in each tenant's schema: Apartment's `excluded_models` does not list it (`#{file}`)"
        else "**Tenancy:** [INFERRED] Apartment computes `excluded_models` (`#{tenancy[:excluded_models]}` in `#{file}`), so whether this table is per tenant is not read"
        end
      end

      private_class_method def self.unavailable_row(name, data)
        Serializers::SectionFacts.unread_row("- **#{name}**", data)
      end

      private_class_method def self.format_model(name, data)
        # Static-tier entries already carry [STATIC]; a runtime entry with a
        # resolved table is reflection-confirmed, hence [VERIFIED].
        note = Serializers::SectionFacts.table_note(Payload.section(cached_context, :schema), data)
        header_tag = if data[:confidence]
          " #{data[:confidence]}"
        elsif data[:table_name] && !note && !RailsAiContext.static_tier?
          " #{Confidence::VERIFIED}"
        else
          ""
        end
        lines = [ "# #{name}#{header_tag}", "" ]
        if note
          lines << "**Table:** #{note}"
        elsif data[:table_name]
          lines << "**Table:** `#{data[:table_name]}`"
        end
        if (database = data[:database])
          lines << "**Database:** `#{database[:connects_to]}`#{" (only #{database[:condition]})" if database[:condition]}" \
                   "#{", inherited from `#{database[:declared_in]}`" if database[:declared_in]}"
        end
        lines << tenancy_line(data[:tenancy]) if data[:tenancy].is_a?(Hash)
        lines << sti_line(data[:sti]) if data[:sti].is_a?(Hash) && (data[:sti][:sti_parent] || data[:sti][:sti_children])
        # A base class is not a concern, and the child may have no concerns at
        # all, so this stands outside that section.
        bases_unread = data[:bases_unread]
        lines << unread_bases_line(bases_unread) if bases_unread&.any?
        lines << unread_macros_line(data) if Array(data[:macros_unread]).any?
        if (patches = data[:patches_unread])&.any?
          lines << "#{Confidence::UNAVAILABLE} #{count_phrase(patches.size, "patch module")} not read, so what " \
                   "#{patches.one? ? "it adds" : "they add"} to #{name} is missing here: #{patches.join(', ')}"
        end

        # File structure - compact one-line format
        structure = extract_model_structure(name)
        if structure
          lines << "**File:** `#{structure[:path]}` (#{count_phrase(structure[:total_lines], "line")})"
          map = structure[:sections].map { |s| "#{s[:label]}(#{s[:start]}-#{s[:end]})" }.join(" → ")
          lines << "**Structure:** #{map}" unless map.empty?
        end

        # Schema columns - inline from schema introspection
        if data[:table_name]
          (source, table_data), *others = Payload.model_tables(Payload.section(cached_context, :schema), data)
          if table_data
            ignored = Array(data[:ignored_columns])
            cols = (table_data[:columns] || []).reject { |c| ignored.include?(c[:name].to_s) }
            if (key = data[:primary_key] || table_data[:primary_key])
              line = "**Primary key:** `#{Introspectors::SchemaConventions.primary_key_label(key)}`"
              table_key = table_data[:primary_key]
              line += " (the table's is `#{Introspectors::SchemaConventions.primary_key_label(table_key)}`)" if table_key && Array(table_key).map(&:to_s) != Array(key).map(&:to_s)
              lines << line
            end
            if cols.any?
              lines << "" << "## Columns"
              cols.each do |c|
                parts = [ "**#{c[:name]}**", c[:type] ].compact
                parts << "primary key" if c[:primary_key]
                parts << "NOT NULL" if c[:null] == false
                parts << "default: #{c[:default]}" if c[:default] && !c[:default].to_s.empty?
                parts << "array" if c[:array]
                lines << "- #{parts.join(' | ')}"
              end
              differ = others.reject { |_, other| other[:columns] == table_data[:columns] }.map(&:first)
              if differ.any?
                schema = pointer("rails_get_schema", %(table:"#{data[:table_name]}"), "lists each.")
                lines << "" << "Columns of `#{data[:table_name]}` in #{source}; the table differs in #{differ.join(", ")}#{schema ? ": #{schema}" : "."}"
              end
            end
            lines << ignored_columns_line(ignored) if ignored.any?
          elsif (why = Payload.missing_qualified_table(Payload.section(cached_context, :schema), data[:table_name]))
            lines << "" << why
          end
        end

        # Mongoid documents have no AR table/columns - render declared fields
        # and embedded relations directly from the source-parsed macros instead.
        if data[:mongoid]
          # The collection is where the documents live, as the table is for a
          # record; an embedded document has none of its own.
          lines.insert(2, "**Collection:** `#{data[:collection]}`") if data[:collection]
          lines.insert(2, "**Embedded in:** `#{data[:embedded_in]}` (no collection of its own)") if data[:embedded_in]
          if data[:fields]&.any?
            lines << "" << "## Fields"
            data[:fields].each do |f|
              type_str = f[:type] ? ": #{f[:type]}" : ""
              from = f[:implicit] ? " _(#{f[:implicit]})_" : ""
              lines << "- `#{f[:name]}`#{type_str}#{", default: #{f[:default]}" if f.key?(:default)}#{from}"
            end
          end

          if data[:indexes]&.any?
            lines << "" << "## Indexes"
            data[:indexes].each { |index| lines << "- `#{index}`" }
          end

          # embeds_many and embeds_one are listed under Associations too.
          listed = Array(data[:associations]).map { |a| a[:name].to_s }
          embeds = Array(data[:embeds]).reject { |e| listed.include?(e[:name].to_s) }
          if embeds.any?
            lines << "" << "## Embedded relations"
            embeds.each do |e|
              lines << "- `#{e[:type]}` **#{e[:name]}**"
            end
          end
        end

        # Associations
        if data[:associations]&.any?
          lines << "" << "## Associations"
          data[:associations].each do |a|
            detail = "- `#{a[:type]}` **#{a[:name]}**"
            detail += " (computed)" if a[:computed_name]
            shown = a[:class_name]&.delete_prefix("::")
            detail += " (class: #{shown})" if shown && shown != a[:name].to_s.classify
            detail += " through: #{a[:through]}" if a[:through]
            detail += " [polymorphic]" if a[:polymorphic]
            detail += (a[:optional] == true ? " [optional]" : " [optional: #{a[:optional]}]") if a[:optional]
            detail += " dependent: #{a[:dependent]}" if a[:dependent]
            detail += option_pairs(a[:declared_options])
            detail += " (delegated types: #{a[:delegated_types].join(', ')})" if a[:delegated_types]&.any?
            detail += " (delegated types: from `#{a[:delegated_types_source]}`, not read statically)" if a[:delegated_types_source]
            detail += " extension methods: #{a[:extension_methods].join(', ')}" if a[:extension_methods]&.any?
            detail += " (fk: #{Introspectors::SchemaConventions.key_text(a[:foreign_key])})" if a[:foreign_key] && a[:type] == "belongs_to"
            detail += " [UNAVAILABLE: #{a[:unavailable]}]" if a[:unavailable]
            lines << detail
          end
          lines << "" << STATIC_ASSOCIATIONS if RailsAiContext.static_tier?
        elsif RailsAiContext.static_tier?
          unread = NegativeClaim.clause(NegativeClaim.macros(data), "a macro may add associations")
          lines << "" << "## Associations" << (unread.empty? ? "_None declared in the source. A gem that adds associations at boot is not listed._" : "_None declared in the source#{unread}._")
        end

        # Validations - compress repeated inclusion lists, deduplicate same kind+attribute
        if data[:validations]&.any?
          lines << "" << "## Validations"
          # The options are part of the key: a model can validate one
          # attribute twice under different conditions, and the two rules are
          # different declarations, not a repeat of one.
          seen_validations = Set.new
          seen_inclusions = {}
          # An unconditional presence rule the app writes on a belongs_to name
          # is the implicit one written out; a conditional one is not.
          written = data[:validations].select do |v|
            !v[:implicit] && v[:kind].to_s == "presence" && ((v[:options] || {}).keys.map(&:to_sym) & %i[if unless on]).empty?
          end.flat_map { |v| v[:attributes] }
          data[:validations].each do |v|
            next if v[:implicit] && (v[:attributes] & written).any?

            dedup_key = [ v[:kind].to_s, v[:validator], v[:attributes].sort, v[:options] ]
            next if seen_validations.include?(dedup_key)
            seen_validations << dedup_key
            attrs = v[:attributes].join(", ")

            implicit_label = if v[:implicit_if] then " _(implicit from belongs_to when #{v[:implicit_if]})_"
            elsif v[:implicit] then " _(implicit from belongs_to)_"
            else Serializers::SectionFacts.origin_tag(v)
            end

            if v[:options]&.any?
              compressed_opts = v[:options].map do |k, val|
                if k.to_s == "in" && val.is_a?(Array) && val.size > 3
                  # Inclusion lists mix strings, symbols, numbers and nil, which `sort` fails on.
                  key = val.map(&:inspect).sort.join(",")
                  if seen_inclusions[key]
                    "#{k}: (same as #{seen_inclusions[key]})"
                  else
                    seen_inclusions[key] = attrs
                    "#{k}: #{option_text(val)}"
                  end
                else
                  "#{k}: #{option_text(val)}"
                end
              end
              opts = compressed_opts.any? ? " (#{compressed_opts.join(', ')})" : ""
            else
              opts = ""
            end
            target = Serializers::SectionFacts.validation_target(v)
            lines << "- `#{v[:kind]}`#{" #{target}" unless target.empty?}#{opts}#{implicit_label}"
          end
        end

        # Custom validate methods (business rules) - show method body when possible
        if data[:custom_validates]&.any? || data[:custom_validate_blocks]&.any?
          lines << "" << "## Validations" unless data[:validations]&.any?
          custom = Array(data[:custom_validates])
          bodies = custom.any? ? extract_custom_validate_bodies(name, custom) : {}
          conditions = data[:custom_validate_conditions] || {}
          custom.each do |v|
            tail = callback_condition_tail(conditions[v.to_s] || conditions[v.to_sym])
            lines << "- **Custom:** `#{v}`#{tail}#{" → #{bodies[v]}" if bodies[v]}"
          end
          Array(data[:custom_validate_blocks]).each do |b|
            lines << "- **Custom:** block#{callback_condition_tail(b[:conditions])}#{" → #{b[:body]}" unless b[:body].to_s.empty?}"
          end
        end

        # Enums
        if data[:enums]&.any?
          lines << "" << "## Enums"
          enum_options = data[:enum_options] || {}
          data[:enums].each do |attr, values|
            options = enum_options[attr.to_s] || enum_options[attr.to_sym] || {}
            if values.is_a?(Hash)
              backing = values.values.first.is_a?(Integer) ? "integer" : "string"
              entries = values.map { |k, v| "#{k}(#{v})" }.join(", ")
              lines << "- `#{attr}`: #{entries} [#{backing}]#{enum_options_text(attr, values.keys, options)}"
            else
              lines << "- `#{attr}`: #{Serializers::SectionFacts.enum_values(values)}#{enum_options_text(attr, nil, options)}"
            end
          end
        end

        # Scopes - show lambda body so AI can chain correctly. Each carries
        # the AST confidence: [VERIFIED] literal bodies vs [INFERRED] dynamic
        # expressions the parser can't fully resolve.
        if data[:scopes]&.any? || data[:default_scopes]&.any?
          lines << "" << "## Scopes"
          Array(data[:default_scopes]).each do |s|
            tail = s[:all_queries] ? " (all_queries: #{s[:all_queries]})" : ""
            body = !s[:body] && s[:label] ? " (#{s[:label]})" : " → #{s[:body] || Confidence::INFERRED}"
            lines << "- `default_scope`#{body}#{tail} _(applies to every query on #{name})_#{Serializers::SectionFacts.origin_tag(s)}"
          end
          Array(data[:scopes]).each do |s|
            if s.is_a?(Hash)
              tag = s[:confidence] ? " #{s[:confidence]}" : ""
              origin = Serializers::SectionFacts.origin_tag(s)
              lines << (origin.empty? ? "- `#{s[:name]}` → #{s[:body]}#{tag}" : "- `#{s[:name]}`#{origin}")
            else
              lines << "- `#{s}`"
            end
          end
        end

        # Callbacks
        if data[:callbacks]&.any?
          lines << "" << "## Callbacks"
          conditions = data[:callback_conditions] || {}
          origins = data[:callback_origins] || {}
          data[:callbacks].each do |type, methods|
            per_type = Array(conditions[type.to_s])
            from = Array(origins[type.to_s])
            targets = methods.each_with_index.map do |m, i|
              "#{callback_target(m.to_s)}#{callback_condition_tail(per_type[i])}#{Serializers::SectionFacts.origin_tag(from[i])}"
            end
            lines << "- `#{callback_type_label(type)}`: #{targets.join(', ')}"
          end
          lines << "" << commit_order_note([ name ]) if data[:commit_order_unread]
        end

        # Macros - surface hidden introspector data
        macro_lines = []
        if data[:secure_passwords]&.any?
          data[:secure_passwords].each { |pw| macro_lines << "- `has_secure_password` :#{pw[:attribute]}#{option_pairs(pw[:options])}" }
        elsif data[:has_secure_password]
          macro_lines << "- `has_secure_password`"
        end
        macro_lines << "- `has_secure_token` #{data[:has_secure_token].map { |f| ":#{f}" }.join(', ')}" if data[:has_secure_token]&.any?
        Array(data[:nested_attributes]).each do |nested|
          macro_lines << "- `accepts_nested_attributes_for` #{nested[:names].map { |n| ":#{n}" }.join(', ')}#{option_pairs(nested[:options])}"
        end
        macro_lines << "- `encrypts` #{data[:encrypts].map { |f| ":#{f}" }.join(', ')}" if data[:encrypts]&.any?
        macro_lines << "- `normalizes` #{data[:normalizes].map { |f| ":#{f}" }.join(', ')}" if data[:normalizes]&.any?
        macro_lines << "- `generates_token_for` #{data[:generates_token_for].map { |f| ":#{f}" }.join(', ')}" if data[:generates_token_for]&.any?
        if data[:serialize]&.any?
          serialized = data[:serialize].map { |f| ":#{f}#{option_pairs(data[:serialize_options]&.dig(f))}" }
          macro_lines << "- `serialize` #{serialized.join(', ')}"
        end
        macro_lines << "- `store` #{data[:store].map { |f| store_column_text(f, data[:store_accessors]) }.join(', ')}" if data[:store]&.any?
        macro_lines << "- `broadcasts` #{data[:broadcasts].join(', ')}" if data[:broadcasts]&.any?
        if data[:has_one_attached]&.any?
          macro_lines << "- `has_one_attached` #{data[:has_one_attached].map { |f| ":#{f}" }.join(', ')}"
        end
        if data[:has_many_attached]&.any?
          macro_lines << "- `has_many_attached` #{data[:has_many_attached].map { |f| ":#{f}" }.join(', ')}"
        end
        macro_lines << "- `has_rich_text` #{data[:has_rich_text].map { |f| ":#{f}" }.join(', ')}" if data[:has_rich_text]&.any?
        if data[:attributes]&.any?
          macro_lines << "- `attribute` #{data[:attributes].map { |a| attribute_api_text(a) }.join(', ')}"
        end
        if data[:alias_attributes]&.any?
          macro_lines << "- `alias_attribute` #{data[:alias_attributes].map { |a| ":#{a[:name]} → :#{a[:target]}" }.join(', ')}"
        end
        (data[:model_settings] || {}).each { |setting, value| macro_lines << "- `self.#{setting} = #{value}`" }
        macro_lines << "- `attr_readonly` #{data[:attr_readonly].map { |f| ":#{f}" }.join(', ')}" if data[:attr_readonly]&.any?
        macro_lines << "- `query_constraints` #{data[:query_constraints].map { |f| ":#{f}" }.join(', ')}" if data[:query_constraints]&.any?
        Array(data[:gem_macros]).each do |gem_macro|
          adds = Array(gem_macro[:adds]).map { |name| "`#{name}`" }
          macro_lines << "- `#{gem_macro[:text]}`#{" (adds #{adds.join(', ')})" if adds.any?}"
        end
        Array(data[:reflected_macros]).each { |m| macro_lines << "- `#{m[:text]}`#{Serializers::SectionFacts.origin_tag(m)}" }
        if macro_lines.any?
          lines << "" << "## Macros"
          lines.concat(macro_lines)
        end
        if (other = other_macros(data)).any?
          beyond = RailsAiContext.static_tier? ? "" : " beyond what this answer lists"
          lines << "" << "## Other class macros" << "_#{Confidence::UNAVAILABLE} As written; what each adds#{beyond} is not read._"
          other.each { |call| lines << "- `#{call[:text]}` (#{call[:file] ? "#{call[:file]}:#{call[:line]}" : "line #{call[:line]}"})" }
        end

        Array(data[:state_machines]).each do |machine|
          lines << "" << "## State machine (aasm, column `#{machine[:column]}`)"
          states = machine[:states].map { |state| "`#{state}`#{" (initial)" if state == machine[:initial]}" }
          lines << "- states: #{states.join(', ')}" if states.any?
          machine[:events].each do |event|
            moves = event[:transitions].map { |t| "#{t[:from].any? ? t[:from].join(' | ') : 'any'} -> #{t[:to]}" }
            lines << "- event `#{event[:name]}`#{": #{moves.join(', ')}" if moves.any?}"
          end
        end

        # Encryption details (expanded from encrypts)
        if data[:encryption_details]&.any?
          lines << "" << "## Encryption Details"
          data[:encryption_details].each do |ed|
            lines << "- #{encryption_detail_line(ed)}"
          end
        end

        # Normalizes details (expanded from normalizes)
        if data[:normalizes_details]&.any?
          lines << "" << "## Normalizes Details"
          data[:normalizes_details].each do |nd|
            lines << "- #{normalization_line(nd)}"
          end
        end

        # Token generation details
        if data[:token_generation]&.any?
          lines << "" << "## Token Generation"
          data[:token_generation].each do |tg|
            detail_str = tg.is_a?(Hash) ? "**#{tg[:purpose]}** (expires_in: #{tg[:expires_in] || 'never'})" : tg.to_s
            lines << "- #{detail_str}"
          end
        end

        # Delegations
        if data[:delegations]&.any?
          lines << "" << "## Delegations"
          data[:delegations].each do |d|
            line = "- delegate #{d[:methods].map { |m| ":#{m}" }.join(', ')} to: :#{d[:to]}"
            line += " → #{d[:defines].join(', ')}" if d[:defines]
            line += " → #{RailsAiContext::Confidence::INFERRED} (the prefix is computed)" if d[:prefix_computed]
            line += " (private)" if d[:private]
            lines << line
          end
        end
        lines << "- `delegate_missing_to` :#{data[:delegate_missing_to]}" if data[:delegate_missing_to]

        # Constants with value lists
        if data[:constants]&.any?
          lines << "" << "## Constants"
          data[:constants].each do |c|
            lines << "- `#{c[:name]}` = #{c[:values].join(', ')}"
          end
        end

        # The payload is already membership-filtered at the introspector seam
        # (ConcernMembership), so render it as-is. A model whose every concern
        # was hidden still reaches the section: the hidden count is the only
        # thing that says its declarations went somewhere.
        hidden = data[:concerns_hidden].to_i
        if data[:concerns]&.any? || hidden.positive?
          lines << "" << "## Concerns"
          sources = data[:concern_sources] || {}
          Array(data[:concerns]).each do |c|
            from = sources[c] || sources[c.to_s.to_sym]
            label = from ? " (from #{from})" : ""
            methods = extract_concern_methods(c)
            if methods&.any?
              lines << "- **#{c}**#{label} - #{methods.join(', ')}"
            else
              lines << "- #{c}#{label}"
            end
          end
          unread = data[:concerns_unread]
          lines << unread_concerns_line(unread) if unread&.any?
          lines << "_#{count_phrase(hidden, "concern")} hidden by `excluded_concerns`._" if hidden.positive?
        end

        # A declaration whose method name or condition the source does not decide, or one
        # a called method makes on another receiver: named, and left out of every count above.
        { conditional_declarations: "Not decided from the source (the method name or a condition)",
          foreign_declarations: "Declared on another class" }.each do |key, heading|
          next unless data[key]&.any?

          lines << "" << "## #{heading}"
          data[key].each do |c|
            lines << "- `#{c[:declaration]}`#{" on `#{c[:receiver]}`" if c[:receiver]}#{" if `#{c[:condition]}`" if c[:condition]}" \
                     "#{" _(#{c[:from_concern]})_" if c[:from_concern]}"
          end
        end

        # Class methods - only show methods defined in the actual model file
        klass = live_model(name)
        source_class_methods = extract_source_class_methods(name)
        # Fallback: filter obvious framework methods
        app_class_methods = Array(data[:class_methods]).reject { |m| m.match?(DEVISE_CLASS_METHODS) }
        if source_class_methods&.any?
          lines.concat(source_method_sections(source_class_methods, app_class_methods, kind: "Class methods",
            reflected: [ data[:class_method_count], "class method", OWN_SOURCE ], model: name, locate: locator(klass, :method)))
        elsif app_class_methods.any?
          lines.concat(method_section(app_class_methods, kind: "Class methods",
            reflected: [ data[:class_method_count], "class method", "this list is what the payload carries, minus framework ones" ], model: name))
        end

        # Key instance methods - only from source file, not framework-inherited.
        # The heading counts the file's methods; the payload's count, which adds
        # the ones reflection found on top of them, is its own line.
        source_instance_methods = extract_method_signatures(name)
        # Fallback: filter association-generated and framework methods
        assoc_names = (data[:associations] || []).flat_map do |a|
          n = a[:name].to_s
          [ n, "#{n}=", "build_#{n}", "create_#{n}", "reload_#{n}", "reset_#{n}",
           "#{n}_ids", "#{n}_ids=", "#{n.singularize}_ids", "#{n.singularize}_ids=" ]
        end
        filtered = Array(data[:instance_methods]).reject { |m| assoc_names.include?(m) || m.end_with?("=") }
        if source_instance_methods&.any?
          lines.concat(source_method_sections(source_instance_methods, filtered, kind: "Key instance methods", beyond: "Instance methods",
            reflected: [ data[:instance_method_count], "instance method", OWN_SOURCE ], model: name, locate: locator(klass, :instance_method)))
        elsif filtered.any?
          lines.concat(method_section(filtered, kind: "Key instance methods",
            reflected: [ data[:instance_method_count], "instance method", "this list is what the payload carries, minus association and writer methods" ], model: name))
        end

        async = Array(Payload.section(cached_context, :jobs)&.dig(:async_methods)).select { |m| m[:owner] == name }
        if async.any?
          lines << "" << "## Runs in the background (delayed_job)"
          async.each do |m|
            lines << "- `#{m[:method]}`#{" [#{m[:options]}]" if m[:options]}: every call is queued by `handle_asynchronously` (`#{m[:file]}`)"
          end
        end

        # Only a controller the app has: the conventional name is a guess, and
        # a hint naming a class that does not exist sends the reader nowhere.
        controller_name = Payload.controller_for_route_key(cached_context, name.underscore.pluralize)&.first
        add_next_hint(lines, (pointer("rails_get_schema", %(table:"#{data[:table_name]}"), "for columns/indexes") if data[:table_name] && !note),
                      (pointer("rails_get_controllers", %(controller:"#{controller_name}"), "for actions") if controller_name),
                      pointer("rails_analyze_feature", %(feature:"#{name}"), "for full-stack view"))

        lines.join("\n")
      end

      # The model's own file, not app/models/<underscored>.rb rebuilt from its
      # name - that misses a pack, an engine, and any inflection the app
      # registers.
      private_class_method def self.relative_model_path(model_name)
        RailsAiContext::Payload.model_file(cached_context, model_name)
      end

      # A carried path can name a gem rather than the app, and joining that to
      # the app root opens nothing. One reader answers both shapes. A file a
      # symlink carries out of the app is not read.
      private_class_method def self.resolved_model_path(model_name)
        root = rails_app.root.to_s
        path = RailsAiContext::PortablePath.resolve(relative_model_path(model_name), root)
        path unless path && RailsAiContext::PathResolver.linked_out?(path, root)
      end

      # The macro's options are nested under an :options key. Printing that
      # hash leans on Hash#to_s, whose format changed in Ruby 3.4, so the
      # pairs are spelled here and an empty set drops the parenthesis.
      private_class_method def self.encryption_detail_line(ed)
        return ed.to_s unless ed.is_a?(Hash)

        pairs = ed.reject { |key, _| key == :field }.flat_map do |key, value|
          value.is_a?(Hash) ? value.map { |k, v| "#{k}: #{v}" } : "#{key}: #{value}"
        end

        pairs.any? ? "**#{ed[:field]}** (#{pairs.join(', ')})" : "**#{ed[:field]}**"
      end

      # Rails names each value's methods "#{prefix}#{label}#{suffix}", so the
      # bare label is wrong once either is set.
      private_class_method def self.enum_options_text(attr, labels, options)
        text = options[:default].nil? ? "" : " default: #{options[:default]}"
        prefix, suffix = options.values_at(:prefix, :suffix)
        return text unless prefix || suffix
        if [ prefix, suffix ].include?(Confidence::INFERRED)
          return "#{text} methods: #{Confidence::INFERRED} (the prefix or suffix is computed)"
        end
        return "#{text} methods: #{Confidence::INFERRED} (the values are computed)" unless labels

        prefix = "#{prefix == true ? attr : prefix}_" if prefix
        suffix = "_#{suffix == true ? attr : suffix}" if suffix
        methods = labels.map { |label| "#{prefix}#{label.to_s.gsub(/[\W&&[:ascii:]]+/, '_')}#{suffix}?" }
        "#{text} methods: #{methods.join(', ')}"
      end

      private_class_method def self.ignored_columns_line(ignored)
        inferred = RailsAiContext::Confidence::INFERRED
        return "\n**Ignored columns:** #{inferred} (computed in the source)" if ignored.include?(inferred)

        "\n**Ignored columns:** #{ignored.map { |c| "`#{c}`" }.join(', ')} _(the model cannot read or write them)_"
      end

      private_class_method def self.store_column_text(column, accessors)
        names = Array(accessors&.dig(column))
        return ":#{column}" if names.empty?

        inferred = RailsAiContext::Confidence::INFERRED
        names = names.map { |n| n == inferred ? "#{inferred}: the prefix or suffix is computed" : n }
        ":#{column} (#{names.join(', ')})"
      end

      private_class_method def self.attribute_api_text(attribute)
        facts = [ attribute[:type], ("default: #{attribute[:default]}" if attribute[:default]) ].compact
        ":#{attribute[:name]}#{" (#{facts.join(', ')})" if facts.any?}"
      end

      # A transformation the parser could not resolve is a marker, not the
      # name of a transformation, so it never follows the dash.
      private_class_method def self.normalization_line(nd)
        return nd.to_s unless nd.is_a?(Hash)

        transformation = nd[:transformation]
        return "**#{nd[:field]}** #{RailsAiContext::Confidence::INFERRED}" if transformation.nil? ||
          transformation == RailsAiContext::Confidence::INFERRED

        "**#{nd[:field]}** - #{transformation}#{option_pairs(nd[:options])}"
      end

      private_class_method def self.option_pairs(options)
        options&.any? ? " (#{options.map { |k, v| "#{k}: #{option_text(v)}" }.join(', ')})" : ""
      end

      # Extract bodies of custom validate methods (single-line or first meaningful line)
      private_class_method def self.extract_custom_validate_bodies(model_name, method_names)
        source = RailsAiContext::SafeFile.read(resolved_model_path(model_name))
        return {} unless source
        bodies = {}
        method_names.each do |name|
          code = Introspectors::ActionResolver.method_body(source, name, owner: model_name)&.dig(:code) or next
          body_lines = code.lines[1...-1].to_a.map(&:strip).reject(&:empty?)
          bodies[name] = body_lines.first.truncate(120) if body_lines.any?
        end
        bodies
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "extract_custom_validate_bodies")
      end

      # The model's own source, nil when the file is missing or too large.
      private_class_method def self.model_source(model_name)
        RailsAiContext::SafeFile.read(resolved_model_path(model_name))
      end

      private_class_method def self.extract_source_class_methods(model_name)
        source = model_source(model_name) or return nil
        methods = Introspectors::ActionResolver.class_methods_from_source(source, owner: model_name)
        methods.empty? ? nil : methods
      end

      private_class_method def self.extract_method_signatures(model_name)
        source = model_source(model_name) or return nil
        # A def carries an end line; delegate and attr_* names do not, and they lead a model, so they go after the cap's defs.
        written, generated = Introspectors::ActionResolver.public_methods_in(source, owner: model_name).partition { |m| m[:end_location] }
        (written + generated).map { |m| Introspectors::ActionResolver.signature(m) }.uniq
      end

      # On the booted tier reflection and the registries have already answered
      # all but the concern's macros, so the bare line overstates
      # what an unread file costs.
      private_class_method def self.unread_concerns_line(unread)
        "#{RailsAiContext::Confidence::UNAVAILABLE} #{count_phrase(unread.size, "concern")} " \
          "not read: #{unread.join(', ')}#{booted_reach(unread.one?)}"
      end

      # Reflection inherits associations, validations and enums onto the child,
      # so an unread base costs the same keys an unread concern does.
      # The link to the next class up is written in the file the walk could not
      # open, so the static tier ends the chain there. The booted tier has the
      # class object and steps over it.
      private_class_method def self.unread_bases_line(unread)
        tail = RailsAiContext.static_tier? ? ". The static tier cannot follow the chain past a file it could not read" : ""
        "#{RailsAiContext::Confidence::UNAVAILABLE} #{count_phrase(unread.size, "base class")} " \
          "not read: #{unread.join(', ')}#{tail}#{booted_reach(unread.one?)}"
      end

      # The unread class-body calls neither the Macros section nor a state machine section shows.
      private_class_method def self.other_macros(data)
        shown = Array(data[:gem_macros]).map { |gem_macro| gem_macro[:text].to_s[/\A\w+/] }
        shown.concat(Introspectors::Listeners::MacrosListener::READ_BLOCK_MACROS.map(&:to_s)) if Array(data[:state_machines]).any?
        Array(data[:macros_unread]).reject { |call| shown.include?(call[:name]) }
      end

      # Every class-body call no reader expanded, counted once. Static, a call whose validations the read expands
      # says so; booted, what the running class holds from them is in the answer.
      private_class_method def self.unread_macros_line(data)
        calls = Array(data[:macros_unread])
        phrase = count_phrase(calls.size, "class macro")
        return "#{Confidence::UNAVAILABLE} #{phrase} listed as written: #{NegativeClaim.macros(data).join(', ')}#{booted_reach(calls.one?)}" unless RailsAiContext.static_tier?

        expanded = Array(data[:validations]).filter_map { |v| v[:added_by].to_s[/\A\w+/] if v.is_a?(Hash) }
        names = calls.zip(NegativeClaim.macros(data)).map do |call, text|
          expanded.include?(call[:name]) ? text.sub(/\)\z/, "; its validations are read and tagged below)") : text
        end
        "#{Confidence::UNAVAILABLE} #{phrase} not read: #{names.join(', ')}"
      end

      # Booted, the running class holds what an unread call or file adds; only the rest goes unread.
      private_class_method def self.booted_reach(one)
        return "" if RailsAiContext.static_tier?

        ". What the running class holds from #{one ? "it" : "them"} (associations, validations, callbacks, scopes and methods) " \
          "is in this answer; anything else #{one ? "it adds" : "they add"} is not read."
      end

      # Public method names from a concern's source file
      private_class_method def self.extract_concern_methods(concern_name)
        path = ConcernPaths.find_file(rails_app.root.to_s, concern_name)
        source = RailsAiContext::SafeFile.read(path)
        return nil unless source

        # The concern module's own methods, not a nested class's; a concern
        # that has none of its own is its `module ClassMethods`.
        all = Introspectors::ActionResolver.methods_in(source)
        owner = Introspectors::DeclaredConstant.named(source, concern_name)
        methods = [ owner, "#{owner}::ClassMethods" ].lazy.map do |candidate|
          Introspectors::ActionResolver.own_methods(all, candidate)
            .select { |m| m[:scope] == :instance && m[:visibility] == :public && !m[:name].to_s.start_with?("_") }
            .map { |m| m[:name].to_s }.uniq
        end.find(&:any?)
        methods&.any? ? methods : nil
      end

      private_class_method def self.extract_model_structure(model_name)
        path = relative_model_path(model_name)
        full_path = resolved_model_path(model_name)
        source = RailsAiContext::SafeFile.read(full_path) or return nil

        source_lines = RailsAiContext::RubySource.code_only(source).lines
        # A def's kind comes from the walk: a regex cannot see `class << self`,
        # `def Name.x`, or a def that only extends a scope.
        def_scopes = Introspectors::ActionResolver.methods_in(source).to_h { |m| [ m[:location], m[:scope] ] }
        sections = []
        current_section = nil
        current_start = nil

        source_lines.each_with_index do |line, idx|
          # Anything the listeners cannot scope: a section is a run of lines, which no node carries.
          label = case line
          when /\A\s*(?:[a-z_]+\s+)*def\s/ then { class: "class methods", instance: "instance methods" }[def_scopes[idx + 1]]
          when /\A\s*class\s+(?!<<)/, /\A\s*[A-Z][\w:]*\s*=\s*Class\.new\b/ then "class definition"
          when /\A\s*(include|extend|prepend)\s/ then "includes"
          when /\A\s*[A-Z_]+\s*=/ then "constants"
          when /\A\s*(belongs_to|has_many|has_one|has_and_belongs_to_many)\s/ then "associations"
          when /\A\s*(validates|validate)\s/ then "validations"
          when /\A\s*scope\s/ then "scopes"
          when /\A\s*(enum|encrypts|normalizes|has_secure_password|has_one_attached|has_many_attached)\s/ then "macros"
          when /\A\s*(before_|after_|around_)/ then "callbacks"
          when /\A\s*private\s*$/ then "private"
          end

          if label && label != current_section
            sections << { start: current_start, end: idx, label: current_section } if current_section
            current_section = label
            current_start = idx + 1
          end
        end
        sections << { start: current_start, end: source_lines.size, label: current_section } if current_section

        { path: path, total_lines: source_lines.size, sections: sections }
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "extract_model_structure")
      end
    end
  end
end
