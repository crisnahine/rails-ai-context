# frozen_string_literal: true

require "spec_helper"
require "open3"

# `rails-ai-context init` reads a selection, prompts, and writes config files
# before it boots the app. Everything it needs in that window has to load on
# its own, because the gem entry pulls in ActiveSupport and Zeitwerk and the
# standalone binary can only get them by splicing the newest installed
# framework paths in. Boot the app after that and it runs one framework tree
# with another already loaded, which cost Rails its own autoloader:
#
#   LoadError: cannot load such file -- <app>/app/channels/application_cable
#
# The list comes from the binary rather than a copy here, so a file added
# there is covered without anyone remembering to add it.
RSpec.describe "Standalone pre-boot load" do
  let(:root) { File.expand_path("../../..", __dir__) }

  let(:files) do
    source = File.read(File.join(root, "exe/rails-ai-context"))
    body = source[/def require_install_files!(.+?)^    end$/m, 1]
    raise "require_install_files! not found in exe/rails-ai-context" unless body

    body[/%w\[(.+?)\]/m, 1].to_s.split
  end

  it "names the files init loads before the boot" do
    expect(files).to include("install/ai_tool", "install/selection_record", "gem_lock")
  end

  # Whether each file requires the stdlib it names is checked once, from the
  # source, by the install-path example in stdlib_requires_spec.rb.

  it "loads every one of them with no framework in the process" do
    script = files.map { |file| "require_relative #{File.join(root, 'lib/rails_ai_context', file).inspect}" }
    script << 'leaked = $LOADED_FEATURES.grep(%r{/(zeitwerk|active_support)/})'
    script << 'puts leaked.empty? ? "CLEAN" : "LEAKED: #{leaked.first(5).join(", ")}"'

    output = unbundled_ruby(script.join("\n"))

    expect(output).to include("CLEAN"),
      "init's pre-boot files pull in a framework, which breaks the app's autoloader once it boots:\n#{output}"
  end

  # The file that decides whether the gem entry may load runs before it in
  # every boot, so it is held to the same rule.
  it "loads the entry boot with no framework in the process" do
    script = [ "require_relative #{File.join(root, 'lib/rails_ai_context/cli/entry_boot').inspect}" ]
    script << 'leaked = $LOADED_FEATURES.grep(%r{/(zeitwerk|active_support)/})'
    script << 'puts leaked.empty? ? "CLEAN" : "LEAKED: #{leaked.first(5).join(", ")}"'

    output = unbundled_ruby(script.join("\n"))

    expect(output).to include("CLEAN"),
      "entry_boot.rb pulls in a framework before the app boots:\n#{output}"
  end

  # The files init loads by path come from this checkout, so the gem entry must too: another installed
  # copy named by the entry mixes two releases (InitializerSettings.apply missing, constants redefined).
  describe "with another copy of the gem installed" do
    let(:other_home) { Dir.mktmpdir("other-copy") }
    let(:app) { Dir.mktmpdir("bare-app") }

    before do
      lib = File.join(other_home, "gems/rails-ai-context-99.0.0/lib")
      FileUtils.mkdir_p([ lib, File.join(other_home, "specifications"), File.join(app, "config"), File.join(app, "app/models") ])
      File.write(File.join(lib, "rails_ai_context.rb"), "abort 'OTHER COPY LOADED'\n")
      File.write(File.join(other_home, "specifications/rails-ai-context-99.0.0.gemspec"),
        "Gem::Specification.new { |s| s.name = 'rails-ai-context'; s.version = '99.0.0'; s.summary = 'x'; s.authors = ['x']; s.require_paths = ['lib'] }\n")
      File.write(File.join(app, "config/application.rb"), "module Probe; class Application < Rails::Application; end; end\n")
    end

    after { FileUtils.rm_rf([ other_home, app ]) }

    def run_exe(*args)
      env = { "GEM_PATH" => [ other_home, *Gem.path ].join(File::PATH_SEPARATOR) }
      Bundler.with_unbundled_env { Open3.capture2e(env, RbConfig.ruby, File.join(root, "exe/rails-ai-context"), *args, chdir: app, stdin_data: "") }
    end

    it "finishes init with the checkout's own entry" do
      output, status = run_exe("init", "--tools", "cursor", "--mcp-only", "--defaults")

      expect(output).not_to include("OTHER COPY LOADED"), output
      expect(status).to be_success, output
    end

    it "lists the tools with the checkout's own entry" do
      output, status = run_exe("tool", "--list")

      expect(output).not_to include("OTHER COPY LOADED"), output
      expect(status).to be_success, output
    end
  end

  # A Ruby outside the bundle, as the installed binary starts, given the
  # script as an argument rather than through a shell: cmd.exe, Windows'
  # shell, reads none of the quoting a POSIX one does.
  def unbundled_ruby(script)
    Bundler.with_unbundled_env { Open3.capture2e(RbConfig.ruby, "-e", script).first }
  end
end
