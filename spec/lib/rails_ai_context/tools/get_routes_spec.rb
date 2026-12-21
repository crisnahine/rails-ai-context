# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetRoutes do
  before { described_class.reset_cache! }

  let(:by_controller) do
    {
      "posts" => [
        { verb: "GET", path: "/posts", action: "index", name: "posts" },
        { verb: "GET", path: "/posts/:id", action: "show", name: "post" },
        { verb: "POST", path: "/posts", action: "create", name: nil },
        { verb: "PUT", path: "/posts/:id", action: "update", name: nil },
        { verb: "PATCH", path: "/posts/:id", action: "update", name: nil },
        { verb: "DELETE", path: "/posts/:id", action: "destroy", name: nil }
      ],
      "users" => [
        { verb: "GET", path: "/users", action: "index", name: "users" },
        { verb: "GET", path: "/users/:id", action: "show", name: "user" }
      ],
      "active_storage/blobs" => [
        { verb: "GET", path: "/rails/active_storage/blobs/:signed_id/*filename", action: "show", name: nil }
      ]
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({
      routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [] }
    })
  end

  describe "routes an app draws into a mounted engine" do
    let(:engine_routes) do
      [ { engine: "Shop::Core::Engine", mount: "/shop", routes: [
        { verb: "GET", path: "/shop/admin/orders", controller: "shop/admin/orders", action: "index",
          name: "shop.admin_orders" }
      ] } ]
    end

    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [],
                  mounted_engines: [ { engine: "Shop::Core::Engine", path: "/shop" } ], unrouted_mounts: 1,
                  engine_routes: engine_routes }
      })
    end

    it "names them with the engine, apart from the app's count" do
      text = described_class.call.content.first[:text]

      expect(text).to include("## Routes drawn into mounted engines")
      expect(text).to include("**Shop::Core::Engine** at `/shop`: 1 route, not in the count above")
      expect(text).to include("_A mounted app's own routes are in its table, not in the count above._")
    end

    it "says an engine's own table was not read where it could not be" do
      unread = [ { engine: "PgHero::Engine", mount: "/pghero", routes: [], unavailable: "the engine's own routes are read only with the app booted" } ]
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [], engine_routes: unread }
      })

      text = described_class.call.content.first[:text]

      expect(text).to include("- **PgHero::Engine** at `/pghero`: [UNAVAILABLE: the engine's own routes are read only with the app booted]")
      expect(text).not_to include("Routes drawn into mounted engines")
    end

    it "says an engine mounted at a computed path is mounted" do
      unread = [ { engine: "PgHero::Engine", mount_computed: true, routes: [], unavailable: "the engine's own routes are read only with the app booted" } ]
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [], engine_routes: unread }
      })

      text = described_class.call.content.first[:text]

      expect(text).to include("- **PgHero::Engine** at a path the routes compute:")
      expect(text).not_to include("not mounted")
    end

    # `orders` can name api/v0/orders in the app and shop/admin/orders in an engine's table.
    it "lists the engine's matches beside the app's for a short name, labelled" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 1, api_namespaces: [], engine_routes: engine_routes,
                  by_controller: { "api/v0/orders" => [ { verb: "GET", path: "/api/v0/orders", action: "index", name: "api_v0_orders" } ] } }
      })

      text = described_class.call(controller: "orders").content.first[:text]

      expect(text).to include("`GET` `/api/v0/orders` → index")
      expect(text).to include("# Routes (2 routes)")
      expect(text).to include("## shop/admin/orders (in Shop::Core::Engine's table)")
      expect(text).to include("`GET` `/shop/admin/orders` → index `shop.admin_orders_path`")
    end

    # Engine rows are listed like the app's: detail levels, paging and the
    # helper hints apply to both.
    it "lists engine rows at the detail asked for, with the app rows' hints" do
      groups = [ { engine: "Blog::Engine", routes: [
        { verb: "GET", path: "/posts/:id", controller: "posts", action: "show", name: "blog.post" },
        { verb: "GET", path: "/posts", controller: "posts", action: "index", name: "blog.posts" }
      ] } ]
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 0, by_controller: {}, api_namespaces: [], engine_routes: groups }
      })

      standard = described_class.call(controller: "posts").content.first[:text]
      summary = described_class.call(controller: "posts", detail: "summary").content.first[:text]
      paged = described_class.call(controller: "posts", limit: 1).content.first[:text]

      expect(standard).to include("## posts (in Blog::Engine's table, not mounted by the app's routes)")
      expect(standard).to include("`GET` `/posts/:id` → show `blog.post_path(@record)` [id]")
      expect(summary).to include("**posts (in Blog::Engine's table, not mounted by the app's routes)** - 2 routes")
      expect(paged).not_to include("`/posts` → index")
    end

    it "names the other paths an engine group is mounted at" do
      groups = engine_routes.map { |g| g.merge(also_mounted_at: [ "/shop2" ]) }
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [], engine_routes: groups }
      })

      expect(described_class.call.content.first[:text]).to include("**Shop::Core::Engine** at `/shop` (also `/shop2`): 1 route")
    end

    # An app can mount one engine at three paths inside `namespace :api`.
    it "names the other paths an engine is mounted at in a filtered answer" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/routes.rb"), <<~RUBY)
          Rails.application.routes.draw do
            namespace :api do
              mount FeedProvider::Engine, at: '/feed-v1.6/', as: :legacy_feed_provider_engine
              mount FeedProvider::Engine, at: '/feed-v1.7/', as: :v1_7_feed_provider_engine
              # Latest implemented version:
              mount FeedProvider::Engine, at: '/feed/'
            end
          end

          FeedProvider::Engine.routes.draw do
            resources :enterprises, only: [] do
              resources :catalog_items, only: [:index]
            end
          end
        RUBY
        routes = RailsAiContext::Introspectors::RouteIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(routes: routes)

        text = described_class.call(controller: "feed_provider/catalog_items").content.first[:text]

        expect(text).to include("(in FeedProvider::Engine's table, also mounted at `/api/feed-v1.7`, `/api/feed`)")
        expect(text).to include("`GET` `/api/feed-v1.6/enterprises/:enterprise_id/catalog_items` → index")
      end
    end

    it "says how many constructs an engine group did not expand" do
      groups = engine_routes.map { |g| g.merge(dynamic_routes: 2) }
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [], engine_routes: groups }
      })

      expect(described_class.call.content.first[:text])
        .to include("**Shop::Core::Engine** at `/shop`: 1 route, 2 dynamic constructs not expanded, not in the count above")
    end

    it "says a booted engine group is the engine's whole table" do
      booted = engine_routes.map { |g| g.merge(whole_table: true) }
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [], engine_routes: booted }
      })

      expect(described_class.call.content.first[:text])
        .to include("**Shop::Core::Engine** at `/shop`: 1 route in the engine's whole table, gem-drawn ones included, not in the count above")
    end

    it "answers a controller filter with the engine's routes, named through its proxy" do
      text = described_class.call(controller: "shop/admin/orders").content.first[:text]

      expect(text).to include("Shop::Core::Engine")
      expect(text).to include("`GET` `/shop/admin/orders` → index")
      expect(text).to include("shop.admin_orders")
    end
  end

  # A controller nested under another controller's name has its own class and
  # its own filter chain, and a substring filter swept it in with the parent.
  describe "a fully qualified controller whose name prefixes another" do
    let(:nested_controllers) do
      {
        "api/v1/admin/orders" => [
          { verb: "POST", path: "/api/v1/admin/orders/edit", action: "edit", name: "api_v1_admin_orders_edit" }
        ],
        "api/v1/admin/orders/ai_data" => [
          { verb: "GET", path: "/api/v1/admin/orders/ai_data/availability", action: "availability", name: nil },
          { verb: "GET", path: "/api/v1/admin/orders/ai_data/download", action: "download", name: nil }
        ],
        "api/v1/gift_cards" => [
          { verb: "POST", path: "/api/v1/gift-cards/redeem", action: "redeem", name: nil }
        ]
      }
    end

    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 4, by_controller: nested_controllers, api_namespaces: [] }
      })
    end

    it "answers the exact key with its own routes only" do
      text = described_class.call(controller: "api/v1/admin/orders").content.first[:text]

      expect(text).to include("# Routes (1 route)")
      expect(text).not_to include("ai_data")
    end

    # A short name reaches the controller whose last segment it is, and stops
    # there: `orders` is not the name of `api/v1/admin/orders/ai_data`, whose
    # own short name is `ai_data`.
    it "answers a short name with the controller it names, not the ones it prefixes" do
      text = described_class.call(controller: "orders").content.first[:text]

      expect(text).to include("# Routes (1 route)")
      expect(text).to include("api/v1/admin/orders")
      expect(text).not_to include("ai_data")
    end

    # The needle is segments, not characters: `rders` is no part of any name,
    # and a name of no segments filters nothing.
    it "answers nothing for a name that is not a whole segment" do
      text = described_class.call(controller: "rders").content.first[:text]

      expect(text).to include("No routes for 'rders'")
    end

    it "answers the nested controller by its own short name" do
      text = described_class.call(controller: "ai_data").content.first[:text]

      expect(text).to include("# Routes (2 routes)")
      expect(text).to include("api/v1/admin/orders/ai_data")
    end
  end

  # A Rack app attached in the routes file is counted and then dropped from
  # the body, so the one place it could be found by path named it nowhere.
  describe "a mounted Grape API" do
    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: {
          total_routes: 0, by_controller: {}, api_namespaces: [], unrouted_mounts: 1,
          mounted_engines: [ { engine: "V1::Users", path: "/api" } ],
          grape_endpoints: { "V1::Users" => [
            { verb: "GET", path: "/api/v1/users/:id", params: [ { name: "id", type: "Integer", required: true } ], file: "app/api/v1/users.rb" },
            { verb: "POST", path: "/api/v1/users", params: [], file: "app/api/v1/users.rb" }
          ] }
        }
      })
    end

    it "lists its endpoints under the mount in standard and full" do
      %w[standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]

        expect(text).to include("- **V1::Users** at `/api`\n  - `GET` `/api/v1/users/:id` - params: id (Integer, required)\n  - `POST` `/api/v1/users`"), detail
      end
    end

    it "counts them in the summary" do
      text = described_class.call(detail: "summary").content.first[:text]

      expect(text).to include("- **V1::Users** at `/api` (2 Grape endpoints, listed at detail:\"standard\")")
    end
  end

  describe "an app with mounted Rack endpoints" do
    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: {
          total_routes: 1,
          by_controller: { "posts" => [ { verb: "GET", path: "/posts", action: "index", name: "posts" } ] },
          api_namespaces: [],
          unrouted_mounts: 2,
          mounted_engines: [
            { engine: "MetricsApp", path: "/metrics" },
            { engine: "MetricsAdminApp", path: "/metrics-admin" }
          ]
        }
      })
    end

    it "names each mounted app and the path it answers on" do
      text = described_class.call.content.first[:text]

      expect(text).to include("## Mounted Apps (2)")
      expect(text).to include("- **MetricsApp** at `/metrics`")
      expect(text).to include("- **MetricsAdminApp** at `/metrics-admin`")
    end

    it "names them at every detail level" do
      %w[summary standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]

        expect(text).to include("## Mounted Apps (2)"), detail
        expect(text).to include("- **MetricsApp** at `/metrics`"), detail
      end
    end

    it "counts them in the header without calling them engines" do
      text = described_class.call.content.first[:text]

      expect(text).to include("2 mounted apps")
      expect(text).not_to include("engine mount")
    end

    it "leaves them out of a filtered answer" do
      text = described_class.call(controller: "posts").content.first[:text]

      expect(text).not_to include("Mounted Apps")
    end
  end

  describe ".call with no params" do
    it "defaults to standard detail and filters framework routes" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("posts")
      expect(text).to include("users")
      expect(text).not_to include("active_storage")
    end

    it "names each route's helper, as the description says the default detail does" do
      expect(described_class.description_value).to include("default detail names each route's helper")
      expect(described_class.call.content.first[:text]).to include("`posts_path`")
    end
  end

  describe ".call with app_only:false" do
    it "includes framework routes" do
      result = described_class.call(app_only: false, detail: "full")
      text = result.content.first[:text]
      expect(text).to include("active_storage")
    end

    # Only `full` was covered here, and only `full` listed from the unfiltered
    # set. The default `standard` render re-split the routes and listed the app
    # ones alone, so the header counted 50 above a body of 24.
    it "includes framework routes at the default detail level" do
      result = described_class.call(app_only: false)
      text = result.content.first[:text]
      expect(text).to include("active_storage")
    end

    it "lists as many routes as the header counts" do
      result = described_class.call(app_only: false, limit: 1000)
      text = result.content.first[:text]
      header_count = text[/\A# Routes \((\d+) routes?/, 1].to_i
      listed = text.scan(/^- `/).size
      expect(listed).to eq(header_count)
    end

    # Sorted plainly, action_mailbox/ and active_storage/ lead the alphabet.
    # On an app with more framework routes than the page limit, the app's own
    # would paginate out of sight and a caller reading page one would conclude
    # the app defines no routes.
    it "lists the app's own routes before framework routes" do
      result = described_class.call(app_only: false, limit: 1)
      text = result.content.first[:text]
      first_controller = text[/^## (.+)$/, 1]
      expect(RailsAiContext::Tools::GetRoutes.framework_controller?(first_controller)).to be(false)
    end

    it "lists the app's own routes before framework routes at full detail" do
      result = described_class.call(app_only: false, detail: "full", limit: 1)
      text = result.content.first[:text]
      first_row = text.lines.find { |line| line.start_with?("| ") && !line.start_with?("| Verb") }
      expect(first_row).to include("posts#")
      expect(first_row).not_to include("active_storage/")
    end
  end

  describe "routes the app's own route files declare" do
    before do
      by_controller["devise/sessions"] = [
        { verb: "GET", path: "/users/sign_in", action: "new", name: "new_user_session" },
        { verb: "POST", path: "/users/sign_in", action: "create", name: "user_session" }
      ]
      by_controller["rails/health"] = [ { verb: "GET", path: "/up", action: "show", name: "rails_health_check" } ]
    end

    # devise_for and the health check every new app writes are declared in
    # config/routes.rb; hiding them as framework routes left an app's sign-in
    # routes named nowhere by default.
    it "lists them with the app's routes" do
      text = described_class.call.content.first[:text]

      expect(text).to include("## devise/sessions", "`new_user_session_path`", "## rails/health")
      expect(text).to include("excluding 1 framework route")
    end

    it "finds a framework controller asked for by name, app_only or not" do
      text = described_class.call(controller: "active_storage/blobs").content.first[:text]

      expect(text).to include("## active_storage/blobs")
      expect(text).not_to include("No routes")
    end
  end

  describe ".call with app_only:true" do
    it "says how to see the routes it hid" do
      result = described_class.call(app_only: true)
      text = result.content.first[:text]
      expect(text).to match(/app_only/)
    end

    it "lists as many routes as the header counts" do
      result = described_class.call(app_only: true, limit: 1000)
      text = result.content.first[:text]
      header_count = text[/\A# Routes \((\d+) routes?/, 1].to_i
      listed = text.scan(/^- `/).size
      expect(listed).to eq(header_count)
    end
  end

  describe "the framework count read from source" do
    let(:static_routes) do
      { total_routes: 2, confidence: RailsAiContext::Confidence::STATIC, api_namespaces: [],
        by_controller: { "posts" => [ { verb: "GET", path: "/posts", action: "index", name: "posts" } ],
                         "rails/info" => [ { verb: "GET", path: "/rails/info/routes", action: "routes", name: "rails_info_routes" } ] } }
    end

    before { allow(described_class).to receive(:cached_context).and_return({ routes: static_routes }) }

    it "says it covers only the app's route files" do
      %w[summary standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]

        expect(text).to include("excluding 1 framework route drawn in the app's route files")
        expect(text).to include(described_class::GEM_DRAWN_NOTE)
      end
    end

    it "names the engines right after the routes they draw" do
      expect(described_class.call.content.first[:text]).to include(
        "_Read from source: routes Rails' engines and gems draw at boot (Active Storage, Action Mailbox, conductor) " \
        "are read only with the app booted, so no count here includes them._"
      )
    end

    it "says so even when the app's files draw no framework route" do
      static_routes[:by_controller].delete("rails/info")

      expect(described_class.call.content.first[:text]).to include(described_class::GEM_DRAWN_NOTE)
    end

    it "is not said of a booted table, or of one controller's routes" do
      expect(described_class.call(controller: "posts").content.first[:text]).not_to include(described_class::GEM_DRAWN_NOTE)
      static_routes.delete(:confidence)
      text = described_class.call.content.first[:text]
      expect(text).to include("excluding 1 framework route)")
      expect(text).not_to include(described_class::GEM_DRAWN_NOTE)
    end
  end

  describe "a route drawn under a condition" do
    before do
      allow(described_class).to receive(:cached_context).and_return({ routes: { total_routes: 1, api_namespaces: [], by_controller: {
        "posts" => [ { verb: "GET", path: "/dev_only", action: "index", name: "dev_only", condition: "if a || b" } ]
      } } })
    end

    it "names the condition at every listing level" do
      expect(described_class.call.content.first[:text]).to include("- `GET` `/dev_only` → index `dev_only_path` (`if a || b`)")
      expect(described_class.call(detail: "full").content.first[:text])
        .to include("| GET | `/dev_only` (`if a \\|\\| b`) | posts#index | dev_only |")
    end
  end

  describe "a route with constraints" do
    before do
      allow(described_class).to receive(:cached_context).and_return({ routes: { total_routes: 2, api_namespaces: [], by_controller: {
        "status" => [ { verb: "GET", path: "/status", action: "show", name: "status", constraints: '{subdomain: "api"}' } ],
        "photos" => [ { verb: "GET", path: "/photos/:id", action: "show", constraints: '{id: /[A-Z]\d{5}|x/}' } ]
      } } })
    end

    it "prints them beside the path at full detail only" do
      full = described_class.call(detail: "full").content.first[:text]

      expect(full).to include('| GET | `/status` `{subdomain: "api"}` | status#show | status |')
      expect(full).to include('| GET | `/photos/:id` `{id: /[A-Z]\d{5}\|x/}` | photos#show | - |')
      expect(described_class.call.content.first[:text]).not_to include("subdomain")
    end
  end

  describe "a route with a glob segment" do
    it "passes a glob segment to the helper, since Rails requires it" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 1, api_namespaces: [],
                  by_controller: { "pages" => [ { verb: "GET", path: "/docs/*section", action: "doc", name: "doc" } ] } }
      })

      text = described_class.call(controller: "pages").content.first[:text]

      expect(text).to include("`GET` `/docs/*section` → doc `doc_path(:section)` [section]")
    end
  end

  describe "PUT/PATCH deduplication" do
    it "combines PUT and PATCH into a single entry" do
      result = described_class.call(controller: "posts", detail: "full")
      text = result.content.first[:text]
      expect(text).to include("| PATCH\\|PUT | `/posts/:id` | posts#update | - |")
    end

    it "keeps each full-detail table row to four cells" do
      rows = described_class.call(detail: "full").content.first[:text].lines.grep(/\A\| /)

      expect(rows.map { |row| row.strip.split(/(?<!\\)\|/).size - 1 }.uniq).to eq([ 4 ])
    end
  end

  describe ".call with unknown detail level" do
    it "reads an invalid detail level as the default, and says so" do
      text = described_class.call(detail: "invalid").content.first[:text]

      expect(text).to start_with(described_class.call(detail: "standard").content.first[:text])
      expect(text).to include("invalid")
      expect(text).to include("not a valid `detail`")
    end
  end

  describe ".call with controller filter not matching" do
    it "returns no-routes message with available controllers" do
      result = described_class.call(controller: "zzz_nonexistent")
      text = result.content.first[:text]
      expect(text).to include("No routes for")
      expect(text).to include("posts")
    end

    # MCP clients send an empty string for an optional argument they leave
    # unset, which is no filter at all.
    it "reads a blank name as no filter" do
      expect(described_class.call(controller: " ").content.first[:text])
        .to eq(described_class.call.content.first[:text])
    end

    # All suffix, it normalizes to no segments, and no segments match no
    # route key.
    it "answers no routes for a name that is only the controller suffix" do
      text = described_class.call(controller: "_controller").content.first[:text]

      expect(text).to include("No routes for '_controller'")
    end
  end

  describe ".call with pagination" do
    it "respects offset parameter for standard detail" do
      result = described_class.call(detail: "standard", offset: 100)
      text = result.content.first[:text]
      # With a high offset, the table should be empty but header still present
      expect(text).to include("Routes")
      expect(text.lines.grep(/\A- `/)).to be_empty
    end

    it "respects limit parameter for full detail" do
      result = described_class.call(detail: "full", limit: 1)
      text = result.content.first[:text]
      expect(text).to include("Routes Full Detail")
      expect(text.lines.grep(/\A\| (?!Verb |-)/).size).to eq(1)
    end
  end

  describe ".call when introspection data is missing" do
    it "returns not-available when routes key is nil" do
      allow(described_class).to receive(:cached_context).and_return({})
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("not available")
    end

    it "returns error message when routes data has an error" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { error: "routing error" }
      })
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("routing error")
    end
  end

  describe "summary detail with API namespaces" do
    it "shows API namespace info" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: {
          total_routes: 3,
          by_controller: {
            "api/v1/posts" => [
              { verb: "GET", path: "/api/v1/posts", action: "index", name: "api_v1_posts" }
            ]
          },
          api_namespaces: [ "api/v1" ]
        }
      })
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("API namespaces: api/v1")
    end

    it "names the API namespaces in full detail too" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: {
          total_routes: 1,
          by_controller: {
            "api/v1/posts" => [
              { verb: "GET", path: "/api/v1/posts", action: "index", name: "api_v1_posts" }
            ]
          },
          api_namespaces: [ "api/v1" ]
        }
      })
      text = described_class.call(detail: "full").content.first[:text]
      expect(text).to include("API namespaces: api/v1")
    end
  end

  describe "summary detail with route counts" do
    before do
      summary_controllers = {
        "users" => [
          { verb: "GET", path: "/users", action: "index", name: "users" },
          { verb: "GET", path: "/users/:id", action: "show", name: "user" },
          { verb: "POST", path: "/users", action: "create", name: nil }
        ],
        "posts" => [
          { verb: "GET", path: "/posts", action: "index", name: "posts" },
          { verb: "GET", path: "/posts/:id", action: "show", name: "post" }
        ],
        "api/v1/items" => [
          { verb: "GET", path: "/api/v1/items", action: "index", name: "api_v1_items" }
        ]
      }
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 6, by_controller: summary_controllers, api_namespaces: [ "api/v1" ] }
      })
    end

    it "returns summary with route counts per controller" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("Routes Summary (6 routes)")
      expect(text).to include("**users**")
      expect(text).to include("3 routes")
      expect(text).to include("api/v1")
    end

    it "folds three or more namespace siblings with one verb pattern into one summary line" do
      pair = ->(c) { [ { verb: "GET", path: "/#{c}", action: "index" }, { verb: "POST", path: "/#{c}", action: "create" } ] }
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 11, api_namespaces: [], by_controller: {
          "api/c1" => pair.("api/c1"), "api/c3" => pair.("api/c3"), "api/c2" => pair.("api/c2"),
          "api/c4" => [ { verb: "GET", path: "/api/c4", action: "index" } ],
          "admin/a" => pair.("admin/a"), "admin/b" => pair.("admin/b"), "posts" => pair.("posts")
        } }
      })

      lines = described_class.call(detail: "summary").content.first[:text].lines.map(&:chomp).grep(/\A- \*\*/)

      expect(lines).to eq([
        "- **admin/a** - 2 routes (1 GET, 1 POST)",
        "- **admin/b** - 2 routes (1 GET, 1 POST)",
        "- **api/*** (c1, c2, c3) - 2 routes each (1 GET, 1 POST)",
        "- **api/c4** - 1 route (1 GET)",
        "- **posts** - 2 routes (1 GET, 1 POST)"
      ])
    end
  end

  describe "case-insensitive controller filter" do
    it "filters by controller name case-insensitively" do
      result = described_class.call(controller: "POSTS", detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("**posts**")
    end
  end

  # The static tier records the constructs it could not expand. The renderer
  # dropped that number, so a partial list read as the whole routing table -
  # and the generic [STATIC] footer says the opposite, since these are route
  # definitions the parser did not follow, not runtime-only data.
  describe "routes the static tier could not expand" do
    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: {
          total_routes: 9, by_controller: by_controller, api_namespaces: [],
          dynamic_routes: 23
        }
      })
    end

    it "says how many are missing, in every detail level" do
      %w[summary standard full].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text).to include("23 dynamic constructs not expanded"), "missing at detail:#{detail}"
      end
    end

    it "adds to the header rather than replacing what it said" do
      expect(described_class.call.content.first[:text])
        .to start_with("# Routes (7 routes, excluding 1 framework route, 23 dynamic constructs not expanded)")
    end

    it "says nothing when everything was expanded" do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 9, by_controller: by_controller, api_namespaces: [] }
      })
      expect(described_class.call.content.first[:text]).not_to include("not expanded")
    end

    # The caveat is about the whole table, and a filtered answer is not that.
    it "stays out of a single-controller answer" do
      text = described_class.call(controller: "posts").content.first[:text]
      expect(text).not_to include("not expanded")
    end
  end

  # The header read the payload straight, so it named a filter the controller
  # skips, and it cut at three with nothing said about the rest.
  describe "the per-controller filter hint" do
    before do
      allow(described_class).to receive(:cached_context).and_return({
        routes: { total_routes: 6, by_controller: { "posts" => by_controller["posts"] }, api_namespaces: [] },
        controllers: { controllers: {
          "PostsController" => {
            parent_class: "ApplicationController",
            filters: [
              { kind: "before", name: "authenticate!" },
              { kind: "before", name: "set_locale", skipped: true },
              { kind: "after", name: "audit" },
              { kind: "before", name: "set_post", only: %w[show edit update destroy] },
              { kind: "before", name: "track" }
            ]
          }
        } }
      })
    end

    it "leaves out a filter the controller skips" do
      text = described_class.call.content.first[:text]

      expect(text).to include("filters: authenticate!, audit, set_post")
      expect(text).not_to include("set_locale")
    end

    it "says how many it did not show" do
      expect(described_class.call.content.first[:text]).to include("+1 more")
    end

    # A heading over every route named the filter whole, so the route whose
    # action skips it read as guarded by it.
    it "says which actions a filter runs on, and which skip it" do
      controllers = described_class.cached_context[:controllers][:controllers]
      controllers["PostsController"][:filters] << { kind: "before", name: "authenticate!", skipped: true, only: %w[create] }

      text = described_class.call.content.first[:text]
      expect(text).to include("filters: authenticate! (skipped on: create), audit, set_post (only: show, edit, update, destroy)")
    end

    it "starts with the filter a prepend puts first" do
      previous = RailsAiContext.tier
      RailsAiContext.tier = :static
      controllers = described_class.cached_context[:controllers][:controllers]
      controllers["ApplicationController"] = { parent_class: "ActionController::Base",
                                               filters: [ { kind: "before", name: "base_one", declared: true } ] }
      # A static record carries `declared`; without it the class's own filters read as installed from outside.
      controllers["PostsController"][:filters].each { |f| f[:declared] = true unless f[:skipped] }
      controllers["PostsController"][:filters] << { kind: "before", name: "first_of_all", prepend: true, declared: true }

      expect(described_class.call.content.first[:text]).to include("filters: first_of_all, base_one, authenticate!")
    ensure
      RailsAiContext.tier = previous
    end
  end

  # Every read of the shared cache is a deep copy of the whole payload, so a
  # listing that reads it once per controller heading pays for the app twice
  # over.
  describe "shared context reads in the route listing" do
    def context_with(count)
      routes = (1..count).to_h do |i|
        [ "group#{i}", [ { verb: "GET", path: "/group#{i}", action: "index", name: "group#{i}" } ] ]
      end
      controllers = (1..count).to_h do |i|
        [ "Group#{i}Controller", { actions: %w[index], filters: [ { kind: "before", name: "authenticate!" } ] } ]
      end
      {
        routes: { total_routes: count, by_controller: routes, api_namespaces: [] },
        controllers: { controllers: controllers }
      }
    end

    def reads_for(count)
      described_class.reset_cache!
      reads = 0
      ctx = context_with(count)
      allow(described_class).to receive(:cached_context) do
        reads += 1
        ctx
      end
      described_class.call(detail: "standard", limit: 400)
      reads
    end

    it "reads the shared context the same number of times for 3 controllers as for 40" do
      expect(reads_for(40)).to eq(reads_for(3))
    end
  end

  describe "a block from a routing method the app defines, read statically" do
    it "draws none of its routes at the top level and counts it as not expanded" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/routes.rb"), <<~RUBY)
          Rails.application.routes.draw do
            resources :posts, only: %i[index show]

            api_v1 do
              resources :posts
            end
          end
        RUBY
        routes = RailsAiContext::Introspectors::RouteIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(routes: routes)

        filtered = described_class.call(controller: "posts").content.first[:text]
        whole = described_class.call.content.first[:text]
        versioned = described_class.call(controller: "api/v1/posts").content.first[:text]

        expect(filtered).to include("# Routes (2 routes)")
        expect(filtered).not_to include("→ create")
        expect(whole).to include("# Routes (2 routes, 1 dynamic construct not expanded)")
        expect(versioned).to eq("No routes for 'api/v1/posts'. Controllers: posts. " \
                                "1 dynamic construct not expanded and routes Rails' engines and gems draw at boot not read without booting, " \
                                "so a route for this controller may be missing from this table.")
      end
    end
  end

  describe "a gem-drawn controller asked for by name, read statically" do
    it "says the table holds no route Rails' engines and gems draw at boot" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/routes.rb"), <<~RUBY)
          Rails.application.routes.draw do
            resources :posts, only: %i[index]
          end
        RUBY
        routes = RailsAiContext::Introspectors::RouteIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(routes: routes)

        text = described_class.call(controller: "active_storage/blobs").content.first[:text]

        expect(text).to eq("No routes for 'active_storage/blobs'. Controllers: posts. " \
                           "Routes Rails' engines and gems draw at boot not read without booting, " \
                           "so a route for this controller may be missing from this table.")
      end
    end
  end

  # route_translator's `localized` only flags the routes it draws for translation; their scope is the block's.
  describe "route_translator's localized block, read statically" do
    it "draws its routes where they stand" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/routes.rb"), <<~RUBY)
          Rails.application.routes.draw do
            localized do
              resources :posts, only: %i[index]
            end
          end
        RUBY
        routes = RailsAiContext::Introspectors::RouteIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(routes: routes)

        whole = described_class.call.content.first[:text]

        expect(whole).to include("# Routes (1 route)")
        expect(whole).to include("- `GET` `/posts` → index")
      end
    end
  end

  # Rails' `nested` is the parent resource's nested scope (Mapper::Resources#nested).
  describe "a resource's nested block, read statically" do
    it "draws its routes under the parent's path, as bin/rails routes does" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        File.write(File.join(dir, "config/routes.rb"), <<~RUBY)
          Rails.application.routes.draw do
            resources :magazines, only: [] do
              nested do
                resources :ads
              end
            end
          end
        RUBY
        routes = RailsAiContext::Introspectors::RouteIntrospector.new(RailsAiContext::StaticApp.new(dir)).static_call
        allow(described_class).to receive(:cached_context).and_return(routes: routes)

        text = described_class.call(controller: "ads").content.first[:text]

        expect(text).to include("# Routes (7 routes)")
        expect(text).to include("- `GET` `/magazines/:magazine_id/ads` → index `magazine_ads_path(:magazine_id)`")
        expect(text).to include("- `GET` `/magazines/:magazine_id/ads/new` → new `new_magazine_ad_path(:magazine_id)`")
        expect(text).to include("- `DELETE` `/magazines/:magazine_id/ads/:id` → destroy")
        expect(text).not_to include("not expanded")
      end
    end
  end
end
