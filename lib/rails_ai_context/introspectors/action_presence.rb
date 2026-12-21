# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # "Does controller X have action Y", read from the app's source: the
    # controller and its ancestors up to Rails' own base, the modules each one
    # includes, and the view prefixes Rails renders a template-only action
    # from. What the chain names that no app source holds is kept as unread,
    # since a gem class or module there could define the action.
    module ActionPresence
      BASES = %w[ActionController::Base ActionController::API ActionController::Metal].freeze
      # shortcut: included modules are followed this many levels into the modules they include and no deeper, raise it when an app nests deeper.
      MODULE_DEPTH = 3

      # `defs` are the def nodes of the controller and its ancestors, nearest
      # first; `names` every public method and `define_method` name the chain
      # and its modules give; `unread_parent` the ancestor class the walk
      # stopped at short of Rails' base (a gem's Devise::SessionsController);
      # `sources` the source of each class and included module read;
      # `ancestors` those as [source, owner] in Ruby's method lookup order, owner
      # nil for a module, and as [nil, name] a class or module the walk could not read.
      Chain = Data.define(:defs, :names, :prefixes, :unread, :unread_parent, :sources, :ancestors) do
        def defines?(action)
          names.include?(action.to_s)
        end
      end

      module_function

      # @param prefix [String] the controller's own view prefix (its route key)
      # @param lookup [#call] constant name -> the source declaring it, or nil
      # @return [Chain]
      def read(root, class_name, source, prefix:, lookup: SuperclassChain.lookup_for(root))
        defs = {}
        names = Set.new
        prefixes = [ prefix ]
        unread = []
        unread_parent = nil
        sources = []
        frames = []
        above = []
        name = class_name
        SuperclassChain::MAX_DEPTH.times do
          declaration = source && DeclaredConstant.declarations(source, path_name: name).find { |d| d.name == name }
          # A file the walk cannot match to the class leaves the class unread.
          unless declaration
            above = [ [ nil, name ] ]
            break unread << name
          end

          sources << source
          read_class(source, name, defs, names)
          frames << [ [ source, name ], read_modules(source, name, root, names, unread, 0, sources) ]
          parent = declaration.superclass
          break if parent.nil? || BASES.include?(parent)

          found = SuperclassChain.resolve_in_scope(name, parent, nesting: declaration.nesting) { |c| (src = lookup.call(c)) && [ c, src ] }
          unless found
            unread_parent = parent
            above = [ [ nil, parent ] ]
            break unread << parent
          end

          name, source = found
          prefixes << name.delete_suffix("Controller").underscore
        end
        Chain.new(defs: defs, names: names, prefixes: prefixes.uniq, unread: unread.uniq, unread_parent: unread_parent,
                  sources: sources.uniq, ancestors: frames.reverse.inject(above) { |chain, (own, mixins)| linearize(own, mixins, chain) })
      end

      # The controller listing's file for a name it holds, else the file the
      # name resolves to: an inflected controller is not at its underscored path.
      def lookup(root, controllers)
        by_path = SuperclassChain.lookup_for(root)
        lambda do |name|
          file = controllers.is_a?(Hash) && controllers[name].is_a?(Hash) ? controllers[name][:file] : nil
          path = file && File.expand_path(file, root)
          (path && PathResolver.project_file?(path, root) && SafeFile.read(path)) || by_path.call(name)
        end
      end

      def template?(root, chain, action)
        roots = [ root.to_s, *PathResolver.enclosing_engine_roots(root.to_s) ]
        chain.prefixes.any? { |prefix| roots.any? { |dir| Dir.glob(File.join("app", "views", prefix, "#{action}.*"), base: dir).any? } }
      end

      def read_class(source, name, defs, names)
        AstWalk.each(AstCache.parse_string(source)&.value).grep(Prism::DefNode).each do |node|
          defs[node.name] ||= node if node.receiver.nil?
        end
        names.merge(public_names(source, name))
        names.merge(built_names(source))
      end

      # Included modules give their public methods; an extended one gives
      # the actions its class macros build with define_method, and an unread
      # one only hides class methods.
      # `offset` is the lines of the owner's file above `source`.
      # @return [Array] each include and prepend read, in source order, as [macro, the module's own ancestors]
      def read_modules(source, owner, root, names, unread, depth, sources, offset = 0)
        read = []
        mixins = ConcernMembership.owned_by(
          SourceIntrospector.walk_source(source, { mixins: Listeners::MixinsListener })[:mixins], owner
        )
        mixins.select { |m| m[:ancestor] || (m[:macro] == :extend && !m[:receiver]) }.each_with_object({}) do |mixin, chains|
          mod = mixin[:name]
          next unless ConcernMembership.candidate?(mod)

          # A module mixed in again is read once, and Ruby places each include and prepend of it.
          chains[mod] = read_module(mixin, owner, root, names, unread, depth, sources, offset) unless chains.key?(mod)
          read << [ mixin[:macro], chains[mod] ] if mixin[:ancestor] && chains[mod]
        end
        read
      end

      # The module's own ancestors, or nil for an extended one.
      def read_module(mixin, owner, root, names, unread, depth, sources, offset)
        mod = mixin[:name]
        mod_source, mod_offset = module_source(root, mod, owner, mixin[:location] + offset)
        unless mixin[:ancestor]
          names.merge(built_names(mod_source)) if mod_source
          return nil
        end
        unless mod_source
          unread << mod
          return [ [ nil, mod ] ]
        end

        sources << mod_source
        names.merge(public_names(mod_source, nil))
        names.merge(built_names(mod_source))
        nested = depth < MODULE_DEPTH ? read_modules(mod_source, mod, root, names, unread, depth + 1, sources, mod_offset) : []
        linearize([ mod_source, nil ], nested, [])
      end

      # Ruby's ancestors of a class or module: `mixins` its includes and prepends in
      # source order, each with the module's own ancestors, and `above` its superclass's.
      # As Ruby does, an include skips a module already in the chain, and a module already
      # among the class's own includes moves the insertion point past it; a prepend looks
      # only among the prepends.
      def linearize(own, mixins, above)
        prepended = []
        included = []
        mixins.each do |macro, chain|
          at = -1
          list = macro == :prepend ? prepended : included
          chain.each do |entry|
            next if list.equal?(included) && prepended.include?(entry)

            if (index = list.index(entry))
              at = index if index > at
            elsif list.equal?(prepended) || !above.include?(entry)
              list.insert(at += 1, entry)
            end
          end
        end
        [ *prepended, own, *included, *above ]
      end

      # [the module's own source, the lines of its file above it], or nil.
      def module_source(root, mod, owner, line)
        slice = ConcernPaths.module_slice(root.to_s, mod, within: owner, line: line)
        return slice if slice

        path = SuperclassChain.resolve_in_scope(owner, mod) { |c| PathResolver.file_for_constant(root.to_s, c) }
        (source = path && SafeFile.read(path)) && [ source, 0 ]
      end

      # A route that names a method is dispatched to it, `merged?` included.
      def public_names(source, owner)
        ActionResolver.own_methods_in(source, owner)
          .select { |m| m[:scope] == :instance && m[:visibility] == :public }.map { |m| m[:name].to_s }
      end

      # A `define_method` in a class macro builds an action no def names.
      def built_names(source)
        SourceIntrospector.walk_source(source, { built: -> { Listeners::GenericMacroListener.new(:define_method) } })[:built]
          .map { |hit| hit[:args].first.to_s }.reject(&:empty?)
      end

      STRING_EVALS = %i[class_eval module_eval instance_eval].freeze
      BUILT_WHY = "the methods built there are read only with the app booted"

      # The calls in `class_name`'s body, outside any def, that build methods by a name or code
      # only running them gives: `define_method` with a computed name, a `class_eval` given a string.
      # @return [Array<String>] each as "`define_method` (line 2)"
      def runtime_builders(source, class_name)
        body = class_body(AstCache.parse_string(source.to_s)&.value, class_name.to_s.delete_prefix("::"), [])
        return [] unless body

        hits = []
        visit = lambda do |node|
          next if node.is_a?(Prism::DefNode) || node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) ||
                  node.is_a?(Prism::SingletonClassNode)

          hits << node if node.is_a?(Prism::CallNode) && runtime_builder?(node)
          node.compact_child_nodes.each(&visit)
        end
        visit.call(body)
        hits.map { |node| "`#{node.name}` (line #{node.location.start_line})" }
      end

      def class_body(node, class_name, nesting)
        return nil unless node

        if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          nesting = [ *nesting, node.constant_path.slice.delete_prefix("::") ]
          return node.body if node.is_a?(Prism::ClassNode) && nesting.join("::") == class_name
        end
        node.compact_child_nodes.each do |child|
          next if child.is_a?(Prism::DefNode)

          found = class_body(child, class_name, nesting)
          return found if found
        end
        nil
      end

      def runtime_builder?(node)
        return false unless node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

        args = Array(node.arguments&.arguments)
        if node.name == :define_method
          args.any? && !(args.first.is_a?(Prism::SymbolNode) || args.first.is_a?(Prism::StringNode))
        else
          STRING_EVALS.include?(node.name) && args.any?
        end
      end

      private_class_method :read_class, :read_modules, :read_module, :linearize, :module_source, :public_names, :built_names, :class_body, :runtime_builder?
    end
  end
end
