# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetConcern < BaseTool
      tool_name "rails_get_concern"
      description "Get ActiveSupport::Concern details: public methods, included modules, and which models/controllers include it. " \
        "Use when: understanding shared behavior, checking concern interfaces, or finding where a concern is used. " \
        "Specify name:\"Searchable\" for full detail, or omit for a list of all concerns. Filter with type:\"model\" or type:\"controller\"."

      input_schema(
        properties: {
          name: {
            type: "string",
            description: "Concern module name (e.g. 'Searchable', 'Authenticatable'). Omit to list all concerns."
          },
          type: {
            type: "string",
            description: "Filter by concern type, the name each section heading of the listing prints: model for app/models/concerns/, mailer for app/mailers/concerns/, and for a concern outside every concerns directory the root it lives in (service for app/services, lib for lib). other: app/concerns itself, or a configured directory. all: everything (default)."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level, read when `name` is given. summary and standard (default): method signatures. full: method signatures with source code.")
        }
      )

      guide_row(
        order: 12,
        mcp: "rails_get_concern(name:\"X\", detail:\"full\")",
        cli_args: "name=X detail=full",
        summary: "Concern methods with source + which models include it"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      # Model and controller concerns lead because that is where most apps keep
      # most of them; anything else follows in discovery order.
      SECTION_ORDER = %w[model controller mailer job channel helper].freeze

      def self.call(name: nil, type: "all", detail: "standard", server_context: nil)
        blank = blank_name_response("name", name, kind: "concern")
        return blank if blank

        root = rails_app.root.to_s
        max_size = RailsAiContext.configuration.max_file_size

        # The heading prints the type camelized, so either spelling is taken.
        type = type.to_s.underscore unless type.nil?
        # No directory is named this long, and the searched paths would carry it whole.
        return text_response("No concerns of type `#{echo_input(type)}`.") if name_too_long?(type)

        concern_dirs = resolve_concern_dirs(root, type)
        outside = ConcernPaths.outside(root).select { |o| type.nil? || type == "all" || o.type == type }

        # The name is refused on its own terms. Deciding this inside the
        # directory loop meant an app with no concern directory answered
        # "not found" for a traversal.
        refused = refuse_name(name, root)
        return refused if refused

        if concern_dirs.empty? && outside.empty?
          types = ConcernPaths.types(root)
          if types.any? && !(type.nil? || type == "all")
            return text_response("No concerns of type `#{echo_input(type)}`. Types this app has: #{types.map { |t| "`#{t}`" }.join(', ')}.")
          end

          searched = searched_dirs(type)
          return text_response("No concern directories found: `concern_paths` is set to an empty list, so no directory was searched.") if searched.empty?

          return text_response("No concern directories found. Searched: #{searched.join(', ')}")
        end

        # Specific concern - full detail
        if name
          return show_concern(name, concern_dirs, root, max_size, detail, outside)
        end

        # List all concerns
        list_concerns(concern_dirs, root, outside)
      end

      private_class_method def self.refuse_name(name, root)
        return nil if name.nil? || name.to_s.empty?

        located = RailsAiContext::SafePath.locate(concern_relative(name), under: root, root: root)
        case located.refusal
        when :traversal then error_response("Path not allowed: #{echo_input(name)}")
        when :sensitive then error_response("Path not allowed: #{echo_input(name)} (sensitive file)")
        end
      end

      private_class_method def self.concern_relative(name)
        "#{name.to_s.underscore}.rb"
      end

      private_class_method def self.resolve_concern_dirs(root, type)
        dirs = ConcernPaths.resolve(root)
        return dirs if type.nil? || type == "all"

        dirs.select { |dir| ConcernPaths.type_for(dir, root) == type }
      end

      private_class_method def self.searched_dirs(type)
        # Configured paths replace discovery, so they are what was searched.
        configured = RailsAiContext.configuration.concern_paths
        return Array(configured).map(&:to_s) unless configured.nil?
        return [ "app/concerns/", "app/*/concerns/" ] if type.nil? || type == "all"
        return [ "app/concerns/", "any configured directory outside app/*/concerns" ] if type == "other"

        [ "app/#{type.pluralize}/concerns/" ]
      end

      private_class_method def self.show_concern(name, concern_dirs, root, max_size, detail, outside)
        relative = concern_relative(name)

        # One name can sit in more than one concerns directory - the default
        # glob returns every app/*/concerns - so every match is kept and the
        # ones below the first are named against the file that is read.
        matches = []
        # A file the name reaches that links out of the app is refused, unless the name finds its concern elsewhere.
        refused = nil

        concern_dirs.each do |dir|
          located = RailsAiContext::SafePath.locate(relative, under: dir, root: root, max_size: max_size)
          case located.refusal
          when :too_large
            next if matches.any?
            return text_response("Concern file too large: #{located.realpath} (#{File.size(located.realpath)} bytes, max: #{max_size})")
          when :sensitive
            next if matches.any?
            return error_response("Path not allowed: #{echo_input(name)} (sensitive file)")
          when :outside
            refused = "Path not allowed: #{echo_input(name)}"
            next
          when :missing then next
          end

          matches << [ located.realpath, located.relative, ConcernPaths.type_for(dir, root), dir ]
        end

        real_root = File.realpath(root).to_s
        outside_files(outside, real_root).each do |real, real_dir, concern_type|
          next unless real.delete_prefix("#{real_dir}/") == relative

          matches << [ real, real.delete_prefix("#{real_root}/"), concern_type, real_dir ]
        end
        sources = {}
        # The path spells a namespace's name too, and a namespace is no concern of its file.
        matches.reject! do |real, _relative, _type, dir|
          text = sources[real] = RailsAiContext::SafeFile.read(real) or next false
          real_dir = File.realpath(dir).to_s
          !ConcernPaths.names_in(real, real_dir, text).include?(ConcernPaths.name_for(real, real_dir, text))
        end

        # A file whose path does not spell its constant (a plugin's concerns/group.rb declaring
        # Plugin::Group) is found by the constant.
        declared = nil
        if matches.empty?
          concern_files(concern_dirs, outside, real_root).each do |real, real_dir, concern_type|
            sources[real] ||= RailsAiContext::SafeFile.read(real)
            found = ConcernPaths.names_in(real, real_dir, sources[real]).find { |concern| concern.casecmp?(name.to_s) } or next

            declared ||= found
            matches << [ real, real.delete_prefix("#{real_root}/"), concern_type, real_dir ]
          end
        end

        file_path, relative_path, concern_type, concern_dir = matches.first

        unless file_path
          return error_response(refused) if refused

          # Build available list for fuzzy match
          available = collect_concern_names(concern_dirs, real_root, outside)
          return gem_lookup_response("Concern", name, runtime_constant_path(name)) ||
            not_found_response("Concern", name, available,
              recovery_tool: "Call rails_get_concern() to see all concerns", note: static_gem_note(name, kind: "concern"))
        end

        source = sources[file_path]
        return text_response("Could not read concern file: #{file_path}") unless source
        # However the caller spelled it, the answer is headed by the constant
        # the file declares, so both spellings name the one concern.
        path_name = ConcernPaths.name_for(file_path, File.realpath(concern_dir).to_s, source)
        name = declared || path_name
        own_source = Introspectors::DeclaredConstant.own_module_source(source, name)
        lines = [ "# #{name}", "" ]
        lines << "**File:** `#{relative_path}` (#{count_phrase(source.lines.size, "line")})"
        validator = Introspectors::SuperclassChain.validator_base(source, name: name, lookup: Introspectors::SuperclassChain.lookup_for(root.to_s))
        lines << (validator ? "**Type:** validator (`#{validator}`)" : "**Type:** #{concern_type} concern")

        # A second file at the same relative path answers the same name, and
        # everything below is read from the first one only. The other files are
        # named by path, not by the module they declare - that need not match.
        if matches.size > 1
          others = matches.drop(1).map { |_real, rel, type, _dir| "`#{rel}` (#{type} concern)" }
          lines << "**Also at:** #{others.join(', ')}"
        end

        # Only the module's own mixins: a class nested in the file includes for itself.
        mixins = ConcernMembership.owned_by(ConcernPaths.mixins(source), name)
        conditions = mixin_conditions(source)
        included_modules = mixins.select { |m| m[:macro] == :include }.map { |m| mixin_label(m, conditions, name) }.uniq
        extended_modules = mixins.select { |m| m[:macro] == :extend }.map { |m| mixin_label(m, conditions, name) }.uniq
        if included_modules.any?
          lines << "**Includes:** #{included_modules.join(', ')}"
        end
        if extended_modules.any?
          lines << "**Extends:** #{extended_modules.join(', ')}"
        end

        # Parse class-level macros inside included/class_methods blocks
        macros = parse_concern_macros(own_source)
        if macros.any?
          lines << "" << "## Macros & DSL"
          macros.each { |m| lines << "- #{m}" }
        end

        public_methods = unique(Introspectors::ActionResolver.public_methods_in(source, owner: name))
        class_methods = concern_class_methods(source, name)
        own_module_methods = module_methods(source, name)
        render_methods(lines, source, detail, "Public Methods", public_methods)
        render_methods(lines, source, detail, "Class Methods", class_methods)
        render_methods(lines, source, detail, "Module Methods", own_module_methods)
        # The includer gets these too, and a `helper_method` hands them to its views.
        render_methods(lines, source, detail, "Private Methods",
          unique(Introspectors::ActionResolver.private_methods_in(source, owner: name)))

        # Parse callbacks defined in the concern
        callbacks = parse_concern_callbacks(own_source)
        if callbacks.any?
          lines << "" << "## Callbacks"
          callbacks.each { |c| lines << "- `#{c}`" }
        end

        # A validator is wired with `validates_with` (or, for an
        # EachValidator, the option key its name gives), never with `include`,
        # so looking for an include reported every validator as dead code.
        if validator
          users = find_validator_users(name, root)
          if users.any?
            lines << "" << "## Validated By (#{users.size})"
            users.each { |u| lines << "- #{u}" }
          else
            lines << "" << "_No model or concern in app/models wires this validator._"
          end

          add_next_hint(lines, pointer("rails_search_code", %(pattern:"#{name.demodulize.camelize}"), "for every use"))
          return text_response(lines.join("\n"))
        end

        # Find which models/controllers include this concern
        includers = find_includers(name, root)
        if includers.any?
          lines << "" << "## Included By (#{includers.size})"
          includers.each { |i| lines << "- #{i}" }
        else
          lines << "" << "_Nothing under #{includer_locations(root)} includes this concern._"
        end

        # Cross-reference hints
        hint = case concern_type
        when "model"
          next_hint(pointer("rails_get_model_details", %(model:"ModelName"), "for models using this concern"))
        when "controller"
          next_hint(pointer("rails_get_controllers", %(controller:"ControllerName"), "for controllers using this concern"))
        else
          next_hint(pointer("rails_search_code", %(pattern:"include #{name.demodulize.camelize}"), "for everything using this concern"))
        end
        lines << "" << hint if hint

        text_response(lines.join("\n"))
      end

      # The body comes from this def's own walked bounds, so a same-named private method or delegate is never shown.
      private_class_method def self.render_methods(lines, source, detail, title, methods)
        return if methods.empty?

        lines << "" << "## #{title}"
        full = RailsAiContext::DetailLevel.full?(detail)
        methods.each do |m|
          signature = Introspectors::ActionResolver.signature(m)
          # The private list holds the protected ones too.
          visibility = m[:visibility] == :protected ? " (protected)" : ""
          body = full && Introspectors::ActionResolver.body_of(source, m)
          if body
            lines << "### #{signature}#{visibility}" << "```ruby" << RailsAiContext::Redaction.redact_source(body[:code]) << "```" << ""
          else
            lines << "- `#{signature}`#{visibility}"
          end
        end
      end

      # `include Pagy::Backend if defined?(Pagy::Backend)` mixes in only when
      # its condition holds; pagy 43 has no Backend at all.
      private_class_method def self.mixin_conditions(source)
        calls = Introspectors::SourceIntrospector.walk_source(source, {
          calls: -> { Introspectors::Listeners::ConditionalMacroListener.new(:include, :extend, :prepend) }
        })[:calls]
        Array(calls).each_with_object({}) do |call, found|
          next unless call[:condition]

          Array(call[:values]).each { |value| found[[ call[:macro], value.to_s, call[:location] ]] = call[:condition] }
        end
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "mixin_conditions")
      end

      private_class_method def self.mixin_label(mixin, conditions, concern_name)
        condition = conditions[[ mixin[:macro], mixin[:name], mixin[:location] ]]
        return mixin[:name] unless condition

        "#{mixin[:name]} (only `#{condition}`#{mixin_verdict(mixin, concern_name)})"
      end

      # Booted, the loaded constants say what the condition did: a module that
      # does not exist was never mixed in, and one the concern carries was.
      # Anything else stays the condition alone - an `included do` include
      # lands on the includer, not on the concern - and so does a module or
      # concern whose file does not compile, which is never required to ask.
      private_class_method def self.mixin_verdict(mixin, concern_name)
        return "" if RailsAiContext.static_tier?

        # The name resolves as Ruby reads it where it is written: `include Helpers`
        # inside `module Admin` finds Admin::Helpers before ::Helpers.
        written = mixin[:top_level] ? "::#{mixin[:name]}" : mixin[:name]
        left_out = false
        mod = Introspectors::DeclaredConstant.reach(written, nesting: Introspectors::DeclaredConstant.record_nesting(mixin), exists: lambda { |candidate|
          found = Introspectors::EagerLoad.constant(candidate) { left_out = true }
          found if found.is_a?(Module)
        })
        return "" if left_out
        return "; not mixed in here: `#{written}` is not defined" unless mod

        concern = Introspectors::EagerLoad.constant(concern_name)
        target = mixin[:macro] == :extend ? concern&.singleton_class : concern
        target.is_a?(Module) && target.include?(mod) ? "; mixed in here" : ""
      rescue StandardError, ScriptError => e
        RailsAiContext.debug_fail(e, "", label: "mixin_verdict")
      end

      # `module ClassMethods` defs count too: ActiveSupport::Concern extends the includer with it.
      private_class_method def self.concern_class_methods(source, name)
        gained = own_class_methods(source, name).select { |m| m[:class_methods_block] }
        unique(gained + Introspectors::ActionResolver.public_methods_in(source, owner: "#{name}::ClassMethods"))
      end

      # `def self.x` and `class << self` methods live on the module; no includer gains them, nor a mixin hook.
      private_class_method def self.module_methods(source, name)
        unique(own_class_methods(source, name).reject { |m| m[:class_methods_block] || ConcernMembership::MIXIN_HOOKS.include?(m[:name]) })
      end

      private_class_method def self.unique(methods)
        methods.uniq { |m| Introspectors::ActionResolver.signature(m) }
      end

      private_class_method def self.own_class_methods(source, name)
        Introspectors::ActionResolver.own_methods_in(source, name).select { |m| m[:scope] == :class && m[:visibility] == :public }
      end

      # The private ones are counted apart: an includer gets them too, so a
      # concern of mostly private helpers is not a one-method concern.
      private_class_method def self.methods_phrase(concern)
        return count_phrase(concern[:method_count], "method") unless concern[:private_count].positive?

        "#{count_phrase(concern[:method_count], "public method")} (#{concern[:private_count]} private)"
      end

      private_class_method def self.list_concerns(concern_dirs, root, outside = [])
        all_concerns = []
        excluded_count = 0
        real_root = File.realpath(root).to_s
        # One lookup for the whole listing: it resolves the app's autoload
        # roots once and keeps every source it reads, so a tree of validators
        # sharing one base class reads that base once.
        lookup = Introspectors::SuperclassChain.lookup_for(root.to_s)

        concern_files(concern_dirs, outside, real_root).each do |real, real_dir, concern_type|
          relative = real.sub("#{real_root}/", "")
          source = RailsAiContext::SafeFile.read(real)
          ConcernPaths.names_in(real, real_dir, source).each do |concern_name|
            if ConcernMembership.excluded?(concern_name)
              excluded_count += 1
              next
            end

            method_count = 0
            if source
              public_methods = Introspectors::ActionResolver.public_methods_from_source(source, owner: concern_name)
              class_methods = concern_class_methods(source, concern_name)
              method_count = public_methods.size + class_methods.size + module_methods(source, concern_name).size
              private_count = Introspectors::ActionResolver.private_methods_from_source(source, owner: concern_name).size
            end

            all_concerns << {
              name: concern_name,
              type: concern_type,
              validator: source && Introspectors::SuperclassChain.validator_base(source, name: concern_name, lookup: lookup),
              path: relative,
              method_count: method_count,
              private_count: private_count.to_i
            }
          end
        end

        if all_concerns.empty?
          dirs = concern_dirs.map { |d| d.sub("#{root}/", "") }.join(", ")
          if excluded_count > 0
            return text_response("No concerns to list in #{dirs}: " \
              "#{count_phrase(excluded_count, "concern")} hidden by `excluded_concerns`.")
          end

          return text_response("No concerns found in #{dirs}.")
        end

        validators, all_concerns = all_concerns.partition { |c| c[:validator] }

        lines = [ "# Concerns (#{all_concerns.size})", "" ]
        if excluded_count > 0
          lines << "_#{count_phrase(excluded_count, "concern")} hidden by `excluded_concerns`._"
          lines << ""
        end

        # Grouped by whatever types the app actually has. Rendering a fixed
        # pair of sections meant a concern outside them counted toward the
        # total and then appeared nowhere, which is a worse answer than the
        # undercount it replaced.
        # Name breaks the tie: `sort_by` is not stable, so two types outside
        # SECTION_ORDER would otherwise swap places between runs.
        all_concerns.group_by { |c| c[:type] }
                    .sort_by { |type, _| [ SECTION_ORDER.index(type) || SECTION_ORDER.size, type ] }
                    .each do |type, concerns|
          lines << "## #{type.camelize} Concerns (#{concerns.size})"
          concerns.each do |c|
            lines << "- **#{c[:name]}** - #{methods_phrase(c)} (`#{c[:path]}`)"
          end
          lines << ""
        end

        if validators.any?
          lines << "## Validators (#{validators.size})"
          lines << "_Not concerns: each subclasses `ActiveModel::Validator` or `ActiveModel::EachValidator`, " \
                   "and is wired with `validates_with` or a validation option rather than with `include`._"
          validators.each do |v|
            lines << "- **#{v[:name]}** - #{methods_phrase(v)} (`#{v[:path]}`)"
          end
          lines << ""
        end

        lines << "_Use `name:\"ConcernName\"` for full detail including method signatures and includers._"
        text_response(lines.join("\n"))
      end

      # The option keys ActiveModel and ActiveRecord answer with their own
      # validators, which the model's ancestry reaches before any app class of
      # the same name: `presence: true` never runs an app PresenceValidator.
      FRAMEWORK_VALIDATION_KEYS = %w[
        absence acceptance associated comparison confirmation exclusion format
        inclusion length numericality presence uniqueness
      ].freeze

      # The keys `validates` reads for itself, which never name a validator.
      VALIDATES_OWN_KEYS = %w[if unless on allow_blank allow_nil strict].freeze

      # The models that wire a validator: `validates_with TheValidator`, and
      # for an EachValidator the option key its name gives
      # (EmailValidator -> `validates :x, email: true`,
      # Checks::ZipCodeValidator -> `validates :x, "checks/zip_code": true`).
      # Both are macro calls, so both are read off the AST - a text match also
      # finds the one in a comment or a heredoc.
      private_class_method def self.find_validator_users(validator_name, root)
        simple = validator_name.to_s.demodulize.camelize
        option_key = simple.sub(/Validator\z/, "").underscore

        real_root = File.realpath(root).to_s
        known = Introspectors::SuperclassChain.lookup_for(root)
        exists = ->(constant) { constant == validator_name.to_s.delete_prefix("::") || known.call(constant) }
        PathResolver.dirs_for(root, "app/models").flat_map { |dir|
          safe_glob(dir, "**/*.rb", real_root).filter_map do |file_path|
            source = RailsAiContext::SafeFile.read(file_path) or next
            # A file naming neither the class nor the key cannot wire it, and
            # this skips the parse for nearly every model.
            next unless source.include?(simple.delete_suffix("Validator")) || (!option_key.empty? && source.include?(option_key))

            walked = Introspectors::SourceIntrospector.walk_source(source, {
              validations: -> { Introspectors::Listeners::GenericMacroListener.new(:validates_with, :validates) },
              mixins: Introspectors::Listeners::MixinsListener
            })
            wiring = Array(walked[:validations]).find { |macro| wires_validator?(macro, validator_name.to_s.delete_prefix("::"), exists) } or next

            owners = Array(wiring[:owner])
            name = owners.empty? ? File.basename(file_path, ".rb").camelize : owners.join("::")
            kind = Introspectors::Includers.kind(source, Array(walked[:mixins]), name)
            kind == :class ? name : "#{name} (#{kind})"
          end
        }.uniq.sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "find_validator_users")
      end

      # `validates` turns each option key into "#{key.camelize}Validator" and
      # looks it up with const_get on the model: the model's own constants, its
      # ancestors', then the top level - never the namespace the model sits in.
      # `validates_with` reads its classes where it is written, as Ruby resolves any constant.
      private_class_method def self.wires_validator?(macro, validator_name, exists)
        case macro[:macro]
        when :validates_with
          nesting = Introspectors::DeclaredConstant.record_nesting(macro)
          Array(macro[:arg_nodes]).zip(Array(macro[:values])).any? do |arg, value|
            next false unless arg.is_a?(Prism::ConstantReadNode) || arg.is_a?(Prism::ConstantPathNode)

            written = arg.slice.start_with?("::") ? "::#{value}" : value.to_s
            Introspectors::DeclaredConstant.lookup(written, nesting: nesting, exists: exists) == validator_name
          end
        when :validates
          owner = Array(macro[:owner]).join("::")
          macro[:options].keys.map(&:to_s).any? do |key|
            next false if key.empty? || FRAMEWORK_VALIDATION_KEYS.include?(key) || VALIDATES_OWN_KEYS.include?(key)

            resolved = "#{key.camelize}Validator"
            resolved == validator_name || (!owner.empty? && "#{owner}::#{resolved}" == validator_name)
          end
        end
      end

      private_class_method def self.collect_concern_names(concern_dirs, real_root, outside = [])
        concern_files(concern_dirs, outside, real_root).flat_map do |real, real_dir, _type|
          ConcernPaths.names_in(real, real_dir, RailsAiContext::SafeFile.read(real))
        end.uniq.sort
      end

      private_class_method def self.concern_files(concern_dirs, outside, real_root)
        from_dirs = concern_dirs.flat_map do |dir|
          real_dir = File.realpath(dir).to_s
          type = ConcernPaths.type_for(real_dir, real_root)
          safe_glob(dir, "**/*.rb", real_root).sort.map { |real| [ real, real_dir, type ] }
        end
        from_dirs + outside_files(outside, real_root)
      end

      private_class_method def self.outside_files(outside, real_root)
        outside.filter_map do |entry|
          real = File.realpath(entry.path).to_s
          next unless RailsAiContext::SafePath.contained?(real, real_root)

          [ real, File.realpath(entry.root_dir).to_s, entry.type ]
        rescue SystemCallError
          nil
        end
      end

      # Common Rails macros an included block declares; a controller concern
      # hands its private helpers to the views with helper_method.
      CONCERN_MACRO = /\A(?:has_many|has_one|belongs_to|has_and_belongs_to_many|validates|validate|scope|enum|
        before_\w+|after_\w+|around_\w+|attr_accessor|attr_reader|attr_writer|delegate|helper_method)\z/x

      # Only an `included` block's calls: a `class_methods` body's
      # `skip_before_action` declares nothing.
      private_class_method def self.parse_concern_macros(source)
        tree = AstCache.parse_string(source.to_s).value
        blocks = Introspectors::AstWalk.each(tree).select do |node|
          node.is_a?(Prism::CallNode) && node.name == :included && node.receiver.nil? && node.block.is_a?(Prism::BlockNode)
        end
        calls = blocks.flat_map { |node| Introspectors::SourceIntrospector.calls_outside_methods(node.block).values.flatten }
        modifiers = modifiers_by_statement(blocks)
        calls.select { |call| call.name.to_s.match?(CONCERN_MACRO) }
             .sort_by { |call| call.location.start_offset }
             .filter_map { |call| macro_line(call, modifiers) }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "parse_concern_macros")
      end

      # `validates :x if cond` declares only when cond holds: each statement keyed to the modifier wrapping it.
      private_class_method def self.modifiers_by_statement(blocks)
        nodes = blocks.flat_map { |node| Introspectors::AstWalk.each(node.block).to_a }
        nodes.each_with_object({}.compare_by_identity) do |node, found|
          next unless node.is_a?(Prism::IfNode) || node.is_a?(Prism::UnlessNode)

          statement = node.statements&.body&.first
          found[statement] = node if statement && statement.location.start_offset < node.predicate.location.start_offset
        end
      end

      # The call on one line: a block that spans lines shows its opening only,
      # and its closing too when a modifier condition follows that.
      private_class_method def self.macro_line(call, modifiers)
        parts = Array(call.arguments&.arguments).map(&:slice)
        block = call.block
        parts << block.slice if block.is_a?(Prism::BlockArgumentNode)
        text = parts.join(", ")
        if block.is_a?(Prism::BlockNode)
          opening = block.location.start_line == block.location.end_line ? block.slice : block.slice.lines.first
          opening = "#{opening.strip} ... #{block.closing_loc.slice}" if modifiers.key?(call) && opening != block.slice
          text = "#{text} #{opening}"
        end
        return if text.strip.empty?

        node = call
        while (modifier = modifiers[node])
          keyword = modifier.is_a?(Prism::IfNode) ? "if" : "unless"
          text = "#{text} #{keyword} #{modifier.predicate.slice}"
          node = modifier
        end
        "#{call.name} #{text.gsub(/\s*\n\s*/, " ").strip}"
      end

      # The listener knows every callback macro Rails has, so the section no
      # longer spells its own list and drops the ones it forgot. One
      # declaration resolves to one record per `on:` event, so the rendered
      # lines are deduped back down to the lines the file holds.
      private_class_method def self.parse_concern_callbacks(source)
        Introspectors::SourceIntrospector
          .walk_source(source, { callbacks: Introspectors::Listeners::CallbacksListener })[:callbacks]
          .map { |cb| callback_declaration(cb) }
          .uniq
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "parse_concern_callbacks")
      end

      # Names the directories find_includers actually searched, so the empty
      # answer says where it looked rather than naming two it may not have.
      private_class_method def self.includer_locations(root)
        tops = includer_dirs(root).map { |dir| "#{dir.delete_prefix("#{root}/").split("/").first}/" }.uniq.sort
        tops.size > 1 ? "#{tops[0..-2].join(', ')} or #{tops.last}" : tops.first.to_s
      end

      # Every directory the app autoloads code from: an includer can be any
      # kind of class, and a concern outside app/*/concerns has no kind.
      private_class_method def self.includer_dirs(root)
        PathResolver.autoload_roots(root.to_s)
      end

      private_class_method def self.find_includers(concern_name, root)
        # Resolved as Ruby does, from the includer's namespace outward.
        real_root = File.realpath(root).to_s
        sources = includer_dirs(root).flat_map { |dir| safe_glob(dir, "**/*.rb", real_root) }.uniq
          .filter_map { |file_path| (source = RailsAiContext::SafeFile.read(file_path)) && [ file_path, source ] }
        # A concern that includes this one passes it on to everything that includes the concern.
        # One scan per level of the chain, every concern on it at once.
        seen = Set[concern_name]
        level = [ concern_name ]
        lines = []
        until level.empty?
          found = Introspectors::Includers.kinds(root, sources, level, macros: %i[include prepend])
          level = level.flat_map do |name|
            found.fetch(name, {}).sort.filter_map do |includer, kind|
              next unless seen.add?(includer)

              notes = [ (kind.to_s unless kind == :class), ("through #{name}" unless name == concern_name) ].compact
              lines << (notes.empty? ? includer : "#{includer} (#{notes.join(', ')})")
              includer unless kind == :class
            end
          end
        end
        lines
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "find_includers")
      end
    end
  end
end
