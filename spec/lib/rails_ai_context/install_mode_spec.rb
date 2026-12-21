# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::InstallMode do
  describe ".standalone?" do
    let(:tmpdir) { Dir.mktmpdir }

    before { allow(Rails).to receive(:root).and_return(Pathname.new(tmpdir)) }
    after  { FileUtils.remove_entry(tmpdir) }

    it "is false when the Gemfile.lock lists rails-ai-context" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails-ai-context (5.13.0)\n")
      expect(described_class.standalone?).to be(false)
    end

    it "is false when rails-ai-context is a path gem" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "PATH\n  remote: ../rails-ai-context\n  specs:\n    rails-ai-context (5.13.0)\n")
      expect(described_class.standalone?).to be(false)
    end

    it "is true when the Gemfile.lock does not list rails-ai-context" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (7.1.0)\n")
      expect(described_class.standalone?).to be(true)
    end

    it "defaults to false (in-Gemfile) when there is no Gemfile.lock and the Gemfile cannot be read in full" do
      File.write(File.join(tmpdir, "Gemfile"), %(source "https://rubygems.org"\ngemspec\n))
      expect(described_class.standalone?).to be(false)
    end

    it "stays in-Gemfile for an app folder with no Gemfile yet" do
      FileUtils.mkdir_p(File.join(tmpdir, "app", "models"))
      File.write(File.join(tmpdir, "app", "models", "widget.rb"), "class Widget\nend\n")
      expect(described_class.standalone?).to be(false)
    end

    describe "in a folder the binary reads no app in" do
      # The binary refuses there, so no rake task can run either.
      it "names the binary where only config/boot.rb or an app/ with no Ruby file is there" do
        FileUtils.mkdir_p(File.join(tmpdir, "config"))
        File.write(File.join(tmpdir, "config", "boot.rb"), "")
        expect(described_class.standalone?).to be(true)

        FileUtils.mkdir_p(File.join(tmpdir, "app", "assets"))
        expect(described_class.standalone?).to be(true)
      end
    end

    # No app is there to run a rake task in, so the help names the binary.
    it "is true in a folder with no Gemfile and no Gemfile.lock" do
      expect(described_class.standalone?).to be(true)
      expect(described_class.tool_command("schema")).to eq("rails-ai-context tool schema")
    end

    it "defaults to false when detection raises" do
      allow(RailsAiContext::GemLock).to receive(:for).and_raise(Errno::EACCES)
      expect(described_class.standalone?).to be(false)
    end

    # A fresh clone has no lockfile yet.
    it "reads a Gemfile with no lockfile beside it by whether it names the gem" do
      File.write(File.join(tmpdir, "Gemfile"), %(source "https://rubygems.org"\ngem "rails"\n))
      expect(described_class.standalone?).to be(true)

      Dir.mktmpdir do |bundled|
        File.write(File.join(bundled, "Gemfile"), %(source "https://rubygems.org"\ngem "rails"\ngem "rails-ai-context"\n))
        expect(described_class.standalone?(root: bundled)).to be(false)
      end
    end

    # eval_gemfile and gemspec are followed only after a boot.
    it "rules nothing out from a Gemfile that pulls in other files" do
      File.write(File.join(tmpdir, "Gemfile"), %(source "https://rubygems.org"\ngem "rails"\neval_gemfile "Gemfile.tools"\n))
      expect(described_class.standalone?).to be(false)
    end

    # A workspace asks about apps that are not the bundle it runs in.
    it "reads the app named by root: rather than the process's bundle" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails-ai-context (5.13.0)\n")
      Dir.mktmpdir do |app|
        File.write(File.join(app, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (7.1.0)\n")
        expect(described_class.standalone?(root: app)).to be(true)
        expect(described_class.standalone?).to be(false)
      end
    end

    # Under bundle exec the process's bundle can be another app's:
    # `init --app-path ../b` run from a boots b against a's Gemfile.
    it "reads the app under analysis, not the bundle the process runs in" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (7.1.0)\n")
      Dir.mktmpdir do |other|
        File.write(File.join(other, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails-ai-context (5.13.0)\n")
        allow(Bundler).to receive(:root).and_return(Pathname.new(other))

        expect(described_class.standalone?).to be(true)
      end
    end

    # The CLI names the app it reads before anything boots it. Rails' root
    # bundles the gem, so only the root the CLI set answers true.
    it "reads the root the CLI set over Rails'" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails-ai-context (5.13.0)\n")
      Dir.mktmpdir do |app|
        File.write(File.join(app, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (7.1.0)\n")
        previous = RailsAiContext.configuration.app_root
        RailsAiContext.configuration.app_root = app

        expect(described_class.standalone?).to be(true)
      ensure
        RailsAiContext.configuration.app_root = previous
      end
    end
  end
  # What a reader runs, from one place: the context files, the tools' hints
  # and the CLI's help all ask here.
  describe ".form, .command and .tool_command" do
    let(:tmpdir) { Dir.mktmpdir }
    let(:lock_with_gem) { "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails-ai-context (5.13.0)\n" }

    before { allow(Rails).to receive(:root).and_return(Pathname.new(tmpdir)) }
    after  { FileUtils.remove_entry(tmpdir) }

    it "names the rake tasks in an app that bundles the gem" do
      File.write(File.join(tmpdir, "Gemfile.lock"), lock_with_gem)
      FileUtils.mkdir_p(File.join(tmpdir, "config"))
      File.write(File.join(tmpdir, "config/application.rb"), "")

      expect(described_class.form).to eq(:tasks)
      expect(described_class.command(:serve)).to eq("rails ai:serve")
      expect(described_class.tool_command("schema")).to eq("rails 'ai:tool[schema]'")
    end

    it "names the installed binary where the app's bundle lacks the gem" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rails (7.1.0)\n")

      expect(described_class.form).to eq(:standalone)
      expect(described_class.command(:serve)).to eq("rails-ai-context serve")
      expect(described_class.tool_command("schema")).to eq("rails-ai-context tool schema")
    end

    # A mountable engine's root bundles the gem, but its rake tasks run in
    # the dummy app as app:ai:*, so neither rake form exists there.
    it "names the binary in the bundle at an engine's root" do
      File.write(File.join(tmpdir, "Gemfile.lock"), lock_with_gem)
      File.write(File.join(tmpdir, "shelf.gemspec"), "")

      expect(described_class.form).to eq(:bundled)
      expect(described_class.command(:serve)).to eq("bundle exec rails-ai-context serve")
      expect(described_class.command(:context)).to eq("bundle exec rails-ai-context context")
      expect(described_class.command(:install)).to eq("rails generate rails_ai_context:install")
      expect(described_class.tool_command("schema")).to eq("bundle exec rails-ai-context tool schema")
    end

    it "keeps a caller's own standalone answer" do
      expect(described_class.command(:serve, standalone: true)).to eq("rails-ai-context serve")
      expect(described_class.command(:serve, standalone: false)).to eq("rails ai:serve")
    end
  end
end
