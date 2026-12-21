# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Scans view layer: layouts, templates, partials, helpers,
    # view components, and template engine detection.
    class ViewIntrospector < Base
      extend StaticTier
      static_tier :files_only

      def call
        {
          layouts: extract_layouts,
          templates: extract_templates,
          partials: extract_partials,
          helpers: extract_helpers,
          template_engines: detect_template_engines,
          form_builders_detected: detect_form_builders,
          component_usage: detect_component_usage
        }
      end

      # Only the Ruby a template runs, as [text, code]: ERB tag bodies, a HAML or Slim template's Ruby, or the
      # file whole. Code is the same text with comments and string bodies blanked, every offset kept.
      def self.template_ruby(path, text)
        path = path.to_s
        if path.end_with?(".erb")
          ruby = RailsAiContext::ErbSource.tag_bodies(text)
          return [ ruby, RailsAiContext::RubySource.code_only(ruby, cache: false) ]
        end

        if (pieces = RailsAiContext::MarkupSource.pieces(text, path))
          code = pieces.map { |piece, ruby| ruby ? RailsAiContext::RubySource.code_only(piece, cache: false) : piece }
          return [ pieces.map(&:first).join("\n"), code.join("\n") ]
        end

        [ text, path.end_with?(*RenderCalls::RUBY_TEMPLATE_EXTENSIONS) ? RailsAiContext::RubySource.code_only(text) : text ]
      end

      private

      # Every view file across every views root, an in-repo engine's or plugin's
      # included, named the way the app renders it.
      def view_files(glob = "**/*")
        @view_files ||= {}
        @view_files[glob] ||= RailsAiContext::ViewFile.each(root, glob)
      end

      def extract_layouts
        RailsAiContext::ViewFile.layouts(root).filter_map do |path, relative|
          name = relative.delete_prefix(RailsAiContext::ViewFile::LAYOUTS)
          content = RailsAiContext::SafeFile.read(path)
          unless content
            next { name: name }
          end
          yields = layout_yields(path, content)
          entry = { name: name }
          entry[:yields] = yields unless yields.empty?
          entry
        end.uniq { |l| l[:name] }.sort_by { |l| l[:name] }
      end

      YIELD = /\byield\b(?:\s*\(?\s*(?::(\w+)|["'](\w+)["']))?/
      # `content_for?(:x)` asks; `content_for(:x)` alone reads. With a value or a block it sets.
      CONTENT_FOR = /\bcontent_for(\?)?\s*\(?\s*(?::(\w+)|["'](\w+)["'])\s*(?:(,)|\)?\s*(do\b|\{))?/
      # The unnamed `yield`, where the action's own template lands.
      MAIN_YIELD = "(main)"
      def layout_yields(path, content)
        ruby, code = self.class.template_ruby(path, content)
        found = []
        ruby.scan(Regexp.union(YIELD, CONTENT_FOR)) do
          m = Regexp.last_match
          next if code[m.begin(0)] == " "

          if m[0].start_with?("yield")
            found << (m[1] || m[2] || MAIN_YIELD)
          elsif m[3] || !(m[6] || m[7])
            found << (m[4] || m[5])
          end
        end
        found.uniq
      end

      def extract_templates
        templates = {}
        view_files.each do |path, relative|
          next unless RailsAiContext::ViewFile.template?(path)
          next if RailsAiContext::ViewFile.in_layouts?(relative)
          next if File.basename(relative).start_with?("_")

          controller = File.dirname(relative)
          templates[controller] ||= []
          templates[controller] << File.basename(relative)
        end

        templates.transform_values(&:sort)
      end

      def extract_partials
        shared = []
        per_controller = {}

        view_files("**/_*").each do |path, relative|
          next unless RailsAiContext::ViewFile.template?(path)
          dir = File.dirname(relative)
          name = File.basename(relative)

          if dir == "shared"
            shared << name
          else
            per_controller[dir] ||= []
            per_controller[dir] << name
          end
        end

        { shared: shared.sort, per_controller: per_controller.transform_values(&:sort) }
      end

      # Every helper directory rails_get_helper_methods reads: packs, in-repo engines and extra paths too.
      # A helper under app/helpers is named by its path there, one elsewhere by its path from the root.
      def extract_helpers
        app_dir = File.join(root, "app/helpers")
        PathResolver.dirs_for(root, "app/helpers").flat_map do |dir|
          FileWalk.glob(dir, "**/*.rb", root: root).filter_map do |path|
            source = RailsAiContext::SafeFile.read(path)
            next if source && !HelperNames.view_helper?(source, path, dir)

            relative = path.sub("#{dir}/", "")
            # The module's instance methods, as HelperNames reads what a view can call.
            owner = HelperNames.helper_module(source.to_s, path, dir)
            ast_data = SourceIntrospector.walk(path, { methods: Listeners::MethodsListener }, source: source)
            methods = ActionResolver.own_methods(ast_data[:methods], owner).select { |m| m[:scope] == :instance }.map { |m| m[:name] }
            {
              file: dir == app_dir ? relative : path.delete_prefix("#{root}/"),
              methods: methods
            }
          rescue => e
            RailsAiContext.debug_fail(e, nil, label: "extract_helpers")
          end
        end.sort_by { |h| h[:file] }
      end

      def detect_template_engines
        extensions = view_files.filter_map do |path, _relative|
          ext = File.extname(path).delete(".")
          ext unless ext.empty?
        end

        engines = []
        engines << "erb" if extensions.include?("erb")
        engines << "haml" if extensions.include?("haml")
        engines << "slim" if extensions.include?("slim")
        engines << "jbuilder" if extensions.include?("jbuilder")
        engines
      end

      FORM_BUILDER_PATTERNS = {
        "form_with" => /\bform_with\b/,
        "form_for" => /\bform_for\b/,
        "simple_form_for" => /\bsimple_form_for\b/,
        "formtastic" => /\bsemantic_form_for\b/
      }.freeze

      def detect_form_builders
        # The glob spans ERB, HAML, Slim and Phlex `.rb`, and only the last has
        # a Ruby AST. One text matcher over each one's Ruby keeps the count consistent across them.
        counts = Hash.new(0)
        view_files("**/*.{erb,haml,slim,rb}").each do |path, _relative|
          content = RailsAiContext::SafeFile.read(path) or next
          self.class.form_builders_in(path, content).each { |name, count| counts[name] += count }
        end

        self.class.ranked(counts)
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "detect_form_builders")
      end

      # The form helpers one template calls, with how often.
      def self.form_builders_in(path, content)
        return {} unless FORM_BUILDER_PATTERNS.each_value.any? { |pattern| content.match?(pattern) }

        code = template_ruby(path, content).last
        FORM_BUILDER_PATTERNS.to_h { |name, pattern| [ name, code.scan(pattern).size ] }.select { |_, count| count.positive? }
      end

      # Most used first; a tie keeps the order the counts came in.
      def self.ranked(counts)
        counts.sort_by.with_index { |(_, count), i| [ -count, i ] }.to_h
      end

      def detect_component_usage
        view_files("**/*.{erb,haml,slim,rb}").flat_map do |path, _relative|
          content = RailsAiContext::SafeFile.read(path) or next []
          self.class.components_in(path, content)
        end.uniq.sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_component_usage")
      end

      # The components one template renders; the same mixed-extension text match as the form helpers.
      def self.components_in(path, content)
        return [] unless content.match?(RenderCalls::COMPONENT_RENDER)

        template_ruby(path, content).last.scan(RenderCalls::COMPONENT_RENDER).flatten
      end
    end
  end
end
