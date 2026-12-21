# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Discovers asset pipeline configuration: Propshaft/Sprockets,
    # importmap pins, CSS framework, JS bundler.
    class AssetPipelineIntrospector < Base
      extend StaticTier
      static_tier :files_only

      # Every name config/importmap.rb pins, read through the AST so a
      # commented-out pin is not one.
      def self.importmap_pins(root)
        path = File.join(root.to_s, "config/importmap.rb")
        return [] unless File.exist?(path)

        ast_data = SourceIntrospector.walk(path, {
          pins: -> { Listeners::GenericMacroListener.new(:pin, :pin_all_from) }
        })

        ast_data[:pins].filter_map { |macro| macro[:args]&.first&.to_s }.sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "importmap_pins")
      end

      CSS_FRAMEWORK_LABELS = {
        "tailwindcss" => "Tailwind CSS", "bootstrap" => "Bootstrap", "bulma" => "Bulma",
        "foundation" => "Foundation", "postcss" => "PostCSS"
      }.freeze

      def self.css_framework(root)
        # Without a lockfile the gems are unknown, and package.json still answers.
        lock = RailsAiContext::GemLock.for(root.to_s)
        has = ->(package) { RailsAiContext::PackageJson.present?(root, package) }
        return "tailwindcss" if lock.present?("tailwindcss-rails") || has.("tailwindcss")
        return "bootstrap" if lock.present?("bootstrap") || has.("bootstrap")
        return "bulma" if has.("bulma")
        return "foundation" if has.("foundation-sites")
        "postcss" if has.("postcss")
      end

      def self.css_framework_label(root)
        CSS_FRAMEWORK_LABELS[css_framework(root)]
      end

      def call
        {
          pipeline: detect_pipeline,
          importmap_pins: self.class.importmap_pins(root),
          css_framework: detect_css_framework,
          js_bundler: detect_js_bundler,
          manifest_files: detect_manifests
        }
      end

      private

      # The rule the gems section and rails_get_config read: a sprockets another gem
      # pulls in, with no sprockets-rails the app loads, is no pipeline.
      def detect_pipeline
        gems = GemIntrospector.new(app)
        return "propshaft" if gems.uses?("propshaft")
        return "sprockets" if gems.uses?("sprockets-rails") || gems.uses?("sprockets")
        "none"
      end

      def detect_css_framework
        self.class.css_framework(root)
      end

      def detect_js_bundler
        return "importmap" if File.exist?(File.join(root, "config/importmap.rb"))

        FrontendFrameworkIntrospector.build_tool(root)
      end

      def detect_manifests
        manifests = []
        manifests << "manifest.js" if File.exist?(File.join(root, "app/assets/config/manifest.js"))
        manifests << "package.json" if File.exist?(File.join(root, "package.json"))
        manifests << "importmap.rb" if File.exist?(File.join(root, "config/importmap.rb"))
        manifests
      end
    end
  end
end
