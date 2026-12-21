# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      class VariantCallListener < ChainedCallListener
        include OwnerScope

        def initialize
          super(:variant)
        end

        # The class a variant is written in owns it. The receiver is the attachment, not a class the record mixes into.
        def on_call_node_enter(node)
          count = @results.size
          super
          @results.drop(count).each { |result| result.merge!(owner: @owner_stack.dup).delete(:receiver) }
        end
      end
    end
  end
end
