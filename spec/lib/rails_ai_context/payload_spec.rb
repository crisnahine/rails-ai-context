# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Payload do
  # One app's list was headed by Chat::NullUser, carrying User's 85 associations.
  describe ".models_by_connection" do
    # A User that adds 24 associations to Principal's 10 stayed
    # off the list while every subclass sank.
    it "ranks a subclass by the associations it adds to its parent" do
      models = {
        "Principal" => { associations: Array.new(2) { |i| { name: "p#{i}" } } },
        "User" => { associations: Array.new(5) { |i| { name: "u#{i}" } }, parent_model: "Principal" },
        "Group" => { associations: Array.new(2) { |i| { name: "p#{i}" } }, parent_model: "Principal" }
      }

      expect(described_class.models_by_connection(models)).to eq(%w[User Principal Group])
    end

    it "ranks a subclass that adds nothing after a model that ties with it" do
      models = {
        "User" => { associations: Array.new(3) { |i| { name: "a#{i}" } } },
        "Chat::NullUser" => { associations: Array.new(3) { |i| { name: "a#{i}" } }, parent_model: "User" },
        "Topic" => { associations: [] },
        "Report" => { associations: [ { name: "x" } ], parent_model: "ExternalBase" }
      }

      expect(described_class.models_by_connection(models)).to eq(%w[User Report Topic Chat::NullUser])
    end
  end

  describe "key pinning" do
    # Every reader's key pair, checked against what the producing
    # introspector actually emits for the static fixture app. A payload
    # rename now fails here, loudly, instead of silently emptying a section
    # in every consumer (the #144/#145 class).
    it "names only keys the producing introspector emits" do
      fixture_root = File.expand_path("../../fixtures/static_app", __dir__)
      static_app = RailsAiContext::StaticApp.new(fixture_root)

      emitted = {}
      described_class::LISTS.each do |reader, (section_key, key)|
        emitted[section_key] ||= begin
          klass = RailsAiContext::Introspector::INTROSPECTOR_MAP.fetch(section_key)
          result = case klass.static_tier
          when RailsAiContext::Introspectors::StaticTier::ALTERNATE_SOURCE
            klass.new(static_app).send(:static_call)
          when RailsAiContext::Introspectors::StaticTier::RUNTIME_ONLY
            # No static answer to walk, so the walk stays honest by asking
            # the booted app instead of skipping the row.
            klass.new(Rails.application).call
          else
            klass.new(static_app).call
          end
          result.keys
        end

        expect(emitted[section_key]).to include(key),
          "Payload.#{reader} reads #{section_key}[:#{key}], but the introspector emits: #{emitted[section_key].join(', ')}"
      end
    end
  end

  describe ".architecture and .patterns" do
    it "answer the conventions lists the booted app emits" do
      conventions = RailsAiContext::Introspectors::ConventionIntrospector.new(Rails.application).call
      ctx = { conventions: conventions }

      expect(described_class.architecture(ctx)).to eq(conventions[:architecture])
      expect(described_class.patterns(ctx)).to eq(conventions[:patterns])
    end

    it "answer an empty list for a failed conventions section" do
      expect(described_class.architecture({ conventions: { error: "boom" } })).to eq([])
      expect(described_class.patterns({ conventions: { error: "boom" } })).to eq([])
    end
  end

  describe ".primary_label" do
    it "is the first database's own name where another database is named primary" do
      context = { multi_database: { primary_name: "animals", databases: [ { name: "animals" }, { name: "primary" } ] } }

      expect(described_class.primary_label(context)).to eq("animals")
    end

    it "is primary where no other database carries that name" do
      context = { multi_database: { primary_name: "main", databases: [ { name: "main" }, { name: "analytics" } ] } }

      expect(described_class.primary_label(context)).to eq("primary")
    end
  end

  describe ".model_table" do
    it "answers the model tier's table and key, no table where the source computes it, and the convention for no model" do
      ctx = { models: { "Admin::Log" => { table_name: "admin_logs", primary_key: "uuid" }, "Archive" => { table_set_by: "Archive.table_name" } } }

      expect(described_class.model_table(ctx, "Admin::Log").to_h).to eq(table: "admin_logs", set_by: nil, primary_key: "uuid")
      expect(described_class.model_table(ctx, "Archive").to_h).to eq(table: nil, set_by: "Archive.table_name", primary_key: nil)
      expect(described_class.model_table(ctx, "Admin::Widget").table).to eq("widgets")
    end
  end

  describe ".model_tables" do
    let(:orders) { ->(column) { { tables: { "orders" => { columns: [ { name: column } ] } } } } }
    let(:schema) { { tables: { "users" => { columns: [] } }, secondary_databases: { "shard_one" => orders.call("a"), "shard_two" => orders.call("b") } } }

    it "pairs the writing database with its table, or every holder for a sharded model" do
      written = { table_name: "orders", database: { writing: "shard_two" } }
      sharded = { table_name: "orders", database: { connects_to: "connects_to shards: {}" } }
      expect(described_class.model_tables(schema, written)).to eq([ [ "shard_two", { columns: [ { name: "b" } ] } ] ])
      expect(described_class.model_tables(schema, sharded).map(&:first)).to eq(%w[shard_one shard_two])
      expect(described_class.model_schema_table(schema, sharded)).to eq(columns: [ { name: "a" } ])
      expect(described_class.model_tables(schema, { table_name: "users" })).to eq([ [ "primary", { columns: [] } ] ])
    end
  end

  describe ".table_absent_from" do
    let(:tables) { { "users" => { columns: [] } } }

    it "names the schema.rb a static read parsed, and judges no live listing" do
      model = { table_name: "ghosts" }
      expect(described_class.table_absent_from({ adapter: "static_parse", declared_in: "db/schema.rb", tables: tables }, model)).to eq("db/schema.rb")
      expect(described_class.table_absent_from({ adapter: "postgresql", declared_in: "db/schema.rb", tables: tables }, model)).to be_nil
    end
  end

  # A dump can leave out a view, so only a live listing that lacks the table says it is missing.
  describe ".missing_table?" do
    let(:schema) do
      { adapter: "postgresql", tables: { "users" => { columns: [] } },
        secondary_databases: { "analytics" => { adapter: "static_parse", tables: { "events" => { columns: [] } } },
                               "cache" => { adapter: "postgresql", tables: { "entries" => { columns: [] } } } } }
    end

    it "says a live primary lacks the table" do
      expect(described_class.missing_table?(schema, { table_name: "ghosts" })).to be(true)
    end

    it "says nothing for a secondary database read from its dump" do
      expect(described_class.missing_table?(schema, { table_name: "daily_rollups", database: { writing: "analytics" } })).to be(false)
    end

    # A full model listing asks once per model; scanning every table each time cost seconds on a big app.
    it "lists a schema's tables once however many models ask" do
      big = { adapter: "postgresql", tables: (1..1000).to_h { |i| [ "t#{i}", { columns: [] } ] } }
      allow(described_class).to receive(:schema_tables).and_call_original

      (1..1000).each { |i| described_class.missing_table?(big, { table_name: "t#{i}" }) }
      GC.start
      described_class.missing_table?(big, { table_name: "t1" })

      expect(described_class).to have_received(:schema_tables).once
    end

    it "says nothing for a model on a connection of its own" do
      expect(described_class.missing_table?(schema, { table_name: "legacy_items", own_connection: true })).to be(false)
    end

    it "says a live secondary lacks the table" do
      expect(described_class.missing_table?(schema, { table_name: "ghosts", database: { writing: "cache" } })).to be(true)
    end
  end

  describe ".database_framework" do
    def database(*tables)
      { tables: tables.to_h { |name| [ name, {} ] } }
    end

    it "names the framework that owns every table of a database" do
      expect(described_class.database_framework(database("solid_queue_jobs", "solid_queue_processes"))).to eq("Solid Queue")
      expect(described_class.database_framework(database("solid_cache_entries"))).to eq("Solid Cache")
      expect(described_class.database_framework(database("solid_cable_messages", "solid_queue_jobs"))).to eq("Solid Queue and Solid Cable")
    end

    it "names none for a database holding a table of the app's own, or no table" do
      expect(described_class.database_framework(database("solid_queue_jobs", "page_views"))).to be_nil
      expect(described_class.database_framework(database)).to be_nil
      expect(described_class.database_framework(nil)).to be_nil
    end

    it "sorts the secondary databases into the app's and the frameworks'" do
      schema = { tables: {}, secondary_databases: { "analytics" => database("page_views"), "queue" => database("solid_queue_jobs") } }

      expect(described_class.app_databases(schema).keys).to eq([ "analytics" ])
      expect(described_class.framework_databases(schema).keys).to eq([ "queue" ])
    end
  end

  describe ".section" do
    it "answers the section only when it is a healthy hash" do
      expect(described_class.section({ turbo: { turbo_frames: [] } }, :turbo)).to eq({ turbo_frames: [] })
      expect(described_class.section({ turbo: { error: "boom" } }, :turbo)).to be_nil
      expect(described_class.section({ turbo: [] }, :turbo)).to be_nil
      expect(described_class.section({}, :turbo)).to be_nil
      expect(described_class.section(nil, :turbo)).to be_nil
    end

    it "answers nil for a section the static tier refused" do
      expect(described_class.section({ config: { unavailable: "requires a booted Rails app" } }, :config)).to be_nil
    end
  end

  describe "models section readers" do
    it "treat a refused models section as absent, as section does" do
      ctx = { models: { unavailable: "no boot" } }

      expect(described_class.models(ctx)).to eq({})
      expect(described_class.model_for_file(ctx, "app/models/user.rb")).to be_nil
      expect(described_class.model_file(ctx, "User")).to eq("app/models/user.rb")
    end
  end

  describe ".list" do
    it "always answers an array" do
      expect(described_class.list({ turbo: { turbo_frames: %w[f] } }, :turbo, :turbo_frames)).to eq(%w[f])
      expect(described_class.list({ turbo: {} }, :turbo, :turbo_frames)).to eq([])
      expect(described_class.list({}, :turbo, :turbo_frames)).to eq([])
    end
  end
  describe ".view_ivars" do
    it "reads the ivars a template uses from the view templates section" do
      ctx = IntrospectedFixture.context
      expect(described_class.view_ivars(ctx, "posts/index")).to include("posts")
      expect(described_class.view_ivars(ctx, "nope/nope")).to eq(Set.new)
    end
  end

  describe ".controller_route_key" do
    def ctx(file)
      { controllers: { controllers: { "InvoicesController" => { file: file } } } }
    end

    it "reads the route key from the file the controller was read from" do
      expect(described_class.controller_route_key(ctx("app/controllers/admin/invoices_controller.rb"), "InvoicesController"))
        .to eq("admin/invoices")
    end

    # A pack or an in-repo engine puts the controllers root somewhere other
    # than the start of the path, and Rails still routes by what follows it.
    it "strips a controllers root that is not at the start of the path" do
      expect(described_class.controller_route_key(ctx("packs/billing/app/controllers/invoices_controller.rb"), "InvoicesController"))
        .to eq("invoices")
    end

    # Rails does not require the _controller suffix on the filename, and
    # leaving .rb on the key sent every path derived from it one directory
    # deep into a file.
    it "strips a plain .rb from a file that does not carry the suffix" do
      expect(described_class.controller_route_key(ctx("app/controllers/invoices.rb"), "InvoicesController"))
        .to eq("invoices")
    end

    # Rails' controller_path comes from the class name, whatever file declares it.
    it "keys a controller that shares another's file by its own class name" do
      file = "app/controllers/admin/base_controller.rb"
      ctx = { controllers: { controllers: {
        "Admin::AuditsController" => { file: file },
        "AuditsController" => { file: file },
        "Reports::ExportsController" => { file: file }
      } } }

      expect(described_class.controller_route_key(ctx, "Admin::AuditsController")).to eq("admin/audits")
      expect(described_class.controller_route_key(ctx, "AuditsController")).to eq("audits")
      expect(described_class.controller_route_key(ctx, "Reports::ExportsController")).to eq("reports/exports")
    end

    # The name is all there is for a controller reflection found and the
    # filesystem did not - and it is right whenever no inflection is involved.
    it "falls back to the underscored name when no file was carried" do
      expect(described_class.controller_route_key({}, "Admin::InvoicesController")).to eq("admin/invoices")
    end
  end
  # A view directory is the route key: app/views/activitypub/ is rendered by
  # whatever controller Rails routes as activitypub, and camelizing that back
  # gives Activitypub, which is not the ActivityPub the app declares.
  describe ".controller_for_route_key" do
    let(:context) do
      {
        controllers: {
          controllers: {
            "ActivityPub::InboxesController" => { file: "app/controllers/activitypub/inboxes_controller.rb" },
            "Admin::BadgesController" => { file: "app/controllers/admin/badges_controller.rb" }
          }
        }
      }
    end

    it "finds a controller whose declared name does not camelize from its path" do
      name, data = described_class.controller_for_route_key(context, "activitypub/inboxes")
      expect(name).to eq("ActivityPub::InboxesController")
      expect(data[:file]).to eq("app/controllers/activitypub/inboxes_controller.rb")
    end

    it "finds a namespaced controller by its path" do
      expect(described_class.controller_for_route_key(context, "admin/badges").first)
        .to eq("Admin::BadgesController")
    end

    it "returns nil for a directory no controller serves" do
      expect(described_class.controller_for_route_key(context, "nope")).to be_nil
    end

    # The index is one slot. A second context must not be answered from the
    # first one's controllers.
    it "reindexes when the context changes" do
      described_class.controller_for_route_key(context, "admin/badges")
      other = { controllers: { controllers: { "OrdersController" => { file: "app/controllers/orders_controller.rb" } } } }

      expect(described_class.controller_for_route_key(other, "orders").first).to eq("OrdersController")
      expect(described_class.controller_for_route_key(other, "admin/badges")).to be_nil
    end

    # Two ivars checked and read apart let a thread pass the identity check
    # and then read an index another thread had already rebuilt.
    it "holds the hash it indexed and the index in a single slot" do
      described_class.controller_for_route_key(context, "admin/badges")

      expect(described_class.instance_variables.grep(/route_key|indexed/))
        .to contain_exactly(:@route_key_memo)
    end

    it "never answers a name from a context it was not asked about" do
      other = { controllers: { controllers: { "OrdersController" => { file: "app/controllers/orders_controller.rb" } } } }
      answers = Queue.new

      threads = [
        Thread.new { 200.times { answers << described_class.controller_for_route_key(context, "admin/badges")&.first } },
        Thread.new { 200.times { answers << described_class.controller_for_route_key(other, "orders")&.first } }
      ]
      threads.each(&:join)

      expect(Array.new(answers.size) { answers.pop }.uniq.sort)
        .to eq([ "Admin::BadgesController", "OrdersController" ])
    end
  end

  # One rule for the five spellings a controller answers to, so the resource
  # and the tool cannot disagree about whether an app has one.
  describe ".find_controller" do
    let(:context) do
      {
        controllers: {
          controllers: {
            "Admin::GiftCardsController" => { file: "app/controllers/admin/gift_cards_controller.rb" },
            "ActivityPub::InboxesController" => { file: "app/controllers/activitypub/inboxes_controller.rb" },
            "PostsController" => { file: "app/controllers/posts_controller.rb" }
          }
        }
      }
    end

    it "finds a namespaced controller by the bare name a person types" do
      expect(described_class.find_controller(context, "gift_cards")).to eq("Admin::GiftCardsController")
    end

    # Downcasing a two-word name gives "giftcards", which equals no route key
    # and no underscored class name, so the bare CamelCase form resolved to
    # nothing while its snake_case twin resolved fine.
    it "finds a namespaced controller by the bare CamelCase name too" do
      expect(described_class.find_controller(context, "GiftCards")).to eq("Admin::GiftCardsController")
      expect(described_class.find_controller(context, "GiftCardsController")).to eq("Admin::GiftCardsController")
    end

    it "finds a controller by its route key, its class name and its path" do
      expect(described_class.find_controller(context, "admin/gift_cards")).to eq("Admin::GiftCardsController")
      expect(described_class.find_controller(context, "Admin::GiftCardsController")).to eq("Admin::GiftCardsController")
      expect(described_class.find_controller(context, "admin::gift_cards")).to eq("Admin::GiftCardsController")
      expect(described_class.find_controller(context, "postscontroller")).to eq("PostsController")
      expect(described_class.find_controller(context, "posts")).to eq("PostsController")
    end

    # The route key is what Rails serves, and it does not camelize back to the
    # constant the app declares.
    it "finds a controller whose declared name does not camelize from its path" do
      expect(described_class.find_controller(context, "activitypub/inboxes")).to eq("ActivityPub::InboxesController")
    end

    # Two controllers of the same basename are a question, not a resolution.
    it "refuses an ambiguous basename and a name nobody declares" do
      ambiguous = {
        controllers: { controllers: {
          "Admin::GiftCardsController" => { file: "app/controllers/admin/gift_cards_controller.rb" },
          "Shop::GiftCardsController" => { file: "app/controllers/shop/gift_cards_controller.rb" }
        } }
      }

      expect(described_class.find_controller(ambiguous, "gift_cards")).to be_nil
      expect(described_class.find_controller(context, "nope")).to be_nil
      expect(described_class.find_controller({}, "posts")).to be_nil
    end
  end

  # The reverse trip: a checker walking app/models/oauth_client_config.rb has
  # to find the model it declares, and camelizing the path gives
  # OauthClientConfig - a constant the app does not have.
  describe ".model_for_file" do
    let(:context) do
      { models: { "OAuthClientConfig" => { file: "app/models/oauth_client_config.rb", table_name: "oauth_client_configs" } } }
    end

    it "finds the model a file declares" do
      name, data = described_class.model_for_file(context, "app/models/oauth_client_config.rb")
      expect(name).to eq("OAuthClientConfig")
      expect(data[:table_name]).to eq("oauth_client_configs")
    end

    it "returns nil for a file no model was read from" do
      expect(described_class.model_for_file(context, "app/models/nope.rb")).to be_nil
    end
  end

  # A model's file is carried for the same reason a controller's is: rebuilding
  # app/models/<underscored>.rb misses a pack, an engine, and any inflection.
  describe ".model_file" do
    let(:context) { { models: { "Invoice" => { file: "packs/billing/app/models/invoice.rb" } } } }

    it "reads the file the model was read from" do
      expect(described_class.model_file(context, "Invoice")).to eq("packs/billing/app/models/invoice.rb")
    end

    it "falls back to the conventional path for a model that carried none" do
      expect(described_class.model_file({ models: { "Order" => {} } }, "Order")).to eq("app/models/order.rb")
    end

    it "gives the path below the pack's models root as the stem a test mirrors" do
      expect(described_class.model_stem(context, "Invoice")).to eq("invoice")
      expect(described_class.model_stem({ models: { "Admin::Order" => {} } }, "Admin::Order")).to eq("admin/order")
    end
  end

  describe ".controllers and .app_controllers" do
    let(:context) do
      { controllers: { controllers: {
        "PostsController" => { actions: %w[index] },
        "DeviseController" => { actions: %w[new] },
        "Admin::BaseController" => { actions: [] }
      } } }
    end

    it "reads the wrapped controllers hash" do
      expect(described_class.controllers(context).keys).to contain_exactly("PostsController", "DeviseController", "Admin::BaseController")
      expect(described_class.controllers({})).to eq({})
      expect(described_class.controllers({ controllers: { error: "boom" } })).to eq({})
    end

    it "drops the configured framework controllers, default and user-added" do
      expect(described_class.app_controllers(context).keys).to contain_exactly("PostsController", "Admin::BaseController")

      RailsAiContext.configuration.excluded_controllers += %w[Admin::BaseController]
      expect(described_class.app_controllers(context).keys).to eq(%w[PostsController])
    ensure
      RailsAiContext.configuration.excluded_controllers -= %w[Admin::BaseController]
    end
  end

  describe ".models" do
    it "reads the bare models hash and answers {} for a failed one" do
      expect(described_class.models({ models: { "Post" => {} } })).to eq({ "Post" => {} })
      expect(described_class.models({ models: { error: "boom" } })).to eq({})
      expect(described_class.models({})).to eq({})
    end
  end

  describe ".gem?" do
    it "answers from the notable gems the introspector emits" do
      ctx = { gems: { notable_gems: [ { name: "devise", version: "4.9.4" } ] } }
      expect(described_class.gem?(ctx, "devise")).to be true
      expect(described_class.gem?(ctx, "sorcery")).to be false
      expect(described_class.gem?({}, "devise")).to be false
    end
  end

  # A job in a pack has no conventional path to fall back to, so this
  # answers only what the tier recorded.
  describe ".job_file" do
    let(:context) do
      { jobs: {
        jobs: [ { name: "InvoiceJob", file: "packs/billing/app/jobs/invoice_job.rb" }, { name: "PlacelessJob" } ]
      } }
    end

    it "reads the file a job was read from" do
      expect(described_class.job_file(context, "InvoiceJob")).to eq("packs/billing/app/jobs/invoice_job.rb")
    end

    it "answers nil for an entry that carried none, and for a name nobody recorded" do
      expect(described_class.job_file(context, "PlacelessJob")).to be_nil
      expect(described_class.job_file(context, "Nope")).to be_nil
    end
  end
  # One app's modules/reporting holds 64 .rb files under app/models and two
  # models. A file count read as a model count, and the 30 engine counts summed
  # to 346 against 274 models app-wide.
  describe ".in_repo_engines_with_models" do
    let(:ctx) do
      {
        engines: { in_repo_engines: [
          { name: "reporting", path: "modules/reporting" },
          { name: "budgets", path: "modules/budgets" },
          { name: "avatars", path: "modules/avatars" }
        ] },
        models: {
          "CostQuery" => { file: "modules/reporting/app/models/cost_query.rb" },
          "CostQuery::Filter" => { file: "modules/reporting/app/models/cost_query/filter.rb" },
          "Budget" => { file: "modules/budgets/app/models/budget.rb" },
          "Post" => { file: "app/models/post.rb" }
        }
      }
    end

    it "counts the models the model scan filed under each engine's path" do
      expect(described_class.in_repo_engines_with_models(ctx)).to eq([
        { name: "reporting", path: "modules/reporting", model_count: 2 },
        { name: "budgets", path: "modules/budgets", model_count: 1 },
        { name: "avatars", path: "modules/avatars", model_count: 0 }
      ])
    end

    # A path prefix is a path, not a string prefix: modules/budget must not
    # swallow modules/budgets.
    it "matches on the path boundary" do
      ctx = { engines: { in_repo_engines: [ { name: "budget", path: "modules/budget" } ] },
              models: { "Budget" => { file: "modules/budgets/app/models/budget.rb" } } }

      expect(described_class.in_repo_engines_with_models(ctx).first[:model_count]).to eq(0)
    end

    # A models section that failed says nothing about how many models an
    # engine holds, and 0 would read as a fact.
    it "gives no count when the models section failed" do
      failed = ctx.merge(models: { error: "boom" })

      expect(described_class.in_repo_engines_with_models(failed).map { |e| e[:model_count] })
        .to eq([ nil, nil, nil ])
    end

    it "gives no count when there is no models section at all" do
      absent = ctx.except(:models)

      expect(described_class.in_repo_engines_with_models(absent).map { |e| e[:model_count] })
        .to eq([ nil, nil, nil ])
    end

    it "answers an empty list for an app with no in-repo engines" do
      expect(described_class.in_repo_engines_with_models({})).to eq([])
    end
  end

  describe ".schema_table" do
    it "finds a primary table first, then a secondary database's" do
      schema = { tables: { "users" => { a: 1 } }, secondary_databases: { "analytics" => { tables: { "page_views" => { b: 2 }, "users" => { c: 3 } } } } }
      expect(described_class.schema_table(schema, "users")).to eq({ a: 1 })
      expect(described_class.schema_table(schema, :page_views)).to eq({ b: 2 })
    end

    it "answers nil for a missing or malformed section" do
      expect(described_class.schema_table(nil, "users")).to be_nil
      expect(described_class.schema_table({ tables: nil, secondary_databases: { "x" => nil } }, "users")).to be_nil
    end

    it "answers the table, not its listed name, for a qualified name the listing holds bare" do
      allow(RailsAiContext::Introspectors::SchemaIntrospector).to receive(:qualified_table)
        .with("app.customers", database: nil, live: false).and_return([ "customers", { columns: [ { name: "email" } ] } ])
      schema = { adapter: "postgresql", adapter_source: "static_parse", tables: { "customers" => { columns: [] } } }

      expect(described_class.schema_table(schema, "app.customers")).to eq({ columns: [ { name: "email" } ] })
    end
  end

  # A table is keyed by its real name; a lookup takes the name as written or a quoted spelling of it.
  describe ".table_holders with an odd table name" do
    let(:schema) { { adapter: "static_parse", tables: { 'q"t' => { columns: [] }, "my-table" => { columns: [] }, "x.y" => { columns: [] }, "plain" => { columns: [] } } } }

    it "finds the table by its name, a quoted spelling of it, and a quoted part of a qualified one" do
      { 'q"t' => 'q"t', '"q""t"' => 'q"t', "my-table" => "my-table", '"my-table"' => "my-table", "x.y" => "x.y", '"x.y"' => "x.y", '"plain"' => "plain" }.each do |asked, key|
        expect(described_class.table_holders(schema, asked).map { |_, name, _| name }).to eq([ key ]), asked
      end
    end

    it "does not take an unbalanced quote for a quoted name, so q\"t never finds the table q" do
      schema[:tables]["q"] = { columns: [] }

      expect(described_class.table_holders(schema, 'q"t').map { |_, name, _| name }).to eq([ 'q"t' ])
      expect(described_class.table_holders(schema, 'q"u')).to eq([])
    end
  end
end
