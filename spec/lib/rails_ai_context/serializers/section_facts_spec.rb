# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Serializers::SectionFacts do
  let(:context) { IntrospectedFixture.context }

  describe ".auth_line" do
    # The fixture declares Devise on two models. It bundles pundit too, but a
    # gem is named only beside app/policies, which the fixture does not have,
    # so the section resolves and names one framework.
    it "names the framework the fixture's auth section found" do
      expect(described_class.auth_line(context)).to eq("- Auth: Devise")
    end

    it "names every framework the section carries" do
      ctx = {
        auth: {
          authentication: { devise: [ { model: "User" } ], rails_auth: { session_model: "Session" } },
          authorization: { pundit: [ "PostPolicy" ], cancancan: true }
        }
      }

      expect(described_class.auth_line(ctx)).to eq("- Auth: Devise + Rails 8 auth + Pundit + CanCanCan")
    end

    it "does not name a gem for a policies directory the app does not bundle one for" do
      ctx = { auth: { authentication: {}, authorization: { policies: [ "PostPolicy" ], ability_class: "app/models/ability.rb" } } }

      expect(described_class.auth_line(ctx)).to eq("- Auth: policy classes + Ability class in app/models/ability.rb")
    end

    it "names Rodauth and Action Policy" do
      ctx = { auth: { authentication: { rodauth: { classes: [ "RodauthMain" ] } }, authorization: { action_policy: [ "PostPolicy" ] } } }

      expect(described_class.auth_line(ctx)).to eq("- Auth: Rodauth + Action Policy")
    end

    it "answers nil for a refused auth section" do
      expect(described_class.auth_line({ auth: { unavailable: "requires a booted Rails app" } })).to be_nil
    end
  end

  # A Rails 7.1 app with a SQLite analytics database beside its PostgreSQL
  # primary: the counts named the primary's alone.
  describe "every database" do
    let(:ctx) do
      {
        schema: {
          adapter: "postgresql", total_tables: 3, tables: {},
          secondary_databases: {
            "analytics" => { adapter: "static_parse", total_tables: 3, tables: { "events" => {}, "page_views" => {}, "settings" => {} } },
            "reporting" => { adapter: "static_parse", total_tables: 1, tables: { "daily_totals" => {} } },
            "queue" => { adapter: "static_parse", total_tables: 2, tables: { "solid_queue_jobs" => {}, "solid_queue_processes" => {} } }
          }
        },
        multi_database: { databases: [ { name: "primary", adapter: "postgresql" }, { name: "analytics", adapter: "sqlite3" } ] },
        migrations: {
          total: 3, pending: [],
          secondary_databases: { "analytics" => { total: 4, pending: [ { version: "20261009141117", name: "AddBrowserToPageViews" } ] } }
        }
      }
    end

    # Rails 8's queue, cache and cable databases hold the framework's tables:
    # one phrase each says what they are, at no cost per table.
    it "counts each database's tables, and names a framework's database for its framework" do
      expect(described_class.database_line(ctx))
        .to eq("- Database: PostgreSQL - 3 tables; analytics: SQLite - 3 tables; reporting: 1 table; queue: Solid Queue (2 tables)")
    end

    it "says the tables of a dump that was not read were not read" do
      ctx[:schema][:secondary_databases] = { "cache" => { tables: {}, total_tables: 0, unread: true, dump: "db/cache_schema.rb", note: "db/cache_schema.rb too large" } }

      expect(described_class.database_line(ctx)).to eq("- Database: PostgreSQL - 3 tables; cache: tables not read")
    end

    it "says a dump that was read and holds no table declares no tables" do
      ctx[:schema][:secondary_databases] = { "cache" => { tables: {}, total_tables: 0, dump: "db/cache_schema.rb", note: "db/cache_schema.rb declares no tables" } }

      expect(described_class.database_line(ctx)).to eq("- Database: PostgreSQL - 3 tables; cache: db/cache_schema.rb declares no tables")
    end

    it "counts each database's migrations" do
      expect(described_class.migrations_line(ctx)).to eq("- Migrations: 3 total, 0 pending; analytics: 4 total, 1 pending")
    end

    it "gives no pending count where nothing says what was applied" do
      ctx[:migrations] = { total: 3, secondary_databases: { "analytics" => { total: 4 } } }

      expect(described_class.migrations_line(ctx)).to eq("- Migrations: 3 total; analytics: 4 total")
    end

    it "marks each database only another environment configures, in both lines" do
      ctx[:schema][:secondary_databases]["cache"] = { tables: {}, total_tables: 0, dump: "db/cache_schema.rb" }
      ctx[:multi_database][:databases] = [ { name: "primary" }, { name: "analytics", adapter: "sqlite3", environments: %w[production] }, { name: "reporting", dump_only: true },
                                           { name: "queue", environments: %w[staging production] }, { name: "cache", environments: %w[production] } ]

      expect(described_class.database_line(ctx))
        .to eq("- Database: PostgreSQL - 3 tables; analytics (production only): SQLite - 3 tables; reporting (committed dump only): 1 table; " \
               "queue (staging and production): Solid Queue (2 tables); cache (production only): db/cache_schema.rb declares no tables")
      expect(described_class.migrations_line(ctx)).to eq("- Migrations: 3 total, 0 pending; analytics (production only): 4 total, 1 pending")
    end

    it "reads a single-database app as before" do
      single = { schema: { adapter: "postgresql", total_tables: 3, tables: {} }, migrations: { total: 3, pending: [] } }

      expect(described_class.database_line(single)).to eq("- Database: PostgreSQL - 3 tables")
      expect(described_class.migrations_line(single)).to eq("- Migrations: 3 total, 0 pending")
    end
  end

  describe ".assets_line" do
    it "answers nil for the fixture, whose assets section reports no pipeline" do
      expect(described_class.assets_line(context)).to be_nil
    end

    it "drops the no-pipeline word from a line that still has a bundler" do
      ctx = { assets: { pipeline: "none", js_bundler: "esbuild" } }

      expect(described_class.assets_line(ctx)).to eq("- Assets: esbuild")
    end

    it "joins the pipeline, bundler and framework in that order" do
      ctx = { assets: { pipeline: "Propshaft", js_bundler: "esbuild", css_framework: "Tailwind" } }

      expect(described_class.assets_line(ctx)).to eq("- Assets: Propshaft, esbuild, Tailwind")
    end

    it "answers nil when the section carries none of the three" do
      expect(described_class.assets_line({ assets: {} })).to be_nil
    end
  end

  describe ".strong_param_names" do
    it "names the methods the introspector recorded as hashes" do
      data = { strong_params: [ { name: "filter_params", permits: %w[origin status] },
                                { name: "form_account_batch_params", requires: "form_account_batch" } ] }

      expect(described_class.strong_param_names(data)).to eq(%w[filter_params form_account_batch_params])
    end

    it "keeps a plain string entry, which is already a method name" do
      expect(described_class.strong_param_names({ strong_params: %w[post_params] })).to eq(%w[post_params])
    end

    it "answers an empty list for a controller with no strong params" do
      expect(described_class.strong_param_names({})).to eq([])
    end
  end

  describe ".filters_line" do
    def context_for(filters)
      { controllers: { controllers: { "PostsController" => { filters: filters } } } }
    end

    it "names each filter by kind" do
      ctx = context_for([ { kind: "before", name: "authenticate" }, { kind: "after", name: "track" } ])

      expect(described_class.filters_line(ctx, "PostsController"))
        .to eq("- Filters: before authenticate, after track")
    end

    # The per-action answer and docs/CONFIGURATION.md both spell a skip
    # `~~name~~ _(skipped)_`, and one fact reads one way everywhere.
    it "strikes a skipped filter through the way the per-action answer does" do
      ctx = context_for([ { kind: "before", name: "authenticate", skipped: true } ])

      expect(described_class.filters_line(ctx, "PostsController"))
        .to eq("- Filters: ~~authenticate~~ _(skipped)_")
    end

    it "answers nil for a controller with no filters" do
      expect(described_class.filters_line(context_for([]), "PostsController")).to be_nil
    end
  end

  describe ".unread_row" do
    it "carries the reason after the label a listing chose" do
      expect(described_class.unread_row("- **Vehicle**", { error: "file is unreadable" }))
        .to eq("- **Vehicle** [UNAVAILABLE: file is unreadable]")
    end

    it "answers nil for an entry the walk read" do
      expect(described_class.unread_row("- **Car**", { associations: [] })).to be_nil
    end
  end

  describe ".actions_phrase" do
    it "names the error of an entry the walk could not read" do
      expect(described_class.actions_phrase({ error: "unreadable" }))
        .to eq("[UNAVAILABLE: unreadable]")
    end

    it "still says so when the entry carries an empty action list beside its error" do
      expect(described_class.actions_phrase({ error: "unreadable", actions: [] }))
        .to eq("[UNAVAILABLE: unreadable]")
    end

    it "says a readable controller has no public actions" do
      expect(described_class.actions_phrase({ actions: [] })).to eq("(no public actions)")
    end
  end

  describe ".controller_summary_lines" do
    let(:controller_data) do
      {
        filters: [ { kind: "before", name: "authenticate" } ],
        strong_params: [ { name: "post_params" } ],
        rescue_from: [ { exception: "ActiveRecord::RecordNotFound", handler: "not_found" } ]
      }
    end
    let(:ctx) { { controllers: { controllers: { "PostsController" => controller_data } } } }

    def summary_lines(data = controller_data, **options)
      described_class.controller_summary_lines(data, ctx: ctx, name: "PostsController", **options)
    end

    it "states the filters and the strong params, in that order" do
      expect(summary_lines).to eq([ "- Filters: before authenticate", "- Strong params: post_params" ])
    end

    it "adds the rescue handlers for a surface that renders them" do
      expect(summary_lines(rescue_handlers: true).last)
        .to eq("- Rescue from: ActiveRecord::RecordNotFound -> not_found")
    end

    it "answers an empty list for a controller with none of them" do
      expect(described_class.controller_summary_lines({}, ctx: { controllers: { controllers: {} } },
                                                          name: "Nope", rescue_handlers: true)).to eq([])
    end

    it "states the error of an entry the walk could not read" do
      expect(summary_lines({ error: "unreadable" })).to eq([ "- [UNAVAILABLE: unreadable]" ])
    end
  end

  describe ".rescue_handler_lines" do
    it "pairs each exception with its handler" do
      data = { rescue_from: [ { exception: "ActiveRecord::RecordInvalid", handler: "not_found" } ] }

      expect(described_class.rescue_handler_lines(data)).to eq([ "ActiveRecord::RecordInvalid -> not_found" ])
    end

    it "names the exception alone for a block form, which records no handler" do
      data = { rescue_from: [ { exception: "Social::NotPermittedError" } ] }

      expect(described_class.rescue_handler_lines(data)).to eq([ "Social::NotPermittedError" ])
    end

    it "answers an empty list for a controller with no rescue_from" do
      expect(described_class.rescue_handler_lines({})).to eq([])
    end
  end

  describe ".available_locales_label" do
    it "qualifies a list read off the locale files" do
      expect(described_class.available_locales_label(available_locales_source: "locale_files"))
        .to eq("Available locales (from locale files)")
    end

    it "leaves a configured list unqualified" do
      expect(described_class.available_locales_label(available_locales_source: "config"))
        .to eq("Available locales")
    end

    it "leaves a payload that records no source unqualified" do
      expect(described_class.available_locales_label({})).to eq("Available locales")
    end
  end

  describe ".i18n_line" do
    it "qualifies a list read off the locale files" do
      ctx = { i18n: { available_locales: %w[en fr], available_locales_source: "locale_files" } }
      expect(described_class.i18n_line(ctx)).to eq("- I18n: 2 locales from locale files (en, fr)")
    end

    it "leaves a configured list unqualified" do
      ctx = { i18n: { available_locales: %w[en fr], available_locales_source: "config" } }
      expect(described_class.i18n_line(ctx)).to eq("- I18n: 2 locales (en, fr)")
    end

    it "says nothing when the app has one locale" do
      expect(described_class.i18n_line(i18n: { available_locales: %w[en] })).to be_nil
    end
  end

  # An interpolated association name is its own symbol literal, so prefixing
  # another colon spelled it `::"#{...}"`.
  describe ".associations_list" do
    it "marks a computed name so it cannot be read as the symbol it is not" do
      data = { associations: [ { type: "has_one", name: ':"#{name.underscore}_search_data"', computed_name: true },
                               { type: "belongs_to", name: "owner_name", computed_name: true },
                               { type: "belongs_to", name: :user } ] }

      expect(described_class.associations_list(data)).to eq(
        [ 'has_one `:"#{name.underscore}_search_data"` (computed)', "belongs_to `owner_name` (computed)", "belongs_to :user" ]
      )
    end
  end

  describe ".validation_target" do
    it "names computed options apart from the attribute they apply to" do
      target = described_class.validation_target(attributes: [ "title" ], options_source: "rules.merge(if: :published?)")

      expect(target).to eq("on title (options computed: `rules.merge(if: :published?)`)")
    end
  end
end
