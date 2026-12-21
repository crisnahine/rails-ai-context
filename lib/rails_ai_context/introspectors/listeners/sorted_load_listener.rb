# frozen_string_literal: true

require "set"

module RailsAiContext
  module Introspectors
    module Listeners
      # The lines of a loop that loads a sorted listing of Ruby files, so they
      # load in name order: `Dir["db/seeds/*.rb"].sort.each { |f| load f }`, or
      # the same through a local the sorted listing was assigned to.
      class SortedLoadListener < BaseListener
        SORTS = %i[sort sort_by sort! sort_by!].freeze
        LOOPS = %i[each each_with_index].freeze
        LOADS = %i[load require require_relative].freeze

        def initialize
          super
          @sorted_locals = Set.new
        end

        def on_local_variable_write_node_enter(node)
          @sorted_locals << node.name if sorted_listing?(node.value)
        end

        def on_call_node_enter(node)
          return unless LOOPS.include?(node.name) && loads_entries?(node.block)

          receiver = node.receiver
          return unless sorted_listing?(receiver) ||
                        (receiver.is_a?(Prism::LocalVariableReadNode) && @sorted_locals.include?(receiver.name))

          @results << node.location.start_line
        end

        private

        def sorted_listing?(node)
          node.is_a?(Prism::CallNode) && SORTS.include?(node.name) && ruby_listing?(node.receiver)
        end

        # `Dir[...]` or `Dir.glob(...)` with a pattern that ends in `.rb`.
        def ruby_listing?(node)
          return false unless node.is_a?(Prism::CallNode) && %i[[] glob].include?(node.name) && dir?(node.receiver)

          Array(node.arguments&.arguments).any? do |argument|
            AstWalk.each(argument).any? { |part| part.is_a?(Prism::StringNode) && part.unescaped.end_with?(".rb") }
          end
        end

        def dir?(node)
          (node.is_a?(Prism::ConstantReadNode) || (node.is_a?(Prism::ConstantPathNode) && node.parent.nil?)) && node.name == :Dir
        end

        # A block that loads each entry it is handed, or `&method(:load)`.
        def loads_entries?(block)
          if block.is_a?(Prism::BlockArgumentNode)
            call = block.expression
            return call.is_a?(Prism::CallNode) && call.name == :method &&
                   Array(call.arguments&.arguments).any? { |argument| argument.is_a?(Prism::SymbolNode) && LOADS.include?(argument.unescaped.to_sym) }
          end
          return false unless block.is_a?(Prism::BlockNode) && block.body

          entries = entry_names(block.parameters)
          AstWalk.each(block.body).any? do |node|
            node.is_a?(Prism::CallNode) && node.receiver.nil? && LOADS.include?(node.name) &&
              Array(node.arguments&.arguments).any? { |argument| reads_entry?(argument, entries) }
          end
        end

        # The names the block hands its first value by: a parameter, `_1`, or `it`.
        def entry_names(parameters)
          case parameters&.type
          when :block_parameters_node
            first = parameters.parameters&.requireds&.first
            first.respond_to?(:name) ? [ first.name ] : []
          when :numbered_parameters_node then [ :_1 ]
          when :it_parameters_node then [ :it ]
          else []
          end
        end

        def reads_entry?(argument, entries)
          AstWalk.each(argument).any? do |node|
            (node.is_a?(Prism::LocalVariableReadNode) && entries.include?(node.name)) ||
              (node.type == :it_local_variable_read_node && entries.include?(:it))
          end
        end
      end
    end
  end
end
