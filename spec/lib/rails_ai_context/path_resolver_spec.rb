# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::PathResolver do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = dir
      example.run
    end
  ensure
    RailsAiContext.configuration.extra_app_paths = []
  end

  def mkdirs(*paths)
    paths.each { |p| FileUtils.mkdir_p(File.join(@root, p)) }
  end

  describe ".declared_roots" do
    def declare(*lines)
      FileUtils.mkdir_p(File.join(@root, "config"))
      body = lines.map { |line| "    #{line}\n" }.join
      File.write(File.join(@root, "config/application.rb"), "module Shop\n  class Application < Rails::Application\n#{body}  end\nend\n")
    end

    it "drops a root that is bundled gems, node_modules, tmp or log, or sits under bundled code, and keeps one holding a bundle" do
      mkdirs("vendor/bundle/ruby/3.3.0/gems/x/lib", "node_modules/p", "tmp/cache", "log", "lib_static", "app/models")
      declare('config.autoload_paths << Rails.root.join("vendor")', 'config.autoload_paths << "#{root}/tmp"',
              'config.autoload_paths << "#{root}/log"', 'config.eager_load_paths << "#{root}/node_modules/p"',
              'config.autoload_paths << "#{root}/vendor/bundle/ruby"', 'config.autoload_paths << "#{root}/lib_static"')
      RailsAiContext.configuration.excluded_paths = [ "generated" ]

      # vendor is not excluded here, so it is watched, its bundle pruned (PathResolver.pruned?).
      expect(described_class.declared_roots(@root)).to eq([ File.join(@root, "vendor"), File.join(@root, "lib_static") ])
      expect(described_class.pruned?(@root, File.join(@root, "vendor/bundle"), dir: true)).to be(true)
      expect(RailsAiContext::Fingerprinter.watched_dirs(@root).map { |dir| dir.delete_prefix("#{@root}/") }).to contain_exactly("app", "config", "vendor", "lib_static")
    ensure
      RailsAiContext.configuration.excluded_paths = RailsAiContext::Configuration.new.excluded_paths
    end

    it "looks in a root that is excluded or sits under vendor, tmp or log, and watches none of them" do
      mkdirs("vendor/engines/billing/lib", "tmp/cache", "log/archive", "generated/code", "lib_static", "app/models")
      declare('config.autoload_paths << Rails.root.join("vendor/engines/billing/lib")', 'config.autoload_paths << "#{root}/tmp/cache"',
              'config.autoload_paths << "#{root}/log/archive"', 'config.autoload_paths << "#{root}/generated/code"',
              'config.autoload_paths << "#{root}/lib_static"')
      RailsAiContext.configuration.excluded_paths = [ "generated" ]
      unwatched = %w[vendor/engines/billing/lib tmp/cache log/archive generated/code].map { |dir| File.join(@root, dir) }

      expect(described_class.declared_roots(@root)).to eq(unwatched + [ File.join(@root, "lib_static") ])
      expect(described_class.unwatched_roots(@root)).to eq(unwatched)
      expect(RailsAiContext::Fingerprinter.watched_dirs(@root).map { |dir| dir.delete_prefix("#{@root}/") }).to contain_exactly("app", "config", "lib_static")
    ensure
      RailsAiContext.configuration.excluded_paths = RailsAiContext::Configuration.new.excluded_paths
    end

    it "watches a path gem's lib unless it is excluded or sits under vendor, tmp or log, as for a declared root" do
      mkdirs("app/models", "vendor/engines/billing/lib", "gems/shared/lib")
      File.write(File.join(@root, "vendor/engines/billing/billing.gemspec"), "Gem::Specification.new { |s| s.name = 'billing' }\n")
      File.write(File.join(@root, "gems/shared/shared.gemspec"), "Gem::Specification.new { |s| s.name = 'shared' }\n")
      File.write(File.join(@root, "Gemfile.lock"), "PATH\n  remote: vendor/engines/billing\n  specs:\n    billing (0.1)\n\nPATH\n  remote: gems/shared\n  specs:\n    shared (0.1)\n\n")
      root = File.realpath(@root)

      expect(described_class.path_gem_libs(root)).to eq([ File.join(root, "gems/shared/lib"), File.join(root, "vendor/engines/billing/lib") ])
      expect(described_class.unwatched_roots(root)).to eq([ File.join(root, "vendor/engines/billing/lib") ])
      expect(RailsAiContext::Fingerprinter.watched_dirs(root)).to include(File.join(root, "gems/shared/lib"))
      expect(RailsAiContext::Fingerprinter.watched_dirs(root)).not_to include(File.join(root, "vendor/engines/billing/lib"))
    end

    it "reads the excluded paths each time they change, with no reset between" do
      mkdirs("generated/code", "lib_static")
      declare('config.autoload_paths << "#{root}/generated/code"', 'config.autoload_paths << "#{root}/lib_static"')
      RailsAiContext.configuration.excluded_paths = [ "generated" ]
      described_class.declared_roots(@root)

      RailsAiContext.configuration.excluded_paths = []
      expect(described_class.declared_roots(@root)).to eq([ File.join(@root, "generated/code"), File.join(@root, "lib_static") ])
      expect(RailsAiContext::Fingerprinter.watched_dirs(@root)).to include(File.join(@root, "generated/code"))
    ensure
      RailsAiContext.configuration.excluded_paths = RailsAiContext::Configuration.new.excluded_paths
    end

    # railties 7.1.2 added config.all_autoload_paths; up to 7.1.1, config.autoload_paths starts as the paths.add roots.
    it "puts a paths.add root first up to Rails 7.1.1 and after config.autoload_paths from 7.1.2" do
      roots = lambda do |rails|
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p([ File.join(dir, "config"), File.join(dir, "extras"), File.join(dir, "lib_static") ])
          File.write(File.join(dir, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    railties (#{rails})\n\nDEPENDENCIES\n  rails\n")
          File.write(File.join(dir, "config/application.rb"), <<~RUBY)
            module Shop
              class Application < Rails::Application
                config.paths.add "extras", autoload: true
                config.autoload_paths << "\#{root}/lib_static"
              end
            end
          RUBY
          described_class.declared_roots(dir).map { |path| File.basename(path) }
        end
      end

      expect(roots.("7.1.1")).to eq(%w[extras lib_static])
      expect(roots.("7.1.2")).to eq(%w[lib_static extras])
    end

    it "takes a root declared before its folder exists once the folder is made, still inside the app" do
      mkdirs("app/models")
      declare('config.autoload_paths << "#{root}/lib_more"', 'config.autoload_paths << "#{root}/../outside"')
      expect(described_class.declared_roots(@root)).to eq([])

      mkdirs("lib_more")
      expect(described_class.declared_roots(@root)).to eq([ File.join(@root, "lib_more") ])
    end
  end

  describe ".test_root" do
    it "is the engine's root for a test/dummy with no suite of its own, else the app's" do
      dummy = File.join(@root, "test", "dummy")
      FileUtils.mkdir_p(dummy)
      allow(described_class).to receive(:enclosing_engine_roots).and_return([ @root ])

      expect(described_class.test_root(dummy)).to eq(@root)

      FileUtils.mkdir_p(File.join(dummy, "test"))
      expect(described_class.test_root(dummy)).to eq(dummy)

      allow(described_class).to receive(:enclosing_engine_roots).and_return([])
      expect(described_class.test_root(@root)).to eq(@root)
    end

    it "is the engine's root without booting, from the gemspec bundle config/boot.rb names inside the repository" do
      dummy = File.join(@root, "test", "dummy")
      FileUtils.mkdir_p([ File.join(dummy, "config"), File.join(@root, ".git") ])
      File.write(File.join(dummy, "config", "boot.rb"), %(ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../../../Gemfile", __dir__)\n))
      File.write(File.join(@root, "Gemfile"), "gemspec\n")
      File.write(File.join(@root, "Gemfile.lock"), "GEM\n  specs:\n")
      allow(described_class).to receive(:enclosing_engine_roots).and_return([])
      expect(described_class.test_root(dummy)).to eq(dummy)

      File.write(File.join(@root, "shop.gemspec"), "")
      expect(described_class.test_root(dummy)).to eq(@root)

      FileUtils.rm_rf(File.join(@root, ".git"))
      expect(described_class.test_root(dummy)).to eq(dummy)
    end
  end

  describe ".glob" do
    it "matches the pattern below a directory whose own name holds glob syntax, sorted and spelled under it" do
      # Windows refuses * and ? in a file name, so there the brackets and braces carry the glob syntax.
      dir = File.join(@root, Gem.win_platform? ? "work [old] {x}" : "work [old] {x}*?")
      FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
      %w[app/models/user.rb app/models/admin/role.rb app/models/notes.txt].each { |rel| File.write(File.join(dir, rel), "") }

      expect(described_class.glob(dir, "app/models/**/*.rb")).to eq(
        [ File.join(dir, "app/models/admin/role.rb"), File.join(dir, "app/models/user.rb") ]
      )
      expect(described_class.glob(dir, "{app,lib}/models/")).to eq([ File.join(dir, "app/models/") ])
      expect(described_class.glob(File.join(@root, "missing"), "*")).to eq([])
    end
  end

  describe ".view_dirs" do
    it "searches the views of the engine a booted test/dummy runs in, after the app's own" do
      dummy = File.join(@root, "test", "dummy")
      FileUtils.mkdir_p([ File.join(dummy, "app/views"), File.join(@root, "app/views") ])
      allow(described_class).to receive(:enclosing_engine_roots).and_return([ @root ])

      expect(described_class.view_dirs(dummy)).to eq([ File.join(dummy, "app/views"), File.join(@root, "app/views") ])
    end
  end

  # Two callers each wrapped initializer_files with the same
  # sub("#{root}/", ""), and both wanted the app-relative path.
  describe ".app_initializer_files" do
    it "answers the initializers app-relative, however the app spells them" do
      mkdirs("config/initializers")
      %w[009-omniauth.rb rack-attack.rb custom_devise.rb].each do |name|
        File.write(File.join(@root, "config", "initializers", name), "# x\n")
      end

      expect(described_class.app_initializer_files(@root, "rack_attack"))
        .to eq([ "config/initializers/rack-attack.rb" ])
      expect(described_class.app_initializer_files(@root, "omniauth"))
        .to eq([ "config/initializers/009-omniauth.rb" ])
      expect(described_class.app_initializer_files(@root, "devise"))
        .to eq([ "config/initializers/custom_devise.rb" ])
    end

    it "finds an initializer in a subdirectory" do
      mkdirs("config/initializers/security")
      File.write(File.join(@root, "config/initializers/security/cors.rb"), "# x\n")

      expect(described_class.app_initializer_files(@root, "cors")).to eq([ "config/initializers/security/cors.rb" ])
    end

    it "answers nothing when the app has none" do
      expect(described_class.app_initializer_files(@root, "rack_attack")).to eq([])
    end
  end

  describe ".initializer_paths" do
    it "lists initializers at any depth, in path order, without following a symlink loop" do
      mkdirs("config/initializers/i18n")
      File.write(File.join(@root, "config/initializers/z.rb"), "# x\n")
      File.write(File.join(@root, "config/initializers/i18n/locale.rb"), "# x\n")
      File.symlink(File.join(@root, "config/initializers"), File.join(@root, "config/initializers/i18n/loop"))

      expect(described_class.initializer_paths(@root).map { |path| path.delete_prefix("#{@root}/") })
        .to eq(%w[config/initializers/i18n/locale.rb config/initializers/z.rb])
    end

    it "leaves out an initializer that links outside the app root or to nothing" do
      mkdirs("config/initializers")
      Dir.mktmpdir do |outside|
        File.write(File.join(outside, "secret.rb"), "# x\n")
        File.symlink(File.join(outside, "secret.rb"), File.join(@root, "config/initializers/secret.rb"))
        File.symlink(File.join(@root, "missing.rb"), File.join(@root, "config/initializers/dangling.rb"))

        expect(described_class.initializer_paths(@root)).to eq([])
      end
    end

    it "answers nothing when the app has no initializers directory" do
      expect(described_class.initializer_paths(@root)).to eq([])
    end
  end

  describe ".linked_out?" do
    def write(rel, body = "x\n")
      path = File.join(@root, rel)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, body)
      path
    end

    it "is a file the app spells inside it that is a link to a file outside it" do
      Dir.mktmpdir do |outside|
        File.write(File.join(outside, "secret.js"), "x\n")
        mkdirs("app/javascript/controllers")
        link = File.join(@root, "app/javascript/controllers/leak_controller.js")
        File.symlink(File.join(outside, "secret.js"), link)

        expect(described_class.linked_out?(link, @root)).to be(true)
        expect(described_class.linked_out?(write("app/javascript/controllers/own_controller.js"), @root)).to be(false)
      end
    end

    it "keeps a link that stays inside the app" do
      write("shared/coupon.rb")
      mkdirs("app/models")
      link = File.join(@root, "app/models/coupon.rb")
      File.symlink("../../shared/coupon.rb", link)

      expect(described_class.linked_out?(link, @root)).to be(false)
    end

    it "keeps the files of a directory the app links in from its repository, but not a link out of it" do
      Dir.mktmpdir do |repo|
        root = File.join(repo, "apps/web")
        FileUtils.mkdir_p([ File.join(repo, ".git"), File.join(root, "packs"), File.join(repo, "packages/billing/app/models") ])
        File.write(File.join(repo, "packages/billing/app/models/invoice.rb"), "x\n")
        Dir.mktmpdir do |elsewhere|
          File.write(File.join(elsewhere, "secret.rb"), "x\n")
          File.symlink(File.join(elsewhere, "secret.rb"), File.join(repo, "packages/billing/app/models/secret.rb"))
          File.symlink("../../../packages/billing", File.join(root, "packs/billing"))

          expect(described_class.linked_out?(File.join(root, "packs/billing/app/models/invoice.rb"), root)).to be(false)
          expect(described_class.linked_out?(File.join(root, "packs/billing/app/models/secret.rb"), root)).to be(true)
        end
      end
    end

    # A repository can carry a link to anywhere, an absolute one to a home directory included.
    it "is every file under a directory linked in from outside the app's repository, or from anywhere outside a repository" do
      Dir.mktmpdir do |outside|
        FileUtils.mkdir_p(File.join(outside, "billing/app/models"))
        File.write(File.join(outside, "billing/app/models/invoice.rb"), "x\n")
        mkdirs("packs")
        File.symlink(File.join(outside, "billing"), File.join(@root, "packs/billing"))

        expect(described_class.linked_out?(File.join(@root, "packs/billing/app/models/invoice.rb"), @root)).to be(true)
        expect(described_class.linked_out?(File.join(@root, "packs/billing"), @root)).to be(true)

        FileUtils.mkdir_p(File.join(@root, ".git"))
        expect(described_class.linked_out?(File.join(@root, "packs/billing/app/models/invoice.rb"), @root)).to be(true)
      end
    end

    it "is not a path spelled outside the app, or one that resolves nowhere" do
      Dir.mktmpdir do |outside|
        gem_file = File.join(outside, "lib/thing.rb")
        FileUtils.mkdir_p(File.dirname(gem_file))
        File.write(gem_file, "x\n")
        mkdirs("app/models")
        File.symlink(File.join(@root, "missing.rb"), File.join(@root, "app/models/dangling.rb"))

        expect(described_class.linked_out?(gem_file, @root)).to be(false)
        expect(described_class.linked_out?(File.join(@root, "app/models/dangling.rb"), @root)).to be(false)
        expect(described_class.linked_out?(File.join(@root, "app/models/absent.rb"), @root)).to be(false)
      end
    end

    it "sees through a spelled .. that climbs out through a directory link" do
      # POSIX takes the .. from where the link leads. Win32 drops `link/..`
      # from the spelling before it opens anything, so on Windows this path
      # never climbs out: it names the app's own secret.rb.
      if Gem.win_platform?
        skip "Windows resolves link/.. by the spelling, not through the link, so the path never leaves the app"
      end

      Dir.mktmpdir do |outside|
        FileUtils.mkdir_p(File.join(outside, "dir"))
        File.write(File.join(outside, "secret.rb"), "x\n")
        File.symlink(File.join(outside, "dir"), File.join(@root, "link"))

        expect(described_class.linked_out?(File.join(@root, "link/../secret.rb"), @root)).to be(true)
      end
    end
  end

  describe ".enter_link?" do
    it "enters a directory inside the app's repository or the app, never one over the walked directory or outside the repository" do
      Dir.mktmpdir do |repo|
        root = File.realpath(repo).then { |real| File.join(real, "apps/web") }
        start = File.join(root, "app/javascript")
        FileUtils.mkdir_p([ File.join(repo, ".git"), start, File.join(repo, "packages/js"), File.join(root, "lib/js") ])
        real_repo = File.realpath(repo)

        expect(described_class.enter_link?(File.join(real_repo, "packages/js"), start, root)).to be(true)
        expect(described_class.enter_link?(File.join(root, "lib/js"), start, root)).to be(true)
        expect(described_class.enter_link?(root, start, root)).to be(false)
        expect(described_class.enter_link?(real_repo, start, root)).to be(false)
        Dir.mktmpdir { |outside| expect(described_class.enter_link?(File.realpath(outside), start, root)).to be(false) }
      end
    end
  end

  describe ".file_for_constant" do
    it "finds a constant in a concerns directory and one in an in-repo engine's lib" do
      mkdirs("app/models/concerns", "engines/store/lib/store")
      File.write(File.join(@root, "app/models/concerns/archivable.rb"), "module Archivable; end\n")
      File.write(File.join(@root, "engines/store/lib/store/checkout.rb"), "module Store; class Checkout; end; end\n")

      expect(described_class.file_for_constant(@root, "Archivable"))
        .to eq(File.join(@root, "app/models/concerns/archivable.rb"))
      expect(described_class.file_for_constant(@root, "Store::Checkout"))
        .to eq(File.join(@root, "engines/store/lib/store/checkout.rb"))
    end

    # Zeitwerk camelizes json_ld/feed_builder.rb to JsonLd::FeedBuilder; the constant underscores to jsonld/.
    it "finds a constant whose path splits an acronym the app registers" do
      mkdirs("config/initializers", "app/services/json_ld")
      File.write(File.join(@root, "config/initializers/inflections.rb"),
                 "ActiveSupport::Inflector.inflections(:en) do |inflect|\n  inflect.acronym 'JsonLd'\nend\n")
      File.write(File.join(@root, "app/services/json_ld/feed_builder.rb"), "class JsonLd::FeedBuilder\nend\n")

      found = RailsAiContext::RunCache.around_app(RailsAiContext::StaticApp.new(@root)) do
        described_class.file_for_constant(@root, "JsonLd::FeedBuilder")
      end

      expect(found).to eq(File.join(@root, "app/services/json_ld/feed_builder.rb"))
    end

    it "finds a constant under a root config/application.rb adds" do
      mkdirs("config", "lib_static/task_tracker/authentication")
      File.write(File.join(@root, "config/application.rb"), <<~RUBY)
        module TaskTracker
          class Application < Rails::Application
            config.autoload_paths << "lib_static"
          end
        end
      RUBY
      File.write(File.join(@root, "lib_static/task_tracker/authentication/manager.rb"),
                 "module TaskTracker; module Authentication; class Manager; end; end; end\n")

      expect(described_class.file_for_constant(@root, "TaskTracker::Authentication::Manager"))
        .to eq(File.join(@root, "lib_static/task_tracker/authentication/manager.rb"))
    end

    it "does not take a declared root that climbs out of the app" do
      mkdirs("config")
      outside = File.join(File.dirname(@root), "pa-f-shared-#{File.basename(@root)}")
      FileUtils.mkdir_p(File.join(outside, "shared_lib"))
      File.write(File.join(@root, "config/application.rb"), <<~RUBY)
        module Escapee
          class Application < Rails::Application
            config.autoload_paths << "\#{config.root}/../#{File.basename(outside)}"
          end
        end
      RUBY
      File.write(File.join(outside, "shared_lib/thing.rb"), "module SharedLib; class Thing; end; end\n")

      expect(described_class.declared_roots(@root)).to eq([])
      expect(described_class.file_for_constant(@root, "SharedLib::Thing")).to be_nil
    ensure
      FileUtils.rm_rf(outside)
    end

    # Zeitwerk loads FOOBAR from foobar.rb under an inflector override for it; foo_bar.rb stays FooBar.
    it "takes the file that declares a constant among every one only an inflector override could spell" do
      mkdirs("app/models")
      File.write(File.join(@root, "app/models/foo_bar.rb"), "class FooBar\nend\n")
      File.write(File.join(@root, "app/models/foobar.rb"), "module FOOBAR\nend\n")

      expect(described_class.file_for_constant(@root, "FOOBAR")).to eq(File.join(@root, "app/models/foobar.rb"))
    end

    it "answers nil for a constant no autoload root spells" do
      mkdirs("app/models")

      expect(described_class.file_for_constant(@root, "Rack::Cors")).to be_nil
    end

    it "resolves a namespaced name only to a file that declares it" do
      FileUtils.mkdir_p(File.join(@root, "app/models/billing"))
      File.write(File.join(@root, "app/models/billing/invoice.rb"), "class Invoice\nend\n")
      File.write(File.join(@root, "app/models/billing/refund.rb"), "module Billing\n  class Refund\n  end\nend\n")

      expect(described_class.file_for_constant(@root, "Billing::Invoice")).to be_nil
      expect(described_class.file_for_constant(@root, "Billing::Refund")).to eq(File.join(@root, "app/models/billing/refund.rb"))
    end

    it "expands a literal Dir glob in an autoload path to the folders it matches" do
      FileUtils.mkdir_p(File.join(@root, "config"))
      FileUtils.mkdir_p(File.join(@root, "app/models/billing"))
      File.write(File.join(@root, "app/models/billing/invoice.rb"), "class Invoice\nend\n")
      File.write(File.join(@root, "app/models/billing/readme.md"), "x")
      application = ->(line) { "module Shop\n  class Application < Rails::Application\n    #{line}\n  end\nend\n" }
      invoice = File.join(@root, "app/models/billing/invoice.rb")

      [ 'config.autoload_paths += Dir["#{config.root}/app/models/**/"]', "config.autoload_paths += Dir.glob(Rails.root.join('app', 'models', '{**}'))",
        'config.autoload_paths += Dir["app/models/*/"]' ].each do |line|
        File.write(File.join(@root, "config/application.rb"), application.call(line))
        described_class.clear_code_roots
        expect(described_class.file_for_constant(@root, "Invoice")).to eq(invoice), line
        expect(described_class.autoload_roots(@root).map { |dir| dir.delete_prefix("#{@root}/") }).to include("app/models/billing"), line
      end
      File.write(File.join(@root, "config/application.rb"), application.call("config.autoload_paths += Dir[ENV['ROOTS']]"))
      described_class.clear_code_roots
      expect(described_class.file_for_constant(@root, "Invoice")).to be_nil
    end
  end

  describe ".model_dirs" do
    it "returns only the conventional dir for a stock app" do
      mkdirs("app/models")
      expect(described_class.model_dirs(@root)).to eq([ File.join(@root, "app/models") ])
    end

    it "includes packs and engines dirs, conventional first, packs before engines, each sorted" do
      mkdirs("app/models",
             "packs/billing/app/models", "packs/admin/app/models",
             "engines/store/app/models")
      expect(described_class.model_dirs(@root)).to eq([
        File.join(@root, "app/models"),
        File.join(@root, "packs/admin/app/models"),
        File.join(@root, "packs/billing/app/models"),
        File.join(@root, "engines/store/app/models")
      ])
    end

    it "includes configured extra_app_paths" do
      mkdirs("app/models", "src/app/models")
      RailsAiContext.configuration.extra_app_paths = [ "src" ]
      expect(described_class.model_dirs(@root)).to include(File.join(@root, "src/app/models"))
    end

    it "omits directories that do not exist" do
      mkdirs("packs/billing/app/models")
      RailsAiContext.configuration.extra_app_paths = [ "nope" ]
      expect(described_class.model_dirs(@root)).to eq([ File.join(@root, "packs/billing/app/models") ])
    end

    it "resolves controllers and views the same way" do
      mkdirs("app/controllers", "packs/billing/app/views")
      expect(described_class.controller_dirs(@root)).to eq([ File.join(@root, "app/controllers") ])
      expect(described_class.view_dirs(@root)).to eq([ File.join(@root, "packs/billing/app/views") ])
    end

    it "accepts a Pathname root" do
      mkdirs("app/models")
      expect(described_class.model_dirs(Pathname.new(@root))).to eq([ File.join(@root, "app/models") ])
    end
  end

  describe "in-repo code roots" do
    def touch(*paths)
      paths.each do |p|
        FileUtils.mkdir_p(File.dirname(File.join(@root, p)))
        FileUtils.touch(File.join(@root, p))
      end
    end

    it "finds a plugin tree with a plugin.rb" do
      mkdirs("app/models", "plugins/chat/app/models")
      touch("plugins/chat/plugin.rb")
      expect(described_class.model_dirs(@root)).to include(File.join(@root, "plugins/chat/app/models"))
    end

    it "finds a gemspec-bearing module tree" do
      mkdirs("app/models", "modules/budgets/app/controllers")
      touch("modules/budgets/budgets.gemspec")
      expect(described_class.dirs_for(@root, "app/controllers"))
        .to include(File.join(@root, "modules/budgets/app/controllers"))
    end

    it "finds a nested plugin tree three levels down" do
      mkdirs("app/models", "gems/plugins/account_reports/app/models")
      touch("gems/plugins/account_reports/account_reports.gemspec")
      expect(described_class.model_dirs(@root))
        .to include(File.join(@root, "gems/plugins/account_reports/app/models"))
    end

    it "finds an engine declared only by lib/*/engine.rb" do
      mkdirs("app/models", "components/billing/app/models")
      touch("components/billing/lib/billing/engine.rb")
      expect(described_class.model_dirs(@root)).to include(File.join(@root, "components/billing/app/models"))
    end

    it "skips a JavaScript tree whose app/ only looks like Rails" do
      mkdirs("app/models", "frontend/ember/app/models", "frontend/ember/app/controllers")
      touch("frontend/ember/package.json")
      expect(described_class.model_dirs(@root)).to eq([ File.join(@root, "app/models") ])
    end

    it "skips dummy apps and vendored trees" do
      mkdirs("app/models",
             "spec/dummy/app/models", "test/dummy/app/models",
             "vendor/gems/thing/app/models", "node_modules/pkg/app/models")
      touch("spec/dummy/thing.gemspec", "test/dummy/thing.gemspec",
            "vendor/gems/thing/thing.gemspec", "node_modules/pkg/pkg.gemspec")
      expect(described_class.model_dirs(@root)).to eq([ File.join(@root, "app/models") ])
    end

    it "does not report the app root itself as a code root" do
      mkdirs("app/models")
      touch("myapp.gemspec")
      expect(described_class.code_roots(@root)).to eq([])
    end
  end

  # One in-repo-engine app asked dirs_for once per model and once per view,
  # so a 30-module tree re-globed packs/ and engines/ 12,000 times in a run.
  describe "directory resolution cost" do
    it "resolves a kind once per root within a run" do
      mkdirs("app/models", "modules/thing/app/models")
      FileUtils.touch(File.join(@root, "modules/thing/thing.gemspec"))
      described_class.clear_code_roots

      globs = 0
      allow(Dir).to receive(:glob).and_wrap_original do |original, *args, **kwargs, &block|
        globs += 1
        original.call(*args, **kwargs, &block)
      end

      RailsAiContext::RunCache.around do
        first = described_class.dirs_for(@root, "app/models")
        after_first = globs
        5.times { expect(described_class.dirs_for(@root, "app/models")).to eq(first) }
        # Another spelling of the same root is the same app.
        expect(described_class.dirs_for("#{@root}/./", "app/models").size).to eq(first.size)

        expect(globs).to eq(after_first)
      end
    end

    # The answer keeps only directories that exist, so a cached one hid a lib/,
    # pack or engine created after it from a long-running server.
    it "sees a directory created after it answered" do
      expect(described_class.dirs_for(@root, "lib")).to eq([])
      mkdirs("lib")

      expect(described_class.dirs_for(@root, "lib")).to eq([ File.join(@root, "lib") ])
      expect(RailsAiContext::ConcernPaths.resolve(@root)).to eq([])
      mkdirs("app/models/concerns")
      expect(RailsAiContext::ConcernPaths.resolve(@root)).to eq([ File.join(@root, "app/models/concerns") ])
    end
  end
  # What the answer says it searched and what dirs_for reads are written in
  # two places; every directory the scan finds has to be one the list names.
  describe ".search_patterns" do
    it "names a pattern for every directory dirs_for finds" do
      Dir.mktmpdir do |root|
        %w[app/services packs/billing/app/services engines/admin/app/services
           plugins/chat/app/services custom/app/services].each { |dir| FileUtils.mkdir_p(File.join(root, dir)) }
        File.write(File.join(root, "plugins", "chat", "plugin.rb"), "# chat\n")
        FileUtils.mkdir_p(File.join(root, "plugins", "chat", "app", "models"))
        allow(RailsAiContext.configuration).to receive(:extra_app_paths).and_return([ "custom" ])

        patterns = described_class.search_patterns(root, "app/services")
        found = described_class.dirs_for(root, "app/services").map { |dir| dir.delete_prefix("#{root}/") }

        expect(found).to all(satisfy { |dir| patterns.any? { |pattern| File.fnmatch(pattern, dir) } })
        expect(found.size).to eq(5)
      end
    end
  end

  describe ".path_gem_libs" do
    # A lockfile written on Windows ends its lines with CRLF. Written in
    # bytes, as Windows' text mode would turn each \r\n into \r\r\n.
    it "reads the path gems of a lockfile whatever its line endings, and only those inside the repo" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "gems", "broadcast_policy", "lib"))
        File.write(File.join(dir, "gems", "broadcast_policy", "broadcast_policy.gemspec"), "")
        # A real path gem outside the repo, so only the containment check can drop it.
        outside = File.join(File.dirname(dir), "pa-gem-outside-#{File.basename(dir)}")
        FileUtils.mkdir_p(File.join(outside, "lib"))
        File.write(File.join(outside, "outside.gemspec"), "")
        lock = "PATH\n  remote: gems\n  specs:\n    broadcast_policy (1.0)\n\nPATH\n  remote: ../#{File.basename(outside)}\n  specs:\n"
        File.binwrite(File.join(dir, "Gemfile.lock"), lock.gsub("\n", "\r\n"))
        described_class.clear_code_roots

        expect(described_class.path_gem_libs(dir)).to eq([ File.join(dir, "gems", "broadcast_policy", "lib") ])
      ensure
        FileUtils.rm_rf(outside) if outside
      end
    end

    it "reads the engine's own path gem from the bundle an engine's test/dummy boots with" do
      dummy = File.join(@root, "test", "dummy")
      FileUtils.mkdir_p([ File.join(dummy, "config"), File.join(@root, ".git"), File.join(@root, "lib") ])
      File.write(File.join(dummy, "config", "boot.rb"), %(ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../../../Gemfile", __dir__)\n))
      File.write(File.join(@root, "shop.gemspec"), "")
      File.write(File.join(@root, "Gemfile"), "gemspec\n")
      File.write(File.join(@root, "Gemfile.lock"), "PATH\n  remote: .\n  specs:\n    shop (0.1.0)\n\nGEM\n  specs:\n")
      described_class.clear_code_roots

      expect(described_class.path_gem_libs(dummy)).to eq([ File.join(File.realpath(@root), "lib") ])
    end
  end

  describe "a root an initializer pushes under a namespace" do
    it "finds the namespace's constants under it, and reads nothing outside the app" do
      FileUtils.mkdir_p([ File.join(@root, "app/components"), File.join(@root, "config/initializers") ])
      File.write(File.join(@root, "app/components/base.rb"), "class Components::Base < Phlex::HTML\nend\n")
      outside = File.join(File.dirname(@root), "pa-ns-outside-#{File.basename(@root)}")
      FileUtils.mkdir_p(outside)
      File.write(File.join(@root, "config/initializers/phlex.rb"),
                 "Rails.autoloaders.main.push_dir(Rails.root.join(\"app/components\"), namespace: Components)\n" \
                 "Rails.autoloaders.main.push_dir(Rails.root.join(\"../#{File.basename(outside)}\"), namespace: ::Outside)\n")

      expect(described_class.file_for_constant(@root, "Components::Base")).to eq(File.join(@root, "app/components/base.rb"))
      expect(described_class.namespaced_roots(@root)).to eq([ [ File.join(@root, "app/components"), "Components" ] ])
    ensure
      FileUtils.rm_rf(outside) if outside
    end

    it "finds a namespace's constant whose path splits an acronym the app registers" do
      FileUtils.mkdir_p([ File.join(@root, "app/components/json_ld"), File.join(@root, "config/initializers") ])
      File.write(File.join(@root, "app/components/json_ld/card.rb"), "class Components::JsonLd::Card\nend\n")
      File.write(File.join(@root, "config/initializers/inflections.rb"), "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym 'JsonLd' }\n")
      File.write(File.join(@root, "config/initializers/phlex.rb"),
                 "Rails.autoloaders.main.push_dir(Rails.root.join(\"app/components\"), namespace: Components)\n")

      found = RailsAiContext::RunCache.around_app(RailsAiContext::StaticApp.new(@root)) do
        described_class.file_for_constant(@root, "Components::JsonLd::Card")
      end

      expect(found).to eq(File.join(@root, "app/components/json_ld/card.rb"))
    end

    it "skips an initializer whose bytes are not UTF-8 and still reads the others" do
      FileUtils.mkdir_p([ File.join(@root, "app/components"), File.join(@root, "config/initializers") ])
      File.write(File.join(@root, "app/components/base.rb"), "class Components::Base < Phlex::HTML\nend\n")
      File.binwrite(File.join(@root, "config/initializers/broken.rb"), "push_dir(\xFF\xFE \n".b)
      File.write(File.join(@root, "config/initializers/phlex.rb"),
                 "Rails.autoloaders.main.push_dir(Rails.root.join(\"app/components\"), namespace: Components)\n")

      expect(described_class.file_for_constant(@root, "Components::Base")).to eq(File.join(@root, "app/components/base.rb"))
    end
  end
end
