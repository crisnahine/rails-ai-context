# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Discovers database seed configuration: db/seeds.rb structure,
    # seed files in db/seeds/ directory, and what models they populate.
    class SeedsIntrospector < Base
      extend StaticTier
      static_tier :files_only

      # @return [Hash] seed file info and detected models
      def call
        {
          seeds_file: analyze_seeds_file,
          seed_files: discover_seed_files,
          models_seeded: detect_seeded_models
        }
      end

      private

      # Both collectors' macros in one list, so a seed file is walked once.
      SEED_CALLS = %i[
        create create! find_or_create_by find_or_create_by! upsert insert_all
        new first_or_create seed
      ].freeze

      def walked(path)
        @walked ||= {}
        @walked[path] ||= SourceIntrospector.walk(path, {
          chained: -> { Listeners::ChainedCallListener.new(*SEED_CALLS) },
          sorted_loads: Listeners::SortedLoadListener
        })
      end

      def chained_calls(path) = walked(path)[:chained]

      def seed_paths
        @seed_paths ||= begin
          dir = File.join(root, "db/seeds")
          Dir.exist?(dir) ? PathResolver.glob(dir, "**/*.rb").sort.reject { |path| PathResolver.linked_out?(path, root) } : []
        end
      end

      def analyze_seeds_file
        path = File.join(root, "db/seeds.rb")
        return nil unless File.exist?(path)

        content = RailsAiContext::SafeFile.read(path)
        # The file is there even when it cannot be read: say so, with why.
        return { exists: true, error: "unreadable or over max_file_size" } unless content

        chained = chained_calls(path)
        text = RubySource.without_comments(content)
        code = RubySource.code_only(content)

        {
          exists: true,
          lines: content.lines.count,
          uses_find_or_create: chained.any? { |c| c[:method].start_with?("find_or_create_by") },
          uses_create: chained.any? { |c| c[:method].start_with?("create") },
          uses_upsert: chained.any? { |c| c[:method].start_with?("upsert") },
          uses_insert_all: chained.any? { |c| c[:method].start_with?("insert_all") },
          # Which libraries the seed file reaches for is vocabulary, not
          # structure; a mention anywhere is the signal. Regex stays.
          uses_faker: content.match?(/Faker::/),
          uses_factory_bot: content.match?(/FactoryBot/),
          uses_csv: content.match?(/CSV\.|require.*csv/i),
          # A load, a branch and an order are code, so a comment or a string naming one is no signal.
          # Regex on code_only text, and on comment-free text where the match needs a path string but starts in code.
          loads_directory: code.match?(/\bDir(?:\[|\.glob)/) || starts_in_code?(text, code, /\bload\b.*seeds/),
          environment_conditional: code.match?(/\bRails\.env\b/),
          has_ordering: walked(path)[:sorted_loads].any? || starts_in_code?(text, code, /\bload\s+["'].*_\d+\.rb|\brequire_relative\s+["'].*_\d+/)
        }
      rescue => e
        { exists: true, error: e.message }
      end

      def starts_in_code?(text, code, pattern)
        text.scan(pattern) { return true unless code[Regexp.last_match.begin(0)] == " " }
        false
      end

      def discover_seed_files
        seed_paths.map do |path|
          {
            file: path.sub("#{root}/", ""),
            name: File.basename(path, ".rb")
          }
        end
      end

      def detect_seeded_models
        models = Set.new
        seed_files = [ File.join(root, "db/seeds.rb") ] + seed_paths
        app_models = model_classes.map(&:first).to_set

        seed_files.each do |path|
          next unless File.exist?(path)

          chained_calls(path).each do |entry|
            model_name = entry[:receiver]
            models << model_name if model_name && (app_models.include?(model_name) || loaded_record?(model_name))
          end
        end

        models.sort.to_a
      end

      # Booted, a record class a gem or engine defines (ActiveStorage::Blob) is seeded too.
      def loaded_record?(name)
        return false unless model_base_check && name.match?(/\A[A-Z]\w*(::[A-Z]\w*)*\z/)

        klass = loaded_constant(name.split("::"))
        klass.is_a?(Class) && klass < ActiveRecord::Base
      rescue NameError
        false
      end
    end
  end
end
