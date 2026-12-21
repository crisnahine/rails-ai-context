# frozen_string_literal: true

require "prism"

module RailsAiContext
  # The format collector a `respond_to` block yields, by the name the block gives it. A CSP or
  # permissions policy block is read the same way.
  module RespondToBlock
    module_function

    # `|f|` names it f, `_1` and `it` name it so, and a block that names none reads `unnamed`.
    def collector(block, unnamed: :format)
      case (params = block.parameters)
      when Prism::NumberedParametersNode then :_1
      when Prism::ItParametersNode then :it
      when Prism::BlockParametersNode
        first = params.parameters&.requireds&.first
        first.is_a?(Prism::RequiredParameterNode) ? first.name : unnamed
      else unnamed
      end
    end

    # Whether receiver reads the collector the block named name. Prism reads `it` as a node of its own,
    # and `format` in a block that names no parameter as a call.
    def collector?(receiver, name)
      case receiver
      when Prism::LocalVariableReadNode then receiver.name == name
      when Prism::ItLocalVariableReadNode then name == :it
      when Prism::CallNode then name == :format && receiver.name == :format && receiver.receiver.nil? && receiver.arguments.nil?
      else false
      end
    end
  end
end
