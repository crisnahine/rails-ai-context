# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetModelDetails do
  before { described_class.reset_cache! }

  let(:models) do
    {
      "User" => {
        table_name: "users",
        associations: [
          { type: "has_many", name: "posts", dependent: "destroy" },
          { type: "has_many", name: "comments", dependent: "destroy" }
        ],
        validations: [
          { kind: "presence", attributes: [ "email" ], options: {} }
        ],
        enums: { "role" => { "member" => 0, "admin" => 1 } },
        scopes: [
          { name: "active", body: "where(active: true)" },
          { name: "admins", body: "where(role: :admin)" }
        ],
        callbacks: {}
      },
      "Post" => {
        table_name: "posts",
        associations: [
          { type: "belongs_to", name: "user" },
          { type: "has_many", name: "comments", dependent: "destroy" }
        ],
        validations: [
          { kind: "presence", attributes: [ "title" ], options: {} }
        ]
      },
      "Comment" => {
        table_name: "comments",
        associations: [
          { type: "belongs_to", name: "post" },
          { type: "belongs_to", name: "user" }
        ],
        validations: [
          { kind: "presence", attributes: [ "body" ], options: {} }
        ]
      }
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({ models: models })
  end

  describe "a model method delayed_job runs in the background" do
    it "is named with its options" do
      allow(described_class).to receive(:cached_context).and_return({
        models: models,
        jobs: { async_methods: [ { owner: "User", method: "send_welcome", file: "app/models/user.rb:3", options: "priority: 20" } ] }
      })

      text = described_class.call(model: "User").content.first[:text]

      expect(text).to include("## Runs in the background (delayed_job)\n- `send_welcome` [priority: 20]: every call is queued by `handle_asynchronously` (`app/models/user.rb:3`)")
    end
  end

  describe ".call with no params" do
    it "reads a junk detail as standard" do
      text = described_class.call(detail: "verbose").content.first[:text]

      expect(text).to include("Models (3)")
      expect(text).not_to include("Available models")
    end

    it "defaults to standard detail level" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Models (3)")
      expect(text).to include("**User**")
      expect(text).to include("associations")
    end

    # Every model tying on association count is normal once plugin models
    # land, and with no tie-break the page order followed the payload's.
    it "breaks a tie on association count by name" do
      tied = %w[Zebra Alpha Mango Beta].each_with_object({}) do |name, h|
        h[name] = { table_name: name.downcase, associations: [ { type: "belongs_to", name: "user" } ], validations: [] }
      end
      allow(described_class).to receive(:cached_context).and_return({ models: tied })

      text = described_class.call(detail: "summary").content.first[:text]
      listed = text.lines.grep(/\A- \w+$/).map(&:strip)

      expect(listed).to eq([ "- Alpha", "- Beta", "- Mango", "- Zebra" ])
    end

    it "lists the most connected model first" do
      ranked = { "Alpha" => 1, "Mango" => 3, "Zebra" => 2 }.each_with_object({}) do |(name, count), h|
        h[name] = { table_name: name.downcase, associations: Array.new(count) { |i| { type: "belongs_to", name: "a#{i}" } }, validations: [] }
      end
      allow(described_class).to receive(:cached_context).and_return({ models: ranked })

      text = described_class.call(detail: "summary").content.first[:text]
      listed = text.lines.grep(/\A- \w+$/).map(&:strip)

      expect(listed).to eq([ "- Mango", "- Zebra", "- Alpha" ])
    end
  end

  describe "a Paperclip attachment" do
    it "names the macro and the attachment, not its options" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "media_attachment.rb"), <<~RUBY)
          class MediaAttachment < ApplicationRecord
            has_attached_file :file, styles: ->(f) { file_styles(f) }, processors: ->(f) { file_processors(f) }
            has_attached_file :thumbnail
          end
        RUBY
        models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(models: models)

        text = described_class.call(model: "MediaAttachment").content.first[:text]

        expect(text).to include("## Macros\n- `has_attached_file :file`\n- `has_attached_file :thumbnail`")
        expect(text).not_to include("file_styles")
      end
    end
  end

  describe "an app that does not load Active Record" do
    it "says there is no such model without claiming the class exists" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/application.rb"), "require \"rails\"\nrequire \"active_model/railtie\"\n# require \"active_record/railtie\"\nrequire \"action_controller/railtie\"\n")
        allow(described_class).to receive(:rails_app).and_return(double(root: Pathname.new(dir)))
        allow(described_class).to receive(:cached_context).and_return({ models: {} })

        text = described_class.call(model: "Contact").content.first[:text]

        expect(text).to include("No Active Record model named Contact: this app does not load Active Record.")
        expect(text).not_to include("Recovery")
      end
    end
  end

  describe "a model a gem defines" do
    let(:source) { "module FakeGemSpace\n  class Version < ActiveRecord::Base\n    self.table_name = \"versions\"\n  end\nend\n" }

    it "says which gem defines it and where, booted" do
      with_fake_gem({ "lib/fake_gem/version.rb" => source }, constants: %w[FakeGemSpace]) do
        text = described_class.call(model: "FakeGemSpace::Version").content.first[:text]

        expect(text).to start_with("Model 'FakeGemSpace::Version' is not in the app: the fake_gem gem (1.0) defines it, " \
                                   "in `fake_gem-1.0/lib/fake_gem/version.rb`. What it holds is not listed here.")
        expect(text).not_to include("Did you mean")
      end
    end

    it "says not found, and that a gem may define it, static" do
      with_fake_gem({ "lib/fake_gem/version.rb" => source }, constants: %w[FakeGemSpace]) do
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        allow(described_class).to receive(:cached_context).and_return(models: { "Post" => { table_name: "posts" } })

        text = described_class.call(model: "FakeGemSpace::Version").content.first[:text]

        expect(text).to include("Model 'FakeGemSpace::Version' not found.")
        expect(text).to include("_Only the app's own files are read here; a gem may define it, which is read only with the app booted._")
        expect(text).not_to include("fake_gem")
      end
    end

    it "says a name under a namespace registered but not loaded was not read, booted, without asking for a boot" do
      Dir.mktmpdir do |dir|
        Object.autoload(:ZzPendingSpace, File.join(dir, "zz_pending_space"))

        text = described_class.call(model: "ZzPendingSpace::Ghost").content.first[:text]

        expect(text).to include("Model 'ZzPendingSpace::Ghost' not found.",
                                "_The name is registered to autoload but not loaded yet, so what defines it was not read._")
        expect(text).not_to include("booted")
        expect(Object.autoload?(:ZzPendingSpace)).to eq(File.join(dir, "zz_pending_space"))
      ensure
        Object.send(:remove_const, :ZzPendingSpace) if Object.autoload?(:ZzPendingSpace)
      end
    end
  end

  describe ".call with model not found" do
    it "returns a not-found response with available models" do
      result = described_class.call(model: "Nonexistent")
      text = result.content.first[:text]
      expect(text).to include("not found")
      expect(text).to include("Available:")
      expect(text).to include("User")
    end

    it "provides a recovery tool hint" do
      result = described_class.call(model: "Nonexistent")
      text = result.content.first[:text]
      expect(text).to include("rails_get_model_details")
    end

    it "suggests a close match via fuzzy matching" do
      result = described_class.call(model: "Userr")
      text = result.content.first[:text]
      expect(text).to include("Did you mean")
      expect(text).to include("User")
    end
  end

  # A composite key reads as plain columns unless it is named; Order.find(1) is wrong for one.
  describe "the primary key" do
    it "names the table's key, composite or custom" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Order" => { table_name: "orders" } },
        schema: { tables: { "orders" => {
          primary_key: %w[shop_id id],
          columns: [ { name: "shop_id", type: "integer", primary_key: true }, { name: "id", type: "integer", primary_key: true },
                     { name: "number", type: "string" } ]
        } } }
      })

      text = described_class.call(model: "Order").content.first[:text]

      expect(text).to include("**Primary key:** `shop_id, id`")
      expect(text).to include("- **shop_id** | integer | primary key")
    end

    it "names the model's key when the model sets its own" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "LegacyWidget" => { table_name: "legacy_widgets", primary_key: "label" } },
        schema: { tables: { "legacy_widgets" => {
          primary_key: "widget_code",
          columns: [ { name: "widget_code", type: "string", primary_key: true }, { name: "label", type: "string" } ]
        } } }
      })

      text = described_class.call(model: "LegacyWidget").content.first[:text]

      expect(text).to include("**Primary key:** `label` (the table's is `widget_code`)")
    end
  end

  describe "a model whose table the database does not have" do
    it "says the table is not found and does not mark the model verified" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Tag" => { table_name: "tags", associations: [ { type: "has_many", name: "posts" } ] } },
        schema: { adapter: "sqlite3", tables: { "posts" => { columns: [ { name: "title", type: "string" } ] } } }
      })

      text = described_class.call(model: "Tag").content.first[:text]
      listing = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("**Table:** `tags` not found")
      expect(text).not_to include("[VERIFIED]", "**Table:** `tags`\n")
      expect(listing).to include("- **Tag** (table `tags` not found)")
    end
  end

  describe "a static model an app plugin patches" do
    it "says the patch modules were not read" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      allow(described_class).to receive(:cached_context).and_return({
        models: { "WorkPackage" => { confidence: "[STATIC]", table_name: "work_packages",
                                     patches_unread: [ "TaskTracker::Backlogs::Patches::WorkPackagePatch" ] } }
      })

      text = described_class.call(model: "WorkPackage").content.first[:text]

      expect(text).to include("[UNAVAILABLE] 1 patch module not read, so what it adds to WorkPackage is missing here: " \
                              "TaskTracker::Backlogs::Patches::WorkPackagePatch")
    end
  end

  describe "a model on a secondary database" do
    it "lists the columns its database's dump declares" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "PageView" => { table_name: "page_views" } },
        schema: { tables: { "users" => { columns: [] } }, secondary_databases: {
          "analytics" => { tables: { "page_views" => { columns: [ { name: "path", type: "string", null: false } ] } } }
        } }
      })

      text = described_class.call(model: "PageView").content.first[:text]

      expect(text).to include("## Columns", "- **path** | string | NOT NULL")
    end

    it "lists its database's table when the primary has one of the same name" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "PageView" => { table_name: "page_views", database: { connects_to: "connects_to ...", writing: "analytics" } } },
        schema: { tables: { "page_views" => { columns: [ { name: "legacy_only", type: "string" } ] } }, secondary_databases: {
          "analytics" => { tables: { "page_views" => { columns: [ { name: "path", type: "string", null: false } ] } } }
        } }
      })

      text = described_class.call(model: "PageView").content.first[:text]

      expect(text).to include("- **path** | string | NOT NULL")
      expect(text).not_to include("legacy_only")
    end

    it "names the shard its columns come from when the shards' tables differ" do
      orders = ->(*names) { { tables: { "orders" => { columns: names.map { |n| { name: n, type: "string" } } } } } }
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Order" => { table_name: "orders", database: { connects_to: "connects_to shards: { ... }" } } },
        schema: { tables: {}, secondary_databases: { "shard_one" => orders.call("id"), "shard_two" => orders.call("id", "extra") } }
      })

      text = described_class.call(model: "Order").content.first[:text]

      expect(text).to include("Columns of `orders` in shard_one; the table differs in shard_two: `rails_get_schema(table:\"orders\")` lists each.")
    end
  end

  describe ".call with specific model" do
    it "returns full detail including associations section" do
      result = described_class.call(model: "User")
      text = result.content.first[:text]
      expect(text).to include("# User")
      expect(text).to include("## Associations")
      expect(text).to include("has_many")
      expect(text).to include("posts")
    end

    it "says on the static tier that associations a gem adds at boot are not listed, and not on the booted tier" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      static = described_class.call(model: "User").content.first[:text]
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      booted = described_class.call(model: "User").content.first[:text]

      expect(static).to include("_Static tier: only the associations the source declares; a gem that adds associations at boot is not listed._")
      expect(booted).not_to include("a gem that adds associations at boot")
    end

    it "shows enums when present" do
      result = described_class.call(model: "User")
      text = result.content.first[:text]
      expect(text).to include("## Enums")
      expect(text).to include("role")
      expect(text).to include("member")
      expect(text).to include("admin")
    end

    it "shows scopes when present" do
      result = described_class.call(model: "User")
      text = result.content.first[:text]
      expect(text).to include("## Scopes")
      expect(text).to include("active")
    end

    it "shows cross-reference hints" do
      result = described_class.call(model: "User")
      text = result.content.first[:text]
      expect(text).to include("rails_get_schema")
      expect(text).to include("rails_analyze_feature")
    end

    # The hint named "#{name.pluralize}Controller" whether the app had one or
    # not, and sent the reader to a controller that does not exist.
    it "names the model's controller only when the app has it" do
      expect(described_class.call(model: "User").content.first[:text]).not_to include("rails_get_controllers")

      context = described_class.cached_context.merge(
        controllers: { controllers: { "UsersController" => { file: "app/controllers/users_controller.rb", actions: %w[index] } } }
      )
      allow(described_class).to receive(:cached_context).and_return(context)
      expect(described_class.call(model: "User").content.first[:text]).to include("`rails_get_controllers(controller:\"UsersController\")` for actions")
    end

    it "handles model with error in data" do
      models_with_error = models.merge("Broken" => { error: "could not load" })
      allow(described_class).to receive(:cached_context).and_return({ models: models_with_error })
      result = described_class.call(model: "Broken")
      text = result.content.first[:text]
      expect(text).to include("Error inspecting")
      expect(text).to include("could not load")
    end

    it "answers a model it could not inspect as an error, so the CLI exits 1" do
      allow(described_class).to receive(:cached_context).and_return({ models: models.merge("Broken" => { error: "file is unreadable" }) })

      expect(described_class.call(model: "Broken").error?).to be(true)
      expect(described_class.call(model: "User").error?).to be(false)
    end

    # The count includes it either way, so a listing that skips it reads as
    # a count that does not match its own rows.
    it "names a model whose file it could not read in the listing" do
      models_with_error = models.merge("Broken" => { error: "file is unreadable" })
      allow(described_class).to receive(:cached_context).and_return({ models: models_with_error })

      %w[standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text).to include("- **Broken** [UNAVAILABLE: file is unreadable]")
      end
    end

    it "strips whitespace from model name input" do
      result = described_class.call(model: "  User  ")
      text = result.content.first[:text]
      expect(text).to include("# User")
    end
  end

  # Only the validator Rails adds carries the label; a presence rule the
  # model writes on the same name is its own declaration.
  describe "the implicit belongs_to presence" do
    it "labels the implicit record and not a declared one on the same name" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Comment" => {
          associations: [ { type: "belongs_to", name: "post" } ],
          validations: [ { kind: "presence", attributes: [ "post" ], options: {}, implicit: true },
                         { kind: "presence", attributes: [ "post" ], options: { on: :create } } ]
        }
      })

      text = described_class.call(model: "Comment").content.first[:text]

      expect(text).to include("- `presence` on post _(implicit from belongs_to)_")
      expect(text).to include("- `presence` on post (on: :create)\n")
    end
  end

  # A Comment whose lib/fields/author.rb writes
  # `validates :author, presence: true` on the belongs_to Rails already guards.
  describe "a hand-written presence on a belongs_to name" do
    it "shows the hand-written rule and drops the implicit duplicate" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Comment" => { associations: [ { type: "belongs_to", name: "author" } ], validations: [
          { kind: "presence", attributes: [ "author" ], options: {}, implicit: true },
          { kind: "presence", attributes: [ "author" ], options: {} }
        ] }
      })

      text = described_class.call(model: "Comment").content.first[:text]

      expect(text).to include("- `presence` on author\n")
      expect(text).not_to include("implicit from belongs_to")
    end
  end

  describe "a belongs_to whose optional: is an expression" do
    it "prints the expression and a presence conditional on it" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Comment" => { associations: [ { type: "belongs_to", name: "maybe", optional: "!Rails.env.test?" } ],
                       validations: [ { kind: "presence", attributes: [ "maybe" ], options: {}, implicit: true,
                                        implicit_if: "optional: !Rails.env.test? is false" } ] }
      })

      text = described_class.call(model: "Comment").content.first[:text]

      expect(text).to include("- `belongs_to` **maybe** [optional: !Rails.env.test?]")
      expect(text).to include("- `presence` on maybe _(implicit from belongs_to when optional: !Rails.env.test? is false)_")
    end
  end

  describe "a validation whose attribute is computed" do
    it "names the expression, and the attributes it ran for when known" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Form" => { associations: [], validations: [
          { kind: "length", attributes: [], computed_attributes: %w[field], options: { maximum: "limit" } },
          { kind: "length", attributes: %w[title], computed_attributes: %w[field], options: { maximum: 5 } }
        ] }
      })

      text = described_class.call(model: "Form").content.first[:text]

      expect(text).to include("- `length` on `field` (computed) (maximum: limit)")
      expect(text).to include("- `length` on title (from `field`) (maximum: 5)")
    end
  end

  describe "a custom validate method with a condition" do
    it "prints the condition" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Form" => { associations: [], validations: [], custom_validates: %w[uses_left always],
                    custom_validate_conditions: { "uses_left" => { on: :create } } }
      })

      text = described_class.call(model: "Form").content.first[:text]

      expect(text).to include("- **Custom:** `uses_left` (on: :create)")
      expect(text).to include("- **Custom:** `always`")
    end
  end

  describe "the body of a custom validate method" do
    it "is read from a def with parameters or a trailing comment" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app", "models", "post.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, <<~RUBY)
          class Post < ApplicationRecord
            validate :check_title, :not_locked

            def check_title(record = nil)
              errors.add(:title) unless title
            end

            def not_locked # rubocop:disable Metrics/AbcSize
              errors.add(:base, "locked") if locked?
            end
          end
        RUBY
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(dir))
        allow(described_class).to receive(:cached_context).and_return(models: {
          "Post" => { associations: [], validations: [], custom_validates: %w[check_title not_locked], file: "app/models/post.rb" }
        })

        text = described_class.call(model: "Post").content.first[:text]

        expect(text).to include("- **Custom:** `check_title` → errors.add(:title) unless title")
        expect(text).to include("- **Custom:** `not_locked` → errors.add(:base, \"locked\") if locked?")
      end
    end
  end

  describe "a concern a macro includes" do
    it "says which macro" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Account" => { associations: [], validations: [], concerns: %w[Trackable Devise::Models::Lockable WidgetGem::Widget],
                       concern_sources: { "Devise::Models::Lockable" => "devise", "WidgetGem::Widget" => "a gem macro (booted only)" } }
      })

      text = described_class.call(model: "Account").content.first[:text]

      expect(text).to include("- Trackable\n", "- Devise::Models::Lockable (from devise)",
                              "- WidgetGem::Widget (from a gem macro (booted only))")
    end
  end

  describe "a validation a macro or gem adds" do
    it "names what added it" do
      allow(described_class).to receive(:cached_context).and_return(models: {
        "Account" => { associations: [], validations: [
          { kind: "confirmation", attributes: [ "password" ], options: {}, added_by: "has_secure_password" },
          { kind: "length", attributes: [ "title" ], options: { maximum: 5 }, reflection_only: true }
        ] }
      })

      text = described_class.call(model: "Account").content.first[:text]

      expect(text).to include("- `confirmation` on password _(added by has_secure_password)_")
      expect(text).to include("- `length` on title (maximum: 5) _(reflection only: no line the source reader parses declares it)_")
    end
  end

  describe ".call in an Apartment app" do
    let(:apartment_models) do
      file = "config/initializers/apartment.rb"
      {
        "Organization" => { table_name: "organizations", tenancy: { gem: "apartment", scope: "shared", declared_in: file } },
        "Ticket" => { table_name: "tickets", tenancy: { gem: "apartment", scope: "per_tenant", declared_in: file } },
        "Plan" => { table_name: "plans", tenancy: { gem: "apartment", scope: "unknown", declared_in: file, excluded_models: "SHARED.map(&:name)" } }
      }
    end

    before { allow(described_class).to receive(:cached_context).and_return({ models: apartment_models }) }

    it "says which schema holds the model's table" do
      text = ->(name) { described_class.call(model: name).content.first[:text] }

      expect(text.("Organization")).to include("**Tenancy:** shared schema: Apartment's `excluded_models` lists it (`config/initializers/apartment.rb`)")
      expect(text.("Ticket")).to include("**Tenancy:** one table in each tenant's schema: Apartment's `excluded_models` does not list it (`config/initializers/apartment.rb`)")
      expect(text.("Plan")).to include("**Tenancy:** [INFERRED] Apartment computes `excluded_models` (`SHARED.map(&:name)` in `config/initializers/apartment.rb`), so whether this table is per tenant is not read")
    end
  end

  describe ".call with a Mongoid model" do
    let(:mongoid_models) do
      {
        "Customer" => {
          mongoid: true,
          fields: [ { name: :name, type: "String" }, { name: :active, type: "Boolean" }, { name: :age, type: "Integer", default: "0" } ],
          embeds: [ { type: :embeds_many, name: :orders } ],
          indexes: [ "index({ email: 1 }, { unique: true })" ],
          associations: [],
          validations: []
        }
      }
    end

    before do
      allow(described_class).to receive(:cached_context).and_return({ models: mongoid_models })
    end

    it "renders declared fields since there is no AR table/columns" do
      result = described_class.call(model: "Customer")
      text = result.content.first[:text]
      expect(text).to include("## Fields")
      expect(text).to include("name")
      expect(text).to include("String")
      expect(text).to include("- `age`: Integer, default: 0")
    end

    it "renders declared indexes" do
      text = described_class.call(model: "Customer").content.first[:text]
      expect(text).to include("## Indexes\n- `index({ email: 1 }, { unique: true })`")
    end

    it "renders embedded relations" do
      result = described_class.call(model: "Customer")
      text = result.content.first[:text]
      expect(text).to include("## Embedded relations")
      expect(text).to include("embeds_many")
      expect(text).to include("orders")
    end

    # The payload carried the collection, and nothing printed it.
    it "names the collection, and where each field Mongoid adds comes from" do
      mongoid_models["Customer"].merge!(collection: "clients", fields: [
        { name: :_id, type: "BSON::ObjectId", implicit: "every document" }, { name: :name, type: "String" },
        { name: :account_id, type: "Object", implicit: "belongs_to :account" }
      ])
      mongoid_models["Address"] = { mongoid: true, embedded_in: "Customer", fields: [], associations: [], validations: [] }

      text = described_class.call(model: "Customer").content.first[:text]
      expect(text).to include("# Customer\n\n**Collection:** `clients`")
      expect(text).to include("- `_id`: BSON::ObjectId _(every document)_\n- `name`: String\n- `account_id`: Object _(belongs_to :account)_")
      expect(described_class.call(model: "Address").content.first[:text]).to include("**Embedded in:** `Customer` (no collection of its own)")
    end
  end

  describe ".call with pagination" do
    it "respects limit parameter" do
      result = described_class.call(limit: 1)
      text = result.content.first[:text]
      expect(text).to include("Showing 1-1 of 3")
    end

    it "returns empty-pagination message when offset exceeds total" do
      result = described_class.call(offset: 100)
      text = result.content.first[:text]
      expect(text).to include("No items at offset 100")
      expect(text).to include("Total: 3")
    end

    it "normalizes limit of 0 to minimum of 1" do
      result = described_class.call(limit: 0)
      text = result.content.first[:text]
      # paginate clamps limit to minimum of 1
      expect(text).to include("Models")
    end
  end

  describe ".call when introspection data is missing" do
    it "returns not-available when models key is nil" do
      allow(described_class).to receive(:cached_context).and_return({})
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("not available")
    end

    it "returns error message when models data has an error" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { error: "database unreachable" }
      })
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("database unreachable")
    end
  end

  describe "detail levels with simple model data" do
    before do
      simple_models = {
        "User" => {
          table_name: "users",
          associations: [ { type: "has_many", name: "posts" }, { type: "has_one", name: "profile" } ],
          validations: [ { kind: "presence", attributes: [ "email" ], options: {} } ]
        },
        "Post" => {
          table_name: "posts",
          associations: [ { type: "belongs_to", name: "user" } ],
          validations: []
        }
      }
      allow(described_class).to receive(:cached_context).and_return({ models: simple_models })
    end

    it "returns names only with detail:summary" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("- Post")
      expect(text).to include("- User")
      expect(text).not_to include("associations")
    end

    it "returns names with association list for detail:full" do
      result = described_class.call(detail: "full")
      text = result.content.first[:text]
      expect(text).to include("**User**")
      expect(text).to include("has_many :posts")
    end

    it "supports case-insensitive model lookup" do
      result = described_class.call(model: "user")
      text = result.content.first[:text]
      expect(text).to include("# User")
    end
  end
  # A model in a pack does not live under app/models, so rebuilding the path
  # from the name found nothing and every source-read section went quietly
  # missing from an answer that otherwise looked complete.
  describe "a model whose file is not under app/models" do
    around do |example|
      Dir.mktmpdir do |dir|
        path = File.join(dir, "packs", "billing", "app", "models", "invoice.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, <<~RUBY)
          class Invoice < ApplicationRecord
            USAGE = <<~USAGE
              def example_usage
              end
            USAGE

            def self.overdue
            end

            def overdue_by(days)
            end

            private

            def internal
            end
          end
        RUBY
        @root = dir
        example.run
      end
    end

    it "reads the source from the file the model carries" do
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Invoice" => { table_name: "invoices", file: "packs/billing/app/models/invoice.rb" } }
      )

      text = described_class.call(model: "Invoice", detail: "full").content.first[:text]

      expect(text).to include("- `overdue_by(days)`")
      expect(text).to include("## Class methods")
      expect(text).to include("- `overdue`")
      expect(text).not_to include("example_usage")
      expect(text).not_to include("- `internal`")
    end
  end

  describe "methods a model defines without def" do
    around do |example|
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app", "models", "gadget.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, <<~RUBY)
          class Gadget < ApplicationRecord
            attr_accessor :draft_note
            attr_reader :cached_total
            class_attribute :default_color
            cattr_accessor :registry
            define_method(:dyn_inst) { 1 }

            def summary
              name.to_s
            end
            alias full_title summary
            alias_method :headline, :summary
          end
        RUBY
        @root = dir
        example.run
      end
    end

    it "lists aliases, accessors and define_method names with the def ones" do
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Gadget" => { table_name: "gadgets", file: "app/models/gadget.rb" } }
      )

      text = described_class.call(model: "Gadget").content.first[:text]
      instance = text[/## Key instance methods\n(.*?)\n\n/m, 1]
      klass = text[/## Class methods\n(.*?)\n\n/m, 1]

      %w[summary full_title headline draft_note draft_note=(value) cached_total dyn_inst].each do |m|
        expect(instance).to include("- `#{m}`")
      end
      %w[default_color default_color=(value) registry registry=(value)].each do |m|
        expect(klass).to include("- `#{m}`")
      end
    end
  end

  describe "what a booted model's registries hold that its source does not declare" do
    it "tags a gem's callback and scope, lists the macros runtime code adds, and says reflection reports more methods" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          path = File.join(dir, "app", "models", "pt_rec.rb")
          FileUtils.mkdir_p(File.dirname(path))
          body = "  has_many :comments\n  def summary; end\n"
          File.write(path, "class PtRec < ApplicationRecord\n#{body}end\n")
          model = Class.new(ApplicationRecord) { self.table_name = "posts" }
          model.define_singleton_method(:name) { "PtRec" }
          model.class_eval(body, path, 2)
          model.class_eval("def ignite; end\nbefore_save { true }\nscope :kept, -> { all }", File.join(gem_dir, "lib/x.rb"), 7)
          model.class_eval("accepts_nested_attributes_for :comments", File.join(dir, "config/initializers/patch.rb"), 1)
          details = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).send(:extract_model_details, model)
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(dir))
          allow(described_class).to receive(:cached_context).and_return(models: { "PtRec" => details })

          text = described_class.call(model: "PtRec").content.first[:text]

          expect(text).to include("- `kept` _(reflection only: no line the source reader parses declares it)_",
                                  "- `before_save`: fake_gem-1.0/lib/x.rb:8 _(added by fake_gem)_",
                                  "- `accepts_nested_attributes_for :comments` _(reflection only: no line the source reader parses declares it)_",
                                  "## Key instance methods\n- `summary`")
          expect(text).to match(/_Reflection reports \d+ instance methods on PtRec; this list is the ones its source defines\._/)
        end
      end
    end

    it "lists the methods the running class reports beyond the ones its source defines" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          path = File.join(dir, "app", "models", "rocket.rb")
          FileUtils.mkdir_p(File.dirname(path))
          body = "  has_many :comments\n  def summary; end\n  def self.launch_all; end\n"
          File.write(path, "class Rocket < ApplicationRecord\n#{body}end\n")
          model = Class.new(ApplicationRecord) { self.table_name = "posts" }
          model.define_singleton_method(:name) { "Rocket" }
          model.class_eval(body, path, 2)
          model.class_eval("def ignite; end\ndef can_ignite?; end\ndef self.with_state; end\nscope :kept, -> { all }", File.join(gem_dir, "lib/x.rb"), 1)
          model.class_eval("def self.with_attached_photo; end\ndef method_missing(*); super; end", File.join(Gem.loaded_specs["activerecord"].full_gem_path, "lib/x.rb"), 1)
          model.class_eval("def self.fileable; end\ndef stamped?; end", File.join(dir, "app/models/concerns/stamped.rb"), 1)
          model.class_eval("def self.made_by_eval; end")
          stub_const("Rocket", model)
          details = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).send(:extract_model_details, model)
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(dir))
          allow(described_class).to receive(:cached_context).and_return(models: { "Rocket" => details })

          text = described_class.call(model: "Rocket").content.first[:text]

          expect(text).to include("## Key instance methods\n- `summary`\n",
                                  "## Instance methods reflection reports beyond the source\n- `can_ignite?`, `ignite` _(added by fake_gem)_\n" \
                                  "- `stamped?` _(reflection only: no line the source reader parses declares it)_",
                                  "## Class methods\n- `launch_all`\n",
                                  "## Class methods reflection reports beyond the source\n- `fileable` _(reflection only: no line the source reader parses declares it)_\n" \
                                  "- `with_state` _(added by fake_gem)_\n")
          expect(text).to include("- `kept` _(reflection only")
          expect(text).not_to include("- `comments`", "- `summary`\n- `can_ignite?`", "with_attached_photo", "method_missing", "made_by_eval", "`kept`, ")
        end
      end
    end

    it "caps the methods beyond the source and counts them, one line per gem" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          path = File.join(dir, "app", "models", "rocket.rb")
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, "class Rocket < ApplicationRecord\n  def summary; end\nend\n")
          model = Class.new(ApplicationRecord) { self.table_name = "posts" }
          model.define_singleton_method(:name) { "Rocket" }
          model.class_eval("def summary; end", path, 2)
          model.class_eval((1..30).map { |i| "def gem_made_#{i.to_s.rjust(2, "0")}; end" }.join("\n"), File.join(gem_dir, "lib/x.rb"), 1)
          stub_const("Rocket", model)
          details = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).send(:extract_model_details, model)
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(dir))
          allow(described_class).to receive(:cached_context).and_return(models: { "Rocket" => details })

          section = described_class.call(model: "Rocket").content.first[:text][/## Instance methods reflection reports beyond the source.*?(?=\n\n)/m]

          expect(section.lines.first).to match(/\(25 of \d+\)/)
          expect(section.lines.size).to eq(2)
          expect(section.scan("`gem_made_").size).to eq(25)
          expect(section).to end_with("`gem_made_25` _(added by fake_gem)_")
        end
      end
    end
  end

  # Statically the count is the source's own, so the list read from the file needs no count line.
  describe "a static model whose file defines a method twice" do
    it "prints the method lists as before, with no count line" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app", "models", "twice.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "class Twice < ApplicationRecord\n  def self.x; end\n  def self.x; end\n  def y; end\n  def y; end\nend\n")
        app = RailsAiContext::StaticApp.new(dir)
        payload = RailsAiContext::Introspectors::ModelIntrospector.new(app).static_call["Twice"]
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        allow(RailsAiContext).to receive(:default_app).and_return(app)
        allow(described_class).to receive(:cached_context).and_return(models: { "Twice" => payload })

        text = described_class.call(model: "Twice").content.first[:text]

        expect(text).to include("## Class methods\n- `x`\n\n## Key instance methods\n- `y`")
        expect(text).not_to include("The source defines", "Reflection reports", "beyond the source")
      end
    end
  end

  # Delegations and accessors sit at the top of a model, so listing them in
  # source order filled the 25-row cap before the first def.
  describe "a model whose generated methods outnumber the cap" do
    around do |example|
      Dir.mktmpdir do |dir|
        path = File.join(dir, "app", "models", "member.rb")
        FileUtils.mkdir_p(File.dirname(path))
        names = (1..26).map { |i| ":field_#{i}" }.join(", ")
        File.write(path, <<~RUBY)
          class Member < ApplicationRecord
            delegate #{names}, to: :user, prefix: true
            attr_accessor :draft_note

            def acct
              username
            end

            def refresh!
              touch
            end
          end
        RUBY
        @root = dir
        example.run
      end
    end

    it "lists the methods the class writes with def first" do
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Member" => { table_name: "members", file: "app/models/member.rb" } }
      )

      text = described_class.call(model: "Member").content.first[:text]
      rows = text[/## Key instance methods.*?\n(.*?)(\n\n|\z)/m, 1].lines.map(&:strip)

      expect(text).to include("## Key instance methods (25 of 30)")
      expect(rows.first(2)).to eq([ "- `acct`", "- `refresh!`" ])
      expect(rows.drop(2)).to all(start_with("- `user_field_"))
    end
  end

  # A section ends on the line before the next one starts.
  describe "the structure line" do
    around do |example|
      Dir.mktmpdir do |dir|
        models = File.join(dir, "app", "models")
        FileUtils.mkdir_p(models)
        File.write(File.join(models, "comment.rb"), "class Comment < ApplicationRecord\n  belongs_to :post\nend\n")
        File.write(File.join(models, "tag.rb"), "class Tag < ApplicationRecord; end\n")
        @root = dir
        example.run
      end
    end

    before do
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Comment" => { table_name: "comments", file: "app/models/comment.rb" },
                  "Tag" => { table_name: "tags", file: "app/models/tag.rb" } }
      )
    end

    it "gives each section of a 3-line model its own lines" do
      text = described_class.call(model: "Comment").content.first[:text]

      expect(text).to include("**Structure:** class definition(1-1) → associations(2-3)")
    end

    it "gives a one-line class line 1 only" do
      text = described_class.call(model: "Tag").content.first[:text]

      expect(text).to include("**Structure:** class definition(1-1)")
    end
  end

  describe "model gem macros" do
    it "prints a line per gem macro and the aasm states, events and transitions" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Order" => {
          table_name: "orders",
          gem_macros: [ { text: "friendly_id :name, use: :slugged" }, { text: "monetize :price_cents", adds: %w[price] } ],
          state_machines: [ { column: "aasm_state", initial: "pending", states: %w[pending paid shipped],
                              events: [ { name: "pay", transitions: [ { from: %w[pending], to: "paid" } ] },
                                        { name: "reset", transitions: [ { from: [], to: "pending" } ] } ] } ]
        } }
      )

      text = described_class.call(model: "Order").content.first[:text]

      expect(text).to include("## Macros\n- `friendly_id :name, use: :slugged`\n- `monetize :price_cents` (adds `price`)")
      expect(text).to include("## State machine (aasm, column `aasm_state`)\n- states: `pending` (initial), `paid`, `shipped`\n" \
                              "- event `pay`: pending -> paid\n- event `reset`: any -> pending")
    end
  end

  describe "class settings and STI" do
    it "names the STI parent and type column and prints each setting as written" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Car" => { table_name: "vehicles", sti: { sti_base: false, sti_parent: "Vehicle", type_column: "kind" } },
          "Vehicle" => { table_name: "vehicles", sti: { sti_base: true, sti_children: %w[Car], type_column: "kind" } },
          "Post" => { table_name: "posts",
                      model_settings: { "strict_loading_by_default" => "true", "implicit_order_column" => "\"published_at\"" },
                      attr_readonly: %w[email_address], query_constraints: %w[order_shop_id id] }
        }
      )

      car = described_class.call(model: "Car").content.first[:text]
      vehicle = described_class.call(model: "Vehicle").content.first[:text]
      post = described_class.call(model: "Post").content.first[:text]

      expect(car).to include("**STI:** subclass of `Vehicle`, type column `kind`")
      expect(vehicle).to include("**STI:** base of `Car`, type column `kind`")
      expect(post).to include("- `self.strict_loading_by_default = true`")
      expect(post).to include("- `self.implicit_order_column = \"published_at\"`")
      expect(post).to include("- `attr_readonly` :email_address")
      expect(post).to include("- `query_constraints` :order_shop_id, :id")
    end
  end

  describe "macro options" do
    it "prints each password attribute and the options of serialize, normalizes and generates_token_for" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "User" => {
          table_name: "users", has_secure_password: true,
          secure_passwords: [ { attribute: "password", options: {} }, { attribute: "recovery_password", options: { validations: "false" } } ],
          serialize: %w[tags_cache], serialize_options: { "tags_cache" => { coder: "JSON", type: "Array" } },
          normalizes_details: [ { field: "phone", transformation: "->(p) { p }", options: { apply_to_nil: "true" } } ],
          encryption_details: [ { field: "phone", options: { deterministic: "true", previous: "{ deterministic: false }" } } ],
          token_generation: [ { purpose: "email_confirmation", expires_in: "2.days" } ]
        } }
      )

      text = described_class.call(model: "User").content.first[:text]

      expect(text).to include("- `has_secure_password` :password\n- `has_secure_password` :recovery_password (validations: false)")
      expect(text).to include("- `serialize` :tags_cache (coder: JSON, type: Array)")
      expect(text).to include("- **phone** - ->(p) { p } (apply_to_nil: true)")
      expect(text).to include("- **phone** (deterministic: true, previous: { deterministic: false })")
      expect(text).to include("- **email_confirmation** (expires_in: 2.days)")
    end
  end

  describe "a model whose base connects to another database" do
    it "names the connects_to call and the class that declares it" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "PageView" => { table_name: "page_views",
                                  database: { connects_to: "connects_to database: { writing: :analytics, reading: :analytics }",
                                              declared_in: "AnalyticsRecord" } } }
      )

      text = described_class.call(model: "PageView").content.first[:text]

      expect(text).to include("**Database:** `connects_to database: { writing: :analytics, reading: :analytics }`, inherited from `AnalyticsRecord`")
    end

    it "says a connects_to under a condition runs only when it holds" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Status" => { table_name: "statuses",
                                database: { connects_to: "connects_to database: { writing: :primary, reading: :replica }",
                                            condition: "if DatabaseHelper.replica_enabled?", declared_in: "ApplicationRecord" } } }
      )

      text = described_class.call(model: "Status").content.first[:text]

      expect(text).to include("**Database:** `connects_to database: { writing: :primary, reading: :replica }` " \
                              "(only if DatabaseHelper.replica_enabled?), inherited from `ApplicationRecord`")
    end
  end

  describe "callbacks" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Status" => {
            table_name: "statuses",
            callbacks: { "after_create" => [ "set_poll_id", "[inline_block]" ] }
          }
        }
      )
    end

    it "names the condition a callback runs under" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Reaction" => {
            table_name: "reactions",
            callbacks: { "after_create" => [ "notify_slack", "bust_cache" ], "before_save" => [ "stamp" ] },
            callback_conditions: { "after_create" => [ { if: '-> { category == "vomit" }' }, nil ],
                                   "before_save" => [ { if: :published? } ] }
          }
        }
      )

      text = described_class.call(model: "Reaction", detail: "full").content.first[:text]

      expect(text).to include(%(:notify_slack (if: -> { category == "vomit" })))
      # `published?` reads as an expression; the line names a method.
      expect(text).to include(":stamp (if: :published?)")
      expect(text).to include("bust_cache")
      expect(text).not_to include("bust_cache (")
    end

    # Rails keeps the two declarations apart, and a lookup keyed by name alone
    # gave both rows the condition of whichever was read last.
    it "keeps one condition per declaration when the same method is declared twice" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Order" => {
            table_name: "orders",
            callbacks: { "after_save" => %w[sync sync] },
            callback_conditions: { "after_save" => [ { if: :a? }, { if: :b? } ] }
          }
        }
      )

      text = described_class.call(model: "Order", detail: "full").content.first[:text]

      expect(text).to include("- `after_save`: :sync (if: :a?), :sync (if: :b?)")
    end

    it "says when the config leaves transaction callbacks in declaration order" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Order" => { table_name: "orders", callbacks: { "after_commit" => %w[a b] }, commit_order_unread: true } }
      )

      text = described_class.call(model: "Order", detail: "standard").content.first[:text]

      expect(text).to include("_after_commit and after_rollback for Order are in declaration order")
    end

    # A list of targets is a list of names, so the block keyword read there
    # as a callback named `do`.
    it "names a block callback with the payload's marker" do
      text = described_class.call(model: "Status", detail: "full").content.first[:text]

      expect(text).to include("- `after_create`: :set_poll_id, [inline_block]")
      expect(text).not_to include(", do")
    end
  end

  describe "repeated validations" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Account" => {
            table_name: "accounts",
            validations: [
              { kind: "length", attributes: [ "username" ], options: { maximum: "HARD_LIMIT" } },
              { kind: "length", attributes: [ "username" ], options: { maximum: "LOCAL_LIMIT" } },
              { kind: "length", attributes: [ "username" ], options: { maximum: "HARD_LIMIT" } }
            ]
          }
        }
      )
    end

    # A model can validate one attribute twice under different conditions;
    # collapsing on kind and attribute alone dropped the second rule.
    it "keeps a second declaration on the same attribute and kind" do
      text = described_class.call(model: "Account", detail: "full").content.first[:text]

      expect(text).to include("- `length` on username (maximum: HARD_LIMIT)")
      expect(text).to include("- `length` on username (maximum: LOCAL_LIMIT)")
      expect(text.scan("- `length` on username (maximum: HARD_LIMIT)").size).to eq(1)
    end
  end

  describe "a validation carrying a condition" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Edition" => {
            table_name: "editions",
            validations: [
              { kind: "presence", attributes: [ "title" ], options: { if: :title_required? } },
              { kind: "presence", attributes: [ "body" ], options: { unless: "->(record) { record.is_a?(StandardEdition) }" } },
              { kind: "associated", attributes: [ "unpublishing" ], options: { on: :publish } }
            ]
          }
        }
      )
    end

    # `title_required?` reads as an expression where the file names a method.
    it "keeps a symbol option spelled as the symbol it is" do
      text = described_class.call(model: "Edition", detail: "full").content.first[:text]

      expect(text).to include("- `presence` on title (if: :title_required?)")
      expect(text).to include("- `associated` on unpublishing (on: :publish)")
    end

    it "prints a condition with no literal value as the line the file wrote" do
      text = described_class.call(model: "Edition", detail: "full").content.first[:text]

      expect(text).to include("- `presence` on body (unless: ->(record) { record.is_a?(StandardEdition) })")
    end
  end

  # `belongs_to owner_name` passes a local; printed bare it read as the
  # literal `belongs_to :owner_name`.
  describe "an association whose name is computed" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Group" => {
            table_name: "users",
            associations: [ { type: "belongs_to", name: "owner_name", computed_name: true },
                            { type: "has_many", name: "users" } ]
          }
        }
      )
    end

    it "says the name is computed" do
      text = described_class.call(model: "Group").content.first[:text]

      expect(text).to include("- `belongs_to` **owner_name** (computed)")
      expect(text).to include("- `has_many` **users**")
      expect(text).not_to include("**users** (computed)")
    end
  end

  # `validates_with RecordValidator` has no attributes, so the line read
  # "`document` on " with nothing after it.
  describe "a validates_with and a plugin validation macro" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Document" => {
            table_name: "documents",
            validations: [
              { kind: "validates_date", attributes: [ "date_of_birth" ], options: { presence: true, if: "->(d) { d.approved? }" } },
              { kind: "validates_with", attributes: [], validator: "RecordValidator", options: { on: :create } }
            ]
          }
        }
      )
    end

    it "names the validator class and the macro, each with its options" do
      text = described_class.call(model: "Document").content.first[:text]

      expect(text).to include("- `validates_with` RecordValidator (on: :create)")
      expect(text).to include("- `validates_date` on date_of_birth (presence: true, if: ->(d) { d.approved? })")
      expect(text).not_to match(/on \n/)
    end
  end

  describe "two bare validates_with lines" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Status" => {
            table_name: "statuses",
            validations: [
              { kind: "validates_with", attributes: [], validator: "StatusLengthValidator", options: {} },
              { kind: "validates_with", attributes: [], validator: "DisallowedHashtagsValidator", options: {} }
            ]
          }
        }
      )
    end

    it "lists both validators" do
      text = described_class.call(model: "Status").content.first[:text]

      expect(text).to include("- `validates_with` StatusLengthValidator")
      expect(text).to include("- `validates_with` DisallowedHashtagsValidator")
    end
  end

  describe "an inclusion list of mixed types" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Edition" => {
            table_name: "editions",
            validations: [
              { kind: "inclusion", attributes: [ "image_display_option" ],
                options: { in: [ "no_image", "organisation_image", "custom_image", nil ] } },
              { kind: "inclusion", attributes: [ "other_display_option" ],
                options: { in: [ "no_image", "organisation_image", "custom_image", nil ] } },
              { kind: "inclusion", attributes: [ "state" ],
                options: { in: [ :draft, 1, "published", nil ] } }
            ]
          }
        }
      )
    end

    it "compresses a repeat of a list whose members are not comparable" do
      text = described_class.call(model: "Edition", detail: "full").content.first[:text]

      expect(text).to include("- `inclusion` on image_display_option (in: [\"no_image\", \"organisation_image\", \"custom_image\", nil])")
      expect(text).to include("(same as image_display_option)")
      expect(text).to include("- `inclusion` on state")
    end
  end

  describe "a model whose only validation is a custom validate method" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Widget" => {
            table_name: "widgets",
            associations: [ { type: "belongs_to", name: "account", optional: true } ],
            validations: [],
            custom_validates: [ "price_is_sane" ]
          }
        }
      )
    end

    it "prints the Validations heading above the custom bullets" do
      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).to include("## Validations")
      expect(text).to match(/## Validations\n- \*\*Custom:\*\* `price_is_sane`/)
    end
  end

  # The builder emits `field:` and `transformation:`; the renderer read
  # `attribute:` and `with:`, so both blocks printed "- **** ...".
  describe "detailed macro blocks" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Keypair" => {
            table_name: "keypairs",
            encryption_details: [ { field: "private_key", options: { deterministic: true } },
                                  { field: "ssn", options: {} } ],
            normalizes_details: [
              { field: "email", transformation: "strip" },
              { field: "phone", transformation: RailsAiContext::Confidence::INFERRED }
            ]
          }
        }
      )
    end

    it "names the encrypted field and its options" do
      text = described_class.call(model: "Keypair", detail: "full").content.first[:text]

      expect(text).to include("## Encryption Details")
      expect(text).to include("- **private_key** (deterministic: true)")
    end

    # Interpolating the options hash printed Hash#to_s, whose format changed
    # in Ruby 3.4, so the same app rendered two different lines.
    it "renders the options as pairs rather than a Ruby hash" do
      text = described_class.call(model: "Keypair", detail: "full").content.first[:text]

      expect(text).not_to include("options: {")
    end

    it "leaves out the parenthesis when the macro carried no options" do
      text = described_class.call(model: "Keypair", detail: "full").content.first[:text]

      expect(text).to include("- **ssn**\n")
      expect(text).not_to include("- **ssn** (")
    end

    it "names the normalized field and its transformation" do
      text = described_class.call(model: "Keypair", detail: "full").content.first[:text]

      expect(text).to include("## Normalizes Details")
      expect(text).to include("- **email** - strip")
    end

    # A transformation the parser could not resolve is a marker, not the name
    # of a transformation, so it never follows the dash.
    it "marks an unresolved transformation instead of naming one" do
      text = described_class.call(model: "Keypair", detail: "full").content.first[:text]

      expect(text).to include("- **phone** [INFERRED]")
      expect(text).not_to include("- **phone** - [INFERRED]")
    end
  end

  # A Fetchable concern that defines only `module ClassMethods`; its methods are
  # the concern's, and a nested class's are not.
  it "lists a concern's ClassMethods when it has no instance methods of its own" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "models", "concerns", "federated"))
      File.write(File.join(dir, "app", "models", "concerns", "federated", "fetchable.rb"), <<~RUBY)
        module Federated
          module Fetchable
            module ClassMethods
              def find_or_fetch_by(guid); end
            end

            class Drop
              def each; end
            end
          end
        end
      RUBY
      allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(dir))
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Post" => { table_name: "posts", concerns: %w[Federated::Fetchable] } }
      )

      text = described_class.call(model: "Post", detail: "full").content.first[:text]

      expect(text).to include("- **Federated::Fetchable** - find_or_fetch_by")
    end
  end

  it "names a declaration a called method makes on another receiver, apart from the model's" do
    allow(described_class).to receive(:cached_context).and_return(
      models: { "Proposal" => { table_name: "proposals",
                                foreign_declarations: [ { declaration: "validates :title, length: { maximum: 80 }",
                                                          receiver: "translation_class", from_concern: "Globalizable" },
                                                        { declaration: "validates :description, presence: true",
                                                          receiver: "translation_class", condition: "options.many?" } ] } }
    )

    text = described_class.call(model: "Proposal", detail: "full").content.first[:text]

    expect(text).to include("## Declared on another class")
    expect(text).to include("- `validates :title, length: { maximum: 80 }` on `translation_class` _(Globalizable)_")
    expect(text).to include("- `validates :description, presence: true` on `translation_class` if `options.many?`")
  end

  it "names each of two macros a class_eval line declares on another class" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "models"))
      File.write(File.join(dir, "app", "models", "post.rb"), <<~RUBY)
        class Post < ApplicationRecord
          translation_class.class_eval do
            belongs_to :locale_owner, optional: true; has_many :notes, -> { order(:id) }
            validates :title, presence: true unless Rails.env.test?
          end
        end
      RUBY
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      foreign = described_class.call(model: "Post", detail: "full").content.first[:text].split("## Declared on another class").last

      expect(foreign).to include("- `belongs_to :locale_owner, optional: true` on `translation_class`")
      expect(foreign).to include("- `has_many :notes, -> { order(:id) }` on `translation_class`")
      expect(foreign).not_to include("`order(:id)` on")
      expect(foreign).to include("- `validates :title, presence: true` on `translation_class`")
      expect(foreign).not_to include("Rails.env.test?` on")
    end
  end

  # A Budget::Investment can audit its translation class from its own body.
  it "names a macro the model body declares in another class's class_eval, apart from its own" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "models", "budget"))
      File.write(File.join(dir, "app", "models", "budget", "investment.rb"), <<~RUBY)
        class Budget::Investment < ApplicationRecord
          audited on: [:update, :destroy]
          translation_class.class_eval do
            audited associated_with: :globalized_model,
                    only: Budget::Investment.translated_attribute_names
          end
        end
      RUBY
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      text = described_class.call(model: "Budget::Investment", detail: "full").content.first[:text]
      own, foreign = text.split("## Declared on another class")

      expect(own).to include("- `audited on: [:update, :destroy]`")
      expect(own).not_to include("associated_with")
      expect(foreign).to include("- `audited associated_with: :globalized_model, only: Budget::Investment.translated_attribute_names` on `translation_class`")
    end
  end

  # A Tag < ActsAsTaggableOn::Tag: the gem's class is an ActiveRecord model the app does not define.
  it "answers for a model whose parent class comes from a gem, and not for a plain class there" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "models"))
      FileUtils.mkdir_p(File.join(dir, "db"))
      File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
        ActiveRecord::Schema[8.0].define(version: 1) do
          create_table "tags" do |t|
            t.string "name"
          end
        end
      RUBY
      File.write(File.join(dir, "app", "models", "tag.rb"), <<~RUBY)
        class Tag < ActsAsTaggableOn::Tag
          belongs_to :badge, optional: true
          has_many :articles, through: :taggings, source: :taggable, source_type: "Article"
        end
      RUBY
      File.write(File.join(dir, "app", "models", "decorated_tag.rb"), <<~RUBY)
        class DecoratedTag < SimpleDelegator
          def label = name.upcase
        end
      RUBY
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      tag = described_class.call(model: "Tag").content.first[:text]
      plain = described_class.call(model: "DecoratedTag").content.first[:text]

      expect(tag).to include("**Table:** `tags`")
      expect(tag).to include("belongs_to")
      expect(tag).to include("badge")
      expect(plain).to include("Model 'DecoratedTag' not found")
    end
  end

  # An EmailMessage < Ahoy::Message lives in ahoy_messages, the table its gem parent sets.
  describe "a model whose parent class comes from a gem" do
    def email_message_text(tables)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "app", "models", "email_message.rb"), <<~RUBY)
          class EmailMessage < Ahoy::Message
            belongs_to :email, optional: true
          end
        RUBY
        File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
          ActiveRecord::Schema[8.0].define(version: 1) do
          #{tables.map { |t| "  create_table \"#{t}\" do |t|\n    t.string \"to\"\n  end" }.join("\n")}
          end
        RUBY
        models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(models: models)
        described_class.call(model: "EmailMessage").content.first[:text]
      end
    end

    it "takes the one table of its parent's names the schema holds" do
      expect(email_message_text(%w[ahoy_messages users])).to include("**Table:** `ahoy_messages`")
    end

    it "names the parent as setting the table when the schema holds more than one candidate" do
      text = email_message_text(%w[ahoy_messages messages])

      expect(text).to include("**Table:** set by `Ahoy::Message`, which the static tier did not read")
      expect(text).not_to include("**Table:** `")
    end
  end

  # An EmailMessage < Ahoy::Message declares nothing; Country < ActiveHash::Base declares has_many and is no model.
  it "takes a gem-parent class as a model when the schema holds its table" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "models"))
      FileUtils.mkdir_p(File.join(dir, "db"))
      File.write(File.join(dir, "app", "models", "email_message.rb"), "class EmailMessage < Ahoy::Message\nend\n")
      File.write(File.join(dir, "app", "models", "country.rb"), "class Country < ActiveHash::Base\n  has_many :people\nend\n")
      # A Journable::HistoricActiveRecordRelation: a relation class whose parent's name is a table the app has.
      File.write(File.join(dir, "app", "models", "historic_relation.rb"), "class HistoricRelation < ActiveRecord::Relation\nend\n")
      File.write(File.join(dir, "db", "schema.rb"), <<~RUBY)
        ActiveRecord::Schema[8.0].define(version: 1) do
          create_table "ahoy_messages" do |t|
            t.string "to"
          end
          create_table "relations" do |t|
            t.string "kind"
          end
        end
      RUBY
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      expect(described_class.call(model: "EmailMessage").content.first[:text]).to include("**Table:** `ahoy_messages`")
      expect(described_class.call(model: "Country").content.first[:text]).to include("Model 'Country' not found")
      expect(models).not_to have_key("HistoricRelation")
    end
  end

  # The primary's dump cannot say a table in another database's dump is missing.
  it "keeps a gem-parent model whose table another database holds, and takes the primary's table first" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(%w[app/models db config].map { |d| File.join(dir, d) })
      dbs = "  primary:\n    adapter: postgresql\n    database: app\n  analytics:\n    adapter: postgresql\n    database: analytics\n"
      File.write(File.join(dir, "config", "database.yml"), "development:\n#{dbs}test:\n#{dbs}")
      File.write(File.join(dir, "db", "schema.rb"), %(ActiveRecord::Schema[7.1].define(version: 1) do\n  create_table "users" do |t|\n    t.string "name"\n  end\n  create_table "ahoy_messages" do |t|\n    t.string "to"\n  end\nend\n))
      File.write(File.join(dir, "db", "analytics_schema.rb"), %(ActiveRecord::Schema[7.1].define(version: 1) do\n  create_table "page_views" do |t|\n    t.bigint "user_id"\n  end\n  create_table "email_messages" do |t|\n    t.string "to"\n  end\nend\n))
      File.write(File.join(dir, "app", "models", "email_message.rb"), "class EmailMessage < Ahoy::Message\nend\n")
      File.write(File.join(dir, "app", "models", "page_view.rb"), "class PageView < Ahoy::Event\n  connects_to database: { writing: :analytics }\nend\n")
      File.write(File.join(dir, "app", "models", "country.rb"), "class Country < ActiveHash::Base\n  has_many :people\nend\n")
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call

      expect(models.keys).to include("PageView")
      expect(models["PageView"][:table_name]).to eq("page_views")
      expect(models["EmailMessage"][:table_name]).to eq("ahoy_messages")
      expect(models.keys).not_to include("Country")
    end
  end

  it "names a declaration a condition holds back, apart from the counted ones" do
    allow(described_class).to receive(:cached_context).and_return(
      models: { "WorkPackage" => { table_name: "work_packages", associations: [ { type: "has_many", name: "journals" } ],
                                   conditional_declarations: [ { declaration: "has_many :custom_comments",
                                                                 condition: "can_have_custom_comments?",
                                                                 from_concern: "Tracker::Acts::Customizable" } ] } }
    )

    text = described_class.call(model: "WorkPackage", detail: "full").content.first[:text]

    expect(text).to include("## Not decided from the source (the method name or a condition)")
    expect(text).to include("- `has_many :custom_comments` if `can_have_custom_comments?` _(Tracker::Acts::Customizable)_")
    expect(text).not_to include("custom_comments (computed)")
  end

  it "names a callback whose method name the source does not decide, without claiming a condition" do
    allow(described_class).to receive(:cached_context).and_return(
      models: { "Post" => { table_name: "posts",
                            conditional_declarations: [ { declaration: "before_save name", from_concern: "Stamped" } ] } }
    )

    text = described_class.call(model: "Post", detail: "full").content.first[:text]

    expect(text).to include("## Not decided from the source (the method name or a condition)\n- `before_save name` _(Stamped)_")
    expect(text).not_to include("Only under a condition")
  end

  # The footer promises runtime-only data is marked; a concern whose file
  # cannot be found is not runtime-only, it is unread.
  describe "concerns the static tier could not read" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Widget" => {
            table_name: "widgets",
            concerns: %w[Wired Discard::Model],
            concerns_unread: %w[Discard::Model]
          }
        }
      )
    end

    it "names them under the Concerns section" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).to include("## Concerns")
      expect(text).to include("[UNAVAILABLE] 1 concern not read: Discard::Model")
    end

    # Reflection and the registries already answered all but its macros, so the bare line overstates the gap on this tier.
    it "names the keys the gap covers on the booted tier" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)

      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).to include(
        "[UNAVAILABLE] 1 concern not read: Discard::Model. What the running class holds from it (associations, validations, " \
        "callbacks, scopes and methods) is in this answer; anything else it adds is not read."
      )
    end
  end

  describe "the static note on associations a gem adds at boot" do
    before { described_class.reset_cache! }

    let(:note) { "gem that adds associations at boot is not listed" }

    def text_for(static, **args)
      allow(RailsAiContext).to receive(:static_tier?).and_return(static)
      allow(described_class).to receive(:cached_context).and_return(models: { "Bare" => { table_name: "bares" }, "Linked" => { table_name: "links", associations: [ { type: "has_many", name: "x" } ] } })
      described_class.call(**args).content.first[:text]
    end

    it "shows for a model with no declared associations and in both listings, on the static tier only" do
      expect(text_for(true, model: "Bare")).to include("## Associations", "None declared in the source", note)
      expect(text_for(true, detail: "standard")).to include(note)
      expect(text_for(true, detail: "full")).to include(note)
      %w[standard full].each { |detail| expect(text_for(false, detail: detail)).not_to include(note) }
      expect(text_for(false, model: "Bare")).not_to include("None declared")
    end
  end

  describe "class-body calls the static tier did not expand" do
    around do |example|
      Dir.mktmpdir do |root|
        {
          "app/models/application_record.rb" => "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n",
          "app/models/bare.rb" => "class Bare < ApplicationRecord\nend\n",
          "app/models/pt_rec.rb" => "class PtRec < ApplicationRecord\n  has_paper_trail\nend\n",
          "app/models/meta_eval_rec.rb" => "class MetaEvalRec < ApplicationRecord\n  class_eval <<~RUBY, __FILE__, __LINE__ + 1\n    has_many :notes\n  RUBY\nend\n"
        }.each do |relative, body|
          FileUtils.mkdir_p(File.dirname(File.join(root, relative)))
          File.write(File.join(root, relative), body)
        end
        @root = root
        @models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(root)).static_call
        example.run
      end
    end

    before do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      allow(described_class).to receive(:cached_context).and_return(models: @models)
    end

    def text_for(model) = described_class.call(model: model).content.first[:text]

    it "says a string eval in the model's own file is not read, naming no gem" do
      text = text_for("MetaEvalRec")

      expect(text).to include("_None declared in the source, but `class_eval` (line 2) is not read here (a macro may add associations)._")
      expect(text).not_to include("A gem that adds associations")
    end

    it "keeps the gem note for a model that calls nothing unread" do
      expect(text_for("Bare")).to include("_None declared in the source. A gem that adds associations at boot is not listed._")
      expect(text_for("Bare")).not_to include("class macro")
    end

    it "names a gem macro it did not expand" do
      expect(text_for("PtRec")).to include("[UNAVAILABLE] 1 class macro not read: `has_paper_trail` (line 2)")
    end

    it "claims no scopes or callbacks unread once booted, since the registries read them" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)

      text = text_for("PtRec")
      expect(text).to include("[UNAVAILABLE] 1 class macro listed as written: `has_paper_trail` (line 2). What the running class holds " \
                              "from it (associations, validations, callbacks, scopes and methods) is in this answer; anything else it adds is not read.")
      expect(text).not_to include("no registry records")
    end

    it "counts every unread call once, in the Macros section or not, on both tiers" do
      File.write(File.join(@root, "app/models/pt_rec.rb"), "class PtRec < ApplicationRecord\n  has_paper_trail\n  rolify\nend\n")
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@root)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      expect(text_for("PtRec")).to include("[UNAVAILABLE] 2 class macros not read: `has_paper_trail` (line 2), `rolify` (line 3)\n")
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      expect(text_for("PtRec")).to include("[UNAVAILABLE] 2 class macros listed as written: `has_paper_trail` (line 2), `rolify` (line 3). " \
                                           "What the running class holds from them", "anything else they add is not read.")
      expect(text_for("PtRec")).to include("## Other class macros\n_[UNAVAILABLE] As written; what each adds beyond what this answer lists is not read._\n- `rolify` (line 3)")
    end

    it "does not call a macro unread for the validations the static read expands from it" do
      File.write(File.join(@root, "app/models/member.rb"), "class Member < ApplicationRecord\n  devise :database_authenticatable, :validatable\nend\n")
      models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@root)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: models)

      text = text_for("Member")
      expect(text).to include("[UNAVAILABLE] 1 class macro not read: `devise` (line 2; its validations are read and tagged below)",
                              "_(added by devise :validatable)_")
    end
  end

  describe "Other class macros" do
    def text_for(record)
      allow(described_class).to receive(:cached_context).and_return(models: { "Member" => { table_name: "members" }.merge(record) })
      described_class.call(model: "Member").content.first[:text]
    end

    it "lists each unread class-body call as written, and nothing for a model that has none" do
      text = text_for(macros_unread: [
        { name: "rolify", line: 2, file: nil, text: "rolify" },
        { name: "paginates_per", line: 3, file: nil, text: "paginates_per 25" }
      ])

      expect(text).to include("## Other class macros\n_[UNAVAILABLE] As written; what each adds")
      expect(text).to include("- `rolify` (line 2)\n- `paginates_per 25` (line 3)")
      expect(text_for({})).not_to include("Other class macros")
    end

    it "does not repeat a call the Macros section shows" do
      text = text_for(gem_macros: [ { text: "has_paper_trail on: [:update]" } ],
                      macros_unread: [ { name: "has_paper_trail", line: 2, file: nil, text: "has_paper_trail on: [:update]" } ])

      expect(text).to include("## Macros\n- `has_paper_trail on: [:update]`")
      expect(text).not_to include("Other class macros")
      expect(text.scan("has_paper_trail on:").size).to eq(1)
    end

    it "shows a static model's gem macros with their values, and a secret argument filtered" do
      models = Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/models"))
        File.write(File.join(root, "app/models/application_record.rb"), "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n")
        File.write(File.join(root, "app/models/member.rb"), <<~RUBY)
          class Member < ApplicationRecord
            attr_encrypted :ssn, key: "k3yv4lu3s3cr3t9x8w7"
            enumerize :status, in: %w[a b]
          end
        RUBY
        RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(root)).static_call
      end
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      text = text_for(models["Member"])

      expect(text).to include("- `enumerize :status, in: %w[a b]` (line 3)")
      expect(text).to match(/^- `attr_encrypted :ssn, key: .*\[FILTERED\].*` \(line 2\)$/)
      expect(text).not_to include("k3yv4lu3s3cr3t9x8w7")
    end
  end

  # The key hides a concern's declarations along with its name, so a reader
  # comparing the model file against this answer would otherwise call the
  # difference a bug.
  describe "concerns excluded_concerns hid" do
    before { described_class.reset_cache! }

    it "says how many, beside the concerns it did list" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Widget" => { table_name: "widgets", concerns: %w[Wired], concerns_hidden: 2 } }
      )

      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).to include("## Concerns")
      expect(text).to include("- Wired")
      expect(text).to include("_2 concerns hidden by `excluded_concerns`._")
    end

    # The section is keyed off the concerns it can name, so a model whose only
    # concern was hidden had nowhere to say so.
    it "says so when every concern was hidden" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Widget" => { table_name: "widgets", concerns: [], concerns_hidden: 1 } }
      )

      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).to include("_1 concern hidden by `excluded_concerns`._")
    end

    it "says nothing when the key hid none" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Widget" => { table_name: "widgets", concerns: %w[Wired] } }
      )

      text = described_class.call(model: "Widget", detail: "full").content.first[:text]

      expect(text).not_to include("excluded_concerns")
    end
  end

  # An STI child carries its base's declarations, so a base the walk could not
  # read is a gap the reader has to be told about even when the child includes
  # no concern at all.
  describe "a base class the tier could not read" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Article" => { table_name: "posts", concerns: [], bases_unread: %w[Post] } }
      )
    end

    it "names it outside the Concerns section" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      text = described_class.call(model: "Article", detail: "full").content.first[:text]

      expect(text).to include("[UNAVAILABLE] 1 base class not read: Post")
      # The chain link is written in the file the walk could not open, so the
      # classes above it are out of reach too, and the line says so.
      expect(text).to include("cannot follow the chain past a file it could not read")
      expect(text).not_to include("## Concerns")
    end

    it "names the keys the gap covers on the booted tier" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)

      text = described_class.call(model: "Article", detail: "full").content.first[:text]

      expect(text).to include(
        "[UNAVAILABLE] 1 base class not read: Post. What the running class holds from it (associations, validations, " \
        "callbacks, scopes and methods) is in this answer; anything else it adds is not read."
      )
    end
  end

  # The path a gem-owned model carries names the gem, not the app, so joining
  # it to the app root opened nothing and the model lost its structure.
  describe "a model whose file belongs to a gem" do
    let(:gem_file) do
      File.join(Gem.loaded_specs["activesupport"].full_gem_path,
                "lib", "active_support", "notifications.rb")
    end

    it "reads the file the gem marker names" do
      marked = RailsAiContext::PortablePath.relativize_marked(gem_file, Rails.root.to_s)
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Doorkeeper::AccessGrant" => {
          name: "Doorkeeper::AccessGrant", table_name: "oauth_access_grants",
          file: marked, associations: [], validations: []
        } }
      })

      text = described_class.call(model: "Doorkeeper::AccessGrant").content.first[:text]

      expect(marked).to start_with("gem:")
      expect(text).to include("**File:** `#{marked}`")
      expect(text).to match(/\*\*Structure:\*\* .+/)
    end
  end
  # Two caps sit between the model's methods and the page: the payload lists
  # thirty, and the renderer prints twenty-five. A reader who takes the list
  # as the model's whole interface gets it wrong, and diagnose did.
  describe "a model with more methods than the page lists" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Widget" => {
            table_name: "widgets",
            associations: [],
            instance_methods: (1..30).map { |i| "step_#{format('%02d', i)}" },
            instance_method_count: 72
          }
        },
        schema: { tables: { "widgets" => { columns: [ { name: "title", type: "string" } ] } } }
      )
    end

    it "says how many of the listed methods it is showing" do
      text = described_class.call(model: "Widget").content.first[:text]

      expect(text).to include("## Key instance methods (25 of 30)")
    end

    # The heading's two numbers describe the filtered list; the model's own
    # total is a different set and says so on its own line.
    it "says the same about the class-method list" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Widget" => {
            table_name: "widgets", associations: [],
            class_methods: %w[search_by import_from_csv],
            class_method_count: 41
          }
        },
        schema: { tables: { "widgets" => { columns: [ { name: "title", type: "string" } ] } } }
      )

      text = described_class.call(model: "Widget").content.first[:text]

      expect(text).to include("## Class methods")
      expect(text).to include("41 class methods")
    end

    it "hides Devise's finders from the class-method list, not an app's own find_or_ method" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Widget" => {
            table_name: "widgets", associations: [],
            class_methods: %w[search_by find_or_fetch_by find_for_authentication find_or_initialize_with_errors
                               find_or_initialize_with_error_by find_by_unconfirmed_email_with_errors devise_modules]
          }
        },
        schema: { tables: { "widgets" => { columns: [ { name: "title", type: "string" } ] } } }
      )

      text = described_class.call(model: "Widget").content.first[:text]

      expect(text).to include("- `search_by`", "- `find_or_fetch_by`")
      expect(text).not_to include("find_for_authentication", "find_or_initialize_with_error", "find_by_unconfirmed_email", "devise_modules")
    end

    it "names the model's whole method count apart from the list" do
      text = described_class.call(model: "Widget").content.first[:text]

      expect(text).to include("72 instance methods")
      # Markdown folds a line straight after a bullet into that bullet.
      expect(text).to include("`\n\n_Reflection reports 72 instance methods")
    end

    # The static count comes from the source parse, so crediting it to
    # reflection claims a boot that never happened.
    it "credits the count to the source on the static tier" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      text = described_class.call(model: "Widget").content.first[:text]

      expect(text).to include("The source defines 72 instance methods on Widget")
      expect(text).not_to include("Reflection reports")
    end
  end
end
