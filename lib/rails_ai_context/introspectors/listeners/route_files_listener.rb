# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # The route files config/application.rb registers beyond config/routes.rb:
      #
      #   config.paths["config/routes.rb"] = %w(config/routes/api.rb config/routes.rb)
      #   config.paths["config/routes.rb"] << "config/routes/extra.rb"
      #   config.paths["config/routes.rb"].concat(Dir[Rails.root.join("config/routes/*.rb")])
      #   config.paths["config/routes.rb"] << "#{config.root}/config/routes/admin.rb"
      #
      # Literal paths and literal globs only, read through LiteralPaths like every other path setting; a list the app computes is
      # recorded as computed so the answer can say routes are missing.
      class RouteFilesListener < BaseListener
        include LiteralPaths

        ROUTES_KEY = "config/routes.rb"
        APPENDING = { :<< => :append, push: :append, append: :append, concat: :append,
                      unshift: :prepend, prepend: :prepend }.freeze

        def on_call_node_enter(node)
          if node.name == :[]= && routes_paths?(node)
            record(:set, Array(node.arguments&.arguments)[1])
          elsif APPENDING.key?(node.name) && node.receiver.is_a?(Prism::CallNode) && routes_paths?(node.receiver)
            op = APPENDING[node.name]
            arguments = Array(node.arguments&.arguments)
            # `unshift(a, b)` keeps a before b, which is `unshift(b)` then `unshift(a)`.
            arguments = arguments.reverse if op == :prepend
            arguments.each { |argument| record(op, argument) }
          end
        end

        private

        # `config.paths["config/routes.rb"]`, read or assigned.
        def routes_paths?(node)
          return false unless %i[[] []=].include?(node.name)
          return false unless node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :paths

          key = Array(node.arguments&.arguments).first
          key.is_a?(Prism::StringNode) && key.unescaped == ROUTES_KEY
        end

        def record(op, value)
          @paths = []
          @globs = []
          return @results << { op: op, computed: true } unless collect_paths(value)

          entry = { op: op }
          entry[:paths] = @paths if @paths.any?
          entry[:globs] = @globs if @globs.any?
          @results << entry
        end

        # `Dir[...]` and `Dir.glob(...)` read their pattern as a glob; every other form is LiteralPaths'.
        def collect_call_path(node)
          return collect_mapped_names(node) if node.name == :map && node.receiver.is_a?(Prism::ArrayNode) && node.block.is_a?(Prism::BlockNode)
          return super unless %i[[] glob].include?(node.name) && dir_constant?(node.receiver)

          collect_glob(Array(node.arguments&.arguments).first)
        end

        def collect_glob(pattern)
          was = @glob
          @glob = true
          collect_paths(pattern)
        ensure
          @glob = was
        end

        # `%w(api admin).map { |n| Rails.root.join("config/routes/#{n}.rb") }`: each name put
        # into the join the block makes. Any other block computes paths the walk cannot know.
        def collect_mapped_names(node)
          param = block_param(node.block) or return
          statements = node.block.body&.body
          join = statements.first if statements&.size == 1
          join = join.receiver while join.is_a?(Prism::CallNode) && SAME_PATH.include?(join.name) && join.arguments.nil? && join.block.nil?
          return unless join.is_a?(Prism::CallNode) && join.name == :join && app_root?(join.receiver) && join.arguments

          node.receiver.elements.map do |element|
            next unless element.is_a?(Prism::StringNode)

            segments = join.arguments.arguments.map { |arg| mapped_segment(arg, param, element.unescaped) }
            push_path(File.join(*segments)) unless segments.include?(nil)
          end.all?
        end

        def block_param(block)
          case block.parameters
          when Prism::NumberedParametersNode then :_1 if block.parameters.maximum == 1
          when Prism::ItParametersNode then :it
          when Prism::BlockParametersNode
            params = block.parameters.parameters
            only = params&.requireds&.first
            only.name if only.is_a?(Prism::RequiredParameterNode) && params.requireds.size == 1 &&
                         [ params.optionals, params.posts, params.keywords ].all?(&:empty?) &&
                         [ params.rest, params.keyword_rest, params.block ].all?(&:nil?)
          end
        end

        # A join argument with the block's name in place of its parameter; nil for anything else.
        def mapped_segment(arg, param, name)
          case arg
          when Prism::StringNode then arg.unescaped
          when Prism::LocalVariableReadNode then name if arg.name == param
          when Prism::ItLocalVariableReadNode then name if param == :it
          when Prism::InterpolatedStringNode
            parts = arg.parts.map do |part|
              next part.unescaped if part.is_a?(Prism::StringNode)

              inner = part.statements&.body if part.is_a?(Prism::EmbeddedStatementsNode)
              mapped_segment(inner.first, param, name) if inner&.size == 1
            end
            parts.join unless parts.include?(nil)
          end
        end

        def record_path(path)
          (@glob ? @globs : @paths) << path
        end
      end
    end
  end
end
