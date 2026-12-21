# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Serializers::ClaudeRulesSerializer do
  let(:context) do
    serializer_context(
      schema: {
        adapter: "postgresql",
        total_tables: 2,
        tables: {
          "users" => { columns: [ { name: "id" }, { name: "email" } ], primary_key: "id" },
          "posts" => { columns: [ { name: "id" }, { name: "title" } ], primary_key: "id" }
        }
      },
      routes: { total_routes: 20 }
    )
  end

  it "writes a partial unique index with its condition" do
    ctx = serializer_context(schema: { adapter: "postgresql", total_tables: 1, tables: {
      "articles" => { columns: [ { name: "id" }, { name: "canonical_url" } ], primary_key: "id",
                      indexes: [ { name: "i", columns: [ "canonical_url" ], unique: true, where: "(published IS TRUE)" } ] }
    } })

    Dir.mktmpdir do |dir|
      described_class.new(ctx).call(dir)

      expect(File.read(File.join(dir, ".claude", "rules", "rails-schema.md")))
        .to include("Idx: canonical_url(unique where (published IS TRUE))")
    end
  end

  # An app can write `enum :status, Statuses.to_h`; the rules printed [INFERRED] as its value.
  it "writes a computed enum as its source, marked computed" do
    ctx = serializer_context(models: {
      "Topic" => { associations: [ { type: :has_many, name: :posts } ], validations: [], table_name: "topics",
                   enums: { "status" => "Statuses.to_h", "kind" => { "a" => 0, "b" => 1 } } }
    })

    Dir.mktmpdir do |dir|
      described_class.new(ctx).call(dir)
      content = File.read(File.join(dir, ".claude", "rules", "rails-models.md"))

      expect(content).to include("  status: `Statuses.to_h` (computed)", "  kind: a, b")
      expect(content).not_to include("[INFERRED]")
    end
  end

  # `rails g model admin/user` makes Admin::User on admin_users; a model may set self.table_name.
  it "puts a table's enums under it by the model's table_name, not the table's class name" do
    ctx = serializer_context(
      schema: { adapter: "postgresql", total_tables: 3, tables: {
        "admin_users" => { columns: [ { name: "id" }, { name: "status", type: "integer" } ], primary_key: "id" },
        "bars" => { columns: [ { name: "id" }, { name: "name", type: "string" } ], primary_key: "id" },
        "legacy_bars" => { columns: [ { name: "id" }, { name: "kind", type: "integer" } ], primary_key: "id" }
      } },
      models: {
        "Admin::User" => { associations: [], validations: [], table_name: "admin_users", enums: { "status" => { "active" => 0 } } },
        "Bar" => { associations: [], validations: [], table_name: "legacy_bars", enums: { "kind" => { "old" => 0 } } }
      }
    )

    Dir.mktmpdir do |dir|
      described_class.new(ctx).call(dir)
      content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))

      expect(content).to include("- **admin_users** (2 cols) - status:integer\n  status: active\n")
      expect(content).to include("- **bars** (2 cols) - name:string\n- **legacy_bars** (2 cols) - kind:integer\n  kind: old\n")
    end
  end

  it "lists the first 30 models and counts the rest, as the schema rule does" do
    models = (0..30).to_h { |i| [ format("Post%02d", i), { associations: [], validations: [], table_name: format("post%02ds", i) } ] }

    Dir.mktmpdir do |dir|
      described_class.new(serializer_context(models: models)).call(dir)
      content = File.read(File.join(dir, ".claude", "rules", "rails-models.md"))

      expect(content).to include("# ActiveRecord Models (31)", "- **Post29** (table: post29s)")
      expect(content).not_to include("- **Post30**")
      expect(content).to include("- ...1 more model")
      expect(content).to include("rails_get_model_details")
    end
  end

  it "summarizes a foreign key over two columns as the column list" do
    ctx = serializer_context(schema: { adapter: "postgresql", total_tables: 1, tables: {
      "posts" => { columns: [ { name: "id" }, { name: "user_id" } ], primary_key: "id",
                   foreign_keys: [ { column: "author_id", to_table: "authors", primary_key: "id" },
                                   { column: %w[user_id user_day], to_table: "users", primary_key: %w[id day] } ] }
    } })

    Dir.mktmpdir do |dir|
      described_class.new(ctx).call(dir)
      content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))

      expect(content).to include("FK: author_id→authors; (user_id, user_day)→users")
    end
  end

  it "generates .claude/rules/ files" do
    allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].size).to eq(4)

      schema_file = File.join(dir, ".claude", "rules", "rails-schema.md")
      expect(File.exist?(schema_file)).to be true
      content = File.read(schema_file)
      expect(content).to include("users")
      expect(content).to include("rails_get_schema")

      models_file = File.join(dir, ".claude", "rules", "rails-models.md")
      expect(File.exist?(models_file)).to be true
      content = File.read(models_file)
      expect(content).to include("User")
      expect(content).to include("rails_get_model_details")

      tools_file = File.join(dir, ".claude", "rules", "rails-mcp-tools.md")
      expect(File.exist?(tools_file)).to be true
      content = File.read(tools_file)
      expect(content).to include("Tools (#{RailsAiContext::Server.exposed_tools.size})")
      expect(content).to include("rails_get_schema")
      expect(content).to include('detail:"summary"')
    end
  end

  # Claude Code loads CLAUDE.md and every rule without paths: on each
  # request, so a whole guide here put the guide and the protocol in front
  # of the AI twice.
  describe "rails-mcp-tools.md" do
    def tools_rule(dir)
      described_class.new(context).call(dir)
      File.read(File.join(dir, ".claude", "rules", "rails-mcp-tools.md"))
    end

    it "is not written beside a CLAUDE.md that carries the guide" do
      Dir.mktmpdir do |dir|
        described_class.new(context).call(dir)

        expect(File).not_to exist(File.join(dir, ".claude", "rules", "rails-mcp-tools.md"))
        expect(File).not_to exist(File.join(dir, ".claude", "rules", "rails-context.md"))
      end
    end

    it "carries the whole guide when no CLAUDE.md is written" do
      allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)

      Dir.mktmpdir do |dir|
        # The root file's guide; the MCP client lists the tools and their parameters.
        expect(tools_rule(dir)).to include("Anti-Hallucination Protocol", "Step-by-step workflows", "`rails_get_schema(table:\"X\")`")
        expect(tools_rule(dir)).not_to include("| MCP |")
      end
    end
  end

  it "skips unchanged files" do
    Dir.mktmpdir do |dir|
      first = described_class.new(context).call(dir)
      expect(first[:written].size).to eq(2)

      second = described_class.new(context).call(dir)
      expect(second[:written].size).to eq(0)
      expect(second[:skipped].size).to eq(2)
    end
  end

  it "skips schema rule when no tables" do
    context[:schema] = { adapter: "postgresql", tables: {} }
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].map { |f| File.basename(f) }).to eq([ "rails-models.md" ])
    end
  end

  it "skips models rule when no models" do
    context[:models] = {}
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].map { |f| File.basename(f) }).to eq([ "rails-schema.md" ])
    end
  end

  describe "paths: frontmatter" do
    it "includes paths: frontmatter on schema rule" do
      Dir.mktmpdir do |dir|
        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
        expect(content).to start_with("---")
        expect(content).to include('- "db/schema.rb"')
        expect(content).to include('- "db/migrate/**"')
      end
    end

    # The auto-attach glob has to name the dump file the app actually committed,
    # or the rule never fires on a :sql app: db/schema.rb is never opened there.
    # ActiveRecord.schema_format is there on every Rails from 7.0.
    it "names db/structure.sql when the app configures :sql" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "schema.rb"), "# stale\n")
        allow(Rails).to receive(:root).and_return(Pathname.new(dir))
        allow(ActiveRecord).to receive(:schema_format).and_return(:sql)

        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
        expect(content).to include('- "db/structure.sql"')
        expect(content).not_to include('- "db/schema.rb"')
      end
    end

    it "names db/schema.rb when the app configures :ruby" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "structure.sql"), "CREATE TABLE users (id integer);\n")
        allow(Rails).to receive(:root).and_return(Pathname.new(dir))
        allow(ActiveRecord).to receive(:schema_format).and_return(:ruby)

        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
        expect(content).to include('- "db/schema.rb"')
        expect(content).not_to include('- "db/structure.sql"')
      end
    end

    # Rails 8.0.3+ dumps in the format database.yml gives the database, over ActiveRecord.schema_format.
    it "names the dump of database.yml's schema_format over the app-wide one" do
      lock = "GEM\n  remote: https://rubygems.org/\n  specs:\n    activerecord (8.0.3)\n\nDEPENDENCIES\n  activerecord\n"
      { "sql" => [ :ruby, "db/structure.sql", "db/schema.rb" ], "ruby" => [ :sql, "db/schema.rb", "db/structure.sql" ] }.each do |declared, (global, named, other)|
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config", "database.yml"), "#{RailsAiContext.environment_name}:\n  primary:\n    adapter: sqlite3\n    schema_format: #{declared}\n")
          File.write(File.join(dir, "Gemfile.lock"), lock)
          allow(Rails).to receive(:root).and_return(Pathname.new(dir))
          allow(ActiveRecord).to receive(:schema_format).and_return(global)

          described_class.new(context).call(dir)
          content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
          expect(content).to include(%(- "#{named}"))
          expect(content).not_to include(%(- "#{other}"))
        end
      end
    end

    # The static tier, where nothing is loaded and the dump on disk is the
    # only evidence there is.
    it "names db/structure.sql from disk when no configuration is reachable" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "db"))
        File.write(File.join(dir, "db", "structure.sql"), "CREATE TABLE users (id integer);\n")
        allow(Rails).to receive(:root).and_return(Pathname.new(dir))
        hide_const("ActiveRecord")

        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
        expect(content).to include('- "db/structure.sql"')
        expect(content).not_to include('- "db/schema.rb"')
      end
    end

    # A live listing that lacks a model's table says so.
    it "says a model's table is not found where the live database lacks it, in every rules file" do
      missing = { schema: { adapter: "sqlite3", tables: { "posts" => { columns: [] } } },
                  models: { "Post" => { table_name: "posts", associations: [] }, "Tag" => { table_name: "tags", associations: [] } } }
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        described_class.new(missing).call(dir)
        RailsAiContext::Serializers::OpencodeRulesSerializer.new(missing).call(dir)
        RailsAiContext::Serializers::CursorRulesSerializer.new(missing).call(dir)

        expect(File.read(File.join(dir, ".claude", "rules", "rails-models.md"))).to include("- **Tag** (table `tags` not found)", "- **Post** (table: posts)")
        expect(File.read(File.join(dir, "app", "models", "AGENTS.md"))).to include("- **Tag** (table `tags` not found)")
        expect(Dir[File.join(dir, ".cursor", "rules", "*")].map { |f| File.read(f) }.join).to include("- **Tag** (table `tags` not found)")
      end
      expect(RailsAiContext::Serializers::MarkdownSerializer.new(missing).call).to include("- Table: `tags` not found")
    end

    it "includes paths: frontmatter on models rule" do
      Dir.mktmpdir do |dir|
        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-models.md"))
        expect(content).to start_with("---")
        expect(content).to include('- "app/models/**/*.rb"')
      end
    end

    it "does NOT include paths: frontmatter on context rule" do
      allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)
      Dir.mktmpdir do |dir|
        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-context.md"))
        expect(content).not_to start_with("---")
      end
    end

    it "does NOT include paths: frontmatter on mcp-tools rule" do
      allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)
      Dir.mktmpdir do |dir|
        described_class.new(context).call(dir)
        content = File.read(File.join(dir, ".claude", "rules", "rails-mcp-tools.md"))
        expect(content).not_to start_with("---")
      end
    end
  end

  # A Rails 7.1 app with a SQLite analytics database beside its PostgreSQL
  # primary: the rule listed the primary's tables, and its paths missed
  # db/analytics_schema.rb and db/analytics_migrate/**.
  describe "an app with more than one database" do
    let(:multi_context) do
      serializer_context(
        schema: {
          adapter: "postgresql", total_tables: 2,
          tables: {
            "users" => { columns: [ { name: "id" }, { name: "email", type: "string" } ], primary_key: "id" },
            "settings" => { columns: [ { name: "id" }, { name: "key", type: "string" } ], primary_key: "id" }
          },
          secondary_databases: {
            "analytics" => {
              adapter: "static_parse", total_tables: 2,
              tables: {
                "page_views" => { columns: [ { name: "id" }, { name: "path", type: "string" } ], primary_key: "id" },
                "settings" => { columns: [ { name: "id" }, { name: "metric", type: "string" } ], primary_key: "id" }
              },
              note: "Parsed from db/analytics_schema.rb (from committed dump, not a live connection)",
              dump: "db/analytics_schema.rb", migrations_paths: [ "db/analytics_migrate" ]
            }
          }
        },
        multi_database: { databases: [ { name: "primary", adapter: "postgresql" }, { name: "analytics", adapter: "sqlite3" } ] },
        models: {
          "Setting" => { associations: [], validations: [], table_name: "settings", enums: { "scope" => { "global" => 0 } } },
          "Analytics::Setting" => { associations: [], validations: [], table_name: "settings", database: { writing: "analytics" },
                                    enums: { "period" => { "daily" => 0, "weekly" => 1 } } }
        }
      )
    end

    def schema_rule(ctx)
      Dir.mktmpdir do |dir|
        described_class.new(ctx).call(dir)
        File.read(File.join(dir, ".claude", "rules", "rails-schema.md"))
      end
    end

    it "triggers on every database's dump and migrations" do
      expect(schema_rule(multi_context)).to start_with(<<~FRONTMATTER)
        ---
        paths:
          - "db/schema.rb"
          - "db/migrate/**"
          - "db/analytics_schema.rb"
          - "db/analytics_migrate/**"
        ---
      FRONTMATTER
    end

    it "lists every database's tables under a heading naming the database" do
      content = schema_rule(multi_context)

      expect(content).to include("# Database Tables (4)")
      expect(content).to include("## primary (PostgreSQL, 2 tables)\n\n- **settings** (2 cols) - key:string\n")
      expect(content).to include("## analytics (SQLite, 2 tables)\n\n" \
                                 "_Parsed from db/analytics_schema.rb (from committed dump, not a live connection)._\n\n" \
                                 "- **page_views** (2 cols) - path:string\n- **settings** (2 cols) - metric:string\n")
    end

    it "puts each settings table's enums under its own database" do
      primary, analytics = schema_rule(multi_context).split("## analytics")

      expect(primary).to include("scope: global")
      expect(primary).not_to include("period:")
      expect(analytics).to include("period: daily, weekly")
      expect(analytics).not_to include("scope:")
    end

    it "names the database when only another database has tables" do
      multi_context[:schema][:tables] = {}

      content = schema_rule(multi_context)

      expect(content).to include("# Database Tables (2)", "## analytics (SQLite, 2 tables)")
      expect(content).not_to include("## primary")
    end

    it "keeps a single-database app's rule without database headings" do
      expect(schema_rule(context)).not_to include("## primary")
    end

    it "marks a database this environment does not configure in its heading" do
      multi_context[:multi_database][:databases].last[:environments] = %w[production]

      expect(schema_rule(multi_context)).to include("## analytics (production only, SQLite, 2 tables)")
    end

    it "names the first database by its own name where another database is named primary" do
      multi_context[:multi_database] = { primary_name: "animals", databases: [ { name: "animals", adapter: "postgresql" }, { name: "primary", adapter: "sqlite3" } ] }
      multi_context[:schema][:secondary_databases]["primary"] = multi_context[:schema][:secondary_databases].delete("analytics")

      expect(schema_rule(multi_context)).to include("## animals (PostgreSQL, 2 tables)", "## primary (SQLite, 2 tables)")
    end

    # Rails 8's queue, cache and cable databases: the framework's tables, read
    # on every load of the rule, said nothing about the app.
    it "leaves out a database a Rails framework keeps to itself" do
      multi_context[:schema][:secondary_databases]["queue"] = {
        adapter: "static_parse", total_tables: 2, dump: "db/queue_schema.rb",
        tables: { "solid_queue_jobs" => { columns: [ { name: "id" } ] }, "solid_queue_processes" => { columns: [ { name: "id" } ] } }
      }

      content = schema_rule(multi_context)

      expect(content).to include("# Database Tables (4)", "## analytics (SQLite, 2 tables)", "- **page_views**")
      expect(content).not_to include("queue", "solid_queue")
    end

    it "keeps a Rails 8 app's rule as a single database's" do
      context[:schema][:secondary_databases] = {
        "cache" => { adapter: "static_parse", total_tables: 1, dump: "db/cache_schema.rb", tables: { "solid_cache_entries" => { columns: [] } } }
      }

      expect(schema_rule(context)).to eq(schema_rule(context.merge(schema: context[:schema].except(:secondary_databases))))
    end
  end

  it "names the files it did not generate and why" do
    context[:models] = {}
    context[:schema] = { tables: {} }
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      rules = File.join(dir, ".claude", "rules")

      expect(result[:not_applicable]).to eq(
        File.join(rules, "rails-context.md") => "in the root file",
        File.join(rules, "rails-schema.md") => "no schema dump",
        File.join(rules, "rails-models.md") => "no models",
        File.join(rules, "rails-mcp-tools.md") => "in the root file",
        File.join(rules, "rails-components.md") => "no view components"
      )
      expect(File.exist?(File.join(rules, "rails-models.md"))).to be false
    end
  end
end
