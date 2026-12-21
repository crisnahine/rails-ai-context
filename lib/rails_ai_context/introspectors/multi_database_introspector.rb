# frozen_string_literal: true

require "uri"

module RailsAiContext
  module Introspectors
    # Discovers multi-database configuration: multiple databases, replicas,
    # sharding, and database-specific model assignments.
    class MultiDatabaseIntrospector < Base
      extend StaticTier
      static_tier :files_only

      # @return [Hash] multi-database configuration
      def call
        dbs = discover_databases
        {
          databases: dbs,
          replicas: dbs.select { |d| d[:replica] }.map { |d| d.slice(:name, :adapter, :environments) },
          sharding: detect_sharding,
          model_connections: detect_model_connections,
          multi_db: dbs.size > 1
        }.merge(from_configuration)
      end

      # What the section says of each database by name, read from configuration alone.
      def listing
        { databases: discover_databases }.merge(from_configuration)
      end

      private

      def from_configuration
        { example_adapters: example_adapters, primary_name: primary_name }.compact
      end

      # The primary's database.yml name where it is not "primary": a generated file tells it from a database that is.
      def primary_name
        name = RailsAiContext::AppDatabases.for(root).primary&.name.to_s
        name unless name.empty? || name == "primary"
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "primary_name")
      end

      # Every app database; one the running environment does not configure names where it is configured.
      # A list that cannot be read raises, so the section is an error and a warning rather than no databases.
      def discover_databases
        RailsAiContext::AppDatabases.for(root).map { |db| database_entry(db) }
      end

      # Adapters in the example database files of an app that commits none, read by line since
      # an example need not parse; a commented-out adapter does not count.
      def example_adapters
        return nil if File.exist?(File.join(root, "config/database.yml"))

        names = PathResolver.glob(root, "config/database.yml.*").flat_map do |path|
          RailsAiContext::SafeFile.read(path).to_s.scan(/^\s*adapter:\s*["']?(\w+)["']?\s*(?:#.*)?$/).flatten
        end
        names.uniq.sort.presence
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "example_adapters")
      end

      def detect_sharding
        return nil unless File.exist?(File.join(root, "config/database.yml"))

        # A shard database or a model's connects_to shards says the app shards; the word in a comment
        # or a shard_count setting does not.
        result = { detected: true }
        shard_names = shard_database_names
        result[:shard_names] = shard_names if shard_names.any?

        # Extract shard config from model source via AST
        model_sources.each do |record|
          ast = SourceIntrospector.walk_source(record.source, {
            connects: -> { Listeners::GenericMacroListener.new(:connects_to) }
          })
          hit = ast[:connects].find { |h| h[:options][:shards].is_a?(Hash) }
          next unless hit

          shard_keys = hit[:options][:shards].keys.map(&:to_s)
          result[:shard_keys] = shard_keys if shard_keys.any?
          result[:shard_count] = shard_keys.size
          break
        end

        result if result.size > 1
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "detect_sharding")
      end

      # A shard_count setting names no database, and a replica reads a shard already listed.
      def shard_database_names
        RailsAiContext::AppDatabases.for(root).filter_map { |db| db.name.to_s if db.name.to_s.include?("shard") && !db.replica }.uniq
      end

      def detect_model_connections
        connections = []
        model_classes.each do |model_name, record|
          ast = SourceIntrospector.walk_source(record.source, {
            connects_to: -> { Listeners::ConditionalMacroListener.new(:connects_to) },
            connected_to: -> { Listeners::GenericMacroListener.new(:connected_to) }
          })

          if ast[:connects_to].any?
            hit = ast[:connects_to].first
            connects_to_text = hit[:options].map { |k, v| "#{k}: #{format_connects_value(v)}" }.join(", ")
            connections << { model: model_name, connects_to: connects_to_text, condition: hit[:condition] }.compact
          end

          if ast[:connected_to].any?
            connections << { model: model_name, uses_connected_to: true } unless connections.any? { |c| c[:model] == model_name }
          end
        rescue => e
          RailsAiContext.debug_fail(e, label: "detect_model_connections")
          next
        end

        connections.sort_by { |c| c[:model] }
      end

      def format_connects_value(value)
        case value
        when Hash
          "{ #{value.map { |k, v| "#{k}: #{format_connects_value(v)}" }.join(", ")} }"
        when Symbol
          ":#{value}"
        when Array
          "[#{value.map { |v| format_connects_value(v) }.join(", ")}]"
        else
          value.to_s
        end
      end

      def database_entry(db)
        info = { name: db.name, adapter: db.adapter }
        info[:adapter_default] = true if db.adapter_default
        database = db.config.database if db.config.respond_to?(:database)
        info[:database] = anonymize_db_name(database) if database
        info[:replica] = true if db.replica
        # Configured only in another environment, or only a committed dump names it.
        unless db.here
          db.environments.any? ? info[:environments] = db.environments : info[:dump_only] = true
        end
        info
      end

      # Any scheme: Rails' own postgresql://, mysql2:// and trilogy:// carry a password as well.
      DATABASE_URL = %r{\A[a-z][a-z0-9+.-]*://}i

      def anonymize_db_name(name)
        return name unless name

        if name.match?(DATABASE_URL)
          URI.parse(name).path.sub("/", "")
        else
          name
        end
      rescue => e
        RailsAiContext.debug_fail(e, "external", label: "anonymize_db_name")
      end
    end
  end
end
