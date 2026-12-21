# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::SourceIntrospector do
  describe ".from_source" do
    subject(:result) { described_class.from_source(source) }

    context "with a full model" do
      let(:source) do
        <<~RUBY
          class User < ApplicationRecord
            has_many :posts, dependent: :destroy
            has_one :profile
            belongs_to :organization

            validates :email, presence: true, uniqueness: true
            validate :custom_check

            scope :active, -> { where(active: true) }
            scope :admins, -> { where(role: :admin) }

            enum :role, { admin: 0, member: 1 }, prefix: true

            before_save :normalize_email
            after_create :send_welcome

            has_secure_password
            encrypts :ssn, deterministic: true
            normalizes :email, with: ->(e) { e.strip.downcase }
            delegate :company_name, to: :organization

            def full_name
              "\#{first_name} \#{last_name}"
            end

            def self.search(query)
              where("name LIKE ?", "%\#{query}%")
            end

            private

            def normalize_email
              self.email = email.downcase
            end
          end
        RUBY
      end

      it "extracts associations" do
        assocs = result[:associations]
        expect(assocs.size).to eq(3)
        expect(assocs).to include(a_hash_including(type: "has_many", name: :posts))
        expect(assocs).to include(a_hash_including(type: "has_one", name: :profile))
        expect(assocs).to include(a_hash_including(type: "belongs_to", name: :organization))
      end

      it "includes association options" do
        has_many = result[:associations].find { |a| a[:name] == :posts }
        expect(has_many[:options]).to eq({ dependent: :destroy })
      end

      it "includes confidence for associations" do
        result[:associations].each do |assoc|
          expect(assoc[:confidence]).to eq("[VERIFIED]").or eq("[INFERRED]")
        end
      end

      it "includes line locations" do
        result[:associations].each do |assoc|
          expect(assoc[:location]).to be_a(Integer)
          expect(assoc[:location]).to be > 0
        end
      end

      it "extracts validations" do
        vals = result[:validations]
        presence_val = vals.find { |v| v[:kind] == "presence" }
        expect(presence_val).not_to be_nil
        expect(presence_val[:attributes]).to include("email")
      end

      it "extracts custom validates" do
        customs = result[:validations].select { |v| v[:kind] == "custom" }
        expect(customs.map { |v| v[:attributes] }.flatten).to include("custom_check")
      end

      it "extracts scopes" do
        scopes = result[:scopes]
        expect(scopes.size).to eq(2)
        expect(scopes.map { |s| s[:name] }).to contain_exactly("active", "admins")
      end

      it "extracts enums with values and options" do
        enums = result[:enums]
        expect(enums.size).to eq(1)
        expect(enums.first[:name]).to eq("role")
        expect(enums.first[:values]).to eq({ admin: 0, member: 1 })
        expect(enums.first[:options]).to include(prefix: true)
      end

      it "extracts callbacks" do
        cbs = result[:callbacks]
        expect(cbs).to include(a_hash_including(type: "before_save", method: "normalize_email"))
        expect(cbs).to include(a_hash_including(type: "after_create", method: "send_welcome"))
      end

      it "extracts macros" do
        macros = result[:macros]
        expect(macros).to include(a_hash_including(macro: :has_secure_password))
        expect(macros).to include(a_hash_including(macro: :encrypts, attribute: "ssn"))
        expect(macros).to include(a_hash_including(macro: :normalizes, attribute: "email"))
        expect(macros).to include(a_hash_including(macro: :delegate))
      end

      it "extracts public methods" do
        methods = result[:methods]
        public_instance = methods.select { |m| m[:scope] == :instance && m[:visibility] == :public }
        public_class    = methods.select { |m| m[:scope] == :class && m[:visibility] == :public }
        private_methods = methods.select { |m| m[:visibility] == :private }

        expect(public_instance.map { |m| m[:name] }).to include("full_name")
        expect(public_class.map { |m| m[:name] }).to include("search")
        expect(private_methods.map { |m| m[:name] }).to include("normalize_email")
      end
    end

    context "with empty source" do
      let(:source) { "class Empty < ApplicationRecord; end" }

      it "returns empty arrays for all keys" do
        expect(result[:associations]).to be_empty
        expect(result[:validations]).to be_empty
        expect(result[:scopes]).to be_empty
        expect(result[:enums]).to be_empty
        expect(result[:callbacks]).to be_empty
        expect(result[:macros]).to be_empty
      end
    end

    context "with multi-line associations" do
      let(:source) do
        <<~RUBY
          class Order < ApplicationRecord
            has_many :items,
              class_name: "OrderItem",
              dependent: :destroy,
              inverse_of: :order
          end
        RUBY
      end

      it "parses multi-line options correctly" do
        assoc = result[:associations].first
        expect(assoc[:name]).to eq(:items)
        expect(assoc[:options][:dependent]).to eq(:destroy)
        expect(assoc[:options][:class_name]).to eq("OrderItem")
        expect(assoc[:options][:inverse_of]).to eq(:order)
      end
    end

    context "with a custom listener map" do
      it "returns only the requested listeners" do
        source = <<~RUBY
          class User < ApplicationRecord
            has_many :posts
            encrypts :ssn
          end
        RUBY

        result = described_class.walk_source(source, {
          associations: RailsAiContext::Introspectors::Listeners::AssociationsListener,
          macros: RailsAiContext::Introspectors::Listeners::MacrosListener
        })

        expect(result).to have_key(:associations)
        expect(result).to have_key(:macros)
        expect(result).not_to have_key(:validations)
        expect(result[:associations].first[:name]).to eq(:posts)
        expect(result[:macros].first[:macro]).to eq(:encrypts)
      end
    end

    context "with legacy enum syntax" do
      let(:source) do
        <<~RUBY
          class Post < ApplicationRecord
            enum status: { draft: 0, published: 1, archived: 2 }
          end
        RUBY
      end

      it "extracts legacy enum definitions" do
        enums = result[:enums]
        expect(enums.size).to eq(1)
        expect(enums.first[:name]).to eq("status")
        expect(enums.first[:values]).to include(draft: 0, published: 1, archived: 2)
      end
    end

    context "with a class object as a callback target" do
      let(:source) do
        <<~RUBY
          class Status < ApplicationRecord
            around_create Social::Snowflake::Callbacks
            before_save :normalize
          end
        RUBY
      end

      it "reports an around callback whose target is a class object" do
        expect(result[:callbacks]).to include(
          a_hash_including(type: "around_create", method: "Social::Snowflake::Callbacks")
        )
      end
    end
  end

  describe ".walk" do
    it "parses a file path with a custom listener map" do
      path = File.join(Rails.root, "app/models/user.rb")
      result = described_class.walk(path, {
        associations: RailsAiContext::Introspectors::Listeners::AssociationsListener
      })

      expect(result[:associations]).to be_an(Array)
      expect(result[:associations]).not_to be_empty
    end
  end

  describe ".walk_source" do
    it "defaults to LISTENER_MAP when no map given" do
      source = <<~RUBY
        class Post < ApplicationRecord
          belongs_to :user
          validates :title, presence: true
        end
      RUBY

      result = described_class.walk_source(source)
      expect(result).to have_key(:associations)
      expect(result).to have_key(:validations)
    end

    it "returns empty arrays on parse failure" do
      result = described_class.walk_source("this is not valid ruby {{{{", {
        macros: RailsAiContext::Introspectors::Listeners::MacrosListener
      })
      expect(result[:macros]).to eq([])
    end

    # Listeners that track block scope pop their stack on the leave event.
    # Register that event here or every scope stays open for the rest of the
    # file, and siblings after a block inherit its prefix.
    it "closes a routes namespace so later routes keep their own path" do
      source = <<~RUBY
        Rails.application.routes.draw do
          namespace :admin do
            resources :posts, only: [:index]
          end
          resources :comments, only: [:index]
        end
      RUBY

      routes = described_class.walk_source(source, {
        routes: RailsAiContext::Introspectors::Listeners::RoutesDslListener
      })[:routes].select { |r| r[:type] == :route }

      expect(routes.map { |r| r[:path] }).to contain_exactly("/admin/posts", "/comments")
    end

    it "closes a Gemfile group so later gems are ungrouped" do
      source = <<~RUBY
        source "https://rubygems.org"
        group :development, :test do
          gem "debug"
        end
        gem "puma"
      RUBY

      gems = described_class.walk_source(source, {
        gemfile: RailsAiContext::Introspectors::Listeners::GemfileDslListener
      })[:gemfile].select { |e| e[:type] == :gem }

      expect(gems.find { |g| g[:name] == "debug" }[:groups]).to eq([ :development, :test ])
      expect(gems.find { |g| g[:name] == "puma" }[:groups]).to eq([])
    end

    it "fires an instance-variable handler, not only the events the walk happens to know" do
      listener = Class.new(RailsAiContext::Introspectors::Listeners::BaseListener) do
        def on_instance_variable_write_node_enter(node)
          @results << node.name.to_s
        end
      end.new
      described_class.walk_source("@post = Post.find(1)", { ivars: -> { listener } })

      expect(listener.results).to eq([ "@post" ])
    end

    it "lets a bad handler name out rather than degrading to empty results" do
      broken = Class.new(RailsAiContext::Introspectors::Listeners::BaseListener) do
        def on_call_node_entr(node); end
      end

      expect { described_class.walk_source("foo(1)", { broken: broken }) }
        .to raise_error(RailsAiContext::Introspectors::ListenerRegistration::UnknownEventError)
    end

    # The tree is parsed before the walk, so a raise here is a listener's bug;
    # read as empty results, a model would seem to declare nothing at all.
    it "lets a listener's error out rather than emptying every key" do
      broken = Class.new(RailsAiContext::Introspectors::Listeners::BaseListener) do
        def on_call_node_enter(node) = raise(ArgumentError, "listener bug")
      end

      expect {
        described_class.walk_source("class A < ApplicationRecord\n  has_many :bs\nend\n", {
          associations: RailsAiContext::Introspectors::Listeners::AssociationsListener, broken: broken
        })
      }.to raise_error(ArgumentError, "listener bug")
    end

    it "fires a handler a listener only inherits" do
      listener = RailsAiContext::Introspectors::Listeners::VariantCallListener.new
      described_class.walk_source("image.variant(:thumb)", { variants: -> { listener } })

      expect(listener.results.map { |r| r[:method] }).to eq([ "variant" ])
    end
  end
end
