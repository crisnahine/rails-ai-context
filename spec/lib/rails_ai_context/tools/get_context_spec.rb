# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetContext do
  describe ".call" do
    it "requires at least one parameter" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Provide at least one of")
      expect(result.error?).to be(true)
    end

    it "returns an MCP::Tool::Response" do
      result = described_class.call(model: "NonExistentModel")
      expect(result).to be_a(MCP::Tool::Response)
    end

    it "does not offer a fuzzy suggestion for a blank model param" do
      # An empty model: "" means "missing", not "typo" - it must not fuzzy-match
      # the first model in the app just because "".include?(anything) is true.
      result = described_class.call(model: "")
      text = result.content.first[:text]
      expect(text).not_to include("Did you mean")
    end
  end

  describe "an unexpected exception" do
    {
      "a controller and an action" => [ RailsAiContext::Tools::GetRoutes, { controller: "PostsController", action: "index" } ],
      "a controller" => [ RailsAiContext::Tools::GetRoutes, { controller: "PostsController" } ],
      "a model" => [ RailsAiContext::Tools::GetSchema, { model: "Post" } ]
    }.each do |mode, (tool, params)|
      it "in a section is an error result that keeps the other sections, for #{mode}" do
        allow(tool).to receive(:cached_context).and_raise(NoMethodError, "undefined method 'to_sentence' for an instance of Array")

        response = described_class.call(**params)
        text = response.content.first[:text]

        expect(response.error?).to be(true), text
        expect(text).to start_with("# Post")
        expect(text).to include("Tool #{tool.tool_name} failed: NoMethodError: undefined method 'to_sentence'")
      end
    end

    # A fallback to the plain feature analysis dropped the schema blocks and
    # answered as if nothing had gone wrong.
    it "in feature mode's own code is an error result, not the plain feature analysis" do
      allow(described_class).to receive(:sections).and_raise(TypeError, "no implicit conversion of Symbol into Integer")

      response = described_class.call(feature: "post")
      text = response.content.first[:text]

      expect(response.error?).to be(true), text
      expect(text).to include("Tool rails_get_context failed: TypeError: no implicit conversion of Symbol into Integer")
    end
  end

  describe "an action only the running class holds" do
    it "is found, through rails_get_controllers" do
      Dir.mktmpdir do |dir|
        meta = { actions: %w[alpha], file: "app/controllers/meta_controller.rb",
                 runtime_actions: [ { name: "alpha", reflection_only: true, label: "app/controllers/meta_controller.rb:2" } ] }
        [ described_class, RailsAiContext::Tools::GetControllers ].each do |tool|
          allow(tool).to receive_messages(cached_context: { controllers: { controllers: { "MetaController" => meta } } },
                                          rails_app: RailsAiContext::StaticApp.new(dir))
        end

        text = described_class.call(controller: "MetaController", action: "alpha").content.first[:text]

        expect(text).not_to include("not found")
        expect(text).to include("# MetaController#alpha", "No `def alpha` in the file defines it")
      end
    end
  end

  describe "a name the app does not have, with the tool that answers it turned off" do
    around do |example|
      saved = RailsAiContext.configuration.skip_tools
      example.run
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end

    def answer(**params)
      described_class.call(**params).content.first[:text]
    end

    it "is answered as a model that was not found, with the models the app has" do
      RailsAiContext.configuration.skip_tools = %w[rails_get_model_details]
      expect(RailsAiContext::Tools::GetModelDetails).not_to receive(:call)

      expect(answer(model: "Pots")).to start_with("Model 'Pots' not found.\nDid you mean 'Post'?\nAvailable: ")
    end

    it "is answered as a controller that was not found, with the controllers the app has" do
      RailsAiContext.configuration.skip_tools = %w[rails_get_controllers]
      expect(RailsAiContext::Tools::GetControllers).not_to receive(:call)

      # A "Did you mean" line may come between: the spell checker's reach differs across Ruby versions.
      not_found = /\AController 'NopeController' not found\.\n(?:Did you mean[^\n]*\n)?Available: /
      expect(answer(controller: "NopeController")).to match(not_found)
      expect(answer(controller: "NopeController", action: "index")).to match(not_found)
      expect(answer(controller: "PostsController")).not_to include("not found.")
    end

    it "is answered as an action that was not found, with the actions the controller has" do
      with_tool = answer(controller: "PostsController", action: "nope")
      RailsAiContext.configuration.skip_tools = %w[rails_get_controllers]
      expect(RailsAiContext::Tools::GetControllers).not_to receive(:call)

      expect(with_tool).to start_with("Action 'nope' not found in PostsController. Available: create, destroy, edit, index")
      expect(answer(controller: "PostsController", action: "nope")).to start_with(with_tool.lines.first.chomp)
      expect(answer(controller: "posts", action: "nope")).to start_with(with_tool.lines.first.chomp)
      expect(answer(controller: "PostsController", action: "INDEX")).not_to include("not found")
    end

    describe "for an action" do
      around { |example| Dir.mktmpdir { |dir| @dir = dir and example.run } }

      before do
        FileUtils.mkdir_p(File.join(@dir, "app/controllers"))
        File.write(File.join(@dir, "app/controllers/application_controller.rb"), "class ApplicationController < ActionController::Base\n  def health; end\nend\n")
        File.write(File.join(@dir, "app/controllers/widgets_controller.rb"), "class WidgetsController < ApplicationController\n  def index; end\nend\n")
        widgets = { actions: %w[index show], file: "app/controllers/widgets_controller.rb" }
        controllers = { "WidgetsController" => widgets,
                        "LegacyWidgetsController" => widgets.merge(alias_of: "WidgetsController", file: "app/controllers/legacy_widgets_controller.rb") }
        allow(described_class).to receive_messages(cached_context: { controllers: { controllers: controllers } }, rails_app: RailsAiContext::StaticApp.new(@dir))
        RailsAiContext.configuration.skip_tools = %w[rails_get_controllers]
      end

      it "names the controller a second name stands for" do
        expect(answer(controller: "LegacyWidgetsController", action: "nope"))
          .to start_with("Action 'nope' not found in WidgetsController. Available: index, show")
      end

      it "takes a listed action in any case" do
        expect(answer(controller: "WidgetsController", action: "SHOW")).not_to include("not found")
      end

      it "takes an action the controller inherits" do
        expect(answer(controller: "WidgetsController", action: "health")).not_to include("not found")
      end
    end

    it "names the models a feature keyword matched when the tools that describe them are off" do
      RailsAiContext.configuration.skip_tools = %w[rails_analyze_feature rails_get_schema]

      text = answer(feature: "comment")

      expect(text).to start_with("The model names that hold 'comment': Comment")
      expect(text).not_to include("No model or controller name holds this keyword")
    end

    it "is answered as a feature that matched nothing, with model names to try" do
      RailsAiContext.configuration.skip_tools = %w[rails_analyze_feature]
      expect(RailsAiContext::Tools::AnalyzeFeature).not_to receive(:call)

      expect(answer(feature: "zzqqxx")).to start_with(
        "No matches found for 'zzqqxx'. No model or controller name holds this keyword.\n\nTry one of your model names: "
      )
    end
  end

  describe "what it says it returns" do
    it "leaves Stimulus and a controller's tests to include, as its description says" do
      text = described_class.call(controller: "PostsController", action: "index").content.first[:text]

      expect(text).not_to include("# Stimulus Controllers")
      expect(text).not_to include("# Test Infrastructure")
      expect(described_class.description).not_to match(/combines .*stimulus, and tests/)
      expect(described_class.description).to include("come only with include")
    end

    it "names in its guide row no section model mode leaves out" do
      text = described_class.call(model: "Post").content.first[:text]

      expect(text).not_to include("# Routes")
      expect(described_class.guide_row.summary).not_to include("controller + routes + views")
    end

    it "promises for a feature no scope bodies, which analyze_feature does not print" do
      feature = described_class.input_schema_value.to_h.dig(:properties, :feature, :description)

      expect(feature).not_to include("scope bodies")
    end
  end

  describe "schema hints" do
    def answer(**params)
      described_class.call(**params).content.first[:text]
    end

    def renamed_heading
      allow(RailsAiContext::Hydrators::HydrationFormatter).to receive(:format).and_wrap_original do |original, *args|
        original.call(*args).sub("## Schema Hints", "## Model Notes")
      end
    end

    {
      "an action" => { controller: "PostsController", action: "show" },
      "a controller" => { controller: "PostsController" }
    }.each do |mode, params|
      it "come in one block for #{mode}, and it names Post" do
        text = answer(**params)

        expect(text.scan(/^## Schema Hints$/).size).to eq(1)
        expect(text.scan(/^### Post \[/).size).to eq(1)
      end

      it "come in one block for #{mode} whatever the block's heading says" do
        renamed_heading

        expect(answer(**params).scan(/^## Model Notes$/).size).to eq(1)
      end
    end

    # The controller names a model in code no instance variable holds, and
    # the views hold one the controller never names: one block lists both.
    it "join for an action what the controller and the views name" do
      allow(RailsAiContext::Tools::GetControllers).to receive(:call).and_wrap_original do |original, **args|
        response = original.call(**args)
        meta = response.meta.to_h.merge(hint_models: response.meta.to_h.fetch(:hint_models, []) + [ "User" ])
        MCP::Tool::Response.new(response.content, meta: meta)
      end

      text = answer(controller: "PostsController", action: "show")

      expect(text.scan(/^## Schema Hints$/).size).to eq(1)
      expect(text).to match(/^### Post \[/)
      expect(text).to match(/^### User \[/)
    end

    it "add no block of their own where a section's answer already carries one" do
      allow(RailsAiContext::Tools::GetView).to receive(:call)
        .and_return(MCP::Tool::Response.new([ { type: "text", text: "# Views\n\n## Model Notes\n\n### Post" } ], meta: { hydrated: true, hint_models: [ "Post" ] }))

      text = answer(controller: "PostsController", action: "show")

      expect(text).not_to include("## Schema Hints")
      expect(text.scan(/^## Model Notes$/).size).to eq(1)
    end
  end

  describe "a feature's controllers" do
    it "are those the feature analysis matched, whatever its heading says" do
      allow(RailsAiContext::Tools::AnalyzeFeature).to receive(:call).and_wrap_original do |original, **args|
        response = original.call(**args)
        renamed = response.content.first[:text].gsub("## Controllers", "## Handlers")
        MCP::Tool::Response.new([ { type: "text", text: renamed } ], meta: response.meta)
      end

      text = described_class.call(feature: "post").content.first[:text]

      expect(text).to include("## Handlers")
      expect(text).not_to include("## Related Controllers (by name)")
    end
  end

  describe "include:" do
    let(:keys) { %w[stimulus turbo services jobs conventions helpers env callbacks tests config gems security] }

    def text(response)
      response.content.first[:text]
    end

    it "lists every key it takes in its schema" do
      description = described_class.input_schema_value.to_h.dig(:properties, :include, :description)

      keys.each { |key| expect(description).to include("'#{key}'") }
    end

    it "runs a key given twice once" do
      expect(RailsAiContext::Tools::GetConfig).to receive(:call).with(section: "gems").once.and_call_original

      described_class.call(model: "Post", include: %w[gems GEMS gems])
    end

    it "names a key it does not take, with the keys it does" do
      answer = text(described_class.call(model: "Post", include: %w[stimulus bogus]))

      expect(answer).to include("_`include` does not take 'bogus'. It takes: #{keys.join(', ')}._")
    end

    it "answers an include whose tool skip_tools turned off without running it" do
      saved = RailsAiContext.configuration.skip_tools
      RailsAiContext.configuration.skip_tools = %w[rails_security_scan]
      expect(RailsAiContext::Tools::SecurityScan).not_to receive(:call)

      answer = text(described_class.call(model: "Post", include: %w[security]))

      expect(answer).to include(RailsAiContext::Server.skipped_tool_message("rails_security_scan"))
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end

    it "answers a config include from its rails_get_config section, and says when skip_tools turned the section off" do
      saved = RailsAiContext.configuration.skip_tools
      RailsAiContext.configuration.skip_tools = %w[rails_get_env]
      expect(RailsAiContext::Tools::GetEnv).not_to receive(:call)

      answer = text(described_class.call(model: "Post", include: %w[env gems]))

      expect(answer).to include("\n\n---\n\n_#{RailsAiContext::Tools::GetConfig.section_named('env').off_message}_")
      expect(answer).to include(text(RailsAiContext::Tools::GetConfig.call(section: "gems")))
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end
  end

  # Rails resolves a namespaced controller's templates under its full
  # controller_path. Handing GetView the basename read app/views/orders,
  # which on this app is a directory of templates a service renders.
  describe "views for a namespaced controller" do
    let(:tmpdir) { Dir.mktmpdir }

    before do
      described_class.reset_cache!
      FileUtils.mkdir_p(File.join(tmpdir, "app", "controllers", "api", "v1", "admin"))
      FileUtils.mkdir_p(File.join(tmpdir, "app", "views", "api", "v1", "admin", "orders"))
      FileUtils.mkdir_p(File.join(tmpdir, "app", "views", "orders"))
      File.write(File.join(tmpdir, "app", "controllers", "api", "v1", "admin", "orders_controller.rb"), <<~RUBY)
        class Api::V1::Admin::OrdersController < ApplicationController
          def edit
            @order = Order.find(params[:id])
          end
        end
      RUBY
      File.write(File.join(tmpdir, "app", "views", "api", "v1", "admin", "orders", "edit.html.erb"),
                 "<h1>Edit order <%= @order.number %></h1>\n")
      File.write(File.join(tmpdir, "app", "views", "orders", "reminder.text.erb"),
                 "Hello <%= @order.number %>,\n")
      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "reads the directory Rails would resolve for the controller" do
      text = described_class.call(controller: "Api::V1::Admin::OrdersController", action: "edit").content.first[:text]

      expect(text).to include("api/v1/admin/orders/edit.html.erb")
      expect(text).not_to include("orders/reminder.text.erb")
    end

    it "names the directory the views came from" do
      text = described_class.call(controller: "Api::V1::Admin::OrdersController", action: "edit").content.first[:text]

      expect(text).to include("_Views from `app/views/api/v1/admin/orders`._")
    end

    it "reads the same directory for the whole-controller document" do
      text = described_class.call(controller: "Api::V1::Admin::OrdersController").content.first[:text]

      expect(text).to include("api/v1/admin/orders/edit.html.erb")
      expect(text).not_to include("orders/reminder.text.erb")
    end
  end

  # An app that keeps a flat app/views still has its templates found, and the
  # answer says they are not under the controller's own directory.
  describe "views for a namespaced controller with a flat views directory" do
    let(:tmpdir) { Dir.mktmpdir }

    before do
      described_class.reset_cache!
      FileUtils.mkdir_p(File.join(tmpdir, "app", "controllers", "admin"))
      FileUtils.mkdir_p(File.join(tmpdir, "app", "views", "orders"))
      File.write(File.join(tmpdir, "app", "controllers", "admin", "orders_controller.rb"), <<~RUBY)
        class Admin::OrdersController < ApplicationController
          def index
            @orders = Order.all
          end
        end
      RUBY
      File.write(File.join(tmpdir, "app", "views", "orders", "index.html.erb"),
                 "<%= @orders.size %>\n")
      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "falls back to the flat directory and says the templates are not under the controller's own" do
      text = described_class.call(controller: "Admin::OrdersController").content.first[:text]

      expect(text).to include("orders/index.html.erb")
      expect(text).to include("app/views/admin/orders")
    end
  end

  describe "cross_reference_ivars" do
    it "uses actual Unicode characters, not escaped sequences" do
      # Access the private method to test directly
      ctrl_ivars = Set.new(%w[ user posts ])
      view_ivars = Set.new(%w[ user comments ])

      result = described_class.send(:cross_reference_ivars, ctrl_ivars, view_ivars)

      # Should use real Unicode checkmark/cross/warning, not literal \u2713
      expect(result).to include("\u2713") # ✓
      expect(result).to include("\u26A0") # ⚠
      expect(result).to include("\u2717") # ✗
      expect(result).not_to include('\\u2713')
      expect(result).not_to include('\\u2717')
      expect(result).not_to include('\\u26A0')
    end

    it "shows matched ivars as set in controller and used in view" do
      ctrl_ivars = Set.new(%w[ user ])
      view_ivars = Set.new(%w[ user ])

      result = described_class.send(:cross_reference_ivars, ctrl_ivars, view_ivars)

      expect(result).to include("@user")
      expect(result).to include("set in controller, used in view")
    end

    it "flags ivars used in view but not set in controller" do
      ctrl_ivars = Set.new
      view_ivars = Set.new(%w[ orphan ])

      result = described_class.send(:cross_reference_ivars, ctrl_ivars, view_ivars)

      expect(result).to include("@orphan")
      expect(result).to include("used in view but NOT set in controller")
    end

    it "flags ivars set in controller but not used in view" do
      ctrl_ivars = Set.new(%w[ unused ])
      view_ivars = Set.new

      result = described_class.send(:cross_reference_ivars, ctrl_ivars, view_ivars)

      expect(result).to include("@unused")
      expect(result).to include("set in controller but not used in view")
    end

    it "returns nil when both sets are empty" do
      result = described_class.send(:cross_reference_ivars, Set.new, Set.new)
      expect(result).to be_nil
    end

    context "when api_only: true" do
      it "labels a matched ivar as used in response, not used in view" do
        result = described_class.send(:cross_reference_ivars, Set.new(%w[order]), Set.new(%w[order]), api_only: true)

        expect(result).to include("@order")
        expect(result).to include("set in controller, used in response")
        expect(result).not_to include("used in view")
      end

      it "labels an unrendered ivar without claiming a view exists" do
        result = described_class.send(:cross_reference_ivars, Set.new(%w[unused]), Set.new, api_only: true)

        expect(result).to include("@unused")
        expect(result).to include("set in controller but not rendered in response")
        expect(result).not_to include("view")
      end
    end
  end

  describe "controller_action_context" do
    # The cross-check runs only when the action's source can be read and the
    # context carries a view_templates section, so both are here: without
    # them the expectations hold whether render json: is read or not.
    it "does not warn that an ivar rendered via render json: is unused" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        File.write(File.join(dir, "app/controllers/orders_controller.rb"), <<~RUBY)
          class OrdersController < ApplicationController
            def create
              @order = Order.new(order_params)
              render json: @order, status: :created
            end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(dir))
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          controllers: { controllers: { "OrdersController" => {
            actions: %w[create], file: "app/controllers/orders_controller.rb"
          } } },
          view_templates: { templates: {} }
        )

        base = RailsAiContext::Tools::BaseTool
        allow(RailsAiContext::Tools::GetControllers).to receive(:call).and_return(base.text_response("# OrdersController#create"))
        allow(RailsAiContext::Tools::GetRoutes).to receive(:call).and_return(base.empty_response("No routes found."))
        allow(RailsAiContext::Tools::GetView).to receive(:call).and_return(base.empty_response("No views found for orders."))

        text = described_class.send(:controller_action_context, "OrdersController", "create")

        expect(text).to include("- \u2713 @order - set in controller, used in response")
        expect(text).not_to include("not rendered in response")
      end
    end

    # A scaffold's `show` is empty and set_post sets @post, so reading the
    # action body alone marked every scaffold view "NOT set in controller".
    it "counts what the before filters that run on the action set" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        File.write(File.join(dir, "app/controllers/posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            before_action :set_post, only: %i[show publish]

            def show
            end

            def publish
              if @post.publish
                render :show
              else
                render :edit
              end
            end

            private

            def set_post
              @post = Post.find(params[:id])
            end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(dir))
        allow(described_class).to receive(:cached_context).and_return(
          controllers: { controllers: { "PostsController" => {
            actions: %w[show publish], file: "app/controllers/posts_controller.rb",
            filters: [ { kind: "before", name: "set_post", only: %w[show publish] } ]
          } } },
          view_templates: { templates: { "posts/show.html.erb" => { ivars: %w[post] }, "posts/edit.html.erb" => { ivars: %w[post categories] } } }
        )
        base = RailsAiContext::Tools::BaseTool
        allow(RailsAiContext::Tools::GetControllers).to receive(:call).and_return(base.text_response("# PostsController"))
        allow(RailsAiContext::Tools::GetRoutes).to receive(:call).and_return(base.empty_response("No routes."))
        allow(RailsAiContext::Tools::GetView).to receive(:call).and_return(base.empty_response("No views."))

        expect(described_class.send(:controller_action_context, "PostsController", "show"))
          .to include("- ✓ @post - set by `set_post`, used in view")

        # publish renders show on success, edit on failure; both run in this request.
        text = described_class.send(:controller_action_context, "PostsController", "publish")
        expect(text).to include("- ✗ @categories - used in view but NOT set in controller")
        expect(text).to include("_Note: This action also renders `show`, `edit`, so that template's instance variables are counted here")
        expect(text).not_to include("on failure")
      end
    end

    it "skips the cross-check when the context carries no view templates" do
      allow(described_class).to receive(:cached_context).and_return(
        controllers: { controllers: { "PostsController" => {
          actions: %w[new], file: "app/controllers/posts_controller.rb"
        } } }
      )

      base = RailsAiContext::Tools::BaseTool
      allow(RailsAiContext::Tools::GetControllers).to receive(:call)
        .and_return(base.text_response("# PostsController#new"))
      allow(RailsAiContext::Tools::GetRoutes).to receive(:call).and_return(base.empty_response("No routes."))
      allow(RailsAiContext::Tools::GetView).to receive(:call).and_return(base.empty_response("No views."))

      text = described_class.send(:controller_action_context, "PostsController", "new")

      expect(text).not_to include("not used in view")
      expect(text).not_to include("## Instance Variable Cross-Check")
    end

    it "keeps a section whose own body mentions not found" do
      allow(described_class).to receive(:cached_context).and_return({})

      base = RailsAiContext::Tools::BaseTool
      allow(RailsAiContext::Tools::GetControllers).to receive(:call)
        .and_return(base.text_response("# PostsController#show"))
      allow(RailsAiContext::Tools::GetModelDetails).to receive(:call)
        .and_return(base.text_response("# Post\n\nrescue_from ActiveRecord::RecordNotFound do\n  render plain: \"record not found\"\nend"))
      allow(RailsAiContext::Tools::GetRoutes).to receive(:call)
        .and_return(base.empty_response("No routes for 'posts'. Controllers: users"))
      allow(RailsAiContext::Tools::GetView).to receive(:call)
        .and_return(base.empty_response("No views for 'posts'."))

      text = described_class.send(:controller_action_context, "PostsController", "show")

      expect(text).to include("record not found")
      expect(text).not_to include("No routes for")
      expect(text).not_to include("No views for")
    end
  end

  describe "the instance variable cross-check for an action" do
    around { |example| Dir.mktmpdir { |dir| @dir = dir and example.run } }

    def cross_check(source, action, templates:, filters: [])
      FileUtils.mkdir_p(File.join(@dir, "app/controllers"))
      File.write(File.join(@dir, "app/controllers/posts_controller.rb"), source)
      allow(described_class).to receive_messages(
        rails_app: RailsAiContext::StaticApp.new(@dir),
        cached_context: {
          controllers: { controllers: { "PostsController" => {
            actions: [ action ], file: "app/controllers/posts_controller.rb", filters: filters
          } } },
          view_templates: { templates: templates }
        }
      )
      base = RailsAiContext::Tools::BaseTool
      allow(RailsAiContext::Tools::GetControllers).to receive(:call).and_return(base.text_response("# PostsController"))
      allow(RailsAiContext::Tools::GetModelDetails).to receive(:call).and_return(base.empty_response("No model."))
      allow(RailsAiContext::Tools::GetRoutes).to receive(:call).and_return(base.empty_response("No routes."))
      allow(RailsAiContext::Tools::GetView).to receive(:call).and_return(base.empty_response("No views."))

      described_class.call(controller: "PostsController", action: action).content.first[:text]
    end

    it "ignores a render inside a Ruby comment" do
      templates = { "posts/show.html.erb" => { ivars: %w[post] }, "posts/edit.html.erb" => { ivars: %w[post categories] } }
      text = cross_check(<<~RUBY, "show", templates: templates)
        class PostsController < ApplicationController
          def show
            @post = Post.find(params[:id])
            # render :edit
          end
        end
      RUBY

      expect(text).to include("- ✓ @post - set in controller, used in view")
      expect(text).not_to include("@categories")
      expect(text).not_to include("also renders")
    end

    it "counts the templates of render action: and of a render naming the template as a string" do
      templates = { "posts/publish.html.erb" => { ivars: %w[post] }, "posts/show.html.erb" => { ivars: %w[post author] },
                    "posts/edit.html.erb" => { ivars: %w[post categories] } }
      text = cross_check(<<~RUBY, "publish", templates: templates)
        class PostsController < ApplicationController
          def publish
            @post = Post.find(params[:id])
            if @post.publish
              render action: :show
            else
              render "edit"
            end
          end
        end
      RUBY

      expect(text).to include("- ✗ @author - used in view but NOT set in controller")
      expect(text).to include("- ✗ @categories - used in view but NOT set in controller")
      expect(text).to include("_Note: This action also renders `show`, `edit`,")
    end

    [ "do |f|\n      f.json { render :feed }\n    end", "{ _1.json { render :feed } }", "{ it.json { render :feed } }" ].each do |block|
      it "ties a render to its format when the respond_to block is #{block.lines.first.strip}" do
        templates = { "posts/feed.html.erb" => { ivars: %w[banner] }, "posts/feed.json.jbuilder" => { ivars: %w[items] } }
        text = cross_check(<<~RUBY, "summary", templates: templates)
          class PostsController < ApplicationController
            def summary
              @items = Post.all
              respond_to #{block}
            end
          end
        RUBY

        expect(text).to include("- ✓ @items - set in controller, used in view")
        expect(text).not_to include("@banner")
      end
    end

    it "counts what a method the action calls sets, under a modifier if or before a trailing comment" do
      text = cross_check(<<~RUBY, "show", templates: { "posts/show.html.erb" => { ivars: %w[related comments] } })
        class PostsController < ApplicationController
          def show
            load_related if user_signed_in?
            load_comments # newest first
          end

          private

          def load_related
            @related = Post.limit(3)
          end

          def load_comments
            @comments = Comment.all
          end
        end
      RUBY

      expect(text).to include("- ✓ @related - set by `load_related`, used in view")
      expect(text).to include("- ✓ @comments - set by `load_comments`, used in view")
    end

    # Read as "no filter sets anything", a failed read told the agent that
    # the @post set_post sets is not set at all.
    it "is an error result, not a missing ivar, when reading what the filters set fails" do
      allow(described_class).to receive(:own_method_body).and_raise(TypeError, "no implicit conversion of Symbol into Integer")
      source = <<~RUBY
        class PostsController < ApplicationController
          before_action :set_post, only: :show

          def show
          end

          private

          def set_post
            @post = Post.find(params[:id])
          end
        end
      RUBY
      text = cross_check(source, "show", templates: { "posts/show.html.erb" => { ivars: %w[post] } },
                                         filters: [ { kind: "before", name: "set_post", only: %w[show] } ])

      expect(text).to include("Tool rails_get_context failed: TypeError: no implicit conversion of Symbol into Integer")
      expect(text).not_to include("NOT set in controller")
    end

    it "counts what a filter written as private def sets" do
      source = <<~RUBY
        class PostsController < ApplicationController
          before_action :set_post, only: :show

          def show
          end

          private def set_post
            @post = Post.find(params[:id])
          end
        end
      RUBY
      text = cross_check(source, "show", templates: { "posts/show.html.erb" => { ivars: %w[post] } },
                                         filters: [ { kind: "before", name: "set_post", only: %w[show] } ])

      expect(text).to include("- ✓ @post - set by `set_post`, used in view")
    end

    it "reads the controller's own method when another class in the file defines the same name first" do
      text = cross_check(<<~RUBY, "show", templates: { "posts/show.html.erb" => { ivars: %w[post] } })
        class PostImporter
          def load_post
            @draft = :imported
          end
        end

        class PostsController < ApplicationController
          def show
            load_post
          end

          private

          def load_post
            @post = Post.find(params[:id])
          end
        end
      RUBY

      expect(text).to include("- ✓ @post - set by `load_post`, used in view")
      expect(text).not_to include("@draft")
    end
  end

  # The controllers section is a Hash of name => data. Reading it as a list of
  # entries raised a TypeError that the method-level rescue swallowed, which
  # threw away every schema block already appended and answered plain
  # AnalyzeFeature text instead.
  describe "feature context over the introspected fixture" do
    # Seeded in a before hook, not an around one: spec_helper resets the shared
    # cache in a config-level before(:each), which runs after any around hook.
    before do
      context = IntrospectedFixture.context.deep_dup
      context[:controllers][:controllers]["CommentsController"] =
        { actions: %w[index show], file: "app/controllers/comments_controller.rb" }
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
      cache[:context] = context
      cache[:timestamp] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    after { RailsAiContext::Tools::BaseTool.reset_cache! }

    # With the feature analysis off, the by-name list is the only one that names controllers.
    it "names the controllers that match by name and keeps the schema enrichment above them", :aggregate_failures do
      saved = RailsAiContext.configuration.skip_tools
      RailsAiContext.configuration.skip_tools = %w[rails_analyze_feature]

      text = described_class.call(feature: "comment").content.first[:text]

      expect(text).to include("## Related Controllers (by name)")
      expect(text).to include("- **CommentsController** - index, show")
      # GetSchema's own table heading, which only the enrichment block appends.
      expect(text.index("## Table: comments")).to be < text.index("## Related Controllers (by name)")
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end
  end

  # A composed answer is one response, so it carries the tier banner once
  # however many tools it was built from.
  describe "the static tier banner on a composed answer" do
    it "appears once" do
      described_class.reset_cache!
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)

      text = described_class.call(model: "User").content.first[:text]

      expect(text.scan("Serving static analysis").size).to eq(1)
    end
  end

  # The feature analysis matches whole words, so "post" is not PostmarkEvent.
  describe "a feature word that only starts another model's or controller's name" do
    before do
      context = {
        models: { "Post" => { table_name: "posts" }, "PostmarkEvent" => { table_name: "postmark_events" } },
        schema: { tables: { "posts" => { columns: [ { name: "title", type: "string" } ] },
                            "postmark_events" => { columns: [ { name: "message_id", type: "string" } ] } } },
        controllers: { controllers: { "PostsController" => { actions: %w[index] }, "PostmarkHooksController" => { actions: %w[create] } } }
      }
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
      cache[:context] = context
      cache[:timestamp] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    after { RailsAiContext::Tools::BaseTool.reset_cache! }

    it "adds the schema of the models the word names" do
      text = described_class.call(feature: "post").content.first[:text]

      expect(text).to include("## Table: posts")
      expect(text).not_to include("postmark_events")
    end

    it "lists by name only the controllers the word names, with the feature analysis off" do
      saved = RailsAiContext.configuration.skip_tools
      RailsAiContext.configuration.skip_tools = %w[rails_analyze_feature]

      text = described_class.call(feature: "post").content.first[:text]

      expect(text).to include("- **PostsController** - index")
      expect(text).not_to include("PostmarkHooksController")
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end
  end

  describe "a feature word that names several models on one table" do
    before do
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
      cache[:context] = {
        models: { "User" => { table_name: "users" }, "Admin::User" => { table_name: "users" }, "UserWithAttrs" => { table_name: "users" } },
        schema: { tables: { "users" => { columns: [ { name: "email", type: "string" } ] } } }
      }
      cache[:timestamp] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    after { RailsAiContext::Tools::BaseTool.reset_cache! }

    it "adds the table's schema once" do
      text = described_class.call(feature: "user").content.first[:text]

      expect(text.scan("## Table: users").size).to eq(1)
    end
  end
end

RSpec.describe RailsAiContext::Tools::GetContext, "on a model with class macros" do
  before do
    cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
    cache[:context] = {
      models: { "Ledger" => { table_name: "ledgers", gem_macros: [ { text: "acts_as_paranoid" } ],
                              macros_unread: [ { name: "acts_as_paranoid", line: 2, text: "acts_as_paranoid" } ] } },
      schema: { tables: { "ledgers" => { columns: [ { name: "deleted_at", type: "datetime" } ] } } }
    }
    cache[:timestamp] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  after { RailsAiContext::Tools::BaseTool.reset_cache! }

  it "names them for the model and for a feature" do
    expect(described_class.call(model: "Ledger").content.first[:text]).to include("`acts_as_paranoid`")
    expect(described_class.call(feature: "ledger").content.first[:text]).to include("**Macros:** `acts_as_paranoid`")
  end
end
