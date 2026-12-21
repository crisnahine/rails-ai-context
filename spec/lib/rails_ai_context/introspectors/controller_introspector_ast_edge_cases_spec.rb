# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ControllerIntrospector, "AST edge cases" do
  let(:introspector) { described_class.new(Rails.application) }

  # The formats a controller lists of its own, as both tiers read them.
  def own_formats(source)
    introspector.send(:own_class_declarations, "Controller", source, introspector.send(:class_body_walk, source))[:respond_to_formats]
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 1: Inline before_action block (no symbol arg)
  # A block the app wrote has no method name, so it is named by its
  # line, beside the symbol filter that follows it.
  # ────────────────────────────────────────────────────────────
  describe "inline before_action block" do
    let(:fixture) { File.join(Rails.root, "app/controllers/inline_block_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class InlineBlockController < ApplicationController
          before_action { redirect_to root_path unless current_user }
          before_action :set_locale

          def index
            render plain: "ok"
          end

          private

          def set_locale
            I18n.locale = :en
          end
        end
      RUBY
    end

    # A loaded controller stays in ActionController::Base.descendants,
    # and so in every later booted payload, until its constant is gone
    # and it is collected.
    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :InlineBlockController) if defined?(InlineBlockController)
      GC.start
    end

    it "names the inline block filter by its line and captures the symbol filter" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["InlineBlockController"]
      filters = ctrl[:filters]

      names = filters.map { |f| f[:name] }
      expect(names).to eq([ "block (line 2)", "set_locale" ])
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 2: Multi-line before_action declaration
  # ────────────────────────────────────────────────────────────
  describe "multi-line before_action" do
    let(:fixture) { File.join(Rails.root, "app/controllers/multiline_filter_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class MultilineFilterController < ApplicationController
          before_action :authenticate_user!,
                        only: [:create, :update, :destroy]

          def index
            render plain: "ok"
          end

          def create
            render plain: "created"
          end

          def update
            render plain: "updated"
          end

          def destroy
            render plain: "destroyed"
          end

          private

          def authenticate_user!
            true
          end
        end
      RUBY
    end

    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :MultilineFilterController) if defined?(MultilineFilterController)
      GC.start
    end

    it "extracts the filter with its only constraint across lines" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["MultilineFilterController"]
      filters = ctrl[:filters]
      auth_filter = filters.find { |f| f[:name] == "authenticate_user!" }
      expect(auth_filter).not_to be_nil
      expect(auth_filter[:kind]).to eq("before")
      expect(auth_filter[:only]).to contain_exactly("create", "update", "destroy")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 3: Multiple permit calls in one controller
  # ────────────────────────────────────────────────────────────
  describe "multiple strong params methods" do
    let(:fixture) { File.join(Rails.root, "app/controllers/multi_params_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class MultiParamsController < ApplicationController
          def create
            if admin?
              @widget = Widget.new(admin_widget_params)
            else
              @widget = Widget.new(widget_params)
            end
          end

          private

          def widget_params
            params.require(:widget).permit(:name, :color)
          end

          def admin_widget_params
            params.require(:widget).permit(:name, :color, :secret_key, :admin_notes)
          end
        end
      RUBY
    end

    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :MultiParamsController) if defined?(MultiParamsController)
      GC.start
    end

    it "extracts both params methods" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["MultiParamsController"]
      sp = ctrl[:strong_params]
      expect(sp.size).to eq(2)
      names = sp.map { |p| p[:name] }
      expect(names).to contain_exactly("widget_params", "admin_widget_params")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 4: Namespaced constants in rescue_from
  # ────────────────────────────────────────────────────────────
  describe "namespaced rescue_from constants" do
    let(:fixture) { File.join(Rails.root, "app/controllers/namespaced_rescue_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class NamespacedRescueController < ApplicationController
          rescue_from ActiveRecord::RecordNotFound, with: :not_found
          rescue_from ActiveRecord::RecordInvalid, ActionController::ParameterMissing, with: :bad_request

          def index
            render plain: "ok"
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

    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :NamespacedRescueController) if defined?(NamespacedRescueController)
      GC.start
    end

    it "extracts fully qualified constant names" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["NamespacedRescueController"]
      rescue_entries = ctrl[:rescue_from]
      exceptions = rescue_entries.map { |r| r[:exception] }
      expect(exceptions).to include("ActiveRecord::RecordNotFound")
      expect(exceptions).to include("ActiveRecord::RecordInvalid")
      expect(exceptions).to include("ActionController::ParameterMissing")
    end

    it "preserves the handler for each exception" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["NamespacedRescueController"]
      rescue_entries = ctrl[:rescue_from]

      not_found = rescue_entries.find { |r| r[:exception] == "ActiveRecord::RecordNotFound" }
      expect(not_found[:handler]).to eq("not_found")

      bad_req = rescue_entries.find { |r| r[:exception] == "ActiveRecord::RecordInvalid" }
      expect(bad_req[:handler]).to eq("bad_request")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 5: Controller with no actions (empty body)
  # ────────────────────────────────────────────────────────────
  describe "controller with no actions" do
    let(:fixture) { File.join(Rails.root, "app/controllers/empty_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class EmptyController < ApplicationController
        end
      RUBY
    end

    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :EmptyController) if defined?(EmptyController)
      GC.start
    end

    it "returns an empty actions array" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["EmptyController"]
      expect(ctrl[:actions]).to eq([])
    end

    it "returns empty strong_params" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["EmptyController"]
      expect(ctrl[:strong_params]).to eq([])
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 6: Controller inheriting from API controller
  # ────────────────────────────────────────────────────────────
  describe "API-inheriting controller" do
    let(:fixture) { File.join(Rails.root, "app/controllers/api/v2/things_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        module Api
          module V2
            class ThingsController < ActionController::API
              def index
                render json: []
              end
            end
          end
        end
      RUBY
    end

    after do
      FileUtils.rm_f(fixture)
      Api.send(:remove_const, :V2) if defined?(Api::V2)
      GC.start
    end

    it "detects api_controller as true" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["Api::V2::ThingsController"]
      expect(ctrl[:api_controller]).to be true
    end

    it "extracts parent_class containing API" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["Api::V2::ThingsController"]
      expect(ctrl[:parent_class]).to include("API")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 7: skip_before_action in source fallback
  # skip_before_action is in ControllerFilters::MACROS, so the
  # source reading reports the filter it skips.
  # ────────────────────────────────────────────────────────────
  describe "skip_before_action in source-only parsing" do
    it "includes skip_before_action in source-based filter extraction" do
      source = <<~RUBY
        class SkipController < ApplicationController
          skip_before_action :verify_authenticity_token, only: [:api_create]
          before_action :set_thing

          def index
            render plain: "ok"
          end

          def api_create
            render plain: "ok"
          end

          private

          def set_thing
            true
          end
        end
      RUBY
      filters = introspector.send(:extract_filters_from_source, source)
      names = filters.map { |f| f[:name] }
      expect(names).to include("verify_authenticity_token")
      expect(names).to include("set_thing")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 8: protect_from_forgery (not in ControllerFilters::MACROS)
  # protect_from_forgery is not in ControllerFilters::MACROS, so its own
  # name is never listed as a filter.
  # ────────────────────────────────────────────────────────────
  describe "protect_from_forgery" do
    it "does not extract protect_from_forgery as a filter" do
      source = <<~RUBY
        class SecureController < ApplicationController
          protect_from_forgery with: :exception
          before_action :authenticate

          def index
            render plain: "ok"
          end

          private

          def authenticate
            true
          end
        end
      RUBY
      filters = introspector.send(:extract_filters_from_source, source)
      names = filters.map { |f| f[:name] }
      expect(names).not_to include("protect_from_forgery")
      expect(names).to include("authenticate")
    end
  end

  describe "a permitted key written as a quoted symbol" do
    it "names it by the symbol it builds, not by its source text" do
      source = <<~'RUBY'
        class QuotedController < ApplicationController
          private

          def quoted_params
            params.require(:thing).permit(:"line\tone", :"sub key" => [ :"deep\tone" ])
          end
        end
      RUBY
      entry = introspector.send(:extract_strong_params, source).first

      expect(entry[:permits]).to include("line\tone")
      expect(entry[:nested]).to eq({ "sub key" => [ "deep\tone" ] })
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 9: Strong params - params.permit without require
  # ────────────────────────────────────────────────────────────
  describe "params.permit without require" do
    it "extracts permits without a requires key" do
      source = <<~RUBY
        class SearchController < ApplicationController
          def index
            render plain: "ok"
          end

          private

          def search_params
            params.permit(:query, :page, :per_page)
          end
        end
      RUBY
      sp = introspector.send(:extract_strong_params, source)
      expect(sp.size).to eq(1)
      entry = sp.first
      expect(entry[:name]).to eq("search_params")
      expect(entry[:permits]).to contain_exactly("query", "page", "per_page")
      expect(entry).not_to have_key(:requires)
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 10: params.permit! (unrestricted)
  # ────────────────────────────────────────────────────────────
  describe "params.permit! unrestricted" do
    it "flags unrestricted params" do
      source = <<~RUBY
        class DangerController < ApplicationController
          def index
            render plain: "ok"
          end

          private

          def danger_params
            params.permit!
          end
        end
      RUBY
      sp = introspector.send(:extract_strong_params, source)
      expect(sp.size).to eq(1)
      entry = sp.first
      expect(entry[:name]).to eq("danger_params")
      expect(entry[:unrestricted]).to be true
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 11: respond_to with conditional format blocks
  # ────────────────────────────────────────────────────────────
  describe "respond_to with conditional format inside if/else" do
    it "extracts all format types regardless of nesting" do
      source = <<~RUBY
        class ConditionalFormatController < ApplicationController
          def show
            respond_to do |format|
              if @widget.published?
                format.html
                format.pdf { render_pdf }
              else
                format.html { render :draft }
              end
              format.json { render json: @widget }
            end
          end
        end
      RUBY
      formats = own_formats(source)
      expect(formats).to contain_exactly("html", "json", "pdf")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 12: respond_to outside of a respond_to block
  # format.X calls outside respond_to should NOT be captured.
  # ────────────────────────────────────────────────────────────
  describe "format calls outside respond_to blocks" do
    it "does not capture format calls outside respond_to" do
      source = <<~RUBY
        class StrayFormatController < ApplicationController
          def index
            format.csv { send_csv }
          end

          def show
            respond_to do |format|
              format.html
              format.json
            end
          end
        end
      RUBY
      formats = own_formats(source)
      # Only formats inside respond_to blocks count, so csv should NOT appear.
      expect(formats).to contain_exactly("html", "json")
    end
  end

  describe "the responders gem's class-level respond_to" do
    it "reads the formats a bare respond_to declares in the class body" do
      source = <<~RUBY
        class WidgetsController < ApplicationController
          respond_to :json
          respond_to :html, :xml, only: :index

          def index
            respond_with([])
          end
        end
      RUBY
      formats = own_formats(source)
      expect(formats).to eq(%w[html json xml])
    end

    it "ignores respond_to? and a respond_to with a receiver" do
      source = <<~RUBY
        class OddController < ApplicationController
          def index
            obj.respond_to(:csv)
            respond_to?(:pdf)
          end
        end
      RUBY
      expect(own_formats(source)).to eq([])
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 13: rescue_from with no handler (block form)
  # ────────────────────────────────────────────────────────────
  describe "rescue_from with block instead of with:" do
    let(:fixture) { File.join(Rails.root, "app/controllers/block_rescue_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(fixture))
      File.write(fixture, <<~RUBY)
        class BlockRescueController < ApplicationController
          rescue_from ActiveRecord::RecordNotFound do |e|
            render plain: "not found", status: 404
          end

          def show
            render plain: "ok"
          end
        end
      RUBY
    end

    after do
      FileUtils.rm_f(fixture)
      Object.send(:remove_const, :BlockRescueController) if defined?(BlockRescueController)
      GC.start
    end

    it "extracts the exception class with nil handler" do
      load fixture
      result = introspector.call
      ctrl = result[:controllers]["BlockRescueController"]
      rescue_entries = ctrl[:rescue_from]
      expect(rescue_entries.size).to eq(1)
      expect(rescue_entries.first[:exception]).to eq("ActiveRecord::RecordNotFound")
      expect(rescue_entries.first).not_to have_key(:handler)
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 14: Actions after private method that includes
  # underscore-prefixed methods (should be excluded)
  # ────────────────────────────────────────────────────────────
  describe "underscore-prefixed methods excluded from actions" do
    it "excludes methods starting with underscore" do
      source = <<~RUBY
        class UnderscoreController < ApplicationController
          def index
            render plain: "ok"
          end

          def _callback
            true
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::ActionResolver
        .actions_from_source(source, class_name: "UnderscoreController")
      expect(actions).to include("index")
      expect(actions).not_to include("_callback")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 15: Turbo stream actions detection in multiple methods
  # ────────────────────────────────────────────────────────────
  describe "turbo_stream in multiple actions" do
    it "captures all actions that use format.turbo_stream" do
      source = <<~RUBY
        class TurboController < ApplicationController
          def create
            respond_to do |format|
              format.html
              format.turbo_stream
            end
          end

          def update
            respond_to do |format|
              format.turbo_stream
            end
          end

          def destroy
            respond_to do |format|
              format.html { redirect_to root_path }
            end
          end
        end
      RUBY
      turbo_actions = introspector.send(:extract_turbo_stream_actions, source, %w[create update destroy])
      expect(turbo_actions).to contain_exactly("create", "update")
    end

    it "reads the formats of a respond_to block whose parameter is not named format" do
      source = <<~RUBY
        class FeedController < ApplicationController
          def show
            respond_to do |f|
              f.json { render json: [] }
              f.turbo_stream
            end
          end

          def index
            f = Feed.new
            respond_to do |format|
              format.html
              f.turbo_stream
            end
          end
        end
      RUBY
      expect(own_formats(source)).to contain_exactly("json", "turbo_stream", "html")
      expect(introspector.send(:extract_turbo_stream_actions, source, %w[show index])).to eq([ "show" ])
    end

    it "reads the formats of a respond_to block that names its parameter _1 or it" do
      source = <<~RUBY
        class FeedController < ApplicationController
          def show
            respond_to { _1.json { render json: [] } }
          end

          def create
            respond_to do
              it.html { redirect_to root_path }
              it.turbo_stream
            end
          end
        end
      RUBY
      expect(own_formats(source)).to contain_exactly("json", "html", "turbo_stream")
      expect(introspector.send(:extract_turbo_stream_actions, source, %w[show create])).to eq([ "create" ])
    end

    it "keeps the other actions' formats beside a respond_to given a block argument" do
      source = <<~RUBY
        class FeedController < ApplicationController
          HANDLER = proc { |format| format.html }

          def index
            respond_to(&HANDLER)
          end

          def create
            respond_to do |format|
              format.html { redirect_to root_path }
              format.json { render json: {} }
            end
          end
        end
      RUBY
      expect(own_formats(source)).to contain_exactly("html", "json")
    end

    it "leaves out a private helper that calls format.turbo_stream" do
      source = <<~RUBY
        class TurboHelperController < ApplicationController
          def create
            stream_reply
          end

          private

          def stream_reply
            respond_to { |format| format.turbo_stream }
          end
        end
      RUBY
      actions = RailsAiContext::Introspectors::ActionResolver.actions_from_source(source, class_name: "TurboHelperController")
      expect(actions).to eq([ "create" ])
      expect(introspector.send(:extract_turbo_stream_actions, source, actions)).to be_empty
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 16: Strong params - complex nested with arrays
  # ────────────────────────────────────────────────────────────
  describe "strong params with arrays and nested" do
    it "handles tags: [] as an array param, images: [:url, :caption] as nested" do
      source = <<~RUBY
        class ComplexParamsController < ApplicationController
          private

          def complex_params
            params.require(:post).permit(:title, tags: [], images: [:url, :caption])
          end
        end
      RUBY
      sp = introspector.send(:extract_strong_params, source)
      expect(sp.size).to eq(1)
      entry = sp.first
      expect(entry[:name]).to eq("complex_params")
      expect(entry[:requires]).to eq("post")
      expect(entry[:permits]).to eq([ "title" ])
      expect(entry[:arrays]).to eq([ "tags" ])
      expect(entry[:nested]).to eq({ "images" => [ "url", "caption" ] })
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 17: Concerns extracted from source (no class loaded)
  # ────────────────────────────────────────────────────────────
  describe "concerns from source" do
    it "extracts include statements from source" do
      source = <<~RUBY
        class ConcernController < ApplicationController
          include Authenticatable
          include Admin::Trackable

          def index
            render plain: "ok"
          end
        end
      RUBY
      concerns = introspector.send(:extract_concerns_from_source, source)
      expect(concerns).to include("Authenticatable")
      expect(concerns).to include("Admin::Trackable")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 18: filter kind normalization
  # prepend_before_action should produce kind "before", not
  # "prepend_before".
  # ────────────────────────────────────────────────────────────
  describe "filter kind normalization" do
    it "normalizes prepend_before_action to kind 'before'" do
      source = <<~RUBY
        class PrependController < ApplicationController
          prepend_before_action :early_check
          append_after_action :late_check

          def index
            render plain: "ok"
          end

          private

          def early_check
            true
          end

          def late_check
            true
          end
        end
      RUBY
      filters = introspector.send(:extract_filters_from_source, source)
      early = filters.find { |f| f[:name] == "early_check" }
      late = filters.find { |f| f[:name] == "late_check" }

      expect(early[:kind]).to eq("before")
      expect(late[:kind]).to eq("after")
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 19: rate_limit options read from the macro's argument
  # nodes, beside the source text of its arguments
  # ────────────────────────────────────────────────────────────
  describe "rate_limit output format" do
    it "reads the options from the macro's argument nodes" do
      source = <<~RUBY
        class RateController < ApplicationController
          rate_limit to: 5,
                     within: 1.minute,
                     only: %i[create update]
        end
      RUBY

      expect(introspector.send(:extract_rate_limits, source))
        .to eq([ { text: "to: 5, within: 1.minute, only: [:create, :update]", to: 5, within: "1.minute", only: %w[create update] } ])
    end

    it "reads a single-symbol only: constraint" do
      source = "class C < ApplicationController; rate_limit to: 1, within: 1.hour, only: :create; end"

      expect(introspector.send(:extract_rate_limits, source).first[:only]).to eq([ "create" ])
    end
  end

  describe "rate_limit on a line a def shares" do
    it "is still the class body's" do
      source = "class C < ApplicationController; def create; end; rate_limit to: 1, within: 1.hour; end"

      expect(introspector.send(:extract_rate_limits, source).map { |r| r[:to] }).to eq([ 1 ])
    end
  end

  describe "action_name filter conditions" do
    it "names the action its condition compares against" do
      source = <<~RUBY
        class GuardedController < ApplicationController
          before_action :verify_captcha, if: -> { action_name == "create" }
        end
      RUBY

      filter = introspector.send(:extract_filters_from_source, source).first
      expect(filter[:if]).to eq('action_name == "create"')
    end

    it "does not invent an only: constraint the source never stated" do
      source = <<~RUBY
        class GuardedController < ApplicationController
          before_action :verify_captcha, if: -> { action_name == "create" }
        end
      RUBY

      filter = introspector.send(:extract_filters_from_source, source).first
      expect(filter).not_to have_key(:only)
    end

    it "names no action for a comparison with a symbol, which never matches the String action_name" do
      source = <<~RUBY
        class GuardedController < ApplicationController
          before_action :verify_captcha, if: -> { action_name == :create }
        end
      RUBY

      filter = introspector.send(:extract_filters_from_source, source).first
      expect(filter[:if]).to eq("-> { action_name == :create }")
    end

    it "keeps a condition it cannot name as the line the file wrote" do
      source = <<~RUBY
        class GuardedController < ApplicationController
          before_action :verify_captcha, if: -> { current_user.suspicious? }
        end
      RUBY

      filter = introspector.send(:extract_filters_from_source, source).first
      expect(filter[:if]).to eq("-> { current_user.suspicious? }")
    end

    it "keeps a symbol condition readable" do
      source = <<~RUBY
        class GuardedController < ApplicationController
          before_action :verify_captcha, if: :signed_in?
        end
      RUBY

      filter = introspector.send(:extract_filters_from_source, source).first
      expect(filter[:if]).to eq(:signed_in?)
    end
  end

  # ────────────────────────────────────────────────────────────
  # Edge case 20: parent class extraction from AST
  # ────────────────────────────────────────────────────────────
  describe "parent class from AST" do
    it "extracts namespaced parent class" do
      source = <<~RUBY
        class Api::V1::WidgetsController < Api::V1::BaseController
          def index
            render json: []
          end
        end
      RUBY
      parent = introspector.send(:parent_declaration, source, "Api::V1::WidgetsController")
      expect(parent.superclass).to eq("Api::V1::BaseController")
    end

    it "finds no declaration for a class with no superclass" do
      source = <<~RUBY
        class OrphanController
          def index
            render plain: "ok"
          end
        end
      RUBY
      expect(introspector.send(:parent_declaration, source, "OrphanController")).to be_nil
    end

    it "answers with the superclass of the class the file is named for" do
      source = <<~RUBY
        class WidgetSerializer < BaseSerializer
        end

        class WidgetsController < ApplicationController
        end
      RUBY
      expect(introspector.send(:parent_declaration, source, "WidgetsController").superclass).to eq("ApplicationController")
    end

    it "falls back to another class in the file when its own names no superclass" do
      source = <<~RUBY
        class WidgetsController
        end

        class LegacyWidgetsController < ApplicationController
        end
      RUBY
      expect(introspector.send(:parent_declaration, source, "WidgetsController").superclass).to eq("ApplicationController")
    end
  end

  describe "rescue_from arguments that are not constants" do
    it "reports a computed exception argument by its source text" do
      source = <<~RUBY
        class WidgetsController < ApplicationController
          rescue_from errors.first, with: :handle
        end
      RUBY
      expect(introspector.send(:extract_rescue_from, source))
        .to eq([ { exception: "errors.first", handler: "handle" } ])
    end
  end
end
