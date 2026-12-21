# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetConfig do
  before { described_class.reset_cache! }

  let(:config_data) do
    {
      cache_store: "redis_cache_store",
      session_store: "cookie_store",
      timezone: "UTC",
      queue_adapter: "solid_queue",
      mailer: { delivery_method: "smtp", default_from: "noreply@example.com" },
      middleware_stack: %w[
        ActionDispatch::HostAuthorization
        Rack::Sendfile
        ActionDispatch::Static
        ActionDispatch::Executor
        CustomRateLimiter
        Rack::Attack
      ],
      initializers: %w[
        filter_parameter_logging.rb
        inflections.rb
        stripe.rb
        sidekiq.rb
        cors.rb
      ],
      current_attributes: %w[Current]
    }
  end

  let(:gems_data) do
    { notable_gems: [ { name: "devise", version: "4.9.4", category: "auth" } ] }
  end

  let(:auth_data) { { authentication: { devise: [ { model: "User" } ] } } }

  before do
    allow(described_class).to receive(:cached_context).and_return({
      config: config_data,
      gems: gems_data,
      auth: auth_data
    })
  end

  context "when running in the static tier" do
    before do
      allow(described_class).to receive(:cached_context)
        .and_return({ config: { unavailable: "requires a booted Rails app" } })
      allow(Rails).to receive(:configuration).and_raise(NameError, "no booted app")
    end

    it "refuses before reading any runtime configuration" do
      text = described_class.call.content.first[:text]
      expect(text).to include("[UNAVAILABLE: requires a booted Rails app]")
      expect(text).not_to include("**Database:**")
    end
  end

  describe "a default Rails 8 production config" do
    it "reads the cable config Action Cable loaded for this environment and the primary database's adapter" do
      server = double(config: double(cable: { "adapter" => "solid_cable", "connects_to" => { "database" => { "writing" => "cable" } } }))
      stub_const("ActionCable", Module.new { define_singleton_method(:server) { server } })
      allow(Rails.configuration).to receive(:database_configuration).and_return(
        Rails.env => { "primary" => { "adapter" => "sqlite3" }, "cable" => { "adapter" => "sqlite3" } }
      )

      text = described_class.call.content.first[:text]

      expect(text).to include("- **Action Cable:** solid_cable")
      expect(text).to include("- **Database:** SQLite")
    end

    # The database family's name, as the schema, onboard and runtime surfaces
    # show it; an adapter with no family stays as database.yml writes it.
    { "mysql2" => "MySQL", "trilogy" => "MySQL", "postgresql" => "PostgreSQL", "postgis" => "PostgreSQL",
      "sqlite3" => "SQLite", "sqlserver" => "sqlserver" }.each do |adapter, shown|
      it "shows a #{adapter} database as #{shown}" do
        allow(Rails.configuration).to receive(:database_configuration).and_return(Rails.env => { "adapter" => adapter })

        expect(described_class.call.content.first[:text]).to include("- **Database:** #{shown}\n")
      end
    end
  end

  describe ".call" do
    it "returns application configuration" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Application Configuration")
    end

    it "includes cache store" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("redis_cache_store")
    end

    it "includes session store" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("cookie_store")
    end

    it "includes timezone" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("UTC")
    end

    it "includes queue adapter" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("solid_queue")
    end

    it "includes mailer configuration" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Mailer")
      expect(text).to include("smtp")
    end

    it "shows custom middleware only, filtering defaults" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Custom Middleware")
      expect(text).to include("CustomRateLimiter")
      expect(text).to include("Rack::Attack")
      # Default Rails middleware should be filtered out
      expect(text).not_to include("ActionDispatch::HostAuthorization")
    end

    context "with a middleware section to split the stack against" do
      before do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          gems: gems_data,
          auth: auth_data,
          middleware: {
            custom_middleware: [ { class_name: "CustomRateLimiter", file: "app/middleware/custom_rate_limiter.rb" } ],
            middleware_from_initializers: [
              { middleware: "Rack::Attack", action: "use", file: "config/initializers/rack_attack.rb" }
            ]
          }
        })
      end

      it "names the app's own classes with their files and the rest as stack additions" do
        text = described_class.call.content.first[:text]

        expect(text).to include("## Custom Middleware")
        expect(text).to include("- `CustomRateLimiter` (app/middleware/custom_rate_limiter.rb)")
        expect(text).to include("### Added to the stack")
        expect(text).to include("- `Rack::Attack`")
      end
    end

    context "with a config.ru that adds middleware and a mount" do
      before do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          gems: gems_data,
          auth: auth_data,
          middleware: {
            custom_middleware: [],
            rackup: [ { call: "use", target: "Rack::ContentLength", line: 2 }, { call: "map", target: '"/health"', line: 3 } ]
          }
        })
      end

      it "lists them as running in front of the Rails stack" do
        text = described_class.call.content.first[:text]

        expect(text).to include("## config.ru (runs before the Rails middleware stack)")
        expect(text).to include("- `use Rack::ContentLength` (line 2)")
        expect(text).to include("- `map \"/health\"` (line 3) - its own Rack app; requests under it never reach Rails' router")
      end

      it "still lists them when the static tier cannot answer the rest, reading config.ru alone" do
        root = Dir.mktmpdir
        File.write(File.join(root, "config.ru"), "use Rack::ContentLength\nmap \"/health\" do\n  run ->(env) { [200, {}, []] }\nend\n")
        allow(RailsAiContext.configuration).to receive(:app_root).and_return(root)
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        text = described_class.call.content.first[:text]

        expect(described_class).not_to have_received(:cached_context)
        expect(text).to include("[UNAVAILABLE")
        expect(text).to include("## config.ru (runs before the Rails middleware stack)\n- `use Rack::ContentLength` (line 1)")
        expect(text).not_to include("## Initializers")
      ensure
        FileUtils.rm_rf(root)
      end

      it "says config.ru was not read when it does not parse" do
        allow(described_class).to receive(:cached_context).and_return({ config: config_data, middleware: { rackup: [ { unread: "config.ru does not parse" } ] } })
        text = described_class.call.content.first[:text]

        expect(text).to include("## config.ru (runs before the Rails middleware stack)\n- not read: config.ru does not parse, so the middleware it adds is unknown")
      end

      it "reads no config.ru in the static tier when the middleware introspector is off, as the booted tier does" do
        root = Dir.mktmpdir
        File.write(File.join(root, "config.ru"), "use Rack::ContentLength\n")
        allow(RailsAiContext.configuration).to receive(:app_root).and_return(root)
        allow(RailsAiContext.configuration).to receive(:introspectors).and_return(RailsAiContext::Configuration::PRESETS[:standard])
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)

        expect(described_class.call.content.first[:text]).not_to include("## config.ru")
      ensure
        FileUtils.rm_rf(root)
      end

      it "says which map a middleware sits inside and the condition it runs under" do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          middleware: {
            rackup: [
              { call: "use", target: "Yabeda::Prometheus::Exporter", line: 2, condition: 'if ENV["PROMETHEUS"] == "true"' },
              { call: "use", target: "Rack::Protection::JsonCsrf", line: 6, within: '(subdir || "/")' }
            ]
          }
        })
        text = described_class.call.content.first[:text]

        expect(text).to include('- `use Yabeda::Prometheus::Exporter` (line 2, if ENV["PROMETHEUS"] == "true")')
        expect(text).to include('- `use Rack::Protection::JsonCsrf` (line 6, inside `map (subdir || "/")`)')
      end
    end

    context "with no custom middleware of the app's own" do
      before do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          gems: gems_data,
          auth: auth_data,
          middleware: { custom_middleware: [], middleware_from_initializers: [] }
        })
      end

      it "says so rather than calling every gem middleware custom" do
        text = described_class.call.content.first[:text]

        expect(text).to include("- No custom middleware in app/middleware/ or lib/middleware/")
        expect(text).to include("### Added to the stack")
        expect(text).to include("- `CustomRateLimiter`")
        expect(text).to include("- `Rack::Attack`")
      end
    end

    context "with no middleware section, as the standard preset builds the context" do
      it "does not claim the app has no middleware of its own, since nothing checked" do
        allow(RailsAiContext.configuration).to receive(:introspectors).and_return(RailsAiContext::Configuration::PRESETS[:standard])
        text = described_class.call.content.first[:text]

        expect(text).not_to include("No custom middleware in app/middleware/ or lib/middleware/")
        expect(text).to include("- Not checked which of these the app owns: the middleware introspector did not answer")
        expect(text).to include("### Added to the stack")
        expect(text).to include("- `CustomRateLimiter`")
      end
    end

    it "lists all initializers, including stock ones" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Initializers")
      expect(text).to include("stripe.rb")
      expect(text).to include("sidekiq.rb")
      # Stock initializers often carry active code, so they are listed too
      expect(text).to match(/^- `filter_parameter_logging.rb`/)
      expect(text).to match(/^- `inflections.rb`/)
    end

    it "shows CurrentAttributes" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("CurrentAttributes")
      expect(text).to include("Current")
    end

    # No devise gem in the payload, so only the auth section can answer Devise.
    it "detects auth framework from the auth section" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: { notable_gems: [] },
        auth: auth_data
      })

      text = described_class.call.content.first[:text]
      expect(text).to include("**Auth:** Devise")
    end

    it "names the Rails 8 built-in auth the section reports" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: { notable_gems: [] },
        auth: { authentication: { rails_auth: { session_model: "Session" } } }
      })

      expect(described_class.call.content.first[:text]).to include("Rails 8 authentication (built-in)")
    end

    # Devise is read first on purpose: an app that generated the built-in auth
    # and then moved to Devise still carries the generated files.
    it "answers Devise when the section reports both" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: gems_data,
        auth: { authentication: { devise: [ { model: "User" } ], rails_auth: { session_model: "Session" } } }
      })

      text = described_class.call.content.first[:text]
      expect(text).to include("**Auth:** Devise")
      expect(text).not_to include("Rails 8 authentication")
    end

    # An Authentication concern alone named every hand-written session login
    # "Rails 8 authentication", while the auth section, which wants the
    # generator's Session and Current models, said otherwise.
    it "reads an Authentication concern without Session and Current as the app's own" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
        File.write(File.join(dir, "app/controllers/concerns/authentication.rb"), "module Authentication\nend\n")
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(dir))
        context = { config: config_data, gems: { notable_gems: [] }, auth: { authentication: { has_secure_password: [ "User" ] } } }
        allow(described_class).to receive(:cached_context).and_return(context)

        text = described_class.call.content.first[:text]
        expect(text).to include("**Auth:** has_secure_password on User, the app's own Authentication concern " \
                                "(`app/controllers/concerns/authentication.rb`); no authentication gem or generator")

        # Without the auth section, the same rule is read from the files.
        allow(described_class).to receive(:cached_context).and_return(context.except(:auth))
        expect(described_class.call.content.first[:text]).not_to include("Rails 8 authentication")
        FileUtils.mkdir_p(File.join(dir, "app/models"))
        File.write(File.join(dir, "app/models/session.rb"), "class Session; end\n")
        File.write(File.join(dir, "app/models/current.rb"), "class Current; end\n")
        expect(described_class.call.content.first[:text]).to include("**Auth:** Rails 8 authentication (built-in)")
      end
    end
  end

  describe "assets stack from frontend introspector" do
    it "uses frontend framework introspector data when available" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: gems_data,
        frontend_frameworks: {
          frameworks: { react: "18.2.0", vue: nil },
          build_tool: "vite",
          component_libraries: { tailwindcss: "3.4.0" }
        }
      })

      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("React")
      expect(text).to include("Vue")
      expect(text).to include("Vite")
      expect(text).to include("Tailwind")
    end

    it "names the pipeline from the gems the introspector emits" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: { notable_gems: [ { name: "propshaft", version: "1.0.0", category: "assets" } ] }
      })

      expect(described_class.call.content.first[:text]).to include("Propshaft")
    end

    context "with a real Gemfile.lock through the gem introspector" do
      let(:lock_tmpdir) { Dir.mktmpdir }

      after { FileUtils.remove_entry(lock_tmpdir) }

      def gems_section_for(specs)
        body = [ "GEM", "  remote: https://rubygems.org/", "  specs:" ]
        body += specs.map { |line| "    #{line}" }
        body += [ "", "PLATFORMS", "  ruby", "", "DEPENDENCIES", "  rails (~> 8.0)" ]
        body += specs.map { |line| "  #{line.split.first}" } << ""
        File.write(File.join(lock_tmpdir, "Gemfile.lock"), body.join("\n"))
        RailsAiContext::Introspectors::GemIntrospector.new(RailsAiContext::StaticApp.new(lock_tmpdir)).call
      end

      it "names Sprockets when the lockfile carries sprockets-rails" do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          gems: gems_section_for([ "sprockets-rails (3.5.2)", "sprockets (4.2.1)" ])
        })

        expect(described_class.call.content.first[:text]).to include("Sprockets")
      end

      it "names Sorcery when the lockfile carries sorcery" do
        allow(described_class).to receive(:cached_context).and_return({
          config: config_data,
          gems: gems_section_for([ "sorcery (0.16.5)" ])
        })

        expect(described_class.call.content.first[:text]).to include("**Auth:** Sorcery")
      end
    end

    it "falls back gracefully when frontend introspector has error" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: gems_data,
        frontend_frameworks: { error: "failed" }
      })

      result = described_class.call
      text = result.content.first[:text]
      # Should not crash - assets line may be absent or show only pipeline
      expect(text).to include("Application Configuration")
    end

    it "falls back when no frontend data at all" do
      allow(described_class).to receive(:cached_context).and_return({
        config: config_data,
        gems: gems_data
      })

      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Application Configuration")
    end
  end

  describe "Active Storage and Action Mailer detection" do
    it "shows Active Storage service when configured" do
      stub_const("ActiveStorage", Module.new)
      allow(described_class).to receive(:detect_active_storage).and_return("amazon")

      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Active Storage")
      expect(text).to include("amazon")
    end

    it "shows Action Mailer delivery method" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Mailer delivery")
      expect(text).to include("smtp")
    end

    it "prints the mailer delivery method once" do
      text = described_class.call.content.first[:text]

      expect(text.scan("smtp").size).to eq(1)
      expect(text).to include("- **Mailer config:** default_from: noreply@example.com")
    end

    it "leaves out Active Storage when its config cannot be read" do
      stub_const("ActiveStorage", Module.new)
      allow(Rails.application).to receive(:config).and_raise(NoMethodError, "no config")

      expect(described_class.send(:detect_active_storage)).to be_nil
    end

    it "handles missing Active Storage gracefully" do
      allow(described_class).to receive(:detect_active_storage).and_return(nil)

      result = described_class.call
      text = result.content.first[:text]
      expect(text).not_to include("Active Storage")
    end

    it "handles missing mailer delivery gracefully" do
      config_data[:mailer] = { default_from: "noreply@example.com" }

      result = described_class.call
      text = result.content.first[:text]
      expect(text).not_to include("Mailer delivery")
    end
  end

  # There is no cable.yml read of its own: the server config is the one source.
  describe "Action Cable from Rails config API" do
    def stub_cable(cable)
      server = double(config: double(cable: cable))
      stub_const("ActionCable", Module.new { define_singleton_method(:server) { server } })
    end

    it "reads the adapter from the server's cable config" do
      stub_cable({ adapter: "redis", url: "redis://localhost:6379/1" })

      expect(described_class.call.content.first[:text]).to include("- **Action Cable:** redis")
    end

    it "leaves the Action Cable line out when the server has no cable config" do
      stub_cable(nil)

      text = described_class.call.content.first[:text]
      expect(text).to include("# Application Configuration")
      expect(text).not_to include("Action Cable")
    end
  end

  describe "edge cases" do
    it "handles missing config data" do
      allow(described_class).to receive(:cached_context).and_return({})
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("not available")
    end

    it "handles config introspection error" do
      allow(described_class).to receive(:cached_context).and_return({
        config: { error: "something went wrong" }
      })
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("failed")
      expect(text).to include("something went wrong")
    end

    it "handles empty middleware stack" do
      config_data[:middleware_stack] = []
      result = described_class.call
      text = result.content.first[:text]
      expect(text).not_to include("Custom Middleware")
    end

    it "handles empty initializers" do
      config_data[:initializers] = []
      result = described_class.call
      text = result.content.first[:text]
      expect(text).not_to include("Initializers")
    end

    it "handles nil mailer" do
      config_data[:mailer] = nil
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to include("Application Configuration")
      expect(text).not_to include("Mailer config:")
      expect(text).not_to include("Mailer delivery")
    end

    it "names each CurrentAttributes class's attributes, defaults and reset hooks" do
      config_data[:current_attribute_details] = {
        "Current" => { attributes: [ { name: "user" }, { name: "session" }, { name: "locale", default: '"en"' } ], hooks: %w[resets] }
      }

      text = described_class.call.content.first[:text]

      expect(text).to include("- `Current`: user, session, locale (default `\"en\"`); hooks: `resets`")
    end

    it "handles empty current_attributes" do
      config_data[:current_attributes] = []
      result = described_class.call
      text = result.content.first[:text]
      expect(text).not_to include("CurrentAttributes")
    end
  end
  # An empty file has no comments to be commented out, and the note sent a
  # reader to open it expecting commented-out config.
  describe "the note on an initializer file" do
    let(:tmpdir) { Dir.mktmpdir }

    before do
      FileUtils.mkdir_p(File.join(tmpdir, "config", "initializers"))
      File.write(File.join(tmpdir, "config", "initializers", "assets.rb"), "")
      File.write(File.join(tmpdir, "config", "initializers", "view_annotations.rb"),
                 "# Be sure to restart your server when you modify this file.\n#\n# config.x = true\n")
      FileUtils.mkdir_p(File.join(tmpdir, "config", "initializers", "i18n"))
      File.write(File.join(tmpdir, "config", "initializers", "i18n", "locale.rb"), "# config.i18n.default_locale = :de\n")
      allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
      allow(described_class).to receive(:cached_context).and_return(
        config: { initializers: %w[assets.rb i18n/locale.rb view_annotations.rb] }
      )
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "calls an empty file empty" do
      text = described_class.call.content.first[:text]

      expect(text).to include("- `assets.rb` - empty")
    end

    it "still calls an all-comment file commented out" do
      text = described_class.call.content.first[:text]

      expect(text).to include("- `view_annotations.rb` - all commented out")
    end

    it "reads a nested initializer at its path under config/initializers" do
      text = described_class.call.content.first[:text]

      expect(text).to include("- `i18n/locale.rb` - all commented out")
    end
  end
end
