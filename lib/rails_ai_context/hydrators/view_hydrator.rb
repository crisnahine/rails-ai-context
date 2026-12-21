# frozen_string_literal: true

module RailsAiContext
  module Hydrators
    # Resolves instance variable references in views to model schema hints.
    # Maps @post → Post, @posts → Post (singularized), etc.
    class ViewHydrator
      # Hydrate view instance variables with schema hints.
      # ivar_names: array of instance variable names (without @) used in a view.
      # Returns a HydrationResult with hints for resolved models.
      def self.call(ivar_names, context:)
        names = model_names(ivar_names)
        return HydrationResult.new if names.empty?

        ModelHints.resolve(names, context: context)
      rescue => e
        RailsAiContext.debug_fail(e, HydrationResult.new, label: "ViewHydrator")
      end

      # The model names the ivars point to by convention; ModelHints drops those no model has.
      def self.model_names(ivar_names)
        Array(ivar_names).filter_map { |ivar| ivar_to_model_name(ivar) }.uniq
      end

      # Convert an instance variable name to a model name by convention.
      # @post → "Post", @posts → "Post", @order_items → "OrderItem". A name
      # that is no model (@page, @flash) ModelHints drops, so @order is the
      # app's Order whenever the app has one, as @orders is.
      def self.ivar_to_model_name(ivar_name)
        ivar_name.to_s.singularize.camelize
      rescue StandardError
        nil
      end
      private_class_method :ivar_to_model_name
    end
  end
end
