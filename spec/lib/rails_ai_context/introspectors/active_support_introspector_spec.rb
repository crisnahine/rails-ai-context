# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ActiveSupportIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns a Hash without error" do
      expect(result).to be_a(Hash)
      expect(result).not_to have_key(:error)
    end

    it "returns concerns as a Hash keyed by directory" do
      expect(result[:concerns]).to be_a(Hash)
    end

    it "returns deprecators as array" do
      expect(result[:deprecators]).to be_an(Array)
    end

    it "names each deprecator by its registry key when the registry is enumerable" do
      skip "Rails 7.1 added the deprecators registry" unless defined?(ActiveSupport::Deprecation::Deprecators)

      registry = ActiveSupport::Deprecation::Deprecators.new
      registry.extend(Enumerable)
      registry[:zz_billing] = ActiveSupport::Deprecation.new("2.0", "ZzBilling")
      allow(Rails.application).to receive(:deprecators).and_return(registry)

      expect(result[:deprecators]).to eq([ "zz_billing" ])
    end

    it "returns message_verifier_usage as array" do
      expect(result[:message_verifier_usage]).to be_an(Array)
    end

    it "returns tagged_logging as Hash with :configured" do
      expect(result[:tagged_logging]).to be_a(Hash)
      expect(result[:tagged_logging][:configured]).to eq(true).or(eq(false))
    end

    context "with a lambda in config.log_tags" do
      around do |example|
        original = Rails.application.config.log_tags
        Rails.application.config.log_tags = [ :request_id, ->(req) { req.subdomain } ]
        example.run
      ensure
        Rails.application.config.log_tags = original
      end

      # Rails calls the Proc with each request; its inspect string carries a fresh address and an absolute path.
      it "marks the lambda the same way on every run" do
        expect(result[:tagged_logging][:tags]).to eq([ "request_id", "[UNAVAILABLE: computed at request time]" ])
      end
    end

    it "returns common on_load hooks as array" do
      expect(result[:on_load_hooks]).to be_an(Array)
    end

    it "returns cache_usage with a :store key" do
      expect(result[:cache_usage]).to be_a(Hash)
      expect(result[:cache_usage][:store]).to be_a(String)
    end

    context "when a concern file exists" do
      let(:concerns_dir) { File.join(Rails.root, "app/models/concerns") }
      let(:concern_path) { File.join(concerns_dir, "test_trackable.rb") }

      before do
        FileUtils.mkdir_p(concerns_dir)
        File.write(concern_path, <<~RUBY)
          module TestTrackable
            extend ActiveSupport::Concern

            included do
              scope :tracked, -> { where.not(tracked_at: nil) }
            end

            class_methods do
              def track_all!
              end
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(concern_path) }

      it "lists the concern under app/models/concerns with expected flags" do
        entries = result[:concerns]["app/models/concerns"]
        expect(entries).to be_an(Array)
        concern = entries.find { |e| e[:name] == "TestTrackable" }
        expect(concern).not_to be_nil
        expect(concern[:uses_active_support_concern]).to eq(true)
        expect(concern[:class_methods_block]).to eq(true)
      end

      # Two concerns of the same basename in different namespaces printed as
      # one name, and a reader could not tell which module was meant.
      it "names a namespaced concern by its path below the concerns directory" do
        nested = File.join(concerns_dir, "test_edition")
        FileUtils.mkdir_p(nested)
        File.write(File.join(nested, "test_trackable.rb"), <<~RUBY)
          module TestEdition
            module TestTrackable
              extend ActiveSupport::Concern
            end
          end
        RUBY

        names = result[:concerns]["app/models/concerns"].map { |e| e[:name] }

        expect(names).to include("TestEdition::TestTrackable", "TestTrackable")
      ensure
        FileUtils.rm_rf(nested)
      end

      # Each module reads its own body: Ruby runs a nested module's `included` block for its own includers only.
      it "reads each concern of a file from its own module, nested modules left out" do
        paths = {
          "test_outer.rb" => <<~RUBY,
            module TestOuter
              extend ActiveSupport::Concern
              included do
                has_many :things
              end

              module Helpers
                extend ActiveSupport::Concern
                included do
                  has_many :helpers
                end
              end
            end
          RUBY
          "test_prefixed.rb" => <<~RUBY,
            module TestPrefixed
              def self.table_name_prefix
                "test_prefixed_"
              end

              module Alpha
                extend ActiveSupport::Concern
                included do
                  has_many :alphas
                end
              end
            end
          RUBY
          "test_built.rb" => <<~RUBY
            module TestBuilt
              def self.helper; end

              Alpha = Module.new do
                extend ActiveSupport::Concern
                included do
                  has_many :alphas
                end
              end
            end
          RUBY
        }.to_h { |file, source| [ File.join(concerns_dir, file), source ] }
        paths.each { |path, source| File.write(path, source) }

        entries = described_class.new(Rails.application).call[:concerns]["app/models/concerns"]
        read = %w[TestOuter TestOuter::Helpers TestPrefixed TestPrefixed::Alpha TestBuilt TestBuilt::Alpha].to_h do |name|
          entry = entries.find { |e| e[:name] == name }
          [ name, [ entry[:uses_active_support_concern] || false, entry[:included_blocks] ] ]
        end

        expect(read).to eq("TestOuter" => [ true, 1 ], "TestOuter::Helpers" => [ true, 1 ],
                           "TestPrefixed" => [ false, 0 ], "TestPrefixed::Alpha" => [ true, 1 ],
                           "TestBuilt" => [ false, 0 ], "TestBuilt::Alpha" => [ true, 1 ])
      ensure
        paths&.each_key { |path| FileUtils.rm_f(path) }
      end

      # A namespace's file holds its modules; the namespace is no mixin, whatever its modules are.
      it "lists the modules a namespace-only file holds, not the namespace" do
        path = File.join(concerns_dir, "test_store.rb")
        File.write(path, "module TestStore\n  module Helpers\n    def helper; end\n  end\nend\n")

        names = described_class.new(Rails.application).call[:concerns]["app/models/concerns"].map { |e| e[:name] }

        expect(names).to include("TestStore::Helpers")
        expect(names).not_to include("TestStore")
      ensure
        FileUtils.rm_f(path)
      end

      it "lists the modules a file of Module.new writes holds, not the namespace" do
        path = File.join(concerns_dir, "test_built_store.rb")
        File.write(path, "module TestBuiltStore\n  Inner = Module.new do\n    extend ActiveSupport::Concern\n  end\nend\n")

        names = described_class.new(Rails.application).call[:concerns]["app/models/concerns"].map { |e| e[:name] }

        expect(names).to include("TestBuiltStore::Inner")
        expect(names).not_to include("TestBuiltStore")
      ensure
        FileUtils.rm_f(path)
      end

      # Some apps keep every ActiveModel validator in app/models/concerns.
      # None of them is a module, and all of them read as "plain module".
      it "says a class in the concerns directory is a class" do
        validator_path = File.join(concerns_dir, "email_validator.rb")
        File.write(validator_path, <<~RUBY)
          class EmailValidator < ActiveModel::Validator
            def validate(record); end
          end
        RUBY

        entry = described_class.new(Rails.application).call[:concerns]["app/models/concerns"]
          .find { |e| e[:name] == "EmailValidator" }

        expect(entry[:kind]).to eq("class")
        expect(entry[:superclass]).to eq("ActiveModel::Validator")
      ensure
        FileUtils.rm_f(validator_path)
      end

      it "leaves an excluded concern out of the registry" do
        original = RailsAiContext.configuration.excluded_concerns
        RailsAiContext.configuration.excluded_concerns = [ /TestTrackable/ ]

        entries = described_class.new(Rails.application).call[:concerns]["app/models/concerns"]

        expect(Array(entries).map { |e| e[:name] }).not_to include("TestTrackable")
      ensure
        RailsAiContext.configuration.excluded_concerns = original
      end
    end
  end
  # Deprecators, load hooks and the cache store live in a running process.
  # Returning [] for them without a boot rendered as "this app has none".
  describe "#static_call" do
    subject(:result) { described_class.new(RailsAiContext::StaticApp.new(Dir.pwd)).static_call }

    it "marks the deprecators registry unavailable" do
      expect(result[:deprecators]).to eq({ unavailable: RailsAiContext::Introspectors::StaticTier.unavailable_reason })
    end

    it "marks the on_load hooks unavailable" do
      expect(result[:on_load_hooks]).to eq({ unavailable: RailsAiContext::Introspectors::StaticTier.unavailable_reason })
    end

    it "marks the cache store unavailable" do
      expect(result[:cache_usage]).to eq({ unavailable: RailsAiContext::Introspectors::StaticTier.unavailable_reason })
    end

    it "lists a concern file an unbooted app holds" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/models/concerns"))
        File.write(File.join(dir, "app/models/concerns/trackable.rb"),
                   "module Trackable\n  extend ActiveSupport::Concern\n  included do\n  end\nend\n")
        concerns = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:concerns]
        expect(concerns["app/models/concerns"]).to contain_exactly(
          a_hash_including(name: "Trackable", file: "app/models/concerns/trackable.rb", uses_active_support_concern: true, included_blocks: 1)
        )
      end
    end

    it "reads a TaggedLogging initializer in a subfolder and marks the tags unavailable" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config/initializers/log"))
        File.write(File.join(dir, "config/initializers/log/tagged.rb"), "Rails.logger = ActiveSupport::TaggedLogging.new(Logger.new(STDOUT))\n")
        tagged = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tagged_logging]
        expect(tagged).to eq(configured: true, initializer: "config/initializers/log/tagged.rb",
                             tags: { unavailable: RailsAiContext::Introspectors::StaticTier.unavailable_reason })
      end
    end

    it "does not count a commented-out TaggedLogging line as configured" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config/initializers"))
        File.write(File.join(dir, "config/initializers/logging.rb"), "# Rails.logger = ActiveSupport::TaggedLogging.new(Logger.new(STDOUT))\n")
        tagged = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:tagged_logging]
        expect(tagged).to eq(configured: false, tags: { unavailable: RailsAiContext::Introspectors::StaticTier.unavailable_reason })
      end
    end

    it "does not take a comment naming ActiveSupport::Concern as the module extending it" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/models/concerns"))
        File.write(File.join(dir, "app/models/concerns/sluggable.rb"), <<~RUBY)
          # Not an ActiveSupport::Concern on purpose: its hook runs on every include.
          module Sluggable
            def self.included(base); end
          end
        RUBY
        concerns = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:concerns]
        entry = concerns.values.flatten.find { |e| e[:name] == "Sluggable" }
        expect(entry).not_to have_key(:uses_active_support_concern)
      end
    end
  end

  describe "message verifier usage" do
    it "lists Rails.application.message_verifier calls and skips a file that only rescues InvalidSignature" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/models"))
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        FileUtils.mkdir_p(File.join(dir, "lib/crypto"))
        File.write(File.join(dir, "app/models/user.rb"), <<~RUBY)
          class User < ApplicationRecord
            def unsubscribe_token
              Rails.application.message_verifier(:unsubscribe).generate(id)
            end

            def reset_token = Rails.application.message_verifiers["reset"].generate(id)
          end
        RUBY
        File.write(File.join(dir, "app/controllers/passwords_controller.rb"), <<~RUBY)
          class PasswordsController < ApplicationController
            def edit
            rescue ActiveSupport::MessageVerifier::InvalidSignature
              redirect_to root_path
            end
          end
        RUBY
        File.write(File.join(dir, "lib/crypto/box.rb"), "BOX = ActiveSupport::MessageEncryptor.new(KEY)\n")
        File.write(File.join(dir, "lib/crypto/blob_key.rb"), "def blob(key) = ActiveStorage.verifier.verified(key, purpose: :blob_key)\n")
        File.write(File.join(dir, "app/models/note.rb"),
                   "# MessageVerifier later, and message_verifier too\nclass Note\n  LABEL = \"MessageEncryptor\"\nend\n")
        allow(introspector).to receive(:root).and_return(dir)

        expect(introspector.send(:extract_message_verifier_usage)).to eq([
          { file: "lib/crypto/blob_key.rb", encryptor: false, verifier: true },
          { file: "lib/crypto/box.rb", encryptor: true, verifier: false },
          { file: "app/models/user.rb", encryptor: false, verifier: true }
        ])
      end
    end
  end

  describe "notification subscriptions" do
    def subscriptions(files)
      Dir.mktmpdir do |dir|
        write_files(dir, files)
        app = RailsAiContext::StaticApp.new(dir)
        booted = described_class.new(app).send(:scan_sources)[:notification_subscriptions]
        static = described_class.new(app).static_call[:notification_subscriptions]
        expect(static).to eq(booted)
        static
      end
    end

    it "lets a failing walk raise instead of dropping the file from both lists" do
      allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk_source).and_raise(NoMethodError, "broken listener")

      expect {
        subscriptions("config/initializers/notifications.rb" => "ActiveSupport::Notifications.subscribe(\"sql.active_record\") { |e| }\n")
      }.to raise_error(NoMethodError, "broken listener")
    end

    it "lists each event the app subscribes to, with the file and line" do
      result = subscriptions(
        "config/initializers/notifications.rb" => <<~RUBY,
          ActiveSupport::Notifications.subscribe("process_action.action_controller") { |event| }
          ActiveSupport::Notifications.monotonic_subscribe(/cache_.*/) { |event| }
        RUBY
        "app/subscribers/request_subscriber.rb" => <<~RUBY
          class RequestSubscriber < ActiveSupport::Subscriber
            attach_to :action_controller
            def process_action(event); end
            private
            def helper; end
          end
        RUBY
      )

      expect(result).to eq([
        { event: "process_action.action_controller", via: "RequestSubscriber.attach_to", file: "app/subscribers/request_subscriber.rb", line: 2 },
        { event: "process_action.action_controller", via: "subscribe", file: "config/initializers/notifications.rb", line: 1 },
        { event: "/cache_.*/", via: "monotonic_subscribe", file: "config/initializers/notifications.rb", line: 2 }
      ])
    end

    it "reads attach_to called on the class after it, one event per public method the file defines" do
      result = subscriptions(
        "app/subscribers/ar_subscriber.rb" => <<~RUBY,
          class ArSubscriber < ActiveSupport::LogSubscriber
            def sql(event); end
            def instantiation(event); end
          end
          ArSubscriber.attach_to :active_record
        RUBY
        "config/initializers/remote.rb" => "Audit::RemoteSubscriber.attach_to :action_mailer\n",
        "app/subscribers/self_subscriber.rb" => <<~RUBY
          class SelfSubscriber < ActiveSupport::Subscriber
            self.attach_to :x
            def a(event); end
          end
        RUBY
      )

      expect(result).to eq([
        { event: "instantiation.active_record", via: "ArSubscriber.attach_to", file: "app/subscribers/ar_subscriber.rb", line: 5 },
        { event: "sql.active_record", via: "ArSubscriber.attach_to", file: "app/subscribers/ar_subscriber.rb", line: 5 },
        { event: "a.x", via: "SelfSubscriber.attach_to", file: "app/subscribers/self_subscriber.rb", line: 2 },
        { event: "every public method of Audit::RemoteSubscriber, as <method>.action_mailer", via: "Audit::RemoteSubscriber.attach_to", file: "config/initializers/remote.rb", line: 1 }
      ])
    end

    it "gives each bare attach_to to the class it is written in, with that class's methods" do
      result = subscriptions(
        "app/subscribers/subs.rb" => <<~RUBY
          class Ops::FirstSubscriber < ActiveSupport::Subscriber
            def sql(event); end
            attach_to :active_record
          end
          module Ops
            class SecondSubscriber < ActiveSupport::Subscriber
              def deliver(event); end
              attach_to :action_mailer
            end
          end
        RUBY
      )

      expect(result).to eq([
        { event: "sql.active_record", via: "Ops::FirstSubscriber.attach_to", file: "app/subscribers/subs.rb", line: 3 },
        { event: "deliver.action_mailer", via: "Ops::SecondSubscriber.attach_to", file: "app/subscribers/subs.rb", line: 8 }
      ])
    end

    it "reads every file of app/, however many models sort ahead of app/subscribers" do
      models = (1..2001).to_h { |i| [ "app/models/m#{i}.rb", "class M#{i}; end\n" ] }
      result = subscriptions(models.merge(
        "app/subscribers/order_subscriber.rb" => "class OrderSubscriber < ActiveSupport::Subscriber\n  attach_to :orders\n  def placed(event); end\nend\n"
      ))

      expect(result).to eq([ { event: "placed.orders", via: "OrderSubscriber.attach_to", file: "app/subscribers/order_subscriber.rb", line: 2 } ])
    end

    it "ignores a subscribe call on anything but Notifications, and survives a file it cannot parse" do
      result = subscriptions(
        "app/models/newsletter.rb" => "class Newsletter\n  def go = Mailchimp.subscribe(\"x\")\nend\n",
        "lib/broken.rb" => "ActiveSupport::Notifications.subscribe(\"a.b\") {\n",
        "lib/all.rb" => "ActiveSupport::Notifications.subscribe { |e| }\n"
      )

      expect(result.map { |r| r[:event] }).not_to include("x")
      expect(result).to include({ event: "every event", via: "subscribe", file: "lib/all.rb", line: 1 })
    end
  end
end
