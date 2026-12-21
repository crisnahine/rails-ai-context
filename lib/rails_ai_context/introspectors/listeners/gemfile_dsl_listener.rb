# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # Detects Gemfile DSL patterns via Prism AST:
      # gem "name", "version", options...
      # group :development, :test do ... end
      # path "engines" do ... end, git "url" do ... end and github "org/repo" do ... end, which give each gem inside that source
      # git_source(:name) { ... }, a git source a gem can name as an option, as it names github:
      # ruby "3.3.6", and an :unknown_gems entry for each call that adds gems the file does not name.
      class GemfileDslListener < BaseListener
        SOURCE_BLOCKS = %i[path git github].freeze
        # The git sources Bundler::Dsl#add_git_sources declares before it reads the Gemfile.
        GIT_SOURCES = %i[github gist bitbucket gitlab].freeze

        def initialize
          super
          @current_groups = []
          @current_sources = []
          @git_sources = GIT_SOURCES.dup
        end

        def on_call_node_enter(node)
          return unless node.receiver.nil?

          case node.name
          when :gem
            extract_gem(node)
          when :eval_gemfile
            extract_eval_gemfile(node)
          when :ruby
            extract_ruby(node)
          when :gemspec
            unknown_gems(node)
          when :git_source
            extract_git_source(node)
          when :group
            return unless node.block

            @current_groups.push(extract_symbol_args(node))
          when *SOURCE_BLOCKS
            return unless node.block

            url = literal_string(node.arguments&.arguments&.first)
            @current_sources.push(url ? { node.name => url } : {})
          end
        end

        def on_call_node_leave(node)
          return unless node.receiver.nil? && node.block

          @current_groups.pop if node.name == :group
          @current_sources.pop if SOURCE_BLOCKS.include?(node.name)
        end

        private

        def extract_gem(node)
          args = node.arguments&.arguments || []
          return if args.empty?

          name_arg = args.first
          return unknown_gems(node) unless name_arg.is_a?(Prism::StringNode)

          name = name_arg.unescaped
          version = nil
          options = {}

          args[1..].each do |arg|
            case arg
            when Prism::StringNode
              version = arg.unescaped
            when Prism::KeywordHashNode
              options = hash_node_to_hash(arg)
            end
          end

          # Bundler::Dsl#gem: `opts["group"] = opts.delete("groups") || opts["group"]`,
          # then `groups.concat Array(opts.delete("group"))` onto the enclosing blocks' groups.
          extra = options.delete(:groups) || options[:group]
          options.delete(:group)
          # Bundler::Dsl#gem: a gem's own path:, git: or git source wins over the block it sits in.
          options = (@current_sources.last || {}).merge(options) unless ([ :path, :git ] + @git_sources).any? { |key| options.key?(key) }
          groups = (@current_groups.flatten + Array(extra).map { |group| group.to_s.to_sym }).uniq

          @results << {
            type:     :gem,
            name:     name,
            version:  version,
            options:  options,
            groups:   groups,
            location: node.location.start_line
          }
        end

        # `eval_gemfile "Gemfile.local"`, or `File.expand_path("x", __dir__)`;
        # Bundler reads the path from the evaluating file's directory.
        def extract_eval_gemfile(node)
          arg = node.arguments&.arguments&.first
          if arg.is_a?(Prism::CallNode) && arg.name == :expand_path && file_constant?(arg.receiver)
            inner = arg.arguments&.arguments || []
            arg = inner.first if inner.size == 2 && dir_call?(inner.last)
          end
          return unknown_gems(node) unless arg.is_a?(Prism::StringNode)

          @results << {
            type:     :eval_gemfile,
            path:     arg.unescaped,
            groups:   @current_groups.flatten.uniq,
            location: node.location.start_line
          }
        end

        # Bundler takes `engine:` and `engine_version:` beside the version.
        def extract_ruby(node)
          options = extract_keyword_nodes(node)
          @results << {
            type:           :ruby,
            version:        literal_string(node.arguments&.arguments&.first),
            engine:         literal_string(options[:engine]),
            engine_version: literal_string(options[:engine_version]),
            location:       node.location.start_line
          }
        end

        def extract_git_source(node)
          name = literal_string(node.arguments&.arguments&.first)
          return unless name

          @git_sources << name.to_sym
          @results << { type: :git_source, name: name, location: node.location.start_line }
        end

        def unknown_gems(node)
          @results << { type: :unknown_gems, call: node.name, location: node.location.start_line }
        end
      end
    end
  end
end
