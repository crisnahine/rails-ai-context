# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    module Listeners
      # A mail is sent off the message an action builds, never off the mailer itself:
      # in `UserMailer.with(u: u).welcome.deliver_now` the call a reader would write is
      # `UserMailer.welcome`, so a delivery's hit also carries `message: [mailer, action]`.
      class DeliveryCallListener < MethodCallListener
        DELIVERIES = %i[deliver_later deliver_now].freeze

        def on_call_node_enter(node)
          found = @results.size
          super
          return unless @results.size > found && DELIVERIES.include?(node.name)

          message = mail_message(node.receiver)
          @results.last[:message] = message if message
        end

        private

        # [mailer, action] for `Mailer.action(...)` or `Mailer.with(...).action`, else nil.
        def mail_message(node)
          return unless node.is_a?(Prism::CallNode) && node.name != :with

          mailer = node.receiver
          mailer = mailer.receiver if mailer.is_a?(Prism::CallNode) && mailer.name == :with
          return unless mailer.is_a?(Prism::ConstantReadNode) || mailer.is_a?(Prism::ConstantPathNode)

          [ mailer.slice.delete_prefix("::"), node.name.to_s ]
        end
      end
    end
  end
end
