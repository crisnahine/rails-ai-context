# frozen_string_literal: true

require "yaml"
require_relative "e2e_helper"

# Massive Rails app - programmatically generate 500 models + 500 tables
# in a single migration, then exercise representative tools to verify they
# don't crash, hang, or OOM. Catches: unbounded output, unbounded memory
# use, tools that forgot to cap their Dir.glob / introspection work, and
# tools that don't truncate large payloads before returning.
#
# 500 models is sufficient to exercise every scaling path: response caps
# (e.g. rails_get_schema truncates at ~25 tables), introspector Dir.glob
# walks, and model-file parsing volume. Bumping to 1500 burned ~3x the
# time for linear-scan behavior already stressed at 500.
#
# Running every tool against 500 models would still take minutes. We
# sample the tools most likely to scale poorly: schema (DB walk),
# model_details (model walk), routes (routes walk), context/onboard
# (aggregate), analyze_feature (multi-dir scans), turbo_map (model +
# view scan), get_env (app tree scan).
RSpec.describe "E2E: massive Rails app (500 models)", type: :e2e do
  MODEL_COUNT = 500
  # Bumped timeout - tools that introspect every model file or every
  # schema table need more than the default 60 s on a cold-boot Rails app.
  PER_TOOL_TIMEOUT = 180

  before(:all) do
    @builder = build_massive_app
    @cli = E2E::CliRunner.new(@builder)
  end

  # Representative sample of tools that scale with model / table / file count.
  SCALE_CRITICAL_TOOLS = %w[
    schema
    model_details
    routes
    context
    onboard
    analyze_feature
    get_turbo_map
    get_env
  ].freeze

  SCALE_CRITICAL_TOOLS.each do |short|
    it "#{short} completes without crashing on a #{MODEL_COUNT}-model app" do
      args = short == "analyze_feature" ? [ "--feature", "thing" ] : []
      result = @cli.cli_tool(short, args, timeout: PER_TOOL_TIMEOUT)
      expect(result.status.signaled?).to be(false), "#{short} received a signal:\n#{result}"
      expect(result.exit_status).to be < 2, "#{short} crashed (exit #{result.exit_status}):\n#{result}"
      expect(result.crash).to be_nil, "#{short} raised:\n#{result}"
      expect(result.stdout.strip).not_to be_empty, "#{short} produced no stdout"
      # These default answers are paged and stay far under the cap; the example
      # below pins the truncation itself.
      cap = RailsAiContext::Configuration.new.max_tool_response_chars
      expect(result.stdout.length).to be < cap + 5_000, "#{short} returned #{result.stdout.length} chars - tools must cap response size at #{cap}"
    end
  end

  it "schema cuts a full answer for every table at the app's response cap and says so" do
    yml = File.join(@builder.app_path, ".rails-ai-context.yml")
    original = File.exist?(yml) ? File.read(yml) : nil
    cap = 20_000
    File.write(yml, YAML.dump((original ? YAML.safe_load(original) || {} : {}).merge("max_tool_response_chars" => cap)))

    result = @cli.cli_tool("schema", %w[--detail full --limit 600], timeout: PER_TOOL_TIMEOUT)

    expect(result.success?).to be(true), result.to_s
    expect(result.stdout).to match(/_Response truncated \((\d+) chars\)/)
    expect(result.stdout[/_Response truncated \((\d+) chars\)/, 1].to_i).to be > cap
    # The slack covers the truncation footer and the notes that ride after it.
    expect(result.stdout.length).to be < cap + 5_000, "schema returned #{result.stdout.length} chars past a cap of #{cap}"
  ensure
    original ? File.write(yml, original) : FileUtils.rm_f(yml)
  end

  it "the migration actually created all 500 tables" do
    # Query a specific table from the middle of the range. The default
    # `rails_get_schema` response caps output at first-~25 tables (correct
    # behavior for AI-client context windows), so query a single table
    # to verify the fixture built all 500.
    result = @cli.cli_tool("schema", [ "--table", "thing_0250s" ])
    expect(result.success?).to be(true), result.to_s
    expect(result.stdout).to match(/thing_0250/)
    expect(result.stdout).to match(/name.*string|value.*integer/)
  end

  it "rails_get_schema reports the correct total table count in its truncation hint" do
    # The default response includes "all N tables" in a hint - proves
    # the tool knows about every table, even when displaying only the
    # first page.
    result = @cli.cli_tool("schema")
    expect(result.success?).to be(true)
    expect(result.stdout).to match(/501 tables|500 tables/)  # +1 for posts
  end

  private

  def build_massive_app
    builder = E2E::TestAppBuilder.new(
      parent_dir: E2E.root,
      name: "massive_app",
      install_path: :in_gemfile
    )
    # Override the default scaffold step with: scaffold ONE Post model for
    # realism + programmatically generate MODEL_COUNT more tables + MODEL_COUNT
    # model files. Generating via `rails g model` that many times would take
    # many minutes; writing files directly takes seconds.
    count = MODEL_COUNT
    builder.define_singleton_method(:scaffold_sample_model!) do
      in_app("bin/rails", "generate", "scaffold", "Post", "title:string", "body:text", "published:boolean")
      generate_many_models!(count)
      in_app("bin/rails", "db:migrate")
    end
    builder.define_singleton_method(:generate_many_models!) do |n|
      models_dir = File.join(app_path, "app", "models")
      migrate_dir = File.join(app_path, "db", "migrate")
      FileUtils.mkdir_p(models_dir)
      FileUtils.mkdir_p(migrate_dir)

      # Avoid ActiveRecord::DuplicateMigrationVersionError: the scaffold
      # migration written by `rails g scaffold Post` uses Time.now at the
      # same second we'd get here. Find the max existing migration
      # version and add 1 to guarantee a later timestamp.
      existing_versions = Dir.glob(File.join(migrate_dir, "*_*.rb")).map do |f|
        File.basename(f)[/\A(\d+)_/, 1].to_i
      end
      base = [ Time.now.strftime("%Y%m%d%H%M%S").to_i, existing_versions.max.to_i ].max
      timestamp = (base + 1).to_s
      migration_path = File.join(migrate_dir, "#{timestamp}_create_many_tables.rb")

      # Match the migration version to the app's Rails so the file loads on
      # every supported version (Rails 7.0 rejects a "7.1" version string with
      # "Unknown migration version"). Read it from the scaffold migration this
      # app already generated rather than hardcoding a version.
      sample_migration = Dir.glob(File.join(migrate_dir, "*_*.rb")).min
      migration_version = sample_migration &&
        File.read(sample_migration)[/ActiveRecord::Migration\[(\d+\.\d+)\]/, 1]
      migration_version ||= "#{ActiveRecord::VERSION::MAJOR}.#{ActiveRecord::VERSION::MINOR}"

      File.open(migration_path, "w") do |f|
        f.puts "class CreateManyTables < ActiveRecord::Migration[#{migration_version}]"
        f.puts "  def change"
        (1..n).each do |i|
          num = i.to_s.rjust(4, "0")
          f.puts "    create_table :thing_#{num}s do |t|"
          f.puts "      t.string :name"
          f.puts "      t.integer :value"
          f.puts "      t.timestamps"
          f.puts "    end"
        end
        f.puts "  end"
        f.puts "end"
      end

      (1..n).each do |i|
        num = i.to_s.rjust(4, "0")
        File.write(File.join(models_dir, "thing_#{num}.rb"), <<~RUBY)
          class Thing#{num} < ApplicationRecord
          end
        RUBY
      end
    end
    builder.build!
  end
end
