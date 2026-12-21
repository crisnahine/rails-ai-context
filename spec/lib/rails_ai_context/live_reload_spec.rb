# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::LiveReload do
  let(:app) { Rails.application }
  let(:mcp_server) { instance_double("MCP::Server") }
  let(:live_reload) { described_class.new(app, mcp_server) }

  describe "#initialize" do
    it "stores the app and MCP server references" do
      expect(live_reload.app).to eq(app)
      expect(live_reload.mcp_server).to eq(mcp_server)
    end

    # The gate compares a change batch with the fingerprint taken here, so a
    # batch that changed nothing tells the client nothing.
    it "takes the fingerprint the first change batch is checked against" do
      expect(mcp_server).not_to receive(:notify_resources_list_changed)
      expect { live_reload.handle_change([ "/app/models/user.rb" ]) }.not_to output(/Change watch error/).to_stderr
    end
  end

  describe "#handle_change" do
    let(:changed_paths) { [ "/app/models/user.rb", "/app/controllers/posts_controller.rb" ] }

    context "when fingerprint has changed" do
      before do
        allow(RailsAiContext::Fingerprinter).to receive(:stale?).and_return(true)
        allow(RailsAiContext::Fingerprinter).to receive(:mark).and_return(RailsAiContext::Fingerprinter::Mark.new(digest: "new_fingerprint"))
        allow(mcp_server).to receive(:notify_resources_list_changed)
        allow(mcp_server).to receive(:notify_log_message)
        allow($stderr).to receive(:puts)
      end

      it "sends notify_resources_list_changed to MCP server" do
        expect(mcp_server).to receive(:notify_resources_list_changed)
        live_reload.handle_change(changed_paths)
      end

      it "tells the client what changed" do
        allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(true)
        expect(mcp_server).to receive(:notify_log_message).with(
          data: "Files changed: 1 model, 1 controller.",
          level: "info",
          logger: "rails-ai-context"
        )
        live_reload.handle_change(changed_paths)
      end

      it "logs to stderr" do
        allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(true)
        expect($stderr).to receive(:puts).with("[rails-ai-context] Files changed: 1 model, 1 controller.")
        live_reload.handle_change(changed_paths)
      end

      # Listen calls this on its own thread, which loads no app code, and by
      # then the call that followed the edit has already checked the files.
      it "loads no app code and drops no cache itself" do
        expect(RailsAiContext::CodeReloader).not_to receive(:reload!)
        expect(RailsAiContext::Tools::BaseTool).not_to receive(:reset_all_caches!)
        live_reload.handle_change(changed_paths)
      end

      # The client was told the caches were invalidated and nothing else, as
      # if the next answer would show the edit.
      it "says the code stays as of boot when the app cannot reload" do
        allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(false)
        expect(mcp_server).to receive(:notify_log_message).with(
          data: "Files changed: 1 model, 1 controller. RAILS_ENV=test does not reload code, " \
                "so what reflection reads stays as of boot.",
          level: "info",
          logger: "rails-ai-context"
        )
        live_reload.handle_change(changed_paths)
      end

      # An agent edits and asks at once, a second and a half before the watch
      # delivers the change. The call's own check reloads, on its own thread;
      # when the watch catches up, the next call has nothing to reload, where
      # the watch used to make it reload and re-introspect a second time.
      it "leaves reloading to the calls, once per edit, on their own thread" do
        root = Dir.mktmpdir
        model = File.join(root, "app", "models", "post.rb")
        FileUtils.mkdir_p(File.dirname(model))
        File.write(model, "class Post\nend\n")
        RailsAiContext::Tools::BaseTool.check_files_per_call!(RailsAiContext::StaticApp.new(root))
        reloaded_on = []
        allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(true)
        allow(RailsAiContext::CodeReloader).to receive(:reload!) { reloaded_on << Thread.current }
        allow(RailsAiContext).to receive(:introspect).and_return({ app_name: "App" })

        File.write(model, "class Post\n  has_many :comments\nend\n")
        RailsAiContext::Tools::GetConventions.call
        Thread.new { live_reload.handle_change([ model ]) }.join
        RailsAiContext::Tools::GetConventions.call

        expect(reloaded_on).to eq([ Thread.current ])
      ensure
        FileUtils.remove_entry(root)
      end
    end

    context "when fingerprint has not changed" do
      before do
        allow(RailsAiContext::Fingerprinter).to receive(:stale?).and_return(false)
      end

      it "skips cache invalidation and notifications" do
        expect(RailsAiContext::Tools::BaseTool).not_to receive(:reset_all_caches!)
        expect(mcp_server).not_to receive(:notify_resources_list_changed)
        live_reload.handle_change(changed_paths)
      end
    end

    context "when an error occurs" do
      before do
        allow(RailsAiContext::Fingerprinter).to receive(:stale?).and_raise(StandardError, "disk error")
        allow($stderr).to receive(:puts)
      end

      it "rescues and logs the error without crashing" do
        expect($stderr).to receive(:puts).with("[rails-ai-context] Change watch error: disk error")
        expect { live_reload.handle_change(changed_paths) }.not_to raise_error
      end
    end
  end

  describe "#categorize_changes" do
    it "groups files by type correctly" do
      paths = [
        "/rails/app/models/user.rb",
        "/rails/app/models/post.rb",
        "/rails/app/controllers/posts_controller.rb",
        "/rails/app/views/posts/index.html.erb",
        "/rails/app/jobs/publish_job.rb",
        "/rails/config/routes.rb",
        "/rails/config/database.yml",
        "/rails/db/migrate/001_create_users.rb",
        "/rails/db/schema.rb",
        "/rails/lib/tasks/deploy.rake",
        "/rails/app/mailers/user_mailer.rb",
        "/rails/app/javascript/controllers/hello_controller.js",
        "/rails/some/other/file.rb"
      ]

      result = live_reload.categorize_changes(paths)

      expect(result["model"]).to eq(2)
      expect(result["controller"]).to eq(1)
      expect(result["view"]).to eq(1)
      expect(result["job"]).to eq(1)
      expect(result["route"]).to eq(1)
      expect(result["config"]).to eq(1)
      expect(result["migration"]).to eq(1)
      expect(result["database"]).to eq(1)
      expect(result["rake task"]).to eq(1)
      expect(result["mailer"]).to eq(1)
      expect(result["JavaScript file"]).to eq(1)
      expect(result["file"]).to eq(1)
    end
  end

  describe "#format_change_message" do
    it "produces a readable summary" do
      categories = { "model" => 2, "controller" => 1 }
      message = live_reload.format_change_message(categories)
      expect(message).to eq("Files changed: 2 models, 1 controller.")
    end

    it "handles a single category" do
      categories = { "config" => 3 }
      message = live_reload.format_change_message(categories)
      expect(message).to eq("Files changed: 3 configs.")
    end

    # Categories are display nouns, not slugs: pluralizing a slug gives
    # "3 javascripts" and leaks the underscore in "2 rake_tasks".
    it "reads as English for the multi-word categories" do
      paths = [
        "app/javascript/controllers/a_controller.js",
        "app/javascript/controllers/b_controller.js",
        "lib/tasks/import.rake"
      ]
      message = live_reload.format_change_message(live_reload.categorize_changes(paths))
      expect(message).to eq("Files changed: 2 JavaScript files, 1 rake task.")
    end
  end

  describe "#start" do
    # Listen gem is loaded at runtime via `require "listen"` inside #start.
    # Define a stub module with #to so verify_partial_doubles allows mocking.
    let(:listen_mod) do
      mod = Module.new
      mod.define_singleton_method(:to) { |*_args, **_kwargs, &_block| }
      mod
    end
    let(:listener) { instance_double("Listen::Listener") }

    before do
      # Stub `require "listen"` so it doesn't raise LoadError in the test env
      allow(live_reload.instance_variable_get(:@watch)).to receive(:require).with("listen").and_return(true)
      stub_const("Listen", listen_mod)
      allow(listen_mod).to receive(:to).and_return(listener)
      allow(listener).to receive(:start)
      allow($stderr).to receive(:puts)
    end

    it "creates a listener and starts it" do
      live_reload.start

      expect(listen_mod).to have_received(:to)
      expect(listener).to have_received(:start)
    end

    it "passes debounce config as wait_for_delay" do
      RailsAiContext.configuration.live_reload_debounce = 2.5

      live_reload.start

      # Listen.to receives multiple directory args followed by keyword args
      expect(listen_mod).to have_received(:to) do |*args, **kwargs|
        expect(kwargs[:wait_for_delay]).to eq(2.5)
      end
    ensure
      RailsAiContext.configuration.live_reload_debounce = 1.5
    end

    it "logs the enabled message to stderr" do
      live_reload.start

      expect($stderr).to have_received(:puts).with(a_string_matching(/Live reload enabled/))
    end

    # Server#maybe_start_live_reload catches the LoadError and prints
    # "Live reload unavailable", so a banner printed before the listener
    # announces a watch that never started.
    it "announces nothing when the listen gem is missing" do
      allow(live_reload.instance_variable_get(:@watch)).to receive(:require)
        .with("listen").and_raise(LoadError)

      expect { live_reload.start }.to raise_error(LoadError)

      expect($stderr).not_to have_received(:puts).with(a_string_matching(/Live reload enabled/))
      expect($stderr).not_to have_received(:puts).with(a_string_matching(/Watching:/))
    end
  end

  describe "#stop" do
    it "stops the listener when one is running" do
      listener = instance_double("Listen::Listener")
      allow(listener).to receive(:stop)
      live_reload.instance_variable_get(:@watch).instance_variable_set(:@listener, listener)

      live_reload.stop

      expect(listener).to have_received(:stop)
    end

    it "does nothing when no listener is set" do
      expect { live_reload.stop }.not_to raise_error
    end
  end

  describe "the shared watch list" do
    it "leaves the app root unwatched, since Listen recurses into node_modules" do
      dirs = live_reload.instance_variable_get(:@watch).watched_dirs

      expect(dirs).not_to include(app.root.to_s)
    end
  end
end
