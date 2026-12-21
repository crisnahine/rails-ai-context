# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ActionPresence do
  def chain_for(files)
    Dir.mktmpdir do |root|
      files.each do |relative, body|
        FileUtils.mkdir_p(File.dirname(File.join(root, relative)))
        File.write(File.join(root, relative), body)
      end
      source = File.read(File.join(root, "app/controllers/orders_controller.rb"))
      chain = described_class.read(root, "OrdersController", source, prefix: "orders")
      yield chain, root
    end
  end

  describe ".runtime_builders" do
    it "names a computed define_method and a string eval in the class body, outside any def and any nested class" do
      source = <<~RUBY
        module Admin
          class MetaController < ApplicationController
            %w[alpha beta].each { |a| define_method(a) { head :ok } }
            define_method(:literal) { head :ok }
            class_eval "def gamma; end"
            class_eval { def delta; end }
            def later
              define_method(name) { }
            end
            class Inner
              define_method(name) { }
            end
          end
        end
      RUBY

      expect(described_class.runtime_builders(source, "Admin::MetaController")).to eq([ "`define_method` (line 3)", "`class_eval` (line 5)" ])
      expect(described_class.runtime_builders(source, "MetaController")).to eq([])
      expect(described_class.runtime_builders("class PlainController < ApplicationController\n  def index; end\nend\n", "PlainController")).to eq([])
    end
  end

  let(:app_base) { { "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\n  def ping; end\nend\n" } }

  it "reads the controller, its ancestors and the modules they include" do
    files = app_base.merge(
      "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include Managing\n  def index; end\n  private\n  def secret; end\nend\n",
      "app/controllers/concerns/managing.rb" => "module Managing\n  def managed?; end\nend\n"
    )
    chain_for(files) do |chain|
      expect(chain.names).to include("index", "ping", "managed?")
      expect(chain.defines?("secret")).to be false
      expect(chain.defs.keys).to include(:index, :secret, :ping)
      expect(chain.unread).to eq([])
      expect(chain.prefixes).to eq(%w[orders application])
    end
  end

  it "lists the sources in Ruby's ancestors order: prepends, the class, later includes first, then the superclass" do
    files = app_base.merge(
      "app/controllers/orders_controller.rb" =>
        "class OrdersController < ApplicationController\n  include Early\n  prepend Front\n  include Late\nend\n",
      "app/controllers/concerns/early.rb" => "module Early\n  include Deep\nend\n",
      "app/controllers/concerns/deep.rb" => "module Deep\nend\n",
      "app/controllers/concerns/late.rb" => "module Late\nend\n",
      "app/controllers/concerns/front.rb" => "module Front\nend\n"
    )
    chain_for(files) do |chain|
      names = chain.ancestors.map { |source, owner| owner || source[/module (\w+)/, 1] }
      expect(names).to eq(%w[Front OrdersController Late Early Deep ApplicationController])
    end
  end

  it "lists a module mixed in twice where Ruby's own ancestors put it" do
    files = app_base.merge(
      "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\n  include Shared\nend\n",
      "app/controllers/orders_controller.rb" =>
        "class OrdersController < ApplicationController\n  include Inner\n  include Outer\n  include Shared\n  prepend Shared\nend\n",
      "app/controllers/concerns/shared.rb" => "module Shared\nend\n",
      "app/controllers/concerns/inner.rb" => "module Inner\nend\n",
      "app/controllers/concerns/outer.rb" => "module Outer\n  include Inner\nend\n"
    )
    shared = Module.new
    inner = Module.new
    outer = Module.new.tap { |mod| mod.include(inner) }
    base = Class.new.tap { |klass| klass.include(shared) }
    orders = Class.new(base).tap { |klass| [ inner, outer, shared ].each { |mod| klass.include(mod) } }.tap { |klass| klass.prepend(shared) }
    known = { shared => "Shared", inner => "Inner", outer => "Outer", base => "ApplicationController", orders => "OrdersController" }
    chain_for(files) do |chain|
      names = chain.ancestors.map { |source, owner| owner || source[/module (\w+)/, 1] }
      expect(names).to eq(orders.ancestors.filter_map { |mod| known[mod] })
    end
  end

  it "reads a controller of the engine an app's test/dummy runs inside, and finds its templates" do
    Dir.mktmpdir do |engine|
      dummy = File.join(engine, "test", "dummy")
      FileUtils.mkdir_p([ File.join(engine, "app/controllers/shop"), File.join(engine, "app/views/shop/widgets"), dummy ])
      File.write(File.join(engine, "app/controllers/shop/widgets_controller.rb"), "class Shop::WidgetsController < ActionController::Base\n  def index; end\nend\n")
      File.write(File.join(engine, "app/views/shop/widgets/show.html.erb"), "")
      allow(RailsAiContext::PathResolver).to receive(:enclosing_engine_roots).and_return([ engine ])
      controllers = { "Shop::WidgetsController" => { file: "../../app/controllers/shop/widgets_controller.rb" } }

      lookup = described_class.lookup(dummy, controllers)
      chain = described_class.read(dummy, "Shop::WidgetsController", lookup.call("Shop::WidgetsController"), prefix: "shop/widgets", lookup: lookup)

      expect(chain.defines?("index")).to be true
      expect(described_class.template?(dummy, chain, "show")).to be true
    end
  end

  it "follows a compact controller's bare superclass to the top-level class" do
    Dir.mktmpdir do |root|
      {
        "app/controllers/base_controller.rb" => "class BaseController < ActionController::Base\n  def web_only; end\nend\n",
        "app/controllers/api/base_controller.rb" => "module Api\n  class BaseController < ActionController::Base\n    def token_only; end\n  end\nend\n",
        "app/controllers/api/users_controller.rb" => "class Api::UsersController < BaseController\nend\n"
      }.each do |relative, body|
        FileUtils.mkdir_p(File.dirname(File.join(root, relative)))
        File.write(File.join(root, relative), body)
      end
      source = File.read(File.join(root, "app/controllers/api/users_controller.rb"))
      chain = described_class.read(root, "Api::UsersController", source, prefix: "api/users")

      expect(chain.defines?("web_only")).to be true
      expect(chain.defines?("token_only")).to be false
    end
  end

  it "counts what an extended module's class macro builds with define_method" do
    files = app_base.merge(
      "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  extend Listing\n  listing_for :orders\nend\n",
      "app/controllers/concerns/listing.rb" => "module Listing\n  def listing_for(name)\n    define_method(:reorder) { head :ok }\n  end\nend\n"
    )
    chain_for(files) { |chain| expect(chain.defines?("reorder")).to be true }
  end

  it "names an ancestor or included module no app source holds as unread" do
    files = {
      "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include Pagy::Backend\nend\n",
      "app/controllers/application_controller.rb" => "class ApplicationController < Shop::BaseController\nend\n"
    }
    chain_for(files) do |chain|
      expect(chain.unread).to eq(%w[Pagy::Backend Shop::BaseController])
      expect(chain.ancestors.map { |source, owner| source ? owner : "unread #{owner}" })
        .to eq([ "OrdersController", "unread Pagy::Backend", "ApplicationController", "unread Shop::BaseController" ])
    end
  end

  it "finds a template at the controller's prefix or an ancestor's" do
    files = app_base.merge("app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\nend\n",
                           "app/views/application/show.html.erb" => "")
    chain_for(files) do |chain, root|
      expect(described_class.template?(root, chain, "show")).to be true
      expect(described_class.template?(root, chain, "edit")).to be false
    end
  end

  # Ruby lists from_top: each include is resolved at its own line, before `include A` makes A::X reachable.
  context "with a module the chain includes above one that nests a homonym" do
    let(:homonyms) do
      app_base.merge("app/controllers/concerns/x.rb" => "module X\n  def from_top; end\nend\n",
                     "app/controllers/concerns/a.rb" => "module A\n  module X\n    def from_a; end\n  end\nend\n")
    end

    it "reads the class's own include at its line" do
      files = homonyms.merge("app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include X\n  include A\nend\n")
      chain_for(files) { |chain| expect(chain.names.grep(/\Afrom_/)).to eq([ "from_top" ]) }
    end

    it "reads an included module's own include at its line" do
      files = homonyms.merge("app/controllers/concerns/outer.rb" => "module Outer\n  include X\n  include A\nend\n",
                             "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include Outer\nend\n")
      chain_for(files) { |chain| expect(chain.names.grep(/\Afrom_/)).to eq([ "from_top" ]) }
    end

    it "reads the include of a module nested in its outer's file at its line in that file" do
      files = homonyms.merge("app/controllers/concerns/shop.rb" => "module Shop\n  module Tools\n    include X\n    include A\n  end\nend\n",
                             "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include Shop::Tools\nend\n")
      chain_for(files) { |chain| expect(chain.names.grep(/\Afrom_/)).to eq([ "from_top" ]) }
    end

    it "counts a nested module's lines from its file, so an include below another sees it" do
      files = homonyms.merge("app/controllers/concerns/shop.rb" => "module Shop\n  module Tools\n    include A\n    include X\n  end\nend\n",
                             "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  include Shop::Tools\nend\n")
      chain_for(files) { |chain| expect(chain.names.grep(/\Afrom_/)).to eq([ "from_a" ]) }
    end
  end

  it "counts an action a delegation defines" do
    files = app_base.merge(
      "app/controllers/orders_controller.rb" => "class OrdersController < ApplicationController\n  extend Forwardable\n  def_delegators :@service, :run, :stop\n  delegate :ship, to: :@service\n  def index; end\nend\n"
    )
    chain_for(files) { |chain| expect(%w[run stop ship].map { |name| chain.defines?(name) }).to eq([ true, true, true ]) }
  end
end
