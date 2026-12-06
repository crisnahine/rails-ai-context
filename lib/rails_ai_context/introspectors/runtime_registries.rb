# frozen_string_literal: true

require "set"

module RailsAiContext
  module Introspectors
    # What a booted class's registries hold that its source walk did not name, each tagged with its origin.
    module RuntimeRegistries
      module_function

      CALLBACKS = Listeners::CallbacksListener

      # @param records [Array<Hash>] the walked callback records, in the order the payload lists them
      # @return [Array<Hash>] the records, each registry entry they did not name placed where Rails runs it
      def callbacks(model, records, root, files = nil)
        records = Array(records)
        state = { files: files, used: Set.new, after: Hash.new { |h, k| h[k] = [] }, names: Hash.new { |h, k| h[k] = [] } }
        model.__callbacks.each do |chain, entries|
          next if chain == :validate

          by_key = entries.to_a.group_by { |cb| CALLBACKS.chain_key(type_name(cb.kind, chain)) }
          by_key.each do |key, list|
            list = list.reverse if CALLBACKS.after?(key)
            place_chain(model, chain, key, list, records, root, state)
          end
        end
        placed(records, state)
      end

      def place_chain(model, chain, key, list, records, root, state)
        anchor = nil
        list.each do |cb|
          type = type_name(cb.kind, chain)
          if (index = match(model, cb.filter, key, records, root, state))
            anchor = index
          elsif !from_library?(model, chain, cb, root) && (index = interpolated(cb.filter, key, records))
            state[:names][index] << cb.filter.to_s
            anchor = index
          elsif (extra = extra(model, chain, cb, type, root))
            state[:after][[ key, anchor ]] << extra
          end
        end
      end

      # A method Rails or a gem defines is never the one an app line's interpolated name made.
      def from_library?(model, chain, cb, root)
        origin = RuntimeOrigin.of(location(model, chain, cb), root)
        origin == :framework || (origin.is_a?(Hash) && origin[:added_by])
      end

      def type_name(kind, chain)
        chain.to_s.start_with?("#{kind}_") ? chain.to_s : "#{kind}_#{chain}"
      end

      # The first record of the same kind not yet matched that declares this filter.
      def match(model, filter, key, records, root, state)
        index = records.each_index.find do |i|
          record = records[i]
          next false if state[:used].include?(i) || CALLBACKS.chain_key(record[:type]) != key

          declares?(model, record, filter, root, state[:files])
        end
        state[:used] << index if index
        index
      end

      def declares?(model, record, filter, root, files)
        method = record[:method].to_s
        case filter
        when Symbol, String then method == filter.to_s
        when Proc
          origin = RuntimeOrigin.of(filter.source_location, root)
          if record[:runs] then (file = method_file(model, record[:name])) && filter.source_location&.first == file
          elsif method == CALLBACKS::INLINE_BLOCK
            line = filter.source_location&.last.to_i
            origin.is_a?(Hash) && origin[:reflection_only] && line.between?(record[:location].to_i, (record[:end_location] || record[:location]).to_i) &&
              same_file?(files, record, filter.source_location.first, root)
          end
        else
          !record[:runs] && !method.match?(SYMBOL) && method != CALLBACKS::INLINE_BLOCK && !interpolation(method)
        end
      end

      SYMBOL = /\A[a-z_]\w*[?!]?\z/

      def same_file?(files, record, path, root)
        allowed = files&.call(record)
        allowed.nil? || allowed.include?(PortablePath.relativize(path, root))
      end

      # The file that defines a class macro such as `broadcasts_refreshes`, read off the method without calling it.
      def method_file(model, name)
        model.method(name).source_location&.first
      rescue NameError
        nil
      end

      # `before_save :"norm_#{n}"` in a loop: the names the registry holds stand in for the one source line.
      def interpolated(filter, key, records)
        return nil unless filter.is_a?(Symbol)

        records.each_index.find do |i|
          pattern = CALLBACKS.chain_key(records[i][:type]) == key && interpolation(records[i][:method].to_s)
          pattern && filter.to_s.match?(pattern)
        end
      end

      def interpolation(method)
        return nil unless method.start_with?(':"') && method.end_with?('"') && method.include?('#{')

        parts = method[2..-2].split(/#\{[^}]*\}/, -1).map { |part| Regexp.escape(part) }
        /\A#{parts.join(".+")}\z/
      end

      # A registry entry the source did not name; nil for Rails' own, an unreadable place's, or the parent model's.
      def extra(model, chain, cb, type, root)
        origin = RuntimeOrigin.of(location(model, chain, cb), root)
        return nil unless origin.is_a?(Hash)
        return nil if inherited?(model, chain, cb)

        name = case cb.filter
        when Symbol, String then cb.filter.to_s
        when Proc then origin[:label]
        else cb.filter.is_a?(Module) ? cb.filter.name : cb.filter.class.name
        end
        { type: type, method: name, options: {}, origin: origin }
      end

      def location(model, chain, cb)
        case (filter = cb.filter)
        when Symbol, String then model.instance_method(filter).source_location
        when Proc then filter.source_location
        else filter.method(:"#{cb.kind}_#{chain}").source_location
        end
      rescue NameError
        nil
      end

      def inherited?(model, chain, cb)
        parent = model.superclass
        return false unless parent < ActiveRecord::Base && !parent.abstract_class?

        Array(parent.__callbacks[chain]&.to_a).any? { |own| own.kind == cb.kind && own.filter == cb.filter }
      end

      # @param scopes [Array<Hash>] the walked scope records, default scopes flagged `default:`
      # @return [Array<Hash>] the records, then each default scope the walk did not name
      def default_scopes(model, scopes, root, files = nil)
        scopes = Array(scopes)
        return scopes unless model.respond_to?(:default_scopes)

        declared = scopes.select { |s| s[:default] }
        parent = model.superclass
        inherited = parent < ActiveRecord::Base && !parent.abstract_class? ? Array(parent.default_scopes) : []
        extras = Array(model.default_scopes).filter_map do |entry|
          next if inherited.any? { |own| own.equal?(entry) }

          body = entry.respond_to?(:scope) ? entry.scope : entry
          location = body.is_a?(Proc) ? body.source_location : body.method(:call).source_location
          origin = RuntimeOrigin.of(location, root)
          next unless origin.is_a?(Hash)
          if origin[:reflection_only] && (index = declared.index { |s| s[:location].to_i == location.last && same_file?(files, s, location.first, root) })
            declared.delete_at(index)
            next
          end

          all_queries = (true if entry.respond_to?(:all_queries) && entry.all_queries)
          { name: "default_scope", default: true, all_queries: all_queries, **origin }.compact
        end
        scopes + extras
      end

      # @param macros [Array<Hash>] the walked macro records
      # @return [Array<Hash>, nil] `{ text:, reflection_only: true }` for each first-party macro the registries
      #   hold and the walk did not name, a parent model's left to the parent
      def macros(model, macros)
        parent = model.superclass
        inherited = parent < ActiveRecord::Base && !parent.abstract_class? ? registry_macros(parent) : []
        found = registry_macros(model) - inherited - source_macros(macros)
        found.map { |text| { text: text, reflection_only: true } }.presence
      end

      # Each registry on its own: a version that lacks one, or a table the database does not hold, costs only its lines.
      REGISTRY_MACROS = [
        ->(m) { m.nested_attributes_options.keys.map { |name| "accepts_nested_attributes_for :#{name}" } },
        ->(m) { m.respond_to?(:encrypted_attributes) ? Array(m.encrypted_attributes).map { |name| "encrypts :#{name}" } : [] },
        ->(m) { m.stored_attributes.flat_map { |column, keys| keys.map { |key| "store_accessor :#{column}, :#{key}" } } },
        ->(m) { (m.attribute_aliases.to_a - ActiveRecord::Base.attribute_aliases.to_a).map { |name, target| "alias_attribute :#{name}, :#{target}" } },
        ->(m) { schema_loadable?(m) ? (m.attribute_types.keys - m.column_names).map { |name| "attribute :#{name}" } : [] },
        lambda do |m|
          next [] unless schema_loadable?(m)

          serialized = m.attribute_types.select { |name, type| type.is_a?(ActiveRecord::Type::Serialized) && !m.stored_attributes.key?(name.to_sym) }
          serialized.keys.map { |name| "serialize :#{name}" }
        end,
        ->(m) { (m.readonly_attributes.to_a - ActiveRecord::Base.readonly_attributes.to_a - rails_readonly_counters(m)).map { |name| "attr_readonly :#{name}" } },
        ->(m) { m.respond_to?(:normalized_attributes) ? Array(m.normalized_attributes).map { |name| "normalizes :#{name}" } : [] }
      ].freeze

      # Column types load the schema, which on an unconnected model opens a connection and can create a SQLite file.
      def schema_loadable?(model)
        model.connected? && model.table_exists?
      end

      # Before Rails kept counter caches apart (7.1's _counter_cache_columns), a child's `belongs_to counter_cache:`
      # marked the parent's column read-only, on the class its class_name names.
      def rails_readonly_counters(model)
        return [] if model.respond_to?(:_counter_cache_columns)

        counter_columns_by_parent.fetch(model.name, [])
      end

      # One walk over every model per run, keyed by the parent class name.
      def counter_columns_by_parent
        RunCache.fetch([ :rails_readonly_counters ]) do
          DeclaredConstant.carried(ActiveRecord::Base.descendants).each_with_object(Hash.new { |h, k| h[k] = [] }) do |child, by_parent|
            next unless child.respond_to?(:reflect_on_all_associations)

            child.reflect_on_all_associations(:belongs_to).each do |r|
              by_parent[r.class_name.to_s.delete_prefix("::")] << r.counter_cache_column.to_s if r.options[:counter_cache] && !r.polymorphic?
            end
          rescue StandardError => e
            RailsAiContext.debug_fail(e, nil, label: "counter caches of #{child.name}")
          end
        end
      end

      def registry_macros(model)
        REGISTRY_MACROS.flat_map do |read|
          read.call(model)
        rescue StandardError => e
          RailsAiContext.debug_fail(e, [], label: "a registry of #{model.name}")
        end
      end

      def source_macros(macros)
        Array(macros).flat_map do |m|
          name = m[:attribute]
          case m[:macro]
          when :accepts_nested_attributes_for then Array(m[:names]).map { |nested| "accepts_nested_attributes_for :#{nested}" }
          when :encrypts, :attribute, :serialize, :attr_readonly, :normalizes then [ "#{m[:macro]} :#{name}" ]
          when :alias_attribute then [ "alias_attribute :#{name}, :#{m[:target]}" ]
          when *Listeners::MacrosListener::STORE_MACROS
            Array(m[:keys]).map { |key| "store_accessor :#{name}, :#{key}" } + (m[:macro] == :store ? [ "serialize :#{name}" ] : [])
          else []
          end
        end
      end

      NAMED_SCOPE = "active_record/scoping/named.rb"

      # Every `scope` defines its method in Active Record's named.rb; a parent model's are its own.
      # @return [Array<Hash>] the records, then each scope the walk did not name
      def named_scopes(model, scopes, macros = nil, associations = nil)
        scopes = Array(scopes)
        named = scopes.map { |s| s[:name].to_s } + macro_scopes(macros)
        delegated = Array(associations).any? { |a| a.key?(:delegated_types) || a.key?(:delegated_types_source) }
        owners = [ model ]
        owners << owners.last.superclass while owners.last.superclass < ActiveRecord::Base && owners.last.superclass.abstract_class?
        found = owners.flat_map { |owner| owner.singleton_class.instance_methods(false) }.uniq.filter_map do |name|
          next if named.include?(name.to_s) || enum_scope?(model, name.to_s)
          next if delegated && rails_query?(model, "#{name.to_s.singularize}?", "active_record/delegated_type.rb")
          next unless model.method(name).source_location&.first.to_s.end_with?(NAMED_SCOPE)

          { name: name.to_s, reflection_only: true }
        end
        scopes + found
      end

      # The scopes an attachment or rich text line the walk read makes.
      def macro_scopes(macros)
        Array(macros).flat_map do |m|
          case m[:macro]
          when :has_one_attached, :has_many_attached then [ "with_attached_#{m[:attribute]}" ]
          when :has_rich_text then [ "with_rich_text_#{m[:attribute]}", "with_rich_text_#{m[:attribute]}_and_embeds" ]
          else []
          end
        end
      end

      # `active` and `not_active` for an enum value, whose `active?` Active Record's enum.rb defines.
      def enum_scope?(model, name)
        rails_query?(model, "#{name.delete_prefix("not_")}?", "active_record/enum.rb")
      end

      def rails_query?(model, query, file)
        model.method_defined?(query) && model.instance_method(query).source_location&.first.to_s.end_with?(file)
      end

      # @param named [Array<String>] the actions the source and the resolver found
      # @return [Array<Hash>] `{ name:, **origin }` for each action the class itself holds that they did not name:
      #   a `define_method` loop, a gem's `class_eval`, a parent's `inherited` hook
      def actions(ctrl, named, filters, root)
        names = ctrl.action_methods.map(&:to_s).reject { |name| name.start_with?("_") || named.include?(name) }
        names = ActionResolver.deliverable_actions(names, filters).reject { |name| ActionResolver.needs_argument?(ctrl, name) }
        names.sort.filter_map do |name|
          method = ctrl.instance_method(name)
          next unless method.owner == ctrl

          origin = RuntimeOrigin.of(method.source_location, root)
          next if origin == :framework

          { name: name, **(origin || { reflection_only: true }) }
        end
      end

      # @param declared [Array<Hash>] the walked `{ exception:, handler: }` records
      # @return [Array<Hash>] the records, then each handler the class holds that neither they nor the parent name,
      #   a symbol by its name and a block by its `file:line`
      def rescue_handlers(ctrl, declared, root)
        declared = Array(declared)
        inherited = app_parent(ctrl)&.rescue_handlers || []
        extras = ctrl.rescue_handlers.filter_map do |entry|
          exception, handler = entry
          next if inherited.include?(entry)

          name = handler.to_s unless handler.is_a?(Proc)
          next if declared.any? { |d| declares_handler?(d, exception, name) }

          location = handler.is_a?(Proc) ? handler.source_location : method_location(ctrl, handler)
          origin = RuntimeOrigin.of(location, root)
          next if origin == :framework

          origin ||= { reflection_only: true }
          { exception: exception.to_s, handler: name || origin[:label], **origin }.compact
        end
        declared + extras
      end

      # @param named [Array<String>] the `helper_method` names the source declares
      # @return [Array<Hash>] `{ name:, **origin }` for each name the class's `_helper_methods` holds that neither the
      #   source nor an app parent names; Rails' own are left out
      def helper_methods(ctrl, named, root)
        return [] unless ctrl.respond_to?(:_helper_methods)

        inherited = app_parent(ctrl)&._helper_methods || []
        (ctrl._helper_methods - inherited).map(&:to_s).uniq.reject { |name| named.include?(name) }.sort.filter_map do |name|
          origin = RuntimeOrigin.of(method_location(ctrl, name), root)
          next if origin == :framework

          { name: name, **(origin || { reflection_only: true }) }
        end
      end

      # @param declared [Array<String>] the filter names the source declares
      # @param own_file [String, nil] the class's app-relative file, whose blocks the source declares
      # @return [Array<Hash>] the origin of each filter in the chain the source does not declare; Rails' own left out
      def undeclared_filters(ctrl, declared, own_file, root)
        ctrl._process_action_callbacks.filter_map do |cb|
          filter = cb.filter
          symbol = filter.is_a?(Symbol) || filter.is_a?(String)
          next if symbol && declared.include?(filter.to_s)

          location = if symbol then method_location(ctrl, filter)
          elsif filter.is_a?(Proc) then filter.source_location
          else filter.method(cb.kind).source_location
          end
          origin = RuntimeOrigin.of(location, root)
          next unless origin.is_a?(Hash)
          next if origin[:reflection_only] && own_file && origin[:label].start_with?("#{own_file}:")

          origin
        rescue NameError
          nil
        end
      end

      # What a gem's on_load hook gives the framework base reaches the app's base as the app's own.
      def app_parent(ctrl)
        parent = ctrl.superclass
        parent unless parent.nil? || ActionResolver.framework?(parent, kind: :controller)
      end

      # The source writes the class as the file spells it (`NotFound` inside a namespace) and a block or lambda without a name.
      def declares_handler?(record, exception, name)
        return false unless record[:exception].to_s.split("::").last == exception.to_s.split("::").last

        name ? record[:handler] == name : !record[:handler].to_s.match?(SYMBOL)
      end

      def method_location(klass, name)
        klass.instance_method(name).source_location
      rescue NameError
        nil
      end

      # The source list with each extra after the record Rails runs just before it.
      def placed(records, state)
        out = []
        seen = Set.new
        records.each_with_index do |record, index|
          key = CALLBACKS.chain_key(record[:type])
          out.concat(state[:after].delete([ key, nil ]) || []) if seen.add?(key)
          names = state[:names][index]
          out.concat(names.empty? ? [ record ] : names.map { |name| record.merge(method: name) })
          out.concat(state[:after].delete([ key, index ]) || [])
        end
        out.concat(state[:after].values.flatten)
      end
    end
  end
end
