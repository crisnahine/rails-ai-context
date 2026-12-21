# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # The columns, references and indexes a create_table or change_table
      # block adds, as the top-level statement each runs on the block's table:
      # `t.bigint :user_id` as add_column, `t.references :user` as
      # add_reference, `t.index :user_id` as add_index. A column given
      # `index:` (other than false) carries its own index. MigrationDslListener
      # reads only the top-level statements.
      class MigrationBlockListener < BaseListener
        TABLE_BLOCKS = %i[create_table change_table].to_set.freeze
        REFERENCES = %i[references belongs_to].to_set.freeze
        Block = Struct.new(:location, :name, :table)

        def on_call_node_enter(node)
          if node.receiver.nil? && TABLE_BLOCKS.include?(node.name)
            note_block(node)
          elsif (table = block_table(node.receiver))
            extract_block_call(node, table)
          end
        end

        private

        def note_block(node)
          table = literal_string(node.arguments&.arguments&.first) or return
          params = node.block.parameters if node.block.is_a?(Prism::BlockNode)
          param = params.parameters&.requireds&.first if params.is_a?(Prism::BlockParametersNode)
          return unless param.respond_to?(:name)

          (@blocks ||= []) << Block.new(node.block.location, param.name, table)
        end

        # The table of the innermost block whose own parameter the receiver reads.
        def block_table(receiver)
          return unless receiver.is_a?(Prism::LocalVariableReadNode)

          offset = receiver.location.start_offset
          Array(@blocks).reverse_each.find do |block|
            block.name == receiver.name && offset.between?(block.location.start_offset, block.location.end_offset)
          end&.table
        end

        def extract_block_call(node, table)
          args = node.arguments&.arguments || []
          positional = args.reject { |arg| arg.is_a?(Prism::KeywordHashNode) || arg.is_a?(Prism::HashNode) }
          options = extract_keyword_options(node)
          line = node.location.start_line

          if node.name == :index
            @results << { action: :add_index, table: table, columns: literal_strings(args.first), options: options, location: line }
          elsif REFERENCES.include?(node.name)
            positional.each do |arg|
              ref = literal_string(arg) or next
              @results << { action: :add_reference, table: table, ref: ref, options: options, location: line }
            end
          elsif node.name == :column || SchemaDslListener::COLUMN_TYPES.include?(node.name.to_s)
            positional = positional.first(1) if node.name == :column
            positional.each do |arg|
              column = literal_string(arg) or next
              @results << { action: :add_column, table: table, column: column, options: options, location: line }
              next if options[:index].nil? || options[:index] == false

              @results << { action: :add_index, table: table, columns: [ column ], options: {}, location: line }
            end
          end
        end
      end
    end
  end
end
