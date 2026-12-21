# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::MigrationReplay::Helpers do
  def tree(source)
    Prism.parse(source).value
  end

  describe ".table_helper_defs" do
    it "finds a method that hands its first argument and block to create_table" do
      source = <<~RUBY
        class Tables
          def create_unlogged_table(name, &block)
            create_table(name, options: "UNLOGGED", &block)
          end
          def unrelated(name)
            puts name
          end
        end
      RUBY
      helpers = []

      ranges = described_class.table_helper_defs(tree(source), helpers)

      expect(helpers).to eq([ :create_unlogged_table ])
      expect(ranges).to eq([ 2..4 ])
    end
  end

  describe ".follow_local_methods" do
    # A migration's private method runs where change calls it, so its
    # statements take the call's place.
    it "splices a private method's statements in where change calls it" do
      source = <<~RUBY
        class AddThings < ActiveRecord::Migration[7.1]
          def change
            add_column :users, :a, :string
            add_more
          end

          private

          def add_more
            add_column :users, :b, :string
          end
        end
      RUBY
      entries = [ { action: :add_column, column: "a", location: 3 }, { action: :add_column, column: "b", location: 10 } ]

      result = described_class.follow_local_methods(tree(source), entries, [])

      expect(result.map { |entry| [ entry[:column], entry[:location] ] }).to eq([ [ "a", 3 ], [ "b", 4 ] ])
    end

    it "keeps a method only down calls out of the replay" do
      source = <<~RUBY
        class Undo < ActiveRecord::Migration[7.1]
          def up
            add_column :users, :a, :string
          end

          def down
            undo_it
          end

          def undo_it
            remove_column :users, :a
          end
        end
      RUBY
      entries = [ { action: :add_column, column: "a", location: 3 }, { action: :remove_column, column: "a", location: 11 } ]

      result = described_class.follow_local_methods(tree(source), entries, [])

      expect(result.map { |entry| entry[:action] }).to eq([ :add_column ])
    end
  end

  describe ".module_helper_entries" do
    around { |example| Dir.mktmpdir { |dir| @root = dir; example.run } }

    it "replays a one-statement module helper with the caller's arguments" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        module MigrationHelpers
          def add_flag(table, name)
            add_column table, name, :boolean, default: false
          end
        end
      RUBY
      source = <<~RUBY
        class AddFlags < ActiveRecord::Migration[7.1]
          include MigrationHelpers
          def change
            add_flag :users, :admin
          end
        end
      RUBY

      entries = described_class.module_helper_entries(tree(source), @root)

      expect(entries).to contain_exactly(a_hash_including(action: :add_column, table: "users", column: "admin", location: 4))
    end

    # Ruby runs a `Module.new` block as the module's body, so its methods are the module's.
    it "replays a helper a module assigned with Module.new defines" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        MigrationHelpers = Module.new do
          def add_flag(table, name)
            add_column table, name, :boolean, default: false
          end
        end
      RUBY
      source = "class X < ActiveRecord::Migration[7.1]\n  include MigrationHelpers\n  def change\n    add_flag :users, :admin\n  end\nend\n"

      entries = described_class.module_helper_entries(tree(source), @root)

      expect(entries).to contain_exactly(a_hash_including(action: :add_column, table: "users", column: "admin"))
    end

    it "substitutes a parameter read after multibyte text in the helper at its own place" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        module MigrationHelpers
          def add_note(table, name)
            add_column table, :note, :string, comment: "é", default: name
          end
        end
      RUBY
      source = "class X < ActiveRecord::Migration[7.1]\n  include MigrationHelpers\n  def change\n    add_note :posts, \"x\"\n  end\nend\n"

      entries = described_class.module_helper_entries(tree(source), @root)

      expect(entries).to contain_exactly(a_hash_including(action: :add_column, table: "posts", column: "note", options: { comment: "é", default: "x" }))
    end

    # Ruby binds `default: false` to `options = {}` when the method takes no keywords.
    it "replays a helper whose options hash the caller fills with key: value pairs" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        module MigrationHelpers
          def add_flag(table, options = {})
            add_column table, :flag, :boolean, options
          end
        end
      RUBY
      source = "class X < ActiveRecord::Migration[7.1]\n  include MigrationHelpers\n  def change\n    add_flag :users, default: false\n  end\nend\n"

      entries = described_class.module_helper_entries(tree(source), @root)

      expect(entries).to contain_exactly(a_hash_including(action: :add_column, table: "users", column: "flag", options: { default: false }))
    end

    it "replays each helper call with one parse that the shared parse cache does not keep" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        module MigrationHelpers
          def add_flag(table, name, options = {})
            add_column table, name, :boolean, options
          end
        end
      RUBY
      calls = (1..20).map { |n| "    add_flag :users, :f#{n}, default: false\n" }.join
      source = "class X < ActiveRecord::Migration[7.1]\n  include MigrationHelpers\n  def change\n#{calls}  end\nend\n"
      migration = tree(source)
      RailsAiContext::AstCache.parse_string(File.read(File.join(@root, "lib", "migration_helpers.rb")))
      allow(Prism).to receive(:parse).and_call_original

      before = RailsAiContext::AstCache.size
      entries = described_class.module_helper_entries(migration, @root)

      expect(entries.size).to eq(20)
      expect(RailsAiContext::AstCache.size).to eq(before)
      expect(Prism).to have_received(:parse).exactly(20).times
    end

    it "reads a helper module whose path splits an acronym the app registers" do
      FileUtils.mkdir_p([ File.join(@root, "lib"), File.join(@root, "config", "initializers") ])
      File.write(File.join(@root, "config", "initializers", "inflections.rb"), "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym 'JsonLd' }\n")
      File.write(File.join(@root, "lib", "json_ld_columns.rb"), <<~RUBY)
        module JsonLdColumns
          def add_pair(table)
            add_column table, :a, :string
            add_column table, :b, :string
          end
        end
      RUBY
      source = "class X < ActiveRecord::Migration[7.1]\n  include JsonLdColumns\n  def change\n    add_pair :users\n  end\nend\n"

      entries = RailsAiContext::RunCache.around_app(RailsAiContext::StaticApp.new(@root)) do
        described_class.module_helper_entries(tree(source), @root)
      end

      expect(entries).to eq([ { kind: :not_replayed, location: 4 } ])
    end

    it "marks a larger helper that reaches the schema as not replayed" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "migration_helpers.rb"), <<~RUBY)
        module MigrationHelpers
          def add_pair(table)
            add_column table, :a, :string
            add_column table, :b, :string
          end
        end
      RUBY
      source = "class X < ActiveRecord::Migration[7.1]\n  include MigrationHelpers\n  def change\n    add_pair :users\n  end\nend\n"

      entries = described_class.module_helper_entries(tree(source), @root)

      expect(entries).to eq([ { kind: :not_replayed, location: 4 } ])
    end
  end

  describe ".app_constant_call_markers" do
    around { |example| Dir.mktmpdir { |dir| @root = dir; example.run } }

    it "marks a call to a lib class method named for a schema change" do
      FileUtils.mkdir_p(File.join(@root, "lib"))
      File.write(File.join(@root, "lib", "schema_tools.rb"), "class SchemaTools\n  def self.add_audit_columns(t)\n  end\nend\n")
      source = "class X < ActiveRecord::Migration[7.1]\n  def change\n    SchemaTools.add_audit_columns(:users)\n  end\nend\n"

      expect(described_class.app_constant_call_markers(tree(source), @root)).to eq([ { kind: :not_replayed, location: 3 } ])
    end

    it "marks a call to a lib class whose path splits an acronym the app registers" do
      FileUtils.mkdir_p([ File.join(@root, "lib"), File.join(@root, "config", "initializers") ])
      File.write(File.join(@root, "config", "initializers", "inflections.rb"), "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym 'JsonLd' }\n")
      File.write(File.join(@root, "lib", "json_ld_schema.rb"), "class JsonLdSchema\n  def self.add_audit_columns(t)\n  end\nend\n")
      source = "class X < ActiveRecord::Migration[7.1]\n  def change\n    JsonLdSchema.add_audit_columns(:users)\n  end\nend\n"

      markers = RailsAiContext::RunCache.around_app(RailsAiContext::StaticApp.new(@root)) do
        described_class.app_constant_call_markers(tree(source), @root)
      end

      expect(markers).to eq([ { kind: :not_replayed, location: 3 } ])
    end
  end
end
