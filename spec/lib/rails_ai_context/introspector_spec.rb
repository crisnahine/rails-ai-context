# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    it "returns a complete context hash" do
      result = introspector.call

      expect(result[:ruby_version]).to eq(RUBY_VERSION)
      expect(result[:rails_version]).to eq(Rails.version)
      expect(result[:generator]).to include("rails-ai-context")
      expect(result[:generated_at]).to be_a(String)
    end

    it "names a booted run's engine when it is not CRuby" do
      expect(introspector.send(:ruby_engine)).to be_nil
      stub_const("RUBY_ENGINE", "jruby")
      stub_const("RUBY_ENGINE_VERSION", "9.4.8.0")
      expect(introspector.send(:ruby_engine)).to eq("JRuby 9.4.8.0")
    end

    it "rereads the app's Active Record settings on every run, inside an outer run too" do
      Dir.mktmpdir do |dir|
        application = File.join(dir, "config", "application.rb")
        FileUtils.mkdir_p(File.dirname(application))
        File.write(application, "class Application < Rails::Application\nend\n")
        static = described_class.new(RailsAiContext::StaticApp.new(dir))
        allow(static).to receive(:introspect_all) { RailsAiContext::Introspectors::ActiveRecordSettings.for(dir)[:schema_format] }
        expect(RailsAiContext::RunCache.around { static.call }).to be_nil

        File.write(application, "class Application < Rails::Application\n  config.active_record.schema_format = :sql\nend\n")

        expect(RailsAiContext::RunCache.around { static.call }).to eq(:sql)
      end
    end

    # Every count in a generated file is a different number depending on this,
    # and the files carried nothing that said which one they held.
    it "records the tier the run was answered in" do
      expect(introspector.call[:tier]).to eq("booted")

      RailsAiContext.tier = :static
      expect(described_class.new(RailsAiContext::StaticApp.new(Rails.root.to_s)).call[:tier]).to eq("static")
    ensure
      RailsAiContext.tier = :runtime
    end

    it "lists a routed action that only has a template" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "config"))
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        FileUtils.mkdir_p(File.join(dir, "app", "views", "pages"))
        File.write(File.join(dir, "config", "routes.rb"), "Rails.application.routes.draw do\n  get 'about', to: 'pages#about'\nend\n")
        File.write(File.join(dir, "app", "controllers", "pages_controller.rb"), "class PagesController < ApplicationController\nend\n")
        File.write(File.join(dir, "app", "views", "pages", "about.html.erb"), "")
        allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[routes controllers])

        RailsAiContext.tier = :static
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result.dig(:controllers, :controllers, "PagesController", :actions)).to eq([ "about" ])
      ensure
        RailsAiContext.tier = :runtime
      end
    end

    it "includes all configured introspectors" do
      result = introspector.call

      expect(result).to have_key(:schema)
      expect(result).to have_key(:models)
      expect(result).to have_key(:routes)
      expect(result).to have_key(:jobs)
      expect(result).to have_key(:gems)
      expect(result).to have_key(:conventions)
    end

    it "wires the 8 nervous-system introspectors into the full context" do
      result = introspector.call

      %i[initializers autoload connection_pool active_support credentials security observability env].each do |key|
        expect(result).to have_key(key), "expected orchestrator to return :#{key}"
        expect(result[key]).to be_a(Hash)
        expect(result[key]).not_to have_key(:error), "introspector :#{key} raised: #{result[key][:error]}"
      end
    end

    # This context is written to .ai-context.json, which the app commits - see
    # the Path entry in GLOSSARY.md for why a machine path there is a defect.
    #
    # The home directory is listed independently of what PortablePath knows:
    # built from its own prefixes alone, this passes whenever the module
    # returns none. A prefix counts only where a path can start: a checkout
    # at /app is not a leak inside `rails-ai-context-5.28.0/app/controllers`.
    it "carries no path from the generating machine" do
      prefixes = RailsAiContext::PortablePath.gem_roots +
        RailsAiContext::PortablePath.gem_checkouts.map(&:first) +
        [ File.join(Dir.home, "") ]

      machine_paths = []
      walk = lambda do |node, key|
        case node
        when Hash  then node.each { |k, v| walk.call(v, "#{key}.#{k}") }
        when Array then node.each_with_index { |v, i| walk.call(v, "#{key}[#{i}]") }
        when String then machine_paths << "#{key}: #{node}" if prefixes.any? { |p| node.match?(/(?<![\w.-])#{Regexp.escape(p)}/) }
        end
      end
      walk.call(introspector.call, "context")

      expect(machine_paths).to be_empty
    end

    # Installed through the app's Gemfile, the gem is booted with the app: its
    # own initializers and autoload dirs are not the app's, in any form.
    it "carries none of this gem's own initializers or autoload dirs" do
      own = RailsAiContext::PortablePath.relativize("#{RailsAiContext::Engine.root}/lib", Rails.root.to_s).delete_suffix("lib")
      context = introspector.call
      sources = Array(context.dig(:initializers, :initializers)).filter_map { |i| i[:source] }
      dirs = Array(context.dig(:autoload, :autoloaders)).flat_map { |l| Array(l[:root_dirs]) }

      expect((sources + dirs).grep(/\A#{Regexp.escape(own)}(?!spec)/)).to be_empty
    end

    it "costs only the controllers section when a routed controller's view folder cannot be listed" do
      skip "Windows ignores the folder's mode" if Gem.win_platform?
      Dir.mktmpdir do |dir|
        views = File.join(dir, "app", "views", "pages")
        FileUtils.mkdir_p([ File.join(dir, "config"), File.join(dir, "app", "controllers"), views ])
        File.write(File.join(dir, "config", "routes.rb"), "Rails.application.routes.draw do\n  get 'about', to: 'pages#about'\nend\n")
        File.write(File.join(dir, "app", "controllers", "pages_controller.rb"), "class PagesController < ApplicationController\n  def about; end\nend\n")
        File.chmod(0o000, views)
        allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[routes controllers])

        RailsAiContext.tier = :static
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:routes]).not_to have_key(:error)
        expect(result.dig(:controllers, :controllers, "PagesController", :actions)).to eq([ "about" ])
        expect(result[:_warnings]).to include(introspector: "controllers", error: a_string_including("app/views/pages").and(satisfy { |error| !error.include?(dir) }))
      ensure
        File.chmod(0o755, views) if views
        RailsAiContext.tier = :runtime
      end
    end

    it "names the controllers once when the section failed and the route pass fails too" do
      allow_any_instance_of(RailsAiContext::Introspectors::ControllerIntrospector).to receive(:call).and_raise(RuntimeError, "controllers broke")
      allow(RailsAiContext::Introspectors::ControllerIntrospector).to receive(:apply_routes).and_raise(RuntimeError, "routes pass broke")

      result = introspector.call

      expect(result[:_warnings].select { |warning| warning[:introspector] == "controllers" }).to eq([ { introspector: "controllers", error: "controllers broke" } ])
    end

    it "keeps the controllers section as it was when the route pass fails part way" do
      allow(RailsAiContext::Introspectors::ControllerIntrospector).to receive(:apply_routes) do |section, *|
        section[:controllers].each_value { |info| info[:actions] = [ "half_applied" ] if info.is_a?(Hash) }
        raise "routes pass broke"
      end

      listed = introspector.call[:controllers][:controllers].values.grep(Hash)

      expect(listed).not_to be_empty
      expect(listed.map { |info| info[:actions] }).not_to include([ "half_applied" ])
    end

    it "collects _warnings when an introspector fails" do
      allow_any_instance_of(RailsAiContext::Introspectors::GemIntrospector)
        .to receive(:call).and_raise(RuntimeError, "simulated failure")

      result = introspector.call

      expect(result[:gems]).to eq({ error: "simulated failure" })
      expect(result[:_warnings]).to be_an(Array)
      expect(result[:_warnings]).to include(
        hash_including(introspector: "gems", error: "simulated failure")
      )
    end

    it "names a file in an error message by its app-relative path" do
      root = Rails.root.to_s
      allow_any_instance_of(RailsAiContext::Introspectors::GemIntrospector)
        .to receive(:call).and_raise(RuntimeError, "cannot load #{root}/lib/broken.rb:3")
      allow_any_instance_of(RailsAiContext::Introspectors::ComponentIntrospector)
        .to receive(:call).and_return(components: [ { file: "app/components/a.rb", error: "undefined method in #{root}/app/components/a.rb:9" } ])

      result = introspector.call

      expect(result[:gems]).to eq(error: "cannot load lib/broken.rb:3")
      expect(result[:_warnings]).to include(introspector: "gems", error: "cannot load lib/broken.rb:3")
      expect(result.dig(:components, :components, 0, :error)).to eq("undefined method in app/components/a.rb:9")
    end

    it "names a gem file in an error message from its gem, with no install prefix" do
      gem_root = File.join(Gem.path.first, "gems")
      allow_any_instance_of(RailsAiContext::Introspectors::GemIntrospector)
        .to receive(:call).and_raise(RuntimeError, "#{gem_root}/x-1/lib/x.rb:3: boom")

      result = introspector.call

      expect(result[:_warnings]).to include(introspector: "gems", error: "x-1/lib/x.rb:3: boom")
    end

    it "only includes warnings for introspectors that actually failed" do
      allow_any_instance_of(RailsAiContext::Introspectors::GemIntrospector)
        .to receive(:call).and_raise(RuntimeError, "simulated failure")

      result = introspector.call

      expect(result[:_warnings]).to eq([ { introspector: "gems", error: "simulated failure" } ])
    end

    it "isolates introspector failures even when Rails.logger is nil" do
      broken = Class.new do
        def initialize(app); end

        def call
          raise "boom"
        end
      end
      stub_const("RailsAiContext::Introspector::INTROSPECTOR_MAP",
                 RailsAiContext::Introspector::INTROSPECTOR_MAP.merge(schema: broken))
      allow(Rails).to receive(:logger).and_return(nil)

      result = nil
      expect { result = introspector.call }.to output(/schema introspection failed/).to_stderr
      expect(result[:schema]).to eq(error: "boom")
      expect(result[:_warnings]).to include(introspector: "schema", error: "boom")
    end

    it "extracts schema with tables" do
      result = introspector.call
      schema = result[:schema]

      expect(schema[:adapter]).not_to be_nil
      # Live DB may not load schema on all Rails versions via Combustion;
      # fall back to verifying static parse produces tables from schema.rb
      if schema[:tables].empty?
        static = RailsAiContext::Introspectors::SchemaIntrospector.new(Rails.application).send(:static_schema_parse)
        expect(static[:tables]).to have_key("users")
        expect(static[:tables]).to have_key("posts")
      else
        expect(schema[:tables]).to have_key("users")
        expect(schema[:tables]).to have_key("posts")
      end
    end
  end

  describe "static tier dispatch" do
    let(:static_app) { RailsAiContext::StaticApp.new(Dir.pwd) }

    around do |example|
      RailsAiContext.tier = :static
      RailsAiContext.static_reason = "RuntimeError: FATAL_ENV_MISSING"
      example.run
    ensure
      RailsAiContext.tier = :runtime
      RailsAiContext.static_reason = nil
    end

    it "routes sections through static_call when the introspector provides one" do
      static_capable = Class.new do
        extend RailsAiContext::Introspectors::StaticTier
        static_tier :alternate_source

        def initialize(app); end

        def call
          raise "runtime path must not run in static tier"
        end

        def static_call
          { total: 7, confidence: RailsAiContext::Confidence::STATIC }
        end
      end
      stub_const("RailsAiContext::Introspector::INTROSPECTOR_MAP",
                 RailsAiContext::Introspector::INTROSPECTOR_MAP.merge(schema: static_capable))

      result = RailsAiContext::Introspector.new(static_app).call
      expect(result[:schema]).to eq(total: 7, confidence: "[STATIC]")
    end

    it "isolates a raising static_call to its own section" do
      exploding = Class.new do
        extend RailsAiContext::Introspectors::StaticTier
        static_tier :alternate_source

        def initialize(app); end

        def static_call
          raise "static boom"
        end
      end
      stub_const("RailsAiContext::Introspector::INTROSPECTOR_MAP",
                 RailsAiContext::Introspector::INTROSPECTOR_MAP.merge(schema: exploding))

      result = RailsAiContext::Introspector.new(static_app).call
      expect(result[:schema]).to eq(error: "static boom")
    end

    it "marks runtime-only sections unavailable, with the boot reason" do
      result = RailsAiContext::Introspector.new(static_app).call
      expect(result[:config]).to eq(
        unavailable: "requires a booted Rails app (RuntimeError: FATAL_ENV_MISSING)"
      )
    end

    # Against the gem's own directory this passed only because bundler had
    # written a Gemfile.lock there, and that file is gitignored: point
    # BUNDLE_GEMFILE elsewhere and the section answers "No Gemfile.lock
    # found". The fixture ships one, so what this asserts is the tier.
    it "runs a files-only section's own call rather than refusing" do
      files_app = RailsAiContext::StaticApp.new(File.expand_path("../../fixtures/static_app", __dir__))
      result = RailsAiContext::Introspector.new(files_app).call
      expect(result[:gems]).to include(:total_gems)
    end

    # The lockfile says what is installed, and the marker it replaces landed
    # mid-sentence in files the user commits.
    it "reads the Rails version from the lockfile" do
      files_app = RailsAiContext::StaticApp.new(File.expand_path("../../fixtures/static_app", __dir__))
      expect(RailsAiContext::Introspector.new(files_app).call[:rails_version]).to eq("7.2.2")
    end

    # The directory is not the app's name: a checkout can be
    # "blog" where the app declares Journal, and the name heads onboard
    # and every generated context file.
    it "names the app from the module config/application.rb declares" do
      files_app = RailsAiContext::StaticApp.new(File.expand_path("../../fixtures/static_app", __dir__))
      expect(RailsAiContext::Introspector.new(files_app).call[:app_name]).to eq("StaticApp")
    end

    let(:fixture_app) { RailsAiContext::StaticApp.new(File.expand_path("../../fixtures/static_app", __dir__)) }

    # A collector rescue keeps the rest of the section; the part it lost is a warning, not an empty list.
    it "keeps the section and names the collector that failed inside it" do
      allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[turbo])
      allow_any_instance_of(RailsAiContext::Introspectors::TurboIntrospector).to receive(:frame_id).and_raise(RuntimeError, "boom")

      result = RailsAiContext::Introspector.new(fixture_app).call

      expect(result[:turbo]).not_to have_key(:error)
      expect(result[:turbo][:turbo_frames]).to eq([])
      expect(result[:turbo][:stream_subscriptions]).not_to be_empty
      expect(result[:_warnings]).to eq([ { introspector: "turbo", collector: "extract_turbo_frames", error: "boom" } ])
    end

    it "lists five failed collectors of a section and counts the rest" do
      allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[turbo])
      allow_any_instance_of(RailsAiContext::Introspectors::TurboIntrospector).to receive(:call) do
        7.times { |i| RailsAiContext.debug_fail(RuntimeError.new("broke in #{fixture_app.root}/app/views/#{i}.erb"), [], label: "read #{fixture_app.root}/app/views/#{i}.erb") }
        {}
      end

      warnings = RailsAiContext::Introspector.new(fixture_app).call[:_warnings]

      expect(warnings.size).to eq(6)
      expect(warnings.first).to eq(introspector: "turbo", collector: "read app/views/0.erb", error: "broke in app/views/0.erb")
      expect(warnings.last).to eq(introspector: "turbo", collector: "2 more collectors", error: "run with DEBUG=1 to see each", count: 2)
    end

    it "warns each section that reads a value whose cached read had a collector fail" do
      allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[turbo stimulus])
      shared = -> { RailsAiContext::RunCache.fetch(:shared) { RailsAiContext.debug_fail(RuntimeError.new("boom"), [], label: "shared read") } && {} }
      allow_any_instance_of(RailsAiContext::Introspectors::TurboIntrospector).to receive(:call) { shared.call }
      allow_any_instance_of(RailsAiContext::Introspectors::StimulusIntrospector).to receive(:call) { shared.call }

      warnings = RailsAiContext::Introspector.new(fixture_app).call[:_warnings]

      expect(warnings).to eq([ { introspector: "turbo", collector: "shared read", error: "boom" },
                               { introspector: "stimulus", collector: "shared read", error: "boom" } ])
    end

    it "names a section that raised once, with no collector warnings beside it" do
      allow(RailsAiContext.configuration).to receive(:introspectors).and_return(%i[turbo])
      allow_any_instance_of(RailsAiContext::Introspectors::TurboIntrospector).to receive(:frame_id).and_raise(RuntimeError, "boom")
      allow_any_instance_of(RailsAiContext::Introspectors::TurboIntrospector).to receive(:detect_turbo_native).and_raise(RuntimeError, "native broke")

      result = RailsAiContext::Introspector.new(fixture_app).call

      expect(result[:_warnings]).to eq([ { introspector: "turbo", error: "native broke" } ])
    end

    it "does not count unavailable sections as warnings" do
      result = RailsAiContext::Introspector.new(static_app).call
      Array(result[:_warnings]).each do |w|
        expect(w[:error]).not_to include("requires a booted Rails app")
      end
    end

    it "builds base fields without Rails" do
      Dir.mktmpdir do |dir|
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:app_name]).to eq(File.basename(dir))
        expect(result[:rails_version]).to include("UNAVAILABLE")
        expect(result[:environment]).to be_a(String)
        expect(result[:generated_at]).to match(/\d{4}-\d{2}-\d{2}T/)
      end
    end

    # An app can bundle railties without the rails meta-gem,
    # and it is still a Rails app at that version.
    it "answers the Rails version from railties when the meta-gem is absent" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  specs:\n    railties (8.0.5.1)\n")
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:rails_version]).to eq("8.0.5.1")
      end
    end

    it "answers the Rails version from a lockfile beside the app" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  specs:\n    rails (7.2.2)\n")
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result[:rails_version]).to eq("7.2.2")
      end
    end

    # The interpreter running this gem is not the app's: statically it is
    # whatever the binary was installed under, and .ai-context.json describes
    # the app. The Rails version already reads the lockfile here.
    it "answers the Ruby version from the app's lockfile, not the running interpreter" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  specs:\n    rails (7.2.2)\n\nRUBY VERSION\n   ruby 4.0.6\n")
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:ruby_version]).to eq("4.0.6")
      end
    end

    it "says why the Rails version is unknown when boot.rb's Gemfile is outside the app" do
      Dir.mktmpdir do |engine|
        dummy = File.join(engine, "test/dummy")
        FileUtils.mkdir_p([ File.join(dummy, "config"), File.join(dummy, ".git") ])
        File.write(File.join(dummy, "config/boot.rb"), %(ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../../../Gemfile", __dir__)\n))
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dummy)).call

        expect(result[:rails_version]).to include("config/boot.rb points Bundler at `../../Gemfile`, outside the app's git repository")
      end
    end

    it "answers the Ruby engine the app's lockfile names" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "Gemfile.lock"), "GEM\n  specs:\n    rails (7.2.2)\n\nRUBY VERSION\n   ruby 3.1.4p0 (jruby 9.4.8.0)\n")
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:ruby_engine]).to eq("JRuby 9.4.8.0")
      end
    end

    # The interpreter the binary was installed under is not an answer about
    # the app, and the same sentence already refuses the Rails version.
    it "refuses the Ruby version when the app declares none" do
      Dir.mktmpdir do |dir|
        result = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:ruby_version]).to eq("[UNAVAILABLE: app declares none]")
        expect(result[:ruby_version]).not_to include(RUBY_VERSION)
      end
    end
  end

  describe "INTROSPECTOR_MAP / PRESETS drift guard" do
    it "every PRESETS entry is registered in INTROSPECTOR_MAP" do
      RailsAiContext::Configuration::PRESETS.each do |preset_name, names|
        names.each do |name|
          expect(described_class::INTROSPECTOR_MAP).to have_key(name),
            "Preset :#{preset_name} references unknown introspector #{name.inspect} - add it to INTROSPECTOR_MAP or remove from PRESETS"
        end
      end
    end

    it "the :full preset holds every introspector in INTROSPECTOR_MAP" do
      missing = described_class::INTROSPECTOR_MAP.keys - RailsAiContext::Configuration::PRESETS[:full]
      expect(missing).to be_empty,
        "INTROSPECTOR_MAP has #{missing.inspect} but PRESETS[:full], the default set, does not run it - add it to PRESETS[:full]"
    end

    it "records an unknown introspector name as that section's error instead of raising" do
      config = RailsAiContext.configuration
      original = config.introspectors
      config.introspectors = [ :nonexistent_thing ]
      result = nil
      expect { result = described_class.new(Rails.application).call }
        .not_to raise_error # errors are captured per-introspector via rescue
      expect(result[:nonexistent_thing]).to include(error: /Unknown introspector/)
    ensure
      config.introspectors = original
    end
  end

  # `static_parse` names no database. Laundering it at each surface left the
  # ones nobody thought of - .ai-context.json and rails://schema - saying
  # "static_parse" beside a multi_database section in the same file saying
  # "sqlite3". Resolved here, the context never carries the placeholder.
  describe "the schema adapter it hands downstream" do
    let(:static_app) { RailsAiContext::StaticApp.new(File.expand_path("spec/fixtures/static_app")) }

    subject(:schema) { described_class.new(static_app).call[:schema] }

    it "names a real database rather than the parse mode" do
      expect(schema[:adapter]).to eq("SQLite")
    end

    it "keeps the raw observation for a reader that needs it" do
      expect(schema[:adapter_source]).to eq("static_parse")
    end

    it "agrees with the seam every other surface asks" do
      context = described_class.new(static_app).call
      expect(context[:schema][:adapter]).to eq(RailsAiContext::SchemaAdapter.label(context))
    end

    # The surface the generated file is built from.
    it "carries the resolved name into .ai-context.json" do
      context = described_class.new(static_app).call
      json = JSON.parse(RailsAiContext::Serializers::JsonSerializer.new(context).call)
      expect(json.dig("schema", "adapter")).to eq("SQLite")
    end

    it "leaves an observed adapter alone" do
      context = { schema: { adapter: "PostgreSQL" } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(adapter: "PostgreSQL")
    end

    it "names an observed adapter by its label and keeps the observation" do
      context = { schema: { adapter: "PostGIS" } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(adapter: "PostgreSQL", adapter_source: "PostGIS")
    end

    it "leaves a failed schema section alone" do
      context = { schema: { error: "boom" } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(error: "boom")
    end

    it "does not answer for a section that never claimed an adapter" do
      context = { schema: { total_tables: 7 } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(total_tables: 7)
    end

    it "treats an explicit nil the same as no claim at all" do
      context = { schema: { adapter: nil } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(adapter: nil)
    end

    # "unknown" is a placeholder too. Trading one for another buys nothing and
    # buries the parse mode, which at least says how the schema was read.
    it "keeps the parse mode when nothing resolves the database" do
      context = { schema: { adapter: "static_parse" } }
      described_class.new(static_app).send(:resolve_schema_adapter, context)
      expect(context[:schema]).to eq(adapter: "static_parse")
    end

    # It reads two other sections, so a malformed one must cost this answer,
    # not the whole context - the same isolation every section already gets.
    it "leaves the placeholder standing rather than taking the context down" do
      context = { schema: { adapter: "static_parse" }, multi_database: { databases: [ "primary" ] } }
      allow(RailsAiContext).to receive(:log_warn)

      expect { described_class.new(static_app).send(:resolve_schema_adapter, context) }.not_to raise_error
      expect(context[:schema][:adapter]).to eq("static_parse")
    end
  end
end
