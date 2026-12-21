# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::ConfigIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns cache store as a known value" do
      expect(result[:cache_store]).to be_a(String)
      expect(result[:cache_store]).not_to be_empty
    end

    it "returns session store" do
      expect(result).to have_key(:session_store)
    end

    it "returns timezone as a non-empty string" do
      expect(result[:timezone]).to be_a(String)
      expect(result[:timezone]).not_to be_empty
    end

    it "returns middleware stack as non-empty array of strings" do
      expect(result[:middleware_stack]).to be_an(Array)
      expect(result[:middleware_stack]).not_to be_empty
      expect(result[:middleware_stack]).to all(be_a(String))
    end

    it "returns initializers as array of strings" do
      expect(result[:initializers]).to be_an(Array)
      result[:initializers].each do |init|
        expect(init).to be_a(String)
        expect(init).to end_with(".rb")
      end
    end

    it "returns credentials_configured as boolean" do
      expect(result[:credentials_configured]).to eq(true).or(eq(false))
    end

    it "returns current attributes as array" do
      expect(result[:current_attributes]).to be_an(Array)
    end

    it "returns queue adapter" do
      expect(result[:queue_adapter]).to be_a(String)
    end

    it "returns mailer settings or nil" do
      expect(result[:mailer]).to be_nil.or(be_a(Hash))
    end

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    context "with a CurrentAttributes model" do
      let(:fixture_model) { File.join(Rails.root, "app/models/current.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Current < ActiveSupport::CurrentAttributes
            attribute :user
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects CurrentAttributes classes" do
        expect(result[:current_attributes]).to include("Current")
      end

      it "reads the attributes it declares, their defaults and its reset hooks" do
        File.write(fixture_model, <<~RUBY)
          class Current < ActiveSupport::CurrentAttributes
            attribute :user, :session
            attribute :locale, default: "en"
            resets { Time.zone = nil }
            before_reset :flush
          end
        RUBY

        expect(result[:current_attribute_details]["Current"]).to eq(
          attributes: [ { name: "user" }, { name: "session" }, { name: "locale", default: '"en"' } ],
          hooks: %w[resets before_reset]
        )
      end

      it "filters a credential written as an attribute default" do
        File.write(fixture_model, <<~RUBY)
          class Current < ActiveSupport::CurrentAttributes
            attribute :stripe_key, default: "sk_live_#{'b' * 24}"
          end
        RUBY

        default = result[:current_attribute_details]["Current"][:attributes].first[:default]
        expect(default).not_to include("sk_live_#{'b' * 24}")
        expect(default).to include("[FILTERED]")
      end

      it "filters a plain literal default under a secret's name and keeps the others" do
        File.write(fixture_model, <<~RUBY)
          class Current < ActiveSupport::CurrentAttributes
            attribute :api_token, default: "Zx9kQ2mP7vLrT4wN"
            attribute :password, :locale, default: "hunter2secret"
            attribute :session_token, default: -> { "inline9secret" }
            attribute :refresh_token, default: nil
            attribute :region, default: -> { ENV["REGION"] }
          end
        RUBY

        defaults = result[:current_attribute_details]["Current"][:attributes].to_h { |a| [ a[:name], a[:default] ] }
        expect(defaults).to eq(
          "api_token" => '"[FILTERED]"', "password" => '"[FILTERED]"', "locale" => '"[FILTERED]"',
          "session_token" => "[FILTERED]", "refresh_token" => "nil", "region" => '-> { ENV["REGION"] }'
        )
      end
    end

    context "with a model file that nests the CurrentAttributes class" do
      let(:fixture_model) { File.join(Rails.root, "app/models/holder.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Holder < ApplicationRecord
            class Inner < ActiveSupport::CurrentAttributes
              attribute :user
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "reads the class the file declares first and stops there" do
        expect(result[:current_attributes]).not_to include("Holder", "Holder::Inner")
      end
    end

    context "with a model file whose first class names no superclass" do
      let(:fixture_model) { File.join(Rails.root, "app/models/ledger.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Ledger
          end

          class LedgerCurrent < ActiveSupport::CurrentAttributes
            attribute :book
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "does not look past it to a later class" do
        expect(result[:current_attributes]).not_to include("Ledger", "LedgerCurrent")
      end
    end
  end

  describe "initializers in a subdirectory" do
    let(:init_path) { File.join(Rails.root, "config/initializers/i18n_nested/locale.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(init_path))
      File.write(init_path, "Rails.application.config.i18n.default_locale = :en\n")
    end

    after { FileUtils.rm_rf(File.dirname(init_path)) }

    it "lists them by their path under config/initializers" do
      expect(described_class.new(Rails.application).call[:initializers]).to include("i18n_nested/locale.rb")
    end
  end

  describe "#detect_error_monitoring" do
    around { |example| Dir.mktmpdir { |dir| @root = dir; example.run } }

    def monitoring_for(lock)
      File.write(File.join(@root, "Gemfile.lock"), lock)
      described_class.new(double("app", root: @root)).send(:detect_error_monitoring)
    end

    it "does not report bugsnag for bugsnag-capistrano" do
      lock = <<~LOCK
        GEM
          remote: https://rubygems.org/
          specs:
            bugsnag-capistrano (2.1.0)
      LOCK
      expect(monitoring_for(lock)).to be_nil
    end

    it "reports bugsnag for the bugsnag gem itself" do
      lock = <<~LOCK
        GEM
          remote: https://rubygems.org/
          specs:
            bugsnag (6.27.0)
      LOCK
      expect(monitoring_for(lock)).to eq([ "bugsnag" ])
    end
  end

  describe "models in a pack" do
    let(:pack_model) { File.join(Rails.root, "packs", "billing", "app", "models", "billing", "current.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(pack_model))
      File.write(pack_model, "class Billing::Current < ActiveSupport::CurrentAttributes\n  attribute :account\nend\n")
    end

    after { FileUtils.rm_rf(File.join(Rails.root, "packs")) }

    it "reports a pack's CurrentAttributes class by its declared name" do
      expect(described_class.new(Rails.application).call[:current_attributes]).to include("Billing::Current")
    end
  end
end
