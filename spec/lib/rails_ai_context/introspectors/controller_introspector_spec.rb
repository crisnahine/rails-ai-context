# frozen_string_literal: true

require "spec_helper"
require "fileutils"

RSpec.describe RailsAiContext::Introspectors::ControllerIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "returns a controllers hash" do
      expect(result).to have_key(:controllers)
      expect(result[:controllers]).to be_a(Hash)
    end

    it "discovers PostsController" do
      expect(result[:controllers]).to have_key("PostsController")
    end

    # A gem's controller is in descendants only when something loaded it, which a rake boot
    # and a generator boot do differently (flipflop's dashboard), so it is not the app's.
    describe "a controller defined outside the app" do
      let(:gem_dir) { Dir.mktmpdir }

      after do
        Object.send(:remove_const, :GemThingController) if defined?(GemThingController)
        FileUtils.rm_rf(gem_dir)
        GC.start
      end

      it "is not listed when the bundle is installed under the app root" do
        gem_home = File.join(Rails.root, "vendor", "bundle", "ruby", "3.4.0")
        path = File.join(gem_home, "gems", "thing-1.0", "app", "controllers", "gem_thing_controller.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "class GemThingController < ActionController::Base\n  def show; end\nend\n")
        allow(Gem).to receive(:path).and_return([ gem_home, *Gem.path ])
        load path

        expect(result[:controllers]).not_to have_key("GemThingController")
      ensure
        FileUtils.rm_rf(File.join(Rails.root, "vendor", "bundle"))
        FileUtils.rmdir(File.join(Rails.root, "vendor")) if Dir.exist?(File.join(Rails.root, "vendor")) && Dir.empty?(File.join(Rails.root, "vendor"))
      end

      it "is not listed" do
        path = File.join(gem_dir, "gem_thing_controller.rb")
        File.write(path, "class GemThingController < ActionController::Base\n  def show; end\nend\n")
        load path

        expect(result[:controllers]).not_to have_key("GemThingController")
        expect(result[:controllers]).to have_key("PostsController")
      end
    end

    # One app routes login/google to `module Login; GoogleController = OAuth2Controller; end`.
    describe "a *_controller.rb that names another controller" do
      let(:dir) { File.join(Rails.root, "app/controllers/alias_login") }

      before do
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, "oauth2_controller.rb"), "module AliasLogin\n  class OAuth2Controller < ApplicationController\n    def new; end\n  end\nend\n")
        File.write(File.join(dir, "google_controller.rb"), "module AliasLogin\n  GoogleController = OAuth2Controller\nend\n")
        File.write(File.join(dir, "gmail_controller.rb"), "module AliasLogin\n  GmailController = GoogleController\nend\n")
        # An lti/ims file: the class under an acronym, then the path's spelling assigned to it.
        File.write(File.join(dir, "ims_profile_controller.rb"),
                   "module AliasLogin\n  class IMSProfileController < ApplicationController\n    def show; end\n  end\n  ImsProfileController = IMSProfileController\nend\n")
      end

      after do
        FileUtils.rm_rf(dir)
        Object.send(:remove_const, :AliasLogin) if defined?(AliasLogin)
      end

      it "is listed as an alias of that controller, with its actions and its own file, booted and static" do
        [ result, introspector.static_call ].each do |answer|
          google = answer[:controllers]["AliasLogin::GoogleController"]
          expect(google).to include(alias_of: "AliasLogin::OAuth2Controller", file: "app/controllers/alias_login/google_controller.rb")
          expect(google[:actions]).to eq([ "new" ])
          expect(answer[:controllers]["AliasLogin::GmailController"]).to include(alias_of: "AliasLogin::OAuth2Controller", actions: [ "new" ])
          expect(answer[:controllers]["AliasLogin::OAuth2Controller"][:file]).to eq("app/controllers/alias_login/oauth2_controller.rb")
          expect(answer[:controllers]["AliasLogin::IMSProfileController"]).to include(actions: [ "show" ])
          expect(answer[:controllers]).not_to have_key("AliasLogin::ImsProfileController")
        end
      end
    end

    describe "a *_controller.rb that declares only a module" do
      let(:mixin) { File.join(Rails.root, "app/controllers/listing_scope_controller.rb") }

      before { File.write(mixin, "module ListingScopeController\n  def self.extended(base); end\nend\n") }

      after do
        FileUtils.rm_f(mixin)
        Object.send(:remove_const, :ListingScopeController) if defined?(ListingScopeController)
      end

      it "is not listed, booted or static" do
        expect(result[:controllers]).not_to have_key("ListingScopeController")
        expect(introspector.static_call[:controllers]).not_to have_key("ListingScopeController")
      end
    end

    # A class that answers a name no constant carries stays in
    # ActionController::Base.descendants for the life of the process, and
    # keyed by that name it would overwrite the real controller's entry.
    it "ignores a descendant whose name is not the constant it lives at" do
      Class.new(ActionController::Base) do
        def self.name = "GhostsController"
      end

      expect(result[:controllers]).not_to have_key("GhostsController")
      expect(result[:controllers]["PostsController"][:parent_class]).to eq("ApplicationController")
    end

    # The consumers read :file through Payload in both tiers, so a booted app
    # that answered without it would send them all back to guessing the path.
    it "carries the file each controller was read from" do
      expect(result[:controllers]["PostsController"][:file]).to eq("app/controllers/posts_controller.rb")
    end

    it "extracts all CRUD actions from PostsController" do
      actions = result[:controllers]["PostsController"][:actions]
      expect(actions).to include("index", "show", "new", "create", "edit", "update", "destroy")
    end

    it "extracts filter with correct kind" do
      filters = result[:controllers]["PostsController"][:filters]
      set_post = filters.find { |f| f[:name] == "set_post" }
      expect(set_post).not_to be_nil
      expect(set_post[:kind]).to eq("before")
    end

    it "extracts parent class" do
      expect(result[:controllers]["PostsController"][:parent_class]).to eq("ApplicationController")
    end

    it "extracts strong params with permit details" do
      params = result[:controllers]["PostsController"][:strong_params]
      expect(params).to be_an(Array)
      expect(params.size).to eq(1)

      sp = params.first
      expect(sp[:name]).to eq("post_params")
      expect(sp[:requires]).to eq("post")
      expect(sp[:permits]).to contain_exactly("title", "body", "user_id")
    end

    it "extracts respond_to formats from respond_to blocks" do
      formats = result[:controllers]["PostsController"][:respond_to_formats]
      expect(formats).to contain_exactly("html", "json", "turbo_stream")
    end

    it "detects API controllers" do
      expect(result[:controllers]).to have_key("Api::V1::BaseController")
      api = result[:controllers]["Api::V1::BaseController"]
      expect(api[:api_controller]).to be true
      expect(api[:parent_class]).to include("API")
    end

    it "marks non-API controllers as not api_controller" do
      expect(result[:controllers]["PostsController"][:api_controller]).to be false
    end

    it "excludes ApplicationController" do
      expect(result[:controllers]).not_to have_key("ApplicationController")
    end

    it "extracts concerns array" do
      concerns = result[:controllers]["PostsController"][:concerns]
      expect(concerns).to be_an(Array)
    end

    it "returns turbo_stream_actions for PostsController" do
      turbo_actions = result[:controllers]["PostsController"][:turbo_stream_actions]
      expect(turbo_actions).to include("create")
    end

    context "with a controller that has rescue_from" do
      let(:fixture_ctrl) { File.join(Rails.root, "app/controllers/widgets_controller.rb") }

      before do
        File.write(fixture_ctrl, <<~RUBY)
          class WidgetsController < ApplicationController
            rescue_from ActiveRecord::RecordNotFound, with: :not_found
            rescue_from ActionController::ParameterMissing, with: :bad_request

            def index
              @widgets = []
            end

            private

            def not_found
              head :not_found
            end

            def bad_request
              head :bad_request
            end
          end
        RUBY
      end

      # A loaded controller stays in ActionController::Base.descendants,
      # and so in every later booted payload, until its constant is gone
      # and it is collected.
      after do
        FileUtils.rm_f(fixture_ctrl)
        Object.send(:remove_const, :WidgetsController) if defined?(WidgetsController)
        GC.start
      end

      it "extracts rescue_from declarations" do
        load fixture_ctrl
        rescue_from = result[:controllers]["WidgetsController"][:rescue_from]
        expect(rescue_from).to be_an(Array)
        not_found_entry = rescue_from.find { |r| r[:handler] == "not_found" }
        expect(not_found_entry).not_to be_nil
      end
    end

    context "with a controller that has rate_limit (source parsing)" do
      let(:fixture_ctrl) { File.join(Rails.root, "app/controllers/rate_limited_controller.rb") }

      before do
        # Write source file but do NOT load it - rate_limit is Rails 8+ only.
        # The introspector extracts rate_limit via source parsing, not reflection.
        File.write(fixture_ctrl, <<~RUBY)
          class RateLimitedController < ApplicationController
            rate_limit to: 10, within: 1.minute, only: :index
            rate_limit to: 100,
                       within: 1.hour, # the long window
                       by: -> { request.domain }, name: "long"

            def self.throttle = rate_limit(to: 1, within: 1.second)

            class CsvExport < ActionController::Base
              layout "export"
              allow_browser versions: :modern
              respond_to :csv
              rate_limit to: 1, within: 1.minute
            end

            def index
              render plain: "ok"
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_ctrl) }

      it "leaves out what a class nested in the body declares, as the filter reader does" do
        entry = result[:controllers]["RateLimitedController"]

        expect(entry.slice(:layout, :settings)).to eq({})
        expect(entry[:respond_to_formats]).not_to include("csv")
      end

      # `name:` exists so one controller can declare several limits (rate_limiting.rb).
      it "extracts every rate_limit the class body declares, a call split over lines whole" do
        expect(result[:controllers]["RateLimitedController"][:rate_limits]).to eq([
          { text: "to: 10, within: 1.minute, only: :index", to: 10, within: "1.minute", only: [ "index" ] },
          { text: 'to: 100, within: 1.hour, by: -> { request.domain }, name: "long"', to: 100, within: "1.hour", name: "long" }
        ])
      end
    end

    context "with a controller that has complex respond_to" do
      let(:fixture_ctrl) { File.join(Rails.root, "app/controllers/items_controller.rb") }

      before do
        File.write(fixture_ctrl, <<~RUBY)
          class ItemsController < ApplicationController
            def index
              @items = []
              respond_to do |format|
                if @items.empty?
                  format.html { render :empty }
                end
                format.json { render json: @items }
                format.xml { render xml: @items }
              end
            end
          end
        RUBY
      end

      after do
        FileUtils.rm_f(fixture_ctrl)
        Object.send(:remove_const, :ItemsController) if defined?(ItemsController)
        GC.start
      end

      it "extracts all formats including those after nested end" do
        # Force controller discovery by loading the class
        load fixture_ctrl
        formats = result[:controllers]["ItemsController"][:respond_to_formats]
        expect(formats).to contain_exactly("html", "json", "xml")
      end
    end

    # A file that does not compile is left unloaded (see EagerLoad), and the
    # walk of the files reflection never saw then read its source as though
    # Rails ran it: actions, filters, and no word of the error a model's
    # answer gives. So did a subclass of it, which cannot load either.
    context "with a controller file the app cannot load" do
      let(:broken) { Rails.root.join("app", "controllers", "broken_widgets_controller.rb") }
      let(:child) { Rails.root.join("app", "controllers", "zz_special_widgets_controller.rb") }

      around do |example|
        File.write(broken, "class BrokenWidgetsController < ApplicationController\n  before_action :x\n\n" \
                           "  def index\n    @widgets = Post.where(id: 1\n  end\nend\n")
        File.write(child, "class ZzSpecialWidgetsController < BrokenWidgetsController\n  def show\n  end\nend\n")
        example.run
      ensure
        FileUtils.rm_f([ broken, child ])
      end

      it "names each with why it is left unloaded, and nothing its source holds" do
        broken_entry = result[:controllers]["BrokenWidgetsController"]
        child_entry = result[:controllers]["ZzSpecialWidgetsController"]

        expect(broken_entry.keys).to contain_exactly(:error, :file)
        expect(broken_entry[:file]).to eq("app/controllers/broken_widgets_controller.rb")
        expect(broken_entry[:error]).to match(%r{\Aapp/controllers/broken_widgets_controller\.rb:\d+: syntax error, })
        expect(child_entry).to eq(
          error: "app/controllers/zz_special_widgets_controller.rb needs BrokenWidgetsController, which does not compile: #{broken_entry[:error]}",
          file: "app/controllers/zz_special_widgets_controller.rb"
        )
      end
    end
  end

  describe "permit list extraction" do
    it "parses simple permit list" do
      source = <<~RUBY
        def post_params
          params.require(:post).permit(:title, :body)
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:name]).to eq("post_params")
      expect(result[:requires]).to eq("post")
      expect(result[:permits]).to contain_exactly("title", "body")
    end

    it "keeps a permit key computed at run time as written" do
      source = <<~'RUBY'
        def post_params
          params.require(:post).permit(:title, "#{kind}_ids": [])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:arrays]).to eq([ '#{kind}_ids' ])
    end

    it "parses nested permit" do
      source = <<~RUBY
        def user_params
          params.require(:user).permit(:name, address: [:street, :city, :zip])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "user_params" }
      expect(result[:requires]).to eq("user")
      expect(result[:permits]).to eq([ "name" ])
      expect(result[:nested]).to eq({ "address" => %w[street city zip] })
    end

    it "parses array permit" do
      source = <<~RUBY
        def post_params
          params.require(:post).permit(:title, tag_ids: [])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:permits]).to eq([ "title" ])
      expect(result[:arrays]).to eq([ "tag_ids" ])
    end

    # Rails permits a string key and a braced hash the same as a symbol and a bare one.
    it "parses string keys and a braced hash in permit" do
      source = <<~RUBY
        def post_params
          params.require(:post).permit(:title, "body", { tag_ids: [] })
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:permits]).to eq(%w[title body])
      expect(result[:arrays]).to eq([ "tag_ids" ])
    end

    it "parses string keys in an expect list" do
      source = <<~RUBY
        def post_params
          params.expect(post: [ "title", :body ])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:requires]).to eq("post")
      expect(result[:permits]).to eq(%w[title body])
    end

    it "parses multi-line permit call" do
      source = <<~RUBY
        def post_params
          params.require(:post).permit(
            :title,
            :body,
            :published
          )
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:permits]).to contain_exactly("title", "body", "published")
    end

    it "flags params.permit! as unrestricted" do
      source = <<~RUBY
        def post_params
          params.permit!
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:unrestricted]).to be true
    end

    it "parses params.expect with a keyword array" do
      source = <<~RUBY
        def article_params
          params.expect(article: [ :title, :body, :published ])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "article_params" }
      expect(result[:requires]).to eq("article")
      expect(result[:permits]).to contain_exactly("title", "body", "published")
    end

    it "parses params.expect with nested attributes" do
      source = <<~RUBY
        def user_params
          params.expect(user: [ :name, address: [ :street, :city ] ])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "user_params" }
      expect(result[:requires]).to eq("user")
      expect(result[:permits]).to eq([ "name" ])
      expect(result[:nested]).to eq({ "address" => %w[street city] })
    end

    it "parses params.expect with a doubly-wrapped array-of-hashes" do
      source = <<~RUBY
        def post_params
          params.expect(post: [ :title, comments: [ [ :body ] ] ])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "post_params" }
      expect(result[:requires]).to eq("post")
      expect(result[:permits]).to eq([ "title" ])
      expect(result[:nested]).to eq({ "comments" => [ [ "body" ] ] })
    end

    # In expect, `key: [:a]` is one hash and `key: [[:a]]` an array of them.
    it "keeps a doubly-wrapped list apart from a single hash, at the top and nested" do
      source = "def thing_params = params.expect(thing: [:name, items: [[:sku, :qty]], one: [:a]])\ndef list_params = params.expect(rows: [[:x]])\n"

      thing, list = introspector.send(:extract_strong_params, source)

      expect(thing[:nested]).to eq("items" => [ %w[sku qty] ], "one" => [ "a" ])
      expect(list[:nested]).to eq("rows" => [ [ "x" ] ])
    end

    # `tags: []` permits an array of scalars, in expect as in permit.
    it "reads an empty list inside params.expect as an array of scalars" do
      source = "def user_params = params.expect(user: [:name, { preferences: [:color] }, tags: []])\n"

      result = introspector.send(:extract_strong_params, source).first

      expect(result).to eq(name: "user_params", requires: "user", permits: [ "name" ],
                           nested: { "preferences" => [ "color" ] }, arrays: [ "tags" ])
    end

    # A hash inside a nested list permits more keys under it, and `{}` permits any hash.
    it "keeps the arrays and hashes a nested list permits" do
      source = <<~RUBY
        def settings_params
          params.expect(settings: [ { filters: [ :module_id, { module_ids: [] }, { range: [ :from, :to ] } ] }, { colors: {} }, :hide ])
        end
      RUBY

      result = introspector.send(:extract_strong_params, source).first

      expect(result).to eq(name: "settings_params", requires: "settings", permits: [ "hide" ],
                           nested: { "filters" => [ "module_id", { "module_ids" => [] }, { "range" => %w[from to] } ] },
                           hashes: [ "colors" ])
    end

    it "keeps the arrays and hashes a nested permit list permits" do
      source = "def s_params = params.require(:s).permit(:hide, colors: {}, filters: [ :module_id, { module_ids: [] } ])\n"

      result = introspector.send(:extract_strong_params, source).first

      expect(result).to eq(name: "s_params", requires: "s", permits: [ "hide" ],
                           nested: { "filters" => [ "module_id", { "module_ids" => [] } ] }, hashes: [ "colors" ])
    end

    # Rails treats only an empty `{}` as any hash; a hash with keys permits those keys only.
    it "keeps the keys a non-empty hash filter permits" do
      source = <<~RUBY
        def s_params
          params.require(:s).permit(prefs: { theme: [] }, rows: [ { opts: { size: [], extra: {} } } ])
        end
        def t_params
          params.expect(t: [ { prefs: { theme: [] } } ])
        end
      RUBY

      permit, expect_call = introspector.send(:extract_strong_params, source)

      expect(permit).to eq(name: "s_params", requires: "s",
                           nested: { "prefs" => { "theme" => [] },
                                     "rows" => [ { "opts" => { "size" => [], "extra" => {} } } ] })
      expect(expect_call).to eq(name: "t_params", requires: "t", nested: { "prefs" => { "theme" => [] } })
    end

    # Params held in a local first, or rebuilt as ActionController::Parameters, are still params.
    it "reads a permit on params held in a local or rebuilt from them" do
      source = <<~RUBY
        def user_params
          attrs = params.require(:user)
          attrs.permit(:name)
        end
        def post_params
          ActionController::Parameters.new(params.to_unsafe_h).permit(:title)
        end
        def raw_params
          scoped = params.fetch(:raw, {})
          scoped.permit!
        end
      RUBY

      user, post, raw = introspector.send(:extract_strong_params, source)

      expect(user).to eq(name: "user_params", requires: "user", permits: [ "name" ])
      expect(post).to eq(name: "post_params", permits: [ "title" ])
      expect(raw).to eq(name: "raw_params", unrestricted: true)
    end

    it "keeps a public *_params helper and leaves out an action that permits inline" do
      source = <<~RUBY
        class OrdersController < ApplicationController
          def index
            @orders = Order.where(params.permit(:number))
          end

          def order_params
            params.require(:order).permit(:total)
          end
        end
      RUBY

      names = introspector.send(:extract_strong_params, source, nil, %w[index order_params]).map { |h| h[:name] }

      expect(names).to eq([ "order_params" ])
    end

    # permit! on a slice lets through only the sliced keys (a params_filters helper).
    it "reads permit! on a slice of params as the keys it slices" do
      source = <<~RUBY
        def filter_params
          params.slice(:type, :state, :page).permit!
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source)).to eq([ { name: "filter_params", permits: %w[type state page] } ])
      computed = "def search_params = params.slice(*SEARCH_KEYS).permit!\n"
      expect(introspector.send(:extract_strong_params, computed)).to eq([ { name: "search_params" } ])
    end

    # An enterprise_params that hands params to PermittedAttributes::Enterprise, which permits them.
    it "keeps a *_params method that hands params to another class, or returns another strong-params method" do
      source = <<~RUBY
        def enterprise_params
          @enterprise_params ||= PermittedAttributes::Enterprise.new(params).call.to_h
        end

        def permitted_resource_params
          enterprise_params
        end

        def manage_published_at_params
          params["article"]["published_at"] = Time.find_zone("UTC").parse(params["article"].delete("date"))
        end

        def search_params
          SearchForm.new(params[:q])
        end

        def log_params
          permitted_resource_params
          { safe: true }
        end

        def audit_params
          AuditLog.write(params)
          { safe: true }
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source)).to eq([ { name: "enterprise_params" }, { name: "permitted_resource_params" } ])
    end

    # A render_unauthorized_action or login_back_url can permit only to build a URL.
    it "keeps a method of another name only when it returns what it permits" do
      source = <<~RUBY
        def article_params_json
          params.require(:article).permit(:title)
        end

        def login_back_url
          url_for(params.permit(:back_url).merge(only_path: true))
        end

        def render_unauthorized_action
          redirect_to login_url(params.permit(:authentication_provider))
        end

        def cached_attributes
          @cached_attributes ||= params.require(:post).permit(:body).to_h
        end

        def editable_topic_custom_fields(params_key)
          if (fields = params[params_key]).present?
            fields.permit(*Topic.editable_custom_fields).to_h
          else
            {}
          end
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source).map { |h| h[:name] })
        .to eq(%w[article_params_json cached_attributes editable_topic_custom_fields])
    end

    # A key with a value always filters a nested hash or array; a computed one is kept as written.
    it "keeps a computed nested filter as the source writes it, not as a scalar" do
      source = <<~RUBY
        def user_params = params.expect(user: [:locale, settings_attributes: UserSettings.keys])
        def post_params = params.require(:post).permit(:title, tag_ids: TAG_KEYS)
      RUBY

      user, post = introspector.send(:extract_strong_params, source)

      expect(user).to eq(name: "user_params", requires: "user", permits: [ "locale" ], computed: { "settings_attributes" => "UserSettings.keys" })
      expect(post).to eq(name: "post_params", requires: "post", permits: [ "title" ], computed: { "tag_ids" => "TAG_KEYS" })
    end

    it "reads what a method returns through a local, an explicit return, a case, a guard and || " do
      source = <<~RUBY
        def update_attrs
          attrs = params.require(:user).permit(:name)
          attrs.merge(updated_by: current_user.id)
        end

        def attrs_for_user
          return params.require(:user).permit(:name) if admin?

          {}
        end

        def attrs_by_role
          case role
          when :admin then params.require(:user).permit(:name, :role)
          else params.require(:user).permit(:name)
          end
        end

        def cached_or_fresh
          @attrs || params.require(:user).permit(:email)
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source).map { |h| h[:name] })
        .to eq(%w[update_attrs attrs_for_user attrs_by_role cached_or_fresh])
    end

    # Pundit's permitted_attributes and a parent's strong params are methods this file does not define.
    it "keeps a *_params method that returns another method's answer" do
      source = <<~RUBY
        def post_params
          permitted_attributes(@post)
        end

        def item_params
          base_item_params.merge(owner_id: current_user.id)
        end

        def plug_params(app)
          app.watchers.build if app.watchers.none?
        end

        def default_params = { page: 1 }

        def edition_params
          super.merge(statistics_announcement_id: 1)
        end

        def form_params
          Form.new(self.params).attributes
        end

        def owner_params
          current_user.attributes.slice("name")
        end

        def watcher_params(app)
          build_watchers(app)
        end

        def page_params
          params[:page] || default_page
        end

        def checkout_params
          permitted_checkout_attributes
        end

        def resource_params
          [ permitted_params[:post] ]
        end

        def order_params
          params.require(resource.object_name).permit(:total)
        end

        def build_nation_params
          edition_params["nation_inapplicabilities_attributes"]["0"] = nil unless checked
        end

        def clean_logo_params
          organisation_params.delete(:logo_cache)
        end

        def digest_params
          params_digest
        end

        def keys_params
          unpermitted_keys
        end
      RUBY

      found = introspector.send(:extract_strong_params, source)

      expect(found.map { |h| h[:name] }).to eq(%w[post_params item_params edition_params form_params checkout_params resource_params order_params])
      expect(found.last).to eq(name: "order_params", permits: [ "total" ])
    end

    it "reads a permit on each item of params a block walks, and a value read from the permit only under a *_params name" do
      source = <<~RUBY
        def items_params
          params.require(:items).map { |item| item.permit(:name, :qty) }
        end

        def post_id
          params.expect(:id)
        end

        def sort_direction
          params.permit(:dir)[:dir] || "asc"
        end

        def update_attrs
          params.require(:user).permit(:name).to_h.merge(by: 1)
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source)).to eq([ { name: "items_params", requires: "items", permits: %w[name qty] },
                                                                        { name: "update_attrs", requires: "user", permits: [ "name" ] } ])
    end

    it "reads params an ivar or a ||= local holds, params handed on as a keyword, and Devise's sanitizer" do
      source = <<~RUBY
        def a_params
          @raw = params.require(:a)
          @raw.permit(:x)
        end

        def b_params
          raw ||= params.require(:b)
          raw.permit(:y)
        end

        def clean_params
          Sanitizer.new(params: params).call
        end

        def account_update_params
          devise_parameter_sanitizer.sanitize(:account_update)
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source)).to eq([ { name: "a_params", requires: "a", permits: [ "x" ] },
                                                                        { name: "b_params", requires: "b", permits: [ "y" ] },
                                                                        { name: "clean_params" }, { name: "account_update_params" } ])
    end

    it "reads a *_params method that returns what another strong params method in the file does, whatever that one is named" do
      source = <<~RUBY
        def build_attrs
          params.require(:post).permit(:title)
        end

        def post_params
          build_attrs.merge(author_id: 1)
        end
      RUBY

      expect(introspector.send(:extract_strong_params, source).map { |entry| entry[:name] }).to eq(%w[build_attrs post_params])
    end

    it "reads no permit list from a permit on something that is not params, and keeps the call as written" do
      source = <<~RUBY
        def plug_params(app)
          app.permit(:name)
        end
      RUBY
      expect(introspector.send(:extract_strong_params, source)).to eq([ { name: "plug_params", as_written: [ { text: "app.permit(:name)", line: 2 } ] } ])
    end

    it "leaves out a method named like strong params that permits nothing" do
      source = <<~RUBY
        def post_params
          params[:post]
        end
      RUBY
      expect(introspector.send(:extract_strong_params, source)).to eq([])
    end

    it "handles hash rocket nested syntax" do
      source = <<~RUBY
        def user_params
          params.require(:user).permit(:name, :address => [:street, :city])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "user_params" }
      expect(result[:nested]).to eq({ "address" => %w[street city] })
    end

    it "handles combined nested and array permits" do
      source = <<~RUBY
        def order_params
          params.require(:order).permit(:total, item_ids: [], address: [:line1, :line2])
        end
      RUBY
      result = introspector.send(:extract_strong_params, source).find { |h| h[:name] == "order_params" }
      expect(result[:permits]).to eq([ "total" ])
      expect(result[:arrays]).to eq([ "item_ids" ])
      expect(result[:nested]).to eq({ "address" => %w[line1 line2] })
    end
  end

  describe "a filter an outside module defines" do
    it "names the module that defines the filter's method, and no other filter" do
      stub_const("OutsideMixin", Module.new {
        def self.name = "OutsideMixin"
        def outside_filter; end
      })
      stub_const("QuietMixin", Module.new { def self.name = "QuietMixin" })
      app_base = Class.new(ActionController::Base) do
        include QuietMixin
        before_action :base_filter
        def base_filter; end
      end
      ctrl = Class.new(app_base) do
        include OutsideMixin
        before_action :outside_filter
      end

      reflection = [ { kind: "before", name: "base_filter" }, { kind: "before", name: "outside_filter" } ]
      filters = introspector.send(:from_unread_mixins, ctrl, reflection)

      expect(filters.find { |f| f[:name] == "outside_filter" }).to include(from_concern: "OutsideMixin")
      expect(filters.find { |f| f[:name] == "base_filter" }).not_to have_key(:from_concern)
    end
  end

  # Reflection drops an excluded name, and merging the class body back in
  # must not bring it back. The class is named after construction, as the
  # chain specs below do: an unnamed class makes extract_filters raise, and
  # its rescue hands back the same empty list this used to expect.
  describe "excluded_filters on the booted tier" do
    it "does not hand back the names reflection already dropped" do
      allow(RailsAiContext.configuration).to receive(:excluded_filters).and_return(%w[set_post])
      ctrl = Class.new(ActionController::Base) do
        before_action :set_post
      end
      ctrl.define_singleton_method(:name) { "PostsController" }
      source = <<~RUBY
        class PostsController < ApplicationController
          before_action :set_post

          def show; end
        end
      RUBY
      allow(RailsAiContext).to receive(:debug_fail) { |e, *| raise e }

      names = introspector.send(:extract_filters, ctrl, source).map { |f| f[:name] }

      expect(names).not_to include("set_post")
    end
  end

  # Folding skip_before_action into a plain "before" kind lost the skip, and
  # the listing then printed the filter as one the action runs.
  describe "a skipped filter in source" do
    it "keeps the skip on the record" do
      source = <<~RUBY
        class InboxesController < ApplicationController
          skip_before_action :authenticate_user!
          before_action :require_actor_signature!
        end
      RUBY

      filters = introspector.send(:extract_filters_from_source, source)

      expect(filters).to include(a_hash_including(name: "authenticate_user!", kind: "before", skipped: true))
      expect(filters.find { |f| f[:name] == "require_actor_signature!" }).not_to have_key(:skipped)
    end
  end

  # A skip states what does not run, so its only:/except: is the opposite of
  # the filter's own. Copying it onto the reflection record inverted the
  # per-action answer: an authentication filter was named on the one action
  # where the skip applies and dropped from every action where it runs.
  describe "a class whose body skips an inherited filter for some actions" do
    let(:base_source) do
      <<~RUBY
        module Admin
          class BaseController < ApplicationController
            skip_before_action :authenticate!, only: [ :index ]
            before_action :require_admin
            after_action :audit
          end
        end
      RUBY
    end

    let(:reports_source) do
      <<~RUBY
        module Admin
          class ReportsController < BaseController
            before_action :load_report, except: :index
            skip_before_action :set_locale

            def index; end
            def show; end
          end
        end
      RUBY
    end

    # Named after construction: the inherited hook resolves a helper module
    # from the class name, and these names carry no constant.
    def build_chain
      app_ctrl = Class.new(ActionController::Base) do
        before_action :authenticate!
        before_action :set_locale
      end
      base = Class.new(app_ctrl) do
        skip_before_action :authenticate!, only: [ :index ]
        before_action :require_admin
        after_action :audit
      end
      reports = Class.new(base) do
        before_action :load_report, except: :index
        skip_before_action :set_locale
      end
      app_ctrl.define_singleton_method(:name) { "ApplicationController" }
      base.define_singleton_method(:name) { "Admin::BaseController" }
      reports.define_singleton_method(:name) { "Admin::ReportsController" }
      [ app_ctrl, base, reports ]
    end

    before do
      sources = {
        "ApplicationController" => "class ApplicationController < ActionController::Base\n" \
                                   "  before_action :authenticate!\n  before_action :set_locale\nend\n",
        "Admin::BaseController" => base_source,
        "Admin::ReportsController" => reports_source
      }
      allow(introspector).to receive(:read_source) { |k| sources[k.name] }
    end

    it "does not give the filter the skip's own constraint" do
      _app, base, = build_chain

      authenticate = introspector.send(:extract_filters, base, base_source).find { |f| f[:name] == "authenticate!" }

      expect(authenticate).not_to have_key(:only)
      expect(authenticate).not_to have_key(:except)
    end

    it "marks the records the class declares in its own body" do
      _app, base, = build_chain

      filters = introspector.send(:extract_filters, base, base_source)

      expect(filters.find { |f| f[:name] == "require_admin" }[:declared]).to be(true)
      expect(filters.find { |f| f[:name] == "set_locale" }).not_to have_key(:declared)
    end

    it "carries the class's own skip records the way the static tier does" do
      _app, base, reports = build_chain

      expect(introspector.send(:extract_filters, base, base_source))
        .to include(a_hash_including(name: "authenticate!", skipped: true, only: %w[index]))
      expect(introspector.send(:extract_filters, reports, reports_source))
        .to include(a_hash_including(name: "set_locale", skipped: true))
    end
  end

  # Each spec here builds its own chain and stubs read_source itself where it
  # needs a parent body; none reads the fixtures of the describe above.
  describe "a booted chain read beside the class body" do
    # A compiled callback keeps its condition in a Proc, so the booted tier
    # reads conditions from the class body the way the static tier does. The
    # two tiers answering one line differently is the failure to prevent.
    it "names a lambda filter condition the way the static tier names it" do
      ctrl = Class.new(ActionController::Base) do
        before_action :require_signature, if: -> { request.format == :json }
      end
      ctrl.define_singleton_method(:name) { "StatusesController" }
      source = <<~RUBY
        class StatusesController < ActionController::Base
          before_action :require_signature, if: -> { request.format == :json }
        end
      RUBY
      allow(introspector).to receive(:read_source) { |k| k == ctrl ? source : nil }

      booted = introspector.send(:extract_filters, ctrl, source).find { |f| f[:name] == "require_signature" }
      static = introspector.send(:extract_filters_from_source, source).find { |f| f[:name] == "require_signature" }

      expect(booted[:if]).to eq("-> { request.format == :json }")
      expect(static[:if]).to eq(booted[:if])
    end

    it "names the if around a filter declaration the way the static tier names it" do
      ctrl = Class.new(ActionController::Base) do
        before_action :dev_banner if true
      end
      ctrl.define_singleton_method(:name) { "StatusesController" }
      source = <<~RUBY
        class StatusesController < ActionController::Base
          before_action :dev_banner if Rails.env.development?
        end
      RUBY
      allow(introspector).to receive(:read_source) { |k| k == ctrl ? source : nil }

      booted = introspector.send(:extract_filters, ctrl, source).find { |f| f[:name] == "dev_banner" }
      static = introspector.send(:extract_filters_from_source, source).find { |f| f[:name] == "dev_banner" }

      expect(booted[:condition]).to eq("if Rails.env.development?")
      expect(static[:condition]).to eq(booted[:condition])
    end

    # Rebuilding the list put every name the body declares behind every name
    # it only inherits, so a prepended filter was reported last, and only
    # when the body also carried a skip. The routes hint shows the first
    # three, so the prepend was the one cut.
    it "keeps the chain's order whether or not the body carries a skip" do
      ctrl = Class.new(ActionController::Base) do
        before_action :audit
        before_action :load_thing
      end
      child = Class.new(ctrl) do
        prepend_before_action :set_locale
        skip_before_action :require_login, raise: false
      end
      ctrl.define_singleton_method(:name) { "ApplicationController" }
      child.define_singleton_method(:name) { "PostsController" }
      with_skip = <<~RUBY
        class PostsController < ApplicationController
          prepend_before_action :set_locale
          skip_before_action :require_login, raise: false
        end
      RUBY
      without_skip = with_skip.lines.reject { |l| l.include?("skip_before_action") }.join
      allow(introspector).to receive(:read_source).and_return(nil)

      names = ->(source) { introspector.send(:extract_filters, child, source).map { |f| f[:name] } }

      # An app on load_defaults gives ActionController::Base its forgery protection callbacks.
      expect(child._process_action_callbacks.map(&:filter) - ActionController::Base._process_action_callbacks.map(&:filter)).to eq(%i[set_locale audit load_thing])
      expect(names.call(without_skip)).to eq(%w[set_locale audit load_thing])
      expect(names.call(with_skip)).to eq(%w[set_locale audit load_thing require_login])
    end

    # A body that skips a name and then declares it again writes the skip
    # first, and the pair has to read in that order for the skip to be
    # recognised as undone.
    it "puts a skip ahead of the re-declaration the body writes after it" do
      ctrl = Class.new(ActionController::Base) do
        before_action :authenticate!
        before_action :audit
      end
      child = Class.new(ctrl) do
        skip_before_action :authenticate!
        before_action :authenticate!, only: [ :admin ]
      end
      ctrl.define_singleton_method(:name) { "ApplicationController" }
      child.define_singleton_method(:name) { "PublicController" }
      source = <<~RUBY
        class PublicController < ApplicationController
          skip_before_action :authenticate!
          before_action :authenticate!, only: [ :admin ]
        end
      RUBY
      allow(introspector).to receive(:read_source) { |k| k == child ? source : nil }

      records = introspector.send(:extract_filters, child, source)

      expect(records.map { |f| [ f[:name], f[:skipped] ] })
        .to eq([ [ "audit", nil ], [ "authenticate!", true ], [ "authenticate!", nil ] ])
      expect(records.last[:only]).to eq(%w[admin])
    end

    it "marks only the kind the body declares, not every entry of that name" do
      ctrl = Class.new(ActionController::Base) { after_action :audit_trail }
      child = Class.new(ctrl) { before_action :audit_trail }
      ctrl.define_singleton_method(:name) { "BaseController" }
      child.define_singleton_method(:name) { "CouponsController" }
      source = <<~RUBY
        class CouponsController < BaseController
          before_action :audit_trail
        end
      RUBY

      records = introspector.send(:extract_filters, child, source)

      expect(records.map { |f| [ f[:kind], f[:name], f[:declared] ] })
        .to contain_exactly([ "after", "audit_trail", nil ], [ "before", "audit_trail", true ])
    end

    it "credits a filter a concern the body includes to that concern" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/help_tracked.rb"), <<~RUBY)
          module HelpTracked
            extend ActiveSupport::Concern
            included { before_action :track_help_visit }
          end
        RUBY
        ctrl = Class.new(ActionController::Base) { before_action :track_help_visit }
        ctrl.define_singleton_method(:name) { "HelpPagesController" }
        source = <<~RUBY
          class HelpPagesController < ApplicationController
            include HelpTracked
          end
        RUBY

        in_dir = described_class.new(double("app", root: Pathname.new(dir)))
        record = in_dir.send(:extract_filters, ctrl, source).find { |f| f[:name] == "track_help_visit" }

        expect(record).to include(declared: true, from_concern: "HelpTracked")
      end
    end

    # Ruby mixes a module the concern includes into each includer with it; one it only nests stays out.
    it "reads a concern's actions and methods through the modules it nests and includes itself" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/exportable.rb"), <<~RUBY)
          module Exportable
            extend ActiveSupport::Concern
            module Actions
              def export; end
              private def export_params = params.require(:export).permit(:kind)
            end
            module Unused
              def unused; end
              def unused_params; end
            end
            include Actions
          end
        RUBY
        introspector = described_class.new(double("app", root: Pathname.new(dir)))
        source = "class ExportsController < ApplicationController\n  include Exportable\nend\n"

        expect(introspector.send(:concern_actions, [ "Exportable" ], "ExportsController", [])).to eq([ "export" ])
        File.write(File.join(dir, "app/controllers/exports_controller.rb"), source)
        owners = introspector.send(:method_lookup, [ [ "ExportsController", nil, source ] ])
        expect(owners.flat_map { |_, facts| facts[:defined].to_a }.to_set).to eq(Set["export", "export_params"])
      end
    end

    # Ruby: ExportsController.action_methods holds download, from the top-level module Exportable includes.
    it "reads a concern's actions and methods through a top-level module it includes" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/exportable.rb"), <<~RUBY)
          module Exportable
            extend ActiveSupport::Concern
            module Actions
              def export; end
            end
            include Actions
            include Exporting
          end
        RUBY
        File.write(File.join(dir, "app/controllers/concerns/exporting.rb"), <<~RUBY)
          module Exporting
            def download; end
            private def download_params = params.require(:download).permit(:kind)
          end
        RUBY
        introspector = described_class.new(double("app", root: Pathname.new(dir)))
        source = "class ExportsController < ApplicationController\n  include Exportable\nend\n"

        expect(introspector.send(:concern_actions, [ "Exportable" ], "ExportsController", [])).to contain_exactly("export", "download")
        File.write(File.join(dir, "app/controllers/exports_controller.rb"), source)
        owners = introspector.send(:method_lookup, [ [ "ExportsController", nil, source ] ])
        expect(owners.flat_map { |_, facts| facts[:defined].to_a }.to_set).to eq(Set["export", "download", "download_params"])
      end
    end

    # Ruby looks up `include Tools` in Homonym's body as Homonym::Tools, which homonym.rb declares, before a top-level Tools.
    it "reads a concern's include as the module it nests when a top-level module shares the name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/tools.rb"), "module Tools\n  def wrong_one; end\nend\n")
        File.write(File.join(dir, "app/controllers/concerns/homonym.rb"), <<~RUBY)
          module Homonym
            extend ActiveSupport::Concern
            module Tools
              def tool_action; end
              private def tool_params = params.require(:tool).permit(:name)
            end
            include Tools
          end
        RUBY
        introspector = described_class.new(double("app", root: Pathname.new(dir)))
        source = "class HomonymsController < ApplicationController\n  include Homonym\nend\n"

        expect(introspector.send(:concern_actions, [ "Homonym" ], "HomonymsController", [])).to eq([ "tool_action" ])
        File.write(File.join(dir, "app/controllers/homonyms_controller.rb"), source)
        owners = introspector.send(:method_lookup, [ [ "HomonymsController", nil, source ] ])
        expect(owners.flat_map { |_, facts| facts[:defined].to_a }.to_set).to eq(Set["tool_action", "tool_params"])
      end
    end

    # Ruby: `include X` runs before `include A` makes A::X reachable, so the class mixes in the top-level X.
    it "reads each include of the class at its own line" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/x.rb"), "module X\n  private def top_params = params.require(:top).permit(:a)\nend\n")
        File.write(File.join(dir, "app/controllers/concerns/a.rb"), "module A\n  module X\n    private def inner_params = params.require(:inner).permit(:a)\n  end\nend\n")
        introspector = described_class.new(double("app", root: Pathname.new(dir)))
        source = "class HomonymsController < ApplicationController\n  include X\n  include A\nend\n"
        File.write(File.join(dir, "app/controllers/homonyms_controller.rb"), source)

        owners = introspector.send(:method_lookup, [ [ "HomonymsController", nil, source ] ])

        expect(owners.first(3).map(&:first)).to eq(%w[HomonymsController A X])
        expect(owners.assoc("X").last[:defined]).to eq(Set["top_params"])
      end
    end

    # `bin/rails generate authentication`: reflection takes the filter out of the chain, and the
    # body's call of the concern's class method is the only thing that says what did.
    it "shows the skip a class method the body calls makes, when nothing else is left in the chain" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/authentication.rb"), <<~RUBY)
          module Authentication
            extend ActiveSupport::Concern
            included { before_action :require_authentication }
            class_methods do
              def allow_unauthenticated_access(**options)
                skip_before_action :require_authentication, **options
              end
            end
          end
        RUBY
        File.write(File.join(dir, "app/controllers/application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  include Authentication\nend\n")
        base = Class.new(ActionController::Base) do
          before_action :require_authentication
          def self.allow_unauthenticated_access(**options) = skip_before_action(:require_authentication, **options)
        end
        child = Class.new(base) { allow_unauthenticated_access }
        base.define_singleton_method(:name) { "ApplicationController" }
        child.define_singleton_method(:name) { "PasswordsController" }
        source = "class PasswordsController < ApplicationController\n  allow_unauthenticated_access\nend\n"

        records = described_class.new(double("app", root: Pathname.new(dir))).send(:extract_filters, child, source)

        expect(child._process_action_callbacks.map(&:filter)).not_to include(:require_authentication)
        expect(records.map { |f| [ f[:name], f[:skipped] ] }).to eq([ [ "require_authentication", true ] ])
      end
    end

    describe "names a block or a callback object the way both tiers do" do
      # actionpack turns a block into a callback of its own; the static tier names it by its line.
      it "names a block filter the app wrote by its line, and leaves a framework block out" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, "app/controllers/users_controller.rb")
          FileUtils.mkdir_p(File.dirname(path))
          source = <<~RUBY
            class UsersController < ApplicationController
              prepend_around_action :par
              before_action(only: :index) { |c| c.head(:forbidden) }
            end
          RUBY
          File.write(path, source)
          ctrl = Class.new(ActionController::Base) { before_action { head :ok } }
          ctrl.define_singleton_method(:name) { "UsersController" }
          ctrl.class_eval(source.lines[1..2].join, path, 2)
          in_dir = described_class.new(double("app", root: Pathname.new(dir)))

          booted = in_dir.send(:extract_filters, ctrl, source).map { |f| [ f[:kind], f[:name], f[:only] ] }
          static = in_dir.send(:extract_filters_from_source, source).map { |f| [ f[:kind], f[:name], f[:only] ] }

          expect(booted).to eq([ [ "around", "par", nil ], [ "before", "block (line 3)", [ "index" ] ] ])
          expect(static).to eq(booted)
        end
      end

      # CacheConcern's vary_by block and the controller's second lambda both open on line 5.
      it "names a block outside the controller's file by that file, and pairs each block with its own options" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
          cache_path = File.join(dir, "app/controllers/concerns/cache_concern.rb")
          File.write(cache_path, <<~RUBY)
            module CacheConcern
              extend ActiveSupport::Concern
              class_methods do
                def vary_by(value, **kwargs)
                  before_action(**kwargs) { response.headers["Vary"] = value }
                end
              end
            end
          RUBY
          limit_path = File.join(dir, "app/controllers/concerns/rate_limited.rb")
          File.write(limit_path, <<~RUBY)
            module RateLimited
              extend ActiveSupport::Concern
              class_methods do
                def limit_rate(method_name)
                  around_action(only: method_name) { |_controller, block| block.call }
                end
              end
            end
          RUBY
          File.write(File.join(dir, "app/controllers/application_controller.rb"), <<~RUBY)
            class ApplicationController < ActionController::Base
              include CacheConcern
              vary_by "Authorization"
            end
          RUBY
          source = <<~RUBY
            class PostsController < ApplicationController
              include RateLimited

              before_action -> { head :ok }, except: :create
              before_action -> { head :ok }, only: :create
              limit_rate :create
              limit_rate :update
            end
          RUBY
          File.write(File.join(dir, "app/controllers/posts_controller.rb"), source)
          base = Class.new(ActionController::Base)
          base.singleton_class.class_eval(<<~RUBY, cache_path, 4)
            def vary_by(value, **kwargs)
              before_action(**kwargs) { response.headers["Vary"] = value }
            end
          RUBY
          base.singleton_class.class_eval(<<~RUBY, limit_path, 4)
            def limit_rate(method_name)
              around_action(only: method_name) { |_controller, block| block.call }
            end
          RUBY
          base.vary_by("Authorization")
          base.define_singleton_method(:name) { "ApplicationController" }
          ctrl = Class.new(base)
          ctrl.class_eval(source.lines[3..6].join, File.join(dir, "app/controllers/posts_controller.rb"), 4)
          ctrl.define_singleton_method(:name) { "PostsController" }
          in_dir = described_class.new(double("app", root: Pathname.new(dir)))

          booted = in_dir.send(:extract_filters, ctrl, source).map { |f| [ f[:kind], f[:name], f[:only] || f[:except] ] }

          expect(booted).to eq([
            [ "before", "block (line 5 of app/controllers/concerns/cache_concern.rb)", nil ],
            [ "before", "lambda (line 4)", [ "create" ] ],
            [ "before", "lambda (line 5)", [ "create" ] ],
            [ "around", "block (line 5 of app/controllers/concerns/rate_limited.rb)", [ "create" ] ],
            [ "around", "block (line 5 of app/controllers/concerns/rate_limited.rb)", [ "update" ] ]
          ])
        end
      end

      # A PostsController with vary_by from ApplicationController's chain, from the WebApp concern, and its own.
      it "credits each of a body's blocks that share a name to the concern or body that declared it" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
          cache_path = File.join(dir, "app/controllers/concerns/cache_concern.rb")
          File.write(cache_path, <<~RUBY)
            module CacheConcern
              extend ActiveSupport::Concern
              class_methods do
                def vary_by(value)
                  before_action { response.headers["Vary"] = value }
                end
              end
            end
          RUBY
          File.write(File.join(dir, "app/controllers/concerns/web_app.rb"),
                     "module WebApp\n  extend ActiveSupport::Concern\n  included do\n    vary_by \"Accept\"\n  end\nend\n")
          File.write(File.join(dir, "app/controllers/application_controller.rb"),
                     "class ApplicationController < ActionController::Base\n  include CacheConcern\n  vary_by \"Authorization\"\nend\n")
          source = "class PostsController < ApplicationController\n  include WebApp\n  vary_by \"Cookie\"\nend\n"
          File.write(File.join(dir, "app/controllers/posts_controller.rb"), source)
          base = Class.new(ActionController::Base)
          base.singleton_class.class_eval(<<~RUBY, cache_path, 4)
            def vary_by(value)
              before_action { response.headers["Vary"] = value }
            end
          RUBY
          base.vary_by("Authorization")
          base.define_singleton_method(:name) { "ApplicationController" }
          ctrl = Class.new(base)
          ctrl.vary_by("Accept")
          ctrl.vary_by("Cookie")
          ctrl.define_singleton_method(:name) { "PostsController" }
          in_dir = described_class.new(double("app", root: Pathname.new(dir)))

          booted = in_dir.send(:extract_filters, ctrl, source).map { |f| f.slice(:declared, :from_concern) }

          expect(booted).to eq([ {}, { declared: true, from_concern: "WebApp" }, { declared: true } ])
        end
      end

      it "lists a call's lambdas and names in argument order, in both tiers" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, "app/controllers/users_controller.rb")
          source = "class UsersController < ApplicationController\n  before_action -> { head :ok }, :a, proc { head :ok } do\n  end\nend\n"
          ctrl = Class.new(ActionController::Base)
          ctrl.define_singleton_method(:name) { "UsersController" }
          ctrl.class_eval(source.lines[1, 2].join, path, 2)
          in_dir = described_class.new(double("app", root: Pathname.new(dir)))

          booted = in_dir.send(:extract_filters, ctrl, source).map { |f| f[:name] }

          expect(booted).to eq([ "lambda (line 2)", "a", "block (line 2)", "block (line 2)" ])
          expect(in_dir.send(:extract_filters_from_source, source).map { |f| f[:name] }).to eq(booted)
        end
      end

      it "leaves out a gem's block when the bundle is installed under the app root" do
        Dir.mktmpdir do |dir|
          gem_dir = File.join(dir, ".bundle/ruby/3.4.0/gems/actionpack-8.1.0")
          gem_block = eval("proc { }", binding, File.join(gem_dir, "lib/action_controller/metal/allow_browser.rb"), 58)
          app_block = eval("proc { }", binding, File.join(dir, "app/controllers/users_controller.rb"), 3)
          allow(Gem).to receive(:loaded_specs)
            .and_return("actionpack" => double(full_gem_path: gem_dir, source: Bundler::Source::Rubygems.allocate))
          in_dir = described_class.new(double("app", root: Pathname.new(dir)))

          expect(in_dir.send(:callback_name, gem_block)).to be_nil
          expect(in_dir.send(:callback_name, app_block)).to eq("block (line 3)")
        end
      end

      it "names cancancan's block callbacks for the macro that added them, as the static tier does" do
        gem_dir = "/gems/cancancan-3.6.1/lib/cancan"
        resource = eval("method = :load_and_authorize_resource; proc { |c| method }", binding, "#{gem_dir}/controller_resource.rb", 15)
        check = eval("options = {}; proc { |c| options }", binding, "#{gem_dir}/controller_additions.rb", 266)
        skip = eval("args = []; proc { |c| args }", binding, "#{gem_dir}/controller_additions.rb", 287)
        in_dir = described_class.new(double("app", root: Pathname.new(Dir.pwd)))

        expect(in_dir.send(:callback_name, resource)).to eq("load_and_authorize_resource")
        expect(in_dir.send(:callback_name, check)).to eq("check_authorization")
        expect(in_dir.send(:callback_name, skip)).to eq("skip_authorization_check")
      end

      it "names an object filter by its class, in both tiers, the same on every run" do
        stub_const("TimingFilter", Class.new { def around(_controller) = yield })
        stub_const("ClassFilter", Class.new { def self.before(_controller); end })
        source = <<~RUBY
          class WidgetsController < ApplicationController
            around_action TimingFilter.new, only: :index
            before_action ClassFilter, :plain_filter
          end
        RUBY
        ctrl = Class.new(ActionController::Base) do
          around_action TimingFilter.new, only: :index
          before_action ClassFilter, :plain_filter
        end
        ctrl.define_singleton_method(:name) { "WidgetsController" }

        booted = introspector.send(:extract_filters, ctrl, source).map { |f| [ f[:kind], f[:name], f[:only] ] }
        static = introspector.send(:extract_filters_from_source, source).map { |f| [ f[:kind], f[:name], f[:only] ] }

        expect(booted).to eq([ [ "around", "TimingFilter (object)", [ "index" ] ], [ "before", "ClassFilter", nil ],
                               [ "before", "plain_filter", nil ] ])
        expect(static).to eq(booted)
      end

      it "names an anonymous class filter and an anonymous struct's instance the way the static tier does" do
        source = <<~RUBY
          class WidgetsController < ApplicationController
            after_action Class.new { def self.after(c); end }
            before_action Struct.new(:x) { def before(c); end }.new(1)
            before_action Class.new { def before(c); end }.new
            before_action Class.new(Struct.new(:y)) { def before(c); end }.new(1)
          end
        RUBY
        ctrl = Class.new(ActionController::Base) do
          after_action Class.new { def self.after(c); end }
          before_action Struct.new(:x) { def before(c); end }.new(1)
          before_action Class.new { def before(c); end }.new
          before_action Class.new(Struct.new(:y)) { def before(c); end }.new(1)
        end
        ctrl.define_singleton_method(:name) { "WidgetsController" }

        booted = introspector.send(:extract_filters, ctrl, source).map { |f| [ f[:kind], f[:name], f[:declared] ] }
        static = introspector.send(:extract_filters_from_source, source).map { |f| [ f[:kind], f[:name], f[:declared] ] }

        expect(static).to eq([ [ "after", "Class (object)", true ], [ "before", "Struct (object)", true ],
                               [ "before", "Object (object)", true ], [ "before", "Struct (object)", true ] ])
        expect(booted.sort).to eq(static.sort)
      end

      it "lists a filter argument it cannot name statically, marked as not read" do
        source = <<~RUBY
          class GadgetsController < ApplicationController
            before_action :authenticate, AuditFilter.build(:x), only: :show
          end
        RUBY

        static = introspector.send(:extract_filters_from_source, source).map { |f| [ f[:kind], f[:name], f[:only] ] }

        expect(static).to eq([ [ "before", "authenticate", [ "show" ] ], [ "before", "AuditFilter.build(:x) (not read)", [ "show" ] ] ])
      end

      # http_authentication.rb: `before_action(options) { http_basic_authenticate_or_request_with ... }`.
      it "names the filter http_basic_authenticate_with adds, in both tiers, password left out" do
        source = <<~RUBY
          class ReportsController < ApplicationController
            http_basic_authenticate_with name: "admin", password: "secret", except: :index
          end
        RUBY
        ctrl = Class.new(ActionController::Base) { http_basic_authenticate_with name: "admin", password: "secret", except: :index }
        ctrl.define_singleton_method(:name) { "ReportsController" }

        booted = introspector.send(:extract_filters, ctrl, source)
        static = introspector.send(:extract_filters_from_source, source)

        expect(booted.map { |f| f.slice(:kind, :name, :except) })
          .to eq([ { kind: "before", name: "http_basic_authenticate_with", except: [ "index" ] } ])
        expect(static.map { |f| f.slice(:kind, :name, :except) }).to eq(booted.map { |f| f.slice(:kind, :name, :except) })
        expect((booted + static).inspect).not_to include("secret")
      end
    end

    def with_concern(body)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/auth.rb"), <<~RUBY)
          module Auth
            extend ActiveSupport::Concern
            included { #{body} }
          end
        RUBY
        yield described_class.new(double("app", root: Pathname.new(dir)))
      end
    end

    it "credits a filter the body re-declares after a concern's to the body" do
      with_concern("before_action :authenticate") do |in_dir|
        ctrl = Class.new(ActionController::Base) { before_action :authenticate, only: :show }
        ctrl.define_singleton_method(:name) { "PostsController" }
        source = <<~RUBY
          class PostsController < ApplicationController
            include Auth
            before_action :authenticate, only: :show
          end
        RUBY

        record = in_dir.send(:extract_filters, ctrl, source).find { |f| f[:name] == "authenticate" }

        expect(record).to include(declared: true, only: [ "show" ])
        expect(record).not_to have_key(:from_concern)
      end
    end

    it "carries a concern's only: onto the booted record" do
      with_concern("before_action :authenticate, only: :index") do |in_dir|
        ctrl = Class.new(ActionController::Base) { before_action :authenticate, only: :index }
        ctrl.define_singleton_method(:name) { "PostsController" }
        source = <<~RUBY
          class PostsController < ApplicationController
            include Auth
          end
        RUBY

        record = in_dir.send(:extract_filters, ctrl, source).find { |f| f[:name] == "authenticate" }

        expect(record).to include(only: [ "index" ], from_concern: "Auth")
      end
    end

    it "does not credit a concern the parent already includes to the child" do
      with_concern("before_action :authenticate") do |in_dir|
        stub_const("Auth", Module.new do
          extend ActiveSupport::Concern
          included { before_action :authenticate }
        end)
        parent = Class.new(ActionController::Base) { include Auth }
        ctrl = Class.new(parent) { include Auth }
        ctrl.define_singleton_method(:name) { "PostsController" }
        source = <<~RUBY
          class PostsController < ApplicationController
            include Auth
          end
        RUBY

        record = in_dir.send(:extract_filters, ctrl, source).find { |f| f[:name] == "authenticate" }

        expect(record).not_to have_key(:declared)
        expect(record).not_to have_key(:from_concern)
      end
    end

    it "credits a re-included plain module's filter to the child, whose include runs its hook again" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/auth.rb"),
                   "module Auth\n  def self.included(base)\n    base.class_eval do\n      before_action :authenticate\n    end\n  end\nend\n")
        stub_const("Auth", Module.new do
          def self.included(base) = base.before_action(:authenticate)
        end)
        parent = Class.new(ActionController::Base) { include Auth }
        ctrl = Class.new(parent) { include Auth }
        ctrl.define_singleton_method(:name) { "PostsController" }
        source = "class PostsController < ApplicationController\n  include Auth\nend\n"

        record = described_class.new(double("app", root: Pathname.new(dir))).send(:extract_filters, ctrl, source)
                                .find { |f| f[:name] == "authenticate" }

        expect(record).to include(declared: true, from_concern: "Auth")
      end
    end
  end

  # Devise includes Devise::Controllers::Helpers into every ActionController::Base,
  # and its devise_controller? is is_a?(DeviseController), so only DeviseController's
  # children skip `unless: :devise_controller?` filters.
  describe "a filter conditioned on devise_controller? in an app that loads Devise" do
    let(:devise_helpers) { Module.new { def self.name = "Devise::Controllers::Helpers" } }
    let(:base_source) do
      <<~RUBY
        class ApplicationController < ActionController::Base
          before_action :authenticate_user!, unless: :devise_controller?
          before_action :configure_permitted_parameters, if: :devise_controller?
        end
      RUBY
    end

    def build(base, name)
      Class.new(base) { def index; end }.tap { |k| k.define_singleton_method(:name) { name } }
    end

    let(:app_base) do
      helpers = devise_helpers
      Class.new(ActionController::Base) do
        include helpers
        before_action :authenticate_user!, unless: :devise_controller?
        before_action :configure_permitted_parameters, if: :devise_controller?
      end.tap { |k| k.define_singleton_method(:name) { "ApplicationController" } }
    end

    before do
      stub_const("DeviseController", build(app_base, "DeviseController"))
      sources = { "ApplicationController" => base_source }
      allow(introspector).to receive(:read_source) { |k| sources[k.name] }
    end

    it "keeps the unless filter on an app controller that only has Devise's helpers mixed in" do
      ctrl = build(app_base, "WidgetsController")
      source = "class WidgetsController < ApplicationController\n  def index; end\nend\n"

      names = introspector.send(:extract_filters, ctrl, source).map { |f| f[:name] }

      expect(names).to include("authenticate_user!")
      expect(names).not_to include("configure_permitted_parameters")
    end

    it "drops the unless filter on a DeviseController child" do
      ctrl = build(DeviseController, "Users::SessionsController")
      source = "class Users::SessionsController < DeviseController\nend\n"

      names = introspector.send(:extract_filters, ctrl, source).map { |f| f[:name] }

      expect(names).to include("configure_permitted_parameters")
      expect(names).not_to include("authenticate_user!")
    end
  end

  describe "booted parent nesting" do
    it "marks a namespaced controller's top-level parent so its namesake in the namespace is not read" do
      stub_const("NestBase", Class.new)
      stub_const("NestApi", Module.new)
      stub_const("NestApi::NestBase", Class.new)
      compact = stub_const("NestApi::CompactController", Class.new(NestBase))
      nested = stub_const("NestApi::NestedController", Class.new(NestApi::NestBase))

      expect(introspector.send(:booted_parent_nesting, compact)).to eq([])
      expect(introspector.send(:booted_parent_nesting, nested)).to be_nil
    end
  end

  describe "#static_call" do
    # Unbooted, the engine a test/dummy runs in is not walked, so the listing says so.
    it "says the engine above a test/dummy is not read" do
      Dir.mktmpdir do |dir|
        dummy = File.join(dir, "test", "dummy")
        FileUtils.mkdir_p([ File.join(dummy, "config"), File.join(dummy, "app", "controllers"), File.join(dir, ".git"),
                            File.join(dir, "app", "controllers", "shop") ])
        File.write(File.join(dummy, "config", "boot.rb"), %(ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../../../Gemfile", __dir__)\n))
        File.write(File.join(dir, "Gemfile"), "gemspec\n")
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  specs:\n")
        File.write(File.join(dir, "shop.gemspec"), "")
        File.write(File.join(dir, "app", "controllers", "shop", "widgets_controller.rb"), "module Shop\n  class WidgetsController < ActionController::Base\n  end\nend\n")

        result = RailsAiContext::RunCache.around { described_class.new(RailsAiContext::StaticApp.new(dummy)).static_call }

        expect(result[:controllers]).to eq({})
        expect(result[:unread_engine]).to eq("../..")
        expect(result[:note]).to include("the engine at ../.. is not read unbooted")
      end
    end

    # responders' respond_to copies the class attribute the parent set before adding to it, and
    # a rate_limit is a before_action every subclass runs.
    it "hands an ancestor's class-level respond_to and rate_limit down to its subclasses" do
      Dir.mktmpdir do |dir|
        controllers_dir = File.join(dir, "app", "controllers")
        FileUtils.mkdir_p(File.join(controllers_dir, "admin"))
        File.write(File.join(controllers_dir, "application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  respond_to :html\n  rate_limit to: 50, within: 1.hour\nend\n")
        File.write(File.join(controllers_dir, "posts_controller.rb"), "class PostsController < ApplicationController\n  def index; end\nend\n")
        File.write(File.join(controllers_dir, "gadgets_controller.rb"),
                   "class GadgetsController < ApplicationController\n  respond_to :json\n  def index; end\nend\n")
        File.write(File.join(controllers_dir, "child_gadgets_controller.rb"),
                   "class ChildGadgetsController < GadgetsController\n  def show; end\nend\n")
        File.write(File.join(controllers_dir, "feeds_controller.rb"),
                   "class FeedsController < GadgetsController\n  clear_respond_to\n  respond_to :xml\nend\n")
        File.write(File.join(controllers_dir, "admin", "base_controller.rb"),
                   "class Admin::BaseController < ApplicationController\n  rate_limit to: 5, within: 1.minute\nend\n")
        File.write(File.join(controllers_dir, "admin", "reports_controller.rb"),
                   "class Admin::ReportsController < Admin::BaseController\n  def index; end\nend\n")

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]
        formats = controllers.slice("PostsController", "GadgetsController", "ChildGadgetsController", "FeedsController")
                             .transform_values { |info| info[:respond_to_formats] }

        expect(formats).to eq("PostsController" => %w[html], "GadgetsController" => %w[html json],
                              "ChildGadgetsController" => %w[html json], "FeedsController" => %w[xml])
        expect(controllers["Admin::ReportsController"][:rate_limits]).to eq([
          { text: "to: 50, within: 1.hour", to: 50, within: "1.hour", from: "ApplicationController" },
          { text: "to: 5, within: 1.minute", to: 5, within: "1.minute", from: "Admin::BaseController" }
        ])
        expect(controllers["Admin::BaseController"][:rate_limits].map { |limit| limit[:from] }).to eq([ "ApplicationController", nil ])
        expect(controllers.values.flat_map(&:keys) & %i[formats block_formats]).to be_empty
      end
    end

    # With acronym "JsonLd", "JsonLdHelper".underscore is "jsonld_helper", but Zeitwerk camelizes
    # json_ld_helper.rb to JsonLdHelper, so that is the file the include loads.
    it "reads a module whose file splits an acronym the app registers" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(%w[config/initializers app/controllers app/helpers].map { |sub| File.join(dir, sub) })
        File.write(File.join(dir, "config", "initializers", "inflections.rb"),
                   "ActiveSupport::Inflector.inflections(:en) do |inflect|\n  inflect.acronym 'JsonLd'\nend\n")
        File.write(File.join(dir, "app", "helpers", "json_ld_helper.rb"),
                   "module JsonLdHelper\n  extend ActiveSupport::Concern\n\n  included do\n    before_action :set_context\n  end\nend\n")
        File.write(File.join(dir, "app", "controllers", "application_controller.rb"), "class ApplicationController < ActionController::Base\nend\n")
        File.write(File.join(dir, "app", "controllers", "feeds_controller.rb"),
                   "class FeedsController < ApplicationController\n  include JsonLdHelper\n\n  def show; end\nend\n")

        app = RailsAiContext::StaticApp.new(dir)
        feeds = RailsAiContext::RunCache.around_app(app) { described_class.new(app).static_call }[:controllers]["FeedsController"]

        expect(feeds[:concerns_unread]).to be_nil
        expect(feeds[:filters].map { |filter| filter[:name] }).to eq([ "set_context" ])
      end
    end

    it "reads a compact controller's bare superclass from the top level" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api"))
        File.write(File.join(dir, "app", "controllers", "base_controller.rb"),
                   "class BaseController < ApplicationController\n  before_action :authenticate_web\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "base_controller.rb"),
                   "module Api\n  class BaseController < ApplicationController\n    before_action :authenticate_token\n  end\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "users_controller.rb"),
                   "class Api::UsersController < BaseController\n  def index; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "orders_controller.rb"),
                   "module Api\n  class OrdersController < BaseController\n  end\nend\n")

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]
        resolve = ->(name) { RailsAiContext::Introspectors::ActionResolver.resolve_entry_name(controllers, controllers[name][:parent_class], name) }

        expect(resolve.call("Api::UsersController")).to eq("BaseController")
        expect(resolve.call("Api::OrdersController")).to eq("Api::BaseController")
      end
    end

    it "names a controller that failed to load by its app-relative path" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "widgets_controller.rb"), "class WidgetsController; end\n")
        introspector = described_class.new(RailsAiContext::StaticApp.new(dir))
        allow(introspector).to receive(:extract_details_from_source)
          .and_raise(RuntimeError, "#{dir}/app/controllers/widgets_controller.rb:1: boom")

        error = introspector.static_call[:controllers]["WidgetsController"][:error]

        expect(error).to eq("app/controllers/widgets_controller.rb:1: boom")
      end
    end

    it "extracts controllers purely from source files" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api"))
        File.write(File.join(dir, "app", "controllers", "widgets_controller.rb"), <<~RUBY)
          class WidgetsController < ApplicationController
            before_action :set_widget, only: [:show]

            def index; end

            def show; end

            private

            def set_widget; end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "api", "pings_controller.rb"), <<~RUBY)
          class Api::PingsController < ActionController::API
            def show; end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        widgets = result[:controllers]["WidgetsController"]
        expect(widgets[:actions]).to eq(%w[index show])
        expect(widgets[:parent_class]).to eq("ApplicationController")
        expect(widgets[:confidence]).to eq("[STATIC]")
        expect(result[:controllers]["Api::PingsController"][:api_controller]).to be(true)
      end
    end

    # The blog's Api::V1::PostsController inherits ActionController::API
    # through Api::V1::BaseController, and read as no API controller unbooted.
    it "marks a controller an API controller when a base it inherits is one" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api", "v1"))
        File.write(File.join(dir, "app", "controllers", "api", "v1", "base_controller.rb"),
                   "module Api\n  module V1\n    class BaseController < ActionController::API\n    end\n  end\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "v1", "posts_controller.rb"),
                   "module Api\n  module V1\n    class PostsController < BaseController\n      def index; end\n    end\n  end\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "v1", "drafts_controller.rb"),
                   "class Api::V1::DraftsController < Api::V1::PostsController\n  def index; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "pages_controller.rb"),
                   "class PagesController < ApplicationController\n  def show; end\nend\n")

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]

        expect(controllers.transform_values { |info| info[:api_controller] }).to eq(
          "Api::V1::BaseController" => true, "Api::V1::PostsController" => true,
          "Api::V1::DraftsController" => true, "PagesController" => false
        )
      end
    end

    it "lists a second controller a file declares, each with its own actions and filters" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "admin"))
        File.write(File.join(dir, "app", "controllers", "admin", "base_controller.rb"), <<~RUBY)
          module Admin
            class BaseController < ApplicationController
              before_action :require_admin

              private

              def require_admin; end
            end

            class AuditsController < BaseController
              before_action :load_audit

              def index; end

              private

              def load_audit; end
            end

            class Forbidden < StandardError; end
          end
        RUBY

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]

        expect(controllers.keys).to contain_exactly("Admin::BaseController", "Admin::AuditsController")
        expect(controllers["Admin::AuditsController"]).to include(actions: [ "index" ], parent_class: "BaseController")
        expect(controllers["Admin::BaseController"][:actions]).to eq([])
        expect(controllers["Admin::BaseController"][:filters].map { |f| f[:name] }).to eq([ "require_admin" ])
      end
    end

    it "gives a controller beside another in its file only its own strong params" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "pair_alpha_controller.rb"), <<~RUBY)
          class PairAlphaController < ApplicationController
            def create; end
            private
            def alpha_params = params.require(:alpha).permit(:name)
          end

          class PairBetaController < ApplicationController
            def create; end
          end
        RUBY

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]

        expect(controllers["PairAlphaController"][:strong_params].map { |p| p[:name] }).to eq(%w[alpha_params])
        expect(controllers["PairBetaController"][:strong_params]).to eq([])
      end
    end

    it "does not take a parent whose name holds API for an API controller" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api"))
        File.write(File.join(dir, "app", "controllers", "application_controller.rb"),
                   "class ApplicationController < ActionController::Base\nend\n")
        File.write(File.join(dir, "app", "controllers", "api_controller.rb"),
                   "class APIController < ApplicationController\n  layout \"docs\"\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "widgets_controller.rb"),
                   "class API::WidgetsController < ::APIController\n  def index\n  end\nend\n")

        app = RailsAiContext::StaticApp.new(dir)
        listing = described_class.new(app).static_call
        controllers = listing[:controllers]

        expect(controllers.transform_values { |info| info[:api_controller] }).to eq(
          "APIController" => false, "API::WidgetsController" => false
        )

        context = { controllers: listing, tests: { framework: "minitest" }, routes: { by_controller: { "api/widgets" => [
          { verb: "GET", path: "/api/widgets", action: "index", name: "api_widgets" }
        ] } } }
        [ RailsAiContext::Tools::GetControllers, RailsAiContext::Tools::GenerateTest ].each do |tool|
          allow(tool).to receive(:cached_context).and_return(context)
          allow(tool).to receive(:rails_app).and_return(app)
        end
        allow(RailsAiContext).to receive(:default_app).and_return(app)

        expect(RailsAiContext::Tools::GetControllers.call(controller: "API::WidgetsController").content.first[:text])
          .to include("**Layout:** `docs` (declared in APIController)")
        expect(RailsAiContext::Tools::GenerateTest.call(controller: "API::WidgetsController").content.first[:text])
          .to include("get api_widgets_url\n")
      end
    end

    it "marks a controller an API controller when ApplicationController inherits ActionController::API" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "application_controller.rb"),
                   "class ApplicationController < ActionController::API\nend\n")
        File.write(File.join(dir, "app", "controllers", "posts_controller.rb"),
                   "class PostsController < ApplicationController\n  def index; end\nend\n")

        controllers = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]

        expect(controllers["PostsController"][:api_controller]).to be(true)
      end
    end

    # A file that was there and could not be read is not a controller the
    # app does not have; listing it is what tells the reader the difference.
    it "lists a controller file it could not read under its path name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "huge_controller.rb"), "x" * 2_000)
        allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(100)

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["HugeController"]).to eq({ error: "unreadable" })
      end
    end

    it "returns an empty controllers hash when the directory is missing" do
      Dir.mktmpdir do |dir|
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        expect(result[:controllers]).to eq({})
      end
    end

    # Reading the name from the source means the name no longer round-trips
    # back to the path: `ActivityPub::CollectionsController`.underscore is
    # `activity_pub/collections_controller`, and the file is under
    # `activitypub/`. Every consumer that wants the file must be handed it:
    # every tool that needs a path for a controller reads `:file` through
    # Payload.
    it "carries the file each controller was read from" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "activitypub"))
        File.write(File.join(dir, "app", "controllers", "activitypub", "collections_controller.rb"), <<~RUBY)
          class ActivityPub::CollectionsController < ApplicationController
            def show; end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["ActivityPub::CollectionsController"][:file])
          .to eq("app/controllers/activitypub/collections_controller.rb")
      end
    end

    # Zeitwerk resolves a path through the app's own inflections, so a
    # directory named `activitypub` is `ActivityPub` in an app that registers
    # that acronym - and camelizing the path alone invents `Activitypub`, a
    # constant the app does not define anywhere.
    it "names a controller from the constant its source declares" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "activitypub"))
        File.write(File.join(dir, "app", "controllers", "activitypub", "collections_controller.rb"), <<~RUBY)
          class ActivityPub::CollectionsController < ApplicationController
            def show; end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers].keys).to contain_exactly("ActivityPub::CollectionsController")
      end
    end

    it "names a controller declared inside a module block" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "oauth"))
        File.write(File.join(dir, "app", "controllers", "oauth", "tokens_controller.rb"), <<~RUBY)
          module OAuth
            class TokensController < ApplicationController
              def create; end
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers].keys).to contain_exactly("OAuth::TokensController")
      end
    end

    it "leaves out the formats, strong params and rescue_from of a class nested in the body" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "admin"))
        File.write(File.join(dir, "app", "controllers", "admin", "reports_controller.rb"), <<~RUBY)
          module Admin
            class ReportsController < ApplicationController
              class Exporter < ActionController::Base
                rescue_from ArgumentError, with: :oops
                def index
                  respond_to { |format| format.csv { head :ok } }
                end

                private

                def export_params = params.permit(:a)
              end

              rescue_from KeyError, with: :missing

              def index
                respond_to { |format| format.html }
              end

              private

              def report_params = params.permit(:b)
            end
          end
        RUBY

        entry = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]["Admin::ReportsController"]

        expect(entry[:respond_to_formats]).to eq([ "html" ])
        expect(entry[:strong_params].map { |sp| sp[:name] }).to eq([ "report_params" ])
        expect(entry[:rescue_from]).to eq([ { exception: "KeyError", handler: "missing" } ])
      end
    end

    # The path is the only thing carrying the namespace when the source does
    # not, so it stays the answer there.
    it "falls back to the path when the source declares a bare name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "admin"))
        File.write(File.join(dir, "app", "controllers", "admin", "widgets_controller.rb"), <<~RUBY)
          class WidgetsController < ApplicationController
            def index; end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers].keys).to contain_exactly("Admin::WidgetsController")
      end
    end

    it "discovers controllers in packs and engines directories" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "users_controller.rb"),
                   "class UsersController < ApplicationController\n  def index; end\nend\n")
        File.write(File.join(dir, "packs", "billing", "app", "controllers", "invoices_controller.rb"),
                   "class InvoicesController < ApplicationController\n  def show; end\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        expect(result[:controllers].keys).to contain_exactly("UsersController", "InvoicesController")
        expect(result[:controllers]["InvoicesController"][:actions]).to eq([ "show" ])
      end
    end

    it "lists a parent's actions on a subclass that defines none of its own" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "admin", "disputes"))
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "disputes"))
        File.write(File.join(dir, "app", "controllers", "disputes", "strikes_controller.rb"), <<~RUBY)
          class Disputes::StrikesController < ApplicationController
            def index; end

            def show; end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "admin", "disputes", "strikes_controller.rb"),
                   "class Admin::Disputes::StrikesController < Disputes::StrikesController\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["Admin::Disputes::StrikesController"][:actions]).to eq(%w[index show])
      end
    end

    it "walks past an empty middle class to the grandparent that defines the actions" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api", "v1"))
        File.write(File.join(dir, "app", "controllers", "api", "accounts_controller.rb"), <<~RUBY)
          class Api::AccountsController < ApplicationController
            def index; end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "api", "v1", "accounts_controller.rb"),
                   "class Api::V1::AccountsController < Api::AccountsController\nend\n")
        File.write(File.join(dir, "app", "controllers", "api", "v1", "public_accounts_controller.rb"),
                   "class Api::V1::PublicAccountsController < Api::V1::AccountsController\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["Api::V1::PublicAccountsController"][:actions]).to eq([ "index" ])
      end
    end

    it "does not carry a namespaced app base class's helpers in as actions" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "api", "v1"))
        File.write(File.join(dir, "app", "controllers", "api", "application_controller.rb"), <<~RUBY)
          class Api::ApplicationController < ActionController::API
            def doorkeeper_helper; end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "api", "v1", "posts_controller.rb"),
                   "class Api::V1::PostsController < Api::ApplicationController\nend\n")

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["Api::V1::PostsController"][:actions]).to eq([])
      end
    end

    describe "excluded_filters" do
      before { allow(RailsAiContext.configuration).to receive(:excluded_filters).and_return(%w[set_post]) }

      def static_filters(dir)
        File.write(File.join(dir, "app", "controllers", "posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            before_action :set_post, only: %i[show]
            before_action :authenticate_user!

            def show; end
          end
        RUBY

        described_class.new(RailsAiContext::StaticApp.new(dir))
          .static_call[:controllers]["PostsController"][:filters].map { |f| f[:name] }
      end

      it "drops an excluded filter and keeps the rest" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "controllers"))

          expect(static_filters(dir)).to eq(%w[authenticate_user!])
        end
      end
    end

    # An excluded name is framework noise while it runs; a skip of it is the
    # app's own decision, and the per-action answer states it either way.
    describe "a skip of an excluded filter, under the default config" do
      it "keeps the skip in the listing and still drops the plain filter" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
          File.write(File.join(dir, "app", "controllers", "webhooks_controller.rb"), <<~RUBY)
            class WebhooksController < ApplicationController
              skip_before_action :verify_authenticity_token
              before_action :verify_same_origin_request
              before_action :require_sig

              def create; end
            end
          RUBY

          ctx = { controllers: described_class.new(RailsAiContext::StaticApp.new(dir)).static_call }

          expect(RailsAiContext::Serializers::SectionFacts.filters_line(ctx, "WebhooksController", root: dir))
            .to eq("- Filters: before require_sig, ~~verify_authenticity_token~~ _(skipped)_")
        end
      end
    end

    # Ruby resolves a bare superclass from the enclosing namespace outward,
    # so the listing key is the qualified name, not the spelling in the file.
    it "resolves a relatively spelled superclass against the enclosing namespace" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "settings"))
        File.write(File.join(dir, "app", "controllers", "settings", "base_controller.rb"), <<~RUBY)
          module Settings
            class BaseController < ApplicationController
              def show; end
            end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "settings", "profile_controller.rb"), <<~RUBY)
          module Settings
            class ProfileController < BaseController
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call

        expect(result[:controllers]["Settings::ProfileController"][:actions]).to eq(%w[show])
      end
    end
  end

  describe "actions for a controller that defines none of its own" do
    let(:tmpdir) { Dir.mktmpdir }
    let(:controllers_dir) { File.join(tmpdir, "app", "controllers") }
    let(:introspector) { described_class.new(double("app", root: Pathname.new(tmpdir))) }

    def source_for(ctrl)
      File.read(File.join(controllers_dir, "#{ctrl.name.underscore}.rb"))
    end

    def actions_for(ctrl)
      introspector.send(:extract_actions, ctrl, source_for(ctrl))
    end

    before do
      FileUtils.mkdir_p(File.join(controllers_dir, "admin"))

      File.write(File.join(controllers_dir, "application_controller.rb"), <<~RUBY)
        class ApplicationController < ActionController::Base
          def set_locale
          end

          def with_read_replica
          end
        end
      RUBY

      File.write(File.join(controllers_dir, "admin", "settings_controller.rb"), <<~RUBY)
        class Admin::SettingsController < ApplicationController
          def show
          end

          def update
          end
        end
      RUBY

      File.write(File.join(controllers_dir, "admin", "thin_controller.rb"), <<~RUBY)
        class Admin::ThinController < Admin::SettingsController
          private

          def after_update_redirect_path
            admin_root_path
          end
        end
      RUBY

      File.write(File.join(controllers_dir, "admin", "bare_controller.rb"), <<~RUBY)
        class Admin::BareController < ApplicationController
        end
      RUBY

      app_ctrl = Class.new(ActionController::Base) do
        def set_locale; end
        def with_read_replica; end
      end
      settings = Class.new(app_ctrl) do
        def show; end
        def update; end
      end
      thin = Class.new(settings) do
        private

        def after_update_redirect_path; end
      end

      stub_const("ApplicationController", app_ctrl)
      stub_const("Admin::SettingsController", settings)
      stub_const("Admin::ThinController", thin)
      stub_const("Admin::BareController", Class.new(app_ctrl))
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "does not report inherited framework helpers as actions" do
      expect(actions_for(Admin::ThinController)).not_to include("set_locale", "with_read_replica")
    end

    it "takes the actions its parent controller defines" do
      expect(actions_for(Admin::ThinController)).to eq(%w[show update])
    end

    it "reports nothing for a controller whose only ancestor is ApplicationController" do
      expect(actions_for(Admin::BareController)).to eq([])
    end

    it "still reports a controller's own actions without consulting the chain" do
      expect(actions_for(Admin::SettingsController)).to eq(%w[show update])
    end

    context "when the controller has no source file at all" do
      before do
        gem_base = Class.new(ActionController::Base) do
          def engine_index; end
          def engine_show; end
        end
        stub_const("SomeEngine::WidgetsController", gem_base)
      end

      it "falls back to reflection rather than reporting nothing" do
        expect(introspector.send(:extract_actions, SomeEngine::WidgetsController, nil))
          .to include("engine_index", "engine_show")
      end

      # A public method reflection would report and the file that was read
      # does not define, so a fallback here shows up as `leftover`.
      it "does not fall back when the file was read and simply defines no action" do
        stub_const("Admin::BareController", Class.new(ApplicationController) { def leftover; end })

        expect(actions_for(Admin::BareController)).to eq([])
      end
    end

    # What `rails g devise:controllers` writes: the app owns the file, every
    # action in it is commented out, and the actions it serves are defined by a
    # gem class whose source is not under app/controllers.
    context "when a readable file inherits from a gem controller" do
      before do
        FileUtils.mkdir_p(File.join(controllers_dir, "users"))
        File.write(File.join(controllers_dir, "users", "sessions_controller.rb"), <<~RUBY)
          class Users::SessionsController < Devise::SessionsController
            # def new
            #   super
            # end
          end
        RUBY

        gem_ctrl = Class.new(ActionController::Base) do
          def new; end
          def create; end
          def destroy; end
        end
        stub_const("Devise::SessionsController", gem_ctrl)
        stub_const("Users::SessionsController", Class.new(gem_ctrl))
      end

      it "reports the actions the gem class defines" do
        expect(actions_for(Users::SessionsController)).to include("new", "create", "destroy")
      end
    end

    # Doorkeeper mounted on the app's own base controller. Reflection is the
    # only way to see the gem's actions, and it carries every public method the
    # app's base controller and its concerns define along with them.
    context "when the gem controller itself inherits the app's base controller" do
      before do
        FileUtils.mkdir_p(File.join(controllers_dir, "oauth"))
        File.write(File.join(controllers_dir, "oauth", "authorizations_controller.rb"), <<~RUBY)
          class Oauth::AuthorizationsController < Doorkeeper::AuthorizationsController
            private

            def store_current_location; end
            def can_authorize_response?; end
          end
        RUBY

        doorkeeper = Class.new(ApplicationController) do
          def new; end
          def create; end
          def destroy; end
          def show; end
        end
        stub_const("Doorkeeper::AuthorizationsController", doorkeeper)
        stub_const("Oauth::AuthorizationsController", Class.new(doorkeeper))
      end

      it "reports the actions the gem defines" do
        expect(actions_for(Oauth::AuthorizationsController)).to eq(%w[create destroy new show])
      end

      it "does not carry the base controller's public helpers in with them" do
        expect(actions_for(Oauth::AuthorizationsController))
          .not_to include("set_locale", "with_read_replica")
      end
    end
  end

  describe "the carried file" do
    let(:source) { "class BillingInvoicesController < ApplicationController\n  def show; end\nend\n" }

    it "is the pack path for a pack controller in the static tier" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "controllers"))
        File.write(File.join(dir, "packs", "billing", "app", "controllers", "billing_invoices_controller.rb"), source)

        static = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        expect(static[:controllers]["BillingInvoicesController"][:file])
          .to eq("packs/billing/app/controllers/billing_invoices_controller.rb")
      end
    end

    it "is the pack path for a pack controller the booted tier reads from source" do
      path = File.join(Rails.root, "packs", "billing", "app", "controllers", "billing_invoices_controller.rb")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, source)

      booted = described_class.new(Rails.application).call
      expect(booted[:controllers]["BillingInvoicesController"][:file])
        .to eq("packs/billing/app/controllers/billing_invoices_controller.rb")
    ensure
      FileUtils.rm_rf(File.join(Rails.root, "packs"))
    end

    # Rails gives each class only its own callbacks: AlphaController skips nothing.
    it "reads a controller declared beside another in its file from its own class body" do
      path = File.join(Rails.root, "app", "controllers", "pair_alpha_controller.rb")
      File.write(path, <<~RUBY)
        class PairAlphaController < ApplicationController
          before_action :alpha_guard
          def index; end
          private
          def alpha_guard; end
          def alpha_params = params.require(:alpha).permit(:name)
        end

        class PairBetaController < ApplicationController
          skip_before_action :verify_authenticity_token, raise: false
          after_action :beta_after
          def create; end
          private
          def beta_after; end
        end
      RUBY
      load path

      controllers = described_class.new(Rails.application).call[:controllers]

      expect(controllers["PairAlphaController"][:filters]).to eq([ { name: "alpha_guard", kind: "before", declared: true } ])
      expect(controllers["PairBetaController"][:filters]).to eq([ { name: "beta_after", kind: "after", declared: true },
                                                                  { name: "verify_authenticity_token", kind: "before", skipped: true } ])
      expect(controllers["PairAlphaController"][:strong_params].map { |p| p[:name] }).to eq(%w[alpha_params])
      expect(controllers["PairBetaController"][:strong_params]).to eq([])
    ensure
      FileUtils.rm_f(path)
      %i[PairAlphaController PairBetaController].each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) }
    end

    # Booted from an engine's test/dummy, the engine's controller is defined above the app root.
    it "is read from the engine a test/dummy runs in, with its only: and its file" do
      Dir.mktmpdir do |engine|
        engine = File.realpath(engine)
        dummy = File.join(engine, "test", "dummy")
        path = File.join(engine, "app", "controllers", "b3eng", "widgets_controller.rb")
        FileUtils.mkdir_p([ File.dirname(path), dummy ])
        File.write(path, <<~RUBY)
          module B3eng
            class WidgetsController < ActionController::Base
              before_action :set_widget, only: %i[show]
              def index; end
              def show; end
              private
              def set_widget; end
              def widget_params = params.require(:widget).permit(:name)
            end
          end
        RUBY
        ctrl = Class.new(ActionController::Base) { before_action :set_widget }
        ctrl.define_singleton_method(:name) { "B3eng::WidgetsController" }
        allow(Object).to receive(:const_source_location).and_call_original
        allow(Object).to receive(:const_source_location).with("B3eng::WidgetsController").and_return([ path, 2 ])
        allow(RailsAiContext::PathResolver).to receive(:enclosing_engine_roots).and_return([ engine ])
        in_dummy = described_class.new(double("app", root: Pathname.new(dummy)))

        details = in_dummy.send(:extract_controller_details, ctrl)

        expect(details[:file]).to eq("../../app/controllers/b3eng/widgets_controller.rb")
        expect(details[:filters].first).to include(name: "set_widget", only: [ "show" ])
        expect(details[:strong_params].map { |p| p[:name] }).to eq([ "widget_params" ])
      end
    end
  end

  # An app's Api::V1::Admin::BaseController listed its own before_action
  # target, a predicate, and a method taking a required argument as actions.
  describe "a controller whose public methods are not all actions" do
    let(:source) do
      <<~RUBY
        class Api::V1::Admin::BaseController < ApplicationController
          before_action :authenticate_admin

          def index
          end

          def authority?
            true
          end

          def create_event(event_name)
          end

          def authenticate_admin
          end
        end
      RUBY
    end

    it "lists only the actions in the static tier" do
      details = introspector.send(:extract_details_from_source,
                                  double(file: "app/controllers/api/v1/admin/base_controller.rb"),
                                  "Api::V1::Admin::BaseController", source)

      expect(details[:actions]).to eq(%w[index])
      expect(details[:filters].map { |f| f[:name] }).to include("authenticate_admin")
    end

    it "lists only the actions in the booted tier" do
      ctrl = Class.new(ActionController::Base) do
        before_action :authenticate_admin

        def index; end
        def authority? = true
        def create_event(event_name); end
        def authenticate_admin; end
      end
      ctrl.define_singleton_method(:name) { "Api::V1::Admin::BaseController" }
      allow(introspector).to receive(:read_source) { |k| k == ctrl ? source : nil }

      expect(introspector.send(:extract_controller_details, ctrl)[:actions]).to eq(%w[index])
    end

    # An Api::V2::Admin::AccountsController can inherit nine actions its
    # routes do not name, and Auth::OmniauthCallbacksController's
    # after_sign_in_path_for(resource) is no action; the static tier knew both.
    it "marks what the booted class inherits, and drops a method that needs an argument" do
      parent = Class.new(ActionController::Base) do
        def index; end
        def show; end
        def after_sign_in_path_for(resource) = resource
      end
      parent.define_singleton_method(:name) { "AccountsV1Controller" }
      child = Class.new(parent)
      child.define_singleton_method(:name) { "AccountsV2Controller" }
      allow(introspector).to receive(:read_source) do |k|
        k == child ? "class AccountsV2Controller < AccountsV1Controller\nend\n" : nil
      end

      details = introspector.send(:extract_controller_details, child)
      # Before the routes run: they drop every unrouted inherited method anyway.
      expect(details[:actions]).to eq(%w[index show])
      section = { controllers: { "AccountsV2Controller" => details } }
      described_class.apply_routes(section, { by_controller: { "accounts_v2" => [ { action: "index" } ] } }, Dir.tmpdir)

      expect(details[:actions]).to eq(%w[index])
    end
  end

  # A WorkPackagePrioritiesController read "(no public actions)"
  # and DocumentTypesController only `delete_dialog`, though both inherit
  # eight actions from Admin::Settings::EnumerationsControllerBase - a file
  # the listing never read, because its name does not end in _controller.rb.
  describe "actions inherited from an app base controller" do
    def write(dir, path, body)
      full = File.join(dir, "app", "controllers", path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, body)
    end

    it "gives each controller its own actions and every app ancestor's, less its own filters" do
      Dir.mktmpdir do |dir|
        write(dir, "admin/settings/enumerations_controller_base.rb", <<~RUBY)
          module Admin::Settings
            class EnumerationsControllerBase < ApplicationController
              def index; end
              def new; end
              def move; end
            end
          end
        RUBY
        write(dir, "admin/settings/work_package_priorities_controller.rb", <<~RUBY)
          module Admin::Settings
            class WorkPackagePrioritiesController < EnumerationsControllerBase
            end
          end
        RUBY
        write(dir, "documents/document_types_controller.rb", <<~RUBY)
          module Documents
            class DocumentTypesController < ::Admin::Settings::EnumerationsControllerBase
              before_action :move

              def delete_dialog; end
            end
          end
        RUBY
        write(dir, "concerns/paginated.rb", "module Paginated\n  def page; end\nend\n")
        write(dir, "queries/params_parser.rb", "module Queries\n  class ParamsParser\n    def parse; end\n  end\nend\n")
        write(dir, "api/v3/grids/grids_api.rb",
              "module API\n  module V3\n    module Grids\n      class GridsAPI < ::API::RootAPI\n      end\n    end\n  end\nend\n")

        listing = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]

        expect(listing["Admin::Settings::WorkPackagePrioritiesController"][:actions]).to eq(%w[index move new])
        expect(listing["Documents::DocumentTypesController"][:actions]).to eq(%w[delete_dialog index new])
        expect(listing).to have_key("Admin::Settings::EnumerationsControllerBase")
        expect(listing.keys).not_to include("Paginated", "Queries::ParamsParser")
        expect(listing.keys.grep(/grids/i)).to be_empty
      end
    end
  end

  # An Admin::OrderCyclesController can route `incoming` and ship
  # incoming.html.haml with no method: Rails renders the template.
  describe ".apply_routes" do
    it "adds a routed action that has a template and no method" do
      Dir.mktmpdir do |dir|
        views = File.join(dir, "app", "views", "admin", "order_cycles")
        FileUtils.mkdir_p(views)
        %w[incoming.html.haml edit.html.haml _form.html.haml index.html.haml].each { |f| File.write(File.join(views, f), "") }
        section = { controllers: { "Admin::OrderCyclesController" => { actions: %w[index update] } } }
        routes = { by_controller: { "admin/order_cycles" => [
          { verb: "GET", action: "index" }, { verb: "GET", action: "incoming" },
          { verb: "GET", action: "edit" }, { verb: "GET", action: "outgoing" }, { verb: "GET", action: "_form" }
        ] } }

        described_class.apply_routes(section, routes, dir)

        expect(section[:controllers]["Admin::OrderCyclesController"][:actions]).to eq(%w[edit incoming index update])
      end
    end

    # An app's Api::V1::Admin::BaseController overrides paper_trail's public
    # hooks; every admin controller inherits them and no route names them.
    it "drops an inherited method no route names, and keeps a routed one" do
      section = { controllers: {
        "Admin::AddressesController" => { actions: %w[edit info_for_paper_trail list],
                                          inherited_actions: %w[info_for_paper_trail list] },
        "Admin::UnroutedController" => { actions: %w[info_for_paper_trail], inherited_actions: %w[info_for_paper_trail],
                                         file: "app/controllers/admin/unrouted_controller.rb" }
      } }
      routes = { by_controller: { "admin/addresses" => [ { action: "edit" }, { action: "list" } ] } }

      described_class.apply_routes(section, routes, Dir.tmpdir)

      expect(section[:controllers]["Admin::AddressesController"]).to eq(actions: %w[edit list])
      expect(section[:controllers]["Admin::UnroutedController"][:actions]).to eq([])
    end

    # An app can draw an engine's admin routes into Shop::Core::Engine's table.
    it "judges a controller by the routes an engine's table gives it" do
      section = { controllers: { "Shop::Admin::ProductsController" => {
        actions: %w[destroy edit update_positions], inherited_actions: %w[destroy update_positions],
        file: "app/controllers/shop/admin/products_controller.rb"
      } } }
      routes = { by_controller: { "posts" => [ { action: "index" } ] },
                 engine_routes: [ { engine: "Shop::Core::Engine", mount: "/", routes: [
                   { verb: "GET", path: "/admin/products/:id/edit", controller: "shop/admin/products", action: "edit" },
                   { verb: "POST", path: "/admin/products/update_positions", controller: "shop/admin/products",
                     action: "update_positions" }
                 ] } ] }

      described_class.apply_routes(section, routes, Dir.tmpdir)

      expect(section[:controllers]["Shop::Admin::ProductsController"][:actions]).to eq(%w[edit update_positions])
    end

    # An app's inflection can spell ActivityPub:: as activitypub/.
    it "reads the controller's route path off its file" do
      section = { controllers: { "ActivityPub::LikesController" => {
        actions: %w[doorkeeper_forbidden_render_options index], inherited_actions: %w[doorkeeper_forbidden_render_options],
        file: "app/controllers/activitypub/likes_controller.rb"
      } } }
      routes = { by_controller: { "activitypub/likes" => [ { action: "index" } ] } }

      described_class.apply_routes(section, routes, Dir.tmpdir)

      expect(section[:controllers]["ActivityPub::LikesController"][:actions]).to eq(%w[index])
    end

    # An app's Api::V1::BaseController defines paper_trail's public hooks and
    # is never routed; its subclasses are.
    it "keeps on an unrouted base only what its subclasses are routed for" do
      section = { controllers: {
        "Api::BaseController" => { actions: %w[index info_for_paper_trail], parent_class: "ApplicationController" },
        "Api::PostsController" => { actions: %w[index info_for_paper_trail], parent_class: "Api::BaseController",
                                    inherited_actions: %w[index info_for_paper_trail] },
        "Admin::BaseController" => { actions: %w[helper], parent_class: "ApplicationController" },
        "Admin::ThingsController" => { actions: %w[helper], parent_class: "Admin::BaseController" }
      } }
      routes = { by_controller: { "api/posts" => [ { action: "index" } ] } }

      described_class.apply_routes(section, routes, Dir.tmpdir)

      expect(section[:controllers]["Api::BaseController"][:actions]).to eq(%w[index])
      expect(section[:controllers]["Api::PostsController"][:actions]).to eq(%w[index])
      expect(section[:controllers]["Admin::BaseController"][:actions]).to eq(%w[helper])
    end

    # OAuth::UserinfoController inherits doorkeeper's public render hooks.
    it "keeps on an unrouted controller only what it defines itself, when routes are known" do
      section = { controllers: {
        "OAuth::UserinfoController" => { actions: %w[doorkeeper_forbidden_render_options show],
                                         inherited_actions: %w[doorkeeper_forbidden_render_options],
                                         file: "app/controllers/oauth/userinfo_controller.rb" },
        # An engine under modules/costs routes this in modules/costs/config/routes.rb.
        "Admin::CostsSettingsController" => { actions: %w[show update], inherited_actions: %w[show update],
                                              file: "modules/costs/app/controllers/admin/costs_settings_controller.rb" }
      } }

      described_class.apply_routes(section, { by_controller: { "home" => [ { action: "index" } ] } }, Dir.tmpdir)

      expect(section[:controllers]["OAuth::UserinfoController"][:actions]).to eq(%w[show])
      expect(section[:controllers]["Admin::CostsSettingsController"][:actions]).to eq(%w[show update])
    end

    # A ContactTranslationsController gets create, update and
    # destroy from TranslationControllerConcern; its helper is no action.
    it "lists what an included controller concern offers, and the routes keep the routed ones" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "concerns"))
        File.write(File.join(dir, "app", "controllers", "concerns", "translation_concern.rb"),
                   "module TranslationConcern\n  extend ActiveSupport::Concern\n  def create; end\n  def translation_locale; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "contact_translations_controller.rb"),
                   "class ContactTranslationsController < ApplicationController\n  include TranslationConcern\n  def index; end\nend\n")

        section = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        described_class.apply_routes(section, { by_controller: { "contact_translations" => [
          { action: "index" }, { action: "create" }
        ] } }, dir)

        expect(section[:controllers]["ContactTranslationsController"][:actions]).to eq(%w[create index])
      end
    end

    it "records which actions were inherited, for the routes to settle" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "admin"))
        File.write(File.join(dir, "app", "controllers", "admin", "base_controller.rb"),
                   "class Admin::BaseController < ApplicationController\n  def product_name; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "admin", "things_controller.rb"),
                   "class Admin::ThingsController < Admin::BaseController\n  def index; end\nend\n")

        things = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]["Admin::ThingsController"]

        expect(things[:actions]).to eq(%w[index product_name])
        expect(things[:inherited_actions]).to eq(%w[product_name])
      end
    end

    # The booted tier lists a routed public method of an ApplicationController
    # concern, read off the class's ancestors; a file read alone never saw
    # what its parent includes, so the static tier left the routed action out.
    it "lists a routed method a parent's concern defines, and leaves the unrouted helper out" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "concerns"))
        File.write(File.join(dir, "app", "controllers", "application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  include Pageable\nend\n")
        File.write(File.join(dir, "app", "controllers", "concerns", "pageable.rb"),
                   "module Pageable\n  def page_info; end\n\n  def page_links; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "posts_controller.rb"),
                   "class PostsController < ApplicationController\n  def index; end\nend\n")
        File.write(File.join(dir, "app", "controllers", "comments_controller.rb"),
                   "class CommentsController < ApplicationController\n  def index; end\nend\n")

        section = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call
        described_class.apply_routes(section, { by_controller: {
          "posts" => [ { action: "index" }, { action: "page_info" }, { action: "Page_Links" } ],
          "comments" => [ { action: "index" } ]
        } }, dir)

        expect(section[:controllers]["PostsController"][:actions]).to eq(%w[index page_info])
        expect(section[:controllers]["CommentsController"][:actions]).to eq(%w[index])
      end
    end
  end

  describe "what a booted controller's registries hold that its source does not name" do
    def write_controller(dir, class_name, body = "", parent: "ApplicationController")
      path = File.join(dir, "app", "controllers", "#{class_name.underscore}.rb")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "class #{class_name} < #{parent}\n#{body}end\n")
      path
    end

    def booted(dir, class_name, parent: ApplicationController, body: nil, path: nil)
      ctrl = Class.new(parent)
      ctrl.define_singleton_method(:name) { class_name }
      ctrl.class_eval(body, path, 2) if body
      yield ctrl if block_given?
      described_class.new(RailsAiContext::StaticApp.new(dir)).send(:extract_controller_details, ctrl)
    end

    it "lists the actions a define_method loop makes, read from the running app" do
      Dir.mktmpdir do |dir|
        body = "  %w[alpha beta].each { |a| define_method(a) { head :ok } }\n"
        path = write_controller(dir, "MetaController", body)

        details = booted(dir, "MetaController", body: body, path: path)

        expect(details[:actions]).to eq(%w[alpha beta])
        expect(details[:runtime_actions]).to eq([
          { name: "alpha", reflection_only: true, label: "app/controllers/meta_controller.rb:2" },
          { name: "beta", reflection_only: true, label: "app/controllers/meta_controller.rb:2" }
        ])
        expect(details[:inherited_actions]).to be_nil
      end
    end

    it "does not list a parent's public helper method as the child's action" do
      Dir.mktmpdir do |dir|
        base = Class.new(ActionController::Base) { def current_thing; end }
        base.define_singleton_method(:name) { "ApplicationController" }
        write_controller(dir, "PlainController")

        details = booted(dir, "PlainController", parent: base)

        expect(details[:actions]).to eq([])
        expect(details).not_to have_key(:runtime_actions)
      end
    end

    it "tags an action a gem adds with class_eval as added by that gem" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          write_controller(dir, "HooksController", "  def index; end\n")

          details = booted(dir, "HooksController", body: "def index; end", path: File.join(dir, "app/controllers/hooks_controller.rb")) do |c|
            c.class_eval("def gem_status; head :ok; end", File.join(gem_dir, "lib/hooks.rb"), 3)
          end

          expect(details[:actions]).to eq(%w[gem_status index])
          expect(details[:runtime_actions]).to eq([ { name: "gem_status", added_by: "fake_gem", label: "fake_gem-1.0/lib/hooks.rb:3" } ])
          expect(details[:inherited_actions]).to be_nil
        end
      end
    end

    it "lists a rescue_from added outside the file, tagged, and leaves the parent's to the parent" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          base = Class.new(ActionController::Base) { rescue_from ArgumentError, with: :bad_argument }
          base.define_singleton_method(:name) { "ApplicationController" }
          body = "  rescue_from KeyError, with: :missing_key\n  rescue_from ::IndexError, with: ->(e) { head 404 }\n  def index; end\n"
          path = write_controller(dir, "RescuedController", body)

          details = booted(dir, "RescuedController", parent: base, body: body, path: path) do |c|
            c.class_eval("rescue_from IOError, with: :gem_io\ndef gem_io; end\nrescue_from EOFError do head :gone end",
                         File.join(gem_dir, "lib/rescue.rb"), 4)
            c.class_eval("rescue_from RangeError, with: :out_of_range", File.join(dir, "config/initializers/rescue.rb"), 2)
          end

          expect(details[:rescue_from]).to eq([
            { exception: "KeyError", handler: "missing_key" },
            { exception: "IndexError", handler: "[INFERRED]" },
            { exception: "IOError", handler: "gem_io", added_by: "fake_gem", label: "fake_gem-1.0/lib/rescue.rb:5" },
            { exception: "EOFError", handler: "fake_gem-1.0/lib/rescue.rb:6", added_by: "fake_gem", label: "fake_gem-1.0/lib/rescue.rb:6" },
            { exception: "RangeError", handler: "out_of_range", reflection_only: true }
          ])
        end
      end
    end

    it "lists a helper_method a gem declares, tagged, and leaves out Rails' own and the source's" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          body = "  helper_method :current_account\n  def current_account; end\n"
          path = write_controller(dir, "HelpedController", body, parent: "ActionController::Base")

          details = booted(dir, "HelpedController", parent: ActionController::Base, body: body, path: path) do |c|
            c.class_eval("helper_method :can?\ndef can?(*); end", File.join(gem_dir, "lib/ability.rb"), 2)
          end

          expect(details[:runtime_helper_methods]).to eq([ { name: "can?", added_by: "fake_gem", label: "fake_gem-1.0/lib/ability.rb:3" } ])
        end
      end
    end

    it "lists a permit call on a receiver other than params as written, with its line" do
      Dir.mktmpdir do |dir|
        body = "  protected\n\n  def configure_permitted_parameters\n    devise_parameter_sanitizer.permit(:sign_up, keys: [:name])\n  end\n"
        path = write_controller(dir, "SignupsController", body)

        details = booted(dir, "SignupsController", body: body, path: path)

        expect(details[:strong_params]).to eq([
          { name: "configure_permitted_parameters", as_written: [ { text: "devise_parameter_sanitizer.permit(:sign_up, keys: [:name])", line: 5 } ] }
        ])
      end
    end

    it "names the app file and line that define a runtime-built controller's permitted_params, and reads nothing from it" do
      Dir.mktmpdir do |dir|
        details = booted(dir, "Admin::PostsController", body: "def permitted_params\n  params.permit(:title)\nend\nprivate :permitted_params",
                                                         path: File.join(dir, "app/admin/posts.rb"))

        expect(details[:params_unread]).to eq(reflection_only: true, label: "app/admin/posts.rb:2")
        expect(details[:strong_params]).to eq([])
      end
    end

    it "names the gem that defines a runtime-built controller's permitted_params" do
      with_fake_gem do |gem_dir|
        Dir.mktmpdir do |dir|
          details = booted(dir, "Admin::PostsController") do |c|
            c.class_eval("def permitted_params; end", File.join(gem_dir, "lib/dsl.rb"), 68)
          end

          expect(details[:params_unread]).to eq(added_by: "fake_gem", label: "fake_gem-1.0/lib/dsl.rb:68")
        end
      end
    end

    it "leaves the static tier's answer for the same controller as it was" do
      Dir.mktmpdir do |dir|
        write_controller(dir, "MetaController", "  %w[alpha beta].each { |a| define_method(a) { head :ok } }\n  rescue_from KeyError, with: :missing_key\n")

        meta = described_class.new(RailsAiContext::StaticApp.new(dir)).static_call[:controllers]["MetaController"]

        expect(meta).to include(actions: [], rescue_from: [ { exception: "KeyError", handler: "missing_key" } ])
        expect(meta.keys).not_to include(:runtime_actions, :runtime_helper_methods)
      end
    end
  end
end
