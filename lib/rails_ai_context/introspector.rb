# frozen_string_literal: true

require "time"

module RailsAiContext
  # Orchestrates all sub-introspectors to build a complete
  # picture of the Rails application for AI consumption.
  class Introspector
    attr_reader :app, :config

    def initialize(app)
      @app    = app
      @config = RailsAiContext.configuration
    end

    # Run all configured introspectors and return unified context hash
    #
    # @return [Hash] complete application context
    def call
      RunCache.around_app(app) { Redaction.payload_tokens(introspect_all) }
    end

    # Every reader names a database's adapter from this section, so a preset without it, or one where it failed,
    # still carries the list. A list that cannot be read is a warning, as a failed section is.
    private def fill_multi_database(context)
      context[:multi_database] = Introspectors::MultiDatabaseIntrospector.new(app).listing
    rescue StandardError, ScriptError => e
      RailsAiContext.log_warn "[rails-ai-context] app databases listing failed: #{e.message}"
      failed = { error: e.message }.tap { |data| portable_errors!(data) }
      warnings = (context[:_warnings] ||= [])
      warnings << { introspector: "multi_database", error: failed[:error] } unless section_failed?(warnings, "multi_database")
    end

    # A collector warning says the section is partial; only a section warning says it is gone.
    private def section_failed?(warnings, name)
      warnings.any? { |warning| warning[:introspector] == name && !warning[:collector] }
    end

    # A label can name a file or a constant, so one broken pattern can fail once per file; past the cap
    # the rest are counted rather than listed.
    MAX_COLLECTOR_WARNINGS = 5

    private def collector_warnings(name, failures)
      failures = failures.uniq { |failure| failure[:collector] }
      warnings = failures.first(MAX_COLLECTOR_WARNINGS).map do |failure|
        { introspector: name.to_s, collector: PortablePath.portable_text(failure[:collector], app.root),
          error: PortablePath.portable_text(failure[:error], app.root) }
      end
      rest = failures.size - MAX_COLLECTOR_WARNINGS
      warnings << { introspector: name.to_s, collector: CountPhrase.call(rest, "more collector"), error: "run with DEBUG=1 to see each", count: rest } if rest.positive?
      warnings
    end

    private def log_failure(what, error)
      RailsAiContext.log_warn "[rails-ai-context] #{what} failed: #{error.message}"
    end

    private def introspect_all
      context = {
        app_name: app_name,
        ruby_version: ruby_version,
        ruby_engine: ruby_engine,
        rails_version: rails_version,
        environment: environment_name,
        tier: RailsAiContext.static_tier? ? "static" : "booted",
        generated_at: Time.now.utc.iso8601,
        generator: "rails-ai-context v#{RailsAiContext::VERSION}"
      }

      collected = Hash.new { |hash, key| hash[key] = [] }
      config.introspectors.each do |name|
        introspector = resolve_introspector(name)
        # The sections already answered, for one that reads another's answer
        # rather than working it out a second way.
        introspector.context = context if introspector.respond_to?(:context=)
        context[name], failures = RailsAiContext.collecting_failures { run_introspector(introspector) }
        collected[name].concat(failures)
      rescue StandardError, ScriptError => e
        # ScriptError included: a syntax-broken app file surfacing through
        # eager loading must cost one section, not the whole process (the
        # MCP server would otherwise die mid-session).
        context[name] = { error: e.message }
        log_failure("#{name} introspection", e)
      end

      begin
        # On a copy, so a pass that fails part way leaves the section as the introspector wrote it.
        applied = context[:controllers].deep_dup
        _, failures = RailsAiContext.collecting_failures do
          Introspectors::ControllerIntrospector.apply_routes(applied, context[:routes], app.root)
        end
        context[:controllers] = applied unless applied.nil?
        collected[:controllers].concat(failures)
      rescue StandardError => e
        log_failure("controllers route actions", e)
        routes_failed = { introspector: "controllers", error: e.message }.tap { |data| portable_errors!(data) }
      end

      # Collect warnings for introspectors that failed, and for the parts of a
      # section that did not, so every surface can say what is missing.
      warnings = []
      config.introspectors.each do |name|
        data = context[name]
        portable_errors!(data)
        if data.is_a?(Hash) && data[:error]
          warnings << { introspector: name.to_s, error: data[:error] }
        else
          warnings.concat(collector_warnings(name, collected[name]))
        end
      end
      warnings << routes_failed if routes_failed && !section_failed?(warnings, "controllers")
      context[:_warnings] = warnings if warnings.any?

      fill_multi_database(context) unless Payload.section(context, :multi_database)
      resolve_schema_adapter(context)

      context
    end

    # Symbol → introspector class, for the dispatcher below. Configuration::PRESETS
    # names the same keys by hand: a new introspector goes in both, and the drift
    # guard in introspector_spec.rb fails when :full leaves a mapped one out.
    INTROSPECTOR_MAP = {
      schema: Introspectors::SchemaIntrospector,
      models: Introspectors::ModelIntrospector,
      routes: Introspectors::RouteIntrospector,
      jobs: Introspectors::JobIntrospector,
      gems: Introspectors::GemIntrospector,
      conventions: Introspectors::ConventionIntrospector,
      stimulus: Introspectors::StimulusIntrospector,
      database_stats: Introspectors::DatabaseStatsIntrospector,
      controllers: Introspectors::ControllerIntrospector,
      views: Introspectors::ViewIntrospector,
      view_templates: Introspectors::ViewTemplateIntrospector,
      turbo: Introspectors::TurboIntrospector,
      i18n: Introspectors::I18nIntrospector,
      config: Introspectors::ConfigIntrospector,
      active_storage: Introspectors::ActiveStorageIntrospector,
      action_text: Introspectors::ActionTextIntrospector,
      auth: Introspectors::AuthIntrospector,
      api: Introspectors::ApiIntrospector,
      tests: Introspectors::TestIntrospector,
      rake_tasks: Introspectors::RakeTaskIntrospector,
      assets: Introspectors::AssetPipelineIntrospector,
      devops: Introspectors::DevOpsIntrospector,
      action_mailbox: Introspectors::ActionMailboxIntrospector,
      migrations: Introspectors::MigrationIntrospector,
      seeds: Introspectors::SeedsIntrospector,
      middleware: Introspectors::MiddlewareIntrospector,
      engines: Introspectors::EngineIntrospector,
      env_config: Introspectors::EnvConfigIntrospector,
      multi_database: Introspectors::MultiDatabaseIntrospector,
      components: Introspectors::ComponentIntrospector,
      performance: Introspectors::PerformanceIntrospector,
      frontend_frameworks: Introspectors::FrontendFrameworkIntrospector,
      initializers: Introspectors::InitializerIntrospector,
      autoload: Introspectors::AutoloadIntrospector,
      connection_pool: Introspectors::ConnectionPoolIntrospector,
      active_support: Introspectors::ActiveSupportIntrospector,
      credentials: Introspectors::CredentialsIntrospector,
      security: Introspectors::SecurityIntrospector,
      observability: Introspectors::ObservabilityIntrospector,
      env: Introspectors::EnvIntrospector
    }.freeze

    private

    # `SchemaIntrospector` writes `static_parse` when it read a dump instead of
    # the connection, and every surface that rendered the section raw named a
    # database that does not exist. Fixing that one surface at a time meant
    # `.ai-context.json` and `rails://schema` still disagreed with the
    # multi_database section of the same file. Resolving it here means the
    # context never carries the placeholder, so nothing downstream has to
    # remember. The raw observation stays under `adapter_source` for a reader
    # that needs to know the schema was parsed rather than observed.
    #
    # Runs after the loop: the answer comes from the database config and gem
    # list, which are sections of this same context.
    #
    # Rescued for the same reason the loop above is: this reads two other
    # sections, and a malformed one raising here would cost the whole context
    # rather than one entry. The placeholder surviving is the honest failure.
    def resolve_schema_adapter(context)
      schema = context[:schema]
      return unless schema.is_a?(Hash) && !schema[:error]
      # Only correct a claim that was made. A missing or nil adapter said
      # nothing about the database, and answering for it would be the
      # fabrication this method exists to remove.
      return if schema[:adapter].nil?

      # "unknown" is a placeholder too. Swapping one for another buys nothing
      # and would bury the parse mode that at least says how the schema was read.
      resolved = SchemaAdapter.label(context)
      return if SchemaAdapter.placeholder?(resolved) || resolved == schema[:adapter]

      schema[:adapter_source] = schema[:adapter]
      schema[:adapter] = resolved
    rescue StandardError => e
      RailsAiContext.log_warn "[rails-ai-context] schema adapter resolution failed: #{e.message}"
    end

    def app_name
      return declared_app_name || File.basename(app.root.to_s) if app.is_a?(RailsAiContext::StaticApp)

      if app.class.respond_to?(:module_parent_name)
        app.class.module_parent_name
      else
        app.class.name.deconstantize
      end
    end

    # The module enclosing `class Application < Rails::Application` in
    # config/application.rb - what the booted tier answers as
    # module_parent_name. The directory is a different thing: it is
    # whatever the checkout was named or renamed to.
    def declared_app_name
      name = AppKind.application_class(app.root).to_s.deconstantize
      name.empty? ? nil : name
    end

    # Static tier: what an introspector answers is what it declared, so a
    # section is either real data or an honest refusal, never a guess.
    def run_introspector(introspector)
      return introspector.call unless RailsAiContext.static_tier?

      case introspector.class.static_tier
      when Introspectors::StaticTier::FILES_ONLY       then introspector.call
      when Introspectors::StaticTier::ALTERNATE_SOURCE then introspector.static_call
      else { unavailable: unavailable_reason }
      end
    end

    # An exception message names files by absolute path, and the context is committed.
    def portable_errors!(data)
      case data
      when Hash
        data[:error] = PortablePath.portable_text(data[:error], app.root) if data[:error].is_a?(String) && !data.frozen?
        data.each_value { |value| portable_errors!(value) }
      when Array
        data.each { |value| portable_errors!(value) }
      end
    end

    def unavailable_reason
      Introspectors::StaticTier.unavailable_reason
    end

    # Booted, the interpreter running this is the app's own. Statically it is
    # whatever the binary was installed under, which says nothing about the
    # app, so the app's declared Ruby answers instead, and an app declaring
    # none gets the refusal the Rails version below already gives.
    def ruby_version
      return RUBY_VERSION unless RailsAiContext.static_tier?

      GemLock.for(app.root).ruby_version || Confidence.unavailable("app declares none")
    end

    # Nil for CRuby, else the engine and its own version ("JRuby 9.4.8.0").
    def ruby_engine
      return GemLock.for(app.root).ruby_engine if RailsAiContext.static_tier?
      return nil if RUBY_ENGINE == "ruby"

      [ GemLock::ENGINE_NAMES.fetch(RUBY_ENGINE, RUBY_ENGINE), RUBY_ENGINE_VERSION ].join(" ")
    end

    def rails_version
      return Rails.version if defined?(Rails) && Rails.respond_to?(:version) && !RailsAiContext.static_tier?

      # The lockfile names what is installed, and this string is written
      # mid-sentence into files the user commits.
      lock = GemLock.for(app.root)
      lock.rails_version || Confidence.unavailable(lock.outside_gemfile ? lock.reason : "app not booted")
    end

    def environment_name
      RailsAiContext.environment_name
    end

    def resolve_introspector(name)
      klass = INTROSPECTOR_MAP[name] or raise ConfigurationError, "Unknown introspector: #{name}"
      klass.new(app)
    end
  end
end
