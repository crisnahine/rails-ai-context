# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetSchema < BaseTool
      tool_name "rails_get_schema"
      description "Get database schema: tables, columns, types, indexes, foreign keys. " \
        "Use when: writing migrations, checking column types/constraints, understanding table relationships. " \
        "Filter to one table with table:\"users\", control detail with detail:\"summary\"|\"standard\"|\"full\"."

      input_schema(
        properties: {
          table: {
            type: "string",
            description: "Specific table name for full detail. Omit for overview."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level. summary: table names + column counts. standard: table names + column names/types (default). full: everything including indexes, FKs, comments."),
          limit: {
            type: "integer",
            description: "Max tables to return when listing. Default: 50 for summary, 25 for standard, 10 for full."
          },
          offset: {
            type: "integer",
            description: "Skip this many tables for pagination. Default: 0."
          },
          format: {
            type: "string",
            enum: %w[json markdown],
            description: "Output format. Default: markdown."
          }
        }
      )

      guide_row(
        order: 6,
        mcp: "rails_get_schema(table:\"X\")",
        cli_args: "table=X",
        summary: "Columns with [indexed]/[unique]/[encrypted]/[default] hints"
      )

      annotations(
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: false
      )

      def self.call(table: nil, detail: "standard", limit: nil, offset: 0, format: "markdown", server_context: nil)
        fetch_section(:schema, subject: "Schema introspection") do |schema|
          tables = schema[:tables] || {}

          # Every read of the shared cache deep-copies the whole payload, so
          # the listing reads it once and hands the copy down.
          ctx = cached_context
          models_data = Payload.models(ctx)

          total = tables.size

          # Single table - case-insensitive lookup with model name normalization
          # Accepts: "users", "Users", "User" (model name → pluralized+underscored table)
          if table
            table_down = table.downcase
            # "Post" and "Admin::ActionLog" are model names here, and the model
            # tier knows the table each of them reads.
            answer = RailsAiContext::Introspectors::TableName.of_model(table, models_data)
            table_as_table = answer.table
            _, table_key, table_data, listed_as = Payload.schema_tables(schema).find { |_, k, _|
              k.downcase == table_down || k == table_as_table || k == table.underscore
            } || Payload.table_holders(schema, table).first
            databases = table_data ? Payload.schema_databases(schema, table_key) : []
            database = databases.join(", ") unless databases == [ "primary" ]
            table_key ||= table
            unless table_data
              # A table db/schema.rb declares and the connection does not have
              # is not a misspelling: the migration that adds it has not run
              # here, and "Did you mean 'comments'?" sends the reader to fix
              # the wrong thing.
              # The key is the caller's own string when nothing matched, and
              # the declared names are table names: `OrderComments` and
              # `order_comments` are the same request.
              declared = table_key.to_s.underscore
              if declared_not_connected(schema).include?(declared)
                return text_response("Table '#{declared}' is declared in #{dump_name(schema)}. #{shared_dump_note(schema, [ declared ])}") if schema[:shared_dump]

                return text_response(
                  "Table '#{declared}' is declared in #{schema[:declared_in] || "db/schema.rb"} and missing from the connected database. " \
                  "#{pending_for_table(schema, declared)}" \
                  "Run `rails db:migrate`, or pass `--no-boot` to read the declaration instead."
                )
              end

              if answer.set_by && !table_as_table
                return text_response("The table of `#{table}` is set by `#{answer.set_by}`, which the static tier did not read; pass the table name.")
              end

              recovery = "Call rails_get_schema(detail:\"summary\") to see all tables"
              # Rails' own schema.rb dumper writes no view; only a gem such as scenic adds them.
              if Payload.parsed_schema?(schema)
                recovery += ". Without a connection a view is listed only when the dump records it: structure.sql does, schema.rb only through a gem such as scenic"
              end
              return not_found_response("Table", table, Payload.schema_tables(schema).map { |_, name, _| name }.uniq.sort, recovery_tool: recovery,
                                                                                                         note: [ Payload.missing_qualified_table(schema, table), Payload.skipped_calls_note(schema, table) ].compact.join("\n\n").presence,
                                                                                                         verdict: (Payload.skipped_calls(schema).any? ? "is not in the schema the replay built" : "not found"))
            end
            # Databases holding the same table read as one; ones that differ each show their own.
            groups = Payload.schema_tables(schema).select { |_, name, _| name == table_key }
              .group_by { |_, _, data| data }.map { |data, rows| [ rows.map { |db, _, _| db || "primary" }, data ] }
            if groups.size > 1
              if format == "json"
                return json_response({ table: table_key, databases: groups.flat_map { |dbs, data| dbs.map { |db| [ db, data.except(:unread_calls) ] } }.to_h,
                                       fk_ignore_pattern_note: fk_pattern_text(schema, *groups.map(&:last)) }.compact)
              end

              output = groups.map do |dbs, data|
                in_db = models_data.select { |_, model| model.is_a?(Hash) && model[:table_name] == table_key && Payload.model_databases(schema, model).intersect?(dbs) }
                format_table_markdown(table_key, data, in_db, schema[:enum_types], schema[:search_path], listed_as: listed_as, schema: schema)
                  .sub("\n\n", "\n\n**Database:** #{dbs.join(", ")}\n")
              end.join("\n\n")
            else
              return json_response(table_data.except(:unread_calls).merge({ database: database, fk_ignore_pattern_note: fk_pattern_text(schema, table_data) }.compact)) if format == "json"

              output = format_table_markdown(table_key, table_data, models_data, schema[:enum_types], schema[:search_path],
                                             listed_as: listed_as, schema: schema, database: (databases.first if databases.size == 1))
              output = output.sub("\n\n", "\n\n**Database:** #{database}\n") if database
            end
            # Cross-reference hint for AI: suggest next tool call
            model_refs = models_for_table([ table_key, listed_as ], models_data, schema: schema, database: (databases.first if databases.size == 1))
            hint = next_hint(pointer("rails_get_model_details", %(model:"#{model_refs.first}"), "for associations, validations, scopes.")) if model_refs.any?
            output += "\n\n#{hint}" if hint
            return text_response(output)
          end

          case detail
          when "summary"
            page = paginate(tables.keys.sort, offset: offset, limit: limit, default_limit: 50)
            paginated = page[:items]
            return json_page_response(schema, tables, paginated, models_data) if format == "json"

            if paginated.empty? && total > 0
              return text_response("No tables at offset #{page[:offset]}. Total: #{total}. Use `offset:0` to start over.")
            end

            lines = [ "# Schema Summary (#{Introspectors::SchemaConventions.relations_phrase(tables)})", "" ]
            lines << "**Adapter:** #{RailsAiContext::SchemaAdapter.label_with_reason(ctx)}" if schema[:adapter]
            lines.concat(static_source_lines(schema))
            paginated.each do |name|
              data = tables[name]
              col_count = data[:columns]&.size || 0
              idx_count = data[:indexes]&.size || 0
              lines << "- **#{name}**#{relation_suffix(data)} - #{count_phrase(col_count, "column")}, #{count_phrase(idx_count, "index", plural: "indexes")}"
            end
            coverage = model_coverage_lines(tables, models_data, schema)
            lines.concat([ "" ] + coverage) if coverage.any?
            lines.concat(secondary_databases_lines(schema, ctx))
            # paginate words the range, so every paged tool says which rows it holds.
            unless page[:hint].empty?
              lines << "" << page[:hint] << "_Use `table:\"name\"` for full detail._"
            end
            text_response(lines.join("\n"))

          when "standard"
            # Sort by column count (most complex first) - AI agents care about big tables first
            sorted = tables.keys.sort_by.with_index { |name, i| [ -(tables[name][:columns]&.size || 0), i ] }
            page = paginate(sorted, offset: offset, limit: limit, default_limit: 25)
            paginated = page[:items]
            return json_page_response(schema, tables, paginated, models_data) if format == "json"

            if paginated.empty? && total > 0
              return text_response("No tables at offset #{page[:offset]}. Total tables: #{total}. Use `offset:0` to start from the beginning.")
            end

            lines = [ "# Schema (#{Introspectors::SchemaConventions.relations_phrase(tables)}, showing #{paginated.size})", "" ]
            lines.concat(static_source_lines(schema))
            paginated.each do |name|
              data = tables[name]
              # The id is implied; every other column is listed.
              hidden_cols = %w[id]

              # A unique index on several columns constrains the set, so each names its partners.
              # [indexed] means the column leads an index; a trailing one names what it sits behind.
              indexed_cols = RailsAiContext::Introspectors::SchemaConventions.lookup_indexed_columns(data)
              # A partial unique index constrains only the rows its WHERE
              # picks; each column keeps every condition, and nil for none wins.
              unique_cols = {}
              unique_with = Hash.new { |hash, key| hash[key] = [] }
              trailing = Hash.new { |hash, key| hash[key] = [] }
              column_names = (data[:columns] || []).to_set { |col| col[:name].to_s }
              shown = ->(key) { column_names.include?(key) ? key : "`#{key}`" }
              (data[:indexes] || []).each do |idx|
                idx_cols = Array(idx[:columns]).map(&:to_s)
                # An expression key hints no column of its own, but it is a
                # partner, named as the expression.
                columns_in = idx_cols.select { |col| column_names.include?(col) }
                if idx[:unique] && idx_cols.size == 1
                  columns_in.each do |col|
                    (unique_cols[col] ||= []) << idx[:where]
                  end
                elsif idx[:unique]
                  columns_in.each { |col| unique_with[col] << [ (idx_cols - [ col ]).map(&shown), idx[:where] ] }
                else
                  idx_cols.each_with_index do |col, i|
                    trailing[col] << idx_cols.first(i).map(&shown) if i.positive? && column_names.include?(col)
                  end
                end
              end

              # Detect encrypted columns from model data
              encrypted_cols = Set.new
              model_refs = models_for_table(name, models_data, schema: schema, database: "primary")
              model_refs.each do |model_name|
                (models_data.dig(model_name, :encrypts) || []).each { |f| encrypted_cols.add(f) }
              end

              cols = (data[:columns] || [])
                .reject { |c| hidden_cols.include?(c[:name]) }
                .map do |c|
                  hints = []
                  wheres = unique_cols[c[:name]]
                  wheres = [ nil ] if wheres&.include?(nil)
                  wheres&.uniq&.each { |where| hints << "unique#{RailsAiContext::Introspectors::SchemaConventions.where_clause(where)}" }
                  hints << "indexed" if indexed_cols.include?(c[:name]) && !unique_cols.key?(c[:name])
                  partners = unique_cols.key?(c[:name]) ? [] : unique_with.fetch(c[:name], []).uniq { |others, where| [ others.sort, where ] }
                  partners.each { |others, where| hints << "unique with #{others.join(', ')}#{RailsAiContext::Introspectors::SchemaConventions.where_clause(where)}" }
                  # Only for a column no other hint places in an index.
                  unless indexed_cols.include?(c[:name]) || unique_cols.key?(c[:name]) || partners.any?
                    trailing.fetch(c[:name], []).uniq.each { |before| hints << "in index after #{before.join(', ')}" }
                  end
                  hints << "encrypted" if encrypted_cols.include?(c[:name])
                  # The database computes a generated column, so a write to it fails.
                  hints << (c[:stored] ? "generated, stored" : "generated") if c.key?(:generated)
                  # Show default value if present
                  if c.key?(:default) && !c[:default].nil? && c[:default] != ""
                    hints << "default: #{c[:default]}"
                  end
                  # A clause can hold a column list, so clauses part with a semicolon.
                  hint_str = hints.any? ? " [#{hints.join('; ')}]" : ""
                  # An array column reads `string[]`, as the table view writes it.
                  type = c[:type] && c[:array] ? "#{c[:type]}[]" : c[:type]
                  "#{[ c[:name], type ].compact.join(':')}#{hint_str}"
                end.join(", ")
              # Inline model info so AI doesn't need a separate get_model_details call
              # Every model on the table, richest first: an STI child or a
              # namespaced second model shares the table, and stopping at the
              # first in payload order can name the emptier one.
              usable = model_refs.filter_map do |mname|
                md = models_data[mname]
                next unless md.is_a?(Hash) && !md[:error]

                [ mname, md[:associations]&.size || 0, md[:validations]&.size || 0 ]
              end
              usable = usable.sort_by.with_index { |(_, a, v), i| [ -(a + v), i ] }
              model_info = if usable.any?
                shown = usable.first(5).map { |mname, a, v| "**#{mname}** (#{a} assoc, #{v} val)" }.join(", ")
                more = usable.size > 5 ? " (+#{usable.size - 5} more)" : ""
                " → #{shown}#{more}"
              else
                ""
              end
              key = data[:primary_key] && data[:primary_key] != "id" ? " (primary key: #{RailsAiContext::Introspectors::SchemaConventions.primary_key_label(data[:primary_key])})" : ""
              lines << "### #{name}#{key}#{relation_suffix(data)}#{model_info}"
              lines << cols unless cols.empty? && data[:columns].blank?
              lines << ""
            end

            coverage = model_coverage_lines(tables, models_data, schema)
            lines.concat(coverage + [ "" ]) if coverage.any?
            lines.concat(secondary_databases_lines(schema, ctx))
            lines << page[:hint] unless page[:hint].empty?
            lines << "_Use `detail:\"summary\"` for all #{Introspectors::SchemaConventions.relations_phrase(tables)}, `detail:\"full\"` for indexes/FKs, or `table:\"name\"` for one table._" if total > page[:limit]
            text_response(lines.join("\n"))

          when "full"
            page = paginate(tables.keys.sort, offset: offset, limit: limit, default_limit: 10)
            paginated = page[:items]
            return json_page_response(schema, tables, paginated, models_data) if format == "json"

            if paginated.empty? && total > 0
              return text_response("No tables at offset #{page[:offset]}. Total: #{total}. Use `offset:0` to start over.")
            end

            lines = [ "# Schema Full Detail (#{paginated.size} of #{Introspectors::SchemaConventions.relations_phrase(tables)})", "" ]
            lines.concat(static_source_lines(schema))
            paginated.each do |name|
              lines << format_table_markdown(name, tables[name], models_data, schema[:enum_types], schema[:search_path], schema: schema, database: "primary")
              lines << ""
            end
            coverage = model_coverage_lines(tables, models_data, schema)
            lines.concat(coverage + [ "" ]) if coverage.any?
            lines.concat(secondary_databases_lines(schema, ctx))
            unless page[:hint].empty?
              lines << page[:hint]
            end
            text_response(lines.join("\n"))
          end
        end
      end

      # Rails builds no model for a has_and_belongs_to_many join table, so one
      # is not a table whose model is missing. The name is the two tables
      # sorted, unless the association writes :join_table itself. unnamed: the
      # models whose join table a computed table name leaves unknown.
      private_class_method def self.habtm_join_tables(models)
        unnamed = []
        names = models.each_with_object(Set.new) do |(name, data), found|
          next unless data.is_a?(Hash)

          Array(data[:associations]).each do |assoc|
            next unless assoc[:type].to_s == "has_and_belongs_to_many"

            options = assoc[:options].is_a?(Hash) ? assoc[:options] : {}
            if (declared = assoc[:join_table] || options[:join_table])
              found << declared.to_s
              next
            end
            unless data[:table_name]
              unnamed |= [ name ]
              next
            end

            written = assoc[:class_name] || options[:class_name] || assoc[:name].to_s.camelize.singularize
            other = RailsAiContext::Introspectors::TableName.resolve_class(written, name) { |candidate| candidate if models.key?(candidate) }
            other_table = RailsAiContext::Introspectors::TableName.of_model(other, models).table
            other_table ? found << RailsAiContext::Introspectors::HabtmJoinTables.join_table_name(data[:table_name], other_table) : unnamed |= [ name ]
          end
        end
        { names: names, unnamed: unnamed }
      rescue => e
        RailsAiContext.debug_fail(e, { names: Set.new, unnamed: [] }, label: "habtm_join_tables")
      end

      # Tables a gem creates and declares its model for, by the names its install migration uses.
      GEM_TABLES = {
        "good_job" => /\Agood_job/, "doorkeeper" => /\Aoauth_(?:applications|access_grants|access_tokens|openid_requests)\z/,
        "solid_queue" => /\Asolid_queue_/, "solid_cache" => /\Asolid_cache_/, "solid_cable" => /\Asolid_cable_/,
        "activestorage" => /\Aactive_storage_/, "actiontext" => /\Aaction_text_/, "actionmailbox" => /\Aaction_mailbox_/,
        "noticed" => /\Anoticed_/, "delayed_job_active_record" => /\Adelayed_jobs\z/,
        "friendly_id" => /\Afriendly_id_slugs\z/, "closure_tree" => /_hierarchies\z/,
        "paper_trail" => /\Aversions\z/, "acts-as-taggable-on" => /\A(?:tags|taggings)\z/, "pghero" => /\Apghero_/
      }.freeze

      # {gem => its tables}, for each gem the app's lockfile or Gemfile has.
      private_class_method def self.gem_owned(tables)
        lock = RailsAiContext::GemLock.for(rails_app.root)
        GEM_TABLES.each_with_object({}) do |(gem, pattern), found|
          owned = tables.grep(pattern)
          found[gem] = owned if owned.any? && lock.present?(gem)
        end
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "gem_owned")
      end

      # The same, for a habtm declared outside the model files: a lib patch, an engine.
      private_class_method def self.declared_join_tables(models)
        RailsAiContext::Introspectors::HabtmJoinTables.declared(rails_app.root, models)
      rescue => e
        RailsAiContext.debug_fail(e, Set.new, label: "declared_join_tables")
      end

      # A table name is not a table: in a multi-database app the primary's
      # `settings` and analytics' `settings` are two, and a model reads the one
      # its database holds. `database` keeps the models that read that one.
      private_class_method def self.models_for_table(table_names, models, schema: nil, database: nil)
        models.select do |_, d|
          d.is_a?(Hash) && Array(table_names).compact.include?(d[:table_name]) &&
            (database.nil? || Payload.model_databases(schema, d).include?(database))
        end.keys
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "models_for_table")
      end

      # Booted, the loaded models a gem defines on the table, as "Name (the x gem's)". Loads no class.
      private_class_method def self.gem_models_for_table(table_names)
        return [] unless booted_app? && defined?(ActiveRecord::Base)

        root = rails_app.root.to_s
        Introspectors::DeclaredConstant.carried(ActiveRecord::Base.descendants).filter_map do |model|
          next if model.name.nil? || model.abstract_class? || !Array(table_names).compact.include?(model.table_name)

          path = runtime_constant_path(model.name)
          spec = path && RailsAiContext::PortablePath.gem_file?(path, root) && owning_gem(path)
          "#{model.name} (the #{spec.name} gem's)" if spec
        rescue => e
          # A computed table name may be what raised, and it costs only that model.
          RailsAiContext.debug_fail(e, nil, label: "gem_models_for_table")
        end.sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "gem_models_for_table")
      end

      # The pending migrations named after the table, or all of them when none
      # is: a migration that adds a table is not always named for it.
      private_class_method def self.pending_for_table(schema, table)
        pending = Array(schema[:pending_migrations])
        return "" if pending.empty?

        named = pending.select { |m| m[:name].to_s.underscore.include?(table) }
        named = pending if named.empty?
        shown = named.first(5).map { |m| "#{m[:version]} #{m[:name]}".strip }.join(", ")
        more = named.size > 5 ? " (+#{named.size - 5} more)" : ""
        "Pending: #{shown}#{more}. "
      end

      # The tables db/schema.rb declares that the connected database does not
      # have. Empty unless both sides are known, which is the booted tier
      # with a schema file to read.
      private_class_method def self.declared_not_connected(schema)
        declared = schema[:declared_tables]
        return [] unless declared.is_a?(Array)

        declared.map(&:to_s) - (schema[:tables] || {}).keys.map(&:to_s)
      end

      # Static-parse extras: the SQL dialect the dump was written in, the
      # schema version recorded by the dump, and migration files it doesn't
      # cover - the static-tier stand-ins for a live connection's answers.
      private_class_method def self.note_lines(schema)
        lines = schema[:note].to_s.empty? ? [] : [ "_#{schema[:note]}_" ]
        lines << "**Extensions:** #{schema[:extensions].join(', ')}" if schema[:extensions]&.any?
        # The context keeps a search path only when it holds more than public.
        lines << "**Search path:** #{schema[:search_path].join(', ')}" if schema[:search_path].is_a?(Array)
        lines << FK_PATTERN_NOTE if schema[:fk_ignore_pattern_unread]
        lines
      end

      FK_PATTERN_TEXT = "This app sets SchemaDumper.fk_ignore_pattern, which a read without booting cannot apply: a foreign key's name is left " \
                        "out only where it matches Rails' default (fk_rails_ and ten hex digits), so a booted read may hide a name listed here " \
                        "or list one hidden here."
      FK_PATTERN_NOTE = "_#{FK_PATTERN_TEXT}_"

      # One test for both one-table paths, so a table whose copies differ
      # across databases carries the note a table in one database does.
      private_class_method def self.fk_pattern_text(schema, *tables)
        FK_PATTERN_TEXT if schema[:fk_ignore_pattern_unread] && tables.any? { |data| data[:foreign_keys]&.any? }
      end

      # The dump a static parse read, from its own note when nothing else names it.
      private_class_method def self.dump_name(schema)
        schema[:declared_in] || schema[:note].to_s[/\AParsed from (\S+)/, 1] || "db/schema.rb"
      end

      # A table the shared dump declares that the connected database lacks may be the other database's,
      # so it is no sign the connected one is behind.
      private_class_method def self.shared_dump_lines(schema)
        absent = schema[:connected_tables]&.zero? ? (schema[:tables] || {}).keys.map(&:to_s) : declared_not_connected(schema)
        return [] if absent.empty?

        [ "_#{shared_dump_note(schema, absent)}_" ]
      end

      private_class_method def self.shared_dump_note(schema, absent)
        shared = schema[:shared_dump]
        "#{shared[:primary]} and #{shared[:other]} both dump to #{dump_name(schema)}, so it may describe #{shared[:other]}. " \
          "Not in #{shared[:primary]}: #{names_phrase(absent)}."
      end

      private_class_method def self.names_phrase(names)
        "#{names.sort.first(5).join(', ')}#{" (+#{names.size - 5} more)" if names.size > 5}"
      end

      private_class_method def self.static_source_lines(schema)
        lines = note_lines(schema)
        lines << "**Dialect:** #{schema[:dialect]}" if schema[:dialect] && schema[:dialect] != "unknown"
        lines << "**Schema version:** #{schema[:schema_version]}" if schema[:schema_version]
        # The header pairs a live table count with the version stamp read off
        # db/schema.rb, and nothing joined the two: at that migration the app
        # has the table the database is missing.
        missing = declared_not_connected(schema)
        if schema[:shared_dump]
          lines.concat(shared_dump_lines(schema))
        else
          if missing.any?
            declared_total = Array(schema[:declared_tables]).size
            connected_total = Introspectors::SchemaConventions.table_count(schema[:tables] || {})
            lines << "_#{schema[:declared_in] || "db/schema.rb"} declares #{count_phrase(declared_total, "table")}; the connected database has " \
                     "#{connected_total}. Missing: #{names_phrase(missing)}. Run `rails db:migrate`._"
          end
          # A database that holds none of the tables the dump lists is created
          # but not migrated, and the listing above is the dump's.
          if schema[:connected_tables]&.zero? && (declared_total = Introspectors::SchemaConventions.table_count(schema[:tables] || {})).positive?
            lines << "_#{dump_name(schema)} declares #{count_phrase(declared_total, "table")}; the connected database has none of them. Run `rails db:migrate`._"
          end
        end
        if schema[:pending_unknown]
          lines << "**Pending migrations:** not known: #{schema[:pending_unknown]}"
        elsif schema[:pending_migrations].is_a?(Array)
          pending = schema[:pending_migrations]
          if pending.any?
            lines << "**Pending migrations:** #{pending_phrase(pending)}"
          elsif schema[:schema_version]
            lines << "**Pending migrations:** none"
          end
        end
        lines
      end

      # Rails 8 multi-database apps dump each secondary database (queue,
      # cache, cable) to its own schema/structure file. This tool targets the
      # primary database's tables in detail, so secondaries get a compact
      # one-line-per-database summary rather than full column detail.
      private_class_method def self.secondary_databases_lines(schema, ctx)
        secondary = schema[:secondary_databases]
        return [] unless secondary

        lines = [ "", "## Secondary databases", "" ]
        secondary.each do |name, db|
          label = "**#{name}**#{Payload.named_database_mark(ctx, name)}"
          next lines << "- #{label}: #{db[:note]}" if db[:tables].blank?

          pending = Array(db[:pending_migrations])
          pending_text = pending.any? ? "; pending migrations: #{pending_phrase(pending)}" : ""
          lines << "- #{label}: #{Introspectors::SchemaConventions.relations_phrase(db[:tables])} (#{db[:tables].keys.join(', ')}) - #{db[:note]}#{pending_text}"
        end
        lines
      end

      private_class_method def self.pending_phrase(pending)
        more = pending.size > 5 ? " (+#{pending.size - 5} more)" : ""
        "#{pending.size} - #{pending.first(5).map { |m| m[:version] }.join(', ')}#{more}"
      end

      # One JSON shape for every detail level: the schema as introspected,
      # with :tables cut down to the page the same pagination produced for
      # markdown. `detail` still decides how many tables a page holds.
      private_class_method def self.json_page_response(schema, tables, names, models = {})
        # unread_calls is the static reader's note to validate; the booted tier has none.
        page = names.to_h { |name| [ name, tables[name].is_a?(Hash) ? tables[name].except(:unread_calls) : tables[name] ] }
        coverage = model_coverage(tables, models, schema)
        # The app-wide lists repeat each table's own rows; a page keeps its tables' only.
        listed = %i[check_constraints generated_columns].filter_map do |key|
          [ key, schema[key].select { |row| page.key?(row[:table].to_s) } ] if schema[key].is_a?(Array)
        end
        base = schema.except(:fk_ignore_pattern_unread)
        base = base.merge(fk_ignore_pattern_note: FK_PATTERN_TEXT) if schema[:fk_ignore_pattern_unread]
        json_response(base.merge(tables: page, **listed.to_h, gem_owned_tables: coverage[:gems], tables_without_model_file: coverage[:unclaimed],
                                   habtm_join_tables_unnamed: coverage[:unnamed_joins]))
      end

      COVERAGE_CAP = 15

      # Over every table, not the page: which ones no model file claims, and
      # of those, which a gem the app bundles owns.
      private_class_method def self.model_coverage(tables, models, schema = nil)
        # A view or virtual table often has no model and is still read, so only tables count.
        database = ("primary" if schema)
        # A base the gem may not read could own any table, so none can be said to lack a model.
        return { gems: {}, unclaimed: [], unnamed_joins: [] } if models.any? { |_, d| d.is_a?(Hash) && d[:hidden_base] }

        joins = habtm_join_tables(models)
        unclaimed = tables.keys.sort.select { |name| !tables[name][:kind] && models_for_table(name, models, schema: schema, database: database).empty? } -
                    joins[:names].to_a
        unclaimed -= declared_join_tables(models).to_a if unclaimed.any?
        # A file the walk could not read claims no table, but it is still a model file.
        unclaimed -= models.filter_map { |_, d| d[:table_name] || Introspectors::TableName.stem(d[:file]) if d.is_a?(Hash) && d[:error] && d[:file] }
        gems = gem_owned(unclaimed)
        { gems: gems, unclaimed: unclaimed - gems.values.flatten, unnamed_joins: joins[:unnamed] }
      end

      private_class_method def self.model_coverage_lines(tables, models, schema = nil)
        coverage = model_coverage(tables, models, schema)
        lines = coverage[:gems].map { |gem, owned| "Tables the #{gem} gem owns: #{capped(owned)}" }
        unclaimed = coverage[:unclaimed]
        if unclaimed.any?
          lines << "\u26A0 **Tables with no model file in this app**: #{capped(unclaimed)}"
          lines << "A gem that owns a table declares its model in the gem, so check the Gemfile before " \
                   "treating one of these as dead."
          coverage[:unnamed_joins].each do |model|
            lines << "`#{model}` has a has_and_belongs_to_many whose other table is computed, so a join table in this list may be its."
          end
        end
        lists = [ unclaimed, *coverage[:gems].values ]
        if lists.any? { |list| list.size > COVERAGE_CAP }
          lines << "_`format:\"json\"` lists all #{unclaimed.size} in `tables_without_model_file` and the gems' in `gem_owned_tables`._"
        end
        lines
      end

      private_class_method def self.capped(names)
        return names.join(", ") if names.size <= COVERAGE_CAP

        "#{names.first(COVERAGE_CAP).join(', ')}, and #{names.size - COVERAGE_CAP} more"
      end

      # The type as a migration declares it: `decimal(10,2)`, `string, limit: 20`.
      private_class_method def self.column_type_label(col)
        label = col[:type].to_s
        sizes = [ col[:precision], col[:scale] ].compact
        label += "(#{sizes.join(',')})" if col[:precision]
        label += ", precision: nil" if col.key?(:precision) && col[:precision].nil?
        label += "[]" if col[:array]
        label += ", limit: #{col[:limit]}" if col[:limit]
        label += ", size: #{col[:size]}" if col[:size]
        label += ", unsigned" if col[:unsigned]
        label += ", collation: #{col[:collation]}" if col[:collation]
        label += ", enum_type: #{col[:enum_type]}" if col[:enum_type]
        label
      end

      # Options are joined by semicolons because a value can list columns.
      private_class_method def self.index_options_text(idx)
        parts = []
        parts << "using: #{idx[:using]}" if idx[:using]
        parts << "type: #{idx[:type]}" if idx[:type]
        parts << "include: #{idx[:include].join(', ')}" if idx[:include]
        %i[order opclass length].each do |key|
          parts << "#{key}: #{idx[key].map { |column, value| "#{column} #{value}" }.join(', ')}" if idx[key]
        end
        parts << "nulls not distinct" if idx[:nulls_not_distinct]
        parts.any? ? " - #{parts.join('; ')}" : ""
      end

      RELATION_KINDS = { "view" => "View", "materialized_view" => "Materialized view", "virtual_table" => "Virtual table" }.freeze

      # What a listed name is when it is not a plain table.
      private_class_method def self.relation_suffix(data)
        label = case data[:kind]
        when "virtual_table" then "#{data[:module]} virtual table".strip
        when "view", "materialized_view" then RELATION_KINDS[data[:kind]].downcase
        else "not dumped" if data[:not_dumped]
        end
        label ? " (#{label})" : ""
      end

      private_class_method def self.index_lines(data)
        return [] unless data[:indexes]&.any?

        [ "", "### Indexes" ] + data[:indexes].map do |idx|
          unique = idx[:unique] ? " (unique)" : ""
          "- `#{idx[:name]}` on (#{Array(idx[:columns]).join(', ')})#{unique}#{RailsAiContext::Introspectors::SchemaConventions.where_clause(idx[:where])}#{index_options_text(idx)}"
        end
      end

      # listed_as: the listing's name for a table asked for by its qualified name.
      private_class_method def self.format_table_markdown(name, data, models, enum_types = nil, search_path = nil, listed_as: nil, schema: nil, database: nil)
        columns = data[:columns] || []
        # Null shows for every typed table; Default only when some column has one
        has_defaults = columns.any? { |c| c.key?(:default) && !c[:default].nil? }

        model_refs = models_for_table([ name, listed_as ], models, schema: schema, database: database)
        lines = [ "## #{RELATION_KINDS.fetch(data[:kind].to_s, "Table")}: #{name}", "" ]
        shown_refs = model_refs.any? ? model_refs : gem_models_for_table([ name, listed_as ])
        lines << "**Models:** #{shown_refs.join(', ')}" if shown_refs.any?
        # The listing marks these [encrypted]; a column the database holds as
        # ciphertext reads differently from what the model hands back.
        column_names = columns.map { |c| c[:name].to_s }
        encrypted = model_refs.flat_map { |m| Array(models.dig(m, :encrypts)).map(&:to_s) }.uniq & column_names
        lines << "**Encrypted:** #{encrypted.map { |c| "`#{c}`" }.join(', ')} (`encrypts`: ciphertext in the database)" if encrypted.any?
        lines << "**Module:** #{data[:module]}" if data[:module]
        lines << "**Primary key:** #{RailsAiContext::Introspectors::SchemaConventions.primary_key_label(data[:primary_key])}" if data[:primary_key]
        lines << "**Comment:** #{data[:comment]}" if data[:comment]
        if data[:not_dumped]
          lines << "The schema dumper could not describe this table (#{data[:not_dumped]}), so the dump holds no columns for it."
        elsif data[:sql] && columns.empty?
          lines << "A view's columns are read from the database, and this answer has no connection: boot the app to list them."
        end
        # A table right after a paragraph line would read as part of it.
        lines << "" if lines.size > 2
        definition = data[:sql] ? [ "### Definition", "```sql", data[:sql], "```" ] : []
        if columns.empty? && (data[:sql] || data[:not_dumped])
          indexes = index_lines(data)
          return lines.concat(indexes.any? ? indexes.drop(1) + [ "" ] : []).concat(definition).join("\n").rstrip
        end

        has_comments = columns.any? { |c| c[:comment] && !c[:comment].to_s.empty? }
        # A virtual table's module, not a column type, decides what its columns hold.
        typed = columns.any? { |c| c[:type] }
        header = typed ? "| Column | Type | Null" : "| Column"
        sep = typed ? "|--------|------|-----" : "|--------"
        header += " | Default" if has_defaults
        sep += "-|---------" if has_defaults
        header += " | Comment" if has_comments
        sep += "-|---------" if has_comments
        lines << "#{header} |" << "#{sep}|"

        columns.each do |col|
          nullable = col.key?(:null) ? (col[:null] ? "yes" : "**NO**") : "yes"
          line = typed ? "| #{col[:name]} | #{column_type_label(col)} | #{nullable}" : "| #{col[:name]}"
          if has_defaults
            default_val = col[:default]
            display_default = default_val == "" ? '""' : default_val
            line += " | #{display_default}"
          end
          line += " | #{table_cell(col[:comment]).gsub(/\s*\n\s*/, ' ')}" if has_comments
          lines << "#{line} |"
        end
        if data[:inherits_unresolved]&.any?
          parents = data[:inherits_unresolved].map { |parent| "`#{parent}`" }.join(", ")
          lines << "" << "Inherits from #{parents}, which the structure.sql dump does not define: its columns are not shown."
        end

        lines.concat(index_lines(data))

        if data[:unique_constraints]&.any?
          lines << "" << "### Unique constraints"
          data[:unique_constraints].each do |constraint|
            deferrable = constraint[:deferrable] ? ", deferrable: #{constraint[:deferrable]}" : ""
            nulls = constraint[:nulls_not_distinct] ? ", nulls not distinct" : ""
            lines << "- `#{constraint[:name]}` on (#{Array(constraint[:columns]).join(', ')})#{deferrable}#{nulls}"
          end
        end

        if data[:foreign_keys]&.any?
          lines << "" << "### Foreign keys"
          data[:foreign_keys].each do |fk|
            actions = fk.slice(:name, :on_delete, :on_update, :deferrable, :validate).map { |key, value| "#{key}: #{value}" }
            lines << "- `#{RailsAiContext::Introspectors::SchemaConventions.key_text(fk[:column])}` → " \
                     "`#{fk[:to_table]}.#{RailsAiContext::Introspectors::SchemaConventions.key_text(fk[:primary_key])}`" \
                     "#{" (#{actions.join(', ')})" if actions.any?}"
          end
          lines << "" << FK_PATTERN_NOTE if schema&.dig(:fk_ignore_pattern_unread)
        end

        if data[:check_constraints]&.any?
          lines << "" << "### Check constraints"
          data[:check_constraints].each do |constraint|
            lines << "- #{"`#{constraint[:name]}`: " if constraint[:name]}#{constraint[:expression]}#{" (validate: false)" if constraint[:validate] == false}"
          end
        end

        if data[:exclusion_constraints]&.any?
          lines << "" << "### Exclusion constraints"
          data[:exclusion_constraints].each do |constraint|
            using = " USING #{constraint[:using]}" if constraint[:using]
            where = " WHERE (#{constraint[:where]})" if constraint[:where]
            lines << "- #{"`#{constraint[:name]}`: " if constraint[:name]}EXCLUDE#{using} (#{constraint[:expression]})#{where}" \
                     "#{" (deferrable: #{constraint[:deferrable]})" if constraint[:deferrable]}"
          end
        end

        enums = RailsAiContext::Introspectors::PgNaming.enums_used(enum_types, columns.filter_map { |c| c[:enum_type]&.to_s }, search_path)
        if enums.any?
          lines << "" << "### Enum types"
          enums.each { |enum| lines << "- `#{enum[:name]}`: #{Array(enum[:values]).join(', ')}" }
        end

        generated = columns.select { |c| c.key?(:generated) }
        if generated.any?
          lines << "" << "### Generated columns"
          generated.each do |col|
            expression = col[:generated].to_s.empty? ? "" : ": #{col[:generated]}"
            lines << "- `#{col[:name]}`#{expression} (#{col[:stored] ? "stored" : "virtual"})"
          end
        end

        lines.concat([ "" ] + definition) if definition.any?
        lines.join("\n")
      end
    end
  end
end
