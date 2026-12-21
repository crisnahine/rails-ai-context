# frozen_string_literal: true

module RailsAiContext
  module Hydrators
    # Parses a controller source file via Prism AST, detects model
    # references, and builds SchemaHint objects for each detected model.
    class ControllerHydrator
      # Hydrate a controller file with schema hints.
      # Returns a HydrationResult with hints for all detected models.
      def self.call(source_path, context:)
        return HydrationResult.new unless source_path && File.exist?(source_path)
        return HydrationResult.new if File.size(source_path) > RailsAiContext.configuration.max_file_size

        model_names = detect_model_references(source_path)
        return HydrationResult.new if model_names.empty?

        ModelHints.resolve(model_names, context: context)
      rescue => e
        RailsAiContext.debug_fail(e, HydrationResult.new, label: "ControllerHydrator")
      end

      # Hydrate snippets already parsed, such as one action and the methods
      # it calls, so an answer about one action names only the models it reaches.
      def self.call_trees(parse_results, context:)
        model_names = Array(parse_results).compact.flat_map { |result| references_in(result) }.uniq.sort
        return HydrationResult.new if model_names.empty?

        ModelHints.resolve(model_names, context: context)
      rescue => e
        RailsAiContext.debug_fail(e, HydrationResult.new, label: "ControllerHydrator")
      end

      # Detect model names referenced in a controller source file using Prism AST.
      def self.detect_model_references(source_path)
        references_in(AstCache.parse(source_path))
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_model_references")
      end
      private_class_method :detect_model_references

      def self.references_in(parse_result)
        listener = Introspectors::Listeners::ModelReferenceListener.new
        Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(parse_result.value)
        listener.results
      end
      private_class_method :references_in
    end
  end
end
