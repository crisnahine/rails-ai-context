# frozen_string_literal: true

module RailsAiContext
  # Modules mixed into every model from outside the model files (`ActiveRecord::Base.include X`,
  # an `on_load(:active_record)` block): a walk of the model's own includes never meets them.
  module BaseMixins
    # `path` is nil when the declaring file is not the app's (a gem's module).
    Mixin = Struct.new(:name, :path, :macro)
    # A base body's statements, the base it runs in, its file's place in load order (sorted, as Rails loads initializers), and the file.
    Body = Struct.new(:statements, :target, :order, :file)

    TARGETS = %w[ActiveRecord::Base ApplicationRecord].freeze
    HOOK = :active_record
    MACROS = %i[include prepend extend].freeze
    MARKERS = [ *TARGETS, "on_load(:active_record", "on_load :active_record" ].freeze

    module_function

    # One scan per run: `watch` and the MCP server run again after an edit.
    # @return [Array<Mixin>]
    def models(root)
      root = File.expand_path(root.to_s)
      RunCache.fetch([ :base_mixins, root ]) { discover(root) }
    end

    # Each model base body the app writes outside app/models: its macros declare for every model under
    # that base, and a `def self.x` or `class << self` defines a class method they all have.
    # @return [Array<Body>]
    def bodies(root)
      root = File.expand_path(root.to_s)
      RunCache.fetch([ :base_bodies, root ]) do
        marked(root).each_with_index.flat_map do |(file, tree), order|
          base_bodies(tree).map { |statements, target, _| Body.new(statements, target, order, file) }
        end
      end
    rescue StandardError => e
      RailsAiContext.debug_fail(e, [], label: "BaseMixins.bodies")
    end

    def discover(root)
      marked(root).flat_map do |file, tree|
        mixed_in(tree).map { |macro, name| Mixin.new(name, declaring_file(root, name, file), macro) }
      end.uniq(&:name)
    rescue StandardError => e
      RailsAiContext.debug_fail(e, [], label: "BaseMixins.discover")
    end
    private_class_method :discover

    # [file, tree] for each scanned file that names a model base; models and bodies both ask.
    def marked(root)
      RunCache.fetch([ :base_mixins_marked, root ]) do
        scanned_files(root).filter_map do |file|
          source = AstCache.source(file)
          [ file, AstCache.parse(file).value ] if source && MARKERS.any? { |marker| source.include?(marker) }
        end
      end
    end
    private_class_method :marked

    # Everywhere the app configures itself but app/models: a model file's includes are
    # its own, and the model walk reads that file already. Code is walked as Zeitwerk
    # reads it (FileWalk.glob); config as Rails globs it, entering no linked directory.
    def scanned_files(root)
      app_dirs = PathResolver.dirs_for(root, "app").flat_map do |tree|
        PathResolver.glob(tree, "*").select { |dir| File.directory?(dir) && File.basename(dir) != "models" }
      end
      code_roots = PathResolver.code_roots(root)
      trees = [ File.join(root, "lib"), *PathResolver.declared_roots(root), *app_dirs, *code_roots.map { |dir| File.join(dir, "lib") } ]
      globs = [ root, *code_roots ].map { |dir| [ dir, "config/**/*.rb" ] } + code_roots.map { |dir| [ dir, "*.rb" ] }
      configs = globs.flat_map { |dir, glob| PathResolver.glob(dir, glob) }.reject { |path| PathResolver.linked_out?(path, root) }
      (trees.flat_map { |dir| FileWalk.glob(dir, "**/*.rb", root: root) } + configs).uniq.sort
    end
    private_class_method :scanned_files

    # [macro, constant] for each module the tree mixes into a model base:
    # sent to it, run in its `on_load` hook, or written in its own body.
    def mixed_in(tree)
      Introspectors::AstWalk.each(tree).flat_map do |node|
        next [] unless node.is_a?(Prism::CallNode)
        next hook_mixins(node) if hook?(node)

        target?(node.receiver) ? mixin_calls(node) : []
      end + base_bodies(tree).reject(&:last).flat_map { |statements, *| body_mixins(statements) }
    end

    # [statements, base, hook?] for each body a base runs as self: `class ActiveRecord::Base` reopened
    # however the namespace is written, `ActiveRecord::Base.class_eval do`, and an `on_load` block.
    def base_bodies(tree)
      reopened = Introspectors::DeclaredConstant.constants(tree).filter_map do |name, node|
        [ node.body, name, false ] if node.is_a?(Prism::ClassNode) && TARGETS.include?(name)
      end
      evaluated = Introspectors::AstWalk.each(tree).filter_map do |node|
        next unless node.is_a?(Prism::CallNode) && node.block
        next [ node.block.body, TARGETS.first, true ] if hook?(node)

        [ node.block.body, node.receiver.slice.delete_prefix("::"), false ] if %i[class_eval class_exec].include?(node.name) && target?(node.receiver)
      end
      (reopened + evaluated).filter_map { |body, *rest| [ body.body, *rest ] if body.is_a?(Prism::StatementsNode) }
    end
    private_class_method :base_bodies

    # Inside `on_load(:active_record) { ... }` the block runs in the base.
    def hook_mixins(node)
      body_mixins([ node.block.body ])
    end
    private_class_method :hook_mixins

    SELF_EVALS = %i[class_eval class_exec instance_eval instance_exec].freeze

    # The mixin calls a base body runs as self: its statements, the branches of an
    # if, unless, case, begin or rescue modifier among them, and a block it evals
    # on itself. A nested class, module, def or another receiver's block runs somewhere else.
    def body_mixins(nodes)
      nodes.flat_map do |node|
        case node
        when Prism::CallNode
          next [] unless node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

          SELF_EVALS.include?(node.name) && node.block.is_a?(Prism::BlockNode) ? body_mixins([ node.block.body ]) : mixin_calls(node)
        when Prism::StatementsNode, Prism::IfNode, Prism::UnlessNode, Prism::ElseNode, Prism::CaseNode, Prism::WhenNode,
             Prism::BeginNode, Prism::RescueNode, Prism::EnsureNode, Prism::ParenthesesNode, Prism::RescueModifierNode
          body_mixins(node.compact_child_nodes)
        else []
        end
      end
    end
    private_class_method :body_mixins

    # `include X` and `send(:include, X)`, as [macro, constant] pairs.
    def mixin_calls(node)
      macro = node.name
      if %i[send public_send].include?(macro)
        first = Array(node.arguments&.arguments).first
        macro = first.is_a?(Prism::SymbolNode) && first.unescaped.to_sym
      end
      MACROS.include?(macro) ? constants(node).map { |name| [ macro, name ] } : []
    end
    private_class_method :mixin_calls
    private_class_method :mixed_in

    def target?(receiver)
      receiver && TARGETS.include?(receiver.slice.delete_prefix("::"))
    end
    private_class_method :target?

    def hook?(node)
      node.name == :on_load && node.block &&
        Array(node.arguments&.arguments).first.then { |arg| arg.is_a?(Prism::SymbolNode) && arg.unescaped.to_sym == HOOK }
    end
    private_class_method :hook?

    def constants(node)
      Array(node.arguments&.arguments).filter_map do |arg|
        arg.slice.delete_prefix("::") if arg.is_a?(Prism::ConstantReadNode) || arg.is_a?(Prism::ConstantPathNode)
      end
    end
    private_class_method :constants

    # Past Zeitwerk's path, a plugin's module sits in a lib file its init.rb
    # requires, under a name its path does not spell; a namespace stub is not it.
    def declaring_file(root, name, file)
      ConcernPaths.find_file(root, name, outer: false) ||
        ([ file ] + required_files(root, file, 2)).find do |candidate|
          node = Introspectors::DeclaredConstant.module_node(AstCache.parse(candidate).value, name)
          node && !Introspectors::DeclaredConstant.stub?(node)
        end
    rescue StandardError => e
      RailsAiContext.debug_fail(e, nil, label: "BaseMixins.declaring_file #{name}")
    end
    private_class_method :declaring_file

    REQUIRES = %i[require require_relative require_dependency].freeze

    # A bare feature is looked up beside the file, in its lib, the app's lib, and
    # each in-repo path gem's lib.
    def required_files(root, file, depth)
      return [] if depth.zero?

      dir = File.dirname(file)
      lookup = [ dir, File.join(dir, "lib"), File.join(root, "lib"), *PathResolver.path_gem_libs(root) ]
      found = Introspectors::AstWalk.each(AstCache.parse(file).value).filter_map do |node|
        next unless node.is_a?(Prism::CallNode) && node.receiver.nil? && REQUIRES.include?(node.name)

        feature = feature_path(Array(node.arguments&.arguments).first, dir) or next
        bases = SafePath.absolute?(feature) ? [ feature ] : lookup.map { |base| File.join(base, feature) }
        candidate = bases.map { |base| base.end_with?(".rb") ? base : "#{base}.rb" }.find { |path| File.file?(path) }
        File.expand_path(candidate) if candidate
      end
      found.uniq.flat_map { |required| [ required, *required_files(root, required, depth - 1) ] }.uniq
    end
    private_class_method :required_files

    # `"x"`, `File.dirname(__FILE__) + "/x"`, `File.join(__dir__, "x")` and
    # `File.expand_path("x", __dir__)`; any other path is not a literal.
    def feature_path(node, dir)
      return node.unescaped if node.is_a?(Prism::StringNode)
      return nil unless node.is_a?(Prism::CallNode)

      arguments = Array(node.arguments&.arguments)
      strings = ->(nodes) { nodes.all?(Prism::StringNode) ? nodes.map(&:unescaped) : nil }
      if node.name == :+ && node.receiver && dir_of_file?(node.receiver)
        tail = strings.call(arguments.first(1))
        File.join(dir, *tail) if tail
      elsif file_call?(node, :join) && arguments.first && dir_of_file?(arguments.first)
        tail = strings.call(arguments.drop(1))
        File.join(dir, *tail) if tail
      elsif file_call?(node, :expand_path) && arguments.size == 2 && dir_of_file?(arguments.last)
        path = strings.call(arguments.first(1))
        File.expand_path(path.first, dir) if path
      end
    end

    def file_call?(node, name)
      node.name == name && node.receiver.is_a?(Prism::ConstantReadNode) && node.receiver.name == :File
    end
    private_class_method :file_call?
    private_class_method :feature_path

    def dir_of_file?(node)
      %w[File.dirname(__FILE__) __dir__].include?(node.slice.delete(" "))
    end
    private_class_method :dir_of_file?
  end
end
