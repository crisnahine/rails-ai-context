# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Introspectors::SchemaIntrospector do
  let(:app) { double("app", root: Pathname.new(fixture_path)) }
  let(:fixture_path) { File.expand_path("../../fixtures", __FILE__) }
  let(:introspector) { described_class.new(app) }

  describe "#call" do
    # A blog that is connected but not yet migrated: the answer comes from the
    # files, and the database is there.
    context "when connected to a database with no tables yet" do
      it "says the database is connected, not that there is no connection" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db", "migrate"))
          File.write(File.join(dir, "db", "migrate", "20260901000000_create_posts.rb"), <<~RUBY)
            class CreatePosts < ActiveRecord::Migration[8.1]
              def change
                create_table :posts do |t|
                  t.string :title
                end
              end
            end
          RUBY
          blog = described_class.new(RailsAiContext::StaticApp.new(dir))
          allow(blog).to receive(:active_record_connected?).and_return(true)
          allow(blog).to receive(:table_names).and_return([])

          note = blog.call[:note].to_s

          expect(note).to include("connected, no tables yet")
          expect(note).not_to include("no DB connection")
        end
      end

      # A structure.sql app with no dump on disk was told the missing file is schema.rb.
      it "names the dump the app's schema_format writes when none is on disk" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config", "application.rb"), "class Application < Rails::Application\n  config.active_record.schema_format = :sql\nend\n")
          FileUtils.mkdir_p(File.join(dir, "db", "migrate"))
          File.write(File.join(dir, "db", "migrate", "20260901000000_create_posts.rb"), <<~RUBY)
            class CreatePosts < ActiveRecord::Migration[8.1]
              def change
                create_table :posts do |t|
                  t.string :title
                end
              end
            end
          RUBY
          blog = described_class.new(RailsAiContext::StaticApp.new(dir))
          allow(blog).to receive(:active_record_connected?).and_return(false)

          expect(blog.call[:note]).to end_with("(no DB connection, no db/structure.sql)")
        end
      end

      # The dump's version marked every file applied, so a database created and
      # never migrated read "Pending migrations: none" beside runtime_info's 3.
      it "takes the connection's pending list over the dump's version" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db", "migrate"))
          File.write(File.join(dir, "db", "migrate", "20260901000000_create_posts.rb"), "class CreatePosts < ActiveRecord::Migration[8.1]\nend\n")
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_09_01_000000) do
              create_table "posts" do |t|
                t.string "title"
              end
            end
          RUBY
          blog = described_class.new(RailsAiContext::StaticApp.new(dir))
          allow(blog).to receive(:active_record_connected?).and_return(true)
          allow(blog).to receive(:table_names).and_return([])
          live = [ { version: "20260901000000", name: "CreatePosts" } ]
          allow(RailsAiContext::PendingMigrations).to receive(:live).and_return(live)

          result = blog.call
          expect(result).to include(pending_migrations: live, connected_tables: 0)
        end
      end
    end

    # With no database to ask, the dump's version says nothing about what ran.
    context "when the app booted and the database does not answer" do
      it "says pending is not known, not none" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_09_01_000000) do
              create_table "posts" do |t|
                t.string "title"
              end
            end
          RUBY
          blog = described_class.new(RailsAiContext::StaticApp.new(dir))
          blog.instance_variable_set(:@connection_error, ActiveRecord::NoDatabaseError.new("database \"blog_dev\" does not exist"))
          allow(blog).to receive(:active_record_connected?).and_return(false)

          result = blog.call
          expect(result).not_to have_key(:pending_migrations)
          expect(result[:pending_unknown]).to eq("the database does not exist yet (`bin/rails db:create`, then `bin/rails db:migrate`)")
          # The static tier keeps the dump's answer, which is all it ever has.
          expect(blog.static_call[:pending_migrations]).to eq([])
        end
      end

      # Connecting to a SQLite file that is not there creates it.
      it "says a SQLite database whose file is not there does not exist yet, and leaves it uncreated" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_09_01_000000) do
              create_table "posts" do |t|
                t.string "title"
              end
            end
          RUBY
          path = File.join(dir, "storage", "development.sqlite3")
          config = ActiveRecord::DatabaseConfigurations::HashConfig.new("test", "primary", { adapter: "sqlite3", database: path })
          allow(ActiveRecord::Base).to receive(:connected?).and_return(false)
          allow(ActiveRecord::Base).to receive(:connection_db_config).and_return(config)
          expect(ActiveRecord::Base).not_to receive(:connection)

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

          expect(result[:pending_unknown]).to eq("the database does not exist yet (`bin/rails db:create`, then `bin/rails db:migrate`)")
          expect(File.exist?(path)).to be(false)
        end
      end
    end

    # SchemaDumper#ignored? skips the two bookkeeping names, bare or with the
    # table_name_prefix and suffix, and dumps every other table.
    it "lists a table whose name only starts with schema_migrations and hides the prefixed bookkeeping table" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:schema_migrations_archive, force: true) { |t| t.string :version }
      connection.create_table(:app_schema_migrations_v1, id: false, force: true) { |t| t.string :version }
      allow(ActiveRecord::Base).to receive(:table_name_prefix).and_return("app_")
      allow(ActiveRecord::Base).to receive(:table_name_suffix).and_return("_v1")

      tables = described_class.new(app).call[:tables]
      expect(tables).to have_key("schema_migrations_archive")
      expect(tables.keys).not_to include("app_schema_migrations_v1", "schema_migrations")
      rows = RailsAiContext::DatabaseFamily.of(connection).row_estimates(connection).map { |row| row[:table] }
      expect(rows).to include("schema_migrations_archive")
      expect(rows).not_to include("app_schema_migrations_v1")
    ensure
      connection&.drop_table(:schema_migrations_archive, if_exists: true)
      connection&.drop_table(:app_schema_migrations_v1, if_exists: true)
    end

    # SQLite keeps text(70000) and blob(100) as declared, and its schema.rb writes the limit; only MySQL's dumper leaves a text's out.
    it "keeps a SQLite text or blob column's limit, as schema.rb does" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:sized_blobs, force: true) do |t|
        t.text :body, limit: 70_000
        t.binary :raw, limit: 100
      end
      columns = introspector.send(:extract_columns, "sized_blobs").to_h { |c| [ c[:name], c[:limit] ] }
      expect(columns.values_at("body", "raw")).to eq([ 70_000, 100 ])
    ensure
      connection&.drop_table(:sized_blobs, if_exists: true)
    end

    # MySQL keeps a boolean default as 1; schema.rb and the static tier write true.
    it "spells a boolean column's default true or false, as schema.rb does" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:boolean_defaults, force: true) { |t| t.boolean :flag, default: true }
      column = connection.columns(:boolean_defaults).find { |c| c.name == "flag" }
      expect(introspector.send(:extract_columns, "boolean_defaults").find { |c| c[:name] == "flag" }[:default]).to eq("true")
      stored_as_zero = column.dup.tap { |c| c.instance_variable_set(:@default, "0") }
      allow(connection).to receive(:columns).with("boolean_defaults").and_return([ stored_as_zero ])
      expect(introspector.send(:extract_columns, "boolean_defaults").first[:default]).to eq("false")
    ensure
      connection&.drop_table(:boolean_defaults, if_exists: true)
    end

    # A migration dropped the default and schema.rb was not dumped again: the connection's nil stands.
    it "reports no default where the connection has none, though a stale schema.rb has one" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"),
                   %(ActiveRecord::Schema[8.0].define(version: 1) do\n  create_table "stale_roles" do |t|\n    t.string "role", default: "member"\n  end\nend\n))
        ActiveRecord::Base.connection.create_table(:stale_roles, force: true) { |t| t.string :role }
        role = described_class.new(double("app", root: Pathname.new(dir))).send(:extract_columns, "stale_roles").find { |c| c[:name] == "role" }
        expect(role).not_to have_key(:default)
      end
    ensure
      ActiveRecord::Base.connection.drop_table(:stale_roles, if_exists: true)
    end

    context "when ActiveRecord is not connected and no schema file" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)
      end

      it "reports the source as unavailable, not failed" do
        result = introspector.call
        expect(result[:unavailable]).to include("No db/schema.rb or migrations found")
        expect(result[:error]).to be_nil
      end
    end

    context "with an empty schema.rb and no migrations (fresh Rails app)" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 0) do
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "does not report 'file not found' when schema.rb exists but is empty" do
        result = introspector.call
        expect(result[:error]).to be_nil
      end

      it "returns an empty-schema state with total_tables=0 and a helpful note" do
        result = introspector.call
        expect(result[:total_tables]).to eq(0)
        expect(result[:tables]).to eq({})
        expect(result[:note]).to include("no migrations have been run yet")
        expect(result[:note]).to include("bin/rails db:migrate")
      end

      it "returns the empty-schema state for a genuinely 0-byte schema.rb" do
        File.write(File.join(fixture_path, "db", "schema.rb"), "")
        result = introspector.call
        expect(result[:error]).to be_nil
        expect(result[:total_tables]).to eq(0)
        expect(result[:note]).to include("no migrations have been run yet")
      end
    end

    context "with a valid schema.rb fixture" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        # Create fixture schema.rb
        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "users" do |t|
              t.string "email"
              t.string "name"
              t.integer "role"
              t.timestamptz "last_seen_at"
              t.tsvector "search_vector"
              t.timestamps
            end

            create_table "posts" do |t|
              t.string "title"
              t.text "body"
              t.references "user"
              t.timestamps
            end
          end
        RUBY
      end

      after do
        FileUtils.rm_rf(File.join(fixture_path, "db"))
      end

      it "falls back to static schema.rb parsing" do
        result = introspector.call
        expect(result[:adapter]).to eq("static_parse")
        expect(result[:note]).to include("no DB connection")
      end

      it "parses tables from schema.rb" do
        result = introspector.call
        expect(result[:tables]).to have_key("users")
        expect(result[:tables]).to have_key("posts")
        expect(result[:total_tables]).to eq(2)
      end

      it "extracts column names and types" do
        result = introspector.call
        user_cols = result[:tables]["users"][:columns]
        expect(user_cols).to include(a_hash_including(name: "email", type: "string"))
        expect(user_cols).to include(a_hash_including(name: "role", type: "integer"))
        expect(user_cols).to include(a_hash_including(name: "last_seen_at", type: "timestamptz"))
        expect(user_cols).to include(a_hash_including(name: "search_vector", type: "tsvector"))
      end
    end

    def parse_structure_fixture(sql)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        path = File.join(dir, "db", "structure.sql")
        File.write(path, sql)
        fixture_introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
        return fixture_introspector.send(:parse_dump, :sql, path)
      end
    end

    context "with a valid structure.sql fixture" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "structure.sql"), <<~SQL)
          CREATE TABLE public.users (
              id bigint NOT NULL,
              email character varying NOT NULL,
              name character varying,
              role integer DEFAULT 0,
              created_at timestamp(6) without time zone NOT NULL,
              updated_at timestamp(6) without time zone NOT NULL
          );

          CREATE TABLE public.posts (
              id bigint NOT NULL,
              title character varying,
              body text,
              user_id bigint,
              created_at timestamp(6) without time zone NOT NULL,
              updated_at timestamp(6) without time zone NOT NULL
          );

          CREATE TABLE public.schema_migrations (
              version character varying NOT NULL
          );

          CREATE UNIQUE INDEX index_users_on_email ON public.users USING btree (email);
          CREATE INDEX index_posts_on_user_id ON public.posts USING btree (user_id);

          ALTER TABLE ONLY public.posts
              ADD CONSTRAINT fk_rails_user FOREIGN KEY (user_id) REFERENCES public.users(id);
        SQL
      end

      after do
        FileUtils.rm_rf(File.join(fixture_path, "db"))
      end

      it "falls back to static structure.sql parsing" do
        result = introspector.call
        expect(result[:adapter]).to eq("static_parse")
        expect(result[:note]).to include("structure.sql")
      end

      it "parses tables from structure.sql" do
        result = introspector.call
        expect(result[:tables]).to have_key("users")
        expect(result[:tables]).to have_key("posts")
        expect(result[:total_tables]).to eq(2)
      end

      it "excludes schema_migrations table" do
        result = introspector.call
        expect(result[:tables]).not_to have_key("schema_migrations")
      end

      it "claims no db/schema.rb declaration for a structure.sql app" do
        result = introspector.call

        expect(result).to have_key(:declared_tables)
        expect(result[:declared_tables]).to be_nil
      end

      it "extracts columns with normalized types" do
        result = introspector.call
        user_cols = result[:tables]["users"][:columns]
        expect(user_cols).to include(a_hash_including(name: "email", type: "string"))
        expect(user_cols).to include(a_hash_including(name: "role", type: "integer"))
        expect(user_cols).to include(a_hash_including(name: "created_at", type: "datetime"))
      end

      it "extracts indexes" do
        result = introspector.call
        user_indexes = result[:tables]["users"][:indexes]
        expect(user_indexes).to include(a_hash_including(name: "index_users_on_email"))
      end

      it "extracts foreign keys" do
        result = introspector.call
        post_fks = result[:tables]["posts"][:foreign_keys]
        expect(post_fks).to include(a_hash_including(
          from_table: "posts",
          to_table: "users",
          column: "user_id"
        ))
      end

      it "reports the postgresql dialect" do
        result = introspector.call
        expect(result[:dialect]).to eq("postgresql")
      end
    end

    context "with a schema.rb or migrations in a temp app" do
      it "keeps a foreign key over two columns as its columns on the static tier" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "event_refs" do |t|
                t.bigint "event_id"
                t.date "event_day"
              end

              add_foreign_key "event_refs", "events", column: ["event_id", "event_day"], primary_key: ["id", "day"]
            end
          RUBY

          keys = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]["event_refs"][:foreign_keys]

          expect(keys).to eq([ { from_table: "event_refs", to_table: "events", column: %w[event_id event_day], primary_key: %w[id day] } ])
        end
      end

      # Loading this schema.rb, ActiveRecord gives heroes created_at and updated_at
      # (datetime, NOT NULL) and names the powers index index_powers_on_hero_id.
      it "reads a hand-written schema.rb's t.timestamps and unnamed index as Rails loads them" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[7.1].define(version: 1) do
              create_table "heroes" do |t|
                t.string "name"
                t.timestamps
              end
              create_table "powers" do |t|
                t.bigint "hero_id"
                t.string "name"
                t.index ["hero_id"]
                t.index "lower(name)"
                t.timestamps null: true, index: true
              end
            end
          RUBY

          tables = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]

          expect(tables["heroes"][:columns].drop(1)).to eq([
            { name: "name", type: "string" },
            { name: "created_at", type: "datetime", null: false },
            { name: "updated_at", type: "datetime", null: false }
          ])
          expect(tables["powers"][:columns].map { |c| c[:name] }).to eq(%w[id hero_id name created_at updated_at])
          expect(tables["powers"][:columns].last).not_to have_key(:null)
          expect(tables["powers"][:indexes].map { |i| i[:name] })
            .to eq(%w[index_powers_on_hero_id index_powers_on_lower_name index_powers_on_created_at index_powers_on_updated_at])
        end
      end

      # The booted tier and the structure.sql reader give an expression index
      # its name, columns and uniqueness, and no more.
      it "gives an expression index from schema.rb the shape the other sources give" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "users", force: :cascade do |t|
                t.string "email"
                t.index "lower((email)::text)", name: "index_users_on_lower_email", unique: true
              end
            end
          RUBY

          indexes = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]["users"][:indexes]

          expect(indexes).to eq([ { name: "index_users_on_lower_email", columns: [ "lower((email)::text)" ], unique: true } ])
        end
      end

      # ActiveRecord::Schema[4.2] runs Compatibility::V4_2, whose timestamps allow NULL and have no precision; 5.0 makes them NOT NULL.
      it "reads t.timestamps in a Schema[4.2] file as nullable, as its compatibility layer loads them" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[4.2].define(version: 1) do
              create_table "heroes" do |t|
                t.timestamps
              end
            end
          RUBY

          columns = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]["heroes"][:columns]

          expect(columns.drop(1)).to eq([ { name: "created_at", type: "datetime", precision: nil }, { name: "updated_at", type: "datetime", precision: nil } ])
        end
      end

      # `declared_tables` names what db/schema.rb declares on both tiers, and
      # a structure.sql app has no such list: the booted tier answers nil.
      it "names what db/schema.rb declares on the static tier" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"),
                     %(ActiveRecord::Schema[8.0].define(version: 1) do\n  create_table "users" do |t|\n    t.string "email"\n  end\nend\n))

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).send(:static_schema_parse)

          expect(result[:declared_tables]).to eq([ "users" ])
          expect(result[:declared_in]).to eq("db/schema.rb")
        end
      end

      # The table list leaves out Rails' bookkeeping tables, so the declared list must too, or the
      # summary reports schema_migrations as declared and missing from the database.
      it "leaves the bookkeeping tables out of what db/schema.rb declares" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "schema_migrations", id: false do |t|
                t.string "version", null: false
              end
              create_table "users" do |t|
                t.string "email"
              end
            end
          RUBY

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).send(:static_schema_parse)

          expect(result[:tables].keys).to eq([ "users" ])
          expect(result[:declared_tables]).to eq([ "users" ])
        end
      end

      it "names no dump for an app whose tables come from the migrations" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db", "migrate"))
          File.write(File.join(dir, "db", "migrate", "20240101000000_create_users.rb"),
                     "class CreateUsers < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n  end\nend\n")

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).send(:static_schema_parse)

          expect(result[:tables]).to have_key("users")
          expect(result[:declared_tables]).to be_nil
          expect(result[:declared_in]).to be_nil
        end
      end
    end

    context "when reading columns and constraints from the connection" do
      it "names a bigint column the way db/schema.rb does" do
        connection = ActiveRecord::Base.connection
        connection.create_table(:pa_q_blobs, force: true) do |t|
          t.bigint :filesize
          t.integer :views
        end

        columns = introspector.send(:extract_columns, "pa_q_blobs")

        expect(columns).to include(a_hash_including(name: "filesize", type: "bigint"))
        expect(columns.find { |c| c[:name] == "filesize" }).not_to have_key(:limit)
        expect(columns).to include(a_hash_including(name: "views", type: "integer"))
      ensure
        ActiveRecord::Base.connection.drop_table(:pa_q_blobs, if_exists: true)
      end

      # PostgreSQL reports an array column's default as its literal (`{}`);
      # the static tier reads it as Rails dumps it, and both keep the flag.
      it "reads a PostgreSQL array column as the static tier does" do
        metadata = double(sql_type: "character varying[]")
        column = double(name: "tags", type: :string, null: true, default: '{a,"b c"}', limit: nil, precision: nil,
                        scale: nil, comment: nil, collation: nil, sql_type: "character varying[]", array?: true, sql_type_metadata: metadata)
        allow(introspector).to receive(:connection).and_return(double("postgresql", columns: [ column ], native_database_types: {}, adapter_name: "PostgreSQL"))

        expect(introspector.send(:extract_columns, "pa_v_things"))
          .to eq([ { name: "tags", type: "string", null: true, default: '["a", "b c"]', array: true } ])
      end

      # Live PostgreSQL 16 columns and Rails 8.1.4's dump of them: numeric(5,0) reads precision 5 and no scale, which the
      # dumper casts as DecimalWithoutScale; an array's elements go through the element type.
      it "reads decimal and array defaults as the dumper casts them" do
        columns = [ [ "sd", :decimal, 5, nil, "2.5", false ], [ "se", :decimal, 6, 2, "2.0", false ], [ "a1", :integer, nil, nil, "{1,NULL}", true ],
                    [ "a2", :float, nil, nil, "{1,2.5}", true ], [ "a3", :decimal, 5, nil, "{2.5}", true ] ].map do |name, type, precision, scale, default, array|
          double(name: name, type: type, null: true, default: default, default_function: nil, limit: nil, precision: precision, scale: scale,
                 comment: nil, collation: nil, sql_type: type.to_s, array?: array)
        end
        allow(introspector).to receive(:connection).and_return(double("postgresql", columns: columns, native_database_types: {}, primary_key: "id"))

        defaults = introspector.send(:extract_columns, "la").to_h { |c| [ c[:name], c[:default] ] }

        expect(defaults).to eq("sd" => "2", "se" => "2.0", "a1" => "[1, nil]", "a2" => "[1.0, 2.5]", "a3" => '["2"]')
      end

      # PostgreSQL 17 and Rails 8.0: schema.rb writes an interval(3) with precision: 3, and cannot dump a type Rails does not know.
      it "keeps an interval's precision, and reads a type the connection does not know as an empty name" do
        columns = [ [ "d", :interval, "interval(3)", 3 ], [ "g", nil, "compo", nil ] ].map do |name, type, sql_type, precision|
          double(name: name, type: type, null: true, default: nil, default_function: nil, limit: nil, precision: precision, scale: nil,
                 comment: nil, collation: nil, sql_type: sql_type, array?: false)
        end
        allow(introspector).to receive(:connection).and_return(double("postgresql", columns: columns, native_database_types: {}, primary_key: "id"))

        expect(introspector.send(:extract_columns, "t")).to eq([ { name: "d", type: "interval", null: true, precision: 3 }, { name: "g", type: "", null: true } ])
      end

      # PostgreSQL's dumper writes a function default, and leaves out only a serial column's own sequence.
      it "shows a function default as schema.rb does, a sequence default unless the column is serial" do
        columns = [ [ "id", "nextval('things_id_seq'::regclass)", true ], [ "code", "nextval('codes_seq'::regclass)", false ],
                    [ "token", "gen_random_uuid()", false ] ].map do |name, function, serial|
          double(name: name, type: :integer, null: false, default: nil, default_function: function, limit: nil, precision: nil,
                 scale: nil, comment: nil, collation: nil, sql_type: "integer", array?: false, serial?: serial)
        end
        allow(introspector).to receive(:connection).and_return(double("postgresql", columns: columns, native_database_types: {}, primary_key: "id"))

        defaults = introspector.send(:extract_columns, "things").to_h { |c| [ c[:name], c[:default] ] }

        expect(defaults).to eq("id" => nil, "code" => %q(-> { "nextval('codes_seq'::regclass)" }), "token" => %q(-> { "gen_random_uuid()" }))
      end

      # PostgreSQL's dumper names a serial column serial, a bigint one bigserial, and a bigserial key the default key.
      it "names a PostgreSQL serial column as schema.rb does" do
        columns = [ [ "id", :integer, 8, true ], [ "n", :integer, 4, true ], [ "s", :integer, 2, true ], [ "b", :integer, 8, true ],
                    [ "plain", :integer, 8, false ] ].map do |name, type, limit, serial|
          double(name: name, type: type, null: false, default: nil, default_function: (serial ? "nextval('things_#{name}_seq'::regclass)" : nil),
                 limit: limit, precision: nil, scale: nil, comment: nil, collation: nil, sql_type: limit == 8 ? "bigint" : "integer",
                 array?: false, serial?: serial, bigint?: limit == 8)
        end
        connection = double("postgresql", columns: columns, native_database_types: { integer: { limit: 4 } }, primary_key: "id")
        allow(introspector).to receive(:connection).and_return(connection)

        types = introspector.send(:extract_columns, "things").to_h { |c| [ c[:name], c.values_at(:type, :limit).compact ] }

        expect(types).to eq("id" => [ "bigint" ], "n" => [ "serial" ], "s" => [ "serial", 2 ], "b" => [ "bigserial" ], "plain" => [ "bigint" ])
      end

      it "names a bigserial in a composite key bigserial, as schema.rb does" do
        columns = %w[shop_id id].map do |name|
          double(name: name, type: :integer, null: false, default: nil, default_function: (name == "id" ? "nextval('orders_id_seq'::regclass)" : nil),
                 limit: 8, precision: nil, scale: nil, comment: nil, collation: nil, sql_type: "bigint", array?: false, serial?: name == "id", bigint?: true)
        end
        connection = double("postgresql", columns: columns, native_database_types: {}, primary_key: %w[shop_id id])
        allow(introspector).to receive(:connection).and_return(connection)

        expect(introspector.send(:extract_columns, "orders").map { |c| c[:type] }).to eq(%w[bigint bigserial])
      end

      it "reads a MySQL text column's size as schema.rb writes it" do
        column = double(name: "body", type: :text, null: true, default: nil, default_function: nil, limit: 16_777_215, precision: nil,
                        scale: nil, comment: nil, collation: nil, sql_type: "mediumtext", array?: false)
        allow(introspector).to receive(:connection).and_return(double("mysql2", columns: [ column ], native_database_types: {}, adapter_name: "Mysql2"))

        expect(introspector.send(:extract_columns, "pa_v_posts")).to eq([ { name: "body", type: "text", null: true, size: "medium" } ])
      end

      # MySQL 9.6's tinyblob reads limit 255, and Rails 8.0's dump writes it `t.binary "raw", size: :tiny`.
      it "leaves out a MySQL blob's limit, which its size says" do
        column = double(name: "raw", type: :binary, null: true, default: nil, default_function: nil, limit: 255, precision: nil,
                        scale: nil, comment: nil, collation: nil, sql_type: "tinyblob", array?: false)
        allow(introspector).to receive(:connection).and_return(double("mysql2", columns: [ column ], native_database_types: {}, adapter_name: "Mysql2"))

        expect(introspector.send(:extract_columns, "pa_v_posts")).to eq([ { name: "raw", type: "binary", null: true, size: "tiny" } ])
      end

      # Rails 8.0's PostgreSQL dumper writes nulls_not_distinct: true on a unique constraint (schema_dumper.rb:71).
      it "keeps a PostgreSQL unique constraint's nulls_not_distinct as Rails 8.0 dumps it" do
        constraints = [ double(name: "u_a", column: [ "a" ], deferrable: false, nulls_not_distinct: true),
                        double(name: "u_b", column: [ "b" ], deferrable: false, nulls_not_distinct: false),
                        double("Rails 7.1 constraint", name: "u_c", column: [ "c" ], deferrable: false) ]
        connection = double("postgresql", unique_constraints: constraints, supports_unique_constraints?: true)
        allow(introspector).to receive(:connection).and_return(connection)

        expect(introspector.send(:unique_constraints, "things"))
          .to eq([ { name: "u_a", columns: [ "a" ], nulls_not_distinct: true }, { name: "u_b", columns: [ "b" ] }, { name: "u_c", columns: [ "c" ] } ])
      end

      # Collations are matched by exact table name; user_roles and userxroles are different tables.
      it "takes a MySQL table's own collation, read once for every table" do
        column = double(name: "name", type: :string, null: true, default: nil, default_function: nil, limit: nil, precision: nil,
                        scale: nil, comment: nil, collation: "utf8mb4_bin", sql_type: "varchar(255)", array?: false)
        connection = double("mysql2", columns: [ column ], native_database_types: {}, adapter_name: "Mysql2")
        allow(connection).to receive(:select_rows).once
          .and_return([ [ "userxroles", "utf8mb4_bin" ], [ "user_roles", "utf8mb4_0900_ai_ci" ] ])
        allow(introspector).to receive(:connection).and_return(connection)

        expect(introspector.send(:extract_columns, "user_roles").first).to include(collation: "utf8mb4_bin")
        expect(introspector.send(:extract_columns, "userxroles").first).not_to have_key(:collation)
      end

      # schema_precision: only a datetime's 6 goes unsaid, and only MySQL leaves out a time or timestamp's 0.
      it "keeps a time column's precision as schema.rb writes it on each adapter" do
        columns = ->(sql) { [ [ :datetime, 0, sql[0] ], [ :time, 0, sql[1] ], [ :timestamptz, 6, sql[2] ], [ :datetime, 6, sql[0] ] ] }
        doubled = ->(rows) do
          rows.each_with_index.map do |(type, precision, sql_type), i|
            double(name: "c#{i}", type: type, null: true, default: nil, default_function: nil, limit: nil, precision: precision,
                   scale: nil, comment: nil, collation: nil, sql_type: sql_type, array?: false)
          end
        end
        pg = columns.([ "timestamp(0) without time zone", "time(0) without time zone", "timestamp(6) with time zone" ])
        allow(introspector).to receive(:connection).and_return(double("postgresql", columns: doubled.(pg), native_database_types: {}, adapter_name: "PostgreSQL"))
        expect(introspector.send(:extract_columns, "stamps").map { |c| c[:precision] }).to eq([ 0, 0, 6, nil ])

        my = [ [ :datetime, 0, "timestamp" ], [ :time, 0, "time" ], [ :datetime, 3, "timestamp(3)" ] ]
        allow(introspector).to receive(:connection).and_return(double("mysql2", columns: doubled.(my), native_database_types: {}, adapter_name: "Mysql2"))
        expect(introspector.send(:extract_columns, "stamps").map { |c| c[:precision] }).to eq([ nil, nil, 3 ])
      end

      it "names a MySQL enum, set or timestamp column by the type schema.rb writes" do
        columns = { "kind" => [ :string, "enum('a','b')" ], "flags" => [ :string, "set('x','y')" ], "seen_at" => [ :datetime, "timestamp" ] }.map do |name, (type, sql_type)|
          double(name: name, type: type, null: true, default: nil, default_function: nil, limit: nil, precision: nil,
                 scale: nil, comment: nil, collation: nil, sql_type: sql_type, array?: false)
        end
        allow(introspector).to receive(:connection).and_return(double("mysql2", columns: columns, native_database_types: {}, adapter_name: "Mysql2"))

        expect(introspector.send(:extract_columns, "pa_v_shapes").map { |c| c[:type] }).to eq([ "enum('a','b')", "set('x','y')", "timestamp" ])
      end

      # ActiveRecord gives an expression index's columns as one String; the
      # static readers split it into keys, and every consumer maps the list.
      it "reads an expression index's columns as the static readers do" do
        index = double(name: "idx_lower_email", columns: "lower((email)::text), id", unique: true, where: nil,
                       using: :btree, type: nil, orders: {}, opclasses: {}, lengths: {})
        allow(ActiveRecord::Base.connection).to receive(:indexes).with("pa_v_people").and_return([ index ])

        expect(introspector.send(:extract_indexes, "pa_v_people"))
          .to eq([ { name: "idx_lower_email", columns: [ "lower((email)::text)", "id" ], unique: true } ])
      end

      # PostgreSQL lists the index behind a unique or exclusion constraint among a table's indexes; the dumper writes the constraint alone
      # (indexes_in_create, 7.1 to 8.1).
      it "leaves out the index a unique or exclusion constraint owns" do
        index = ->(name) { double(name: name, columns: [ "n" ], unique: false, where: nil, using: :btree, type: nil, orders: {}, opclasses: {}, lengths: {}) }
        pg = double("postgresql", indexes: %w[uniq_n excl_n index_things_on_n].map { |name| index.(name) },
                                  unique_constraints: [ double(name: "uniq_n") ], supports_unique_constraints?: true,
                                  exclusion_constraints: [ double(name: "excl_n") ], supports_exclusion_constraints?: true)
        allow(introspector).to receive(:connection).and_return(pg)

        expect(introspector.send(:extract_indexes, "things").map { |idx| idx[:name] }).to eq(%w[index_things_on_n])

        # Rails 7.0 has neither method.
        old = double("postgresql", indexes: [ index.("uniq_n") ])
        allow(introspector).to receive(:connection).and_return(old)

        expect(introspector.send(:extract_indexes, "things").map { |idx| idx[:name] }).to eq(%w[uniq_n])
      end

      # CONTRIBUTING: an introspector lets a failure raise, so the loop in Introspector#call records it rather than the section going missing.
      it "lets a failing exclusion constraint read raise" do
        pg = double("postgresql", supports_exclusion_constraints?: true)
        allow(pg).to receive(:exclusion_constraints).and_raise(ActiveRecord::StatementInvalid, "permission denied")
        allow(introspector).to receive(:connection).and_return(pg)

        expect { introspector.send(:table_exclusion_constraints, "things") }.to raise_error(ActiveRecord::StatementInvalid, /permission denied/)
      end
    end

    context "with a MySQL (mysqldump) structure.sql" do
      let(:mysql_sql) do
        <<~SQL
          CREATE TABLE `products` (
            `id` bigint NOT NULL AUTO_INCREMENT,
            `name` varchar(255) COLLATE utf8mb4_unicode_ci DEFAULT NULL,
            `price_cents` int NOT NULL DEFAULT '0',
            `active` tinyint(1) DEFAULT '1',
            `store_id` bigint DEFAULT NULL,
            `metadata` json DEFAULT NULL,
            `created_at` datetime(6) NOT NULL,
            PRIMARY KEY (`id`),
            UNIQUE KEY `index_products_on_name` (`name`),
            KEY `index_products_on_store_id` (`store_id`),
            CONSTRAINT `fk_rails_123abc` FOREIGN KEY (`store_id`) REFERENCES `stores` (`id`)
          ) ENGINE=InnoDB AUTO_INCREMENT=42 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

          CREATE TABLE `stores` (
            `id` bigint NOT NULL AUTO_INCREMENT,
            `name` varchar(255) DEFAULT NULL,
            PRIMARY KEY (`id`)
          ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

          INSERT INTO `schema_migrations` (version) VALUES ('20240101000000');
        SQL
      end

      it "extracts tables, columns, indexes, and foreign keys" do
        result = parse_structure_fixture(mysql_sql)

        expect(result[:dialect]).to eq("mysql")
        expect(result[:total_tables]).to eq(2)

        products = result[:tables]["products"]
        expect(products[:columns].map { |c| c[:name] })
          .to contain_exactly("id", "name", "price_cents", "active", "store_id", "metadata", "created_at")
        types = products[:columns].to_h { |c| [ c[:name], c[:type] ] }
        expect(types["name"]).to eq("string")
        expect(types["active"]).to eq("boolean")
        expect(types["price_cents"]).to eq("integer")
        expect(types["created_at"]).to eq("datetime")

        expect(products[:indexes]).to include(
          { name: "index_products_on_name", columns: [ "name" ], unique: true },
          { name: "index_products_on_store_id", columns: [ "store_id" ], unique: false }
        )
        expect(products[:foreign_keys]).to eq(
          [ { from_table: "products", to_table: "stores", column: "store_id", primary_key: "id", name: "fk_rails_123abc" } ]
        )
      end
    end

    context "with unquoted key/index column names (PostgreSQL non-reserved words)" do
      let(:pg_key_sql) do
        <<~SQL
          CREATE TABLE public.settings (
              id bigint NOT NULL,
              key character varying NOT NULL,
              index integer DEFAULT 0,
              value text
          );
        SQL
      end

      it "parses key and index as columns, not index definitions" do
        result = parse_structure_fixture(pg_key_sql)
        settings = result[:tables]["settings"]
        expect(settings[:columns].map { |c| c[:name] }).to contain_exactly("id", "key", "index", "value")
        expect(settings[:indexes]).to be_empty
      end
    end

    context "with a SQLite structure.sql" do
      let(:sqlite_sql) do
        <<~SQL
          CREATE TABLE IF NOT EXISTS "schema_migrations" ("version" varchar NOT NULL PRIMARY KEY);
          CREATE TABLE IF NOT EXISTS "widgets" (
            "id" integer PRIMARY KEY AUTOINCREMENT NOT NULL,
            "name" varchar DEFAULT NULL,
            "weight" decimal(8,2),
            "created_at" datetime(6) NOT NULL
          );
          CREATE UNIQUE INDEX "index_widgets_on_name" ON "widgets" ("name");
          INSERT INTO "schema_migrations" (version) VALUES ('20240101000000');
        SQL
      end

      it "extracts quoted tables, columns, and indexes" do
        result = parse_structure_fixture(sqlite_sql)

        expect(result[:dialect]).to eq("sqlite")
        expect(result[:tables].keys).to eq([ "widgets" ])
        widgets = result[:tables]["widgets"]
        expect(widgets[:columns].map { |c| c[:name] }).to include("name", "weight", "created_at")
        expect(widgets[:indexes]).to eq(
          [ { name: "index_widgets_on_name", columns: [ "name" ], unique: true } ]
        )
      end
    end

    context "with t.index format inside create_table" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "user_profiles" do |t|
              t.integer "user_id"
              t.boolean "is_default"
              t.string "name"
              t.index ["user_id", "is_default"], name: "index_user_profiles_on_user_id_and_is_default"
              t.index ["user_id"], name: "index_user_profiles_on_user_id", unique: true
              t.index ["name"], name: "index_user_profiles_on_name", unique: true, where: "(is_default IS TRUE)"
            end
          end
        RUBY
      end

      after do
        FileUtils.rm_rf(File.join(fixture_path, "db"))
      end

      it "parses t.index with composite columns" do
        result = introspector.call
        indexes = result[:tables]["user_profiles"][:indexes]
        composite_idx = indexes.find { |i| i[:name] == "index_user_profiles_on_user_id_and_is_default" }
        expect(composite_idx).not_to be_nil
        expect(composite_idx[:columns]).to eq(%w[user_id is_default])
      end

      it "carries a partial index's where: condition" do
        indexes = introspector.call[:tables]["user_profiles"][:indexes]

        expect(indexes.find { |i| i[:name] == "index_user_profiles_on_name" }[:where]).to eq("(is_default IS TRUE)")
        expect(indexes.find { |i| i[:name] == "index_user_profiles_on_user_id" }).not_to have_key(:where)
      end

      it "parses t.index with unique flag" do
        result = introspector.call
        indexes = result[:tables]["user_profiles"][:indexes]
        unique_idx = indexes.find { |i| i[:name] == "index_user_profiles_on_user_id" }
        expect(unique_idx).not_to be_nil
        expect(unique_idx[:unique]).to eq(true)
      end
    end

    context "prefers schema.rb over structure.sql" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "users" do |t|
              t.string "email"
            end
          end
        RUBY
        File.write(File.join(db_dir, "structure.sql"), "CREATE TABLE public.other (id bigint);")
      end

      after do
        FileUtils.rm_rf(File.join(fixture_path, "db"))
      end

      it "uses schema.rb when both exist" do
        result = introspector.call
        expect(result[:note]).to include("schema.rb")
        expect(result[:tables]).to have_key("users")
      end
    end

    context "with check_constraints in schema.rb" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "orders" do |t|
              t.integer "quantity"
              t.check_constraint "quantity > 0", name: "quantity_positive"
            end

            create_table "users" do |t|
              t.integer "age"
            end

            add_check_constraint "users", "age >= 18", name: "age_check"
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "parses check_constraints from schema.rb" do
        result = introspector.call
        expect(result[:check_constraints]).to be_an(Array)
        expect(result[:check_constraints]).to include(a_hash_including(table: "orders", expression: "quantity > 0"))
        expect(result[:check_constraints]).to include(a_hash_including(table: "users", expression: "age >= 18"))
      end
    end

    # Rails 8.0's schema.rb on PostgreSQL 17 for a table with two exclusion constraints.
    context "with exclusion constraints in schema.rb" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)
        FileUtils.mkdir_p(File.join(fixture_path, "db"))
        File.write(File.join(fixture_path, "db", "schema.rb"), <<~SCHEMA)
          ActiveRecord::Schema[8.0].define(version: 2026_01_01_000001) do
            create_table "things", force: :cascade do |t|
              t.integer "n"
              t.tsrange "during"
              t.integer "room"

              t.exclusion_constraint "n WITH =", using: :gist, name: "excl_n"
              t.exclusion_constraint "room WITH =, during WITH &&", where: "room > 0", using: :gist, deferrable: :deferred, name: "no_overlap"
            end
          end
        SCHEMA
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "lists them on their table" do
        expect(introspector.call[:tables]["things"][:exclusion_constraints]).to eq(
          [ { name: "excl_n", expression: "n WITH =", using: "gist" },
          { name: "no_overlap", expression: "room WITH =, during WITH &&", using: "gist", where: "room > 0", deferrable: "deferred" } ]
        )
      end
    end

    # Rails 8.0 on PostgreSQL 17 reads each as an ExclusionConstraintDefinition; it leaves out an excl_rails_ name it made up.
    it "reads the connection's exclusion constraints as schema.rb writes them" do
      constraints = [ double(name: "no_overlap", expression: "room WITH =", options: { using: :gist, where: "room > 0", deferrable: :deferred }, export_name_on_schema_dump?: true),
                      double(name: "excl_rails_1", expression: "n WITH =", options: { using: :gist }, export_name_on_schema_dump?: false) ]
      connection = double("postgresql", supports_exclusion_constraints?: true, adapter_name: "PostgreSQL")
      allow(connection).to receive(:exclusion_constraints).with("things").and_return(constraints)
      allow(introspector).to receive(:connection).and_return(connection)
      expect(introspector.send(:table_exclusion_constraints, "things")).to eq(
        [ { name: "no_overlap", expression: "room WITH =", using: "gist", where: "room > 0", deferrable: "deferred" }, { expression: "n WITH =", using: "gist" } ]
      )
    end

    context "with enum types in schema.rb" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_enum "status", ["pending", "active", "archived"]

            create_table "users" do |t|
              t.string "email"
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "parses enum types from schema.rb" do
        result = introspector.call
        expect(result[:enum_types]).to be_an(Array)
        expect(result[:enum_types]).to include(a_hash_including(name: "status", values: [ "pending", "active", "archived" ]))
      end
    end

    context "with generated columns in schema.rb" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "products" do |t|
              t.decimal "price"
              t.decimal "tax"
              t.virtual "total", type: :decimal, as: "price + tax", stored: true
              t.virtual "display_name", type: :string, as: "name || ' ' || sku", virtual: true
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "detects generated columns with stored flag" do
        result = introspector.call
        expect(result[:generated_columns]).to be_an(Array)
        total_col = result[:generated_columns].find { |c| c[:column] == "total" }
        expect(total_col).not_to be_nil
        expect(total_col[:stored]).to be true
      end

      it "detects virtual columns" do
        result = introspector.call
        display_col = result[:generated_columns].find { |c| c[:column] == "display_name" }
        expect(display_col).not_to be_nil
        expect(display_col[:stored]).to be false
      end
    end

    context "with schema_migrations table in schema.rb" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_000000) do
            create_table "schema_migrations" do |t|
              t.string "version"
            end

            create_table "users" do |t|
              t.string "email"
            end

            create_table "schema_migrations_archive" do |t|
              t.string "version", null: false
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "keeps a table whose name only starts with schema_migrations" do
        expect(introspector.call[:tables]["schema_migrations_archive"][:columns].map { |c| c[:name] }).to eq(%w[id version])
      end

      it "skips schema_migrations without corrupting subsequent tables" do
        result = introspector.call
        expect(result[:tables]).not_to have_key("schema_migrations")
        expect(result[:tables]).to have_key("users")
        user_cols = result[:tables]["users"][:columns]
        expect(user_cols).to include(a_hash_including(name: "email", type: "string"))
      end
    end

    context "with migration files fallback (empty schema.rb)" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(false)

        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        # Empty schema.rb (just boilerplate, no create_table)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define() do
          end
        RUBY

        migrate_dir = File.join(db_dir, "migrate")
        FileUtils.mkdir_p(migrate_dir)
        File.write(File.join(migrate_dir, "20250101000001_create_users.rb"), <<~RUBY)
          class CreateUsers < ActiveRecord::Migration[8.0]
            def change
              create_table :users do |t|
                t.string :email, null: false
                t.string :name
                t.timestamps
              end
              add_index :users, :email, unique: true
            end
          end
        RUBY
        File.write(File.join(migrate_dir, "20250101000002_create_posts.rb"), <<~RUBY)
          class CreatePosts < ActiveRecord::Migration[8.0]
            def change
              create_table :posts do |t|
                t.string :title
                t.text :body
                t.references :user, null: false
                t.timestamps
              end
            end
          end
        RUBY
        File.write(File.join(migrate_dir, "20250101000003_add_slug_to_posts.rb"), <<~RUBY)
          class AddSlugToPosts < ActiveRecord::Migration[8.0]
            def change
              add_column :posts, :slug, :string
              add_index :posts, :slug, unique: true
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.join(fixture_path, "db")) }

      it "falls back to migration parsing when schema.rb is empty" do
        result = introspector.call
        expect(result[:adapter]).to eq("static_parse")
        expect(result[:note]).to include("migration")
        expect(result[:note]).to end_with("(no DB connection, db/schema.rb declares no tables)")
      end

      it "says nothing about unnamed tables when every create_table named one" do
        expect(introspector.call[:note]).not_to include("unnamed")
      end

      # A create_table whose name is computed makes a table the replay cannot
      # name, and the count said the schema was whole.
      it "says how many create_table calls it could not name" do
        File.write(File.join(fixture_path, "db", "migrate", "20250101000004_create_dynamic.rb"), <<~RUBY)
          class CreateDynamic < ActiveRecord::Migration[8.0]
            def change
              create_table computed_name do |t|
                t.string :x
              end
            end
          end
        RUBY

        expect(introspector.call[:note]).to include("1 create_table call left unnamed")
      end

      it "says how many added columns it could not name" do
        File.write(File.join(fixture_path, "db", "migrate", "20250101000005_add_dynamic.rb"), <<~RUBY)
          class AddDynamic < ActiveRecord::Migration[8.0]
            def change
              add_column :posts, computed_column, :string
            end
          end
        RUBY

        expect(introspector.call[:note]).to include("1 added column left unnamed")
      end

      it "says how many migration helper calls it could not replay" do
        FileUtils.mkdir_p(File.join(fixture_path, "lib", "acme"))
        File.write(File.join(fixture_path, "lib", "acme", "slow_helpers.rb"), <<~RUBY)
          module Acme
            module SlowHelpers
              def swap_type(table, column, type)
                add_column table, "tmp", type
                remove_column table, column
              end
            end
          end
        RUBY
        File.write(File.join(fixture_path, "db", "migrate", "20250101000006_use_helper.rb"), <<~RUBY)
          class UseHelper < ActiveRecord::Migration[8.0]
            extend Acme::SlowHelpers
            def up
              swap_type :posts, :title, :text
            end
          end
        RUBY

        expect(introspector.call[:note]).to include("1 migration statement not replayed")
        expect(introspector.call[:skipped_calls]).to eq([ "db/migrate/20250101000006_use_helper.rb:4" ])
      ensure
        FileUtils.rm_rf(File.join(fixture_path, "lib", "acme"))
      end

      # `revert OtherMigration` is skipped, and the note called it a helper call the file never defines.
      it "calls a skipped revert of another migration a statement, not a helper call" do
        File.write(File.join(fixture_path, "db", "migrate", "20250101000007_revert_other.rb"), <<~RUBY)
          class RevertOther < ActiveRecord::Migration[8.0]
            def change
              revert AddSlugToPosts
            end
          end
        RUBY

        expect(introspector.call[:note]).to include("1 migration statement not replayed")
        expect(introspector.call[:note]).not_to include("helper call")
      end

      it "reconstructs tables from create_table migrations" do
        result = introspector.call
        expect(result[:tables]).to have_key("users")
        expect(result[:tables]).to have_key("posts")
        expect(result[:total_tables]).to eq(2)
      end

      it "extracts columns including types and null constraints" do
        result = introspector.call
        user_cols = result[:tables]["users"][:columns]
        expect(user_cols).to include(a_hash_including(name: "email", type: "string", null: false))
        expect(user_cols).to include(a_hash_including(name: "name", type: "string"))
      end

      it "handles t.references as bigint column" do
        result = introspector.call
        post_cols = result[:tables]["posts"][:columns]
        expect(post_cols).to include(a_hash_including(name: "user_id", type: "bigint"))
      end

      it "adds timestamps columns" do
        result = introspector.call
        user_cols = result[:tables]["users"][:columns]
        expect(user_cols).to include(a_hash_including(name: "created_at", type: "datetime"))
        expect(user_cols).to include(a_hash_including(name: "updated_at", type: "datetime"))
      end

      it "replays add_column from later migrations" do
        result = introspector.call
        post_cols = result[:tables]["posts"][:columns]
        expect(post_cols).to include(a_hash_including(name: "slug", type: "string"))
      end

      it "names an implied foreign key column from the singular target table" do
        migrate_dir = File.join(fixture_path, "db", "migrate")
        File.write(File.join(migrate_dir, "20250101000004_add_statuses.rb"), <<~RUBY)
          class AddStatuses < ActiveRecord::Migration[8.0]
            def change
              create_table :statuses do |t|
                t.string :name
              end
              add_foreign_key :posts, :statuses
              add_foreign_key :posts, :users, column: :author_id
            end
          end
        RUBY

        result = introspector.call

        expect(result[:tables]["posts"][:foreign_keys]).to eq([
          { from_table: "posts", to_table: "statuses", column: "status_id", primary_key: "id" },
          { from_table: "posts", to_table: "users", column: "author_id", primary_key: "id" }
        ])
      end

      it "extracts indexes from migrations" do
        result = introspector.call
        user_indexes = result[:tables]["users"][:indexes]
        expect(user_indexes).to include(a_hash_including(columns: [ "email" ], unique: true))
        post_indexes = result[:tables]["posts"][:indexes]
        expect(post_indexes).to include(a_hash_including(columns: [ "slug" ], unique: true))
      end
    end

    context "schema version parsing" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(true)
        allow(introspector).to receive(:adapter_name).and_return("postgresql")
        allow(introspector).to receive(:table_names).and_return([ "users" ])
        allow(introspector).to receive(:extract_tables).and_return({ "users" => { columns: [], indexes: [], foreign_keys: [] } })
      end

      it "parses full schema version with underscores" do
        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_15_123456) do
          end
        RUBY

        result = introspector.call
        expect(result[:schema_version]).to eq("20240115123456")
      ensure
        FileUtils.rm_rf(db_dir)
      end
    end

    context "when the database names some of its tables as partitions" do
      it "lists the partitioned table and not its partitions" do
        connection = ActiveRecord::Base.connection
        connection.create_table(:pa_p_events, force: true) { |t| t.date :happened_on }
        connection.create_table(:pa_p_events_2026, force: true) { |t| t.date :happened_on }
        allow(RailsAiContext::Introspectors::PgPartitions).to receive(:names).and_return([ "pa_p_events_2026" ])

        result = introspector.call

        expect(result[:tables]).to have_key("pa_p_events")
        expect(result[:tables]).not_to have_key("pa_p_events_2026")
        expect(result[:total_tables]).to eq(result[:tables].size)
      ensure
        connection.drop_table(:pa_p_events, if_exists: true)
        connection.drop_table(:pa_p_events_2026, if_exists: true)
      end

      # PostgreSQL clones a key that references a partitioned table once per partition.
      it "keeps a foreign key to the partitioned table once" do
        connection = ActiveRecord::Base.connection
        connection.create_table(:pa_p_refs, force: true) { |t| t.integer :event_id }
        allow(RailsAiContext::Introspectors::PgPartitions).to receive(:names).and_return([ "pa_p_events_2026" ])
        allow(connection).to receive(:foreign_keys).and_call_original
        allow(connection).to receive(:foreign_keys).with("pa_p_refs").and_return(
          %w[pa_p_events pa_p_events_2026].map { |to| double(from_table: "pa_p_refs", to_table: to, column: "event_id", primary_key: "id", on_delete: nil, on_update: nil, deferrable: nil, validate?: true,
                                                                   name: "fk_rails_0123456789") }
        )

        keys = introspector.call[:tables]["pa_p_refs"][:foreign_keys]

        expect(keys.map { |fk| fk[:to_table] }).to eq(%w[pa_p_events])
      ensure
        connection.drop_table(:pa_p_refs, if_exists: true)
      end
    end

    # The booted answer read its table list off the connection and its version
    # stamp off db/schema.rb, and joined neither, so a branch pulled without
    # running db:migrate looked like a misspelled table.
    context "when db/schema.rb declares a table the connection does not have" do
      before do
        allow(introspector).to receive(:active_record_connected?).and_return(true)
        allow(introspector).to receive(:adapter_name).and_return("postgresql")
        allow(introspector).to receive(:table_names).and_return([ "users" ])
        allow(introspector).to receive(:extract_tables).and_return({ "users" => { columns: [], indexes: [], foreign_keys: [] } })
      end

      it "carries the tables the dump declares alongside the live ones" do
        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2026_09_20_000000) do
            create_table "users", force: :cascade do |t|
              t.string "email"
            end

            create_table "order_comments", force: :cascade do |t|
              t.text "body"
            end

            create_virtual_table "docs_fts", "fts5", ["body"]
            create_view "active_users", sql_definition: "SELECT 1"
          end
        RUBY

        result = introspector.call

        # A virtual table counts as a table, as the schema header counts it; a view does not.
        expect(result[:declared_tables]).to contain_exactly("users", "order_comments", "docs_fts")
        expect(result[:tables].keys).to eq([ "users" ])
        expect(result[:declared_in]).to eq("db/schema.rb")
      ensure
        FileUtils.rm_rf(db_dir)
      end

      # The connection lists a table the dumper skipped, so the declared side counts it too.
      it "counts a table schema.rb could not dump as declared" do
        allow(introspector).to receive(:extract_tables).and_return(
          "users" => { columns: [], indexes: [], foreign_keys: [] }, "legacy" => { columns: [], indexes: [], foreign_keys: [] }
        )
        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2026_09_20_000000) do
            create_table "users", force: :cascade do |t|
              t.string "email"
            end

            create_table "posts", force: :cascade do |t|
              t.text "body"
            end

          # Could not dump table "legacy" because of following StandardError
          #   Unknown type 'geometry' for column 'shape'

          end
        RUBY

        result = introspector.call
        allow(RailsAiContext::Tools::GetSchema).to receive(:cached_context).and_return({ schema: result, models: {} })
        text = RailsAiContext::Tools::GetSchema.call(detail: "summary").content.first[:text]

        expect(result[:declared_tables]).to contain_exactly("users", "posts", "legacy")
        expect(text).to include("declares 3 tables; the connected database has 2. Missing: posts")
      ensure
        FileUtils.rm_rf(db_dir)
      end

      it "carries the connection's pending migrations, which name what adds the table" do
        pending = [ { version: "20260921000000", name: "CreateOrderComments" } ]
        allow(RailsAiContext::PendingMigrations).to receive(:live)
          .with([ File.join(fixture_path, "db", "migrate") ]).and_return(pending)

        expect(introspector.call[:pending_migrations]).to eq(pending)
      end

      # Before Rails 8 schema.rb dumps a partition as a plain table, which read
      # as a declared table the database lacks.
      it "does not count a partition the database names as missing" do
        db_dir = File.join(fixture_path, "db")
        FileUtils.mkdir_p(db_dir)
        File.write(File.join(db_dir, "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.2].define(version: 2026_09_20_000000) do
            create_table "users", force: :cascade do |t|
              t.string "email"
            end

            create_table "users_2026", force: :cascade do |t|
              t.string "email"
            end
          end
        RUBY
        allow(RailsAiContext::Introspectors::PgPartitions).to receive(:names).and_return([ "users_2026" ])

        expect(introspector.call[:declared_tables]).to eq([ "users" ])
      ensure
        FileUtils.rm_rf(db_dir)
      end
    end

    context "with a secondary database dump and ActiveRecord not connected" do
      it "still attaches secondary_databases through the static fallback" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 2024_01_01_000000) do
              create_table "users" do |t|
                t.string "name"
              end
            end
          RUBY
          File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "solid_queue_jobs" do |t|
                t.string "queue_name", null: false
              end
            end
          RUBY

          fixture_introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          allow(fixture_introspector).to receive(:active_record_connected?).and_return(false)

          result = fixture_introspector.call

          expect(result[:secondary_databases].keys).to eq([ "queue" ])
        end
      end
    end

    context "with a secondary database dump and no live tables" do
      it "still attaches secondary_databases when table_names is empty" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 2024_01_01_000000) do
              create_table "users" do |t|
                t.string "name"
              end
            end
          RUBY
          File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
            ActiveRecord::Schema[8.0].define(version: 1) do
              create_table "solid_queue_jobs" do |t|
                t.string "queue_name", null: false
              end
            end
          RUBY

          fixture_introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
          allow(fixture_introspector).to receive(:active_record_connected?).and_return(true)
          allow(fixture_introspector).to receive(:table_names).and_return([])

          result = fixture_introspector.call

          expect(result[:secondary_databases].keys).to eq([ "queue" ])
        end
      end
    end
  end

  describe "#static_call" do
    it "answers from files even when a live connection exists" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_01_000000) do
            create_table "widgets" do |t|
              t.string "name"
            end
          end
        RUBY
        app = RailsAiContext::StaticApp.new(dir)
        result = described_class.new(app).static_call
        expect(result[:total_tables]).to eq(1)
        expect(result[:tables]).to have_key("widgets")
        expect(result[:adapter]).to eq("static_parse")
      end
    end

    it "names the declared foreign key column instead of the target table convention" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_01_01_000000) do
            create_table "posts" do |t|
              t.string "title"
            end

            create_table "comments" do |t|
              t.integer "post_id"
              t.integer "parent_post_id"
            end

            add_foreign_key "comments", "posts"
            add_foreign_key "comments", "posts", column: "parent_post_id"
          end
        RUBY
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables]["comments"][:foreign_keys]).to eq([
          { from_table: "comments", to_table: "posts", column: "post_id", primary_key: "id" },
          { from_table: "comments", to_table: "posts", column: "parent_post_id", primary_key: "id" }
        ])
      end
    end

    it "reports Mongoid apps as unavailable instead of a misleading missing-schema error" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "mongoid.yml"), "development:\n  clients: {}\n")
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        expect(result[:unavailable]).to include("Mongoid")
        expect(result).not_to have_key(:error)
      end
    end
  end

  describe "an app that does not load Active Record" do
    it "says so instead of calling the schema files missing" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/application.rb"), "require \"rails\"\nrequire \"active_model/railtie\"\n# require \"active_record/railtie\"\nrequire \"action_controller/railtie\"\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:unavailable]).to eq("this app does not load Active Record; ActiveRecord schema introspection does not apply")
      end
    end
  end

  describe "a sequel-rails app" do
    it "says the app uses Sequel instead of replaying its migrations as Active Record" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        FileUtils.mkdir_p(File.join(dir, "db/migrate"))
        File.write(File.join(dir, "config/application.rb"), "require \"rails\"\n# require \"active_record/railtie\"\nrequire \"sequel_rails\"\nrequire \"action_controller/railtie\"\n")
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    sequel-rails (1.2.4)\n\nDEPENDENCIES\n  sequel-rails\n")
        File.write(File.join(dir, "db/schema.rb"), "Sequel.migration do\n  change do\n    create_table(:artists) do\n      primary_key :id\n    end\n  end\nend\n")
        File.write(File.join(dir, "db/migrate/20260101000001_create_artists.rb"), "Sequel.migration do\n  change do\n    create_table(:artists) do\n      String :name\n    end\n  end\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result).to eq(unavailable: "this app uses Sequel; ActiveRecord schema introspection does not apply")
      end
    end
  end

  describe "a dump that holds only views" do
    view_sql = "CREATE VIEW public.daily_totals AS SELECT 1 AS n;\n"

    it "lists the view of a views-only primary structure.sql" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db/structure.sql"), view_sql)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables].keys).to eq([ "daily_totals" ])
        expect(result[:total_tables]).to eq(0)
      end
    end

    it "keeps a secondary database whose dump holds only views" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db/structure.sql"), "CREATE TABLE public.users (\n    id bigint NOT NULL\n);\n")
        File.write(File.join(dir, "db/reporting_structure.sql"), view_sql)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:secondary_databases].keys).to eq([ "reporting" ])
        expect(result[:secondary_databases]["reporting"][:tables].keys).to eq([ "daily_totals" ])
      end
    end
  end

  describe "migrations_paths in database.yml" do
    let(:create_posts) do
      "class CreatePosts < ActiveRecord::Migration[8.1]\n  def change\n    create_table :posts do |t|\n      t.string :title\n    end\n  end\nend\n"
    end

    it "replays the primary's migrations from the path it names" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  database: db/dev.sqlite3\n  migrations_paths: db/main_migrate\n",
                       "db/main_migrate/20240101000000_create_posts.rb" => create_posts)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables].keys).to eq([ "posts" ])
        expect(result[:note]).to include("Reconstructed from 1 migration file")
      end
    end

    it "replays a secondary database that has migrations and no dump yet" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      queue:
                        adapter: sqlite3
                        database: db/queue.sqlite3
                        migrations_paths: db/queue_migrate
                  YAML
                       "db/migrate/20240101000000_create_posts.rb" => create_posts,
                       "db/queue_migrate/20240101000000_create_jobs.rb" => create_posts.sub("CreatePosts", "CreateJobs").sub(":posts", ":jobs"))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables].keys).to eq([ "posts" ])
        expect(result[:secondary_databases].keys).to eq([ "queue" ])
        expect(result[:secondary_databases]["queue"][:tables].keys).to eq([ "jobs" ])
        expect(result[:secondary_databases]["queue"][:note]).to include("db/queue_migrate")
        expect([ result, result[:secondary_databases]["queue"] ].map { |db| db.keys & %i[enum_types check_constraints generated_columns] }).to eq([ [], [] ])
      end
    end

    it "says what a secondary database's replay left out, as the primary's note does" do
      Dir.mktmpdir do |dir|
        unnamed = "class CreateArchive < ActiveRecord::Migration[8.1]\n  def change\n    create_table ENV.fetch(\"ARCHIVE_TABLE\") do |t|\n      t.string :title\n    end\n  end\nend\n"
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      queue:
                        adapter: sqlite3
                        database: db/queue.sqlite3
                        migrations_paths: db/queue_migrate
                  YAML
                       "db/migrate/20240101000000_create_posts.rb" => create_posts,
                       "db/queue_migrate/20240101000000_create_jobs.rb" => create_posts.sub("CreatePosts", "CreateJobs").sub(":posts", ":jobs"),
                       "db/queue_migrate/20240102000000_create_archive.rb" => unnamed)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:note]).not_to include("left unnamed")
        expect(result[:secondary_databases]["queue"][:note]).to include("1 create_table call left unnamed")
      end
    end

    it "says it assumed MySQL's key order where MariaDB would remove another key, and only then" do
      migration = lambda do |user_key, editor_key|
        "class CreatePosts < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n    create_table :posts do |t|\n      " \
          "t.bigint :user_id\n      t.bigint :editor_id\n    end\n    add_foreign_key :posts, :users, name: \"#{user_key}\"\n    " \
          "add_foreign_key :posts, :users, column: :editor_id, name: \"#{editor_key}\"\n    remove_foreign_key :posts, :users\n  end\nend\n"
      end
      note = lambda do |user_key, editor_key, adapter: "mysql2", server: nil|
        allow(RailsAiContext::DatabaseFamily).to receive(:established_mysql_server).and_return(server)
        Dir.mktmpdir do |dir|
          write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: #{adapter}\n  database: app\n",
                         "db/migrate/20240101000000_create_posts.rb" => migration.(user_key, editor_key))
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:note]
        end
      end
      assumed = "1 table whose remove_foreign_key with no column took the key MySQL lists first (assuming MySQL; MariaDB lists another first)"

      expect(note.("fk_a", "fkb")).to include(assumed)
      expect(note.("fk1", "fk_a")).not_to include("assuming MySQL")
      expect(note.("fk_a", "fkb", server: :mariadb)).not_to include("assuming MySQL")
      expect(note.("fk_a", "fkb", server: :mysql)).not_to include("assuming MySQL")
      expect(note.("fk_a", "fkb", adapter: "postgresql")).not_to include("assuming MySQL")
    end

    it "says it assumed MySQL's key order for a secondary database's replay, as for the primary's" do
      migration = "class CreateJobs < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n    create_table :jobs do |t|\n      " \
                  "t.bigint :user_id\n      t.bigint :editor_id\n    end\n    add_foreign_key :jobs, :users, name: \"fk_a\"\n    " \
                  "add_foreign_key :jobs, :users, column: :editor_id, name: \"fkb\"\n    remove_foreign_key :jobs, :users\n  end\nend\n"
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  primary:\n    adapter: mysql2\n    database: app\n" \
                                                "  queue:\n    adapter: mysql2\n    database: queue\n    migrations_paths: db/queue_migrate\n",
                       "db/migrate/20240101000000_create_users.rb" => "class CreateUsers < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n  end\nend\n",
                       "db/queue_migrate/20240101000000_create_jobs.rb" => migration)

        note = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["queue"][:note]

        expect(note).to include("1 table whose remove_foreign_key with no column took the key MySQL lists first (assuming MySQL; MariaDB lists another first)")
      end
    end

    # validate_foreign_key exists on PostgreSQL alone; MySQL, MariaDB and SQLite raise NoMethodError (activerecord 7.0.10 to 8.1.4, live).
    it "does not say it assumed MySQL's key order for a validate_foreign_key" do
      migration = "class CreatePosts < ActiveRecord::Migration[8.0]\n  def change\n    create_table :users\n    create_table :posts do |t|\n      " \
                  "t.bigint :user_id\n      t.bigint :editor_id\n    end\n    add_foreign_key :posts, :users, name: \"fk_a\"\n    " \
                  "add_foreign_key :posts, :users, column: :editor_id, name: \"fkb\"\n    validate_foreign_key :posts, :users\n  end\nend\n"
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: mysql2\n  database: app\n",
                       "db/migrate/20240101000000_create_posts.rb" => migration)

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:note]).not_to include("assuming MySQL")
      end
    end

    it "lists the enum types and check constraints a PostgreSQL app's migrations make when it has no dump" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  database: app\n",
                       "db/migrate/20240101000000_create_moods.rb" => "class CreateMoods < ActiveRecord::Migration[8.0]\n  def change\n    " \
                                                                       "create_enum :mood, %w[happy meh]\n    create_table :people do |t|\n      " \
                                                                       "t.enum :mood, enum_type: :mood\n      " \
                                                                       "t.check_constraint \"mood IS NOT NULL\", name: \"has_mood\"\n    end\n  end\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:enum_types]).to eq([ { name: "mood", values: %w[happy meh] } ])
        expect(result[:tables]["people"][:columns].last).to include(type: "enum", enum_type: "mood")
        expect(result[:check_constraints]).to eq([ { table: "people", name: "has_mood", expression: "mood IS NOT NULL" } ])
      end
    end

    it "lists the enum types, checks and generated columns a secondary database's migrations make when it has no dump" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: postgresql
                        database: app
                      queue:
                        adapter: postgresql
                        database: queue
                        migrations_paths: db/queue_migrate
                  YAML
                       "db/migrate/20240101000000_create_posts.rb" => create_posts,
                       "db/queue_migrate/20240101000000_create_jobs.rb" => "class CreateJobs < ActiveRecord::Migration[8.0]\n  def change\n    " \
                                                                            "create_enum :state, %w[new done]\n    create_table :jobs do |t|\n      " \
                                                                            "t.enum :state, enum_type: :state\n      t.integer :n\n      " \
                                                                            "t.virtual :twice, type: :integer, as: \"n * 2\", stored: true\n      " \
                                                                            "t.check_constraint \"n > 0\", name: \"n_pos\"\n    end\n  end\nend\n")

        queue = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["queue"]

        expect(queue[:enum_types]).to eq([ { name: "state", values: %w[new done] } ])
        expect(queue[:check_constraints]).to eq([ { table: "jobs", name: "n_pos", expression: "n > 0" } ])
        expect(queue[:generated_columns].map { |c| c.slice(:table, :column) }).to eq([ { table: "jobs", column: "twice" } ])
      end
    end

    describe "a secondary dump that gives no tables" do
      let(:database_yml) do
        <<~YAML
          #{RailsAiContext.environment_name}:
            primary:
              adapter: sqlite3
              database: db/dev.sqlite3
            queue:
              adapter: sqlite3
              database: db/queue.sqlite3
              migrations_paths: db/queue_migrate
        YAML
      end
      let(:queue_dump) { "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"solid_queue_jobs\" do |t|\n    t.string \"queue_name\"\n  end\nend\n" }

      it "names a dump too large to read, with the reason" do
        Dir.mktmpdir do |dir|
          write_files(dir, "config/database.yml" => database_yml, "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\nend\n",
                         "db/migrate/20240101000000_create_posts.rb" => create_posts, "db/queue_schema.rb" => queue_dump)
          allow(RailsAiContext.configuration).to receive(:max_schema_file_size).and_return(60)

          queue = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["queue"]

          expect(queue).to include(tables: {}, total_tables: 0, dump: "db/queue_schema.rb", unread: true)
          # The size on disk: a text-mode write on Windows makes each newline two bytes.
          size = File.size(File.join(dir, "db/queue_schema.rb"))
          expect(queue[:note]).to eq("db/queue_schema.rb too large (#{size} bytes, over max_schema_file_size), so its tables are not listed")
        end
      end

      it "says what the dump holds when the migrations answer instead" do
        Dir.mktmpdir do |dir|
          write_files(dir, "config/database.yml" => database_yml, "db/migrate/20240101000000_create_posts.rb" => create_posts,
                         "db/queue_schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\nend\n",
                         "db/queue_migrate/20240101000000_create_jobs.rb" => create_posts.sub("CreatePosts", "CreateJobs").sub(":posts", ":jobs"))

          queue = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["queue"]

          expect(queue[:tables].keys).to eq([ "jobs" ])
          expect(queue[:note]).to end_with("(no DB connection, db/queue_schema.rb declares no tables)")
        end
      end
    end

    it "keeps an app with no primary dump and no migrations unavailable when its other database has no file either" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML)
          #{RailsAiContext.environment_name}:
            primary:
              adapter: sqlite3
              database: db/dev.sqlite3
            extra:
              adapter: sqlite3
              database: db/extra.sqlite3
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result).to include(unavailable: "No db/schema.rb or migrations found")
      end
    end

    it "lists no replica, and a database_tasks: false entry with no dump only as not read" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      analytics: &analytics
                        adapter: sqlite3
                        database: db/analytics.sqlite3
                        migrations_paths: db/analytics_migrate
                      analytics_replica:
                        <<: *analytics
                        replica: true
                      reporting:
                        <<: *analytics
                        database_tasks: false
                  YAML
                       "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
                       "db/analytics_schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"page_views\" do |t|\n  end\nend\n",
                       "db/analytics_migrate/20260101000001_create_page_views.rb" => create_posts)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:secondary_databases].keys).to eq([ "analytics", "reporting" ])
        expect(result[:secondary_databases]["reporting"]).to include(tables: {}, unread: true)
        expect(RailsAiContext::AppDatabases.for(dir).secondaries.map(&:name)).to eq([ "analytics" ])
      end
    end

    it "reads a secondary database's dump under the name its schema_dump gives" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      analytics:
                        adapter: sqlite3
                        database: db/analytics.sqlite3
                        migrations_paths: db/analytics_migrate
                        schema_dump: analytics_custom.rb
                  YAML
                       "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
                       "db/analytics_custom.rb" => "ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do\n  create_table \"page_views\" do |t|\n    t.string \"path\", null: false\n  end\nend\n",
                       "db/analytics_migrate/20260101000001_create_page_views.rb" => create_posts,
                       "db/analytics_migrate/20260101000002_add_x.rb" => create_posts.sub("CreatePosts", "AddX"))

        analytics = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["analytics"]

        expect(analytics[:tables].keys).to eq([ "page_views" ])
        expect(analytics[:tables]["page_views"][:columns].first).to include(name: "id", type: "integer")
        expect(analytics[:note]).to include("db/analytics_custom.rb")
        expect(analytics[:pending_migrations].map { |m| m[:version] }).to eq([ "20260101000002" ])
      end
    end

    it "lists a secondary once when its schema_dump file ends in _schema.rb under another name" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      analytics:
                        adapter: sqlite3
                        database: db/analytics.sqlite3
                        schema_dump: warehouse_schema.rb
                  YAML
                       "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
                       "db/warehouse_schema.rb" => "ActiveRecord::Schema[8.1].define(version: 2) do\n  create_table \"page_views\" do |t|\n  end\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:secondary_databases].keys).to eq([ "analytics" ])
      end
    end

    # The schema rule file's paths: name them, so opening either brings the rule in.
    it "names the dump and the migrations directories each secondary database is read from" do
      Dir.mktmpdir do |dir|
        write_files(dir, "config/database.yml" => <<~YAML,
                    #{RailsAiContext.environment_name}:
                      primary:
                        adapter: sqlite3
                        database: db/dev.sqlite3
                      analytics:
                        adapter: sqlite3
                        database: db/analytics.sqlite3
                        migrations_paths: db/analytics_migrate
                      queue:
                        adapter: sqlite3
                        database: db/queue.sqlite3
                        migrations_paths: db/queue_migrate
                  YAML
                       "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
                       "db/analytics_schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"page_views\" do |t|\n  end\nend\n",
                       "db/analytics_migrate/20260101000001_create_page_views.rb" => create_posts,
                       "db/queue_migrate/20240101000000_create_jobs.rb" => create_posts.sub("CreatePosts", "CreateJobs").sub(":posts", ":jobs"))

        secondary = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]

        expect(secondary["analytics"]).to include(dump: "db/analytics_schema.rb", migrations_paths: [ "db/analytics_migrate" ])
        # Replayed from its migrations: the dump it will be written to is still the one to name.
        expect(secondary["queue"]).to include(dump: "db/queue_schema.rb", migrations_paths: [ "db/queue_migrate" ])
      end
    end

    it "names no migrations directory a dump's database does not have" do
      Dir.mktmpdir do |dir|
        write_files(dir, "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"users\" do |t|\n  end\nend\n",
                       "db/queue_schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"solid_queue_jobs\" do |t|\n  end\nend\n")

        queue = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:secondary_databases]["queue"]

        expect(queue[:dump]).to eq("db/queue_schema.rb")
        expect(queue).not_to have_key(:migrations_paths)
      end
    end

    it "reads no migrations_paths outside the app" do
      Dir.mktmpdir do |outside|
        write_files(outside, "20240101000000_create_posts.rb" => create_posts)
        Dir.mktmpdir do |dir|
          write_files(dir, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  migrations_paths: #{outside}\n")

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

          expect(result).to have_key(:unavailable)
        end
      end
    end
  end

  # sequel-rails keeps its schema and migrations where Active Record's go, in Sequel's DSL.
  describe "an app whose schema files are Sequel's" do
    def sequel_app(dir, schema: true)
      files = {
        "Gemfile" => "source \"https://rubygems.org\"\ngem \"rails\"\ngem \"sequel-rails\"\n",
        "config/application.rb" => "require \"rails\"\nrequire \"active_record/railtie\"\nrequire \"sequel_rails\"\n",
        "db/migrate/20260101000001_create_artists.rb" => "Sequel.migration do\n  change do\n    create_table(:artists) do\n      primary_key :id\n      String :name, null: false\n    end\n  end\nend\n"
      }
      files["db/schema.rb"] = "Sequel.migration do\n  change do\n    create_table(:artists) do\n      primary_key :id\n    end\n  end\nend\n" if schema
      write_files(dir, files)
    end

    it "says the schema is Sequel's instead of reading it as Active Record's" do
      [ true, false ].each do |schema|
        Dir.mktmpdir do |dir|
          sequel_app(dir, schema: schema)

          result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

          expect(result[:tables]).to be_nil
          expect(result[:unavailable]).to include("Sequel")
          expect(RailsAiContext::Introspectors::SchemaReader.for(dir).tables).to eq({})
        end
      end
    end
  end

  describe "secondary database dumps" do
    it "reports db/*_schema.rb dumps under secondary_databases" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2024_01_01_000000) do
            create_table "users" do |t|
              t.string "name"
            end
          end
        RUBY
        File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2019_09_20_000000) do
            create_table "solid_queue_jobs" do |t|
              t.string "queue_name", null: false
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables].keys).to eq([ "users" ])
        expect(result[:schema_version]).to eq("20240101000000")
        expect(result[:secondary_databases].keys).to eq([ "queue" ])
        expect(result[:secondary_databases]["queue"][:tables]).to have_key("solid_queue_jobs")
        expect(result[:secondary_databases]["queue"][:note]).to include("queue_schema.rb")
        expect(result[:secondary_databases]["queue"][:schema_version]).to eq("20190920000000")
      end
    end

    it "lists the secondary dumps of a new app whose primary has no tables yet" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 1) do
            create_table "solid_queue_jobs" do |t|
              t.string "queue_name", null: false
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result).not_to have_key(:unavailable)
        expect(result[:total_tables]).to eq(0)
        expect(result[:secondary_databases].keys).to eq([ "queue" ])
        expect(result[:secondary_databases]["queue"][:tables]).to have_key("solid_queue_jobs")
      end
    end

    it "reads each dump's own generated columns" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2024_01_01_000000) do
            create_table "users" do |t|
              t.virtual "full_name", type: :string, as: "first || last", stored: true
            end
          end
        RUBY
        File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 2019_09_20_000000) do
            create_table "solid_queue_jobs" do |t|
              t.virtual "priority_label", type: :string, as: "x", stored: true
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:generated_columns]).to contain_exactly(
          a_hash_including(table: "users", column: "full_name")
        )
        expect(result[:secondary_databases]["queue"][:generated_columns]).to contain_exactly(
          a_hash_including(table: "solid_queue_jobs", column: "priority_label")
        )
      end
    end

    it "omits the key entirely when no secondary dumps exist" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 1) do
            create_table "users" do |t|
              t.string "name"
            end
          end
        RUBY
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        expect(result).not_to have_key(:secondary_databases)
      end
    end

    it "attaches secondary_databases from the LIVE path in #call too" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "queue_schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 1) do
            create_table "solid_queue_jobs" do |t|
              t.string "queue_name", null: false
            end
          end
        RUBY

        app = double("app", root: Pathname.new(dir))
        live_introspector = described_class.new(app)
        allow(live_introspector).to receive(:active_record_connected?).and_return(true)
        allow(live_introspector).to receive(:adapter_name).and_return("postgresql")
        allow(live_introspector).to receive(:table_names).and_return([ "users" ])
        allow(live_introspector).to receive(:extract_tables).and_return({ "users" => { columns: [], indexes: [], foreign_keys: [] } })

        result = live_introspector.call

        expect(result[:tables].keys).to eq([ "users" ])
        expect(result[:secondary_databases].keys).to eq([ "queue" ])
        expect(result[:secondary_databases]["queue"][:tables]).to have_key("solid_queue_jobs")
      end
    end
  end

  describe "pending migrations" do
    def static_parse(dir)
      described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
    end

    def write_migrations(dir, names)
      migrate = File.join(dir, "db", "migrate")
      FileUtils.mkdir_p(migrate)
      names.each { |name| File.write(File.join(migrate, "#{name}.rb"), "class X < ActiveRecord::Migration[7.1]; end\n") }
    end

    it "reports an out-of-order migration the structure.sql dump has not recorded" do
      Dir.mktmpdir do |dir|
        write_migrations(dir, %w[20240101000000_create_users 20240201000000_add_index 20240301000000_create_posts])
        File.write(File.join(dir, "db", "structure.sql"), <<~SQL)
          CREATE TABLE public.users (id bigint NOT NULL);

          INSERT INTO schema_migrations (version) VALUES ('20240101000000'), ('20240301000000');
        SQL

        expect(static_parse(dir)[:pending_migrations]).to eq([ { version: "20240201000000", name: "AddIndex" } ])
      end
    end

    it "reports files newer than a schema.rb version as entries" do
      Dir.mktmpdir do |dir|
        write_migrations(dir, %w[20240301000000_create_posts])
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[7.1].define(version: 2024_02_01_000000) do
            create_table "users", force: :cascade do |t|
              t.string "email"
            end
          end
        RUBY

        expect(static_parse(dir)[:pending_migrations]).to eq([ { version: "20240301000000", name: "CreatePosts" } ])
      end
    end

    it "omits the key when the schema.rb records no version" do
      Dir.mktmpdir do |dir|
        write_migrations(dir, %w[20240301000000_create_posts])
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema.define do
            create_table "users", force: :cascade do |t|
              t.string "email"
            end
          end
        RUBY

        expect(static_parse(dir)).not_to have_key(:pending_migrations)
      end
    end
  end

  describe "what a column, index, key and table declare beyond name and type" do
    def static_tables(schema)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), "test:\n  adapter: sqlite3\n")
        File.write(File.join(dir, "db", "schema.rb"), schema)
        described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
      end
    end

    let(:result) do
      static_tables(<<~RUBY)
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          enable_extension "citext"
          create_table "accounts", comment: "Tenant accounts", force: :cascade do |t|
            t.string "name", limit: 120, null: false, collation: "C"
            t.integer "seats", unsigned: true
            t.decimal "total", precision: 10, scale: 2
            t.text "bio", size: :long
            t.unique_constraint ["name"], deferrable: :immediate, name: "uniq_name"
            t.unique_constraint ["seats"], nulls_not_distinct: true, name: "uniq_seats"
          end
          create_table "users", force: :cascade do |t|
            t.jsonb "data"
            t.bigint "account_id"
            t.index ["data"], name: "index_users_on_data", using: :gin
            t.index ["account_id"], name: "idx_acct", include: ["data"], order: { account_id: :desc }
          end
          add_foreign_key "users", "accounts", on_delete: :cascade, deferrable: :deferred, validate: false
        end
      RUBY
    end

    it "keeps a column's limit, precision, scale, unsigned flag and collation" do
      columns = result[:tables]["accounts"][:columns].to_h { |c| [ c[:name], c ] }

      expect(columns["name"]).to include(limit: 120, collation: "C")
      expect(columns["seats"]).to include(unsigned: true)
      expect(columns["total"]).to include(precision: 10, scale: 2)
      expect(columns["bio"]).to include(size: "long")
    end

    it "keeps the table comment and its unique constraints" do
      accounts = result[:tables]["accounts"]

      expect(accounts[:comment]).to eq("Tenant accounts")
      expect(accounts[:unique_constraints]).to eq([ { name: "uniq_name", columns: [ "name" ], deferrable: "immediate" },
                                                     { name: "uniq_seats", columns: [ "seats" ], nulls_not_distinct: true } ])
    end

    it "keeps an index's method, included columns and order" do
      indexes = result[:tables]["users"][:indexes].to_h { |i| [ i[:name], i ] }

      expect(indexes["index_users_on_data"]).to include(using: "gin")
      expect(indexes["idx_acct"]).to include(include: [ "data" ], order: { "account_id" => "desc" })
    end

    it "keeps a foreign key's on_delete action, deferrable mode and validate: false" do
      expect(result[:tables]["users"][:foreign_keys]).to eq([
        { from_table: "users", to_table: "accounts", column: "account_id", primary_key: "id", on_delete: "cascade", deferrable: "deferred", validate: false }
      ])
    end

    it "lists the extensions the dump enables" do
      expect(result[:extensions]).to eq([ "citext" ])
    end

    it "keeps a foreign key's name where it is not Rails' default, and a check's validate: false in both of Rails' dump forms" do
      default = RailsAiContext::Introspectors::SchemaConventions.foreign_key_name("users", "owner_id")
      expect(default).to eq("fk_rails_#{Digest::SHA256.hexdigest("users_owner_id_fk")[0, 10]}")
      tables = static_tables(<<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 1) do
          create_table "owners", force: :cascade do |t|
          end
          create_table "users", force: :cascade do |t|
            t.bigint "owner_id"
            t.bigint "boss_id"
            t.integer "qty"
            t.check_constraint "qty > 0", name: "k_pos", validate: false
            t.check_constraint "qty < 9", name: "k_small"
          end
          add_foreign_key "users", "owners", name: "#{default}"
          add_foreign_key "users", "owners", column: "boss_id", name: "fk_boss"
          add_check_constraint "users", "qty <> 5", name: "k_five", validate: false
        end
      RUBY
      expect(tables["users"][:foreign_keys].map { |fk| fk[:name] }).to eq([ nil, "fk_boss" ])
      expect(tables["users"][:check_constraints]).to eq([ { name: "k_pos", expression: "qty > 0", validate: false }, { name: "k_small", expression: "qty < 9" },
                                                         { name: "k_five", expression: "qty <> 5", validate: false } ])
    end

    it "reads a foreign key's name and a check's validate: false off the connection" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_n_items, force: true) { |t| t.integer :qty }
      allow(connection).to receive(:foreign_keys).and_call_original
      allow(connection).to receive(:foreign_keys).with("pa_n_items").and_return(
        [ "fk_custom", RailsAiContext::Introspectors::SchemaConventions.foreign_key_name("pa_n_items", "owner_id") ].map do |name|
          double(from_table: "pa_n_items", to_table: "owners", column: "owner_id", primary_key: "id", on_delete: nil, on_update: nil, deferrable: nil, validate?: true, name: name)
        end
      )
      allow(connection).to receive(:check_constraints).and_call_original
      allow(connection).to receive(:check_constraints).with("pa_n_items").and_return(
        [ ActiveRecord::ConnectionAdapters::CheckConstraintDefinition.new("pa_n_items", "qty > 0", name: "k_late", validate: false) ]
      )
      allow(connection).to receive(:supports_check_constraints?).and_return(true)

      table = introspector.call[:tables]["pa_n_items"]

      expect(table[:foreign_keys].map { |fk| fk[:name] }).to eq([ "fk_custom", nil ])
      expect(table[:check_constraints]).to eq([ { name: "k_late", expression: "qty > 0", validate: false } ])
    ensure
      connection.drop_table(:pa_n_items, if_exists: true)
    end

    # The booted tier reads the connection and the static tier reads what Rails
    # dumps from that same connection, so a table must come out the same.
    it "gives the booted answer the static tier reads from the dump of the same table" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_d_owners, force: true) { |t| t.string :label }
      connection.create_table(:pa_d_items, force: true) do |t|
        t.decimal :total, precision: 10, scale: 2
        t.string :code, limit: 20
        t.string :slug, collation: "NOCASE"
        t.datetime :seen_at, precision: 3
        t.datetime :made_at
        t.integer :pa_d_owner_id
        t.index [ :code, :total ], name: "idx_pa_d_code", order: { code: :desc }
        t.check_constraint "total >= 0", name: "pa_d_total_nonneg"
        t.virtual :doubled, type: :decimal, as: "total * 2", stored: true if connection.supports_virtual_columns?
      end
      connection.add_foreign_key :pa_d_items, :pa_d_owners, on_delete: :cascade

      dump = StringIO.new
      # Rails 7.2 dumps from a pool, earlier versions from a connection.
      source = ActiveRecord.version >= Gem::Version.new("7.2") ? ActiveRecord::Base.connection_pool : connection
      ActiveRecord::SchemaDumper.dump(source, dump)
      # The static tier leaves out null: true, which the booted tier spells.
      booted = introspector.call[:tables]["pa_d_items"]
      booted = booted.merge(columns: booted[:columns].map { |c| c[:null] ? c.except(:null) : c })
      static = static_tables(dump.string)[:tables]["pa_d_items"]

      expect(booted[:check_constraints]).to eq([ { name: "pa_d_total_nonneg", expression: "total >= 0" } ])
      %i[columns indexes foreign_keys primary_key check_constraints].each do |key|
        expect(booted[key]).to eq(static[key]), "#{key}: booted #{booted[key].inspect}, static #{static[key].inspect}"
      end
    ensure
      connection.drop_table(:pa_d_items, if_exists: true)
      connection.drop_table(:pa_d_owners, if_exists: true)
    end
  end

  describe "the primary key" do
    def static_parse_of(schema)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), schema)
        described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]
      end
    end

    let(:tables) do
      static_parse_of(<<~RUBY)
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_table "orders", primary_key: ["shop_id", "id"], force: :cascade do |t|
            t.integer "shop_id", null: false
            t.integer "id", null: false
            t.string "number"
          end
          create_table "legacy_widgets", primary_key: "widget_code", id: :string, force: :cascade do |t|
            t.string "label"
          end
          create_table "posts", force: :cascade do |t|
            t.string "title"
          end
          create_table "tags_posts", id: false, force: :cascade do |t|
            t.integer "tag_id"
          end
        end
      RUBY
    end

    it "types a key written as an id: hash by its type" do
      tokens = static_parse_of(<<~RUBY)["tokens"]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000000) do
          create_table "tokens", id: { type: :string, limit: 36 }, force: :cascade do |t|
            t.string "name"
          end
        end
      RUBY

      expect(tokens[:columns].first).to include(name: "id", type: "string", limit: 36, primary_key: true)
    end

    it "names the key on the table and flags its columns, for the implicit id too" do
      expect(tables.transform_values { |t| t[:primary_key] }).to eq(
        "orders" => %w[shop_id id], "legacy_widgets" => "widget_code", "posts" => "id", "tags_posts" => nil
      )
      expect(tables["orders"][:columns].select { |c| c[:primary_key] }.map { |c| c[:name] }).to eq(%w[shop_id id])
      expect(tables["tags_posts"][:columns].none? { |c| c[:primary_key] }).to be(true)
    end

    it "reads SQLite's inline key from structure.sql" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "structure.sql"), <<~SQL)
          CREATE TABLE "accounts" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "name" varchar NOT NULL);
        SQL
        accounts = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]["accounts"]

        expect(accounts[:primary_key]).to eq("id")
        expect(accounts[:columns].first).to include(name: "id", primary_key: true)
      end
    end
  end

  describe "check constraints, enum types and generated columns" do
    let(:result) do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
            create_enum "mood", ["happy", "sad"]
            create_table "users", force: :cascade do |t|
              t.integer "age"
              t.enum "mood", enum_type: "mood"
              t.virtual "age_next", type: :integer, as: "age + 1", stored: true
              t.check_constraint "age >= 0", name: "age_nonneg"
            end
          end
        RUBY
        described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
      end
    end

    it "keeps a table's check constraints, with their names, on the table" do
      expect(result[:tables]["users"][:check_constraints]).to eq([ { name: "age_nonneg", expression: "age >= 0" } ])
      expect(result[:check_constraints]).to eq([ { table: "users", name: "age_nonneg", expression: "age >= 0" } ])
    end

    it "types a generated column by its type and keeps its expression" do
      age_next = result[:tables]["users"][:columns].find { |c| c[:name] == "age_next" }

      expect(age_next).to include(type: "integer", generated: "age + 1", stored: true)
      expect(result[:generated_columns]).to eq([ { table: "users", column: "age_next", expression: "age + 1", stored: true } ])
    end

    it "names the enum type an enum column uses" do
      expect(result[:tables]["users"][:columns].find { |c| c[:name] == "mood" }).to include(type: "enum", enum_type: "mood")
    end

    it "lists the connection's extensions sorted by name" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_e_posts, force: true)
      allow(connection).to receive(:extensions).and_return(%w[public.hstore pg_catalog.plpgsql pg_trgm])

      expect(introspector.call[:extensions]).to eq(%w[pg_catalog.plpgsql pg_trgm public.hstore])
    ensure
      connection.drop_table(:pa_e_posts, if_exists: true)
    end

    it "lists the connection's enum types sorted by name" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_e_posts, force: true)
      without_partial_double_verification do
        allow(connection).to receive(:enum_types).and_return([ [ "status", %w[on] ], [ "public.mood", %w[happy] ] ])
      end

      expect(introspector.call[:enum_types].map { |e| e[:name] }).to eq(%w[public.mood status])
    ensure
      connection.drop_table(:pa_e_posts, if_exists: true)
    end

    it "reads a booted table's check constraints from the connection" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_c_posts, force: true) { |t| t.string :title }
      connection.add_check_constraint :pa_c_posts, "length(title) > 0", name: "pa_c_title_present"

      expect(introspector.call[:tables]["pa_c_posts"][:check_constraints])
        .to eq([ { name: "pa_c_title_present", expression: "length(title) > 0" } ])
    ensure
      connection.drop_table(:pa_c_posts, if_exists: true)
    end
  end

  describe "a structure.sql that names no table it can read" do
    it "says the file is there rather than missing" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "structure.sql"), "-- nothing yet\n")
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result).not_to have_key(:unavailable)
        expect(result[:total_tables]).to eq(0)
        expect(result[:note]).to include("db/structure.sql")
      end
    end
  end

  describe "a column schema.rb writes with t.column" do
    it "reads it with the type it names" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
            create_table "things", force: :cascade do |t|
              t.column "kind", "enum('a','b')"
            end
          end
        RUBY
        things = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables]["things"]

        expect(things[:columns].map { |c| [ c[:name], c[:type] ] }).to eq([ %w[id bigint], [ "kind", "enum('a','b')" ] ])
        expect(things).not_to have_key(:unread_calls)
      end
    end
  end

  describe "a schema.rb dumped with more than one schema" do
    around do |example|
      RailsAiContext.tier = :static
      example.run
    ensure
      RailsAiContext.tier = nil
    end

    it "names a table in public by its bare name, as the app sees it" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
            create_schema "other"
            create_enum "public.mood", ["happy", "sad"]
            create_table "other.widgets", force: :cascade do |t|
              t.string "n"
            end
            create_table "public.posts", force: :cascade do |t|
              t.bigint "user_id"
              t.enum "mood", enum_type: "public.mood"
            end
            create_table "public.users", force: :cascade do |t|
              t.string "email", null: false
            end
            add_index "public.posts", ["user_id"], name: "idx_posts_user"
            add_foreign_key "public.posts", "public.users"
          end
        RUBY
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:tables].keys).to eq(%w[posts users])
        expect(result.keys).not_to include(:qualified_tables)
        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).qualified_table("other.widgets").last[:columns].map { |c| c[:name] }).to eq(%w[id n])
        expect(result[:tables]["users"][:columns].map { |c| c[:name] }).to eq(%w[id email])
        expect(result[:tables]["posts"][:indexes].map { |i| i[:name] }).to eq(%w[idx_posts_user])
        expect(result[:tables]["posts"][:foreign_keys]).to eq([ { from_table: "posts", to_table: "users", column: "user_id", primary_key: "id" } ])
        expect(result[:enum_types]).to eq([ { name: "mood", values: %w[happy sad] } ])
        expect(result[:tables]["posts"][:columns].find { |c| c[:name] == "mood" }).to include(enum_type: "mood")
      end
    end
  end

  describe "views, virtual tables and a table the dumper could not write" do
    def static_of(file, content)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", file), content)
        described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
      end
    end

    it "lists scenic's views from schema.rb with their SQL" do
      tables = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000002) do
          create_table "users", force: :cascade do |t|
            t.string "email", null: false
          end

          create_view "active_users", sql_definition: <<-SQL
              SELECT users.id, users.email FROM users WHERE users.active;
          SQL
          create_view "user_stats", materialized: true, sql_definition: <<-SQL
              SELECT count(*) AS total FROM users;
          SQL
        end
      RUBY

      expect(tables.keys).to eq(%w[users active_users user_stats])
      expect(tables["active_users"]).to include(kind: "view", sql: "SELECT users.id, users.email FROM users WHERE users.active;", columns: [])
      expect(tables["user_stats"]).to include(kind: "materialized_view", sql: "SELECT count(*) AS total FROM users;")
    end

    def view_with_index_dumps
      rb = static_of("schema.rb", <<~RUBY)
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000002) do
          create_table "users", force: :cascade do |t|
            t.string "email", null: false
          end

          create_view "user_stats", materialized: true, sql_definition: <<-SQL
              SELECT email, count(*) AS total FROM users GROUP BY email;
          SQL
          add_index "user_stats", ["email"], name: "index_user_stats_on_email", unique: true
        end
      RUBY
      sql = static_of("structure.sql", <<~SQL)
        CREATE TABLE public.users (
            id bigint NOT NULL,
            email character varying
        );
        CREATE MATERIALIZED VIEW public.user_stats AS
         SELECT email, count(*) AS total
           FROM public.users
          GROUP BY email
          WITH NO DATA;
        CREATE UNIQUE INDEX index_user_stats_on_email ON public.user_stats USING btree (email);
      SQL

      [ rb, sql ]
    end

    it "counts a view apart from the tables" do
      expect(view_with_index_dumps.map { |result| result[:total_tables] }).to eq([ 1, 1 ])
    end

    it "keeps the indexes declared on a materialized view" do
      view_with_index_dumps.each do |result|
        expect(result[:tables]["user_stats"][:indexes]).to eq([ { name: "index_user_stats_on_email", columns: [ "email" ], unique: true } ])
      end
    end

    it "lists a SQLite virtual table from schema.rb with its columns" do
      tables = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_table "docs", force: :cascade do |t|
            t.string "title"
          end
          create_virtual_table "docs_fts", "fts5", ["title", "body", "tokenize='porter'"]
        end
      RUBY

      expect(tables["docs_fts"]).to include(kind: "virtual_table", module: "fts5", columns: [ { name: "title" }, { name: "body" } ])
    end

    it "lists a virtual table's columns from a dump whatever way they are quoted" do
      arguments = [ %q("ti""tle"), %q("my, body"), "plain", "body2 UNINDEXED", "`bt`", "[br ack]", %q('sq''x'), %q("q" UNINDEXED), %q(tokenize="porter unicode61") ]
      expected = [ "ti\"tle", "my, body", "plain", "body2", "bt", "br ack", "sq'x", "q" ]

      sql = static_of("structure.sql", %(CREATE TABLE "docs" ("id" integer);\nCREATE VIRTUAL TABLE docs_fts USING fts5(#{arguments.join(", ")});\n))[:tables]
      rb = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_virtual_table "docs_fts", "fts5", #{arguments.inspect}
        end
      RUBY

      expect(sql["docs_fts"][:columns].map { |c| c[:name] }).to eq(expected)
      expect(rb["docs_fts"][:columns].map { |c| c[:name] }).to eq(expected)
    end

    it "keeps precision: nil on a datetime schema.rb writes it for, and a precision it gives" do
      tables = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_table "docs", force: :cascade do |t|
            t.datetime "bare"
            t.datetime "none", precision: nil
            t.datetime "fine", precision: 3
            t.time "clock", precision: nil
            t.timestamps precision: nil
          end
        end
      RUBY

      precisions = tables["docs"][:columns].to_h { |c| [ c[:name], c.key?(:precision) ? c[:precision] : :default ] }
      expect(precisions).to eq("id" => :default, "bare" => :default, "none" => nil, "fine" => 3, "clock" => :default, "created_at" => nil, "updated_at" => nil)
    end

    # ActiveRecord::Schema[x.y].define runs Compatibility::V<x_y> like a migration (activerecord 7.0.10 to 8.1.4, live).
    it "reads a datetime a schema.rb of Rails 6.1 or older writes with no precision as nil, and timestamps of 5.2 or older" do
      schema = lambda do |stamp|
        static_of("schema.rb", "ActiveRecord::Schema[#{stamp}].define(version: 1) do\n  create_table \"docs\", force: :cascade do |t|\n    " \
                               "t.datetime \"at\"\n    t.datetime \"fine\", precision: 6\n    t.timestamps\n  end\nend\n")[:tables]["docs"][:columns]
          .to_h { |c| [ c[:name], c.key?(:precision) ? c[:precision] : :default ] }.slice("at", "fine", "created_at")
      end

      expect(schema.("5.2")).to eq("at" => nil, "fine" => :default, "created_at" => nil)
      expect(schema.("6.1")).to eq("at" => nil, "fine" => :default, "created_at" => :default)
      expect(schema.("7.0")).to eq("at" => :default, "fine" => :default, "created_at" => :default)
    end

    it "keys a table with an odd name by that name on structure.sql, schema.rb and the replay alike" do
      sql = %(CREATE TABLE public."my-table" (id bigint NOT NULL);\nCREATE TABLE public."my table" (id bigint NOT NULL);\nCREATE TABLE public."q""t" (id bigint NOT NULL);\n)
      rb = %(ActiveRecord::Schema[7.0].define(version: 1) do\n  create_table "my-table" do |t|\n  end\n  create_table "my table" do |t|\n  end\n  create_table "q\\"t" do |t|\n  end\nend\n)
      replay = %(class M < ActiveRecord::Migration[7.0]\n  def change\n    create_table "my-table"\n    create_table "my table"\n    create_table 'q"t'\n  end\nend\n)
      keys = lambda do |files|
        Dir.mktmpdir do |dir|
          write_files(dir, files.merge("config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  database: app\n"))
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tables].keys.sort
        end
      end
      expected = [ "my table", "my-table", 'q"t' ]

      expect(keys.("db/structure.sql" => sql)).to eq(expected)
      expect(keys.("db/schema.rb" => rb)).to eq(expected)
      expect(keys.("db/migrate/20240101000000_m.rb" => replay)).to eq(expected)
    end

    it "marks a static read of an app that sets SchemaDumper.fk_ignore_pattern, which only a boot can apply" do
      sql = "CREATE TABLE public.users (id bigint NOT NULL);\n"
      read = lambda do |files|
        Dir.mktmpdir do |dir|
          write_files(dir, { "db/structure.sql" => sql, "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  database: app\n" }.merge(files))
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        end
      end

      expect(read.("config/initializers/d.rb" => "ActiveRecord::SchemaDumper.fk_ignore_pattern = /\\Atmp_/\n")).to include(fk_ignore_pattern_unread: true)
      expect(read.({})).not_to have_key(:fk_ignore_pattern_unread)
    end

    # Live on PostgreSQL 16: the dumper leaves a name of fk_rails_ and ten hex digits out, whatever column it hashed.
    it "leaves out a structure.sql foreign key name the dumper hides, though it no longer hashes to the column" do
      sql = <<~SQL
        CREATE TABLE public.users (id bigint NOT NULL);
        CREATE TABLE public.posts (id bigint NOT NULL, writer_id bigint, editor_id bigint);
        ALTER TABLE ONLY public.posts ADD CONSTRAINT fk_rails_f868b47f6a FOREIGN KEY (writer_id) REFERENCES public.users(id);
        ALTER TABLE ONLY public.posts ADD CONSTRAINT my_editor_fk FOREIGN KEY (editor_id) REFERENCES public.users(id);
      SQL

      keys = static_of("structure.sql", sql)[:tables]["posts"][:foreign_keys].to_h { |fk| [ fk[:column], fk[:name] ] }

      expect(keys).to eq("writer_id" => nil, "editor_id" => "my_editor_fk")
      expect(static_of("structure.sql", sql)[:tables]["posts"][:foreign_keys].first).to include(actual_name: "fk_rails_f868b47f6a")
    end

    it "lists a table the dumper could not describe, with its reason" do
      tables = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[7.0].define(version: 2026_01_01_000001) do
          create_table "docs", force: :cascade do |t|
            t.string "title"
          end

        # Could not dump table "boxes" because of following StandardError
        #   Unknown type 'virtual' for column 'area'

        end
      RUBY

      expect(tables["boxes"]).to include(columns: [], not_dumped: "StandardError: Unknown type 'virtual' for column 'area'")
    end

    it "reads views and virtual tables from structure.sql" do
      tables = static_of("structure.sql", <<~SQL)[:tables]
        CREATE TABLE IF NOT EXISTS "users" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "active" boolean);
        CREATE VIEW active_users AS SELECT id FROM users WHERE active;
        CREATE VIRTUAL TABLE docs_fts USING fts5 (title, body)
        /* docs_fts(title,body) */;
        CREATE TABLE IF NOT EXISTS 'docs_fts_data'(id INTEGER PRIMARY KEY, block BLOB);
      SQL

      expect(tables.keys).to eq(%w[users active_users docs_fts])
      expect(tables["active_users"]).to include(kind: "view", sql: "SELECT id FROM users WHERE active")
      expect(tables["docs_fts"]).to include(kind: "virtual_table", module: "fts5", columns: [ { name: "title" }, { name: "body" } ])
    end

    it "reads a PostgreSQL materialized view from structure.sql" do
      tables = static_of("structure.sql", <<~SQL)[:tables]
        CREATE TABLE public.users (
            id bigint NOT NULL
        );
        CREATE MATERIALIZED VIEW public.user_stats AS
         SELECT count(*) AS total
           FROM public.users
          WITH NO DATA;
      SQL

      expect(tables["user_stats"]).to include(kind: "materialized_view", sql: "SELECT count(*) AS total\n   FROM public.users")
    end

    describe "extension names against the connection's current schema" do
      around do |example|
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = nil
      end

      let(:dump) do
        <<~SQL
          CREATE SCHEMA app;
          CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA app;
          CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
          CREATE TABLE public.users (
              id bigint NOT NULL
          );
        SQL
      end

      def extensions_with(database_yml: nil, rails: nil)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "db", "structure.sql"), dump)
          File.write(File.join(dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n#{database_yml}") if database_yml
          if rails
            File.write(File.join(dir, "Gemfile"), "gem \"rails\"\n")
            File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (#{rails})\n\nDEPENDENCIES\n  rails\n")
          end
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:extensions]
        end
      end

      it "names an extension in the first search path schema bare" do
        expect(extensions_with(database_yml: "  adapter: postgresql\n  schema_search_path: \"app,public\"\n"))
          .to eq(%w[pg_catalog.plpgsql pg_trgm public.hstore])
      end

      it "reads the search path of the primary database in a multi-database config" do
        yml = "  primary:\n    adapter: postgresql\n    schema_search_path: \" App , public\"\n  cache:\n    adapter: postgresql\n"
        expect(extensions_with(database_yml: yml)).to eq(%w[pg_catalog.plpgsql pg_trgm public.hstore])
      end

      it "takes public as the current schema with no search path" do
        expect(extensions_with(database_yml: "  adapter: postgresql\n")).to eq(%w[app.pg_trgm hstore pg_catalog.plpgsql])
      end

      it "takes public as the current schema when the path starts with $user" do
        expect(extensions_with(database_yml: "  adapter: postgresql\n  schema_search_path: '\"$user\", public'\n"))
          .to eq(%w[app.pg_trgm hstore pg_catalog.plpgsql])
      end

      it "names every extension bare before Rails 8.0, whose connection reads extname alone" do
        expect(extensions_with(database_yml: "  adapter: postgresql\n", rails: "7.2.2")).to eq(%w[hstore pg_trgm plpgsql])
      end
    end

    it "lists a schema.rb's extensions sorted by name" do
      result = static_of("schema.rb", <<~RUBY)
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          enable_extension "public.hstore"
          enable_extension "pg_trgm"

          create_table "users", force: :cascade do |t|
          end
        end
      RUBY

      expect(result[:extensions]).to eq(%w[pg_trgm public.hstore])
    end

    describe "plpgsql, which pg_dump leaves out" do
      around do |example|
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = nil
      end

      def extensions_of(dump, rails: nil)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          File.write(File.join(dir, "db", "structure.sql"), dump)
          if rails
            File.write(File.join(dir, "Gemfile"), "gem \"rails\"\n")
            File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (#{rails})\n\nDEPENDENCIES\n  rails\n")
          end
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:extensions]
        end
      end

      let(:dump) { "SET search_path = '';\nCREATE TABLE public.users (\n    id bigint NOT NULL\n);\n" }

      it "names plpgsql in pg_catalog, as a Rails 8 connection lists it" do
        expect(extensions_of(dump)).to eq(%w[pg_catalog.plpgsql])
      end

      it "names plpgsql bare before Rails 8.0" do
        expect(extensions_of(dump, rails: "7.2.2")).to eq(%w[plpgsql])
      end

      let(:three_schemas) do
        <<~SQL
          CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
          CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;
          CREATE EXTENSION pg_trgm;
          CREATE TABLE public.users (
              id bigint NOT NULL
          );
        SQL
      end

      it "names the extensions a structure.sql dump creates as a Rails 8 connection names them" do
        expect(extensions_of(three_schemas, rails: "8.1.4")).to eq(%w[extensions.uuid-ossp hstore pg_catalog.plpgsql pg_trgm])
      end

      it "names the same extensions bare as a Rails 7 connection names them" do
        expect(extensions_of(three_schemas, rails: "7.1.6")).to eq(%w[hstore pg_trgm plpgsql uuid-ossp])
      end

      it "leaves plpgsql out when the dump drops it" do
        expect(extensions_of("DROP EXTENSION plpgsql;\n#{dump}")).to be_nil
      end

      it "names plpgsql once when an older pg_dump writes it" do
        expect(extensions_of("CREATE EXTENSION IF NOT EXISTS plpgsql WITH SCHEMA pg_catalog;\n#{dump}")).to eq(%w[pg_catalog.plpgsql])
      end

      it "adds nothing to a dump from another database" do
        expect(extensions_of("CREATE TABLE IF NOT EXISTS \"users\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL);\n")).to be_nil
      end
    end

    describe "enum type names against the search path" do
      around do |example|
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = nil
      end

      def enums_of(file, content, database_yml, rails: nil)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "db", file), content)
          File.write(File.join(dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n#{database_yml}")
          if rails
            File.write(File.join(dir, "Gemfile"), "gem \"rails\"\n")
            File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (#{rails})\n\nDEPENDENCIES\n  rails\n")
          end
          result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
          columns = result[:tables].values.flat_map { |t| t[:columns] }.select { |c| c[:type] == "enum" }
          [ result[:enum_types].map { |e| e[:name] }, columns.to_h { |c| [ c[:name], c[:enum_type] ] } ]
        end
      end

      let(:structure) do
        <<~SQL
          CREATE SCHEMA app;
          CREATE SCHEMA audit;
          CREATE TYPE app.status AS ENUM ('on', 'off');
          CREATE TYPE public.mood AS ENUM ('happy', 'sad');
          CREATE TYPE public.status AS ENUM ('x');
          CREATE TYPE audit.level AS ENUM ('low');
          CREATE TABLE public.widgets (
              id bigint NOT NULL,
              status app.status,
              mood public.mood,
              pstatus public.status,
              level audit.level
          );
        SQL
      end

      it "lists a structure.sql's enums on the search path, bare in the current schema, and names a column's by visibility" do
        list, columns = enums_of("structure.sql", structure, "  schema_search_path: \"app,public\"\n")

        expect(list).to eq(%w[public.mood public.status status])
        expect(columns).to eq("status" => "status", "mood" => "mood", "pstatus" => "public.status", "level" => "audit.level")
      end

      it "pairs each enum column with the type the search path resolves it to, in the table's Enum types" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "db", "structure.sql"), structure)
          File.write(File.join(dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  schema_search_path: \"app,public\"\n")
          schema = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
          RailsAiContext::Tools::GetSchema.reset_cache!
          allow(RailsAiContext::Tools::GetSchema).to receive(:cached_context).and_return({ schema: schema, models: {} })
          text = RailsAiContext::Tools::GetSchema.call(table: "widgets").content.first[:text]

          expect(text[/### Enum types\n(?:- .*\n?)*/].lines.drop(1).map(&:strip))
            .to eq([ "- `public.mood`: happy, sad", "- `public.status`: x", "- `status`: on, off" ])
        end
      end

      it "lists only public's enums bare with no search path" do
        list, columns = enums_of("structure.sql", structure, "")

        expect(list).to eq(%w[mood status])
        expect(columns).to eq("status" => "app.status", "mood" => "mood", "pstatus" => "status", "level" => "audit.level")
      end

      it "lists every enum bare before Rails 7.1, whose connection reads typname alone" do
        dump = "CREATE SCHEMA app;\nCREATE TYPE app.status AS ENUM ('on');\nCREATE TYPE public.mood AS ENUM ('happy');\n" \
               "CREATE TABLE public.widgets (\n    id bigint NOT NULL,\n    mood public.mood\n);\n"
        list, = enums_of("structure.sql", dump, "", rails: "7.0.8")

        expect(list).to eq(%w[mood status])
      end

      it "names a schema.rb's enums the same way" do
        rb = <<~RUBY
          ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
            create_schema "app"

            create_enum "app.status", ["on", "off"]
            create_enum "public.mood", ["happy", "sad"]
            create_enum "public.status", ["x"]

            create_table "public.widgets", force: :cascade do |t|
              t.enum "status", enum_type: "app.status"
              t.enum "mood", enum_type: "public.mood"
              t.enum "pstatus", enum_type: "public.status"
            end
          end
        RUBY
        list, columns = enums_of("schema.rb", rb, "  schema_search_path: \"app,public\"\n")

        expect(list).to eq(%w[public.mood public.status status])
        expect(columns).to eq("status" => "status", "mood" => "mood", "pstatus" => "public.status")
      end
    end

    describe "tables outside the search path" do
      around do |example|
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = nil
      end

      after { FileUtils.rm_rf(@dir) if @dir }

      # The app stays on disk: a table outside the search path is read from the dump when asked for.
      def schema_of(file, content)
        @dir = Dir.mktmpdir
        FileUtils.mkdir_p(File.join(@dir, "db"))
        FileUtils.mkdir_p(File.join(@dir, "config"))
        File.write(File.join(@dir, "db", file), content)
        File.write(File.join(@dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  schema_search_path: \"app,public\"\n")
        described_class.new(RailsAiContext::StaticApp.new(@dir)).static_call
      end

      def answers(schema)
        RailsAiContext::Tools::GetSchema.reset_cache!
        RailsAiContext::Tools::GetModelDetails.reset_cache!
        models = { "AuditEvent" => { table_name: "audit.events", associations: [], validations: [] } }
        allow(RailsAiContext::Tools::GetSchema).to receive(:cached_context).and_return({ schema: schema, models: models })
        allow(RailsAiContext::Tools::GetModelDetails).to receive(:cached_context).and_return({ schema: schema, models: models })
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@dir))
        [ RailsAiContext::Tools::GetSchema.call(table: "audit.events").content.first[:text],
          RailsAiContext::Tools::GetModelDetails.call(model: "AuditEvent").content.first[:text] ]
      end

      shared_examples "a table outside the search path" do
        it "leaves it out of the table list and the count" do
          expect(schema[:tables].keys).to contain_exactly("notes")
          expect(schema[:total_tables]).to eq(1)
        end

        it "still finds it by its qualified name, for the schema tool and a model's columns" do
          table, model = answers(schema)

          expect(table).to include("kind")
          expect(model).to include("kind")
        end
      end

      context "from structure.sql" do
        let(:schema) do
          schema_of("structure.sql", <<~SQL)
            CREATE SCHEMA app;
            CREATE SCHEMA audit;
            CREATE TABLE public.notes (
                id bigint NOT NULL
            );
            CREATE TABLE audit.events (
                id bigint NOT NULL,
                kind text
            );
          SQL
        end

        it_behaves_like "a table outside the search path"
      end

      context "from a schema.rb holding only the search path schemas" do
        let(:schema) do
          schema_of("schema.rb", <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
              create_schema "app"

              create_table "public.notes", force: :cascade do |t|
              end
            end
          RUBY
        end

        it "says why a table in another schema is missing, for the schema tool and a model" do
          table, model = answers(schema)
          why = "If schema 'audit' exists, db/schema.rb leaves it out: Rails 8.1 dumps only the search path schemas there by default"

          expect(table).to include("Table 'audit.events' not found.", why, "config.active_record.dump_schemas = :all")
          expect(model).to include(why)
        end
      end

      context "from a schema.rb that dumps other schemas too" do
        let(:schema) do
          schema_of("schema.rb", <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
              create_schema "app"
              create_schema "billing"

              create_table "public.notes", force: :cascade do |t|
              end
            end
          RUBY
        end

        it "says only that the table is not found" do
          table, model = answers(schema)

          expect(table).to include("Table 'audit.events' not found")
          expect(table).not_to include("dump_schemas")
          expect(model).not_to include("dump_schemas")
        end
      end

      context "from schema.rb" do
        let(:schema) do
          schema_of("schema.rb", <<~RUBY)
            ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
              create_schema "app"
              create_schema "audit"

              create_table "audit.events", force: :cascade do |t|
                t.text "kind"
              end

              create_table "public.notes", force: :cascade do |t|
              end
            end
          RUBY
        end

        it_behaves_like "a table outside the search path"
      end
    end

    describe "tables in the schemas on the search path" do
      around do |example|
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = nil
      end

      def static_with(file, content, database_yml)
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "db"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "db", file), content)
          File.write(File.join(dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n#{database_yml}")
          described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        end
      end

      let(:structure) do
        <<~SQL
          CREATE SCHEMA app;
          CREATE SCHEMA audit;
          CREATE TABLE app.widgets (
              id bigint NOT NULL,
              owner_id bigint
          );
          CREATE TABLE app.users (
              id bigint NOT NULL,
              tenant_column text
          );
          CREATE TABLE public.users (
              id bigint NOT NULL,
              shared_column text
          );
          CREATE TABLE public.notes (
              id bigint NOT NULL
          );
          CREATE TABLE audit.events (
              id bigint NOT NULL
          );
          ALTER TABLE ONLY app.widgets
              ADD CONSTRAINT fk_owner FOREIGN KEY (owner_id) REFERENCES app.users(id);
        SQL
      end

      it "names a structure.sql table in any search path schema bare, the first schema winning a shared name" do
        tables = static_with("structure.sql", structure, "  schema_search_path: \"app,public\"\n")[:tables]

        expect(tables.keys).to contain_exactly("widgets", "users", "notes")
        expect(tables["users"][:columns].map { |c| c[:name] }).to eq(%w[id tenant_column])
        expect(tables["widgets"][:foreign_keys].first).to include(to_table: "users")
      end

      it "keeps today's tables with no search path" do
        tables = static_with("structure.sql", structure, "")[:tables]

        expect(tables.keys).to contain_exactly("users", "notes")
        expect(tables["users"][:columns].map { |c| c[:name] }).to eq(%w[id shared_column])
      end

      it "reads $user as the configured username when the dump creates that schema" do
        tables = static_with("structure.sql", structure, "  username: audit\n")[:tables]

        expect(tables.keys).to contain_exactly("users", "notes", "events")
      end

      it "reads $user from DATABASE_URL when database.yml names no username" do
        original = ENV["DATABASE_URL"]
        ENV["DATABASE_URL"] = "postgres://audit:secret@localhost/app_db"
        tables = static_with("structure.sql", structure, "")[:tables]

        expect(tables.keys).to contain_exactly("users", "notes", "events")
      ensure
        ENV["DATABASE_URL"] = original
      end

      it "takes the entry's url user over its username, as Rails merges the url over the hash" do
        tables = static_with("structure.sql", structure, "  username: postgres\n  url: postgres://audit@localhost/app_db\n")[:tables]

        expect(tables.keys).to contain_exactly("users", "notes", "events")
      end

      it "reads schema_search_path from the url's query" do
        tables = static_with("structure.sql", structure, "  url: postgres://localhost/app_db?schema_search_path=app,public\n")[:tables]

        expect(tables.keys).to contain_exactly("widgets", "users", "notes")
      end

      it "skips $user when the dump creates no schema by the username" do
        tables = static_with("structure.sql", structure, "  username: postgres\n")[:tables]

        expect(tables.keys).to contain_exactly("users", "notes")
      end

      it "names a schema.rb table in any search path schema bare, the first schema winning a shared name" do
        rb = <<~RUBY
          ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
            create_schema "app"

            create_table "app.users", force: :cascade do |t|
              t.string "tenant_column"
            end

            create_table "app.widgets", force: :cascade do |t|
              t.bigint "owner_id"
            end

            create_table "public.notes", force: :cascade do |t|
            end

            create_table "public.users", force: :cascade do |t|
              t.string "shared_column"
            end

            add_foreign_key "app.widgets", "app.users", column: "owner_id"
          end
        RUBY
        tables = static_with("schema.rb", rb, "  schema_search_path: \"app,public\"\n")[:tables]

        expect(tables.keys).to contain_exactly("users", "widgets", "notes")
        expect(tables["users"][:columns].map { |c| c[:name] }).to eq(%w[id tenant_column])
        expect(tables["widgets"][:foreign_keys].first).to include(to_table: "users")
      end
    end

    it "skips a view or virtual table it cannot read instead of failing" do
      rb = static_of("schema.rb", <<~RUBY)[:tables]
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_table "docs", force: :cascade do |t|
            t.string "title"
          end
          create_view view_name, sql_definition: sql
          create_view "bare"
          create_virtual_table "loose", "fts5"
        end
      RUBY
      sql = static_of("structure.sql", <<~SQL)[:tables]
        CREATE TABLE "docs" ("id" integer PRIMARY KEY);
        CREATE VIRTUAL TABLE plain USING rtree;
        CREATE VIEW broken
      SQL

      expect(rb.keys).to eq(%w[docs bare loose])
      expect(rb["bare"]).to eq(kind: "view", columns: [], indexes: [], foreign_keys: [])
      expect(rb["loose"][:columns]).to eq([])
      expect(sql.keys).to eq(%w[docs plain])
    end

    # SQLite's PRAGMA table_info lists these columns: a quoted name may hold a quote, a space or a comma, and may be
    # written in double quotes, backticks, single quotes or brackets; UNINDEXED follows a bare or quoted name.
    it "lists a SQLite virtual table's columns whatever way they are quoted" do
      connection = ActiveRecord::Base.connection
      connection.execute(%q(CREATE VIRTUAL TABLE fts_quoted USING fts5("ti""tle", "my, body", plain, body2 UNINDEXED, `bt`, [br ack], 'sq''x', "q" UNINDEXED, tokenize="porter unicode61")))
      listed = connection.select_rows("PRAGMA table_info(fts_quoted)").map { |row| row[1] }

      tables = introspector.send(:add_live_relations, {})

      expect(tables["fts_quoted"][:columns].map { |c| c[:name] }).to eq(listed)
      expect(listed).to eq([ "ti\"tle", "my, body", "plain", "body2", "bt", "br ack", "sq'x", "q" ])
    ensure
      connection.execute("DROP TABLE IF EXISTS fts_quoted")
    end

    # SQLite reads a bare datetime with no precision and datetime(6) with 6; schema.rb writes the first as precision: nil.
    it "reads a booted datetime with no precision as precision: nil and one with 6 as the default" do
      connection = ActiveRecord::Base.connection
      connection.execute("CREATE TABLE prec_probe (a datetime, b datetime(6), c datetime(3), d time)")
      allow(introspector).to receive(:connection).and_return(connection)

      precisions = introspector.send(:extract_columns, "prec_probe").to_h { |c| [ c[:name], c.key?(:precision) ? c[:precision] : :default ] }

      expect(precisions).to eq("a" => nil, "b" => :default, "c" => 3, "d" => :default)
    ensure
      connection.execute("DROP TABLE IF EXISTS prec_probe")
    end

    # Live on PostgreSQL 16 with activerecord 7.0.10 and 8.1.4: select_value of current_schemas(false) is the array's text,
    # {"my \"s","a,b","back\\slash",public}, while the unnested rows are the names.
    it "reads the search path of a connection whose schema names hold a comma, a quote and a backslash" do
      connection = double("pg")
      allow(connection).to receive(:select_values).with(/unnest\(current_schemas\(false\)\)/).and_return([ 'my "s', "a,b", "back\\slash", "public" ])
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.send(:live_search_path)).to eq([ 'my "s', "a,b", "back\\slash", "public" ])
    end

    it "tells PostgreSQL's materialized views apart and leaves out an extension's views" do
      connection = double("pg", views: %w[user_stats geometry_columns], columns: [], indexes: [], native_database_types: {})
      allow(connection).to receive(:select_rows).and_return([ [ "user_stats", "m", false ], [ "geometry_columns", "v", true ] ])
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      tables = introspector.send(:add_live_relations, {})
      expect(tables.keys).to eq(%w[user_stats])
      expect(tables["user_stats"]).to include(kind: "materialized_view")
    end

    it "reads the indexes on a booted materialized view" do
      index = ActiveRecord::ConnectionAdapters::IndexDefinition.new("user_stats", "index_user_stats_on_email", true, [ "email" ])
      connection = double("pg", views: %w[user_stats], columns: [], native_database_types: {})
      allow(connection).to receive(:select_rows).and_return([ [ "user_stats", "m", false ] ])
      allow(connection).to receive(:indexes).with("user_stats").and_return([ index ])
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.send(:add_live_relations, {})["user_stats"][:indexes])
        .to eq([ { name: "index_user_stats_on_email", columns: [ "email" ], unique: true } ])
    end

    it "lists a booted view with the connection's columns and the dump's SQL" do
      connection = ActiveRecord::Base.connection
      connection.create_table(:pa_v_users, force: true) { |t| t.string :email }
      connection.execute("CREATE VIEW pa_v_active AS SELECT id, email FROM pa_v_users")
      connection.execute("CREATE VIRTUAL TABLE pa_v_fts USING fts5 (title, body)")

      tables = introspector.call[:tables]
      expect(tables["pa_v_active"]).to include(kind: "view")
      expect(tables["pa_v_active"][:columns].map { |c| c[:name] }).to eq(%w[id email])
      expect(tables["pa_v_fts"]).to include(kind: "virtual_table", module: "fts5", columns: [ { name: "title" }, { name: "body" } ])
      expect(tables.keys.grep(/\Apa_v_fts_/)).to eq([])
    ensure
      connection.execute("DROP VIEW IF EXISTS pa_v_active")
      connection.execute("DROP TABLE IF EXISTS pa_v_fts")
      connection.drop_table(:pa_v_users, if_exists: true)
    end

    it "reads a booted view's SQL and a generated column's expression from structure.sql" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "config/application.rb"), "class App < Rails::Application\n  config.active_record.schema_format = :sql\nend\n")
        File.write(File.join(dir, "db/structure.sql"), <<~SQL)
          CREATE TABLE pa_s_users (id integer PRIMARY KEY, name varchar, upper_name varchar GENERATED ALWAYS AS (upper(name)) VIRTUAL);
          CREATE VIEW pa_s_active AS SELECT id, name FROM pa_s_users;
        SQL
        booted = described_class.new(double("app", root: Pathname.new(dir)))
        connection = double("mysql", views: %w[pa_s_active], columns: [])
        allow(booted).to receive_messages(connection: connection, adapter_name: "Mysql2")

        expect(booted.send(:add_live_relations, {})["pa_s_active"]).to include(sql: "SELECT id, name FROM pa_s_users")
        expect(booted.send(:declared_generated, "pa_s_users", "upper_name")).to eq("upper(name)")
      end
    end
  end

  describe "the dump file the app configures" do
    def static_with(files)
      Dir.mktmpdir do |dir|
        write_files(dir, files)
        yield described_class.new(RailsAiContext::StaticApp.new(dir)).static_call, dir
      end
    end

    let(:one_table_rb) do
      ->(name) { "ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do\n  create_table \"#{name}\" do |t|\n    t.string \"x\"\n  end\nend\n" }
    end
    let(:migration) { { "db/migrate/20260101000000_create_notes.rb" => "class CreateNotes < ActiveRecord::Migration[8.1]\n  def change\n    create_table :notes\n  end\nend\n" } }

    it "reads the file database.yml names with schema_dump" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  database: storage/development.sqlite3\n  schema_dump: schema_sqlite.rb\n",
                "db/schema_sqlite.rb" => one_table_rb.call("widgets") }.merge(migration)
      static_with(files) do |result, dir|
        expect(result[:tables].keys).to eq(%w[widgets])
        expect(result[:note]).to start_with("Parsed from db/schema_sqlite.rb")
        expect(RailsAiContext::Introspectors::SchemaReader.for(dir).tables.keys).to eq(%w[widgets])
      end
    end

    it "names the configured dump when neither it nor a migration exists" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: main_schema.rb\n" }
      static_with(files) { |result, _| expect(result[:unavailable]).to eq("No db/main_schema.rb or migrations found") }
      static_with(files.merge("db/queue_schema.rb" => one_table_rb.call("jobs"))) do |result, _|
        expect(result[:note]).to eq("The primary database has no tables yet: no db/main_schema.rb or migrations found.")
      end
    end

    it "reads the dump on disk in both tiers when the configured one is missing" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: main_schema.rb\n",
                "db/schema.rb" => one_table_rb.call("widgets") }
      static_with(files) do |result, dir|
        expect(result[:tables].keys).to eq(%w[widgets])
        booted = described_class.new(double("app", root: Pathname.new(dir)))
        expect(booted.send(:schema_reader).tables.keys).to eq(%w[widgets])
        expect(booted.send(:declared_dump).tables.keys).to eq(%w[widgets])
      end
    end

    it "compares a configured dump against db/migrate, the primary database's migrations" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: schema_sqlite.rb\n",
                "db/schema_sqlite.rb" => one_table_rb.call("widgets").sub("2026_01_01_000001", "2025_01_01_000000") }.merge(migration)
      static_with(files) do |result, _|
        expect(result[:pending_migrations]).to eq([ { version: "20260101000000", name: "CreateNotes" } ])
      end
    end

    it "types a configured primary dump's implicit key by the primary database's adapter" do
      yml = "#{RailsAiContext.environment_name}:\n  primary:\n    adapter: postgresql\n    schema_dump: main.rb\n  queue:\n    adapter: sqlite3\n"
      static_with({ "config/database.yml" => yml, "db/main.rb" => one_table_rb.call("widgets") }) do |result, _|
        expect(result[:tables]["widgets"][:columns].first).to include(name: "id", type: "bigint")
      end
    end

    # ActiveRecord::Base connects to an environment's first database, so that one is the primary.
    it "reads a database named primary that is not its environment's first as another database, typed by its own adapter" do
      yml = "#{RailsAiContext.environment_name}:\n  queue:\n    adapter: sqlite3\n  primary:\n    adapter: postgresql\n    schema_dump: main.rb\n"
      files = { "config/database.yml" => yml, "db/main.rb" => one_table_rb.call("widgets"), "db/schema.rb" => one_table_rb.call("jobs") }
      static_with(files) do |result, _|
        expect(result[:tables]["jobs"][:columns].first).to include(name: "id", type: "integer")
        expect(result[:secondary_databases]["primary"][:tables]["widgets"][:columns].first).to include(name: "id", type: "bigint")
      end
    end

    it "reads structure.sql first when the app sets schema_format = :sql" do
      files = { "config/application.rb" => "module App\n  class Application < Rails::Application\n    # config.active_record.schema_format = :ruby\n    config.active_record.schema_format = :sql\n  end\nend\n",
                "db/schema.rb" => one_table_rb.call("stale_things"),
                "db/structure.sql" => "CREATE TABLE \"fresh_things\" (\"id\" integer PRIMARY KEY);\n" }
      static_with(files) do |result, dir|
        expect(result[:tables].keys).to eq(%w[fresh_things])
        expect(RailsAiContext::Introspectors::SchemaReader.for(dir).source).to eq(:structure_sql)
      end
    end

    it "takes schema_format however the environment file or an initializer spells the assignment" do
      dump = { "db/schema.rb" => one_table_rb.call("stale_things"),
               "db/structure.sql" => "CREATE TABLE \"fresh_things\" (\"id\" integer PRIMARY KEY);\n" }
      [ { "config/environments/#{RailsAiContext.environment_name}.rb" => "Rails.application.config.active_record.schema_format = :sql\n" },
        { "config/initializers/ar.rb" => "Rails.application.configure do\n  config.active_record.schema_format = :sql\nend\n" },
        { "config/initializers/ar.rb" => "ActiveRecord.schema_format = :sql\n" } ].each do |config|
        static_with(dump.merge(config)) { |result, _| expect(result[:tables].keys).to eq(%w[fresh_things]), config.inspect }
      end
    end

    def lockfile(activerecord)
      "GEM\n  remote: https://rubygems.org/\n  specs:\n    activerecord (#{activerecord})\n\nDEPENDENCIES\n  activerecord\n"
    end

    it "takes the format database.yml gives the database over the app's" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  primary:\n    adapter: sqlite3\n    schema_format: sql\n    schema_dump: primary.sql\n",
                "db/schema.rb" => one_table_rb.call("stale_things"),
                "db/primary.sql" => "CREATE TABLE \"fresh_things\" (\"id\" integer PRIMARY KEY);\n" }
      static_with(files) { |result, _| expect(result[:tables].keys).to eq(%w[fresh_things]) }
      static_with(files.merge("Gemfile.lock" => lockfile("8.0.3"))) { |result, _| expect(result[:tables].keys).to eq(%w[fresh_things]) }
    end

    it "leaves database.yml's schema_format to Rails versions that read it" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_format: sql\n",
                "Gemfile.lock" => lockfile("8.0.2"),
                "db/schema.rb" => one_table_rb.call("loaded_things"),
                "db/structure.sql" => "CREATE TABLE \"ignored_things\" (\"id\" integer PRIMARY KEY);\n" }
      static_with(files) { |result, _| expect(result[:tables].keys).to eq(%w[loaded_things]) }
    end

    it "names no configured file when schema_dump is false, and an environment file's format wins" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config/environments"))
        File.write(File.join(dir, "config/database.yml"), "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: false\n")
        File.write(File.join(dir, "config/application.rb"), "config.active_record.schema_format = :ruby\n")
        File.write(File.join(dir, "config/environments/#{RailsAiContext.environment_name}.rb"), "config.active_record.schema_format = :sql\n")

        expect(RailsAiContext::Introspectors::SchemaDumpPath.candidates(dir))
          .to eq([ [ :sql, File.join(dir, "db/structure.sql") ], [ :ruby, File.join(dir, "db/schema.rb") ] ])
      end
    end

    it "says the configured dump is too large instead of answering from another file" do
      allow(RailsAiContext.configuration).to receive(:max_schema_file_size).and_return(50)
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: big.rb\n",
                "db/big.rb" => one_table_rb.call("fresh_things"),
                "db/structure.sql" => "CREATE TABLE \"stale\" (\"id\" integer);\n" }
      static_with(files) do |result, dir|
        expect(RailsAiContext::Introspectors::SchemaDumpPath.candidates(dir).first).to eq([ :ruby, File.join(dir, "db/big.rb") ])
        expect(result[:error]).to start_with("db/big.rb too large")
        expect(result[:tables]).to be_nil
      end
    end

    it "falls back to the usual files when the configured name is unusable" do
      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: ../../outside.rb\n  bad: [\n",
                "db/schema.rb" => one_table_rb.call("things") }
      static_with(files) { |result, _| expect(result[:tables].keys).to eq(%w[things]) }

      files = { "config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: sqlite3\n  schema_dump: ../../outside.rb\n",
                "db/schema.rb" => one_table_rb.call("things") }
      static_with(files) { |result, _| expect(result[:tables].keys).to eq(%w[things]) }
    end
  end

  describe "PostgreSQL naming by Rails version" do
    around do |example|
      RailsAiContext.tier = :static
      example.run
    ensure
      RailsAiContext.tier = nil
    end

    def pg_app(files, rails: nil, yml: "  schema_search_path: \"app,public\"\n")
      dir = Dir.mktmpdir
      files.merge("config/database.yml" => "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n#{yml}").each do |file, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), content)
      end
      if rails
        File.write(File.join(dir, "Gemfile"), "gem \"rails\"\n")
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (#{rails})\n\nDEPENDENCIES\n  rails\n")
      end
      dir
    end

    def schema_at(dir)
      described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
    end

    # The schema and model tools over this app, as an MCP call answers them.
    # The context names the database's adapter and keeps the parse under adapter_source (Introspector#resolve_schema_adapter).
    def ask(dir, table: nil, model_table: nil, models: {}, **options)
      schema = schema_at(dir).then { |found| found.merge(adapter: "PostgreSQL", adapter_source: found[:adapter]) }
      models = { "Thing" => { table_name: model_table, associations: [], validations: [] } } if model_table
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(dir))
      [ RailsAiContext::Tools::GetSchema, RailsAiContext::Tools::GetModelDetails ].each do |tool|
        tool.reset_cache!
        allow(tool).to receive(:cached_context).and_return({ schema: schema, models: models })
      end
      return RailsAiContext::Tools::GetModelDetails.call(model: "Thing").content.first[:text] if model_table

      RailsAiContext::Tools::GetSchema.call(table: table, **options).content.first[:text]
    end

    def enum_section(text)
      text[/### Enum types\n(?:- .*\n?)*/].to_s.lines.drop(1).map(&:strip)
    end

    let(:rails72_enums) do
      <<~RUBY
        ActiveRecord::Schema[7.2].define(version: 2026_01_01_000001) do
          create_schema "app"

          create_enum "mood", ["happy", "sad"]
          create_enum "public.mood", ["ok", "meh"]

          create_table "posts", force: :cascade do |t|
            t.enum "mood", enum_type: "public.mood"
            t.enum "feel", enum_type: "mood"
          end
        end
      RUBY
    end

    it "keeps a Rails 7.2 schema.rb's enum names, which the connection itself wrote" do
      dir = pg_app({ "db/schema.rb" => rails72_enums }, rails: "7.2.4")
      schema = schema_at(dir)
      columns = schema[:tables]["posts"][:columns].to_h { |c| [ c[:name], c[:enum_type] ] }

      expect(schema[:enum_types].map { |e| e[:name] }).to eq(%w[mood public.mood])
      expect(columns).to include("mood" => "public.mood", "feel" => "mood")
      expect(enum_section(ask(dir, table: "posts"))).to eq([ "- `mood`: happy, sad", "- `public.mood`: ok, meh" ])
    ensure
      FileUtils.rm_rf(dir)
    end

    it "keeps a Rails 7.2 foreign key to a table the search path hides qualified, as the connection wrote it" do
      dump = rails72_enums.sub(/  create_enum.*?\n\n/m, "").sub("t.enum \"mood\", enum_type: \"public.mood\"", "t.bigint \"user_id\"")
                          .sub(/    t.enum "feel".*\n/, "").sub(/^end\n\z/, "  add_foreign_key \"posts\", \"public.users\"\nend\n")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.2.4")

      expect(schema_at(dir)[:tables]["posts"][:foreign_keys].first).to include(to_table: "public.users")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "reads a Rails 7.2 schema.rb as 7.2 wrote it after the lockfile moves to 8.1" do
      dump = rails72_enums.sub(/^end\n\z/, "  create_table \"users\", force: :cascade do |t|\n  end\nend\n")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "8.1.4")
      columns = schema_at(dir)[:tables]["posts"][:columns].to_h { |c| [ c[:name], c[:enum_type] ] }

      expect(columns).to include("mood" => "public.mood", "feel" => "mood")
      expect(ask(dir, table: "public.users")).to include("Table 'public.users' not found.")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "reads a Rails 8.1 schema.rb as 8.1 wrote it under a 7.2 lockfile" do
      dump = <<~RUBY
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_schema "app"

          create_table "app.users", force: :cascade do |t|
            t.string "tenant_column"
          end

          create_table "public.users", force: :cascade do |t|
            t.string "shared_column"
          end
        end
      RUBY
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.2.4")
      tables = schema_at(dir)[:tables]

      expect(tables.keys).to eq(%w[users])
      expect(tables["users"][:columns].map { |c| c[:name] }).to eq(%w[id tenant_column])
    ensure
      FileUtils.rm_rf(dir)
    end

    it "reads the Rails version off the dump's stamp when no lockfile names it" do
      dir = pg_app({ "db/schema.rb" => rails72_enums })
      columns = schema_at(dir)[:tables]["posts"][:columns].to_h { |c| [ c[:name], c[:enum_type] ] }

      expect(columns).to include("mood" => "public.mood", "feel" => "mood")
    ensure
      FileUtils.rm_rf(dir)
    end

    let(:public_only) do
      <<~RUBY
        ActiveRecord::Schema[8.0].define(version: 2026_01_01_000001) do
          create_table "events", force: :cascade do |t|
          end
        end
      RUBY
    end

    it "answers a table in another schema plainly before Rails 8.1, keeping the hint" do
      dir = pg_app({ "db/schema.rb" => public_only }, rails: "8.0.5.1", yml: "")
      text = ask(dir, table: "audit.events")

      expect(text).to include("Table 'audit.events' not found.", "Did you mean 'events'?")
      expect(text).not_to include("dump_schemas")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "adds no key to a public-only app's schema" do
      dir = pg_app({ "db/schema.rb" => public_only }, rails: "8.0.5.1", yml: "  username: deploy\n")

      expect(schema_at(dir).keys).not_to include(:search_path, :search_path_dump, :qualified_tables)
    ensure
      FileUtils.rm_rf(dir)
    end

    it "keeps the plain answer on Rails 7.0, whose schema.rb names no schema" do
      dump = public_only.sub("Schema[8.0]", "Schema[7.0]")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10")
      text = ask(dir, table: "app.events")

      expect(text).to include("Table 'app.events' not found.", "Did you mean 'events'?")
      expect(text).not_to include("dump_schemas")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "finds no Rails 7.0 schema.rb table by a qualified name when the path names two schemas" do
      dump = <<~RUBY
        ActiveRecord::Schema[7.0].define(version: 2026_01_01_000001) do
          create_table "posts", force: :cascade do |t|
          end

          create_table "users", force: :cascade do |t|
            t.string "tenant_name"
          end

          create_table "users", force: :cascade do |t|
            t.string "tenant_name"
          end
        end
      RUBY
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10")

      expect(ask(dir, table: "public.users")).to include("Table 'public.users' not found.")
      expect(ask(dir, table: "public.posts")).to include("Table 'public.posts' not found.")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "reads a schema.rb Rails 6.1 wrote, which has no stamp, by its rules after the lockfile moves to 7.2" do
      dump = <<~RUBY
        ActiveRecord::Schema.define(version: 2026_01_01_000001) do
          create_table "app_only", force: :cascade do |t|
            t.string "secret"
          end

          create_table "users", force: :cascade do |t|
          end

          create_table "users", force: :cascade do |t|
          end
        end
      RUBY
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.2.4")

      expect(ask(dir, table: "public.users")).to include("Table 'public.users' not found.")
      expect(ask(dir, table: "public.app_only")).to include("Table 'public.app_only' not found.")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "takes a schema the search path names outright as existing on Rails 7.0, even when \"$user\" names it too" do
      dump = <<~RUBY
        ActiveRecord::Schema[7.0].define(version: 2026_01_01_000001) do
          create_table "users", force: :cascade do |t|
          end

          create_table "users", force: :cascade do |t|
          end
        end
      RUBY
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10", yml: "  username: app\n  schema_search_path: \"$user,app,public\"\n")

      expect(ask(dir, table: "public.users")).to include("Table 'public.users' not found.")
    ensure
      FileUtils.rm_rf(dir)
    end

    # 7.1 and later write create_schema for every schema; 7.0 writes none.
    [ [ "7.0.10", "Schema[7.0]", "" ], [ "7.2.4", "Schema[7.2]", "  create_schema \"app\"\n" ] ].each do |rails, stamp, schemas|
      it "lists a schema the search path names twice once, as PostgreSQL does, on Rails #{rails}" do
        dump = public_only.sub("Schema[8.0]", stamp).sub("events", "users").sub("  create_table", "#{schemas}  create_table")
        dir = pg_app({ "db/schema.rb" => dump }, rails: rails, yml: "  username: app\n  schema_search_path: \"$user,app\"\n")
        expect(ask(dir, table: "app.users")).to include("## Table: app.users")
        expect(ask(dir, table: nil)).to include("**Search path:** app\n")
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "lists \"$user,app,public\" with username app as app, public" do
      dump = public_only.sub("Schema[8.0]", "Schema[7.0]").sub("events", "users")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10", yml: "  username: app\n  schema_search_path: \"$user,app,public\"\n")

      expect(ask(dir, table: nil)).to include("**Search path:** app, public\n")
    ensure
      FileUtils.rm_rf(dir)
    end

    def lookup(dir, name)
      described_class.new(RailsAiContext::StaticApp.new(dir)).qualified_table(name)&.first
    end

    it "answers a qualified lookup from the current database.yml after only the \"$user\" schema changes" do
      dump = public_only.sub("Schema[8.0]", "Schema[7.0]").sub("events", "users")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10", yml: "  username: app\n  schema_search_path: \"$user,public\"\n")
      settled = Time.now - 60
      File.utime(settled, settled, File.join(dir, "db/schema.rb"))
      expect(lookup(dir, "public.users")).to eq("users")

      File.write(File.join(dir, "config/database.yml"),
                 "#{RailsAiContext.environment_name}:\n  adapter: postgresql\n  username: app\n  schema_search_path: \"app,public\"\n")

      expect(lookup(dir, "public.users")).to be_nil
    ensure
      FileUtils.rm_rf(dir)
    end

    it "answers a qualified lookup from a dump rewritten within one mtime tick" do
      dump = public_only.sub("Schema[8.0]", "Schema[7.0]").sub("events", "users")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10", yml: "")
      file = File.join(dir, "db/schema.rb")
      mtime = File.mtime(file)
      expect(lookup(dir, "public.users")).to eq("users")

      File.write(file, dump.sub("users", "posts"))
      File.utime(mtime, mtime, file)

      expect(lookup(dir, "public.users")).to be_nil
    ensure
      FileUtils.rm_rf(dir)
    end

    it "finds a Rails 7.0 schema.rb table by its qualified name on the default path, whose $user schema rarely exists" do
      dump = public_only.sub("Schema[8.0]", "Schema[7.0]")
      dir = pg_app({ "db/schema.rb" => dump }, rails: "7.0.10", yml: "  username: deploy\n")

      expect(ask(dir, table: "public.events")).to include("## Table: public.events")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "finds a Rails 8.0 schema.rb table by its qualified name only when the search path has one schema" do
      dump = public_only.sub("create_table \"events\"", "create_schema \"app\"\n  create_table \"users\"")
      multi = pg_app({ "db/schema.rb" => dump }, rails: "8.0.5.1")
      single = pg_app({ "db/schema.rb" => dump }, rails: "8.0.5.1", yml: "")

      expect(ask(multi, table: "public.users")).to include("Table 'public.users' not found.")
      expect(ask(single, table: "public.users")).to include("## Table: public.users")
    ensure
      FileUtils.rm_rf(multi)
      FileUtils.rm_rf(single)
    end

    it "adds why a Rails 8.1 schema.rb leaves another schema out, after the hint" do
      dump = <<~RUBY
        ActiveRecord::Schema[8.1].define(version: 2026_01_01_000001) do
          create_schema "app"

          create_table "app.users", force: :cascade do |t|
          end

          create_table "public.events", force: :cascade do |t|
          end
        end
      RUBY
      dir = pg_app({ "db/schema.rb" => dump }, rails: "8.1.4")
      text = ask(dir, table: "audit.events")

      expect(text).to include("Table 'audit.events' not found.", "Did you mean 'events'?",
                              "If schema 'audit' exists, db/schema.rb leaves it out", "`config.active_record.dump_schemas = :all`")
      expect(ask(dir, model_table: "audit.events")).to include("If schema 'audit' exists")
      expect(ask(dir, table: "app.events")).not_to include("dump_schemas")
    ensure
      FileUtils.rm_rf(dir)
    end

    let(:shadowing_sql) do
      <<~SQL
        CREATE SCHEMA app;
        CREATE SCHEMA audit;
        CREATE TABLE app.users (
            id bigint NOT NULL,
            tenant_column text
        );
        CREATE TABLE public.users (
            id bigint NOT NULL,
            shared_column text
        );
        CREATE TABLE public.posts (
            id bigint NOT NULL,
            title text
        );
        CREATE TABLE audit.events (
            id bigint NOT NULL,
            kind text
        );
      SQL
    end

    it "finds a table by its qualified name whether or not the search path shows it" do
      dir = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4")

      expect(ask(dir, table: "app.users")).to include("tenant_column")
      expect(ask(dir, table: "public.posts")).to include("title")
      expect(ask(dir, table: "public.users")).to include("shared_column")
      expect(ask(dir, table: "audit.events")).to include("kind")
      expect(ask(dir, model_table: "app.users")).to include("tenant_column")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "links a listed table asked for by its qualified name to its models, as the bare name does" do
      dir = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4")
      models = { "User" => { table_name: "users", associations: [], validations: [] } }
      text = ask(dir, table: "app.users", models: models)

      expect(text).to include("## Table: app.users", "**Models:** User", "rails_get_model_details(model:\"User\")")
      expect(ask(dir, table: "public.users", models: models)).not_to include("**Models:** User")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "names the search path in the markdown answer when it holds more than public" do
      dir = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4")
      plain = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4", yml: "")

      expect(ask(dir, detail: "summary")).to include("**Search path:** app, public")
      expect(ask(dir, detail: "full")).to include("**Search path:** app, public")
      expect(ask(plain, detail: "summary")).not_to include("**Search path:**")
    ensure
      FileUtils.rm_rf(dir)
      FileUtils.rm_rf(plain)
    end

    it "keeps tables outside the search path out of the JSON listing" do
      dir = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4")
      json = JSON.parse(ask(dir, detail: "summary", format: "json", limit: 1))

      expect(json.keys).not_to include("qualified_tables", "search_path_dump")
      expect(json["search_path"]).to eq(%w[app public])
      expect(json.to_s).not_to include("shared_column", "kind")
    ensure
      FileUtils.rm_rf(dir)
    end

    it "reads the search path from the schema_order alias" do
      dir = pg_app({ "db/structure.sql" => shadowing_sql }, yml: "  schema_order: \"app,public\"\n")

      expect(schema_at(dir)[:tables]["users"][:columns].map { |c| c[:name] }).to eq(%w[id tenant_column])
    ensure
      FileUtils.rm_rf(dir)
    end

    it "answers a qualified lookup from the parse the introspection already made" do
      sql = pg_app({ "db/structure.sql" => shadowing_sql }, rails: "8.1.4")
      rb = pg_app({ "db/schema.rb" => rails72_enums.sub("Schema[7.2]", "Schema[8.1]").sub(/^end\n\z/, "  create_table \"audit.events\" do |t|\n  end\nend\n") }, rails: "8.1.4")
      settled = Time.now - 60
      [ File.join(sql, "db/structure.sql"), File.join(rb, "db/schema.rb") ].each { |dump| File.utime(settled, settled, dump) }
      allow(RailsAiContext::Introspectors::StructureSqlReader).to receive(:parse).and_call_original
      allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk).and_call_original

      expect(ask(sql, table: "audit.events")).to include("kind")
      expect(RailsAiContext::Introspectors::StructureSqlReader).to have_received(:parse).once
      walks = -> { RSpec::Mocks.space.proxy_for(RailsAiContext::Introspectors::SourceIntrospector).messages_arg_list.count { |args| args.first == File.join(rb, "db/schema.rb") } }
      schema_at(rb)
      introspection = walks.call
      expect(ask(rb, table: "audit.events")).to include("## Table: audit.events")
      expect(walks.call).to eq(introspection * 2)
    ensure
      FileUtils.rm_rf(sql)
      FileUtils.rm_rf(rb)
    end

    it "takes a schema.rb's schemas from the one walk over it" do
      dump = rails72_enums.sub("Schema[7.2]", "Schema[8.1]")
      dir = pg_app({ "db/schema.rb" => dump })
      path = File.join(dir, "db/schema.rb")
      allow(RailsAiContext::SafeFile).to receive(:read).and_call_original

      RailsAiContext::Introspectors::SchemaReader.new(path, search_path: %w[app public]).tables

      expect(RailsAiContext::SafeFile).not_to have_received(:read).with(path, anything)
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  describe "the booted connection's search path and out-of-path tables" do
    it "reads the search path by SQL, which every Rails version runs" do
      connection = double("pg")
      allow(connection).to receive(:select_values).with(/unnest\(current_schemas\(false\)\)/).and_return(%w[app public])
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.send(:live_search_path)).to eq(%w[app public])
    end

    it "leaves public alone out" do
      connection = double("pg")
      allow(connection).to receive(:select_values).with(/unnest\(current_schemas\(false\)\)/).and_return(%w[public])
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.send(:live_search_path)).to be_nil
    end

    it "names the listed table a qualified name finds, so its models link to it" do
      column = ActiveRecord::ConnectionAdapters::Column.new("kind", nil, ActiveRecord::ConnectionAdapters::SqlTypeMetadata.new(sql_type: "text", type: :text))
      connection = double("pg", indexes: [], foreign_keys: [], primary_key: "id", supports_comments?: false, supports_check_constraints?: false,
                                native_database_types: {}, data_source_exists?: true, columns: [ column ])
      allow(connection).to receive(:quote_table_name) { |name| name.split(".").map { |part| %("#{part}") }.join(".") }
      allow(connection).to receive(:quote) { |text| "'#{text}'" }
      allow(connection).to receive(:select_value).with(%(SELECT to_regclass('"users"') = to_regclass('"app"."users"'))).and_return(true)
      allow(connection).to receive(:select_value).with(%(SELECT to_regclass('"events"') = to_regclass('"audit"."events"'))).and_return(nil)
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.qualified_table("app.users", live: true).first).to eq("users")
      expect(introspector.qualified_table("audit.events", live: true).first).to eq("audit.events")
    end

    it "introspects a table outside the search path only when asked for it by name" do
      column = ActiveRecord::ConnectionAdapters::Column.new("kind", nil, ActiveRecord::ConnectionAdapters::SqlTypeMetadata.new(sql_type: "text", type: :text))
      connection = double("pg", indexes: [], foreign_keys: [], primary_key: "id", supports_comments?: false, supports_check_constraints?: false,
                                native_database_types: {})
      allow(connection).to receive(:data_source_exists?).with("audit.events").and_return(true)
      allow(connection).to receive(:data_source_exists?).with("audit.missing").and_return(false)
      allow(connection).to receive(:columns).with("audit.events").and_return([ column ])
      allow(connection).to receive_messages(quote_table_name: "", quote: "''", select_value: nil)
      allow(introspector).to receive_messages(connection: connection, adapter_name: "PostgreSQL")

      expect(introspector.qualified_table("audit.events", live: true).last[:columns].map { |c| c[:name] }).to eq(%w[kind])
      expect(introspector.qualified_table("audit.missing", live: true)).to be_nil
    end
  end
end
