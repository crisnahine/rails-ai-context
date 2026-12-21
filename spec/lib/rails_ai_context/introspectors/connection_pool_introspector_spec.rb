# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ConnectionPoolIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns a Hash without error" do
      expect(result).to be_a(Hash)
      expect(result).not_to have_key(:error)
    end

    it "returns databases as array" do
      expect(result[:databases]).to be_an(Array)
    end

    it "reports at least one database in a Rails test app" do
      expect(result[:databases]).not_to be_empty
    end

    it "each database entry has name and adapter" do
      entry = result[:databases].first
      expect(entry[:name]).to be_a(String)
      expect(entry[:adapter]).to be_a(String)
    end

    # The fixture's database.yml has no pool or adapter keys, so this config carries them:
    # if Rails renames `configuration_hash` or changes its shape, both come back empty and this fails.
    it "reads pool and adapter settings from the database config" do
      configurations = ActiveRecord::DatabaseConfigurations.new(
        Rails.env => { "primary" => { "adapter" => "sqlite3", "database" => ":memory:", "pool" => 7,
                                      "checkout_timeout" => 3, "prepared_statements" => false, "encoding" => "utf8" } }
      )
      allow(ActiveRecord::Base).to receive(:configurations).and_return(configurations)

      entry = described_class.new(Rails.application).call[:databases].first

      expect(entry[:pool_config]).to eq(pool: 7, checkout_timeout: 3)
      expect(entry[:adapter_options]).to eq(prepared_statements: false, encoding: "utf8")
    end

    it "lists a replica, which configs_for hides unless asked" do
      configurations = ActiveRecord::DatabaseConfigurations.new(
        Rails.env => { "primary" => { "adapter" => "sqlite3", "database" => ":memory:" },
                       "replica" => { "adapter" => "sqlite3", "database" => ":memory:", "replica" => true } }
      )
      allow(ActiveRecord::Base).to receive(:configurations).and_return(configurations)

      databases = described_class.new(Rails.application).call[:databases]

      expect(databases.map { |d| [ d[:name], d[:replica] ] }).to eq([ [ "primary", false ], [ "replica", true ] ])
    end

    it "returns pool_handlers as array" do
      expect(result[:pool_handlers]).to be_an(Array)
    end

    it "skips a role whose pool list raises" do
      handler = ActiveRecord::Base.connection_handler
      writing = handler.connection_pool_list(:writing).size
      allow(handler).to receive(:connection_pool_list).and_call_original
      allow(handler).to receive(:connection_pool_list).with(:reading).and_raise(ArgumentError)

      expect(result[:pool_handlers]).to eq([ { role: "writing", pool_count: writing } ])
    end

    context "when a nested initializer wires the ShardSelector" do
      let(:init_path) { File.join(Rails.root, "config/initializers/db/shards_nested.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, "Rails.application.config.middleware.use ActiveRecord::Middleware::ShardSelector\n")
      end

      after { FileUtils.rm_rf(File.dirname(init_path)) }

      it "reports the selector" do
        allow(Rails.application.middleware).to receive(:any?).and_return(false)
        expect(result[:automatic_shard_selector]).to be(true)
      end
    end

    context "when an initializer only names the ShardSelector in comments or switches roles" do
      let(:init_path) { File.join(Rails.root, "config/initializers/db/multi_db.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          # Inserts middleware to perform automatic shard swapping. The `shard_selector` hash
          # can be used to pass options to the `ShardSelector` middleware.
          ActiveRecord::Base.connected_to role: :reading do
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.dirname(init_path)) }

      it "does not report the selector" do
        allow(Rails.application.middleware).to receive(:any?).and_return(false)
        expect(result[:automatic_shard_selector]).to be(false)
      end
    end

    it "automatic_shard_selector is boolean" do
      expect(result[:automatic_shard_selector]).to eq(true).or(eq(false))
    end

    context "when ActiveRecord is undefined" do
      before { hide_const("ActiveRecord::Base") }

      it "returns skipped: true" do
        expect(result[:skipped]).to eq(true)
      end
    end
  end
end
