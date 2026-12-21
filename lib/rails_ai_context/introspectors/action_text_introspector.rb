# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Discovers Action Text usage: rich text fields per model.
    class ActionTextIntrospector < Base
      extend StaticTier
      static_tier :files_only

      def call
        {
          installed: framework_loaded?("actiontext", :ActionText),
          rich_text_fields: extract_rich_text_fields,
          trix_customizations: detect_trix_customizations
        }
      end

      private

      def detect_trix_customizations
        customs = []
        js_dirs = [ File.join(app.root, "app", "javascript"), File.join(app.root, "app", "assets", "javascripts") ]
        js_dirs.each do |dir|
          FileWalk.glob(dir, "**/*.{js,ts}", root: app.root.to_s).each do |path|
            content = RailsAiContext::SafeFile.read(path) or next
            customs << "custom_toolbar" if content.match?(/Trix\.config\.toolbar/)
            customs << "custom_attachment" if content.match?(/trix-attachment|Trix\.Attachment/)
            customs << "custom_editor" if content.match?(/trix-initialize|trix-change/)
          end
        end
        customs.uniq
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_trix_customizations")
      end

      def extract_rich_text_fields
        fields = []
        model_file_classes.each do |record, names|
          ast_data = SourceIntrospector.walk_source(record.source, { macros: Listeners::MacrosListener })
          names.each do |model_name|
            ConcernMembership.owned_by(ast_data[:macros], model_name, others: names - [ model_name ]).each do |m|
              next unless m[:macro] == :has_rich_text
              fields << { model: model_name, field: m[:attribute] }
            end
          end
        end

        fields.sort_by { |f| [ f[:model], f[:field] ] }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_rich_text_fields")
      end
    end
  end
end
