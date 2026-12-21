# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetControllers do
  # Writes the files into a temp app and answers from what the controller
  # introspector reads there, so no example hand-writes the cached entry.
  def answer_for(files, **args)
    Dir.mktmpdir do |root|
      write_files(root, files)
      app = RailsAiContext::StaticApp.new(root)
      allow(described_class).to receive(:rails_app).and_return(app)
      allow(described_class).to receive(:cached_context).and_return(
        controllers: RailsAiContext::Introspectors::ControllerIntrospector.new(app).send(:static_call)
      )
      described_class.call(**args).content.first[:text]
    end
  end

  # A controller left unloaded because its file does not compile was listed
  # with its actions and answered with its filters, where
  # rails_get_model_details names a broken model's error.
  describe "a controller whose file does not compile" do
    let(:broken) { Rails.root.join("app", "controllers", "broken_widgets_controller.rb") }

    around do |example|
      File.write(broken, "class BrokenWidgetsController < ApplicationController\n  def index\n    @widgets = Post.where(id: 1\n  end\nend\n")
      example.run
    ensure
      FileUtils.rm_f(broken)
    end

    before do
      described_class.reset_cache!
      allow(described_class).to receive(:cached_context).and_return(
        controllers: RailsAiContext::Introspectors::ControllerIntrospector.new(Rails.application).call
      )
    end

    it "names the error in the listing and in its own answer" do
      listing = described_class.call.content.first[:text]
      answer = described_class.call(controller: "BrokenWidgetsController").content.first[:text]

      expect(listing).to match(%r{^- \*\*BrokenWidgetsController\*\* - \[UNAVAILABLE: app/controllers/broken_widgets_controller\.rb:\d+: syntax error, })
      expect(answer).to match(%r{\AError inspecting BrokenWidgetsController: app/controllers/broken_widgets_controller\.rb:\d+: syntax error, })
    end

    it "answers the controller it could not inspect as an error, so the CLI exits 1" do
      expect(described_class.call(controller: "BrokenWidgetsController").error?).to be(true)
    end
  end

  # An action's answer hinted every model the controller file names, so
  # index carried Comment, which only destroy touches.
  describe "schema hints in an action's answer" do
    let(:file) { Rails.root.join("app", "controllers", "hint_scope_controller.rb") }

    around do |example|
      File.write(file, <<~RUBY)
        class HintScopeController < ApplicationController
          def index
            @posts = Post.all
          end

          def destroy
            Comment.where(post_id: params[:id]).delete_all
          end
        end
      RUBY
      example.run
    ensure
      FileUtils.rm_f(file)
    end

    before do
      described_class.reset_cache!
      table = ->(name) { { columns: [ { name: "id", type: "integer", null: false } ], primary_key: "id" } }
      allow(described_class).to receive(:cached_context).and_return(
        controllers: RailsAiContext::Introspectors::ControllerIntrospector.new(Rails.application).call,
        models: { "Post" => { table_name: "posts" }, "Comment" => { table_name: "comments" } },
        schema: { tables: { "posts" => table.call("posts"), "comments" => table.call("comments") } }
      )
    end

    it "names only the models the action reaches" do
      index = described_class.call(controller: "HintScopeController", action: "index").content.first[:text]
      destroy = described_class.call(controller: "HintScopeController", action: "destroy").content.first[:text]

      expect(index).to include("### Post")
      expect(index).not_to include("### Comment")
      expect(destroy).to include("### Comment")
      expect(destroy).not_to include("### Post")
    end
  end

  # SafeCall normalizes `detail` before the tool body runs, so a junk value
  # reaches the standard listing rather than falling out of the case.
  describe "a detail value no tool declares" do
    before { described_class.reset_cache! }

    it "renders the standard listing and says the value was refused" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: { "PostsController" => { parent_class: "ApplicationController", actions: %w[index] } } }
      )

      text = described_class.call(detail: "zzz").content.first[:text]

      expect(text).to include("- **PostsController**")
      expect(text).to include("_Use `controller:\"Name\"` for filters and strong params")
      expect(text).to include("is not a valid `detail`")
    end
  end

  describe "a filter a concern declares" do
    before { described_class.reset_cache! }

    it "names the concern, and says which included modules it could not read" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: { "AboutController" => {
          parent_class: "ActionController::Base", actions: %w[show],
          filters: [ { name: "set_referer_header", kind: "before", declared: true,
                       from_concern: "WebAppControllerConcern" } ],
          concerns_unread: [ "Pundit::Authorization" ]
        } } }
      )

      text = described_class.call(controller: "AboutController").content.first[:text]

      expect(text).to include("- `before` **set_referer_header** _(from WebAppControllerConcern)_")
      expect(text).to include("1 included module not read, so a filter declared there would be missing " \
                              "from this list: Pundit::Authorization")
    end
  end

  describe "a gem module the controller includes, read statically" do
    before { described_class.reset_cache! }

    it "says the module was not read" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        source = <<~RUBY
          class BlobsController < ApplicationController
            include ActiveStorage::SetBlob
            before_action :bb
            def show; end
          end
        RUBY
        File.write(File.join(root, "app/controllers/blobs_controller.rb"), source)
        filters, unread = RailsAiContext::Introspectors::ControllerFilters.with_concerns(source, root: root, within: "BlobsController")
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        allow(described_class).to receive(:cached_context).and_return(
          controllers: { controllers: { "BlobsController" => {
            actions: %w[show], parent_class: "ApplicationController", file: "app/controllers/blobs_controller.rb",
            filters: filters, concerns_unread: unread.presence
          }.compact } }
        )

        text = described_class.call(controller: "BlobsController").content.first[:text]

        expect(text).to include("1 included module not read, so a filter declared there would be missing " \
                                "from this list: ActiveStorage::SetBlob")
      end
    end
  end

  # A group of top-level controllers shares no namespace, so the heading was
  # the bare count - and two such groups in one document carried the same
  # heading, naming nothing and repeating.
  describe "a compressed group with no namespace of its own" do
    before { described_class.reset_cache! }

    it "heads the group with a member, not with a count alone" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: {
          "PostsController" => { parent_class: "AdminController", actions: %w[index] },
          "PagesController" => { parent_class: "AdminController", actions: %w[index] },
          "SitesController" => { parent_class: "AdminController", actions: %w[index] },
          "AdminController" => { parent_class: "ApplicationController", actions: [] }
        } }
      )

      text = described_class.call(detail: "full").content.first[:text]
      headings = text.lines.select { |line| line.start_with?("## ") }.map(&:strip)

      expect(headings).to include("## PagesController and 2 like it (3 controllers)")
      expect(headings.uniq.size).to eq(headings.size)
    end
  end

  before { described_class.reset_cache! }

  let(:controllers) do
    {
      "PostsController" => {
        actions: %w[index show create update destroy],
        filters: [
          { kind: "before_action", name: "set_post", only: %w[show edit update destroy] },
          { kind: "before_action", name: "authenticate_user!" }
        ],
        strong_params: [ { name: "post_params", permits: %w[title body] } ],
        parent_class: "ApplicationController"
      },
      "UsersController" => {
        actions: %w[index show],
        filters: [],
        strong_params: [],
        parent_class: "ApplicationController"
      },
      "CommentsController" => {
        actions: %w[create destroy],
        filters: [],
        strong_params: [ { name: "comment_params", permits: %w[body] } ],
        parent_class: "ApplicationController"
      }
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({
      controllers: { controllers: controllers }
    })
  end

  describe ".call with no params" do
    it "defaults to standard detail level" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Controllers (3)")
      expect(text).to include("**PostsController** - index, show, create, update, destroy")
    end

    it "returns all controllers sorted alphabetically" do
      result = described_class.call
      text = result.content.first[:text]
      comments_pos = text.index("CommentsController")
      posts_pos = text.index("PostsController")
      users_pos = text.index("UsersController")
      expect(comments_pos).to be < posts_pos
      expect(posts_pos).to be < users_pos
    end
  end

  describe "filters on the static tier" do
    let(:note) { "_Static tier: only the filters the source declares; a filter a gem or an on_load hook adds is read only with the app booted._" }

    it "says a gem's filters are not read, and says nothing once booted" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      expect(described_class.call(controller: "PostsController").content.first[:text]).to include(note)

      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      expect(described_class.call(controller: "PostsController").content.first[:text]).not_to include("Static tier")
    end

    it "says the same in the ApplicationController answer, and nothing once booted" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      text = described_class.call(controller: "ApplicationController").content.first[:text]
      expect(text).to start_with("# ApplicationController\n\nThe base the app's controllers inherit from")
      expect(text).to include(note)

      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      expect(described_class.call(controller: "ApplicationController").content.first[:text]).not_to include("Static tier")
    end
  end

  describe "a controller whose class body builds its actions at runtime" do
    around { |example| Dir.mktmpdir { |dir| @dir = dir and example.run } }

    def answer(source, actions: [], **params)
      FileUtils.mkdir_p(File.join(@dir, "app/controllers"))
      File.write(File.join(@dir, "app/controllers/meta_controller.rb"), source)
      ctx = { controllers: { controllers: { "MetaController" => { actions: actions, file: "app/controllers/meta_controller.rb" } } } }
      [ described_class, RailsAiContext::Tools::GetContext ].each do |tool|
        allow(tool).to receive_messages(cached_context: ctx, rails_app: RailsAiContext::StaticApp.new(@dir))
      end
      [ described_class.call(controller: "MetaController", detail: "full", **params),
        RailsAiContext::Tools::GetContext.call(controller: "MetaController", **params) ].map { |r| r.content.first[:text] }
    end

    let(:meta) { "class MetaController < ApplicationController\n  %w[alpha beta].each { |a| define_method(a) { head :ok } }\nend\n" }
    let(:clause) { ", but `define_method` (line 2) is not read here (the methods built there are read only with the app booted)" }

    it "names the call on the static tier, in the actions and in an action lookup" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      controller, = answer(meta)
      expect(controller).to include("## Actions\n(no public actions)#{clause}")
      controller, = answer(meta.sub("end\n", "  def index; end\nend\n"), actions: %w[index])
      expect(controller).to include("## Actions\n- `index`\n_Only the actions the source names#{clause}._")
      answer(meta, action: "alpha").each do |text|
        expect(text).to start_with("Action 'alpha' not found in MetaController#{clause}. Available: ")
      end
    end

    it "adds nothing for plain defs, or once booted" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      answer("class MetaController < ApplicationController\n  def index; end\nend\n", action: "alpha").each do |text|
        expect(text).to start_with("Action 'alpha' not found in MetaController. Available: ")
      end

      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      controller, = answer(meta)
      expect(controller).not_to include("define_method")
      answer(meta, action: "alpha").each { |text| expect(text).to start_with("Action 'alpha' not found in MetaController. Available: ") }
    end
  end

  describe "a controller a gem defines" do
    let(:source) { "module FakeGemSpace\n  class SessionsController < ActionController::Base\n    def new; end\n  end\nend\n" }

    it "says which gem defines it and where, booted, by its class or its path name" do
      with_fake_gem({ "app/controllers/fake_gem_space/sessions_controller.rb" => source }, constants: %w[FakeGemSpace]) do
        %w[FakeGemSpace::SessionsController fake_gem_space/sessions].each do |name|
          text = described_class.call(controller: name).content.first[:text]

          expect(text).to start_with("Controller '#{name}' is not in the app: the fake_gem gem (1.0) defines it, " \
                                     "in `fake_gem-1.0/app/controllers/fake_gem_space/sessions_controller.rb`.")
        end
      end
    end

    it "says not found, and that a gem may define it, static" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      text = described_class.call(controller: "FakeGemSpace::SessionsController").content.first[:text]

      expect(text).to include("Controller 'FakeGemSpace::SessionsController' not found.")
      expect(text).to include("_Only the app's own files are read here; a gem may define it, which is read only with the app booted._")
    end
  end

  describe ".call with controller not found" do
    it "returns a not-found response with suggestions" do
      result = described_class.call(controller: "NonexistentController")
      text = result.content.first[:text]
      expect(text).to include("not found")
      expect(text).to include("Available:")
    end

    it "leaves an excluded controller out of the suggestions" do
      allow(RailsAiContext.configuration).to receive(:excluded_controllers).and_return([ "CommentsController" ])

      text = described_class.call(controller: "NonexistentController").content.first[:text]

      expect(text).to include("PostsController", "UsersController")
      expect(text).not_to include("CommentsController")
    end

    it "suggests a close match via fuzzy matching" do
      result = described_class.call(controller: "PostController")
      text = result.content.first[:text]
      expect(text).to include("Controller 'PostController' not found.")
      expect(text).to include("Did you mean 'PostsController'?")
    end

    it "provides a recovery tool hint" do
      result = described_class.call(controller: "ZzzNonexistentController")
      text = result.content.first[:text]
      expect(text).to include("rails_get_controllers")
    end
  end

  describe ".call with controller that has an error" do
    before do
      error_controllers = controllers.merge(
        "BrokenController" => { error: "Failed to load controller" }
      )
      allow(described_class).to receive(:cached_context).and_return({
        controllers: { controllers: error_controllers }
      })
    end

    it "returns the error message for a specific controller with an error" do
      result = described_class.call(controller: "BrokenController")
      text = result.content.first[:text]
      expect(text).to include("Error inspecting")
      expect(text).to include("Failed to load controller")
    end
  end

  describe ".call with pagination" do
    it "respects limit parameter" do
      result = described_class.call(limit: 1)
      text = result.content.first[:text]
      expect(text).to include("Showing 1-1 of 3")
    end

    it "respects offset parameter" do
      result = described_class.call(limit: 1, offset: 1)
      text = result.content.first[:text]
      expect(text).to include("PostsController")
      expect(text).not_to include("CommentsController")
    end

    it "returns empty-pagination message when offset exceeds total" do
      result = described_class.call(offset: 100)
      text = result.content.first[:text]
      expect(text).to include("No items at offset 100")
      expect(text).to include("Total: 3")
    end

    it "clamps negative offset to 0" do
      result = described_class.call(offset: -5)
      text = result.content.first[:text]
      expect(text).to include("Controllers (3)")
    end
  end

  describe ".call when introspection data is missing" do
    it "returns not-available when controllers key is nil" do
      allow(described_class).to receive(:cached_context).and_return({})
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("not available")
    end

    it "returns error message when controllers data has an error" do
      allow(described_class).to receive(:cached_context).and_return({
        controllers: { error: "something went wrong" }
      })
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("something went wrong")
    end
  end

  describe ".call with flexible controller name formats" do
    it "resolves snake_case controller name" do
      result = described_class.call(controller: "posts_controller")
      text = result.content.first[:text]
      expect(text).to include("# PostsController")
    end

    it "resolves bare plural name" do
      result = described_class.call(controller: "posts")
      text = result.content.first[:text]
      expect(text).to include("# PostsController")
    end

    it "resolves lowercased controller name without suffix" do
      result = described_class.call(controller: "comments")
      text = result.content.first[:text]
      expect(text).to include("# CommentsController")
    end

    # A bare `gift_cards` resolves from the tool the same way the
    # rails-ai-context://controllers resource resolves it, off the same payload.
    it "resolves the bare name of a controller that only exists namespaced" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: {
          "Admin::GiftCardsController" => { actions: %w[index], file: "app/controllers/admin/gift_cards_controller.rb" }
        } }
      )

      text = described_class.call(controller: "gift_cards").content.first[:text]

      expect(text).to include("# Admin::GiftCardsController")
    end

    # Rails resolves a namespaced controller's templates under its full
    # path; the basename is another component's directory.
    it "points the view hint at the controller's full path" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: {
          "Admin::GiftCardsController" => { actions: %w[index], file: "app/controllers/admin/gift_cards_controller.rb" }
        } }
      )

      text = described_class.call(controller: "Admin::GiftCardsController").content.first[:text]

      expect(text).to include(%(`rails_get_view(controller:"admin/gift_cards")`))
    end

    it "resolves a controller by the route key Rails serves it under" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: {
          "ActivityPub::InboxesController" => { actions: %w[create], file: "app/controllers/activitypub/inboxes_controller.rb" }
        } }
      )

      text = described_class.call(controller: "activitypub/inboxes").content.first[:text]

      expect(text).to include("# ActivityPub::InboxesController")
    end
  end

  describe "detail levels with filter data" do
    before do
      detail_controllers = {
        "UsersController" => {
          actions: %w[index show create],
          filters: [ { kind: "before_action", name: "authenticate_user!" } ],
          strong_params: [ { name: "user_params", permits: %w[name email] } ],
          parent_class: "ApplicationController"
        },
        "PostsController" => {
          actions: %w[index show],
          filters: [],
          strong_params: [ { name: "post_params", permits: %w[title body] } ]
        }
      }
      allow(described_class).to receive(:cached_context).and_return({
        controllers: { controllers: detail_controllers }
      })
    end

    it "returns names with action counts for detail:summary" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("**UsersController** - 3 actions")
      expect(text).to include("**PostsController** - 2 actions")
    end

    it "returns everything for detail:full" do
      result = described_class.call(detail: "full")
      text = result.content.first[:text]
      expect(text).to include("## UsersController")
      expect(text).to include("Filters:")
      expect(text).to include("authenticate_user!")
    end
  end

  describe "detail:full over the shape the introspector really records" do
    def stub_controllers(controllers)
      allow(described_class).to receive(:cached_context).and_return({
        controllers: { controllers: controllers }
      })
    end

    # Rails unshifts a prepended filter onto the chain the class inherited, so
    # z runs first, then ApplicationController's prepended y.
    describe "a prepended filter" do
      around do |example|
        previous = RailsAiContext.tier
        RailsAiContext.tier = :static
        example.run
      ensure
        RailsAiContext.tier = previous
      end

      before do
        stub_controllers({
          "ApplicationController" => { actions: [], parent_class: "ActionController::Base",
                                       filters: [ { kind: "before", name: "x", declared: true },
                                                  { kind: "before", name: "y", prepend: true, declared: true } ] },
          "KidsController" => { actions: %w[index], parent_class: "ApplicationController",
                                filters: [ { kind: "before", name: "k", declared: true },
                                           { kind: "before", name: "z", prepend: true, declared: true } ] }
        })
      end

      it "leads the controller's filter list" do
        text = described_class.call(controller: "KidsController").content.first[:text]

        expect(text.scan(/^- `before` \*\*(\w+)\*\*/).flatten).to eq(%w[z y x k])
      end

      it "leads an action's filter list" do
        text = described_class.call(controller: "KidsController", action: "index").content.first[:text]

        expect(text.scan(/^- `before` \*\*(\w+)\*\*/).flatten).to eq(%w[z y x k])
      end

      it "leads the full listing's filter line" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("- Filters: before z, before y, before x, before k")
      end
    end

    # A file the walk could not read is not a controller with nothing in it,
    # and the single-controller answer already says so.
    it "says a controller could not be read in every listing detail" do
      stub_controllers({
        "HugeController" => { error: "unreadable" }
      })

      summary = described_class.call(detail: "summary").content.first[:text]
      standard = described_class.call(detail: "standard").content.first[:text]
      full = described_class.call(detail: "full").content.first[:text]

      expect(summary).to include("- **HugeController** - [UNAVAILABLE: unreadable]")
      expect(standard).to include("- **HugeController** - [UNAVAILABLE: unreadable]")
      expect(full).to include("- [UNAVAILABLE: unreadable]")
    end

    it "prints every rate limit a controller declares" do
      limits = [ { text: "to: 10, within: 3.minutes, only: :create" }, { text: 'to: 100, within: 1.hour, name: "long"' } ]
      stub_controllers({ "SessionsController" => { actions: %w[create], filters: [], parent_class: "ApplicationController", rate_limits: limits } })

      one = described_class.call(controller: "SessionsController").content.first[:text]
      full = described_class.call(detail: "full").content.first[:text]

      expect(one).to include("**Rate limits:**\n- to: 10, within: 3.minutes, only: :create\n- to: 100, within: 1.hour, name: \"long\"")
      expect(full).to include('- Rate limit: to: 10, within: 3.minutes, only: :create; to: 100, within: 1.hour, name: "long"')
    end

    it "says the engine a static run from its test/dummy does not read, in the listing and when a name is not found" do
      allow(described_class).to receive(:cached_context).and_return({ controllers: { controllers: {}, unread_engine: "../.." } })

      %w[summary standard full].each do |detail|
        expect(described_class.call(detail: detail).content.first[:text]).to include("The engine at `../..` is not read unbooted")
      end
      expect(described_class.call(controller: "Shop::WidgetsController").content.first[:text]).to include("The engine at `../..` is not read unbooted")
    end

    it "leaves an inherited rate limit out of the full listing and names its base in the controller's detail" do
      inherited = { text: "to: 5, within: 1.minute", from: "Admin::BaseController" }
      stub_controllers({ "Admin::ReportsController" => { actions: %w[index], filters: [], parent_class: "Admin::BaseController", rate_limits: [ inherited ] },
                         "Admin::UsersController" => { actions: %w[index], filters: [], parent_class: "Admin::BaseController",
                                                       rate_limits: [ inherited, { text: "to: 2, within: 1.minute" } ] } })

      one = described_class.call(controller: "Admin::ReportsController").content.first[:text]
      full = described_class.call(detail: "full").content.first[:text]

      expect(one).to include("**Rate limit:** to: 5, within: 1.minute _(from Admin::BaseController)_")
      expect(full).not_to include("to: 5, within: 1.minute")
      expect(full).to include("- Rate limit: to: 2, within: 1.minute\n")
    end

    it "names the layout a controller renders in and the settings it and ApplicationController declare" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        FileUtils.mkdir_p(File.join(root, "app/views/layouts"))
        File.write(File.join(root, "app/views/layouts/admin.html.erb"), "")
        File.write(File.join(root, "app/controllers/application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  allow_browser versions: :modern\n  add_flash_types :warning, :info\nend\n")
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        stub_controllers({ "UsersController" => { actions: %w[index], filters: [], parent_class: "ApplicationController",
                                                  layout: { name: "admin" }, settings: [ { text: "wrap_parameters :user, include: [:name, :email_address]" },
                                                                                 { text: "add_flash_types :x", via: "Flashy" } ] } })

        text = described_class.call(controller: "UsersController", detail: "full").content.first[:text]

        expect(text).to include("**Layout:** `admin` (declared in UsersController)")
        expect(text).to include("## Settings\n- `allow_browser versions: :modern` _(from ApplicationController)_\n" \
                                "- `add_flash_types :warning, :info` _(from ApplicationController)_\n" \
                                "- `wrap_parameters :user, include: [:name, :email_address]`\n" \
                                "- `add_flash_types :x` _(through Flashy)_")
      end
    end

    it "summarizes a strong params method's nested keys and arrays beside its permits" do
      params = [ { name: "user_params", requires: "user", permits: [ "name" ], nested: { "preferences" => [ "color" ] }, arrays: [ "tags" ] } ]
      stub_controllers({ "UsersController" => { actions: %w[update], filters: [], parent_class: "ApplicationController", strong_params: params } })

      text = described_class.call(controller: "UsersController").content.first[:text]

      expect(text).to include("- `user_params` (requires: :user) permits: :name, preferences: [:color], tags: []")
    end

    it "says a controller is another under a second name" do
      stub_controllers({ "Login::GoogleController" => { actions: %w[new], filters: [], parent_class: "Login::OauthBaseController", alias_of: "Login::OAuth2Controller" } })

      text = described_class.call(controller: "Login::GoogleController").content.first[:text]

      expect(text).to include("**Alias of:** `Login::OAuth2Controller`, the same class under a second name")
    end

    it "answers an alias's action from the controller it names" do
      stub_controllers({ "Login::GoogleController" => { actions: %w[new], filters: [], alias_of: "Login::OAuth2Controller",
                                                         file: "app/controllers/login/google_controller.rb" },
                         "Login::OAuth2Controller" => { actions: %w[new], filters: [], parent_class: "ApplicationController",
                                                         file: "app/controllers/login/oauth2_controller.rb" } })

      text = described_class.call(controller: "Login::GoogleController", action: "new").content.first[:text]

      expect(text).to include("Login::OAuth2Controller")
      expect(text).not_to include("not found")
    end

    it "prints a computed nested filter as the source writes it" do
      params = [ { name: "user_params", requires: "user", permits: [ "locale" ], computed: { "settings_attributes" => "UserSettings.keys" } } ]
      stub_controllers({ "UsersController" => { actions: %w[update], filters: [], parent_class: "ApplicationController", strong_params: params } })

      text = described_class.call(controller: "UsersController").content.first[:text]

      expect(text).to include("- `user_params` (requires: :user) permits: :locale, settings_attributes: UserSettings.keys")
    end

    it "summarizes the arrays and hashes a nested key permits" do
      params = [ { name: "s_params", requires: "s", permits: [ "hide" ], hashes: [ "colors" ],
                   nested: { "filters" => [ "module_id", { "module_ids" => [] }, { "range" => %w[from to] }, { "opts" => {} } ] } } ]
      stub_controllers({ "SController" => { actions: %w[update], filters: [], parent_class: "ApplicationController", strong_params: params } })

      text = described_class.call(controller: "SController").content.first[:text]

      expect(text).to include("permits: :hide, filters: [:module_id, { module_ids: [] }, { range: [:from, :to] }, { opts: {} }], colors: {}")
    end

    it "prints an array of hashes doubly wrapped, as params.expect spells it" do
      params = [ { name: "thing_params", requires: "thing", permits: [ "name" ], nested: { "items" => [ %w[sku qty] ] } } ]
      stub_controllers({ "ThingsController" => { actions: %w[update], filters: [], parent_class: "ApplicationController", strong_params: params } })

      text = described_class.call(controller: "ThingsController").content.first[:text]

      expect(text).to include("permits: :name, items: [[:sku, :qty]]")
    end

    it "prints a hash filter with keys as the keys it permits" do
      params = [ { name: "s_params", requires: "s", nested: { "prefs" => { "theme" => [], "extra" => {} } } } ]
      stub_controllers({ "SController" => { actions: %w[update], filters: [], parent_class: "ApplicationController", strong_params: params } })

      text = described_class.call(controller: "SController").content.first[:text]

      expect(text).to include("permits: prefs: { theme: [], extra: {} }")
    end

    it "names both strong params methods of a controller under an app parent" do
      stub_controllers({
        "Admin::AccountsController" => {
          actions: %w[index show],
          filters: [ { kind: "before_action", name: "set_account" } ],
          strong_params: [
            { name: "filter_params", permits: %w[origin status] },
            { name: "form_account_batch_params", requires: "form_account_batch", permits: %w[action account_ids] }
          ],
          parent_class: "Admin::BaseController"
        }
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Admin::AccountsController")
      expect(text).to include("- Strong params: filter_params, form_account_batch_params")
    end

    it "names them on a compressed sibling group too" do
      entry = {
        actions: %w[index],
        filters: [],
        strong_params: [ { name: "filter_params", permits: %w[origin] } ],
        parent_class: "Admin::BaseController"
      }
      stub_controllers({
        "Admin::OneController" => entry.dup,
        "Admin::TwoController" => entry.dup,
        "Admin::ThreeController" => entry.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Admin::* (3 controllers)")
      expect(text).to include("- Members: Admin::OneController, Admin::ThreeController, Admin::TwoController")
      expect(text).to include("- Strong params: filter_params")
    end

    # The group key left out rescue_from and rate limits and the group block
    # printed neither, so one member's own vanished from the full listing.
    it "keeps a member's own rate limit and rescue_from out of a sibling group" do
      entry = {
        actions: %w[index],
        filters: [],
        strong_params: [ { name: "filter_params", permits: %w[origin] } ],
        parent_class: "Admin::BaseController"
      }
      stub_controllers({
        "Admin::OneController" => entry.merge(rate_limits: [ { text: "to: 10, within: 1.minute" } ],
                                              rescue_from: [ { exception: "Foo::Error", handler: "nope" } ]),
        "Admin::TwoController" => entry.dup,
        "Admin::ThreeController" => entry.dup,
        "Admin::FourController" => entry.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("- Members: Admin::FourController, Admin::ThreeController, Admin::TwoController")
      expect(text).to include("## Admin::OneController")
      expect(text).to include("- Rate limit: to: 10, within: 1.minute")
      expect(text).to include("- Rescue from: Foo::Error -> nope")
    end

    it "prints the rate limit and rescue_from a whole sibling group shares" do
      entry = {
        actions: %w[index], filters: [], strong_params: [], parent_class: "Admin::BaseController",
        rate_limits: [ { text: "to: 5, within: 1.minute" } ], rescue_from: [ { exception: "Foo::Error", handler: "nope" } ]
      }
      stub_controllers({
        "Admin::OneController" => entry.dup,
        "Admin::TwoController" => entry.dup,
        "Admin::ThreeController" => entry.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Admin::* (3 controllers)")
      expect(text).to include("- Rate limit: to: 5, within: 1.minute")
      expect(text).to include("- Rescue from: Foo::Error -> nope")
    end

    # The group key is the controller's own name under ApplicationController,
    # so look-alike children of it never fold into one block.
    it "lists identical children of ApplicationController one by one" do
      entry = { actions: %w[index], filters: [], strong_params: [], parent_class: "ApplicationController" }
      stub_controllers({ "OneController" => entry.dup, "TwoController" => entry.dup, "ThreeController" => entry.dup })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).not_to include("- Members:")
      expect(text).to include("## OneController", "## ThreeController", "## TwoController")
    end

    # The heading was built from the first member's own class name, so five
    # top-level controllers were filed under a namespace no controller is in.
    # A bare count is not the answer either: it names nothing, and a second
    # such group in the same document repeats it.
    it "heads a group of top-level controllers with a member and a count" do
      entry = { actions: %w[show], filters: [], strong_params: [], parent_class: "ActionController::Base" }
      stub_controllers({
        "CustomCssController" => entry.dup,
        "HealthController" => entry.dup,
        "ManifestsController" => entry.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).not_to include("CustomCssController::*")
      expect(text).to include("## CustomCssController and 2 like it (3 controllers)")
      expect(text).to include("- Members: CustomCssController, HealthController, ManifestsController")
    end

    # A group heads under the namespace every member is really in, not the
    # first segment of the first member's name.
    it "heads a group with the namespace all its members share" do
      entry = { actions: %w[show], filters: [], strong_params: [], parent_class: "Admin::BaseController" }
      stub_controllers({
        "Admin::EmailSubscriptions::FooterTextsController" => entry.dup,
        "Admin::Settings::AboutController" => entry.dup,
        "Admin::Settings::AppearanceController" => entry.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Admin::* (3 controllers)")
      expect(text).to include(
        "- Members: Admin::EmailSubscriptions::FooterTextsController, " \
          "Admin::Settings::AboutController, Admin::Settings::AppearanceController"
      )
    end

    # Every controller the plain listing names has to be findable in the full
    # answer by the constant it really has.
    it "names every controller by its real constant in the full listing" do
      entry = { actions: %w[show], filters: [], strong_params: [], parent_class: "Api::BaseController" }
      names = [ "Api::SearchController", "Api::AsyncRefreshesController", "OAuth::UserinfoController" ]
      stub_controllers(names.to_h { |n| [ n, entry.dup ] })

      text = described_class.call(detail: "full").content.first[:text]

      names.each { |name| expect(text).to include(name) }
      expect(text).not_to include("Api::* ")
    end

    # The booted tier renders a skipped filter struck through. The listing
    # printed it as one the action runs, so the two tiers said the opposite.
    it "strikes through a filter the controller skips" do
      stub_controllers({
        "ActivityPub::InboxesController" => {
          actions: %w[create],
          filters: [
            { kind: "before", name: "authenticate_user!", skipped: true },
            { kind: "before", name: "require_actor_signature!" }
          ],
          strong_params: [],
          parent_class: "ActivityPub::BaseController"
        }
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("- Filters: before require_actor_signature!, ~~authenticate_user!~~ _(skipped)_")
      expect(text).not_to include("before authenticate_user!")
    end

    # The compressed group renders one member's filters for all of them, so a
    # skip has to keep the skipper out of a group of declarers.
    it "does not group a controller that skips a filter with the ones that declare it" do
      declarer = {
        actions: %w[index show],
        filters: [ { kind: "before", name: "authenticate" } ],
        strong_params: [],
        parent_class: "Admin::BaseController"
      }
      stub_controllers({
        "Admin::PostsController" => declarer.merge(
          filters: [ { kind: "before", name: "authenticate", skipped: true } ]
        ),
        "Admin::TagsController" => declarer.dup,
        "Admin::UsersController" => declarer.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Admin::PostsController")
      expect(text).to include("- Filters: ~~authenticate~~ _(skipped)_")
      expect(text).not_to include("## Admin::* (3 controllers)")
    end

    # The static walk records the superclass as written, so two namespaces
    # that each define their own BaseController arrive spelled the same. The
    # group key read that raw spelling while the rendered filter chain
    # resolved it, so unrelated controllers shared one group and were given a
    # chain that is not theirs.
    it "groups by the parent the chain walk resolves, not the source spelling" do
      member = { actions: %w[index], filters: [], strong_params: [], parent_class: "BaseController" }
      stub_controllers({
        "Admin::BaseController" => {
          actions: [], strong_params: [], parent_class: "ApplicationController",
          filters: [ { kind: "before", name: "set_referrer_policy_header" } ]
        },
        "Settings::BaseController" => {
          actions: [], strong_params: [], parent_class: "ApplicationController",
          filters: [ { kind: "before", name: "authenticate_user!" } ]
        },
        "Admin::DashboardController" => member.dup,
        "Settings::Exports::BookmarksController" => member.dup,
        "Settings::Exports::ListsController" => member.dup,
        "Settings::Exports::MutedAccountsController" => member.dup
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("- Inherits: Settings::BaseController")
      expect(text).not_to include("- Inherits: BaseController")
      expect(text).to include("## Admin::DashboardController")
      expect(text).not_to include("- Members: Admin::DashboardController")
      expect(text).to include("- Filters: before authenticate_user!")
    end

    # The listing resolves the parent and the single-controller answer read
    # the raw spelling, so one tool named two parents for one controller.
    it "heads both answers with the same parent for one controller" do
      member = { actions: %w[index], filters: [], strong_params: [], parent_class: "BaseController" }
      stub_controllers({
        "Settings::BaseController" => {
          actions: [], strong_params: [], parent_class: "ApplicationController",
          filters: [ { kind: "before", name: "authenticate_user!" } ]
        },
        "Settings::Exports::BookmarksController" => member.dup,
        "Settings::Exports::ListsController" => member.dup,
        "Settings::Exports::MutedAccountsController" => member.dup
      })

      listing = described_class.call(detail: "full").content.first[:text]
      single = described_class.call(controller: "Settings::Exports::BookmarksController").content.first[:text]

      expect(listing).to include("- Inherits: Settings::BaseController")
      expect(single).to include("**Parent:** `Settings::BaseController`")
    end

    it "heads a compact controller with the top-level parent its nesting reads" do
      stub_controllers({
        "BaseController" => { actions: [], filters: [], strong_params: [], parent_class: "ApplicationController" },
        "Api::BaseController" => { actions: [], filters: [], strong_params: [], parent_class: "ApplicationController" },
        "Api::UsersController" => {
          actions: %w[index], filters: [], strong_params: [], parent_class: "BaseController", parent_nesting: []
        }
      })

      single = described_class.call(controller: "Api::UsersController").content.first[:text]

      expect(single).to include("**Parent:** `BaseController`")
    end

    # Nothing in the payload can qualify a framework or gem base, and
    # inventing a namespace for it would be a guess.
    it "keeps the raw spelling of a parent no entry resolves" do
      stub_controllers({
        "Api::WidgetsController" => {
          actions: %w[index], filters: [], strong_params: [], parent_class: "ActionController::Metal"
        },
        "WidgetsController" => {
          actions: %w[index], filters: [], strong_params: [], parent_class: "Grape::API"
        }
      })

      namespaced = described_class.call(controller: "Api::WidgetsController").content.first[:text]
      plain = described_class.call(controller: "WidgetsController").content.first[:text]

      expect(namespaced).to include("**Parent:** `ActionController::Metal`")
      expect(plain).to include("**Parent:** `Grape::API`")
    end

    # A controller that defines no action of its own is an answer. Omitting
    # the line left a reader unable to tell it from a walk that did not look,
    # which is the reason the other listings say "(no public actions)".
    it "says a controller has no public actions in every detail level" do
      stub_controllers({
        "Admin::BaseController" => { actions: [], filters: [], strong_params: [], parent_class: "ApplicationController" }
      })

      standard = described_class.call(detail: "standard").content.first[:text]
      full = described_class.call(detail: "full").content.first[:text]
      single = described_class.call(controller: "Admin::BaseController").content.first[:text]

      expect(standard).to include("- **Admin::BaseController** - (no public actions)")
      expect(full).to include("- Actions: (no public actions)")
      expect(single).to include("## Actions\n(no public actions)")
    end

    # A skip's constraint decides whether the filter is struck through, so
    # two controllers whose skips differ only in the constraint must not
    # share a group and one rendered chain.
    it "tells a conditional skip apart from an outright one in the group key" do
      sibling = {
        actions: %w[index], strong_params: [], parent_class: "Api::BaseController",
        filters: [ { kind: "before", name: "require_user!", skipped: true } ]
      }
      stub_controllers({
        "Api::BaseController" => {
          actions: [], strong_params: [], parent_class: "ApplicationController",
          filters: [ { kind: "before", name: "require_user!" } ]
        },
        "Api::AController" => sibling.dup,
        "Api::BController" => sibling.dup,
        "Api::CController" => sibling.merge(
          filters: [ { kind: "before", name: "require_user!", skipped: true, unless: "public_fetch_mode?" } ]
        )
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Api::CController")
      expect(text).to include("- Filters: before require_user! (skipped unless: public_fetch_mode?)")
      expect(text).not_to include("- Members: Api::AController, Api::BController, Api::CController")
    end

    # The group's filter line prints an active filter's if: too, so two
    # siblings whose filters differ only in it must not share one line.
    it "tells an active filter's condition apart in the group key" do
      sibling = {
        actions: %w[index], strong_params: [], parent_class: "Api::BaseController",
        filters: [ { kind: "before", name: "x", if: "a?" } ]
      }
      stub_controllers({
        "Api::BaseController" => { actions: [], strong_params: [], parent_class: "ApplicationController", filters: [] },
        "Api::AController" => sibling.dup,
        "Api::BController" => sibling.dup,
        "Api::CController" => sibling.merge(filters: [ { kind: "before", name: "x", if: "b?" } ])
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Api::CController")
      expect(text).to include("- Filters: before x (if: b?)")
      expect(text).not_to include("- Members: Api::AController, Api::BController, Api::CController")
    end

    it "pairs each rescued exception with its handler" do
      stub_controllers({
        "MediaProxyController" => {
          actions: %w[show],
          filters: [],
          strong_params: [],
          rescue_from: [
            { exception: "ActiveRecord::RecordInvalid", handler: "not_found" },
            { exception: "Social::NotPermittedError" }
          ],
          parent_class: "ApplicationController"
        }
      })

      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("- Rescue from: ActiveRecord::RecordInvalid -> not_found, Social::NotPermittedError")
    end

    it "pairs them on the single-controller answer as well" do
      stub_controllers({
        "MediaProxyController" => {
          actions: %w[show],
          filters: [],
          strong_params: [],
          rescue_from: [ { exception: "ActiveRecord::RecordInvalid", handler: "not_found" } ],
          parent_class: "ApplicationController"
        }
      })

      text = described_class.call(controller: "MediaProxyController").content.first[:text]

      expect(text).to include("- `rescue_from` ActiveRecord::RecordInvalid -> not_found")
    end

    # The listing rendered the class's own filter records while the
    # single-controller answer resolved the chain, so one tool gave two
    # answers to one question about the same controller. A skip carrying
    # `unless:` does not take the filter out on every request, so neither
    # answer strikes it through.
    it "says the same thing about a conditional skip in both answers" do
      stub_controllers({
        "ApplicationController" => {
          actions: [],
          filters: [ { kind: "before", name: "require_functional!", declared: true } ],
          strong_params: []
        },
        "AccountsController" => {
          actions: %w[show],
          parent_class: "ApplicationController",
          filters: [
            { kind: "before", name: "require_functional!", skipped: true, unless: "limited_federation_mode?" }
          ],
          strong_params: []
        }
      })

      listing = described_class.call(detail: "full").content.first[:text]
      single = described_class.call(controller: "AccountsController").content.first[:text]

      expect(listing).to include("- Filters: before require_functional! (skipped unless: limited_federation_mode?)")
      expect(listing).not_to include("~~require_functional!~~")
      expect(single).to include("**require_functional!** _(from ApplicationController)_ (skipped unless: limited_federation_mode?)")
      expect(single).not_to include("~~require_functional!~~")
    end

    # The colon is what says the app named a method rather than writing an
    # expression, and callbacks and validations both print it.
    it "spells a symbol skip condition as the symbol it is" do
      stub_controllers({
        "ApplicationController" => {
          actions: [], strong_params: [],
          filters: [ { kind: "before", name: "require_functional!", declared: true } ]
        },
        "AccountsController" => {
          actions: %w[show], parent_class: "ApplicationController", strong_params: [],
          filters: [ { kind: "before", name: "require_functional!", skipped: true, unless: :limited_federation_mode? } ]
        }
      })

      single = described_class.call(controller: "AccountsController").content.first[:text]

      expect(single).to include("(skipped unless: :limited_federation_mode?)")
    end

    # The example above hands the tool a record written by hand, so the colon
    # it checks could come from the spec rather than from the reader. This one
    # builds the record the way the introspector does, out of source.
    it "spells a symbol skip condition as the symbol it is, reading the record off source" do
      source = <<~RUBY
        class AccountsController < ApplicationController
          skip_before_action :require_functional!, unless: :limited_federation_mode?
        end
      RUBY
      stub_controllers({
        "ApplicationController" => {
          actions: [], strong_params: [],
          filters: [ { kind: "before", name: "require_functional!", declared: true } ]
        },
        "AccountsController" => {
          actions: %w[show], parent_class: "ApplicationController", strong_params: [],
          filters: RailsAiContext::Introspectors::ControllerFilters.from_source(source)
        }
      })

      single = described_class.call(controller: "AccountsController").content.first[:text]

      expect(single).to include("(skipped unless: :limited_federation_mode?)")
      expect(single).not_to include("unless: limited_federation_mode?")
    end

    # An `if:` on a filter that runs was never printed, so a filter that runs
    # on some requests read as one that runs on every request.
    it "names the condition a declared filter runs under" do
      source = <<~RUBY
        class AccountsController < ApplicationController
          before_action :require_account_signature!, if: -> { request.format == :json }
          before_action :store_referrer, except: :raise_not_found, if: :devise_controller?
        end
      RUBY
      stub_controllers({
        "AccountsController" => {
          actions: %w[show raise_not_found], strong_params: [],
          filters: RailsAiContext::Introspectors::ControllerFilters.from_source(source)
        }
      })

      single = described_class.call(controller: "AccountsController").content.first[:text]

      expect(single).to include("**require_account_signature!** (if: -> { request.format == :json })")
      expect(single).to include("**store_referrer** (except: raise_not_found) (if: :devise_controller?)")
    end

    # A marker says nothing about when the skip applies; the line does.
    it "names a lambda skip condition with the line the file wrote" do
      stub_controllers({
        "ApplicationController" => {
          actions: [],
          filters: [ { kind: "around", name: "set_locale", declared: true } ],
          strong_params: []
        },
        "AccountsController" => {
          actions: %w[show],
          parent_class: "ApplicationController",
          filters: [
            { kind: "around", name: "set_locale", skipped: true,
              if: "-> { [:json, :rss].include?(request.format&.to_sym) }" }
          ],
          strong_params: []
        }
      })

      single = described_class.call(controller: "AccountsController").content.first[:text]

      expect(single).to include("(skipped if: -> { [:json, :rss].include?(request.format&.to_sym) })")
      expect(single).not_to include("[INFERRED]")
    end

    it "keeps a filter a skip takes out only under an if around it, and names that if" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        source = <<~RUBY
          class PostsController < ApplicationController
            skip_before_action :authenticate if Rails.env.development?
            def show; end
          end
        RUBY
        File.write(File.join(root, "app/controllers/posts_controller.rb"), source)
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        stub_controllers({
          "ApplicationController" => { actions: [], filters: [ { kind: "before", name: "authenticate", declared: true } ], strong_params: [] },
          "PostsController" => {
            actions: %w[show], parent_class: "ApplicationController", strong_params: [],
            file: "app/controllers/posts_controller.rb",
            filters: RailsAiContext::Introspectors::ControllerFilters.from_source(source)
          }
        })

        [ { controller: "PostsController" }, { controller: "PostsController", action: "show" } ].each do |args|
          text = described_class.call(**args).content.first[:text]

          expect(text).not_to include("~~authenticate~~")
          expect(text).to include("authenticate** _(from ApplicationController)_ (skipped `if Rails.env.development?`)")
        end
      end
    end
  end

  describe "an action calling a protected or private method" do
    it "inlines it under Private Methods Called" do
      text = answer_for({ "app/controllers/widgets_controller.rb" => <<~RUBY }, controller: "WidgetsController", action: "show")
        class WidgetsController < ApplicationController
          def show
            load_widget
          end

          protected

          def load_widget
            @widget = Widget.find(params[:id])
          end
        end
      RUBY

      expect(text).to include("## Private Methods Called")
      expect(text).to include("### load_widget")
    end

    it "inlines the body of a private method the action calls" do
      text = answer_for({ "app/controllers/widgets_controller.rb" => <<~RUBY }, controller: "WidgetsController", action: "show")
        class WidgetsController < ApplicationController
          def show
            load_widget
          end

          private

          def load_widget
            @widget = Widget.find(params[:id])
          end
        end
      RUBY

      expect(text).to include("## Private Methods Called")
      expect(text).to include("### load_widget")
      expect(text).to include("@widget = Widget.find(params[:id])")
    end

    it "parses the action's source once, outside the shared parse cache" do
      snippet_parses = 0
      allow(Prism).to receive(:parse).and_wrap_original do |original, source, *rest, **opts|
        snippet_parses += 1 if source.start_with?("  def show")
        original.call(source, *rest, **opts)
      end
      RailsAiContext::AstCache.clear

      text = answer_for({ "app/controllers/widgets_controller.rb" => <<~RUBY }, controller: "WidgetsController", action: "show")
        class WidgetsController < ApplicationController
          def show
            load_widget
            SyncJob.perform_later(@widget)
            redirect_to widgets_path
          end

          private

          def load_widget
            @widget = Widget.find(params[:id])
          end
        end
      RUBY

      expect(text).to include("### load_widget", "redirect_to widgets_path", "SyncJob.perform_later")
      expect(snippet_parses).to eq(1)
      expect(RailsAiContext::AstCache::STORE.values.map { |r| r.source.source }).not_to include(a_string_starting_with("  def show"))
    end

    it "inlines a private method passed as an argument or with a call chained after it" do
      text = answer_for({ "app/controllers/posts_controller.rb" => <<~RUBY }, controller: "PostsController", action: "index")
        class PostsController < ApplicationController
          def index
            @posts = paginate(scope)
            @count = visible_posts.size
            # archived_posts, once the archive ships
          end

          private

          def scope
            Post.where(published: true)
          end

          def paginate(rel)
            rel.limit(20)
          end

          def visible_posts
            Post.visible
          end

          def archived_posts
            Post.archived
          end
        end
      RUBY
      called = text[/## Private Methods Called.*/m].scan(/^### (\w+)/).flatten

      expect(called).to contain_exactly("paginate", "scope", "visible_posts")
      expect(text).to include("Post.where(published: true)", "Post.visible")
    end
  end

  describe "an inherited filter" do
    # An inherited filter names where it was declared, not whichever class
    # happens to be the direct parent.
    it "names the grandparent an inherited filter was declared on" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: {
          "ApplicationController" => { actions: [], filters: [ { kind: "before_action", name: "authenticate", declared: true } ] },
          "Admin::BaseController" => { actions: [], filters: [], parent_class: "ApplicationController" },
          "Admin::PostsController" => { actions: %w[index], filters: [], parent_class: "Admin::BaseController" }
        } }
      )

      text = described_class.call(controller: "Admin::PostsController").content.first[:text]

      expect(text).to include("_(from ApplicationController)_")
      expect(text).not_to include("_(from Admin::BaseController)_")
    end
  end

  # Rails counts a public method of an ApplicationController concern among
  # the actions of every controller below it. The listing takes one only
  # where a route names it, and a lookup of an unrouted one by name answered
  # "not found".
  describe "an action a parent's concern defines" do
    def lookup(listed, *actions)
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers/concerns"))
        File.write(File.join(root, "app/controllers/application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  include Pageable\nend\n")
        File.write(File.join(root, "app/controllers/concerns/pageable.rb"),
                   "module Pageable\n  def page_info\n    head :ok\n  end\n\n  def paged?\n    true\n  end\nend\n")
        File.write(File.join(root, "app/controllers/posts_controller.rb"),
                   "class PostsController < ApplicationController\n  def index; end\nend\n")
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        allow(described_class).to receive(:cached_context).and_return(
          controllers: { controllers: {
            "ApplicationController" => { actions: [], filters: [], file: "app/controllers/application_controller.rb" },
            "PostsController" => { actions: listed, filters: [], parent_class: "ApplicationController",
                                   file: "app/controllers/posts_controller.rb" }
          } }
        )
        actions.map { |action| described_class.call(controller: "PostsController", action: action).content.first[:text] }
      end
    end

    it "is found by name, read from the concern, and says it is inherited and why it is not listed" do
      found, predicate = lookup(%w[index], "page_info", "paged?")

      expect(found).to include("# PostsController#page_info")
      expect(found).to include("**Inherited:** from ApplicationController, defined in `app/controllers/concerns/pageable.rb`.\n" \
                               "**Not listed:** The action list takes a method a concern or a parent controller gives only " \
                               "where a route names it for this controller. Rails counts it among this controller's actions all the same.")
      expect(found).to include("## Source (`app/controllers/concerns/pageable.rb`, lines 2-4)\n```ruby\n  def page_info\n    head :ok")
      expect(predicate).to include("Action 'paged?' not found in PostsController")
    end

    it "names the parent of a listed one too, without the note about the list" do
      found = lookup(%w[index page_info], "page_info").first

      expect(found).to include("**Inherited:** from ApplicationController, defined in `app/controllers/concerns/pageable.rb`.\n")
      expect(found).not_to include("**Not listed:**")
    end
  end

  # Every read of the shared cache is a deep copy of the whole payload, so a
  # listing that reads it once per controller pays for the app twice over.
  describe "shared context reads in the full listing" do
    def context_with(count)
      entries = (1...(count + 1)).to_h do |i|
        [ "Admin::Group#{i}Controller", {
          actions: %w[index show], filters: [], strong_params: [],
          parent_class: "Admin::BaseController"
        } ]
      end
      entries["Admin::BaseController"] = { actions: [], filters: [], parent_class: "ApplicationController" }
      { controllers: { controllers: entries } }
    end

    def reads_for(count)
      described_class.reset_cache!
      reads = 0
      ctx = context_with(count)
      allow(described_class).to receive(:cached_context) do
        reads += 1
        ctx
      end
      described_class.call(detail: "full", limit: 400)
      reads
    end

    it "reads the shared context the same number of times for 3 controllers as for 40" do
      expect(reads_for(40)).to eq(reads_for(3))
    end
  end

  # One controller is one invocation, not a loop, but the reads were still one
  # per fact rendered, so a controller with a parent and a source file paid
  # more than a bare one.
  describe "shared context reads for a single controller" do
    def reads_for(entries, name)
      described_class.reset_cache!
      reads = 0
      ctx = { controllers: { controllers: entries } }
      allow(described_class).to receive(:cached_context) do
        reads += 1
        ctx
      end
      described_class.call(controller: name)
      reads
    end

    it "reads the shared context as many times for a bare controller as for one with a parent" do
      bare = { "BareController" => { actions: %w[index], filters: [] } }
      rich = {
        "RichController" => {
          actions: %w[index], parent_class: "Admin::BaseController",
          filters: [ { kind: "before", name: "authenticate!" } ],
          file: "app/controllers/rich_controller.rb"
        },
        "Admin::BaseController" => { actions: [], filters: [] }
      }

      expect(reads_for(rich, "RichController")).to eq(reads_for(bare, "BareController"))
    end
  end

  describe "the render map's enqueue side effects" do
    before do
      allow(described_class).to receive(:cached_context)
        .and_return(jobs: { enqueue_helpers: [ { owner: "Jobs", method: "enqueue", job_arg: 0 } ] })
    end

    it "names every enqueue call, a scheduled one and the app's helper included" do
      code = <<~RUBY
        def create
          # AuditJob.perform_later
          RefreshWorker.perform_in(5.minutes, 1)
          Jobs.enqueue(:process_post)
          NotifyJob.set(wait: 1.hour).perform_later
        end
      RUBY

      expect(described_class.send(:extract_render_map, code)[:side_effects]).to eq(
        [ "RefreshWorker.perform_in", "Jobs.enqueue", "NotifyJob.set(wait: 1.hour).perform_later" ]
      )
    end
  end

  describe "the render map's side effects" do
    it "lists no side effect named only in a comment or a string" do
      text = answer_for({ "app/controllers/widgets_controller.rb" => <<~RUBY }, controller: "WidgetsController", action: "create")
        class WidgetsController < ApplicationController
          def create
            # @post.save later
            msg = "call x.destroy now"
            @widget = Widget.new(name: msg)
            @widget.save
            redirect_to widgets_path
          end
        end
      RUBY

      expect(text[/## Side Effects\n(?:- .*\n?)*/].to_s.strip).to eq("## Side Effects\n- @widget.save")
    end

    it "reads a database write as the job and service tools do" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        FileUtils.mkdir_p(File.join(root, "app/models"))
        File.write(File.join(root, "app/models/widget.rb"), "class Widget < ApplicationRecord\nend\n")
        File.write(File.join(root, "app/controllers/widgets_controller.rb"), <<~RUBY)
          class WidgetsController < ApplicationController
            before_action :set_widget, only: :archive

            def archive
              Widget.where(stale: true).update_all(archived: true)
              ActiveRecord::Base.connection.execute("DELETE FROM widgets WHERE stale")
              session.update(widget_id: 1)
              @widget.update(archived: true)
              redirect_to widgets_path
            end

            private

            def set_widget
              @widget = Widget.find(params[:id])
            end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        allow(described_class).to receive(:cached_context).and_return(
          controllers: { controllers: { "WidgetsController" => {
            actions: %w[archive], filters: [], parent_class: "ApplicationController",
            file: "app/controllers/widgets_controller.rb"
          } } }
        )

        text = described_class.call(controller: "WidgetsController", action: "archive").content.first[:text]

        expect(text[/## Side Effects\n(?:- .*\n?)*/].to_s.strip.lines.map(&:strip)).to eq([
          "## Side Effects", "- Widget.where(stale: true).update_all", "- ActiveRecord::Base.connection.execute", "- @widget.update"
        ])
      end
    end

    it "lists a write on a record this file cannot prove, and none on a Hash, params or the session" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        FileUtils.mkdir_p(File.join(root, "app/models"))
        File.write(File.join(root, "app/models/post.rb"), "class Post < ApplicationRecord\nend\n")
        File.write(File.join(root, "app/controllers/posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            before_action :set_post, only: :update

            def update
              @post.update(post_params)
              current_user.update(last_seen_at: Time.current)
              @comment.update_attribute(:read, true)
              params.delete(:token)
              session.update(post_id: @post.id)
              redirect_to @post
            end

            private

            def set_post
              @post = current_user.posts.find(params[:id])
            end

            def post_params
              params.require(:post).permit(:title)
            end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
        allow(described_class).to receive(:cached_context).and_return(
          controllers: { controllers: { "PostsController" => {
            actions: %w[update], filters: [], parent_class: "ApplicationController",
            file: "app/controllers/posts_controller.rb"
          } } }
        )

        text = described_class.call(controller: "PostsController", action: "update").content.first[:text]

        expect(text[/## Side Effects\n(?:- .*\n?)*/].to_s.strip.lines.map(&:strip)).to eq([
          "## Side Effects", "- @post.update", "- current_user.update", "- @comment.update_attribute"
        ])
      end
    end

    it "filters a secret in a side effect's receiver as the source listing does" do
      live_key = "sk_live_#{'b' * 24}"
      text = answer_for({ "app/controllers/widgets_controller.rb" => <<~RUBY }, controller: "WidgetsController", action: "create")
        class WidgetsController < ApplicationController
          def create
            Billing::Client.new(api_key: "#{live_key}", retries: 3).save
            redirect_to widgets_path
          end
        end
      RUBY

      expect(text).not_to include(live_key)
      expect(text[/## Side Effects\n(?:- .*\n?)*/]).to include("[FILTERED]")
    end
  end

  # Calls such as `render json: accounts.map { |a| ... .as_json` and
  # `redirect_to @product (notice: t(".created")`.
  describe "the render map's calls" do
    before { allow(described_class).to receive(:cached_context).and_return({}) }

    it "keeps each call's arguments whole" do
      code = <<~RUBY
        def create
          respond_to do |format|
            format.html { redirect_to @product, notice: t(".created"), status: :see_other }
            format.json { render json: accounts.map { |a| AccountSerializer.new(a).as_json }, status: :created }
          end
        end
      RUBY

      map = described_class.send(:extract_render_map, code)

      expect(map[:redirects]).to eq([ "redirect_to @product (notice: t(\".created\"))" ])
      expect(map[:renders]).to eq([ "render json: accounts.map { |a| AccountSerializer.new(a).as_json }, status: :created" ])
    end

    # A ReviewsController#create that answers turbo_stream with
    # `format.turbo_stream` alone, which renders create.turbo_stream.erb.
    it "names the template a format with no block renders" do
      code = "def create\n  respond_to do |format|\n    format.turbo_stream\n    format.html { redirect_to @product }\n  end\nend\n"

      expect(described_class.send(:extract_render_map, code)[:renders])
        .to eq([ "render :create, formats: :turbo_stream (implicit, from `format.turbo_stream`)" ])
    end
  end

  describe "the render map's implicit format renders" do
    before { allow(described_class).to receive(:cached_context).and_return({}) }

    it "reads no format line from a local that is not the respond_to parameter" do
      code = "def show\n  response = HTTPX.get(url)\n  @data = response.json\n  @title = doc.text\nend\n"

      expect(described_class.send(:extract_render_map, code)[:renders]).to eq([])
    end

    it "reads a format line on a respond_to parameter of any name, quoted as written" do
      { "do |wants|\n    wants.turbo_stream\n  end" => "wants", "{ _1.turbo_stream }" => "_1", "{ it.turbo_stream }" => "it" }.each do |block, name|
        code = "def create\n  respond_to #{block}\nend\n"

        expect(described_class.send(:extract_render_map, code)[:renders])
          .to eq([ "render :create, formats: :turbo_stream (implicit, from `#{name}.turbo_stream`)" ])
      end
    end
  end

  describe "what the answer says it did" do
    around do |example|
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        FileUtils.mkdir_p(File.join(root, "app/views/products"))
        File.write(File.join(root, "app/views/products/index.html.erb"), "")
        File.write(File.join(root, "app/views/products/index.json.jbuilder"), "")
        File.write(File.join(root, "app/controllers/application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  before_action :require_login\n  allow_browser versions: :modern\nend\n")
        @root = root
        example.run
      end
    end

    before do
      allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return({ controllers: { controllers: {
        "ProductsController" => { actions: %w[index], parent_class: "ApplicationController", respond_to_formats: %w[html],
                                  filters: [ { kind: "before", name: "require_login" } ] },
        "Admin::UsersController" => { actions: %w[index], parent_class: "ApplicationController", filters: [] }
      } } })
    end

    def text(**args)
      described_class.call(**args).content.first[:text]
    end

    it "says an action needs a controller" do
      expect(text(action: "index")).to include("_`action:\"index\"` names an action of one controller, so it needs `controller:` too; this is the listing._")
    end

    it "says which controller a bare name was taken to mean" do
      expect(text(controller: "UsersController"))
        .to start_with("_There is no top-level `UsersController`; this is `Admin::UsersController`, the controller that name matches._")
      expect(text(controller: "ProductsController")).to start_with("# ProductsController")
    end

    it "counts a format a template answers beside the controller's views" do
      expect(text(controller: "ProductsController")).to include("**Formats:** html, json (index.json.jbuilder)")
    end

    it "answers for ApplicationController from a controller that inherits it" do
      answer = text(controller: "ApplicationController")

      expect(answer).to start_with("# ApplicationController")
      expect(answer).to include("as ProductsController reads it")
      expect(answer).to include("- `allow_browser versions: :modern`")
      expect(answer).not_to include("not found")
    end
  end

  describe "strong params, read statically" do
    before { described_class.reset_cache! }

    it "lists a method that permits on params, whatever its name, and marks permit!" do
      text = answer_for({ "app/controllers/apps_controller.rb" => <<~RUBY }, controller: "AppsController", detail: "full")
        class AppsController < ApplicationController
          def plug_params(app)
            app.watchers.build if app.watchers.none?
          end

          def manage_published_at_params
            params[:published_at] = Time.current
          end

          private

          def app_params
            params.require(:app).permit!
          end

          def article_params_json
            params.require(:article).permit(:title)
          end
        end
      RUBY
      section = text[/## Strong Params\n(?:- .*\n?)*/]

      expect(section).to include("- `app_params` **WARNING:** `params.permit!` - all parameters allowed")
      expect(section).to include("- `article_params_json` (requires: :article) permits: :title")
      expect(section).not_to include("plug_params")
      expect(section).not_to include("manage_published_at_params")
    end

    it "lists the strong params a controller inherits from its parent, with the parent named" do
      files = {
        "app/controllers/admin/editions_controller.rb" => <<~RUBY,
          class Admin::EditionsController < ApplicationController
            private

            def edition_params
              params.fetch(:edition, {}).permit(*permitted_edition_attributes)
            end
          end
        RUBY
        "app/controllers/admin/publications_controller.rb" => <<~RUBY
          class Admin::PublicationsController < Admin::EditionsController
            private

            def permitted_edition_attributes
              super << :statistics_announcement_id
            end
          end
        RUBY
      }
      text = answer_for(files, controller: "Admin::PublicationsController")

      expect(text).to include("## Strong Params\n- `edition_params` _(from Admin::EditionsController)_")
    end

    # The child's own method is the one that runs, whatever its parent's permits.
    it "lists no parent's strong params method the child overrides with one that permits nothing" do
      files = {
        "app/controllers/application_controller.rb" => <<~RUBY,
          class ApplicationController < ActionController::Base
            private

            def page_params
              params.permit(:page)
            end
          end
        RUBY
        "app/controllers/posts_controller.rb" => <<~RUBY
          class PostsController < ApplicationController
            def index; end

            private

            def page_params
              { page: 1 }
            end
          end
        RUBY
      }
      text = answer_for(files, controller: "PostsController")

      expect(text).not_to include("page_params` _(from ApplicationController)_")
    end

    it "lists a *_params method that returns its parent's strong params method, whatever that one is named" do
      files = {
        "app/controllers/application_controller.rb" => <<~RUBY,
          class ApplicationController < ActionController::Base
            private

            def params_slice(*keys)
              params.slice(*keys).permit(*keys)
            end
          end
        RUBY
        "app/controllers/replies_controller.rb" => <<~RUBY,
          class RepliesController < ApplicationController
            def index; end

            private

            def page_params
              params_slice(:min_id).merge(page: true)
            end
          end
        RUBY
        "app/controllers/notes_controller.rb" => <<~RUBY
          class NotesController < ApplicationController
            def index; end

            private

            def params_slice(*keys) = keys

            def page_params
              params_slice(:min_id).merge(page: true)
            end
          end
        RUBY
      }

      expect(answer_for(files, controller: "RepliesController")).to include("`page_params`")
      expect(answer_for(files, controller: "NotesController")).not_to include("`page_params`")
    end

    it "reads a call in any class as the nearest instance method of that name, as the controller runs it" do
      files = {
        "app/controllers/application_controller.rb" => <<~RUBY,
          class ApplicationController < ActionController::Base
            private

            def params_slice(*keys)
              params.slice(*keys).permit(*keys)
            end

            def plug_params(app)
              app.watchers.build
            end

            def slice_for(*keys)
              params.permit(*keys)
            end
          end
        RUBY
        "app/controllers/middle_controller.rb" => <<~RUBY,
          class MiddleController < ApplicationController
            private

            def mid_params
              slice_for(:a).merge(b: 1)
            end
          end
        RUBY
        "app/controllers/replies_controller.rb" => <<~RUBY,
          class RepliesController < ApplicationController
            def self.params_slice(*keys) = keys

            def index; end

            private

            def page_params
              params_slice(:min_id).merge(page: true)
            end

            def x_params
              plug_params(1).merge(b: 2)
            end
          end
        RUBY
        "app/controllers/notes_controller.rb" => <<~RUBY
          class NotesController < MiddleController
            def index; end

            private

            def slice_for(*keys) = keys
          end
        RUBY
      }
      replies = answer_for(files, controller: "RepliesController")
      notes = answer_for(files, controller: "NotesController")

      expect(replies).to include("`page_params`")
      expect(replies).not_to include("`x_params`")
      expect(notes).not_to include("mid_params")
      expect(answer_for(files, controller: "MiddleController")).to include("`mid_params`")
    end

    it "takes a method a concern the class includes defines at its name, as it runs before the parent's" do
      files = {
        "app/controllers/application_controller.rb" => <<~RUBY,
          class ApplicationController < ActionController::Base
            private

            def filter_params = {}
          end
        RUBY
        "app/controllers/concerns/filtering.rb" => <<~RUBY,
          module Filtering
            private

            def filter_params
              params.permit(:q)
            end
          end
        RUBY
        "app/controllers/posts_controller.rb" => <<~RUBY
          class PostsController < ApplicationController
            include Filtering

            def index; end

            private

            def search_params
              filter_params.merge(page: 1)
            end
          end
        RUBY
      }

      expect(answer_for(files, controller: "PostsController")).to include("`search_params`")
    end

    it "keeps a parent's strong params method when the child defines that name only as a class method or in a nested class" do
      files = {
        "app/controllers/application_controller.rb" => <<~RUBY,
          class ApplicationController < ActionController::Base
            private

            def page_params
              params.permit(:page)
            end
          end
        RUBY
        "app/controllers/posts_controller.rb" => <<~RUBY
          class PostsController < ApplicationController
            def self.page_params = %i[page]

            class << self
              def page_params = %i[page]
            end

            class Pager
              def page_params = {}
            end

            def index; end
          end
        RUBY
      }
      text = answer_for(files, controller: "PostsController")

      expect(text).to include("page_params` _(from ApplicationController)_")
    end

    describe "a permit call whose receiver is not params" do
      let(:files) do
        {
          "app/controllers/application_controller.rb" => <<~RUBY,
            class ApplicationController < ActionController::Base
              before_action :configure_permitted_parameters, if: :devise_controller?

              protected

              def configure_permitted_parameters
                devise_parameter_sanitizer.permit(:sign_up, keys: [:name])
                devise_parameter_sanitizer.permit(:account_update, keys: [:name], token: "#{'q1' * 10}")
              end
            end
          RUBY
          "app/controllers/posts_controller.rb" => <<~RUBY
            class PostsController < ApplicationController
              def index; end
            end
          RUBY
        }
      end

      it "is listed as written, its secrets filtered, with its method and line, on ApplicationController alone" do
        base = answer_for(files, controller: "ApplicationController")
        child = answer_for(files, controller: "PostsController", detail: "full")
        action = answer_for(files, controller: "PostsController", action: "index")

        expect(base).to include("## Strong Params\n- `configure_permitted_parameters` shown as written, what it permits is not expanded: " \
                                "line 7 `devise_parameter_sanitizer.permit(:sign_up, keys: [:name])`; " \
                                "line 8 `devise_parameter_sanitizer.permit(:account_update, keys: [:name], token: \"[FILTERED]\")`")
        expect(child + action).not_to include("configure_permitted_parameters` ", "shown as written", "Strong Params")
        expect(base + child).not_to include("q1q1")
      end

      it "stays on a controller that includes the module making the call" do
        text = answer_for({ "app/controllers/concerns/signup_permits.rb" => <<~RUBY,
          module SignupPermits
            def configure_signup
              devise_parameter_sanitizer.permit(:sign_up, keys: [:name])
            end
          end
        RUBY
                            "app/controllers/posts_controller.rb" => <<~RUBY }, controller: "PostsController", detail: "full")
          class PostsController < ApplicationController
            include SignupPermits

            def index; end
          end
        RUBY

        expect(text).to include("- `configure_signup` _(from SignupPermits)_ shown as written")
      end

      it "is kept off a controller below it in the generated context files" do
        Dir.mktmpdir do |root|
          write_files(root, files)
          payload = RailsAiContext::Introspectors::ControllerIntrospector.new(RailsAiContext::StaticApp.new(root)).send(:static_call)
          output = RailsAiContext::Serializers::MarkdownSerializer.new(controllers: payload).call

          expect(output[/^### PostsController.*?(?=^##|\z)/m]).not_to include("Strong params")
        end
      end

      it "adds nothing to a controller whose permit calls are all on params" do
        text = answer_for({ "app/controllers/posts_controller.rb" => <<~RUBY }, controller: "PostsController", detail: "full")
          class PostsController < ApplicationController
            def index; end

            private

            def search_url
              url_for(params.permit(:q))
            end

            def post_params
              params.require(:post).permit(:title)
            end
          end
        RUBY

        expect(text).to include("## Strong Params\n- `post_params` (requires: :post) permits: :title\n")
        expect(text).not_to include("shown as written")
      end
    end
  end

  describe "actions and rescue handlers a booted class holds beyond its source" do
    before { described_class.reset_cache! }

    let(:meta) do
      { parent_class: "ApplicationController", actions: %w[alpha beta], filters: [], file: "app/controllers/meta_controller.rb",
        runtime_actions: [ { name: "alpha", reflection_only: true, label: "app/controllers/meta_controller.rb:2" },
                           { name: "beta", added_by: "fake_gem", label: "fake_gem-1.0/lib/x.rb:3" } ],
        rescue_from: [ { exception: "IOError", handler: "gem_io", added_by: "fake_gem", label: "fake_gem-1.0/lib/x.rb:5" } ] }
    end

    around do |example|
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers"))
        File.write(File.join(root, "app/controllers/meta_controller.rb"),
                   "class MetaController < ApplicationController\n  %w[alpha beta].each { |a| define_method(a) { head :ok } }\nend\n")
        @root = root
        example.run
      end
    end

    before do
      allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: { "MetaController" => meta } },
        routes: { by_controller: { "meta" => [ { verb: "GET", path: "/meta/alpha", action: "alpha" } ] } }
      )
    end

    it "lists each with where it comes from, never as no public actions" do
      text = described_class.call(controller: "MetaController", detail: "full").content.first[:text]

      expect(text).to include("## Actions\n- `alpha` (`app/controllers/meta_controller.rb:2`) _(reflection only: no line the source reader parses declares it)_\n" \
                              "- `beta` (`fake_gem-1.0/lib/x.rb:3`) _(added by fake_gem)_")
      expect(text).to include("- `rescue_from` IOError -> gem_io _(added by fake_gem)_")
      expect(text).not_to include("no public actions")
    end

    it "says where a runtime-built controller's params are set, and that they are not read" do
      app_set = meta.merge(params_unread: { reflection_only: true, label: "app/admin/meta.rb:2" })
      gem_set = meta.merge(params_unread: { added_by: "fake_gem", label: "fake_gem-1.0/lib/dsl.rb:68" })
      texts = [ app_set, gem_set ].map do |info|
        allow(described_class).to receive(:cached_context).and_return(controllers: { controllers: { "MetaController" => info } })
        described_class.reset_cache!
        described_class.call(controller: "MetaController", detail: "full").content.first[:text]
      end

      expect(texts.first).to include("## Strong Params\n_Its params are set by a call in `app/admin/meta.rb:2` and are not read._")
      expect(texts.last).to include("## Strong Params\n_Its `permitted_params` is built by fake_gem (`fake_gem-1.0/lib/dsl.rb:68`); " \
                                    "the call that sets its params is not read._")
    end

    it "answers for one such action with what is known: where it is defined and its routes" do
      text = described_class.call(controller: "MetaController", action: "alpha").content.first[:text]

      expect(text).to include("# MetaController#alpha")
      expect(text).to include("No `def alpha` in the file defines it: the running class holds it, defined at `app/controllers/meta_controller.rb:2` " \
                              "_(reflection only: no line the source reader parses declares it)_.")
      expect(text).to include("## Routes\n- `GET /meta/alpha`")
      expect(text).not_to include("Could not extract source code")
    end

    it "counts the filters ApplicationController's running chain holds that it does not declare, naming who added them" do
      with_fake_gem do |gem_dir|
        File.write(File.join(@root, "app/controllers/application_controller.rb"), "class ApplicationController < ActionController::Base\nend\n")
        base = Class.new(ActionController::Base)
        base.class_eval("before_action :authenticate_account!\ndef authenticate_account!; end\nbefore_action { true }", File.join(gem_dir, "lib/auth.rb"), 1)
        base.class_eval("before_action { true }", File.join(@root, "config/initializers/hooks.rb"), 2)
        stub_const("ApplicationController", base)
        allow(described_class).to receive(:booted_app?).and_return(true)

        answer = described_class.call(controller: "ApplicationController").content.first[:text]

        expect(answer).to include("_It declares no filter or setting the controllers below it inherit._")
        expect(answer).to include("_Its running filter chain holds 3 filters it does not declare, and they reach every controller below it: " \
                                  "2 added by fake_gem, 1 read from the running app._")
      end
    end

    it "lists the rescue handlers ApplicationController's running class holds, an on_load hook's included" do
      with_fake_gem do |gem_dir|
        base = Class.new(ActionController::Base)
        base.class_eval("rescue_from IOError, with: :gem_io\ndef gem_io; end", File.join(gem_dir, "lib/rescue.rb"), 1)
        base.class_eval("rescue_from KeyError do\n  head :not_found\nend", File.join(@root, "config/initializers/hooks.rb"), 2)
        stub_const("ApplicationController", base)
        allow(described_class).to receive(:booted_app?).and_return(true)

        answer = described_class.call(controller: "ApplicationController").content.first[:text]

        expect(answer).to include("## Rescue Handlers\n_Read from the running class; each reaches every controller below it._\n" \
                                  "- `rescue_from` IOError -> gem_io _(added by fake_gem)_\n" \
                                  "- `rescue_from` KeyError -> config/initializers/hooks.rb:2 _(reflection only: no line the source reader parses declares it)_")
      end
    end
  end
end
