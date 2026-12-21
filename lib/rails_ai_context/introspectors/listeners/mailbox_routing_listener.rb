# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      class MailboxRoutingListener < BaseListener
        LIFECYCLE_CALLBACKS = %i[
          before_processing after_processing around_processing
        ].to_set.freeze

        def on_call_node_enter(node)
          return unless node.receiver.nil?

          if node.name == :routing
            extract_routing(node)
          elsif LIFECYCLE_CALLBACKS.include?(node.name)
            extract_callback(node)
          end
        end

        private

        def extract_routing(node)
          args = node.arguments&.arguments || []
          args.each do |arg|
            case arg
            when Prism::KeywordHashNode, Prism::HashNode
              arg.elements.each do |assoc|
                next unless assoc.is_a?(Prism::AssocNode)
                # `all: :catchall` is the :all address, written as a label.
                pattern = assoc.key.is_a?(Prism::SymbolNode) ? ":#{assoc.key.unescaped}" : node_source(assoc.key)
                action = extract_value(assoc.value)
                @results << {
                  type:     :routing,
                  pattern:  pattern,
                  action:   action.to_s,
                  location: node.location.start_line
                }
              end
            end
          end
        end

        # ActionMailbox::Callbacks passes the block and every argument to
        # set_callback, which runs the block first. A block or a lambda has no
        # name, so it carries the marker the model callbacks use.
        def extract_callback(node)
          positional = (node.arguments&.arguments || []).reject { |a| a.is_a?(Prism::KeywordHashNode) }
          methods = (node.block ? [ CallbacksListener::INLINE_BLOCK ] : []) + positional.filter_map do |arg|
            proc_argument?(arg) ? CallbacksListener::INLINE_BLOCK : literal_string(arg)
          end
          methods.each do |method|
            @results << {
              type:          :callback,
              callback_type: node.name.to_s,
              method:        method.to_s,
              location:      node.location.start_line
            }
          end
        end

        def node_source(node)
          filtered(NodeSource.text(node))
        rescue
          RailsAiContext::Confidence::INFERRED
        end
      end
    end
  end
end
