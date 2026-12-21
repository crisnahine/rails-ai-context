# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe RailsAiContext::Introspectors::Listeners::RoutesDslListener do
  def routes_for(source)
    listener = described_class.new
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
    listener.results
  end

  def route_records(source)
    routes_for(source).select { |r| r[:type] == :route }
  end

  it "expands plural resources into the seven RESTful actions plus PUT" do
    records = route_records('Rails.application.routes.draw do
      resources :posts
    end')
    expect(records.map { |r| [ r[:verb], r[:path], r[:action] ] }).to contain_exactly(
      [ "GET", "/posts", "index" ],
      [ "POST", "/posts", "create" ],
      [ "GET", "/posts/new", "new" ],
      [ "GET", "/posts/:id/edit", "edit" ],
      [ "GET", "/posts/:id", "show" ],
      [ "PATCH", "/posts/:id", "update" ],
      [ "PUT", "/posts/:id", "update" ],
      [ "DELETE", "/posts/:id", "destroy" ]
    )
    expect(records).to all(include(controller: "posts", restful: true))
  end

  # Rails draws a scope inside a resource whose outer scope and own `as:` are both empty.
  it "reads a scope inside a resource named with empty as: options" do
    records = route_records('Rails.application.routes.draw do
      scope as: "" do
        resources :posts, as: "" do
          scope "x" do
            get "y", to: "a#b"
          end
        end
      end
    end')
    expect(records.map { |r| [ r[:verb], r[:path], r[:action] ] }).to include(
      [ "GET", "/x/posts/:_id/y", "b" ], [ "GET", "/posts", "index" ], [ "GET", "/posts/new", "new" ], [ "DELETE", "/posts/:id", "destroy" ]
    )
  end

  # The names RouteSet#draw gives on Rails 7.0 to 8.1: a scope joins an empty name with "_", a route drops empty parts.
  describe "route names under an empty as: or shallow_prefix:" do
    def names(source)
      route_records("Rails.application.routes.draw do\n#{source}\nend").filter_map { |r| [ r[:verb], r[:path], r[:name] ] if r[:name] }
    end

    it "names a resource's routes and its member, collection and new routes without the empty name, each name once" do
      expect(names(<<~RUBY)).to contain_exactly(
        resources :posts, as: "" do
          member { get :preview }
          collection { get :search }
          get :draft, on: :new
          get :peek, on: :member
        end
        resource :profile, as: "" do
          get :export
        end
      RUBY
        [ "GET", "/posts/:id/preview", "preview" ], [ "GET", "/posts/search", "search__index" ], [ "GET", "/posts/new/draft", "draft_new" ],
        [ "GET", "/posts/:id/peek", "peek" ], [ "GET", "/posts", "_index" ], [ "GET", "/posts/new", "new" ], [ "GET", "/posts/:id/edit", "edit" ],
        [ "GET", "/profile/export", "export" ]
      )
    end

    it "keeps the empty name's underscore in the prefix of the routes nested under it" do
      expect(names(<<~RUBY)).to include([ "GET", "/x/posts/:_id/y", "__y" ])
        scope as: "" do
          resources :posts, as: "" do
            scope "x" do
              get "y", to: "a#b"
            end
          end
        end
      RUBY
      shallow = names('resources :articles, shallow: true, shallow_prefix: "" do resources :comments end')
      expect(shallow).to include([ "GET", "/articles/:article_id/comments", "_article_comments" ], [ "GET", "/comments/:id", "comment" ],
                                 [ "GET", "/articles/:article_id/comments/new", "new__article_comment" ])
      expect(names('resources :posts do scope as: "" do get "foo" end end')).to include([ "GET", "/posts/:post_id/foo", "_post_foo" ])
    end

    it "joins a resource's own shallow_prefix: nil onto the outer prefix with its underscore" do
      expect(names('namespace :o do resources :items, shallow_prefix: nil, shallow: true do resources :parts end end')).to include(
        [ "GET", "/o/items/:id", "o__item" ], [ "GET", "/o/parts/:id", "o__part" ], [ "GET", "/o/items", "o_items" ]
      )
      expect(names('namespace :o do resources :items, shallow_prefix: nil do resources :parts, shallow: true end end')).to include(
        [ "GET", "/o/items/:id", "o_item" ], [ "GET", "/o/parts/:id", "o__part" ]
      )
      expect(names('resources :items, shallow_prefix: nil, shallow: true do resources :parts end')).to include([ "GET", "/parts/:id", "part" ])
    end

    it "lets a member route named with an empty as: take the resource's own name" do
      expect(names(<<~RUBY)).to include([ "GET", "/posts/:id/preview", "post" ], [ "GET", "/posts/search", "posts" ])
        resources :posts do
          get :preview, on: :member, as: ""
          collection { get :search, as: "" }
        end
      RUBY
    end
  end

  # Rails' Resource#default_actions: an api_only route set draws no new or
  # edit, so an API app's static answer listed helpers that do not exist.
  describe "an api_only app" do
    def api_routes(source)
      listener = described_class.new(api_only: true)
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      listener.results.select { |r| r[:type] == :route }.map { |r| [ r[:verb], r[:path], r[:action] ] }
    end

    it "draws no new or edit for a resource, plural or singular" do
      routes = api_routes(<<~RUBY)
        Rails.application.routes.draw do
          resources :accounts
          resource :profile
        end
      RUBY

      expect(routes.map(&:last).uniq).to contain_exactly("index", "create", "show", "update", "destroy")
      expect(routes.map { |r| r[1] }).not_to include("/accounts/new", "/accounts/:id/edit", "/profile/new", "/profile/edit")
    end

    it "draws new or edit when only: asks for it, and except: works on the API defaults" do
      routes = api_routes(<<~RUBY)
        Rails.application.routes.draw do
          resources :drafts, only: %i[new edit]
          resources :notes, except: :destroy
        end
      RUBY

      expect(routes).to include([ "GET", "/drafts/new", "new" ], [ "GET", "/drafts/:id/edit", "edit" ])
      expect(routes.select { |r| r[1].start_with?("/notes") }.map(&:last).uniq).to contain_exactly("index", "create", "show", "update")
    end

    it "leaves an engine's table alone" do
      routes = api_routes(<<~RUBY)
        Blog::Engine.routes.draw do
          resources :posts
        end
      RUBY

      expect(routes.map(&:last)).to include("new", "edit")
    end
  end

  # Ruby reads `api_v1_gift-cards_redeem_path` as a subtraction, and Rails
  # names that route `api_v1_gift_cards_redeem`.
  it "writes a path-derived name the way Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        namespace :api do
          namespace :v1 do
            post 'gift-cards/redeem' => 'gift_cards#redeem'
          end
        end
      end
    RUBY

    expect(records.map { |r| r[:name] }).to eq([ "api_v1_gift_cards_redeem" ])
  end

  it "names a path with a trailing or doubled slash as Rails does, after cleaning the path" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        post "/webhooks/payments/", to: "pages#hook"
        get "foo//bar", to: "pages#show"
        resources :heroes, only: [] do
          member { get "stats/", action: :stats }
        end
      end
    RUBY

    expect(records.map { |r| r[:name] }).to eq(%w[webhooks_payments foo_bar stats_hero])
  end

  # A path with a character outside [\w\-/] contributes nothing to the name,
  # so a top-level one gets no name at all.
  it "leaves a dotted path out of the name" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        get '/.well-known/oauth-authorization-server' => 'oauth#authorization_server'
        namespace :api do
          get '.well-known/jwks' => 'keys#jwks'
        end
      end
    RUBY

    expect(records.map { |r| r[:name] }).to eq([ nil, "api" ])
  end

  # Mapper#name_for_action returns nil under a parent resource when neither `as:` nor the path names the route.
  it "leaves a resource block's route unnamed when its path holds a dynamic segment, so the default keeps its name" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :users, only: %i[destroy] do
          delete "groups/:group_id" => "users#remove_group"
          get "files/*rest", to: "users#files", as: :files
          resources :posts, only: %i[show] do
            get "tag/:t" => "posts#tag"
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:action], r[:name] ] }).to contain_exactly(
      [ "/users/:user_id/groups/:group_id", "remove_group", nil ],
      [ "/users/:user_id/files/*rest", "files", "user_files" ],
      [ "/users/:user_id/posts/:post_id/tag/:t", "tag", nil ],
      [ "/users/:user_id/posts/:id", "show", "user_post" ],
      [ "/users/:id", "destroy", "user" ]
    )
  end

  it "puts a symbol-named verb route at its path: option, keeping the action's name, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :heroes, only: [] do
          member { get :stats, path: "statistics" }
          collection { get :top, path: "best" }
          get :ex, on: :member, path: "ex2"
        end
        get :plain, path: "pl", to: "a#b"
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name], "#{r[:controller]}##{r[:action]}" ] }).to eq([
      [ "/heroes/:id/statistics", "stats_hero", "heroes#stats" ],
      [ "/heroes/best", "top_heroes", "heroes#top" ],
      [ "/heroes/:id/ex2", "ex_hero", "heroes#ex" ],
      [ "/pl", "plain", "a#b" ]
    ])
  end

  it "counts a symbol-named verb route with a computed path: as a construct it could not expand" do
    results = routes_for(<<~RUBY)
      Rails.application.routes.draw do
        get :stats, path: Config.stats_path, to: "a#b"
      end
    RUBY

    expect(results).to eq([ { type: :dynamic, macro: :get, location: 2 } ])
  end

  # A live RouteSet draws /x, /a, /b, /x, /y and /z from what these constants hold, which only a boot can read:
  # an unreadable target is a construct the walk could not expand, an unreadable controller or action is marked on its route.
  it "counts a verb route whose target is a value it cannot read, and marks a controller or action it cannot read" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        get "x", to: HANDLERS[:x]
        %w[a b].each do |x|
          get x, to: MAP[x]
        end
        get "x", to: HANDLERS.fetch(:x)
        get "y", controller: CTRL, action: "show"
        get "z", controller: "pages", action: Actions::ZED
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? [ r[:path], r[:controller], r[:action] ] : [ r[:macro], r[:location] ] }).to eq(
      [ [ :get, 2 ], [ :get, 4 ], [ :get, 4 ], [ :get, 6 ], [ "/y", "[INFERRED]", "show" ], [ "/z", "pages", "[INFERRED]" ] ]
    )
    expect(results.select { |r| r[:type] == :route }.map { |r| r[:confidence] }).to eq([ "[INFERRED]", "[INFERRED]" ])
  end

  # A live RouteSet draws GET /a to posts#index and GET /r to posts#new from the strings the file assigns,
  # serves /e with the lambda, /u, /v and /w with values only a boot can read, and /x with the Api::V1 app.
  it "reads a route target a constant the file assigns as the value Ruby reads, and counts one it cannot see" do
    results = routes_for(<<~ROUTES)
      TO = "posts#index"
      ROCKET = "posts#new"
      LAM = ->(env) { [200, {}, []] }
      Rails.application.routes.draw do
        get "a", to: TO
        get "r" => ROCKET
        get "e", to: LAM
        get "u", to: UNSEEN
        get "v" => UNSEEN
        get "w" => HANDLERS[:w]
        get "x", to: Api::V1
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? [ r[:path], r[:controller], r[:action] ] : [ r[:macro], r[:location] ] }).to eq(
      [ [ "/a", "posts", "index" ], [ "/r", "posts", "new" ], [ :get, 7 ], [ :get, 8 ], [ :get, 9 ], [ :get, 10 ] ]
    )
  end

  # A live RouteSet draws each to posts#index, from a value only a boot reads.
  it "counts a verb route to a constant holding a call the file does not build as dynamic" do
    results = routes_for(<<~ROUTES)
      TOF = "posts#index".freeze
      TOH = STRS[:a]
      TOE = ENV.fetch("X_TO", "posts#index")
      Rails.application.routes.draw do
        get "a", to: TOF
        get "b" => TOF
        get "c", to: TOH
        get "d" => TOH
        get "e", to: TOE
        get "f" => TOE
      end
    ROUTES

    expect(results.map { |r| [ r[:type], r[:macro] ] }).to eq([ [ :dynamic, :get ] ] * 6)
  end

  # Ruby defines a constant written in a module or class body inside it (Shop::TO), so the draw's bare TO is
  # another constant, which the live draw cannot find.
  it "reads only a constant written outside a class or module body as the one a route names" do
    results = routes_for(<<~ROUTES)
      module Shop
        TO = "posts#index"
      end
      class Widget
        ROCKET = "posts#new"
      end
      Rails.application.routes.draw do
        get "a", to: TO
        get "r" => ROCKET
      end
    ROUTES

    expect(results.map { |r| [ r[:type], r[:macro], r[:location] ] }).to eq([ [ :dynamic, :get, 8 ], [ :dynamic, :get, 9 ] ])
  end

  # A live RouteSet draws a, c, e, f and g to posts#index and b and d to posts#show: Ruby reads each constant
  # through Module.nesting where the route is drawn, then the top level, and a path through the module it names.
  it "reads a route target constant the file writes in a module as Ruby looks the reference up" do
    results = routes_for(<<~ROUTES)
      TOP = "posts#index"
      module Shop
        TOP = "posts#show"
        module Config
          HOME = "posts#index"
        end
      end
      module Cfg; end
      Cfg::HOME = "posts#show"
      module Shop
        Rails.application.routes.draw do
          get "a", to: Config::HOME
          get "b", to: TOP
          get "c", to: ::TOP
          get "d" => Cfg::HOME
        end
      end
      Rails.application.routes.draw do
        get "e", to: Shop::Config::HOME
        get "f", to: TOP
      end
      module Social
        WALL = "posts#index"
        Rails.application.routes.draw do
          get "g", to: WALL
        end
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? [ r[:path], "#{r[:controller]}##{r[:action]}" ] : r[:macro] }).to eq(
      [ [ "/a", "posts#index" ], [ "/b", "posts#show" ], [ "/c", "posts#index" ], [ "/d", "posts#show" ], [ "/e", "posts#index" ],
        [ "/f", "posts#index" ], [ "/g", "posts#index" ] ]
    )
  end

  # A live RouteSet names the redirects, the held-value route and the Rack app route a_q, c_q, e_q and f_q,
  # so the POST drawn at each path after them gets no name.
  it "keeps the name Rails gives a verb route to a redirect, a held value or a Rack app from the route after it" do
    records = route_records(<<~ROUTES)
      Rails.application.routes.draw do
        get "/a/q" => redirect("/b")
        get "/c/q", to: redirect("/d")
        get "/e/q" => HANDLERS[:x]
        get "/f/q", to: HealthCheck
        post "/a/q" => "x#create"
        post "/c/q" => "x#create"
        post "/e/q" => "x#create"
        post "/f/q" => "x#create"
      end
    ROUTES

    expect(records.map { |r| [ r[:verb], r[:path], r[:name] ] }).to eq(
      [ [ "POST", "/a/q", nil ], [ "POST", "/c/q", nil ], [ "POST", "/e/q", nil ], [ "POST", "/f/q", nil ] ]
    )
  end

  # A live RouteSet names the mounts health_check, sidekiq_web, hc, admin_health_check, post_health_check and cnx, so the
  # route at each name after them gets none; a Builder instance takes no name, so builtx keeps its own.
  it "keeps the name Rails gives a mount from the route after it" do
    records = route_records(<<~ROUTES)
      BUILTX = Rack::Builder.new { run HealthCheck }
      CNX = Class.new { def self.call(env) = [200, {}, []] }
      Rails.application.routes.draw do
        mount HealthCheck, at: "/hc"
        get "health_check", to: "p#s"
        mount Sidekiq::Web => "/sk"
        get "sidekiq_web", to: "p#s"
        mount HealthCheck, at: "/hc2", as: :hc
        get "hc", to: "p#s"
        namespace :admin do
          mount HealthCheck, at: "/hc"
          get "health_check", to: "p#s"
        end
        resources :posts, only: [] do
          mount HealthCheck, at: "/hc"
          get "health_check", to: "p#s"
        end
        mount CNX, at: "/c"
        get "cnx", to: "p#s"
        mount BUILTX, at: "/b"
        get "builtx", to: "p#s"
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq(
      [ [ "/health_check", nil ], [ "/sidekiq_web", nil ], [ "/hc", nil ], [ "/admin/health_check", nil ],
        [ "/posts/:post_id/health_check", nil ], [ "/cnx", nil ], [ "/builtx", "builtx" ] ]
    )
  end

  # A live RouteSet on 7.0 and 8.1 names the mount of a rooted `::Class.new` cn2, as it does a bare one.
  it "keeps the name Rails gives a mount of a class built with a rooted Class.new" do
    records = route_records(<<~ROUTES)
      CN2 = ::Class.new { def self.call(env) = [200, {}, []] }
      Rails.application.routes.draw do
        mount CN2, at: "/c"
        get "cn2", to: "p#s"
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([ [ "/cn2", nil ] ])
  end

  # A live RouteSet on 7.0 and 8.1 names the mount admin_ui, the class Ruby finds for UI inside module Admin.
  it "names a mount by the class Ruby finds through Module.nesting" do
    records = route_records(<<~ROUTES)
      module Admin
        class UI
          def self.call(env) = [200, {}, []]
        end
        Rails.application.routes.draw do
          mount UI, at: "/u"
          get "admin_ui", to: "p#s"
          get "ui", to: "p#t"
        end
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([ [ "/admin_ui", nil ], [ "/ui", "ui" ] ])
  end

  # A live RouteSet on 7.0 and 8.1 draws /a to posts#index: `||=` assigns a constant not yet defined. TB's value is one
  # only Ruby's multiple assignment reads, so /b stays unexpanded.
  it "reads a constant an ||= assigns as its value" do
    results = routes_for(<<~ROUTES)
      TOW ||= "posts#index"
      TA, TB = "posts#show", "posts#show"
      Rails.application.routes.draw do
        get "a", to: TOW
        get "b", to: TB
      end
    ROUTES

    expect(results.map { |r| [ r[:type], r[:path], r[:controller], r[:action] ] }).to eq([ [ :route, "/a", "posts", "index" ], [ :dynamic, nil, nil, nil ] ])
  end

  # A live RouteSet, with PRE = "pre" and NAME = "nm", names the shallow routes pre_c, pre_c and nm_c, and the index nm_posts.
  it "marks a shallow route name a constant prefix or scope name gives it, never falling back to another name" do
    records = route_records(<<~ROUTES)
      Rails.application.routes.draw do
        namespace :api, shallow_prefix: PRE do
          resources :posts, only: [] do
            resources :c, only: :show, shallow: true
          end
        end
        scope shallow_prefix: PRE do
          resources :posts, only: [] do
            resources :c, only: :show, shallow: true
          end
        end
        scope as: NAME do
          resources :posts, only: :index do
            resources :c, only: :show, shallow: true
          end
        end
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq(
      [ [ "/api/c/:id", "[INFERRED]_c" ], [ "/c/:id", "[INFERRED]_c" ], [ "/c/:id", "[INFERRED]_c" ], [ "/posts", "[INFERRED]_posts" ] ]
    )
  end

  # A live RouteSet, with SH = true, draws GET /c/:id three times: whether the children are shallow is what SH holds.
  it "counts a resource or scope whose shallow: is a constant as a construct it could not expand" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        resources :posts, only: [], shallow: SH do
          resources :c, only: :show
        end
        scope shallow: SH do
          resources :posts, only: [] do
            resources :c, only: :show
          end
        end
        resources :posts, only: [] do
          resources :c, only: :show, shallow: SH
        end
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? r[:path] : [ r[:macro], r[:location] ] }).to eq(
      [ [ :resources, 2 ], [ :scope, 5 ], [ :resources, 11 ] ]
    )
  end

  # Rails draws a resource inside a scope of its own shallow_path: and shallow_prefix:; a live RouteSet, with PRE = "pre",
  # draws these paths and names.
  it "reads a resource's own shallow_path: and shallow_prefix: as a scope around it" do
    records = route_records(<<~ROUTES)
      Rails.application.routes.draw do
        resources :posts, only: :show, shallow: true, shallow_path: "sp", shallow_prefix: "x" do
          resources :c, only: [ :index, :show ]
        end
        scope shallow_path: "o" do
          resources :tags, only: [], shallow_path: "sp" do
            resources :d, only: :show, shallow: true
          end
        end
        resources :notes, only: [], shallow_prefix: PRE do
          resources :e, only: :show, shallow: true
        end
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq(
      [ [ "/sp/posts/:post_id/c", "x_post_c_index" ], [ "/sp/c/:id", "x_c" ], [ "/sp/posts/:id", "x_post" ],
        [ "/o/sp/d/:id", "d" ], [ "/e/:id", "[INFERRED]_e" ] ]
    )
  end

  # Rails' scope joins its positional arguments into the path, so `scope nil` adds no segment.
  it "reads scope nil as a scope that adds no path" do
    records = route_records(<<~ROUTES)
      Rails.application.routes.draw do
        scope nil do
          get "x", to: "p#s"
        end
        scope nil, as: "q" do
          get "y", to: "p#s"
        end
      end
    ROUTES

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([ [ "/x", "x" ], [ "/y", "q_y" ] ])
  end

  # A live RouteSet serves each of these paths with the Rack app the value or the helper returns, with no action.
  it "counts the path => value form of a verb route to a held value or a helper's app as a construct it could not expand" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        match "x" => HANDLERS[:x], via: :get
        post "x" => HANDLERS.fetch(:x)
        namespace :a do
          get "x" => APPS[:admin]
        end
        get "x" => helper_app
      end
    ROUTES

    expect(results).to eq(
      [ { type: :dynamic, macro: :match, location: 2 }, { type: :dynamic, macro: :post, location: 3 },
        { type: :dynamic, macro: :get, location: 5 }, { type: :dynamic, macro: :get, location: 7 } ]
    )
  end

  # A live RouteSet, with PRE = "pre", MOD = "admin", VERBS = [:get], NAME = "nm" and PARAM = :slug, draws
  # GET /pre/x, /x (admin/pages), GET /x, /pre/x, /pre, /api/x (admin/pages), /pre/:id, /x named nm_x and /posts/:slug.
  it "reads an option given as a constant as a value it cannot see, never as the constant's name" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        scope path: PRE do
          get "x", to: "pages#show"
        end
        scope module: MOD do
          get "x", to: "pages#show"
        end
        match "x", to: "pages#show", via: VERBS
        scope PRE do
          get "x", to: "pages#show"
        end
        get :x, to: "pages#show", path: PRE
        namespace :api, module: MOD do
          get "x", to: "pages#show"
        end
        resources :posts, only: :show, path: PRE
        scope as: NAME do
          get "x", to: "pages#show"
        end
        resources :posts, only: :show, param: PARAM
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? [ r[:path], r[:name] ] : [ r[:macro], r[:location] ] }).to eq(
      [ [ :scope, 2 ], [ :scope, 5 ], [ :match, 8 ], [ :scope, 9 ], [ :get, 12 ], [ :namespace, 13 ], [ :resources, 16 ],
        [ "/x", "[INFERRED]_x" ], [ "/posts/:[INFERRED]", "post" ] ]
    )
  end

  # A live RouteSet with ON = :member draws /posts/:id/x; with :collection, /posts/x. Only a boot can tell.
  it "counts a route whose on: is a constant as a construct it cannot place" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        resources :posts, only: [] do
          get :x, on: ON
        end
      end
    ROUTES

    expect(results.map { |r| r[:type] == :route ? r[:path] : [ r[:macro], r[:location] ] }).to eq([ [ :get, 3 ] ])
  end

  it "marks a route inferred when a namespace prefixes a controller it could not read" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        namespace :admin do
          resources :posts, only: :index, controller: CTRL
        end
      end
    ROUTES

    expect(results.map { |r| r.values_at(:controller, :confidence) }).to eq([ %w[admin/[INFERRED] [INFERRED]] ])
  end

  it "leaves a mount of a value a constant holds to MountListener, which lists it at its path" do
    results = routes_for(<<~ROUTES)
      Rails.application.routes.draw do
        mount APPS[:a] => "/a"
        mount HANDLERS[:x], at: "/x"
      end
    ROUTES

    expect(results).to be_empty
  end

  it "draws a resource's block, then its concerns, then its own routes, in Rails' order" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        concern :commentable do
          resources :comments, only: :index
        end
        resources :posts, only: [:index, :show], concerns: :commentable do
          get :preview, on: :member
          resources :tags, only: :index
        end
        resource :account, only: [:show, :create], concerns: :commentable do
          get :avatar, on: :member
        end
        resources :photos, only: :show, concerns: :commentable
        resources :posts, only: :show, shallow: true do
          resources :notes, only: [:index, :show]
        end
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:name] ] }).to eq([
      [ "GET", "/posts/:id/preview", "preview_post" ],
      [ "GET", "/posts/:post_id/tags", "post_tags" ],
      [ "GET", "/posts/:post_id/comments", "post_comments" ],
      [ "GET", "/posts", "posts" ],
      [ "GET", "/posts/:id", "post" ],
      [ "GET", "/account/avatar", "avatar_account" ],
      [ "GET", "/account/comments", "account_comments" ],
      [ "GET", "/account", "account" ],
      [ "POST", "/account", nil ],
      [ "GET", "/photos/:photo_id/comments", "photo_comments" ],
      [ "GET", "/photos/:id", "photo" ],
      [ "GET", "/posts/:post_id/notes", "post_notes" ],
      [ "GET", "/notes/:id", "note" ],
      [ "GET", "/posts/:id", nil ]
    ])
  end

  it "draws a singular resource's bare verb as a member, an empty resource path at the root, and a block per name" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resource :profile, only: :show do
          get :avatar
        end
        resources :pages, path: "", only: :show
        namespace :admin do
          resources :users, :groups, only: :index do
            get :export, to: "exports#run"
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:name], "#{r[:controller]}##{r[:action]}" ] }).to eq([
      [ "GET", "/profile/avatar", "avatar_profile", "profiles#avatar" ],
      [ "GET", "/profile", "profile", "profiles#show" ],
      [ "GET", "/:id", "page", "pages#show" ],
      [ "GET", "/admin/users/:user_id/export", "admin_user_export", "admin/exports#run" ],
      [ "GET", "/admin/users", "admin_users", "admin/users#index" ],
      [ "GET", "/admin/groups/:group_id/export", "admin_group_export", "admin/exports#run" ],
      [ "GET", "/admin/groups", "admin_groups", "admin/groups#index" ]
    ])
  end

  it "names what a member or collection block nests without the resource's name, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :posts, only: [] do
          member do
            resources :votes, only: :index do
              get :tally
            end
            get :ping
          end
          collection do
            resources :drafts, only: :index
          end
        end
        namespace :admin do
          resources :users, only: [] do
            member { resources :notes, only: :index }
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([
      [ "/posts/:id/votes/:vote_id/tally", "vote_tally" ],
      [ "/posts/:id/votes", "votes" ],
      [ "/posts/:id/ping", "ping_post" ],
      [ "/posts/drafts", "drafts" ],
      [ "/admin/users/:id/notes", "admin_notes" ]
    ])
  end

  it "puts a scope opened inside a resource block before the resource's path and name, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :posts, only: [] do
          scope "x" do
            get :foo
            member { get :bar }
            get :baz, on: :collection
            resources :tags, only: :index
          end
          scope "y", as: "why" do
            get :qux
          end
        end
        resource :settings, only: [] do
          scope "x" do
            get :inner
            resources :keys, only: :index
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([
      [ "/x/posts/:post_id/foo", "post_foo" ],
      [ "/x/posts/:id/bar", "bar_post" ],
      [ "/x/posts/baz", "baz_posts" ],
      [ "/x/posts/:post_id/tags", "post_tags" ],
      [ "/y/posts/:post_id/qux", "why_post_qux" ],
      [ "/x/settings/inner", "inner_settings" ],
      [ "/x/settings/keys", "settings_keys" ]
    ])
  end

  it "keeps a scope inside a namespace inside a resource after the resource's path and name, as Rails nests the namespace" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :posts, only: [] do
          namespace :admin do
            scope "x", as: "ex" do
              get :q
            end
            scope module: :m do
              get :mq
            end
          end
          namespace :ops do
            scope "y" do
              resources :logs, only: :index
            end
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name], "#{r[:controller]}##{r[:action]}" ] }).to eq([
      [ "/posts/:post_id/admin/x/q", "post_admin_ex_q", "admin/posts#q" ],
      [ "/posts/:post_id/admin/mq", "post_admin_mq", "admin/m/posts#mq" ],
      [ "/posts/:post_id/ops/y/logs", "post_ops_logs", "ops/logs#index" ]
    ])
  end

  it "names a route in a scope with as: inside a member, collection or new block with that as:, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        namespace :admin do
          resources :heroes, only: [] do
            member { scope("qq", as: "qux") { get :mm } }
            collection { scope(as: "col") { get :cc } }
            new { scope(as: "nn") { get :pv } }
          end
        end
        resource :account, only: [] do
          collection { scope(as: "c") { get :sc } }
        end
        resources :forums, only: [] do
          resources :sheep, only: [], shallow: true do
            member { scope(as: "z") { get :sm } }
            collection { scope(as: "z") { get :sc } }
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([
      [ "/admin/heroes/:id/qq/mm", "mm_admin_qux_hero" ],
      [ "/admin/heroes/cc", "cc_admin_col_heroes" ],
      [ "/admin/heroes/new/pv", "pv_new_admin_nn_hero" ],
      [ "/account/sc", "sc_c_account" ],
      [ "/sheep/:id/sm", "sm_z_sheep" ],
      [ "/forums/:forum_id/sheep/sc", "sc_forum_z_sheep_index" ]
    ])
  end

  it "puts a scope inside a shallow resource before its shallow path and prefix for member and nested routes" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :forums, only: [] do
          resources :posts, only: [:index, :show], shallow: true do
            scope "x" do
              get :foo
              member { get :bar }
              resources :tags, only: [:index, :show]
            end
          end
        end
        scope shallow_path: "sp", shallow_prefix: "spx" do
          resources :blogs, only: [], shallow: true do
            resources :entries, only: [:show] do
              scope "x", as: "ex" do
                member { get :bar }
                get :foo
              end
            end
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([
      [ "/x/posts/:post_id/foo", "post_foo" ],
      [ "/x/posts/:id/bar", "bar_post" ],
      [ "/x/posts/:post_id/tags", "post_tags" ],
      [ "/x/tags/:id", "tag" ],
      [ "/forums/:forum_id/posts", "forum_posts" ],
      [ "/posts/:id", "post" ],
      [ "/sp/x/entries/:id/bar", "bar_spx_ex_entry" ],
      [ "/sp/x/entries/:entry_id/foo", "spx_ex_entry_foo" ],
      [ "/sp/entries/:id", "spx_entry" ]
    ])
  end

  it "routes a resource block's own actions through the modules of scopes opened inside it, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :posts, only: [] do
          namespace :admin do
            get :foo
          end
          scope module: :m do
            member { get :mem }
          end
        end
        namespace :api do
          resources :items, only: [], module: :shop do
            scope module: :v2 do
              get :pong
            end
          end
          resources :abs, only: [], controller: "/top" do
            scope module: :v3 do
              get :zap
            end
          end
        end
      end
    RUBY

    expect(records.map { |r| "#{r[:controller]}##{r[:action]}" }).to eq(%w[admin/posts#foo m/posts#mem api/shop/v2/items#pong top#zap])
  end

  it "drops a generated name another route already took" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        get 'health' => 'health#show'
        post 'health' => 'health#create'
      end
    RUBY

    expect(records.map { |r| r[:name] }).to eq([ "health", nil ])
  end

  it "honors only: and except:" do
    records = route_records('resources :posts, only: [:index, :show]')
    expect(records.map { |r| r[:action] }).to contain_exactly("index", "show")

    records = route_records('resources :posts, except: [:destroy]')
    expect(records.map { |r| r[:action] }).not_to include("destroy")
  end

  it "expands a singular resource without :id segments" do
    records = route_records('resource :profile, only: [:show, :update]')
    expect(records.map { |r| [ r[:verb], r[:path] ] }).to contain_exactly(
      [ "GET", "/profile" ], [ "PATCH", "/profile" ], [ "PUT", "/profile" ]
    )
    expect(records.first[:controller]).to eq("profiles")
  end

  it "applies namespace path, module, and name prefixes" do
    records = route_records('namespace :admin do
      resources :posts, only: [:index]
    end')
    expect(records.first).to include(
      path: "/admin/posts", controller: "admin/posts", action: "index", name: "admin_posts"
    )
  end

  # Rails' add_controller_module (actionpack mapper.rb, same in 7.0 and 8.1):
  # a controller starting with "/" drops the slash and takes no module prefix.
  # One app writes 44 of these, and every one read as a doubled namespace.
  it "treats a controller with a leading slash as absolute" do
    records = route_records('namespace :admin do
      namespace :settings do
        resource :work_packages_general, controller: "/admin/settings/work_packages_general", only: [:show]
      end
    end')

    expect(records.first[:controller]).to eq("admin/settings/work_packages_general")
    expect(records.first[:path]).to eq("/admin/settings/work_packages_general")
  end

  it "keeps prefixing a controller written without the leading slash" do
    records = route_records('namespace :admin do
      resource :profile, controller: "profiles", only: [:show]
    end')

    expect(records.first[:controller]).to eq("admin/profiles")
  end

  it "treats an absolute to: target as absolute too" do
    records = route_records('namespace :admin do
      get "ping", to: "/health#show"
    end')

    expect(records.first[:controller]).to eq("health")
  end

  it "nests resources under the parent param" do
    records = route_records('resources :posts do
      resources :comments, only: [:index, :create]
    end')
    nested = records.select { |r| r[:controller] == "comments" }
    expect(nested.map { |r| r[:path] }.uniq).to eq([ "/posts/:post_id/comments" ])
    expect(nested.first[:params]).to eq([ "post_id" ])
  end

  it "handles member and collection blocks" do
    records = route_records('resources :posts do
      member { get :preview }
      collection { get :archived }
    end')
    preview = records.find { |r| r[:action] == "preview" }
    archived = records.find { |r| r[:action] == "archived" }
    expect(preview).to include(verb: "GET", path: "/posts/:id/preview", controller: "posts")
    expect(archived).to include(verb: "GET", path: "/posts/archived", controller: "posts")
  end

  # `get :delete, action: :deletion_dialog` inside a member block.
  it "routes to the action an action: option names" do
    records = route_records('Rails.application.routes.draw do
      resources :items do
        member do
          get :delete, action: :deletion_dialog
          post :new_child, action: "create"
        end
      end
    end')
    expect(records.select { |r| r[:path].end_with?("delete", "new_child") }.map { |r| [ r[:path], r[:action] ] })
      .to contain_exactly([ "/items/:id/delete", "deletion_dialog" ], [ "/items/:id/new_child", "create" ])
  end

  it "handles on: :member and on: :collection keywords" do
    records = route_records('resources :posts do
      get :preview, on: :member
      get :archived, on: :collection
    end')
    expect(records.find { |r| r[:action] == "preview" }[:path]).to eq("/posts/:id/preview")
    expect(records.find { |r| r[:action] == "archived" }[:path]).to eq("/posts/archived")
  end

  it "draws a canonical action in a member, collection or new scope at the scope's path, named without the action" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resources :heroes, only: [] do
          get :show, on: :member, path: "sh"
          get :show, on: :member
          get "show", on: :member
          member { patch :update }
          new { get :new }
          collection do
            get "index"
            post :create, as: "mk"
          end
          get :destroy
        end
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:name] ] }).to eq([
      [ "GET", "/heroes/:id/sh", "hero" ],
      [ "GET", "/heroes/:id", nil ],
      [ "GET", "/heroes/:id/show", nil ],
      [ "PATCH", "/heroes/:id", nil ],
      [ "GET", "/heroes/new", "new_hero" ],
      [ "GET", "/heroes/index", "heroes" ],
      [ "POST", "/heroes", "mk_heroes" ],
      [ "GET", "/heroes/:hero_id/destroy", "hero_destroy" ]
    ])
  end

  it "draws a canonical action in a singular resource, whose bare verbs are member routes, at the member path" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resource :profile, only: [] do
          get :show
          get :index
          post :update
          scope "x", as: "ex" do
            get :show
          end
        end
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:name], r[:action] ] }).to eq([
      [ "GET", "/profile", "profile", "show" ],
      [ "GET", "/profile", nil, "index" ],
      [ "POST", "/profile", nil, "update" ],
      [ "GET", "/x/profile", "ex_profile", "show" ]
    ])
  end

  it "parses bare verb routes with to:" do
    records = route_records('get "login", to: "sessions#new", as: :login')
    expect(records.first).to include(
      verb: "GET", path: "/login", controller: "sessions", action: "new", name: "login"
    )
  end

  it "parses hash-rocket verb routes (the Rails default health check)" do
    records = route_records('get "up" => "rails/health#show", as: :rails_health_check')
    expect(records.first).to include(
      verb: "GET", path: "/up", controller: "rails/health", action: "show", name: "rails_health_check"
    )
  end

  it "prefixes to: targets with the enclosing module" do
    records = route_records('namespace :api do
      get "status", to: "health#show"
    end')
    expect(records.first).to include(path: "/api/status", controller: "api/health")
  end

  it "parses root" do
    records = route_records('root "welcome#index"')
    expect(records.first).to include(verb: "GET", path: "/", controller: "welcome", action: "index", name: "root")

    records = route_records('root to: "welcome#index"')
    expect(records.first).to include(path: "/", controller: "welcome")
  end

  it "records a non-literal to: target as dynamic instead of guessing" do
    results = routes_for('resources :posts do
      get "legacy", to: redirect("/elsewhere")
    end')
    expect(results.none? { |r| r[:type] == :route && r[:action] == "legacy" }).to be(true)
    expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }).to include(:get)
  end

  it "records a slashed segment with non-literal to: as dynamic" do
    results = routes_for('get "admin/up", to: redirect("/status")')
    expect(results.none? { |r| r[:type] == :route }).to be(true)
    expect(results.first).to include(type: :dynamic, macro: :get)
  end

  it "applies scope path and module independently" do
    records = route_records('scope "/v2", module: :v2 do
      resources :posts, only: [:index]
    end')
    expect(records.first).to include(path: "/v2/posts", controller: "v2/posts")
  end

  it "suppresses routes inside concern definitions" do
    records = route_records('concern :commentable do
      resources :comments
    end
    resources :posts, only: [:index]')
    expect(records.map { |r| r[:controller] }.uniq).to eq([ "posts" ])
  end

  it "suppresses routes inside a namespace whose name isn't a literal, when it has a block" do
    results = routes_for('namespace Api::VERSION do
      resources :posts
    end')
    expect(results.none? { |r| r[:type] == :route }).to be(true)
    dynamic = results.select { |r| r[:type] == :dynamic }
    expect(dynamic.size).to eq(1)
    expect(dynamic.first[:macro]).to eq(:namespace)
  end

  it "suppresses routes inside resources whose name isn't a literal, when it has a block" do
    results = routes_for('resources Api::NAMES do
      member { get :extra }
    end')
    expect(results.none? { |r| r[:type] == :route }).to be(true)
    dynamic = results.select { |r| r[:type] == :dynamic }
    expect(dynamic.size).to eq(1)
    expect(dynamic.first[:macro]).to eq(:resources)
  end

  it "records dynamic constructs instead of guessing" do
    results = routes_for('devise_for :users
    resources Api::NAMES')
    dynamic = results.select { |r| r[:type] == :dynamic }
    expect(dynamic.map { |r| r[:macro] }).to include(:devise_for)
    expect(results.none? { |r| r[:type] == :route }).to be(true)
  end

  # Devise's devise_for takes `options[:as] ||= @scope[:as]`; the expectations are what
  # Devise::Mapping gives over ActionDispatch::Routing::RouteSet#draw on Rails 7.0, 7.2 and 8.1.
  it "names a devise_for's mappings by its own as, else the enclosing scope's" do
    {
      'scope as: "shop" do devise_for :buyers end' => [ [ "shop/buyers" ], [ "shop_buyer" ] ],
      'namespace :admin do devise_for :admins end' => [ [ "admin/admins" ], [ "admin_admin" ] ],
      'scope as: "shop" do devise_for :buyers, as: "store" end' => [ [ "store/buyers" ], [ "store_buyer" ] ],
      'namespace :api do namespace :v1 do devise_for :users end end' => [ [ "api_v1/users" ], [ "api_v1_user" ] ],
      'namespace :api do scope as: nil do devise_for :keys end end' => [ [ "api_/keys" ], [ "api__key" ] ],
      'namespace :admin do devise_for :admins, as: nil, singular: :boss end' => [ [ "admin/admins" ], [ "boss" ] ],
      'resources :accounts do devise_for :owners end' => [ [ "owners" ], [ "owner" ] ],
      'resources :accounts do resources :teams do devise_for :owners end end' => [ [ "account/owners" ], [ "account_owner" ] ],
      'resources :accounts do scope as: "x" do devise_for :ys end end' => [ [ "x/ys" ], [ "x_y" ] ],
      'resources :accounts, shallow: true do resources :teams do member do devise_for :ys end end end' => [ [ "ys" ], [ "y" ] ],
      'scope as: "" do devise_for :empties end' => [ [ "empties" ], [ "empty" ] ],
      'with_options as: "w" do devise_for :ys end' => [ [ "w/ys" ], [ "w_y" ] ]
    }.each do |source, (paths, scopes)|
      record = routes_for(source).find { |r| r[:macro] == :devise_for }
      expect([ source, record[:scoped_paths], record[:scopes] ]).to eq([ source, paths, scopes ])
    end
  end

  it "names no devise_for mapping whose as the source does not spell" do
    [ "devise_for :users, as: AUTH_SCOPE", "scope as: PREFIX do devise_for :users end",
      "devise_for :users, as: scope_name", "namespace :admin do scope as: PREFIX do devise_for :users end end" ].each do |source|
      record = routes_for(source).find { |r| r[:macro] == :devise_for }
      expect([ source, record[:scoped_paths], record[:scopes] ]).to eq([ source, nil, nil ])
    end
  end

  it "honors path: and controller: overrides on resources" do
    records = route_records('resources :posts, path: "articles", controller: "articles", only: [:index]')
    expect(records.first).to include(path: "/articles", controller: "articles")
  end

  it "ignores calls with an explicit receiver" do
    expect(routes_for('router.resources :posts')).to be_empty
  end

  it "replays a concern body where concerns: applies it" do
    records = route_records('Rails.application.routes.draw do
      concern :account_resources do
        scope module: :activitypub do
          resources :collections, only: [:show], as: :actor_collections
        end
      end

      resources :accounts, path: "users", only: [:show], param: :username, concerns: :account_resources
    end')
    expect(records.map { |r| [ r[:verb], r[:path], r[:controller], r[:action], r[:name] ] }).to include(
      [ "GET", "/users/:account_username/collections/:id", "activitypub/collections", "show", "account_actor_collection" ]
    )
  end

  it "replays a concern once per application site, under that site's prefix" do
    records = route_records('concern :commentable do
      resources :comments, only: [:index]
    end
    resources :posts, only: [], concerns: :commentable
    resources :photos, only: [], concerns: :commentable')
    expect(records.map { |r| r[:path] }).to contain_exactly(
      "/posts/:post_id/comments", "/photos/:photo_id/comments"
    )
  end

  it "replays a concern named by the bare concerns macro" do
    records = route_records('concern :commentable do
      resources :comments, only: [:index]
    end
    resources :posts, only: [] do
      concerns :commentable
    end')
    expect(records.map { |r| r[:path] }).to eq([ "/posts/:post_id/comments" ])
  end

  it "records a concern whose body this file cannot see as dynamic" do
    results = routes_for("resources :posts, only: [], concerns: :commentable")
    expect(results.none? { |r| r[:type] == :route }).to be(true)
    expect(results.map { |r| r[:macro] }).to eq([ :concerns ])
  end

  it "stops a concern that applies itself instead of recursing" do
    results = routes_for('concern :loop do
      concerns :loop
      resources :comments, only: [:index]
    end
    resources :posts, only: [], concerns: :loop')
    expect(results.select { |r| r[:type] == :route }.map { |r| r[:path] }).to eq([ "/posts/:post_id/comments" ])
    expect(results.count { |r| r[:type] == :dynamic }).to eq(1)
  end

  it "leaves no concern on the recursion guard when a replay raises" do
    listener = described_class.new
    raise_next_replay = true
    allow_any_instance_of(Prism::Dispatcher).to receive(:dispatch).and_wrap_original do |original, *args|
      if raise_next_replay && caller.any? { |line| line.include?("replay_concerns") }
        raise_next_replay = false
        raise "replay failed"
      end
      original.call(*args)
    end

    first = Prism.parse('concern :commentable do
      resources :comments, only: [:index]
    end
    resources :posts, only: [], concerns: :commentable').value
    expect {
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(first)
    }.to raise_error("replay failed")

    second = Prism.parse("resources :photos, only: [], concerns: :commentable").value
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(second)

    expect(listener.results.map { |r| r[:type] }).to eq([ :route ])
    expect(listener.results.first[:path]).to end_with("/photos/:photo_id/comments")
  end

  it "merges with_options defaults under each route's own options" do
    records = route_records('with_options to: "accounts#show" do
      get "/@:username", as: :short_account
      get "/@:username/featured"
      get "/@:username/about", to: "about#show"
    end')
    expect(records.map { |r| [ r[:path], r[:controller], r[:action] ] }).to contain_exactly(
      [ "/@:username", "accounts", "show" ],
      [ "/@:username/featured", "accounts", "show" ],
      [ "/@:username/about", "about", "show" ]
    )
  end

  it "merges with_options defaults into the resources inside it" do
    records = route_records('concern :batch do
      post :batch, on: :collection
    end
    with_options only: [:index], concerns: :batch do
      resources :links
    end')
    expect(records.map { |r| [ r[:verb], r[:path], r[:action] ] }).to contain_exactly(
      [ "GET", "/links", "index" ],
      [ "POST", "/links/batch", "batch" ]
    )
  end

  it "lets a with_options module: default override the namespace it wraps" do
    records = route_records('with_options module: :api do
      namespace :v1 do
        resources :posts, only: [:index]
      end
      scope :beta do
        resources :widgets, only: [:index]
      end
    end')
    expect(records.map { |r| [ r[:path], r[:controller] ] }).to contain_exactly(
      [ "/v1/posts", "api/api/posts" ],
      [ "/beta/widgets", "api/api/widgets" ]
    )
  end

  it "keeps an unreadable with_options target from inventing a controller" do
    results = routes_for('with_options to: redirect("/elsewhere") do
      get "/admin/settings"
    end')
    expect(results.none? { |r| r[:type] == :route }).to be(true)
  end

  # Live (actionpack 8.0.5.2): x_y, k_y, c_y, b_y, w, and only GET /posts.
  it "reads a ** of a literal hash or of a constant holding one, and a with_options constant" do
    {
      'namespace :admin, **{ as: "x" } do get "y", to: "a#b" end' => [ [ "/admin/y", "x_y" ] ],
      "OPTS = { as: \"k\" }.freeze\nnamespace :admin, **OPTS do get \"y\", to: \"a#b\" end" => [ [ "/admin/y", "k_y" ] ],
      'namespace :admin, as: :b, **{ as: :c } do get "y", to: "a#b" end' => [ [ "/admin/y", "c_y" ] ],
      'namespace :admin, **{ as: :c }, as: :b do get "y", to: "a#b" end' => [ [ "/admin/y", "b_y" ] ],
      "W = { as: :w }\nwith_options W do get \"y\", to: \"a#b\" end" => [ [ "/y", "w" ] ],
      "resources :posts, **{ only: [:index] }" => [ [ "/posts", "posts" ] ]
    }.each do |source, expected|
      expect([ source, route_records(source).map { |r| [ r[:path], r[:name] ] } ]).to eq([ source, expected ])
    end
    record = route_records('get "p/:id", to: "a#b", **{ constraints: { id: /\d+/ } }').first
    expect(record[:constraints]).to eq("{id: /\\d+/}")
  end

  it "records a scope, with_options or root under a ** it cannot read as dynamic" do
    [ 'namespace :admin, **OPTS do get "y", to: "a#b" end',
      'scope **OPTS do get "y", to: "a#b" end',
      'with_options **OPTS do get "y", to: "a#b" end',
      'with_options opts do get "y", to: "a#b" end',
      'namespace :admin do root "a#b", **OPTS end' ].each do |source|
      results = routes_for(source)
      expect([ source, results.map { |r| r[:type] } ]).to eq([ source, [ :dynamic ] ])
    end
  end

  it "records a with_options block that takes the merger as a parameter as dynamic" do
    results = routes_for('with_options(to: "accounts#show") do |m|
      m.get "/@:username"
    end')
    expect(results.none? { |r| r[:type] == :route }).to be(true)
    expect(results.map { |r| r[:macro] }).to eq([ :with_options ])
  end

  it "prefixes the controller with module: on a resource, and passes it to nested children" do
    records = route_records('namespace :admin do
      resources :announcements, only: [] do
        resource :distribution, only: [:create], module: :announcements
        resources :moderation_notes, only: [:index], module: :instances do
          resources :attachments, only: [:index]
        end
      end
    end')
    expect(records.map { |r| [ r[:path], r[:controller] ] }).to contain_exactly(
      [ "/admin/announcements/:announcement_id/distribution", "admin/announcements/distributions" ],
      [ "/admin/announcements/:announcement_id/moderation_notes", "admin/instances/moderation_notes" ],
      [ "/admin/announcements/:announcement_id/moderation_notes/:moderation_note_id/attachments",
        "admin/instances/attachments" ]
    )
  end

  it "renames route helpers with as: without moving the path or the controller" do
    records = route_records('resources :accounts, only: [] do
      resources :collections, only: [:show], as: :actor_collections
    end')
    expect(records.first).to include(
      path: "/accounts/:account_id/collections/:id",
      controller: "collections",
      name: "account_actor_collection"
    )
  end

  # Rails builds the collection helper from `as || name` as written, and
  # appends _index when that name is already singular.
  it "appends _index to a singular as: for the collection helper" do
    records = route_records('resources :photos, as: :image, only: [:index, :show]')
    expect(records.map { |r| [ r[:action], r[:name] ] }).to contain_exactly(
      [ "index", "image_index" ],
      [ "show", "image" ]
    )
  end

  it "keeps a plural as: as the collection helper" do
    records = route_records('resources :albums, as: :images, only: [:index, :show]')
    expect(records.map { |r| [ r[:action], r[:name] ] }).to contain_exactly(
      [ "index", "images" ],
      [ "show", "image" ]
    )
  end

  # An app can draw `resources :following, only: [:index]`, and Rails names its
  # index following_index.
  it "appends _index to a singular resource name" do
    records = route_records('resources :following, only: [:index], controller: :following_accounts')
    expect(records.map { |r| [ r[:action], r[:name] ] }).to contain_exactly(
      [ "index", "following_index" ]
    )
  end

  # collection_name appends _index when the name is already singular.
  it "names the collection helper of an uncountable resource with _index" do
    records = route_records('resources :sheep, only: [:index, :show]')
    expect(records.map { |r| [ r[:action], r[:name] ] }).to contain_exactly(
      [ "index", "sheep_index" ],
      [ "show", "sheep" ]
    )
  end

  # SingletonResource aliases collection_name to the singular, so a collection
  # route under a singular resource does not pluralize.
  it "keeps a singular resource's collection route singular" do
    records = route_records('resource :confirmation, only: [:create] do
      collection do
        post :resend
      end
    end')
    expect(records.map { |r| r[:name] }).to include("resend_confirmation")
  end

  it "uses param: for the member segment and the nested prefix" do
    records = route_records('resources :accounts, path: "users", only: [:show, :edit], param: :username do
      resources :statuses, only: [:index]
    end')
    expect(records.map { |r| r[:path] }).to contain_exactly(
      "/users/:username/edit",
      "/users/:username",
      "/users/:account_username/statuses"
    )
  end

  # Routes an app adds to an engine's table (`Shop::Core::Engine.routes.draw`)
  # reach the engine's controllers, Shop::Admin::OrdersController, not the
  # app's Admin::OrdersController.
  it "puts routes drawn into an engine under the engine's namespace" do
    results = routes_for(<<~RUBY)
      Shop::Application.routes.draw do
        namespace :admin do
          resources :orders, only: [:index]
        end
      end

      Shop::Core::Engine.routes.draw do
        namespace :admin do
          resources :orders, only: [:index]
        end
      end
    RUBY

    routes = results.select { |r| r[:type] == :route }
    expect(routes.map { |r| r[:controller] }).to contain_exactly("admin/orders", "shop/admin/orders")
    expect(routes.find { |r| r[:controller] == "shop/admin/orders" }[:engine]).to eq("Shop::Core::Engine")
    expect(routes.find { |r| r[:controller] == "admin/orders" }).not_to have_key(:engine)
  end

  # Rails draws one route per `match`, answering every verb in `via:` (the
  # booted tier reads it as "GET|POST"), and `via: :all` answers any verb.
  it "reads a match route with the verbs its via names" do
    results = routes_for(<<~RUBY)
      Rails.application.routes.draw do
        namespace :oauth do
          match "userinfo", via: [:get, :post], to: "userinfo#show"
        end
        match "/", via: [:post, :put, :patch, :delete], to: "application#raise_not_found"
        match "*unmatched_route", via: :all, to: "application#raise_not_found"
        match "computed", via: verbs_for_this, to: "pages#show"
      end
    RUBY

    routes = results.select { |r| r[:type] == :route }.map { |r| [ r[:verb], r[:path], "#{r[:controller]}##{r[:action]}" ] }
    expect(routes).to contain_exactly(
      [ "GET|POST", "/oauth/userinfo", "oauth/userinfo#show" ],
      [ "POST|PUT|PATCH|DELETE", "/", "application#raise_not_found" ],
      [ "ANY", "/*unmatched_route", "application#raise_not_found" ]
    )
    expect(results.count { |r| r[:type] == :dynamic && r[:macro] == :match }).to eq(1)
  end

  # Rails moves the slash in front of an optional segment inside it, so the
  # booted table reads "(/locale/:locale)/admin/posts", and a path made of
  # optional segments alone keeps its leading slash.
  it "writes a path under an optional scope the way Rails normalizes it" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        scope "(/locale/:locale)" do
          namespace :admin do
            resources :posts, only: [:index]
          end
        end
        scope "(:locale)" do
          root "pages#home"
          get "about", to: "pages#about"
        end
      end
    RUBY

    expect(records.map { |r| r[:path] }).to contain_exactly(
      "(/locale/:locale)/admin/posts", "/(:locale)", "(/:locale)/about"
    )
  end

  # What a live RouteSet draws from the same block without the unnamed line: Rails raises
  # "Missing :action key" on that line, and the static tier drops that one route.
  it "routes to the controller a scope names, as Rails does" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        scope(controller: :courses) do
          get "courses", action: :index, as: "courses"
          get "courses/:course_id/users", action: :users
          get "courses/:course_id/files", controller: :files, action: :api_index
          get "search"
          get "admin/reports"
          get "x/y", to: "a#b", action: :c
          get "courses/:course_id/unnamed"
        end
        namespace :admin do
          scope(controller: :things) do
            get "list", action: :list
          end
          namespace :settings do
            get "plugin/:id", action: :show_plugin, as: :show_plugin
          end
        end
        resources :posts, only: [] do
          scope(controller: :other) { get "preview", on: :member }
        end
      end
    RUBY

    expect(records.map { |r| [ r[:path], "#{r[:controller]}##{r[:action]}", r[:name] ] }).to contain_exactly(
      [ "/courses", "courses#index", "courses" ],
      [ "/courses/:course_id/users", "courses#users", nil ],
      [ "/courses/:course_id/files", "files#api_index", nil ],
      [ "/search", "courses#search", "search" ],
      [ "/admin/reports", "admin#reports", "admin_reports" ],
      [ "/x/y", "a#b", "x_y" ],
      [ "/admin/list", "admin/things#list", "admin_list" ],
      [ "/admin/settings/plugin/:id", "admin/settings#show_plugin", "admin_settings_show_plugin" ],
      [ "/posts/:id/preview", "other#preview", "preview_post" ]
    )
  end

  # `ApiRouteSet::V1.draw(self) do` hands the block to the app's own class,
  # which prefixes the path of each verb route and the name of each `as:`.
  describe "a route set the app draws through its own class" do
    def route_set_records(source, prefixes)
      listener = described_class.new(route_set: ->(name) { prefixes[name] })
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      listener.results
    end

    let(:source) do
      <<~RUBY
        Rails.application.routes.draw do
          ApiRouteSet::V1.draw(self) do
            scope(controller: :courses) do
              get "courses", action: :index, as: "courses"
              put "courses/:id", action: :update
            end
            resources :groups, except: :index
            match "/api/v1/files/:id/create_success", via: [:options], controller: :files, action: :cors
          end
          ApiRouteSet.draw(self, "/api/lti") do
            post "/tools/:tool_id/grade", controller: :lti_api, action: :grade, as: "lti_grade"
          end
          Unknown::Set.draw(self) do
            get "things", controller: :things, action: :index
          end
        end
      RUBY
    end

    it "prefixes the path and name the class gives, and counts what it cannot place" do
      results = route_set_records(source, { "ApiRouteSet::V1" => { prefix: "/api/v1", name_prefix: "api_v1_" },
                                            "ApiRouteSet" => { name_prefix: "" } })

      routes = results.select { |r| r[:type] == :route }.map { |r| [ r[:verb], r[:path], "#{r[:controller]}##{r[:action]}", r[:name] ] }
      expect(routes).to contain_exactly(
        [ "GET", "/api/v1/courses", "courses#index", "api_v1_courses" ],
        [ "PUT", "/api/v1/courses/:id", "courses#update", nil ],
        [ "OPTIONS", "/api/v1/files/:id/create_success", "files#cors", nil ],
        [ "POST", "/api/lti/tools/:tool_id/grade", "lti_api#grade", "lti_grade" ]
      )
      # The class's own `resources` and a class whose prefix is unread.
      expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }).to contain_exactly(:resources, :route_set)
    end
  end

  it "takes a match route's verbs from an enclosing scope's via" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        scope via: :all do
          match "/400", to: "admin/errors#bad_request"
          match "/404", to: "admin/errors#not_found", via: :get
        end
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:action] ] }).to contain_exactly(
      [ "ANY", "/400", "bad_request" ], [ "GET", "/404", "not_found" ]
    )
  end

  # Names checked against a live RouteSet: a singular resource draws create
  # last, so show keeps the name, and a member route takes the singular name
  # when show is not drawn.
  it "names resource routes in the order Rails draws them" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        resource :profile
        resources :entries, only: [:index, :update]
        resource :status, only: [:create, :update]
      end
    RUBY

    expect(records.map { |r| [ r[:verb], r[:path], r[:action], r[:name] ] }).to eq([
      [ "GET", "/profile/new", "new", "new_profile" ],
      [ "GET", "/profile/edit", "edit", "edit_profile" ],
      [ "GET", "/profile", "show", "profile" ],
      [ "PATCH", "/profile", "update", nil ],
      [ "PUT", "/profile", "update", nil ],
      [ "DELETE", "/profile", "destroy", nil ],
      [ "POST", "/profile", "create", nil ],
      [ "GET", "/entries", "index", "entries" ],
      [ "PATCH", "/entries/:id", "update", "entry" ],
      [ "PUT", "/entries/:id", "update", nil ],
      [ "PATCH", "/status", "update", "status" ],
      [ "PUT", "/status", "update", nil ],
      [ "POST", "/status", "create", nil ]
    ])
  end

  it "names a root by its as:, under the enclosing names" do
    records = route_records(<<~RUBY)
      Rails.application.routes.draw do
        namespace :admin do
          scope :republishing do
            root to: "republishing#index", as: :republishing_index
          end
        end
        root to: "home#index"
      end
    RUBY

    expect(records.map { |r| r[:name] }).to eq(%w[admin_republishing_index root])
  end

  describe "shallow nesting, path_names, a new block, options in a variable and several paths" do
    def rows(source)
      route_records(source).map { |r| [ r[:verb], r[:path], "#{r[:controller]}##{r[:action]}", r[:name] ] }
    end

    it "draws a shallow child's member routes outside the parent, as Rails does" do
      drawn = rows(<<~RUBY)
        Rails.application.routes.draw do
          resources :articles, shallow: true do
            resources :comments
          end
        end
      RUBY

      expect(drawn).to include(
        [ "GET", "/articles/:article_id/comments", "comments#index", "article_comments" ],
        [ "GET", "/articles/:article_id/comments/new", "comments#new", "new_article_comment" ],
        [ "GET", "/comments/:id/edit", "comments#edit", "edit_comment" ],
        [ "GET", "/comments/:id", "comments#show", "comment" ],
        [ "DELETE", "/comments/:id", "comments#destroy", nil ]
      )
      expect(drawn.map { |r| r[1] }).not_to include("/articles/:article_id/comments/:id")
    end

    it "keeps a namespace's path and name on shallow routes, and nests the grandchild under its parent alone" do
      drawn = rows(<<~RUBY)
        Rails.application.routes.draw do
          namespace :admin do
            resources :posts, shallow: true do
              resources :notes do
                resources :tags, only: [:index, :show]
                member { get :pin }
              end
            end
          end
        end
      RUBY

      expect(drawn).to include(
        [ "GET", "/admin/posts/:post_id/notes", "admin/notes#index", "admin_post_notes" ],
        [ "GET", "/admin/notes/:id", "admin/notes#show", "admin_note" ],
        [ "GET", "/admin/notes/:id/pin", "admin/notes#pin", "pin_admin_note" ],
        [ "GET", "/admin/notes/:note_id/tags", "admin/tags#index", "admin_note_tags" ],
        [ "GET", "/admin/tags/:id", "admin/tags#show", "admin_tag" ]
      )
    end

    it "reads the shallow block form under a scope's path and as:" do
      drawn = rows(<<~RUBY)
        Rails.application.routes.draw do
          scope "/v1", as: "v1" do
            shallow do
              resources :books, only: [:index] do
                resources :pages, only: [:show, :index]
              end
            end
          end
        end
      RUBY

      expect(drawn).to contain_exactly(
        [ "GET", "/v1/books", "books#index", "v1_books" ],
        [ "GET", "/v1/books/:book_id/pages", "pages#index", "v1_book_pages" ],
        [ "GET", "/v1/pages/:id", "pages#show", "v1_page" ]
      )
    end

    # A live RouteSet with Config.prefix = "pre" draws GET /pre/remarks/:id: the computed prefix is a construct the walk cannot expand.
    it "counts a scope whose path and shallow_path the source computes as a construct it could not expand" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          scope Config.prefix, shallow_path: Config.prefix do
            resources :posts, only: [] do
              resources :remarks, only: [:show], shallow: true
            end
          end
        end
      RUBY

      expect(results).to eq([ { type: :dynamic, macro: :scope, location: 2 } ])
    end

    it "takes the new and edit segments from path_names, on the resource or a scope" do
      drawn = rows(<<~RUBY)
        Rails.application.routes.draw do
          resources :photos, path_names: { new: "make", edit: "change" }
          scope path_names: { new: "neu" } do
            resources :cars, only: [:new]
          end
        end
      RUBY

      expect(drawn).to include(
        [ "GET", "/photos/make", "photos#new", "new_photo" ],
        [ "GET", "/photos/:id/change", "photos#edit", "edit_photo" ],
        [ "GET", "/cars/neu", "cars#new", "new_car" ]
      )
    end

    it "scopes a new block to the new path" do
      drawn = rows(<<~RUBY)
        Rails.application.routes.draw do
          resources :users, only: [:index, :show], param: :slug do
            new do
              get :preview
            end
          end
        end
      RUBY

      expect(drawn).to include([ "GET", "/users/new/preview", "users#preview", "preview_new_user" ])
    end

    it "counts a resource whose options are a variable as a construct it did not expand" do
      records = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          opts = { only: [:index] }
          resources :hashargs, opts
          resources :splatted, **opts
        end
      RUBY

      expect(records.select { |r| r[:type] == :route }).to be_empty
      expect(records.count { |r| r[:type] == :dynamic }).to eq(2)
    end

    it "draws every path of a multi-path route where Rails before 8.1 does" do
      listener = described_class.new(before_8_1: true)
      source = "Rails.application.routes.draw do\n  get \"/one\", \"/two\", to: \"pages#two\"\nend\n"
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      drawn = listener.results.select { |r| r[:type] == :route }.map { |r| [ r[:verb], r[:path], "#{r[:controller]}##{r[:action]}", r[:name] ] }

      expect(drawn).to eq([ [ "GET", "/one", "pages#two", "one" ], [ "GET", "/two", "pages#two", "two" ] ])
    end

    # Mapper#match groups the paths by class, so each group keeps its written order.
    it "draws many paths of one route in the order written, strings before symbols" do
      listener = described_class.new(before_8_1: true)
      paths = (1..20).map { |i| "\"/p#{i}\"" }
      source = "Rails.application.routes.draw do\n  get :sym, #{paths.join(', ')}, to: \"pages#show\"\nend\n"
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

      drawn = listener.results.select { |r| r[:type] == :route }.map { |r| r[:path] }
      expect(drawn).to eq((1..20).map { |i| "/p#{i}" } + [ "/sym" ])
    end

    # actionpack 8.1 mapper.rb `match`: "Wrong number of arguments (expect 1, got 2)".
    it "counts a multi-path route as not expanded under Rails 8.1's single-path rule" do
      listener = described_class.new
      source = "Rails.application.routes.draw do\n  get \"/one\", \"/two\", to: \"pages#two\"\n  get \"/three\", to: \"pages#three\"\nend\n"
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

      expect(listener.results.select { |r| r[:type] == :route }.map { |r| r[:path] }).to eq([ "/three" ])
      expect(listener.results.count { |r| r[:type] == :dynamic }).to eq(1)
    end

    it "draws a route whose options are a braced hash under Rails 8.1's single-path rule" do
      listener = described_class.new
      source = "Rails.application.routes.draw do\n  get \"x\", { to: \"a#b\" }\n  get \"y\", to: \"a#c\"\nend\n"
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

      expect(listener.results.map { |r| [ r[:type], r[:path] ] }).to eq([ [ :route, "/x" ], [ :route, "/y" ] ])
    end
  end

  describe "calls the walk does not know" do
    def dynamic_macros(source)
      routes_for(source).select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }
    end

    it "counts a bare call or a call handed the mapper as a construct it did not expand" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          get "/home", to: "home#show"
          load Rails.root.join("config/routes/extra.rb")
          use_doorkeeper
          ActiveAdmin.routes(self)
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }.map { |r| r[:path] }).to eq([ "/home" ])
      expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }).to eq(%i[load use_doorkeeper routes])
    end

    it "counts a gem macro configured by a block once, and reads through a block that holds routes" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          use_doorkeeper do
            skip_controllers :applications
            controllers tokens: "oauth/tokens"
          end
          devise_scope :user do
            get "/enter", to: "registrations#new"
          end
          constraints lambda { |request| request.subdomain.present? } do
            # nothing here yet
          end
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }.map { |r| r[:path] }).to eq([ "/enter" ])
      expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }).to eq([ :use_doorkeeper ])
    end

    it "counts a gem macro inside a block that draws routes, and a block of blocks once" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          constraints(subdomain: "api") do
            get "/in", to: "pages#in"
            use_doorkeeper
            health_check_routes
          end
          authenticate :user do
            get "/mine", to: "pages#mine"
            use_doorkeeper
          end
          outer_macro do
            inner_config do
              setting :x
            end
          end
          constraints(subdomain: "admin") do
            inner_macro do
              setting :y
            end
            get "/admin", to: "pages#admin"
          end
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }.map { |r| r[:path] }).to eq(%w[/in /mine /admin])
      expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] })
        .to eq(%i[use_doorkeeper health_check_routes use_doorkeeper outer_macro inner_macro])
    end

    it "reads controller blocks and options routes, draws nothing for direct and resolve, and counts a lambda mount" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          controller :pages do
            get "terms", action: :terms, as: :terms
          end
          direct(:homepage) { "https://example.com" }
          resolve("Profile") { [:profile] }
          mount ->(env) { [200, {}, ["ok"]] }, at: "/ping", as: :ping
          options "opts", to: "pages#opts"
          namespace :admin do
            controller :reports do
              get "summary", action: :summary
            end
          end
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }.map { |r| [ r[:name], r[:verb], r[:path], "#{r[:controller]}##{r[:action]}" ] })
        .to eq([ [ "terms", "GET", "/terms", "pages#terms" ], [ "opts", "OPTIONS", "/opts", "pages#opts" ],
                 [ "admin_summary", "GET", "/admin/summary", "admin/reports#summary" ] ])
      expect(results.select { |r| r[:type] == :dynamic }.map { |r| r[:macro] }).to eq([ :mount ])
    end

    it "reads a path => action symbol or path => controller string as Rails' match does" do
      results = routes_for(<<~RUBY)
        Rails.application.routes.draw do
          controller :sessions do
            get "login" => :new
            post "login" => :create
          end
          get "profile" => "users"
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }.map { |r| [ r[:name], r[:verb], r[:path], "#{r[:controller]}##{r[:action]}" ] })
        .to eq([ [ "login", "GET", "/login", "sessions#new" ], [ nil, "POST", "/login", "sessions#create" ],
                 [ "profile", "GET", "/profile", "users#profile" ] ])
      expect(results.select { |r| r[:type] == :dynamic }).to be_empty
    end

    it "does not count Ruby that draws no route" do
      expect(dynamic_macros(<<~RUBY)).to be_empty
        require "sidekiq/web"
        Rails.application.routes.draw do
          default_url_options host: "example.com"
          resources_path_names new: "neu"
          get "legacy", to: "pages#legacy", constraints: lambda { |req| admin?(req) }
          constraints ->(req) { admin?(req) } do
            mount Sidekiq::Web => "/sidekiq"
          end
        end
      RUBY
    end

    it "takes the new segment from resources_path_names" do
      records = route_records(<<~RUBY)
        Rails.application.routes.draw do
          resources_path_names new: "neu"
          resources :cars, only: [:new]
        end
      RUBY

      expect(records.map { |r| r[:path] }).to eq([ "/cars/neu" ])
    end
  end

  describe "methods and conditions in a route file" do
    it "draws a method's routes where it is called, not where it is defined" do
      records = route_records(<<~RUBY)
        Rails.application.routes.draw do
          def admin_routes
            resources :reports, only: :index
          end
          namespace :admin do
            admin_routes
          end
          scope "/v1", module: "api" do
            admin_routes
          end
        end
      RUBY

      expect(records.map { |r| [ r[:name], r[:path], "#{r[:controller]}##{r[:action]}" ] }).to eq([
        [ "admin_reports", "/admin/reports", "admin/reports#index" ],
        [ "reports", "/v1/reports", "api/reports#index" ]
      ])
    end

    # A live RouteSet (7.0.10 and 8.1.4) draws api_v1_ping at /api/v1/ping and api_v2_pong at /api/v2/pong.
    it "draws a method called with arguments where it is called, each parameter the argument given or its default" do
      records = route_records(<<~'RUBY')
        Rails.application.routes.draw do
          def versioned(v, kind = "ping", to: "ping#show")
            get "v#{v}/#{kind}", to: to
          end
          namespace :api do
            versioned 1
            versioned 2, "pong", to: "pong#show"
          end
        end
      RUBY

      expect(records.map { |r| [ r[:name], r[:path], "#{r[:controller]}##{r[:action]}" ] }).to eq([
        [ "api_v1_ping", "/api/v1/ping", "api/ping#show" ],
        [ "api_v2_pong", "/api/v2/pong", "api/pong#show" ]
      ])
    end

    # A live RouteSet (7.0.10, 8.0.5.1, 8.1.4) draws y at /y, z at /z and vw at /vw: a default reads the method's own
    # parameters. The walk reads a default that is a literal or one earlier parameter, and counts any other as unread.
    it "reads a parameter's default from the parameters bound before it, never from a caller's local of that name" do
      records = route_records(<<~'RUBY')
        Rails.application.routes.draw do
          def m(a, b = a)
            get b, to: "p#s"
          end
          def n(a, b = "v#{a}")
            get b, to: "p#t"
          end
          %w[x].each { |a| m("y") }
          m("z")
          %w[x].each { |a| n("w") }
        end
      RUBY

      expect(records.map { |r| [ r[:name], r[:path], "#{r[:controller]}##{r[:action]}" ] }).to eq([
        [ "y", "/y", "p#s" ], [ "z", "/z", "p#s" ]
      ])
    end

    it "counts a method called with an argument it cannot read, or one that calls itself, as not expanded" do
      results = routes_for(<<~'RUBY')
        Rails.application.routes.draw do
          def versioned(v)
            get v, to: "ping#show"
          end
          def loop_routes
            loop_routes
          end
          versioned ENV["V"]
          loop_routes
        end
      RUBY

      expect(results.select { |r| r[:type] == :route }).to be_empty
      expect(results.count { |r| r[:type] == :dynamic }).to eq(2)
    end

    it "says which condition a route is drawn under" do
      records = route_records(<<~RUBY)
        Rails.application.routes.draw do
          if Rails.env.development?
            get "dev_only", to: "posts#index"
          else
            get "prod_only", to: "posts#index"
          end
          unless ENV["ENABLE_BETA"]
            get "stable", to: "posts#index"
          end
          get "beta", to: "posts#index" if ENV["ENABLE_BETA"]
          get "always", to: "posts#index"
        end
      RUBY

      expect(records.to_h { |r| [ r[:path], r[:condition] ] }).to eq(
        "/dev_only" => "if Rails.env.development?",
        "/prod_only" => "unless Rails.env.development?",
        "/stable" => 'unless ENV["ENABLE_BETA"]',
        "/beta" => 'if ENV["ENABLE_BETA"]',
        "/always" => nil
      )
    end

    it "says which && or || guard a route is drawn under" do
      records = route_records(<<~RUBY)
        Rails.application.routes.draw do
          Rails.env.local? && get("andand", to: "posts#andand")
          ENV["OFF"] || get("oror", to: "posts#oror")
          get "always", to: "posts#index"
        end
      RUBY

      expect(records.to_h { |r| [ r[:path], r[:condition] ] }).to eq(
        "/andand" => "if Rails.env.local?", "/oror" => 'unless ENV["OFF"]', "/always" => nil
      )
    end

    it "says which case branch a route is drawn under" do
      records = route_records(<<~RUBY)
        Rails.application.routes.draw do
          case Rails.env
          when "development", "test"
            get "dev", to: "posts#index"
          when "staging" then get "stage", to: "posts#index"
          else
            get "prod", to: "posts#index"
          end
          case
          when ENV["BETA"]
            get "beta", to: "posts#index"
          end
          get "always", to: "posts#index"
        end
      RUBY

      expect(records.to_h { |r| [ r[:path], r[:condition] ] }).to eq(
        "/dev" => 'when Rails.env is "development", "test"',
        "/stage" => 'when Rails.env is "staging"',
        "/prod" => 'when Rails.env is none of "development", "test", "staging"',
        "/beta" => 'if ENV["BETA"]',
        "/always" => nil
      )
    end
  end

  it "reads a constraint it cannot evaluate as written, and skips one that is not a hash" do
    records = route_records(<<~'RUBY')
      Rails.application.routes.draw do
        get "/a/:id", to: "a#show", constraints: { id: /[/ }
        get "/b/:id", to: "b#show", constraints: { id: ID_FORMAT, subdomain: SUB }
        get "/c", to: "c#show", constraints: nil
        constraints AdminConstraint.new do
          get "/d", to: "d#show"
        end
        constraints "x" do
          get "/e", to: "e#show"
        end
      end
    RUBY

    expect(records.to_h { |r| [ r[:path], r[:constraints] ] }).to eq(
      "/a/:id" => "{id: /[/}", "/b/:id" => "{id: ID_FORMAT}", "/c" => nil, "/d" => nil, "/e" => nil
    )
  end

  it "reads the defaults a bare defaults block sets and the format a route requires" do
    records = route_records(<<~'RUBY')
      Rails.application.routes.draw do
        defaults format: :json do
          get "stats", to: "pages#stats"
        end
        get "/opt", to: "photos#opt", format: true
        get "/re", to: "photos#re", format: /json|xml/
        get "/str", to: "photos#str", format: "json"
        scope format: true do
          get "/inner", to: "photos#inner"
          get "/f", to: "photos#f", format: false
        end
        get "/plain", to: "photos#plain"
      end
    RUBY

    expect(records.to_h { |r| [ r[:path], r[:constraints] ] }).to eq(
      "/stats" => "{format: :json}",
      "/opt.:format" => "{format: /.+/}",
      "/re" => "{format: /json|xml/}",
      "/str" => '{format: /json/}',
      "/inner.:format" => "{format: /.+/}",
      "/f" => nil,
      "/plain" => nil
    )
  end

  # Rails runs the block once per element; a later pass's name that is taken stays unnamed (Mapper#name_for_action).
  describe "a block over a literal list" do
    def rows(source)
      route_records(source).map { |r| [ r[:verb], r[:path], "#{r[:controller]}##{r[:action]}", r[:name] ] }
    end

    it "draws the block's routes once per element" do
      expect(rows('Rails.application.routes.draw do
        %w[pages p].each do |root_path|
          resources :widgets, only: %i[index update], path: root_path do
            post "ping"
            collection { get "search" }
          end
          get "#{root_path}/by-id/:id" => "widgets#show"
          scope path: "#{root_path}/:name" do
            get "activity" => "widgets#show"
          end
        end
      end')).to eq([
        [ "POST", "/pages/:widget_id/ping", "widgets#ping", "widget_ping" ],
        [ "GET", "/pages/search", "widgets#search", "search_widgets" ],
        [ "GET", "/pages", "widgets#index", "widgets" ],
        [ "PATCH", "/pages/:id", "widgets#update", "widget" ],
        [ "PUT", "/pages/:id", "widgets#update", nil ],
        [ "GET", "/pages/by-id/:id", "widgets#show", nil ],
        [ "GET", "/pages/:name/activity", "widgets#show", "activity" ],
        [ "POST", "/p/:widget_id/ping", "widgets#ping", nil ],
        [ "GET", "/p/search", "widgets#search", nil ],
        [ "GET", "/p", "widgets#index", nil ],
        [ "PATCH", "/p/:id", "widgets#update", nil ],
        [ "PUT", "/p/:id", "widgets#update", nil ],
        [ "GET", "/p/by-id/:id", "widgets#show", nil ],
        [ "GET", "/p/:name/activity", "widgets#show", nil ]
      ])
    end

    it "binds each_with_index's element, a symbol list's element, and a rocket key" do
      expect(rows('Rails.application.routes.draw do
        %w[members m].each_with_index do |root_path, index|
          get "#{root_path}/session" => "members#session_info"
          post "#{root_path}/ping" => "members#ping", :as => :"#{root_path}_pinged"
        end
        %w[about info].each do |page|
          get page => "static#show", :as => page
        end
        %i[alpha beta].each { |kind| get "kinds/#{kind}", to: "kinds#show" }
        %w[diff].each { |action| get "changes/#{action}", controller: "revisions", action:, as: "#{action}_revision" }
      end')).to eq([
        [ "GET", "/members/session", "members#session_info", "members_session" ],
        [ "POST", "/members/ping", "members#ping", "members_pinged" ],
        [ "GET", "/m/session", "members#session_info", "m_session" ],
        [ "POST", "/m/ping", "members#ping", "m_pinged" ],
        [ "GET", "/about", "static#show", "about" ],
        [ "GET", "/info", "static#show", "info" ],
        [ "GET", "/kinds/alpha", "kinds#show", "kinds_alpha" ],
        [ "GET", "/kinds/beta", "kinds#show", "kinds_beta" ],
        [ "GET", "/changes/diff", "revisions#diff", "diff_revision" ]
      ])
    end

    # Rails draws /z twice, then /cq and /dq: a pass that writes its variable no longer holds the element.
    it "does not unroll a block that writes its own variable" do
      results = routes_for('Rails.application.routes.draw do
        %w[a b].each do |x|
          x = "z"
          get x, to: "pages#show"
        end
        %w[c d].each_with_index do |y, i|
          y += "q"
          get y, to: "pages#show"
        end
      end')
      expect(results.map { |r| [ r[:type], r[:macro] ] }).to eq([ %i[dynamic get], %i[dynamic get] ])
    end

    # A live RouteSet draws /a to /j: each `x` written below is another variable of the same name.
    it "unrolls a block whose inner block, block-local, method or lambda has its own variable of that name" do
      expect(rows('Rails.application.routes.draw do
        %w[a b].each do |x|
          [1].each { |x| x = 2 }
          get x, to: "pages#show"
        end
        %w[c d].each do |x|
          [1].each { |n; x| x = 2 }
          get x, to: "pages#show"
        end
        %w[e f].each do |x|
          def helper(x)
            x = 1
          end
          get x, to: "pages#show"
        end
        %w[g h].each do |x|
          def other
            x = "q"
          end
          get x, to: "pages#show"
        end
        %w[i j].each do |x|
          keep = ->(x) { x << "z" }
          get x, to: "pages#show"
        end
      end').map { |row| row[1] }).to eq(%w[/a /b /c /d /e /f /g /h /i /j])
    end

    # A live RouteSet draws /z four times, then /ez to /nz: each pass changes the string it was given.
    it "does not unroll a block that writes its variable from an inner block or by index, or hands it on" do
      results = routes_for('Rails.application.routes.draw do
        def add_z(s)
          s << "z"
        end
        %w[a b].each do |x|
          [1].each { x = "z" }
          get x, to: "pages#show"
        end
        %w[c d].each do |x|
          x[0] = "z"
          get x, to: "pages#show"
        end
        %w[e f].each do |x|
          x[0] += "z"
          get x, to: "pages#show"
        end
        %w[g h].each do |x|
          y = x
          y << "z"
          get x, to: "pages#show"
        end
        %w[i j].each do |x|
          list = [x]
          list[0] << "z"
          get x, to: "pages#show"
        end
        %w[k l].each do |x|
          add_z(x)
          get x, to: "pages#show"
        end
        %w[m n].each do |x|
          x.tap { |s| s << "z" }
          get x, to: "pages#show"
        end
      end')
      expect(results.map { |r| [ r[:type], r[:macro] ] }).to eq([ %i[dynamic get] ] * 5 + [ %i[dynamic add_z], %i[dynamic get], %i[dynamic get] ])
    end

    # A live RouteSet draws /admin/items, /staff/items and /home, then /a, /a/extra, /b, /b/extra, then /a/extra, /b/extra for PAGES = %w[a b].
    it "walks the body of a loop it does not unroll, so a call into a method of the file counts" do
      results = routes_for('Rails.application.routes.draw do
        def section(name)
          namespace name do
            resources :items, only: :index
          end
        end
        def extra(s)
          get "#{s}/extra", to: "pages#show"
        end
        %w[admin staff].each { |s| section(s) }
        get "home", to: "pages#home"
        %w[a b].each do |x|
          get x, to: "pages#show"
          extra(x)
        end
        PAGES.each { |x| extra(x) }
      end')
      expect(results.map { |r| r[:type] == :route ? r[:path] : r[:macro] }).to eq(
        [ "/admin/items", "/staff/items", "/home", "/a", "/a/extra", "/b", "/b/extra", :extra ]
      )
    end

    # A live RouteSet draws two routes for each iterator, whose block Ruby runs while the routes are drawn;
    # Sidekiq::Web.use keeps its block for the requests it answers.
    it "counts a call to a method of the file inside any iterator it does not unroll" do
      results = routes_for(<<~ROUTES)
        Rails.application.routes.draw do
          def sec(s)
            get s.to_s, to: "pages#show"
          end
          LOC.each_key { |l| sec(l) }
          LOC.each_pair { |l, _| sec(l) }
          2.times { |i| sec("t\#{i}") }
          PAGES.each_slice(1) { |a| sec(a.first) }
          PAGES.map { |x| sec(x) }
          PAGES.each.with_index { |x, i| sec(x) }
          Sidekiq::Web.use(Rack::Auth::Basic) { |user, _| sec(user) }
        end
      ROUTES

      expect(results.map { |r| [ r[:type], r[:macro], r[:location] ] }).to eq(
        [ 5, 6, 7, 8, 9, 10 ].map { |line| [ :dynamic, :sec, line ] }
      )
    end

    # A live RouteSet draws each of these once per pass, the later copies unnamed, and /t once from tap.
    it "counts every route a block Ruby runs more than once draws when the walk does not replay its passes" do
      results = routes_for(<<~ROUTES)
        Rails.application.routes.draw do
          def draw_x
            get "x", to: "pages#show"
          end
          2.times { draw_x }
          2.times { get "y", to: "pages#show" }
          LOC.each_key { |l| resources :posts, only: :index }
          LOC.keys.each { |l| get "z", to: "pages#show" }
          %w[a b].each { get "w", to: "pages#show" }
          namespace :a do
            LOC.each_key { scope "s" do get "v", to: "pages#show" end }
          end
          PRE.tap { get "t", to: "pages#show" }
        end
      ROUTES

      expect(results.map { |r| r[:type] == :route ? r[:path] : [ r[:macro], r[:location] ] }).to eq(
        [ [ :draw_x, 5 ], [ :get, 6 ], [ :resources, 7 ], [ :get, 8 ], [ :get, 9 ], [ :scope, 11 ], "/t" ]
      )
    end

    # A live RouteSet serves /hc and each /<l>/hc with HealthCheck, which MountListener lists; /lam is a lambda.
    it "leaves a mount or a route to a Rack app inside a repeated block to the mount list, and counts one only a boot can read" do
      results = routes_for(<<~ROUTES)
        Rails.application.routes.draw do
          2.times { mount HealthCheck, at: "/hc" }
          LIST.each { |l| get "\#{l}/hc", to: HealthCheck }
          2.times { mount ->(env) { [200, {}, []] }, at: "/lam" }
        end
      ROUTES

      expect(results.map { |r| [ r[:type], r[:macro], r[:location] ] }).to eq([ [ :dynamic, :mount, 4 ] ])
    end

    # A live RouteSet draws /x once, from the tap block Ruby runs once; define_singleton_method only keeps its block,
    # which is Object's method on every collection, not one of their iterators.
    it "walks a run-once block in place and leaves a block an Object method keeps alone" do
      results = routes_for(<<~ROUTES)
        Rails.application.routes.draw do
          def draw_x
            get "x", to: "pages#show"
          end
          PRE.define_singleton_method(:m) { draw_x }
          PRE.tap { draw_x }
        end
      ROUTES

      expect(results.map { |r| [ r[:type], r[:path], r[:name] ] }).to eq([ [ :route, "/x", "x" ] ])
    end

    # Ruby runs index_by's block once per element during the call; a process that loaded the gem before
    # ActiveSupport's Enumerable extensions reads the same routes file the same way.
    it "counts the routes of a collection's block method whatever the process loaded before the gem" do
      script = <<~RUBY
        require "rails_ai_context"
        listener = RailsAiContext::Introspectors::Listeners::RoutesDslListener.new
        source = "Rails.application.routes.draw do\n  LIST.index_by { get 'x', to: 'p#s' }\nend\n"
        RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
        print listener.results.map { |r| r[:macro] }.inspect
      RUBY
      out, status = Open3.capture2(RbConfig.ruby, "-I", File.expand_path("../../../../../lib", __dir__), "-e", script)

      expect([ out, status.success? ]).to eq([ "[:get]", true ])
    end

    # A live RouteSet draws /x and /y: a bare tap or yield_self runs its block once on the mapper.
    it "walks a receiverless tap or yield_self block in place" do
      records = route_records(<<~ROUTES)
        Rails.application.routes.draw do
          tap { get "x", to: "pages#show" }
          yield_self { get "y", to: "pages#show" }
        end
      ROUTES

      expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([ [ "/x", "x" ], [ "/y", "y" ] ])
    end

    # A live RouteSet draws every one of these: tap, then and yield_self hand their block the mapper.
    it "draws the calls on the mapper a tap or yield_self block takes as its parameter" do
      records = route_records(<<~ROUTES)
        Rails.application.routes.draw do
          tap { |m| m.get "a", to: "pages#show" }
          self.tap do |m|
            get "b", to: "pages#show"
            m.get "c", to: "pages#show"
          end
          yield_self { |m| m.namespace(:admin) { m.get "d", to: "pages#show" } }
          tap { |m| m.then { |n| n.get "e", to: "pages#show" } }
          tap { _1.get "f", to: "pages#show" }
        end
      ROUTES

      expect(records.map { |r| [ r[:path], r[:name] ] }).to eq(
        [ [ "/a", "a" ], [ "/b", "b" ], [ "/c", "c" ], [ "/admin/d", "admin_d" ], [ "/e", "e" ], [ "/f", "f" ] ]
      )
    end

    # A live RouteSet on 7.0 and 8.1 draws /op and /pp: tap yields the mapper, which a lone optional parameter takes,
    # and a required one after an optional one takes first.
    it "draws the calls on an optional parameter of a tap block on the mapper" do
      records = route_records(<<~ROUTES)
        Rails.application.routes.draw do
          tap { |m = 1| m.get "op", to: "pages#show" }
          tap { |n = 1, m| m.get "pp", to: "pages#show"; n.get "nn" }
        end
      ROUTES

      expect(records.map { |r| [ r[:path], r[:name] ] }).to eq([ [ "/op", "op" ], [ "/pp", "pp" ] ])
    end

    # A live RouteSet draws /w: the block's parameter is 1, and its receiverless call is on the mapper.
    it "leaves a call on the parameter of a tap on another object alone" do
      records = route_records(<<~ROUTES)
        Rails.application.routes.draw do
          1.tap { |m| m.get "v"; get "w", to: "pages#show" }
        end
      ROUTES

      expect(records.map { |r| r[:path] }).to eq([ "/w" ])
    end

    # A live RouteSet draws /kz and /lz both times: the helper changes the string through another one.
    it "does not unroll a block that hands its variable to a method that changes it through another" do
      results = routes_for('Rails.application.routes.draw do
        def add_z(s)
          s << "z"
        end
        def wrap(t)
          add_z(t)
        end
        %w[k l].each do |x|
          wrap(x)
          get x, to: "pages#show"
        end
      end')
      expect(results.map { |r| [ r[:type], r[:macro] ] }).to eq([ %i[dynamic wrap], %i[dynamic get] ])
    end

    # Symbols and frozen strings cannot change, so a live RouteSet draws /a and /b for each list; /z twice for the last.
    it "unrolls a list that cannot be changed whatever the block does with its variable, unless it assigns it" do
      symbols = 'Rails.application.routes.draw do
        %i[a b].each do |x|
          d = { page: x }
          @y = x
          x.to_s.each_char { |c| c }
          get x, to: "pages#show", defaults: d
        end
        %i[q r].each do |x|
          x = :z
          get x, to: "pages#show"
        end
      end'
      frozen = "# frozen_string_literal: true\n" + symbols.gsub("%i[", "%w[").sub("x.to_s", "x")
      [ symbols, frozen ].each do |source|
        results = routes_for(source)
        expect(results.map { |r| r[:type] == :route ? r[:path] : r[:macro] }).to eq([ "/a", "/b", :get ])
      end
    end

    # A live RouteSet draws a changed path for each of these (/az and /bz, or /z twice for the index write):
    # the string ends up changed through what holds it.
    it "does not unroll a block that changes its variable through an alias, a holder, a block or a lambda" do
      bodies = [
        'y = true ? x : "q"; y << "z"', 'y = x || "q"; y << "z"', 'y = x.presence || "q"; y << "z"',
        'y = x.itself; y << "z"', 'x.to_s << "z"', 'h = {}; h[:k] = x; h[:k] << "z"', 'l = []; l << x; l.last << "z"',
        '[x].each { |s| s << "z" }', 'fix = ->(s) { s << "z" }; fix.(x)', 'x[0], b = "z", 1',
        'x => y; y << "z"', 'x in y; y << "z"', 'o = Struct.new(:v).new; o.v = x; o.v << "z"'
      ]
      bodies.each do |body|
        results = routes_for("Rails.application.routes.draw do\n  %w[a b].each do |x|\n    #{body}\n    get x, to: \"pages#show\"\n  end\nend\n")
        expect(results.map { |r| [ r[:type], r[:macro] ] }).to eq([ %i[dynamic get] ]), body
      end
    end

    # A live RouteSet draws /a and /b: a new string made from the variable leaves it as it was.
    it "unrolls a block that only reads its variable into new values" do
      expect(rows('Rails.application.routes.draw do
        %w[a b].each do |x|
          name = "#{x}_page"
          up = x.upcase
          /(?<first>.)/ =~ x
          get x, to: "pages#show"
        end
      end').map { |row| row[1] }).to eq(%w[/a /b])
    end

    it "reads a bound element in only: and except: as the literal it is" do
      expect(rows('Rails.application.routes.draw do
        %i[index show].each { |a| resources :posts, only: [a] }
        %w[create].each { |a| resources :notes, only: a }
        %i[show].each { |a| resource :profile, except: [a, :new, :edit, :create] }
      end')).to eq([
        [ "GET", "/posts", "posts#index", "posts" ],
        [ "GET", "/posts/:id", "posts#show", "post" ],
        [ "POST", "/notes", "notes#create", "notes" ],
        [ "PATCH", "/profile", "profiles#update", "profile" ],
        [ "PUT", "/profile", "profiles#update", nil ],
        [ "DELETE", "/profile", "profiles#destroy", nil ]
      ])
    end

    # A concern's body and a method's body read the variables of where they are written.
    it "binds a concern defined in the block wherever it is applied, and nothing in a method it calls" do
      results = routes_for('Rails.application.routes.draw do
        %w[photos videos].each do |kind|
          concern :reviewable do
            get kind, to: "media#show"
          end
          resources :posts, only: [] do
            concerns :reviewable
          end
          scope "inner" do
            resources :items, only: [] do
              member { concerns :reviewable }
            end
          end
        end
        def extra
          kind = "fixed"
          get kind, to: "media#extra"
        end
        %w[one].each { |kind| extra }
      end')
      expect(results.select { |r| r[:type] == :route }.map { |r| [ r[:path], r[:name] ] }).to eq([
        [ "/posts/:post_id/photos", "post_photos" ],
        [ "/inner/items/:id/photos", "photos_item" ],
        [ "/posts/:post_id/videos", "post_videos" ],
        [ "/inner/items/:id/videos", "videos_item" ]
      ])
    end

    # Mapper#draw reads "#{name}.rb", so each pass draws its element's file.
    it "draws the file each element names" do
      draws = routes_for('Rails.application.routes.draw do
        %w[admin api].each { |file| draw file }
      end').select { |r| r[:macro] == :draw }
      expect(draws.map { |r| r[:target] }).to eq(%i[admin api])
    end

    # A live RouteSet draws /a and /b for Section.names = %w[a b]; a path the walk cannot read is a construct it could not expand.
    it "leaves a list it cannot read drawn once, its value unknown" do
      records = routes_for('Rails.application.routes.draw do
        Section.names.each { |name| resources :widgets, only: :index, path: name }
      end')
      expect(records).to eq([ { type: :dynamic, macro: :resources, location: 2 } ])
    end
  end

  # Each expectation below is what ActionDispatch::Routing::RouteSet#draw gives for the same source, Rails 7.0 to 8.1.
  describe "namespace options and as: nil" do
    def drawn(source, **options)
      listener = described_class.new(**options)
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      listener.results.select { |r| r[:type] == :route }.map { |r| [ r[:name], r[:verb], r[:path], "#{r[:controller]}##{r[:action]}" ] }
    end

    it "draws a nested resource's member routes shallow under a namespace given shallow: true" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          namespace :admin, shallow: true do
            resources :shops, only: [] do
              resources :items, only: %i[index show]
            end
          end
        end
      RUBY

      expect(routes).to eq([
        [ "admin_shop_items", "GET", "/admin/shops/:shop_id/items", "admin/items#index" ],
        [ "admin_item", "GET", "/admin/items/:id", "admin/items#show" ]
      ])
    end

    it "gives a verb route with as: nil no name, and leaves the name free for a later route" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          root to: "home#show", as: nil
          get "a", to: "b#c", as: nil
          post "webhooks/stripe", to: "webhooks#stripe", as: nil
          resources :posts, only: [] do
            get :preview, on: :member, as: nil
          end
          resources :things, only: :index, as: nil
          get "a", to: "b#d"
        end
      RUBY

      expect(routes).to eq([
        [ nil, "GET", "/", "home#show" ],
        [ nil, "GET", "/a", "b#c" ],
        [ nil, "POST", "/webhooks/stripe", "webhooks#stripe" ],
        [ nil, "GET", "/posts/:id/preview", "posts#preview" ],
        [ "things", "GET", "/things", "things#index" ],
        [ "a", "GET", "/a", "b#d" ]
      ])
    end

    it "gives a namespace with as: nil no name prefix, and one with path: nil no path" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          namespace :admin, as: nil do
            resources :posts, only: :index
          end
          namespace :ops, path: nil do
            resources :jobs, only: :index
          end
        end
      RUBY

      expect(routes).to eq([
        [ "posts", "GET", "/admin/posts", "admin/posts#index" ],
        [ "ops_jobs", "GET", "/jobs", "ops/jobs#index" ]
      ])
    end

    it "claims no _index suffix for a resource whose as: is a constant" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          resources :photos, as: NAME, only: %i[index show]
        end
      RUBY

      expect(routes.map(&:first)).to eq([ "[INFERRED]", "[INFERRED]" ])
    end

    # Rails' merge_as_scope gives "parent_" for a nil `as` under a named scope, on 7.0 to 8.1.
    it "keeps the outer name and an underscore for as: nil under a named scope, and the shallow prefix likewise" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          namespace :api do
            namespace :admin, as: nil do
              resources :posts, only: :index
              resources :boards, only: [], shallow: true do
                resources :notes, only: :show
              end
            end
            scope as: nil do
              resources :tags, only: :index
              resources :lists, only: [], shallow: true do
                resources :cards, only: :show
              end
            end
            namespace :a, as: nil do
              namespace :b, as: nil do
                resources :pins, only: :index
              end
            end
          end
          namespace :top, as: nil do
            namespace :inner do
              resources :xs, only: :index
            end
          end
          scope as: nil do
            resources :items, only: :index
          end
        end
      RUBY

      expect(routes.map { |name, _, path| [ name, path ] }).to eq([
        [ "api__posts", "/api/admin/posts" ],
        [ "api__note", "/api/admin/notes/:id" ],
        [ "api__tags", "/api/tags" ],
        [ "api__card", "/api/cards/:id" ],
        [ "api___pins", "/api/a/b/pins" ],
        [ "inner_xs", "/top/inner/xs" ],
        [ "items", "/items" ]
      ])
    end

    it "keeps the outer name and an underscore for scope as: nil in a resource's block" do
      routes = drawn(<<~RUBY)
        Rails.application.routes.draw do
          namespace :api do
            resources :boards, only: [] do
              scope as: nil do
                get :x
              end
            end
          end
        end
      RUBY

      expect(routes.map { |name, _, path| [ name, path ] }).to eq([ [ "api__board_x", "/api/boards/:board_id/x" ] ])
    end

    # Rails 8.1's namespace fills a nil module: with the namespace's name; before 8.1 an explicit nil means no module.
    it "routes a namespace given module: nil to the bare controller before Rails 8.1, and to the namespaced one on 8.1" do
      source = <<~RUBY
        Rails.application.routes.draw do
          namespace :v1, module: nil do
            get "ping", to: "pings#show"
            resources :posts, only: :index
          end
        end
      RUBY

      expect(drawn(source, before_8_1: true)).to eq([
        [ "v1_ping", "GET", "/v1/ping", "pings#show" ],
        [ "v1_posts", "GET", "/v1/posts", "posts#index" ]
      ])
      expect(drawn(source).map(&:last)).to eq([ "v1/pings#show", "v1/posts#index" ])
    end

    # Before 8.1, Rails joins the outer module with the nil one and routes to `api//pings`, a controller no app defines.
    it "counts a namespace given module: nil inside another module as a shape it cannot place before Rails 8.1" do
      source = <<~RUBY
        Rails.application.routes.draw do
          namespace :api do
            namespace :v1, module: nil do
              get "ping", to: "pings#show"
            end
          end
        end
      RUBY
      listener = described_class.new(before_8_1: true)
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

      expect(listener.results.map { |r| r[:type] }).to eq([ :dynamic ])
      expect(drawn(source)).to eq([ [ "api_v1_ping", "GET", "/api/v1/ping", "api/v1/pings#show" ] ])
    end
  end
end
