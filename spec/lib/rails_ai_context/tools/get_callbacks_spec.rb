# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetCallbacks do
  before { described_class.reset_cache! }

  let(:models) do
    {
      "Post" => {
        callbacks: {
          "before_save" => %w[generate_slug],
          "after_create" => %w[notify_subscribers]
        },
        concerns: %w[HtmlSanitizable]
      },
      "User" => {
        callbacks: {
          "before_validation" => %w[normalize_email]
        },
        concerns: []
      }
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({ models: models })
  end

  it "answers a model it could not inspect as an error, so the CLI exits 1" do
    allow(described_class).to receive(:cached_context).and_return({ models: models.merge("Broken" => { error: "file is unreadable" }) })

    result = described_class.call(model: "Broken")
    expect(result.content.first[:text]).to start_with("Error inspecting Broken: file is unreadable")
    expect(result.error?).to be(true)
    expect(described_class.call(model: "Post").error?).to be(false)
  end

  # No example carried the key the introspector fills for a conditional
  # callback, so the tool could have dropped every condition and stayed green.
  # One `after_commit on: %i[create update] do` block showed as two callbacks.
  describe "one after_commit declared for several events" do
    it "is one callback with its events" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "listing.rb"),
                   "class Listing < ApplicationRecord\n  after_commit on: %i[create update] do\n    sync\n  end\nend\n")
        models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(models: models)

        text = described_class.call(model: "Listing").content.first[:text]

        expect(text.scan("[inline_block]").size).to eq(1)
        expect(text).to include("on: [:create, :update]")
      end
    end
  end

  describe "a model calling a class macro the static tier does not expand" do
    around do |example|
      Dir.mktmpdir do |dir|
        @dir = dir
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "pt_rec.rb"), "class PtRec < ApplicationRecord\n  has_paper_trail\nend\n")
        File.write(File.join(dir, "app", "models", "plain.rb"), "class Plain < ApplicationRecord\nend\n")
        File.write(File.join(dir, "app", "models", "saver.rb"), "class Saver < ApplicationRecord\n  before_save :stamp\nend\n")
        @models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        example.run
      end
    end

    before do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      allow(described_class).to receive(:cached_context).and_return(models: @models)
    end

    def text_for(**args) = described_class.call(**args).content.first[:text]

    it "names the macro where it would say the model has none" do
      expect(text_for(model: "PtRec")).to include("No callbacks defined, but `has_paper_trail` (line 2) is not read here (a macro may add callbacks).")
      expect(text_for(model: "Plain")).to include("No callbacks defined.\n")
    end

    it "keeps an interpolated callback name as written and says it is built at runtime" do
      File.write(File.join(@dir, "app/models/meta_loop_rec.rb"),
                 "class MetaLoopRec < ApplicationRecord\n  %w[a b].each { |n| before_save :\"norm_\#{n}\" }\nend\n")
      @models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: @models)
      note = "_Built at runtime, so shown as written: `:\"norm_\#{n}\"`._"

      expect(text_for(model: "MetaLoopRec")).to include("- **before_save** → `:\"norm_\#{n}\"`", note)
      expect(text_for(detail: "full")).to include(note)
      expect(text_for(model: "Saver")).not_to include("Built at runtime")
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      expect(text_for(model: "MetaLoopRec")).not_to include("Built at runtime")
    end

    it "lists the models with such a macro under the listing" do
      expect(text_for(detail: "standard")).to include("## Saver")
      expect(text_for(detail: "standard")).to include("_Not read here, so their callbacks may be missing: PtRec (`has_paper_trail` (line 2))._")
    end

    it "names ten such models and counts the rest" do
      (1..11).each { |i| File.write(File.join(@dir, "app/models/pt#{i}.rb"), "class Pt#{i} < ApplicationRecord\n  has_paper_trail\nend\n") }
      @models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@dir)).static_call
      allow(described_class).to receive(:cached_context).and_return(models: @models)

      note = text_for(detail: "standard")[/_Not read here.*/]
      expect(note).to end_with(" and 2 more._")
      expect(note.scan("has_paper_trail").size).to eq(10)
    end
  end

  # Paperclip's has_attached_file defines file_validate and post_process with define_model_callbacks.
  describe "callbacks on a library's chains" do
    it "lists them with the model's own" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "media_attachment.rb"), <<~RUBY)
          class MediaAttachment < ApplicationRecord
            has_attached_file :file
            before_file_validate :set_type_and_extension
            before_file_validate :check_video_dimensions
            has_attached_file :thumbnail
            after_post_process :set_meta
            before_create :set_processing
          end
        RUBY
        model = Class.new(ApplicationRecord) do
          self.table_name = "posts"
          define_model_callbacks :file_validate, only: :before
          define_model_callbacks :post_process, only: :after
        end
        model.define_singleton_method(:name) { "MediaAttachment" }
        details = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).send(:extract_model_details, model)
        allow(described_class).to receive(:cached_context).and_return(models: { "MediaAttachment" => details })

        text = described_class.call(model: "MediaAttachment").content.first[:text]

        expect(text).to include("- **before_create** → `:set_processing`",
                                "- **before_file_validate** → `:set_type_and_extension`, `:check_video_dimensions`",
                                "- **after_post_process** → `:set_meta`")
      end
    end
  end

  describe "a model whose only callbacks a gem adds at boot" do
    def details_for(dir, gem_dir)
      FileUtils.mkdir_p(File.join(dir, "app", "models"))
      File.write(File.join(dir, "app", "models", "pt_rec.rb"), "class PtRec < ApplicationRecord\nend\n")
      model = Class.new(ApplicationRecord) { self.table_name = "posts" }
      model.define_singleton_method(:name) { "PtRec" }
      model.class_eval("def record_create; end\nafter_create :record_create\nbefore_save { true }", File.join(gem_dir, "lib/x.rb"), 7)
      RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).send(:extract_model_details, model)
    end

    it "lists them, each tagged with the gem, for the model and in the full listing" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          details = details_for(dir, gem_dir)
          allow(described_class).to receive(:cached_context).and_return(models: { "PtRec" => details, "Plain" => { callbacks: {} } })

          standard = described_class.call(model: "PtRec").content.first[:text]
          full = described_class.call(model: "PtRec", detail: "full").content.first[:text]
          listing = described_class.call(detail: "full").content.first[:text]

          expect(standard).not_to include("No callbacks defined")
          expect(standard).to include("- **before_save** → `fake_gem-1.0/lib/x.rb:9` _(added by fake_gem)_",
                                      "- **after_create** → `:record_create` _(added by fake_gem)_")
          expect(full).to include("- `:record_create` (fake_gem-1.0/lib/x.rb:7) _(added by fake_gem)_")
          expect(listing).to include("# Model Callbacks (1 model)", "- **before_save** → `fake_gem-1.0/lib/x.rb:9` _(added by fake_gem)_")
        end
      end
    end

    it "prints a gem's set once at the end of the listing when several models hold the same set, and keeps a different set on its model" do
      gem = ->(line) { { added_by: "fake_gem", label: "fake_gem-1.0/lib/x.rb:#{line}" } }
      set = lambda do |own = []|
        { callbacks: { "before_save" => [ "fake_gem-1.0/lib/x.rb:9", *own ], "after_create" => [ "record_create" ] },
          callback_origins: { "before_save" => [ gem.call(9), *own.map { nil } ], "after_create" => [ gem.call(7) ] } }
      end
      differs = { callbacks: { "before_save" => [ "fake_gem-1.0/lib/x.rb:9" ] }, callback_origins: { "before_save" => [ gem.call(9) ] } }
      allow(described_class).to receive(:cached_context).and_return(models: { "Saver" => set.call([ "stamp" ]), "Only" => set.call, "Other" => set.call, "Differs" => differs })

      %w[standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]

        expect(text).to include("# Model Callbacks (4 models)", "## Only\n- _Also 2 callbacks added by fake_gem, listed once at the end._")
        expect(text).to include("## Differs\n- **before_save** → `fake_gem-1.0/lib/x.rb:9` _(added by fake_gem)_")
        expect(text).to match(/## Saver\n- \*\*before_save\*\* → `:?stamp`\n- _Also 2 callbacks added by fake_gem, listed once at the end\._/)
        expect(text).to include("## Callbacks a gem adds to several models\n\n### fake_gem (3 models)\n" \
                                "- **before_save** → `fake_gem-1.0/lib/x.rb:9`\n- **after_create** → `:record_create` (fake_gem-1.0/lib/x.rb:7)")
        expect(text.scan("fake_gem-1.0/lib/x.rb:7").size).to eq(1)
      end
      expect(described_class.call(model: "Only").content.first[:text]).to include("`:record_create` _(added by fake_gem)_")
    end
  end

  describe "a conditional callback" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Order" => {
            callbacks: { "after_save" => %w[sync sync], "before_save" => %w[stamp] },
            callback_conditions: { "after_save" => [ { if: :a? }, { if: '-> { b? }' } ] },
            concerns: []
          }
        }
      )
    end

    it "names each declaration's own condition" do
      text = described_class.call(model: "Order", detail: "standard").content.first[:text]

      expect(text).to include("`:sync` (if: :a?), `:sync` (if: -> { b? })")
      expect(text).to include("`:stamp`")
      expect(text).not_to include("`:stamp` (")
    end

    it "names the conditions in the listing too" do
      text = described_class.call(detail: "standard").content.first[:text]

      expect(text).to include("(if: :a?)")
    end

    it "keeps each declaration's condition at detail full" do
      model = described_class.call(model: "Order", detail: "full").content.first[:text]
      listing = described_class.call(detail: "full").content.first[:text]

      expect(model).to include("`:sync` (if: :a?)", "`:sync` (if: -> { b? })")
      expect(listing).to include("`:sync` (if: :a?)", "`:sync` (if: -> { b? })")
      expect(model).not_to include("`:stamp` (")
    end

    it "keeps the condition in the heading over a callback's source" do
      data = described_class.cached_context[:models]["Order"]
      sourced = data.merge(callback_sources: { "after_save" => [ { code: "def sync\nend", start_line: 7, end_line: 8 } ] })
      allow(described_class).to receive(:cached_context).and_return(models: { "Order" => sourced })

      expect(described_class.call(model: "Order", detail: "full").content.first[:text]).to include("### :sync (if: :a?) (lines 7-8)")
      expect(described_class.call(detail: "full").content.first[:text]).to include("### after_save :sync (if: :a?) (lines 7-8)")
    end
  end

  # The payload key the introspector fills, built the way it builds it, so
  # these render what a real run would hand the tool.
  def payload_concern_callbacks(root, concern_name)
    collected, = *RailsAiContext::ConcernMacros.collect(
      root, [ { name: concern_name, ancestor: true } ], keys: %i[callbacks], prefer: "model"
    )
    collected[:callbacks] || []
  end

  describe "transaction callbacks whose order the config cannot say" do
    before do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Order" => { callbacks: { "after_commit" => %w[a b] }, commit_order_unread: true },
          "Item" => { callbacks: { "after_commit" => %w[c d] }, commit_order_unread: true },
          "Post" => { callbacks: { "after_commit" => %w[e f] } }
        }
      )
    end

    it "says so once, for one model and for the listing" do
      one = described_class.call(model: "Order").content.first[:text]
      all = described_class.call(detail: "standard").content.first[:text]
      clean = described_class.call(model: "Post").content.first[:text]

      expect(one.scan("declaration order").size).to eq(1)
      expect(all.scan("declaration order").size).to eq(1)
      expect(all).to include("Item, Order")
      expect(clean).not_to include("declaration order")
    end
  end

  describe "detail levels for all models" do
    it "returns model names with callback counts for detail:summary" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("**Post**")
      expect(text).to include("**User**")
      expect(text).to include("2 callbacks")
    end

    # Equal counts keep one order, so one model gaining a callback moves only its own section.
    it "lists models by callback count, then by name, at every level" do
      models.replace("Zed" => { callbacks: { "before_save" => %w[a] } }, "Post" => models["Post"], "Abe" => { callbacks: { "after_save" => %w[b] } },
                     "Mid" => { callbacks: { "before_save" => %w[c] } })
      %w[summary standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text.scan(/^(?:- \*\*|## )(Zed|Post|Abe|Mid)\b/).flatten).to eq(%w[Post Abe Mid Zed])
      end
    end

    # Declared out of event order, so the order printed comes from the tool.
    it "returns callbacks in execution order for detail:standard" do
      models["Post"][:callbacks] = { "after_create" => %w[notify_subscribers], "before_save" => %w[generate_slug] }
      result = described_class.call(detail: "standard")
      text = result.content.first[:text]
      expect(text).to include("`:generate_slug`")
      expect(text.index("**before_save**")).to be < text.index("**after_create**")
    end
  end

  describe "specific model with detail:standard" do
    # Declared out of event order, so the order printed comes from the tool.
    it "shows callbacks in execution order" do
      models["Post"][:callbacks] = { "after_create" => %w[notify_subscribers], "before_save" => %w[generate_slug] }
      result = described_class.call(model: "Post", detail: "standard")
      text = result.content.first[:text]
      expect(text).to include("# Post")
      expect(text).to include("**before_save**")
      expect(text).to include("`:generate_slug`")
      expect(text).to include("**after_create**")
      expect(text).to include("`:notify_subscribers`")
      expect(text.index("**before_save**")).to be < text.index("**after_create**")
    end
  end

  # A list of targets is a list of names, so the block keyword the
  # declaration line is composed from reads there as a callback named `do`.
  describe "a block callback in a list of targets" do
    let(:models) do
      {
        "Status" => {
          callbacks: {
            "after_create" => [ "set_poll_id", "[inline_block]" ],
            "after_rollback" => [ "[inline_block]" ]
          },
          concerns: []
        }
      }
    end

    it "names the block with the payload's marker at detail:standard" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("- **after_create** → `:set_poll_id`, `[inline_block]`")
      expect(text).to include("- **after_rollback** → `[inline_block]`")
      expect(text).not_to include("`do`")
    end

    it "names the block with the payload's marker at detail:full" do
      text = described_class.call(model: "Status", detail: "full").content.first[:text]

      expect(text).to include("`[inline_block]`")
      expect(text).not_to include("`do`")
    end
  end

  # detail:"full" promises source code, and a lambda printed its marker alone;
  # turbo-rails' broadcast macros were not listed at all.
  describe "callbacks no method body can show" do
    it "prints a lambda's declaration and what a broadcast macro runs on each event" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "review.rb"), <<~RUBY)
          class Review < ApplicationRecord
            after_create_commit -> { broadcast_prepend_to [product, :reviews], target: "reviews" }
            broadcasts_refreshes
          end
        RUBY
        models = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(models: models)

        full = described_class.call(model: "Review", detail: "full").content.first[:text]
        standard = described_class.call(model: "Review").content.first[:text]

        expect(full).to include(<<~TEXT)
          ### [inline_block] (line 2)
          ```ruby
            after_create_commit -> { broadcast_prepend_to [product, :reviews], target: "reviews" }
          ```
        TEXT
        expect(full).to include(<<~TEXT)
          ### broadcasts_refreshes (turbo-rails) (line 3)
          ```ruby
            broadcasts_refreshes
          ```
          _turbo-rails runs `broadcast_refresh_later` on this event._
        TEXT
        expect(standard).to include("- **after_create_commit** → `[inline_block]`, `broadcasts_refreshes (turbo-rails)`")
        expect(standard).to include("- **after_destroy_commit** → `broadcasts_refreshes (turbo-rails)`")
      end
    end
  end

  describe "concern callbacks with detail:full" do
    let(:tmpdir) { Dir.mktmpdir }
    let(:concern_dir) { File.join(tmpdir, "app", "models", "concerns") }
    let(:model_dir) { File.join(tmpdir, "app", "models") }

    before do
      FileUtils.mkdir_p(concern_dir)
      FileUtils.mkdir_p(model_dir)

      File.write(File.join(concern_dir, "html_sanitizable.rb"), <<~RUBY)
        module HtmlSanitizable
          extend ActiveSupport::Concern

          included do
            before_save :sanitize_body
          end

          private

          def sanitize_body
            self.body = ActionController::Base.helpers.sanitize(body, tags: ALLOWED_TAGS)
          end
        end
      RUBY

      File.write(File.join(model_dir, "post.rb"), <<~RUBY)
        class Post < ApplicationRecord
          include HtmlSanitizable

          before_save :generate_slug
          after_create :notify_subscribers

          private

          def generate_slug
            self.slug = title.parameterize
          end

          def notify_subscribers
            subscribers.each(&:notify!)
          end
        end
      RUBY

      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
      allow(RailsAiContext.configuration).to receive(:concern_paths).and_return(%w[app/models/concerns])
      allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(1_000_000)
      models["Post"][:concern_callbacks] = payload_concern_callbacks(tmpdir, "HtmlSanitizable")
      # The introspector merges the concern's callbacks into the model's own
      # list, so the execution-order list really holds this method.
      models["Post"][:callbacks]["before_save"] = %w[generate_slug sanitize_body]
    end

    after { FileUtils.remove_entry(tmpdir) }

    # The section attributes the callback; the body belongs to the
    # execution-order list, once, read from the concern that declared it.
    it "shows a concern-declared callback body once, in the execution-order list" do
      result = described_class.call(model: "Post", detail: "full")
      text = result.content.first[:text]

      expect(text).to include("## From Concerns")
      expect(text).to include("- **HtmlSanitizable:** before_save :sanitize_body")
      expect(text).not_to include("### HtmlSanitizable")
      expect(text.scan("ActionController::Base.helpers.sanitize").size).to eq(1)
      expect(text).to include("### :sanitize_body (HtmlSanitizable lines 10-12)")
      expect(text.index("def sanitize_body")).to be < text.index("## From Concerns")
    end

    it "shows model callback method source at detail:full" do
      result = described_class.call(model: "Post", detail: "full")
      text = result.content.first[:text]

      expect(text).to include("def generate_slug")
      expect(text).to include("title.parameterize")
    end

    it "shows concern callbacks as one-liner at detail:standard" do
      result = described_class.call(model: "Post", detail: "standard")
      text = result.content.first[:text]

      expect(text).to include("## From Concerns")
      expect(text).to include("**HtmlSanitizable:**")
      expect(text).to include("before_save :sanitize_body")
      expect(text).not_to include("def sanitize_body")
    end
  end

  describe "concern callback without method source" do
    let(:tmpdir) { Dir.mktmpdir }
    let(:concern_dir) { File.join(tmpdir, "app", "models", "concerns") }
    let(:model_dir) { File.join(tmpdir, "app", "models") }

    before do
      FileUtils.mkdir_p(concern_dir)
      FileUtils.mkdir_p(model_dir)

      # Concern with callback but method defined dynamically (no def)
      File.write(File.join(concern_dir, "html_sanitizable.rb"), <<~RUBY)
        module HtmlSanitizable
          extend ActiveSupport::Concern

          included do
            before_save :sanitize_body
          end
        end
      RUBY

      File.write(File.join(model_dir, "post.rb"), <<~RUBY)
        class Post < ApplicationRecord
          include HtmlSanitizable
        end
      RUBY

      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
      allow(RailsAiContext.configuration).to receive(:concern_paths).and_return(%w[app/models/concerns])
      allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(1_000_000)
      models["Post"][:concern_callbacks] = payload_concern_callbacks(tmpdir, "HtmlSanitizable")
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "shows the callback declaration when the method has no def" do
      result = described_class.call(model: "Post", detail: "full")
      text = result.content.first[:text]

      expect(text).to include("- **HtmlSanitizable:** before_save :sanitize_body")
      expect(text).not_to include("```ruby")
    end
  end

  describe "edge cases" do
    it "handles models with no callbacks" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Empty" => { callbacks: {}, concerns: [] } }
      })
      result = described_class.call(model: "Empty")
      text = result.content.first[:text]
      expect(text).to include("No callbacks defined")
    end

    it "handles missing model introspection" do
      allow(described_class).to receive(:cached_context).and_return({})
      result = described_class.call(model: "Post")
      text = result.content.first[:text]
      expect(text).to include("not available")
    end

    it "supports case-insensitive model lookup" do
      result = described_class.call(model: "post")
      text = result.content.first[:text]
      expect(text).to include("# Post")
    end
  end

  # `after_create do` was matched by a line regex whose colon was optional,
  # so the block keyword was printed as the method name.
  describe "concern callbacks the line regex mangled" do
    let(:tmpdir) { Dir.mktmpdir }

    before do
      FileUtils.mkdir_p(File.join(tmpdir, "app", "models", "concerns"))
      File.write(File.join(tmpdir, "app", "models", "concerns", "rate_limitable.rb"), <<~RUBY)
        module RateLimitable
          extend ActiveSupport::Concern

          included do
            after_create do
              rate_limiter.record!
            end

            around_create Some::CallbackObject
            after_commit :announce, on: :create
            after_commit :sync, on: [ :create, :update ]
            before_validation :relax_policy, if: -> { quote_policy? }
            after_rollback do
              rate_limiter.rollback!
            end
          end

          def rate_limiter(by = nil)
            @rate_limiter ||= RateLimiter.new(by)
          end
        end
      RUBY

      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
      allow(RailsAiContext.configuration).to receive(:concern_paths).and_return(%w[app/models/concerns])
      allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(1_000_000)
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Status" => {
            callbacks: { "before_save" => %w[touch_thread] },
            concerns: %w[RateLimitable],
            concern_callbacks: payload_concern_callbacks(tmpdir, "RateLimitable")
          }
        }
      )
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "names the block and the class object instead of inventing a method" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("after_create do")
      expect(text).to include("around_create Some::CallbackObject")
      expect(text).to include("after_rollback do")
      expect(text).not_to include(":do")
      expect(text).not_to include(":Some")
    end

    # `after_commit_on_create` is the resolved type, not a Ruby method - the
    # concern line prints what the file declares.
    it "keeps the declared macro name for an after_commit with on:" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("after_commit :announce")
      expect(text).not_to include("after_commit_on_create")
    end

    # Four after_commit lines that differ only in `on:` read as one
    # declaration without the tail.
    it "keeps the options tail the declaration was written with" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("after_commit :announce, on: :create")
    end

    # One declaration resolves to one record per `on:` event, and the section
    # prints declarations, not resolved types.
    it "prints a multi-event after_commit once" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text.scan("after_commit :sync, on: [:create, :update]").size).to eq(1)
    end

    # A marker says nothing about when the callback runs; the line does.
    it "names a lambda condition with the line the file wrote" do
      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("before_validation :relax_policy, if: -> { quote_policy? }")
      expect(text).not_to include("[INFERRED]")
    end

    it "attaches no method source to a block callback at detail:full" do
      text = described_class.call(model: "Status", detail: "full").content.first[:text]

      expect(text).to include("after_create do")
      expect(text).not_to include("def rate_limiter")
    end
  end

  # The section used to walk the concern files itself, so it disagreed with
  # the callbacks the payload already carries and it resolved a namespaced
  # concern differently.
  describe "the concern section reads the payload" do
    it "groups the payload's concern-tagged callbacks by the concern that declared them" do
      allow(described_class).to receive(:cached_context).and_return(
        models: {
          "Status" => {
            callbacks: { "before_validation" => %w[set_visibility] },
            concerns: %w[Status::Visibility],
            concern_callbacks: [
              { name: "before_validation", type: "before_validation", method: "set_visibility",
                from_concern: "Status::Visibility" }
            ]
          }
        }
      )

      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).to include("## From Concerns")
      expect(text).to include("**Status::Visibility:** before_validation :set_visibility")
    end

    it "renders no concern section when the payload tags nothing" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "Status" => { callbacks: { "before_save" => %w[touch] }, concerns: %w[Discard::Model] } }
      )

      text = described_class.call(model: "Status", detail: "standard").content.first[:text]

      expect(text).not_to include("## From Concerns")
    end
  end

  # Every read of the shared cache is a deep copy of the whole payload, so a
  # full listing that reads it once per callback pays for the app many times
  # over.
  describe "shared context reads in the full listing" do
    def context_with(count)
      entries = (1..count).to_h do |i|
        [ "Model#{i}", { callbacks: { "before_save" => %w[touch_slug], "after_create" => %w[notify] }, concerns: [] } ]
      end
      { models: entries }
    end

    def reads_for(count)
      reads = 0
      ctx = context_with(count)
      allow(described_class).to receive(:cached_context) do
        reads += 1
        ctx
      end
      described_class.call(detail: "full")
      reads
    end

    it "reads the shared context the same number of times for 3 models as for 40" do
      expect(reads_for(40)).to eq(reads_for(3))
    end
  end

  describe "a one-line or endless callback method" do
    it "shows its own line, not the rest of the class" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "user.rb")
        File.write(path, <<~RUBY)
          class User < ApplicationRecord
            before_validation :strip_name
            around_save :wrap_save
            private
            def strip_name; end
            def wrap_save = yield
            def other; end
          end
        RUBY
        allow(described_class).to receive(:cached_context).and_return({
          models: { "User" => { name: "User", file: path,
                                callbacks: { "before_validation" => [ "strip_name" ], "around_save" => [ "wrap_save" ] } } }
        })

        text = described_class.call(model: "User", detail: "full").content.first[:text]

        expect(text).to include("### :strip_name (line 5)\n```ruby\n  def strip_name; end\n```")
        expect(text).to include("### :wrap_save (line 6)\n```ruby\n  def wrap_save = yield\n```")
        expect(text).not_to include("def other")
      end
    end
  end

  # A gem-owned model carries a path that names the gem, so joining it to the
  # app root opened nothing and the callback body was silently absent.
  describe "a model whose file belongs to a gem" do
    it "reads the callback body out of the gem's own file" do
      gem_file = File.join(Gem.loaded_specs["activesupport"].full_gem_path,
                           "lib", "active_support", "notifications", "instrumenter.rb")
      marked = RailsAiContext::PortablePath.relativize_marked(gem_file, Rails.root.to_s)
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Doorkeeper::AccessGrant" => {
          name: "Doorkeeper::AccessGrant", file: marked,
          callbacks: { "before_validation" => [ "instrument" ] }
        } }
      })

      text = described_class.call(model: "Doorkeeper::AccessGrant", detail: "full").content.first[:text]

      expect(marked).to start_with("gem:")
      expect(text).to include("def instrument")
    end
  end

  # One Rails event, two declared spellings. The synthesized key was absent
  # from the order list, so it sorted to the end and the event's second half
  # printed below after_rollback.
  describe "the two spellings of one commit event" do
    it "keeps them together, and both above after_rollback" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Status" => { name: "Status", callbacks: {
          "after_rollback" => [ "undo" ],
          "after_commit_on_create" => [ "announce" ],
          "after_create_commit" => [ "store_uri" ]
        } } }
      })

      lines = described_class.call(model: "Status").content.first[:text].lines
      order = lines.filter_map { |l| l[/^- \*\*(.+?)\*\*/, 1] }

      expect(order).to eq([ "after_create_commit", "after_commit (on: :create)", "after_rollback" ])
    end

    # Rails has no `after_commit_on_create`; the key exists to order the two
    # events of one `after_commit on: %i[create update]`.
    it "never prints the synthesized key as a macro name" do
      allow(described_class).to receive(:cached_context).and_return({
        models: { "Task" => { name: "Task", callbacks: {
          "after_commit_on_create" => [ "[inline_block]" ],
          "after_commit_on_update" => [ "[inline_block]" ]
        } } }
      })

      text = described_class.call(model: "Task").content.first[:text]

      expect(text).to include("after_commit (on: :create)")
      expect(text).to include("after_commit (on: :update)")
      expect(text).not_to include("after_commit_on_")
    end
  end

  # before_add and the rest run on the collection, not the record's own chain.
  describe "association callbacks" do
    it "lists them for a model with no record callbacks" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "User" => { associations: [
          { type: "has_many", name: "posts", declared_options: { "before_add" => ":check_limit", "after_remove" => ":log_removal", "extend" => "RecentFinder" } },
          { type: "has_many", name: "comments" }
        ], callbacks: {} } }
      )

      text = described_class.call(model: "User").content.first[:text]

      expect(text).not_to include("No callbacks defined.")
      expect(text).to include("## Association callbacks")
      expect(text).to include("- **posts** before_add → :check_limit, after_remove → :log_removal")
      expect(text).not_to include("comments")
    end

    it "lists them for every model, including one with no record callbacks" do
      allow(described_class).to receive(:cached_context).and_return(
        models: { "User" => { associations: [ { type: "has_many", name: "posts", declared_options: { "before_add" => ":check_limit" } } ], callbacks: {} },
                  "Post" => { associations: [ { type: "has_many", name: "likes", declared_options: { "after_add" => "[:a, :b]" } } ],
                              callbacks: { "before_save" => %w[normalize] } } }
      )

      summary = described_class.call(detail: "summary").content.first[:text]
      expect(summary).to include("# Model Callbacks (2 models)", "- **Post** - 1 callback (before_save); association callbacks on likes",
                                 "- **User** - association callbacks on posts")
      %w[standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text).to include("## User", "- **posts** before_add → :check_limit", "- **likes** after_add → [:a, :b]")
      end
    end
  end
end
