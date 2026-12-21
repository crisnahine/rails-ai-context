# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::SchemaDslListener do
  it "detects create_table" do
    results = parse_and_dispatch('create_table "users" do |t|; end')
    tables = results.select { |r| r[:type] == :create_table }
    expect(tables.size).to eq(1)
    expect(tables.first).to include(table: "users")
  end

  it "detects string column" do
    results = parse_and_dispatch('t.string "email"')
    cols = results.select { |r| r[:type] == :column }
    expect(cols.size).to eq(1)
    expect(cols.first).to include(column_type: "string", name: "email")
  end

  it "detects column with options" do
    results = parse_and_dispatch('t.integer "age", null: false, default: 0')
    cols = results.select { |r| r[:type] == :column }
    expect(cols.first[:options]).to include(null: false, default: 0)
  end

  it "reads t.primary_key as a key column of its type, :primary_key unless given" do
    results = parse_and_dispatch("t.primary_key :id\nt.primary_key :code, :serial, limit: 2\nt.primary_key :x, kind")
    cols = results.select { |r| r[:type] == :column }

    expect(cols.map { |c| [ c[:name], c[:column_type], c[:options] ] }).to eq(
      [ [ "id", "primary_key", { primary_key: true } ], [ "code", "serial", { limit: 2, primary_key: true } ] ]
    )
  end

  it "detects various column types" do
    results = parse_and_dispatch(<<~RUBY)
      t.string "name"
      t.integer "count"
      t.boolean "active"
      t.datetime "created_at"
      t.jsonb "metadata"
      t.uuid "external_id"
      t.references "user"
    RUBY

    cols = results.select { |r| r[:type] == :column }
    types = cols.map { |c| c[:column_type] }
    expect(types).to eq(%w[string integer boolean datetime jsonb uuid references])
  end

  it "detects t.index" do
    results = parse_and_dispatch('t.index ["email"], unique: true')
    indexes = results.select { |r| r[:type] == :index }
    expect(indexes.size).to eq(1)
    expect(indexes.first[:columns]).to eq([ "email" ])
    expect(indexes.first[:options]).to include(unique: true)
  end

  it "detects composite index" do
    results = parse_and_dispatch('t.index ["user_id", "created_at"]')
    indexes = results.select { |r| r[:type] == :index }
    expect(indexes.first[:columns]).to eq([ "user_id", "created_at" ])
  end

  it "detects add_foreign_key" do
    results = parse_and_dispatch('add_foreign_key "posts", "users"')
    fks = results.select { |r| r[:type] == :foreign_key }
    expect(fks.size).to eq(1)
    expect(fks.first).to include(from: "posts", to: "users")
  end

  it "keeps the column and primary_key options on add_foreign_key" do
    results = parse_and_dispatch('add_foreign_key "statuses", "accounts", column: "in_reply_to_account_id", primary_key: "uuid"')
    fk = results.find { |r| r[:type] == :foreign_key }
    expect(fk).to include(from: "statuses", to: "accounts", column: "in_reply_to_account_id", primary_key: "uuid")
  end

  it "detects create_enum" do
    results = parse_and_dispatch('create_enum "status", ["draft", "published", "archived"]')
    enums = results.select { |r| r[:type] == :enum }
    expect(enums.size).to eq(1)
    expect(enums.first).to include(name: "status", values: [ "draft", "published", "archived" ])
  end

  it "detects a full schema block" do
    results = parse_and_dispatch(<<~RUBY)
      create_table "users" do |t|
        t.string "email", null: false
        t.string "name"
        t.boolean "admin", default: false
        t.index ["email"], unique: true
      end
      add_foreign_key "posts", "users"
    RUBY

    types = results.map { |r| r[:type] }
    expect(types).to include(:create_table, :column, :index, :foreign_key)
  end

  it "includes line locations" do
    results = parse_and_dispatch(<<~RUBY)
      create_table "users" do |t|
        t.string "email"
      end
    RUBY

    table = results.find { |r| r[:type] == :create_table }
    col = results.find { |r| r[:type] == :column }
    expect(table[:location]).to eq(1)
    expect(col[:location]).to eq(2)
  end

  it "reads t.column as a column of the type it names" do
    results = parse_and_dispatch(<<~RUBY)
      create_table "things" do |t|
        t.column "kind", "enum('a','b')"
        t.column :score, :decimal, precision: 5
      end
    RUBY

    cols = results.select { |r| r[:type] == :column }
    expect(cols.map { |c| [ c[:name], c[:column_type] ] }).to eq([ [ "kind", "enum('a','b')" ], [ "score", "decimal" ] ])
    expect(cols.last[:options]).to include(precision: 5)
    expect(results.none? { |r| r[:type] == :unread_call }).to be(true)
  end

  it "types t.virtual by its type: option and marks it virtual" do
    results = parse_and_dispatch('t.virtual "area", type: :integer, as: "w * h", stored: true')
    col = results.find { |r| r[:type] == :column }
    expect(col).to include(name: "area", column_type: "integer", virtual: true)
  end

  it "keeps a t.virtual with no type: typed virtual" do
    results = parse_and_dispatch('t.virtual "area", as: "w * h"')
    expect(results.find { |r| r[:type] == :column }).to include(column_type: "virtual", virtual: true)
  end

  it "reads a table block whose parameter has another name, and no other block's" do
    results = parse_and_dispatch(<<~RUBY)
      create_table "posts" do |table|
        table.string "title"
        table.index ["title"]
      end
      change_table :posts do |tbl|
        tbl.integer :views
      end
      reversible do |dir|
        dir.up { execute "SELECT 1" }
      end
      Post.find_each { |table| table.string }
    RUBY

    expect(results.select { |r| r[:type] == :column }.map { |c| c[:name] }).to eq(%w[title views])
    expect(results.select { |r| r[:type] == :index }.map { |i| i[:columns] }).to eq([ %w[title] ])
    expect(results.none? { |r| r[:type] == :unread_call }).to be(true)
  end

  it "takes a block's remove_check_constraint and rename_index as read" do
    results = parse_and_dispatch(<<~RUBY)
      change_table :posts do |t|
        t.remove_check_constraint name: "price_check"
        t.rename_index "old_name", "new_name"
      end
    RUBY

    expect(results.none? { |r| r[:type] == :unread_call }).to be(true)
  end

  it "detects t.references with foreign_key and null options" do
    results = parse_and_dispatch('t.references :user, foreign_key: true, null: false')
    cols = results.select { |r| r[:type] == :column }

    expect(cols.size).to eq(1)
    col = cols.first
    expect(col[:column_type]).to eq("references")
    expect(col[:name]).to eq("user")
    expect(col[:options]).to include(foreign_key: true, null: false)
  end
end
