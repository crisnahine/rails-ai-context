# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::AutoloadIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns a Hash without error" do
      expect(result).to be_a(Hash)
      expect(result).not_to have_key(:error)
    end

    it "detects the autoloader mode" do
      expect(result[:mode]).to eq("zeitwerk")
    end

    it "returns autoload_paths as array of strings" do
      expect(result[:autoload_paths]).to be_an(Array)
      expect(result[:autoload_paths]).to all(be_a(String))
    end

    it "returns eager_load_paths as array of strings" do
      expect(result[:eager_load_paths]).to be_an(Array)
      expect(result[:eager_load_paths]).to all(be_a(String))
    end

    it "returns eager_load as boolean" do
      expect(result[:eager_load]).to eq(true).or(eq(false))
    end

    it "returns autoloaders with expected structure" do
      expect(result[:autoloaders]).to be_an(Array)
      result[:autoloaders].each do |loader|
        expect(loader[:name]).to be_in(%w[main once])
      end
    end

    it "returns custom_inflections as array" do
      expect(result[:custom_inflections]).to be_an(Array)
    end

    context "when an initializer declares an acronym inflection" do
      let(:init_path) { File.join(Rails.root, "config/initializers/inflection_test.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          ActiveSupport::Inflector.inflections(:en) do |inflect|
            inflect.acronym "XYZ"
          end
        RUBY
      end

      after { FileUtils.rm_f(init_path) }

      it "extracts the acronym rule" do
        expect(result[:custom_inflections].map { |i| i[:rule] }).to include("acronym: XYZ")
      end
    end

    context "when the inflections live in a subdirectory of config/initializers" do
      let(:init_path) { File.join(Rails.root, "config/initializers/inflect/nested_acronyms.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          ActiveSupport::Inflector.inflections(:en) do |inflect|
            inflect.acronym "NESTEDQ"
          end
        RUBY
      end

      after { FileUtils.rm_rf(File.dirname(init_path)) }

      it "extracts the acronym rule with its nested path" do
        hit = result[:custom_inflections].find { |i| i[:rule] == "acronym: NESTEDQ" }
        expect(hit).to include(file: "config/initializers/inflect/nested_acronyms.rb")
      end
    end

    context "when an initializer is formatted awkwardly" do
      let(:init_path) { File.join(Rails.root, "config/initializers/inflection_odd_test.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          ActiveSupport::Inflector.inflections(:en) do |inflect|
            inflect.irregular(
              "person",
              "people"
            )
            inflect.uncountable "fish"
            inflect.singular(/(quiz)zes$/i, '\\1')
            inflect.plural(/(quiz)$/i, '\\1zes')
            inflect.human "legacy_col", "Legacy column"
          end

          Rails.autoloaders.each do |loader|
            loader.inflector.inflect(
              "api" => "API",
              "xml" => "XML"
            )
          end
        RUBY
      end

      after { FileUtils.rm_f(init_path) }

      it "reads every directive and the hash form" do
        rules = result[:custom_inflections].map { |i| i[:rule] }

        expect(rules).to include("irregular: person => people")
        expect(rules).to include("uncountable: fish")
        expect(rules).to include("human: legacy_col => Legacy column")
        expect(rules).to include("api => API", "xml => XML")
        expect(rules.grep(/\Aplural: /).size).to eq(1)
        expect(rules.grep(/\Asingular: /).size).to eq(1)
      end
    end

    # Every engine's paths land on the `once` autoloader, under the machine's
    # gem prefix rather than the app root.
    context "when an autoloader roots a directory inside an installed gem" do
      let(:gem_dir) { File.join(Gem.path.first, "gems", "doorkeeper-5.9.5", "app", "controllers") }
      let(:loader) { double("Zeitwerk::Loader", tag: "rails.once", dirs: [ gem_dir ]) }

      before do
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: loader))
      end

      it "reports the gem and version rather than the install prefix" do
        once = result[:autoloaders].find { |l| l[:name] == "once" }

        expect(once[:root_dirs]).to eq([ "doorkeeper-5.9.5/app/controllers" ])
      end
    end

    # CI installs the bundle under this gem's checkout (vendor/bundle): those
    # are other gems' directories, not this gem's own code.
    context "when the bundle is installed inside this gem's checkout" do
      let(:vendor_root) { File.join(RailsAiContext::Engine.root.to_s, "vendor", "bundle", "ruby", "3.4.0", "gems") + File::SEPARATOR }
      let(:gem_dir) { File.join(vendor_root, "doorkeeper-5.9.5", "app", "controllers") }
      let(:loader) { double("Zeitwerk::Loader", tag: "rails.once", dirs: [ gem_dir ]) }

      before do
        allow(RailsAiContext::PortablePath).to receive(:gem_roots).and_return([ vendor_root ])
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: loader))
      end

      it "keeps another gem's directory" do
        once = result[:autoloaders].find { |l| l[:name] == "once" }

        expect(once[:root_dirs]).to eq([ "doorkeeper-5.9.5/app/controllers" ])
      end
    end

    # .ai-context.json is committed: a directory no portable form names is
    # left out, and so is this gem's own, which is not the app's.
    context "when an autoloader roots this gem's own directory or one anywhere else" do
      let(:gem_dir) { File.join(Gem.path.first, "gems", "doorkeeper-5.9.5", "app", "controllers") }
      let(:own_dir) { RailsAiContext::Engine.root.join("app", "controllers").to_s }
      let(:loader) { double("Zeitwerk::Loader", tag: "rails.once", dirs: [ own_dir, "/opt/elsewhere/app/controllers", gem_dir ]) }

      before do
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: loader))
      end

      it "keeps only the directories it can name portably" do
        once = result[:autoloaders].find { |l| l[:name] == "once" }

        expect(once[:root_dirs]).to eq([ "doorkeeper-5.9.5/app/controllers" ])
      end
    end

    # `config.autoload_lib` plus an engine leaves lib in the array twice.
    context "when Rails lists a path once per contributing railtie" do
      let(:config) do
        double(
          autoload_paths: [ Rails.root.join("lib"), Rails.root.join("lib") ],
          autoload_once_paths: [],
          eager_load_paths: [ Rails.root.join("lib"), Rails.root.join("app/services"), Rails.root.join("lib") ],
          eager_load: false
        )
      end

      let(:introspector) { described_class.new(double(root: Rails.root, config: config)) }

      before { allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: nil, once: nil)) }

      it "reports each autoload path once" do
        expect(result[:autoload_paths]).to eq([ "lib", "app/services" ])
      end

      it "reports each eager-load path once, in declaration order" do
        expect(result[:eager_load_paths]).to eq([ "lib", "app/services" ])
      end
    end

    # config.autoload_paths holds only hand-added entries; Rails adds the
    # app/* roots from config.paths.
    it "lists the app/* directories Rails autoloads from" do
      expect(result[:autoload_paths]).to include("app/models", "app/controllers")
      expect(result[:eager_load_paths]).to include("app/models")
    end

    context "when a path is added as autoload-once through config.paths" do
      let(:config) do
        double(
          all_autoload_paths: [ Rails.root.join("lib").to_s ],
          all_autoload_once_paths: [ Rails.root.join("app/middleware").to_s ],
          all_eager_load_paths: [ Rails.root.join("app/models").to_s, Rails.root.join("app/middleware").to_s ],
          eager_load: false
        )
      end

      let(:introspector) { described_class.new(double(root: Rails.root, config: config)) }

      before { allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: nil, once: nil)) }

      it "reports it once, as autoload-once and not under the main autoload paths" do
        expect(result[:autoload_once_paths]).to eq([ "app/middleware" ])
        expect(result[:autoload_paths]).to eq([ "lib", "app/models" ])
        expect(result[:eager_load_paths]).to eq([ "app/models", "app/middleware" ])
      end
    end

    context "when a directory is kept out of eager loading" do
      let(:dir) { Rails.root.join("tmp", "autoload_exclusion_spec", "app_lib").to_s }
      let(:loader) do
        Zeitwerk::Loader.new.tap do |l|
          l.push_dir(dir)
          l.do_not_eager_load(dir)
        end
      end

      before do
        FileUtils.mkdir_p(dir)
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: nil))
      end

      after { FileUtils.rm_rf(File.dirname(dir)) }

      it "names it on the loader" do
        main = result[:autoloaders].find { |l| l[:name] == "main" }

        expect(main[:not_eager_loaded]).to eq([ "tmp/autoload_exclusion_spec/app_lib" ])
      end
    end

    context "when the loader collapses one directory and ignores another" do
      let(:dir) { Rails.root.join("tmp", "autoload_collapse_spec", "app_lib").to_s }
      let(:loader) do
        Zeitwerk::Loader.new.tap do |l|
          l.push_dir(dir)
          l.collapse(File.join(dir, "flat"))
          l.ignore(File.join(dir, "skipped"))
        end
      end

      before do
        FileUtils.mkdir_p([ File.join(dir, "flat"), File.join(dir, "skipped") ])
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: nil))
      end

      after { FileUtils.rm_rf(File.dirname(dir)) }

      it "names each on the loader" do
        main = result[:autoloaders].find { |l| l[:name] == "main" }

        expect(main[:collapsed]).to eq([ "tmp/autoload_collapse_spec/app_lib/flat" ])
        expect(main[:ignored]).to eq([ "tmp/autoload_collapse_spec/app_lib/skipped" ])
      end
    end

    # An in-repo engine's app/* and an initializer's push_dir reach the loader
    # without passing through the application's config paths.
    context "when the main loader roots a directory the app's config does not list" do
      let(:base) { Rails.root.join("tmp", "autoload_roots_spec").to_s }
      let(:engine_dir) { File.join(base, "engines", "catalog", "app", "models") }
      let(:components_dir) { File.join(base, "app", "views", "components") }
      let(:loader) do
        stub_const("AutoloadRootsSpecComponents", Module.new)
        Zeitwerk::Loader.new.tap do |l|
          l.push_dir(engine_dir)
          l.push_dir(components_dir, namespace: AutoloadRootsSpecComponents)
        end
      end

      before do
        FileUtils.mkdir_p([ engine_dir, components_dir ])
        allow(Rails).to receive(:autoloaders).and_return(double("autoloaders", main: loader, once: nil))
      end

      after { FileUtils.rm_rf(base) }

      it "lists it under the autoload paths with the namespace it autoloads under" do
        expect(result[:autoload_paths]).to include(
          "tmp/autoload_roots_spec/engines/catalog/app/models",
          "tmp/autoload_roots_spec/app/views/components"
        )
        expect(result[:autoload_namespaces]).to eq(
          "tmp/autoload_roots_spec/app/views/components" => "AutoloadRootsSpecComponents"
        )
      end
    end
  end
end
