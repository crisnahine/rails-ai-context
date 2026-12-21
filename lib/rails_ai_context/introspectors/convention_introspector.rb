# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Detects high-level Rails conventions and patterns in use,
    # giving AI assistants critical context about the app's architecture.
    class ConventionIntrospector < Base
      extend StaticTier
      static_tier :runtime_only

      # @return [Hash] detected conventions and patterns
      def call
        {
          architecture: detect_architecture,
          patterns: detect_patterns,
          directory_structure: scan_directory_structure,
          config_files: detect_config_files,
          custom_directories: detect_custom_directories
        }
      end

      private

      def detect_architecture
        arch = []
        arch << "api_only" if app.config.api_only
        arch << "hotwire" if stimulus? || gem_present?("turbo-rails")
        arch << "graphql" if dir_exists?("app/graphql")
        arch << "grape_api" if dir_exists?("app/api") && gem_present?("grape")
        arch << "service_objects" if dir_exists?("app/services")
        arch << "form_objects" if dir_exists?("app/forms")
        arch << "query_objects" if dir_exists?("app/queries")
        arch << "presenters" if dir_exists?("app/presenters") || dir_exists?("app/decorators")
        arch << "view_components" if dir_exists?("app/components")
        arch << "phlex" if gem_present?("phlex-rails")
        arch << "stimulus" if stimulus?
        arch << "importmaps" if file_exists?("config/importmap.rb")
        arch << "concerns_models" if concern_files_exist?("app/models/concerns")
        arch << "concerns_controllers" if concern_files_exist?("app/controllers/concerns")
        arch << "validators" if dir_exists?("app/validators")
        arch << "policies" if SourceScan.paths(root, kind: "app/policies").any?
        arch << "serializers" if dir_exists?("app/serializers")
        arch << "notifiers" if dir_exists?("app/notifiers")
        arch << "pwa" if file_exists?("app/views/pwa")
        arch << "docker" if DOCKER_FILES.any? { |file| file_exists?(file) }
        arch << "kamal" if file_exists?("config/deploy.yml")
        arch << "ci_github_actions" if dir_exists?(".github/workflows")
        arch << "solid_queue" if gem_present?("solid_queue")
        arch << "solid_cache" if gem_present?("solid_cache")
        arch << "solid_cable" if gem_present?("solid_cable")
        %w[dry-validation dry-types dry-struct dry-monads].each do |gem|
          arch << "dry_rb" if gem_present?(gem)
        end
        arch << "multi_tenant" if gem_present?("apartment") || gem_present?("acts_as_tenant") || gem_present?("ros-apartment")
        arch << "feature_flags" if gem_present?("flipper") || gem_present?("launchdarkly-server-sdk") || gem_present?("split") || gem_present?("unleash")
        arch << "error_monitoring" if RailsAiContext::GemLock.for(root).any?(ConfigIntrospector::ERROR_MONITORS.values)
        arch << "event_driven" if gem_present?("ruby-kafka") || gem_present?("karafka") || gem_present?("bunny") || gem_present?("sneakers") || gem_present?("aws-sdk-sns") || gem_present?("aws-sdk-sqs")
        arch << "zeitwerk" if defined?(Zeitwerk) && defined?(Rails) && Rails.autoloaders.respond_to?(:main)
        arch.uniq
      end

      def detect_patterns
        patterns = []

        # Check for common Rails patterns in model files. Concerns stay in:
        # a macro declared in one is the app's pattern as much as any other.
        model_records = SourceScan.each(root, kind: "app/models", skip_concerns: false).to_a
        if model_records.any?
          # Collect AST-detected macros across all model files
          all_macros = Set.new
          all_association_options = []

          app_models = model_records.each_with_object({}) do |record, found|
            found[DeclaredConstant.resolve(record.source, record.path_name)] ||= record if DeclaredConstant.declares_class?(record.source, path_name: record.path_name)
          end
          app_model_names = app_models.keys
          # Source-choosing, so a structure.sql app answers these schema
          # questions instead of falling to the looser source scans below.
          schema = SchemaReader.for(root)
          schema_readable = schema.tables.any?

          has_sti_subclass = false
          has_inheritance_column = false
          has_current_attributes = false

          model_records.each do |record|
            ast = SourceIntrospector.walk_source(record.source, {
              macros: -> {
                Listeners::GenericMacroListener.new(
                  :acts_as_paranoid, :has_paper_trail, :audited,
                  :aasm, :state_machine, :workflow,
                  :acts_as_tenant, :multi_tenant,
                  :searchkick, :pg_search_scope, :multisearchable,
                  :acts_as_taggable, :acts_as_taggable_on,
                  :friendly_id,
                  :acts_as_nested_set, :has_ancestry, :has_closure_tree, :acts_as_tree
                )
              },
              builtin_macros: Listeners::MacrosListener,
              mixins: Listeners::MixinsListener,
              associations: Listeners::AssociationsListener,
              # self.inheritance_column= is an assignment via CallNode with self receiver
              inheritance: -> { Listeners::ChainedCallListener.new(:inheritance_column=) }
            })

            ast[:macros].each { |h| all_macros << h[:macro] }
            ast[:builtin_macros].each { |h| all_macros << h[:macro] }
            all_macros << :discard if ast[:mixins].any? { |m| m[:ancestor] && m[:name] == "Discard::Model" }
            ast[:associations].each { |a| all_association_options << a[:options] }
            has_inheritance_column = true if ast[:inheritance].any? { |call| sti_column?(call[:values].first) }

            superclass = extract_superclass_path(record.source)
            if superclass && superclass != "ApplicationRecord" && app_model?(superclass, app_model_names)
              # Only the dump says whether the parent table carries a type
              # column, so an unreadable schema leaves this to the
              # inheritance_column check below rather than a source guess.
              has_sti_subclass = true if schema_readable && sti_tables_for(superclass, app_models).any? { |t| schema.column?(t, "type") }
            end

            has_current_attributes = true if superclass == "ActiveSupport::CurrentAttributes"
          end

          # A soft-delete column is a schema fact, so prefer the schema. An app
          # with no dump and no migrations falls back to the looser source match.
          has_deleted_at = if schema_readable
            schema.any_column?("deleted_at") || schema.any_column?("discarded_at")
          else
            model_records.any? { |record| RubySource.without_comments(record.source).match?(/deleted_at|discarded_at/) }
          end

          patterns << "sti" if has_inheritance_column || has_sti_subclass

          patterns << "polymorphic" if all_association_options.any? { |opts| opts[:polymorphic] == true }
          patterns << "soft_delete" if all_macros.intersect?(%i[acts_as_paranoid discard].to_set) || has_deleted_at
          patterns << "versioning" if all_macros.intersect?(%i[has_paper_trail audited].to_set)
          patterns << "state_machine" if all_macros.intersect?(%i[aasm state_machine workflow].to_set)
          patterns << "multi_tenancy" if all_macros.intersect?(%i[acts_as_tenant multi_tenant].to_set)
          patterns << "searchable" if all_macros.intersect?(%i[searchkick pg_search_scope multisearchable].to_set)
          patterns << "taggable" if all_macros.intersect?(%i[acts_as_taggable acts_as_taggable_on].to_set)
          patterns << "sluggable" if all_macros.intersect?(%i[friendly_id].to_set)
          patterns << "nested_set" if all_macros.intersect?(%i[acts_as_nested_set has_ancestry has_closure_tree acts_as_tree].to_set)
          patterns << "current_attributes" if has_current_attributes
          patterns << "encrypted_attributes" if all_macros.include?(:encrypts)
          patterns << "normalizations" if all_macros.include?(:normalizes)
        end

        # ViewComponent and Phlex are architecture (detect_architecture), not listed twice.
        patterns << "async_queries" if uses_async_queries?

        patterns
      end

      # The async query methods Active Record defines: load_async (7.0) and the
      # Relation, calculation and querying ones 7.1 added.
      ASYNC_QUERY_METHODS = %i[
        load_async
        async_count async_sum async_minimum async_maximum async_average
        async_pluck async_pick async_ids
        async_find_by_sql async_count_by_sql
      ].freeze

      def uses_async_queries?
        %w[app/controllers app/services app/jobs app/models].any? do |kind|
          SourceScan.each(root, kind: kind, skip_concerns: false).any? do |record|
            # AST-based detection: ignores comments automatically
            ast = SourceIntrospector.walk_source(record.source, {
              async: -> { Listeners::ChainedCallListener.new(*ASYNC_QUERY_METHODS) }
            })
            ast[:async].any?
          end
        end
      rescue => e
        RailsAiContext.debug_fail(e, false, label: "uses_async_queries?")
      end

      SCRIPT_FILES = "**/*.{js,jsx,mjs,cjs,ts,tsx,vue,svelte}"
      # Files a directory holds besides Ruby, which SourceScan leaves out.
      NON_RUBY_FILES = {
        "app/javascript" => SCRIPT_FILES,
        "app/javascript/controllers" => SCRIPT_FILES,
        "app/views" => "**/*.{erb,haml,slim,jbuilder,builder,ruby}",
        "lib/tasks" => "**/*.rake"
      }.freeze

      def scan_directory_structure
        important_dirs = %w[
          app/models app/controllers app/views app/jobs
          app/mailers app/channels app/services app/forms
          app/queries app/presenters app/decorators
          app/components app/graphql app/api
          app/policies app/serializers app/validators
          app/notifiers app/mailboxes
          app/javascript/controllers
          config/initializers db/migrate lib/tasks
          spec test
        ]

        # Plus whatever else the app keeps under app/. A fixed list left
        # `app/workers` - 516 files on one app - out of the only section that
        # carries file counts, so the biggest code area had no number anywhere.
        (important_dirs | app_child_dirs).each_with_object({}) do |dir, hash|
          count = SourceScan.paths(root, kind: dir, skip_concerns: false).count
          glob = NON_RUBY_FILES[dir]
          count += PathResolver.dirs_for(root, dir).sum { |path| Dir.glob(glob, base: path).size } if glob

          hash[dir] = count if count > 0
        end
      end

      def app_child_dirs
        app_dir = File.join(root, "app")
        return [] unless Dir.exist?(app_dir)

        Dir.children(app_dir)
          .select { |child| File.directory?(File.join(app_dir, child)) }
          .map { |child| "app/#{child}" }
          .sort
      rescue StandardError => e
        RailsAiContext.debug_fail(e, [], label: "app_child_dirs")
      end

      # The build and Compose files the devops section reads, under every name it reads them by.
      DOCKER_FILES = (EnvReferences::DOCKERFILES + DevOpsIntrospector::COMPOSE_FILES).freeze
      CONFIG_FILES = (%w[
        config/database.yml config/credentials.yml.enc
        config/cable.yml config/storage.yml
        config/sidekiq.yml config/deploy.yml
        config/importmap.rb config/tailwind.config.js
        config/puma.rb config/application.rb
        config/locales/en.yml
        package.json Gemfile
        Procfile Procfile.dev
        .rubocop.yml .standard.yml .erb_lint.yml .erb-lint.yml .rspec
        sorbet/config Steepfile
        .github/workflows/ci.yml
      ] + DOCKER_FILES).freeze
      READS = CONFIG_FILES

      def detect_config_files
        CONFIG_FILES.select { |f| file_exists?(f) }
      end

      STANDARD_APP_DIRS = %w[
        models controllers views helpers jobs mailers channels components
        assets javascript
      ].to_set.freeze

      def detect_custom_directories
        app_dir = File.join(root, "app")
        return [] unless Dir.exist?(app_dir)

        Dir.children(app_dir)
          .select { |d| File.directory?(File.join(app_dir, d)) }
          .reject { |d| STANDARD_APP_DIRS.include?(d) || SafePath.sensitive?("app/#{d}/") }
          .sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_custom_directories")
      end

      # A superclass written without its namespace, inside `module Admin`,
      # still names the app's `Admin::Report`.
      def app_model?(superclass, names)
        names.include?(superclass) ||
          (!superclass.include?("::") && names.any? { |name| name.demodulize == superclass })
      end

      # Rails names a namespaced model's table by the demodulized class unless
      # the module sets a prefix, so both spellings are candidates. A parent
      # that assigns its own table_name reads that table and no other.
      def sti_tables_for(parent, app_models = {})
        name = app_models.key?(parent) ? parent : app_models.keys.find { |model| model.demodulize == parent }
        record = app_models[name]
        own = record && TableName.explicit(record.source, name, root)
        return [ own ] if own

        [ parent.demodulize.underscore.pluralize, parent.underscore.tr("/", "_").pluralize ].uniq
      end

      # `self.inheritance_column = nil`, `false` or `:_type_disabled` is how an
      # app turns STI off, so only a column name says it is on.
      def sti_column?(value)
        !value.nil? && !%w[false _type_disabled].include?(value.to_s)
      end

      # The full superclass path (e.g. "ActiveSupport::CurrentAttributes") of
      # the first class in the file that names one.

      def extract_superclass_path(source)
        DeclaredConstant.declarations(source).filter_map(&:superclass).first
      end

      def stimulus?
        return @stimulus if defined?(@stimulus)

        @stimulus = StimulusIntrospector.used?(root.to_s)
      end

      def dir_exists?(relative_path)
        Dir.exist?(File.join(root, relative_path))
      end

      # A freshly-generated Rails app ships empty concerns/ directories (holding
      # only a .keep file), and some apps keep only validator classes there
      # (one app keeps 37), so the claim needs one file that declares no class: a module.
      def concern_files_exist?(relative_path)
        ConcernPaths.files(File.join(root, relative_path), root).any? do |path|
          source = SafeFile.read(path)
          source && !DeclaredConstant.declares_class?(source, path_name: File.basename(path, ".rb").camelize)
        end
      end

      def file_exists?(relative_path)
        File.exist?(File.join(root, relative_path))
      end

      def gem_present?(name)
        RailsAiContext::GemLock.for(root).present?(name)
      end
    end
  end
end
