# frozen_string_literal: true

module RailsAiContext
  # One answer to "which database is this app on", for every surface that asks.
  #
  # `SchemaIntrospector` writes `static_parse` when it read `db/schema.rb`
  # instead of the connection. That is an internal detail: printed raw it names
  # a database that does not exist. Four call sites each grew their own
  # substitute and gave three different answers for one app - the generated
  # CLAUDE.md said PostgreSQL, `rails_get_schema` said unknown, `rails ai:inspect`
  # said static_parse. This is the seam they share.
  module SchemaAdapter
    # Values that mean "no adapter was observed", not "the adapter is X".
    PLACEHOLDERS = %w[static_parse unknown].freeze

    # Also the marker that a label names several: the label is written back into the
    # payload, so a surface reading it back checks for this rather than a flag.
    CANDIDATE_JOIN = " or "

    # Gemfile display names, only as the last resort.
    GEM_ADAPTERS = {
      "pg" => "PostgreSQL",
      "mysql2" => "MySQL",
      "trilogy" => "MySQL",
      "sqlite3" => "SQLite"
    }.freeze

    # Column types only one database has, as schema.rb and migrations write
    # them. A table with jsonb columns is not on MySQL or SQLite. A MySQL dump
    # writes its sized text and blob columns as `t.text "bio", size: :long`, and
    # only MySQL has unsigned columns, so the readers' size: and unsigned: say MySQL too.
    POSTGRES_ONLY_TYPES = %w[jsonb hstore inet cidr citext tsvector ltree macaddr interval].freeze
    MYSQL_ONLY_TYPES = %w[tinytext mediumtext longtext tinyblob mediumblob longblob].freeze

    DISPLAY_ORDER = %w[PostgreSQL MySQL SQLite].freeze

    module_function

    # @param context [Hash] a full introspection context
    # @return [String] the adapter to show, never an internal placeholder
    def label(context)
      context = {} unless context.is_a?(Hash)
      schema = context[:schema]
      observed = schema.is_a?(Hash) ? schema[:adapter] : nil
      return display(observed) unless placeholder?(observed)

      # Best first: the app's own database config, which needs no connection.
      # Then what the schema proves, then the example database files (often SQLite for
      # convenience), and last the Gemfile, which is a guess.
      from_configurations(context) || from_dialect(schema) || from_column_types(schema) ||
        from_examples(context) || from_gems(context) || "unknown"
    end

    # A connection's adapter_name as the other surfaces name it (PostGIS is PostgreSQL, Trilogy is MySQL).
    def display(adapter_name)
      family = DatabaseFamily.of(adapter_name)
      return adapter_name unless family.known?

      # A label read back from the payload carries the mark, and the family reads past it.
      adapter_name.to_s.end_with?(DatabaseFamily::DEFAULT_SUFFIX) ? family.name + DatabaseFamily::DEFAULT_SUFFIX : family.name
    end

    def label_with_reason(context)
      shown = label(context)
      undecided?(shown) ? "#{shown}, #{undecided_reason(context, shown)}" : shown
    end

    # Names only files the app has: an app may commit no database.yml, just one example
    # per database it supports.
    def undecided_reason(context, shown)
      context = {} unless context.is_a?(Hash)
      return "its database.yml examples name each" if shown == from_examples(context)

      multi = context[:multi_database]
      configured = Tools::SectionFetch.usable?(multi) && Array(multi[:databases]).any?
      configured ? "database.yml does not say which" : "the app does not say which"
    end

    def undecided?(adapter)
      adapter.to_s.include?(CANDIDATE_JOIN)
    end

    def placeholder?(adapter)
      adapter.nil? || PLACEHOLDERS.include?(adapter.to_s)
    end

    def from_configurations(context)
      multi = context[:multi_database]
      return nil unless Tools::SectionFetch.usable?(multi)

      # The app databases list puts the primary first.
      database_label(Array(multi[:databases]).first)
    end

    # A secondary database's adapter: its database.yml entry, else the dialect
    # its structure.sql is in. nil when neither says; schema.rb does not.
    def secondary_label(context, name, schema)
      multi = context.is_a?(Hash) ? context[:multi_database] : nil
      databases = Tools::SectionFetch.usable?(multi) ? Array(multi[:databases]) : []
      database_label(databases.find { |db| db.is_a?(Hash) && db[:name].to_s == name.to_s }) || from_dialect(schema)
    end

    # These are ActiveRecord adapter names (`postgresql`), not gem names; the two
    # overlap only at sqlite3/mysql2/trilogy.
    #
    # @return [String, nil] nil when the record says nothing about the adapter
    def database_label(database)
      return nil unless database.is_a?(Hash)

      adapter = database[:adapter]
      return nil if placeholder?(adapter)

      name = display(adapter.to_s)
      database[:adapter_default] ? name + DatabaseFamily::DEFAULT_SUFFIX : name
    end

    def from_examples(context)
      multi = context[:multi_database]
      return nil unless Tools::SectionFetch.usable?(multi)

      candidates(Array(multi[:example_adapters]).map { |name| display(name.to_s) })
    end

    def from_column_types(schema)
      return nil unless schema.is_a?(Hash) && schema[:tables].is_a?(Hash)

      columns = schema[:tables].values.flat_map { |table| table.is_a?(Hash) ? Array(table[:columns]) : [] }
      postgres = columns.any? { |c| c[:array] || POSTGRES_ONLY_TYPES.include?(c[:type].to_s) }
      mysql = columns.any? { |c| MYSQL_ONLY_TYPES.include?(c[:type].to_s) || c[:unsigned] == true || c[:size] }
      return nil if postgres == mysql

      postgres ? "PostgreSQL" : "MySQL"
    end

    def candidates(shown)
      shown = shown.uniq.sort_by { |name| [ DISPLAY_ORDER.index(name) || DISPLAY_ORDER.size, name ] }
      shown.empty? ? nil : shown.join(CANDIDATE_JOIN)
    end

    def from_dialect(schema)
      return nil unless schema.is_a?(Hash)

      family = DatabaseFamily.of(schema[:dialect].to_s)
      family.name if family.known?
    end

    # Never a guess: naming one of `pg` and `mysql2` can put a database the app does not
    # use into every generated file. Two gems for the same database still answer.
    def from_gems(context)
      gems = context[:gems]
      return nil unless Tools::SectionFetch.usable?(gems)

      names = Array(gems[:notable_gems]).map { |g| g[:name].to_s }
      bundled = GEM_ADAPTERS.keys.select { |gem_name| names.include?(gem_name) }
      return nil if bundled.empty?

      candidates(bundled.map { |gem_name| GEM_ADAPTERS[gem_name] })
    end
  end
end
