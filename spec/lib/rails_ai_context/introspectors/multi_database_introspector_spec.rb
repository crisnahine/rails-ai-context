# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::MultiDatabaseIntrospector do
  let(:app) { Rails.application }
  let(:introspector) { described_class.new(app) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns databases array" do
      expect(result[:databases]).to be_an(Array)
    end

    it "returns multi_db flag" do
      expect(result[:multi_db]).to be(true).or be(false)
    end

    it "returns replicas array" do
      expect(result[:replicas]).to be_an(Array)
    end

    it "returns model_connections array" do
      expect(result[:model_connections]).to be_an(Array)
    end

    it "does not return an error" do
      expect(result[:error]).to be_nil
    end

    it "names the primary only where it is not called primary" do
      expect(result).not_to have_key(:primary_name)
    end
  end

  it "lists a replica only another environment configures with the environments that do, so it takes the same mark" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config", "database.yml"), <<~YAML)
        #{Rails.env}:
          primary:
            adapter: postgresql
        production:
          primary:
            adapter: postgresql
          primary_replica:
            adapter: postgresql
            replica: true
      YAML

      replica = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:replicas].first

      expect(replica).to eq(name: "primary_replica", adapter: "postgresql", environments: %w[production])
      expect(RailsAiContext::Payload.database_mark(replica)).to eq(" (production only)")
    end
  end

  describe "replicas without a booted ActiveRecord" do
    it "lists the database.yml entries marked replica" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            primary:
              adapter: postgresql
              database: app_primary
            primary_replica:
              adapter: postgresql
              database: app_primary
              replica: true
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:replicas]).to eq([ { name: "primary_replica", adapter: "postgresql" } ])
      end
    end
  end

  describe "a primary that is not the first key" do
    it "lists the databases in the file's order, as the booted configurations do" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            analytics:
              adapter: mysql2
            primary:
              adapter: postgresql
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:databases].map { |d| [ d[:name], d[:adapter] ] }).to eq([ %w[analytics mysql2], %w[primary postgresql] ])
      end
    end
  end

  describe "an adapter the file computes in ERB" do
    it "reads the literal fallback and marks it a default" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            adapter: <%= ENV['DATABASE_ADAPTER'].presence || "mysql2" %>
            database: <%= ENV['DATABASE_NAME'].presence || "app_development" %>
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:databases]).to eq([ { name: "primary", adapter: "mysql2", adapter_default: true } ])
      end
    end

    it "reads two tags in one value as unknown, not as a half-stripped sentinel" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            adapter: <%= ENV["PREFIX"] %><%= ENV["DB"] || "pg" %>
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:databases]).to eq([ { name: "primary", adapter: nil } ])
      end
    end

    it "keeps a fallback that is not a plain token out of the YAML" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            adapter: <%= ENV["DB"] || "a: b" %>
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:databases]).to eq([ { name: "primary", adapter: nil } ])
      end
    end

    it "leaves an adapter with no literal fallback unknown" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          #{Rails.env}:
            adapter: <%= ENV.fetch("DATABASE_ADAPTER") %>
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:databases]).to eq([ { name: "primary", adapter: nil } ])
      end
    end
  end

  # Some apps commit no database.yml, only example files.
  describe "an app that commits only example database files" do
    it "records the adapters every example file names" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml.example"), "development:\n  adapter: mysql2\n  # adapter: postgresql\n")
        File.write(File.join(dir, "config", "database.yml.sqlite.example"), "development:\n  adapter: sqlite3\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:example_adapters]).to eq(%w[mysql2 sqlite3])
      end
    end

    it "reads an adapter line that ends in a comment" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml.example"), "development:\n  adapter: postgresql # local\n")

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:example_adapters]).to eq(%w[postgresql])
      end
    end

    it "records none when the app commits its database.yml" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), "#{Rails.env}:\n  adapter: postgresql\n")
        File.write(File.join(dir, "config", "database.yml.example"), "development:\n  adapter: mysql2\n")

        expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call).not_to have_key(:example_adapters)
      end
    end
  end

  describe "the environment the static tier reads" do
    it "reads the RAILS_ENV section, not development" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          development:
            adapter: sqlite3
            database: db/dev.sqlite3
          production:
            adapter: postgresql
            database: app_production
        YAML

        original = ENV["RAILS_ENV"]
        begin
          ENV["RAILS_ENV"] = "production"
          RailsAiContext.tier = :static
          result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
          expect(result[:databases]).to eq([ { name: "primary", adapter: "postgresql" } ])
        ensure
          RailsAiContext.tier = :runtime
          ENV["RAILS_ENV"] = original
        end
      end
    end
  end

  describe "a DATABASE_URL in the environment" do
    def databases_with(yaml, env)
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), yaml) if yaml
        stub_const("ENV", ENV.to_h.merge(env))
        described_class.new(RailsAiContext::StaticApp.new(dir)).call[:databases]
      end
    end

    it "takes the primary adapter from the URL, as Rails merges it" do
      yaml = "#{Rails.env}:\n  adapter: sqlite3\n  database: storage/development.sqlite3\n"
      expect(databases_with(yaml, "DATABASE_URL" => "postgres://u@localhost:5432/fx"))
        .to eq([ { name: "primary", adapter: "postgresql" } ])
    end

    it "takes a named database's adapter from its own <NAME>_DATABASE_URL only" do
      yaml = "#{Rails.env}:\n  primary:\n    adapter: sqlite3\n  analytics:\n    adapter: sqlite3\n"
      expect(databases_with(yaml, "ANALYTICS_DATABASE_URL" => "mysql2://h/a", "DATABASE_URL" => nil))
        .to eq([ { name: "primary", adapter: "sqlite3" }, { name: "analytics", adapter: "mysql2" } ])
    end

    it "leaves an entry with its own url alone, as Rails does" do
      yaml = "#{Rails.env}:\n  url: sqlite3:storage/dev.sqlite3\n"
      expect(databases_with(yaml, "DATABASE_URL" => "postgresql://h/fx"))
        .to eq([ { name: "primary", adapter: "sqlite3" } ])
    end

    it "builds the primary from DATABASE_URL when database.yml has no entry for the environment" do
      expect(databases_with(nil, "DATABASE_URL" => "trilogy://h/fx")).to eq([ { name: "primary", adapter: "trilogy" } ])
    end
  end

  describe "a database.yml that shares its adapter through an anchor" do
    it "resolves the merge key so every entry names its adapter" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), <<~YAML)
          default: &default
            adapter: postgresql
            encoding: unicode

          #{Rails.env}:
            primary:
              <<: *default
              database: app_primary
            primary_replica:
              <<: *default
              database: app_primary
              replica: true
        YAML

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:replicas]).to eq([ { name: "primary_replica", adapter: "postgresql" } ])
        expect(result[:databases]).to eq([
          { name: "primary", adapter: "postgresql" },
          { name: "primary_replica", adapter: "postgresql", replica: true }
        ])
      end
    end
  end

  describe "a database.yml whose second database is named replica" do
    let(:yml) do
      <<~YAML
        default: &default
          adapter: postgresql
          pool: <%= ENV["DB_POOL"] || 5 %>
          encoding: unicode

        development:
          primary:
            <<: *default
            database: <%= ENV['DB_NAME'] || 'social_development' %>
          replica:
            <<: *default
            database: <%= ENV['DB_NAME'] || 'social_development' %>
            replica: true

        test:
          primary:
            <<: *default
            database: <%= ENV['DB_NAME'] || 'social' %>_test
          replica:
            <<: *default
            database: <%= ENV['DB_NAME'] || 'social' %>_test
            replica: true

        production:
          primary:
            <<: *default
            database: <%= ENV['DB_NAME'] || 'social_production' %>
          replica:
            <<: *default
            database: <%= ENV['REPLICA_DB_NAME'] || 'social_production' %>
            replica: true
            database_tasks: <%= ENV['REPLICA_DB_TASKS'] || 'true' %>
      YAML
    end

    it "reads it as two databases, the second the replica" do
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), yml)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:databases]).to eq([
          { name: "primary", adapter: "postgresql" },
          { name: "replica", adapter: "postgresql", replica: true }
        ])
        expect(result[:replicas]).to eq([ { name: "replica", adapter: "postgresql" } ])
        expect(result[:multi_db]).to be(true)
      end
    end
  end

  # configs_for hides a replica unless asked, so a booted run lost it
  # while the static tier read it from the file.
  describe "a booted app with a replica" do
    it "lists the replica the live configurations hold" do
      configurations = ActiveRecord::DatabaseConfigurations.new(
        Rails.env => { "primary" => { "adapter" => "postgresql", "database" => "app" },
                       "replica" => { "adapter" => "postgresql", "database" => "app", "replica" => true } }
      )
      allow(ActiveRecord::Base).to receive(:configurations).and_return(configurations)

      result = described_class.new(Rails.application).call

      expect(result[:databases].map { |d| d[:name] }).to eq([ "primary", "replica" ])
      expect(result[:replicas]).to eq([ { name: "replica", adapter: "postgresql" } ])
      expect(result[:multi_db]).to be(true)
    end
  end

  describe "a booted database whose name is a URL" do
    it "keeps only the database name whatever the scheme, so no password is listed" do
      configurations = ActiveRecord::DatabaseConfigurations.new(
        Rails.env => { "primary" => { "adapter" => "postgresql", "database" => "postgresql://u:s3cr3t@db.internal/app" },
                       "cache" => { "adapter" => "mysql2", "database" => "mysql2://u:s3cr3t@db.internal/cache" } }
      )
      allow(ActiveRecord::Base).to receive(:configurations).and_return(configurations)

      databases = described_class.new(Rails.application).call[:databases]

      expect(databases.map { |d| d[:database] }).to eq(%w[app cache])
    end
  end

  # Only the app booted at Rails.root reads the live configurations, so the
  # test runs on Rails.application; spec/internal/config/database.yml is the file.
  describe "a boot that failed, so the live configurations are empty" do
    it "falls back to the file rather than reporting no databases" do
      allow(ActiveRecord::Base).to receive(:configurations).and_return(ActiveRecord::DatabaseConfigurations.new({}))

      result = described_class.new(Rails.application).call

      expect(result[:databases]).to eq([ { name: "primary", adapter: "sqlite3" } ])
      expect(result[:multi_db]).to be(false)
    end
  end

  describe "an app database list that cannot be read" do
    it "raises rather than answering no databases" do
      allow(RailsAiContext::AppDatabases).to receive(:for).and_raise(RuntimeError, "boom")

      expect { described_class.new(Rails.application).call }.to raise_error(RuntimeError, "boom")
      expect { described_class.new(Rails.application).listing }.to raise_error(RuntimeError, "boom")
    end
  end

  describe "shapes YAML answers and a line reader does not" do
    def databases_for(yml)
      hide_const("ActiveRecord")
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), yml)
        yield described_class.new(RailsAiContext::StaticApp.new(dir)).call
      end
    end

    it "reads a database named replica that carries the anchor on its key line" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          primary: &primary
            adapter: postgresql
            database: app
          replica: &replica
            adapter: postgresql
            database: app
            replica: true
      YAML
        expect(result[:databases]).to eq([
          { name: "primary", adapter: "postgresql" },
          { name: "replica", adapter: "postgresql", replica: true }
        ])
        expect(result[:replicas]).to eq([ { name: "replica", adapter: "postgresql" } ])
        expect(result[:multi_db]).to be(true)
      end
    end

    it "follows an anchor that merges another anchor" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          primary: &primary_development
            adapter: postgresql
            database: app
          primary_replica:
            <<: *primary_development
            replica: true
      YAML
        expect(result[:databases]).to eq([
          { name: "primary", adapter: "postgresql" },
          { name: "primary_replica", adapter: "postgresql", replica: true }
        ])
      end
    end

    it "reads an anchor whose line ends in a comment" do
      databases_for(<<~YAML) do |result|
        default: &default # every database shares this
          adapter: postgresql

        #{Rails.env}:
          primary:
            <<: *default
          replica:
            <<: *default
            replica: true
      YAML
        expect(result[:replicas]).to eq([ { name: "replica", adapter: "postgresql" } ])
      end
    end

    it "counts an env given only a url as one database" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          url: postgres://localhost/app
      YAML
        expect(result[:databases]).to eq([ { name: "primary", adapter: "postgresql" } ])
        expect(result[:multi_db]).to be(false)
      end
    end

    it "reads a three-database env" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          primary:
            adapter: postgresql
          animals:
            adapter: mysql2
          primary_replica:
            adapter: postgresql
            replica: true
      YAML
        expect(result[:databases]).to eq([
          { name: "primary", adapter: "postgresql" },
          { name: "animals", adapter: "mysql2" },
          { name: "primary_replica", adapter: "postgresql", replica: true }
        ])
        expect(result[:multi_db]).to be(true)
      end
    end

    it "reports the ERB literal default, never the sentinel" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          primary:
            adapter: <%= ENV["DB_ADAPTER"] || "postgresql" %>
            database: app
      YAML
        expect(result[:databases]).to eq([ { name: "primary", adapter: "postgresql", adapter_default: true } ])
      end
    end

    it "reads a flat single-database file" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          adapter: sqlite3
          database: db/app.sqlite3
      YAML
        expect(result[:databases]).to eq([ { name: "primary", adapter: "sqlite3" } ])
        expect(result[:multi_db]).to be(false)
      end
    end

    it "answers nothing for a file that is not YAML even with the ERB taken out" do
      databases_for(<<~YAML) do |result|
        #{Rails.env}:
          primary:
        adapter: "unclosed
          - [
      YAML
        expect(result[:databases]).to eq([])
        expect(result[:replicas]).to eq([])
        expect(result[:multi_db]).to be(false)
      end
    end
  end

  describe "shards named in database.yml" do
    def sharding_for(yml)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config", "database.yml"), yml)
        described_class.new(RailsAiContext::StaticApp.new(dir)).call[:sharding]
      end
    end

    it "does not read a shard_count setting as a shard" do
      sharding = sharding_for("production:\n  primary:\n    database: app\n    shard_count: 4\n")

      expect(sharding).to be_nil
    end

    it "reports no sharding where only a comment names the word" do
      expect(sharding_for("production:\n  primary:\n    database: app\n  # no shards yet\n")).to be_nil
    end

    it "reads the guide's shard entries under the environment, leaving out their replicas" do
      sharding = sharding_for(<<~YAML)
        production:
          primary:
            database: my_primary_database
            adapter: mysql2
          primary_replica:
            database: my_primary_database
            adapter: mysql2
            replica: true
          primary_shard_one:
            database: my_primary_shard_one
            adapter: mysql2
            migrations_paths: db/migrate_shards
          primary_shard_one_replica:
            database: my_primary_shard_one
            adapter: mysql2
            replica: true
      YAML

      expect(sharding[:shard_names]).to eq(%w[primary_shard_one])
    end
  end

  describe "model connection detection" do
    before do
      @models_dir = File.join(app.root.to_s, "app/models")
      FileUtils.mkdir_p(@models_dir)

      File.write(File.join(@models_dir, "animals_record.rb"), <<~RUBY)
        class AnimalsRecord < ApplicationRecord
          self.abstract_class = true
          connects_to database: { writing: :animals, reading: :animals_replica }
        end
      RUBY
    end

    after do
      FileUtils.rm_f(File.join(@models_dir, "animals_record.rb"))
    end

    it "detects connects_to in models" do
      result = introspector.call
      connections = result[:model_connections]
      animal = connections.find { |c| c[:model] == "AnimalsRecord" }
      expect(animal).not_to be_nil
      expect(animal[:connects_to]).to include("animals")
    end

    it "keeps the condition a connects_to runs under" do
      File.write(File.join(@models_dir, "animals_record.rb"), <<~RUBY)
        class AnimalsRecord < ApplicationRecord
          self.abstract_class = true
          connects_to database: { writing: :animals } if ENV["ANIMALS"]
        end
      RUBY

      animal = introspector.call[:model_connections].find { |c| c[:model] == "AnimalsRecord" }

      expect(animal[:condition]).to eq('if ENV["ANIMALS"]')
    end
  end

  describe "model connections across every model directory" do
    it "finds a pack model's connects_to and names a namespaced model by its declared name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "models"))
        File.write(File.join(dir, "app", "models", "admin", "record.rb"),
                   "class Admin::Record < ApplicationRecord\n  connects_to database: { writing: :admin }\nend\n")
        File.write(File.join(dir, "packs", "billing", "app", "models", "invoice.rb"),
                   "class Invoice < ApplicationRecord\n  connects_to database: { writing: :billing }\nend\n")

        connections = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_connections]
        expect(connections.map { |c| c[:model] }).to contain_exactly("Admin::Record", "Invoice")
      end
    end
  end
end
