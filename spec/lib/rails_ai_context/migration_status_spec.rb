# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::MigrationStatus do
  let(:migrate_dir) { File.join(Rails.application.root.to_s, "db/migrate") }

  after do
    FileUtils.rm_rf(migrate_dir)
  end

  describe ".pending" do
    it "returns nil when the migrations directory does not exist" do
      expect(described_class.pending(File.join(Rails.application.root.to_s, "db/no_such_migrate_dir"))).to be_nil
    end

    it "returns an empty array when there are no pending migrations" do
      FileUtils.mkdir_p(migrate_dir)
      expect(described_class.pending(migrate_dir)).to eq([])
    end

    it "returns pending migrations that have not been applied to the database" do
      FileUtils.mkdir_p(migrate_dir)
      File.write(File.join(migrate_dir, "20990101000000_create_widgets.rb"), <<~RUBY)
        class CreateWidgets < ActiveRecord::Migration[7.1]
          def change
            create_table :widgets do |t|
              t.string :name
            end
          end
        end
      RUBY

      pending = described_class.pending(migrate_dir)
      expect(pending).to eq([ { version: "20990101000000", name: "CreateWidgets" } ])
    end

    # Rails 7.2+ refuses to load a directory holding a version past tomorrow,
    # and the applied set still says which files have not run.
    it "answers from the applied versions when Rails refuses to load the directory" do
      skip "no migration timestamp validation before Rails 7.2" unless ActiveRecord.respond_to?(:validate_migration_timestamps=)

      FileUtils.mkdir_p(migrate_dir)
      File.write(File.join(migrate_dir, "20990101000000_create_widgets.rb"), "class CreateWidgets < ActiveRecord::Migration[7.1]\nend\n")
      previous = ActiveRecord.validate_migration_timestamps
      ActiveRecord.validate_migration_timestamps = true

      expect(described_class.pending(migrate_dir)).to eq([ { version: "20990101000000", name: "CreateWidgets" } ])
    ensure
      ActiveRecord.validate_migration_timestamps = previous if ActiveRecord.respond_to?(:validate_migration_timestamps=)
    end

    # Answered by the guard, not by the rescue: a NameError on
    # ActiveRecord::Base would hand back nil as well.
    it "returns nil when ActiveRecord is not loaded" do
      hide_const("ActiveRecord")
      FileUtils.mkdir_p(migrate_dir)
      expect(RailsAiContext).not_to receive(:debug_fail)
      expect(described_class.pending(migrate_dir)).to be_nil
    end

    # Connecting would create the file: an empty database with every
    # migration pending.
    it "returns nil without creating a SQLite database whose file is not there" do
      FileUtils.mkdir_p(migrate_dir)
      Dir.mktmpdir do |dir|
        path = File.join(dir, "development.sqlite3")
        config = ActiveRecord::DatabaseConfigurations::HashConfig.new("test", "primary", { adapter: "sqlite3", database: path })
        allow(ActiveRecord::Base).to receive(:connection_db_config).and_return(config)

        expect(described_class.pending(migrate_dir)).to be_nil
        expect(File.exist?(path)).to be(false)
      end
    end
  end

  describe ".migration_context" do
    it "resolves via the connection pool (Rails 7.1+ API)" do
      context = described_class.migration_context(migrate_dir)
      expect(context).to be_a(ActiveRecord::MigrationContext)
    end
  end
end
