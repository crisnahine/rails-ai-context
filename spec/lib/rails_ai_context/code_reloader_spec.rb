# frozen_string_literal: true

require "spec_helper"

# Invalidating the gem's caches is only half of staying fresh. A long-lived
# process (the MCP server, `watch`) keeps whatever Rails autoloaded at boot:
# Zeitwerk's eager_load_dir is idempotent, so a model file written after boot is
# never picked up, and the server answers "that model does not exist" about a
# file the caller just wrote. Routes escaped this because RouteIntrospector
# calls routes_reloader.execute_if_updated; nothing did the equivalent for code.
RSpec.describe RailsAiContext::CodeReloader do
  describe ".reloadable?" do
    it "is false in the static tier, where there is no app to reload" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      expect(described_class.reloadable?).to be(false)
    end

    # eager_load is the wrong flag. With enable_reloading off, Rails registers
    # no class_unload callback, so reload! reloads nothing however eager_load
    # is set - and this app is exactly that shape (eager_load false,
    # enable_reloading false), which is why gating on eager_load reported a
    # reload that never happened.
    # Rails 7.0 has no `enable_reloading` at all - stubbing it on the real
    # config fails there, which is the whole reason the guard exists. Drive a
    # stand-in config instead, one per supported spelling.
    def app_with_config(config)
      double("Rails.application", reloader: double("reloader"), config: config)
    end

    it "is false when reloading is disabled (7.1+ spelling)" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      config = double("config", enable_reloading: false, eager_load: false)
      allow(Rails).to receive(:application).and_return(app_with_config(config))
      expect(described_class.reloadable?).to be(false)
    end

    it "is true when reloading is enabled (7.1+ spelling)" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      config = double("config", enable_reloading: true)
      allow(Rails).to receive(:application).and_return(app_with_config(config))
      expect(described_class.reloadable?).to be(true)
    end

    # Rails 7.0: only cache_classes exists, and it is the inverse.
    it "falls back to cache_classes when enable_reloading is absent" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      config = double("config", cache_classes: true)
      allow(Rails).to receive(:application).and_return(app_with_config(config))
      expect(described_class.reloadable?).to be(false)

      config = double("config", cache_classes: false)
      allow(Rails).to receive(:application).and_return(app_with_config(config))
      expect(described_class.reloadable?).to be(true)
    end

    it "agrees with Zeitwerk about whether this app can reload" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(false)
      expect(described_class.reloadable?).to eq(Rails.autoloaders.main.reloading_enabled?)
    end
  end

  describe ".reload!" do
    it "asks Rails to reload and reports that it did" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      expect(Rails.application.reloader).to receive(:reload!)
      expect(described_class.reload!).to be(true)
    end

    it "does nothing when the app is not reloadable" do
      allow(described_class).to receive(:reloadable?).and_return(false)
      expect(Rails.application.reloader).not_to receive(:reload!)
      expect(described_class.reload!).to be(false)
    end

    # A reload failure must not take down a running MCP server: the caller
    # falls back to the previously loaded constants, which is stale but alive.
    it "survives a reloader that raises" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      allow(Rails.application.reloader).to receive(:reload!).and_raise(NameError, "boom")
      expect { expect(described_class.reload!).to be(false) }.not_to raise_error
    end

    it "survives a reloader that raises a ScriptError" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      allow(Rails.application.reloader).to receive(:reload!).and_raise(SyntaxError, "bad file")
      expect { expect(described_class.reload!).to be(false) }.not_to raise_error
    end

    # Rails' reloader redraws the routes too, and a routes file that raises
    # leaves the table cut short with the file marked seen.
    it "watches the routes reloader before it reloads" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      watched = nil
      expect(Rails.application.reloader).to receive(:reload!) do
        watched = Rails.application.routes_reloader.singleton_class.ancestors.map(&:to_s)
      end
      expect(described_class.reload!).to be(true)
      expect(watched).to include("RailsAiContext::CodeReloader::RoutesReloadOutcome")
    end
  end
  describe ".with_app_code" do
    it "runs the block exactly once when reloading is possible" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      runs = 0
      described_class.with_app_code { runs += 1 }
      expect(runs).to eq(1)
    end

    it "runs the block exactly once when reloading is not possible" do
      allow(described_class).to receive(:reloadable?).and_return(false)
      runs = 0
      described_class.with_app_code { runs += 1 }
      expect(runs).to eq(1)
    end

    it "returns the block's value" do
      allow(described_class).to receive(:reloadable?).and_return(false)
      expect(described_class.with_app_code { :answer }).to eq(:answer)
    end

    # The sharing lock is what makes Dependencies.interlock able to see this
    # call; without it a reload unloads constants mid-read.
    it "takes the executor's lock when a reload could land" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      expect(Rails.application.executor).to receive(:wrap).and_call_original
      described_class.with_app_code { :ok }
    end

    it "does not take the lock when nothing can reload" do
      allow(described_class).to receive(:reloadable?).and_return(false)
      expect(Rails.application.executor).not_to receive(:wrap)
      described_class.with_app_code { :ok }
    end

    it "lets an exception out rather than retrying the block" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      runs = 0
      expect {
        described_class.with_app_code { runs += 1; raise ArgumentError, "boom" }
      }.to raise_error(ArgumentError)
      expect(runs).to eq(1)
    end
  end

  # Under RAILS_ENV=test, or production with eager loading, an edit never
  # reaches reflection, and the answers said nothing of it.
  describe ".changed_code" do
    let(:models) { Rails.root.join("app", "models") }
    let(:loaded) { models.join("zz_loaded_thing.rb").to_s }
    let(:later) { models.join("zz_later_thing.rb").to_s }
    let(:added) { models.join("zz_added_thing.rb").to_s }

    before do
      allow(described_class).to receive(:reloadable?).and_return(false)
      File.write(loaded, "class ZzLoadedThing\nend\n")
      File.write(later, "class ZzLaterThing\nend\n")
      require loaded
    end

    after do
      [ loaded, later, added ].each { |file| FileUtils.rm_f(file) }
      $LOADED_FEATURES.delete(loaded)
      $LOADED_FEATURES.delete(later)
      %i[ZzLoadedThing ZzLaterThing].each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) }
    end

    it "is nothing before a server tracks the code it loaded" do
      File.write(loaded, "class ZzLoadedThing\n  def x = 1\nend\n")

      expect(described_class.changed_code).to eq([])
    end

    it "names a file edited after it loaded, and one added since" do
      described_class.track_loaded_code!
      File.write(loaded, "class ZzLoadedThing\n  def x = 1\nend\n")
      File.write(added, "class ZzAddedThing\nend\n")

      expect(described_class.changed_code).to eq(%w[app/models/zz_added_thing.rb app/models/zz_loaded_thing.rb])
    end

    # Zeitwerk loads what the walk asks for after the server started; that
    # is the code it holds, edits made before it included.
    it "leaves out a file edited before it loaded" do
      described_class.track_loaded_code!
      File.write(later, "class ZzLaterThing\n  def x = 1\nend\n")
      require later
      described_class.send(:code_loaded, later)

      expect(described_class.changed_code).to eq([])
    end

    it "tracks nothing in a process that reloads" do
      allow(described_class).to receive(:reloadable?).and_return(true)
      described_class.track_loaded_code!
      File.write(loaded, "class ZzLoadedThing\n  def x = 1\nend\n")

      expect(described_class.changed_code).to eq([])
    end
  end

  # Bootsnap's compile cache answers a reload with the code a file had
  # before a save that kept its size and the second of its mtime.
  describe ".compile_cached" do
    let(:files) do
      %w[app/models/post.rb config/routes.rb spec/models/post_spec.rb config/locales/en.yml].map { |path| Rails.root.join(path).to_s }
    end

    it "names the app code and the routes among the files, which this process loads" do
      allow(described_class).to receive(:bootsnap_compile_cache?).and_return(true)

      expect(described_class.compile_cached(files)).to eq(%w[app/models/post.rb config/routes.rb])
    end

    it "names nothing where Bootsnap's compile cache is off" do
      allow(described_class).to receive(:bootsnap_compile_cache?).and_return(false)

      expect(described_class.compile_cached(files)).to eq([])
    end
  end

  describe ".bootsnap_compile_cache?" do
    let(:hook) { RubyVM::InstructionSequence.singleton_class }

    after { hook.send(:remove_method, :load_iseq) if hook.method_defined?(:load_iseq, false) }

    it "is true once Bootsnap answers Ruby's load_iseq hook" do
      stub_const("Bootsnap::CompileCache::ISeq", Module.new)
      hook.define_method(:load_iseq) { |_path| nil }

      expect(described_class.bootsnap_compile_cache?).to be(true)
    end

    # DISABLE_BOOTSNAP_COMPILE_CACHE: Bootsnap is there, the hook is not.
    it "is false while nothing answers the hook" do
      stub_const("Bootsnap::CompileCache::ISeq", Module.new)

      expect(described_class.bootsnap_compile_cache?).to be(false)
    end
  end
end
