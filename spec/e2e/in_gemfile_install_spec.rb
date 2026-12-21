# frozen_string_literal: true

require_relative "e2e_helper"

# Install path A: Gemfile entry + `rails generate rails_ai_context:install`.
# This is the most common path - documented in README + docs/QUICKSTART.md (Option A).
#
# Covers:
#   - rails new → bundle → generator idempotency
#   - every CLI tool via `rails ai:tool[name]` AND `bin/rails-ai-context tool name`
#   - per-AI-client config files (Claude, Cursor, Copilot, OpenCode, Codex)
#   - `rails-ai-context doctor` health check
#   - `rails-ai-context version` reports the committed VERSION
RSpec.describe "E2E: in-Gemfile install", type: :e2e do
  before(:all) do
    @builder = E2E::TestAppBuilder.new(
      parent_dir: E2E.root,
      name: "in_gemfile_app",
      install_path: :in_gemfile
    ).build!
    @cli = E2E::CliRunner.new(@builder)
  end

  describe "installation" do
    it "creates a valid Rails app with the gem loaded" do
      gemfile = File.read(File.join(@builder.app_path, "Gemfile"))
      expect(gemfile).to include("rails-ai-context")
    end

    it "generates per-AI-client MCP config files" do
      configs = {
        ".mcp.json"           => :json,   # Claude
        ".cursor/mcp.json"    => :json,   # Cursor
        ".vscode/mcp.json"    => :json,   # Copilot
        ".github/mcp.json"    => :json,   # Copilot CLI
        "opencode.json"       => :json,   # OpenCode
        ".codex/config.toml"  => :toml    # Codex
      }

      configs.each do |relative, format|
        path = File.join(@builder.app_path, relative)
        expect(File.exist?(path)).to be(true), "expected #{relative} to be generated"
        content = File.read(path)
        expect(content).not_to be_empty
        case format
        when :json
          expect { JSON.parse(content) }.not_to raise_error, "#{relative} is not valid JSON"
          parsed = JSON.parse(content)
          # Claude: mcpServers, Copilot: servers, OpenCode: mcp, Cursor: mcpServers
          servers_key = %w[mcpServers servers mcp].find { |k| parsed.key?(k) }
          expect(servers_key).not_to be_nil, "#{relative} has no recognizable server root key"
          expect(parsed[servers_key]).to have_key("rails-ai-context"), "#{relative} is missing rails-ai-context server entry"
        when :toml
          # Minimal TOML parsing - verify the server section is present
          expect(content).to match(/\[mcp_servers\.rails-ai-context\]/)
          expect(content).to match(/command\s*=/)
        end
      end
    end

    it "generates the initializer" do
      init_path = File.join(@builder.app_path, "config", "initializers", "rails_ai_context.rb")
      expect(File.exist?(init_path)).to be(true)
    end

    # Cursor reads AGENTS.md like its own always-on rules and calls .cursorrules
    # legacy; a chat agent once missed content kept in .mdc rules alone.
    it "gives Cursor the root content in AGENTS.md, its scoped .mdc rules, and no .cursorrules" do
      agents = File.join(@builder.app_path, "AGENTS.md")
      expect(File.read(agents)).to include("rails_get_schema")
      expect(Dir.glob(File.join(@builder.app_path, ".cursor", "rules", "*.mdc"))).not_to be_empty
      expect(File.exist?(File.join(@builder.app_path, ".cursorrules"))).to be(false)
      expect(File.exist?(File.join(@builder.app_path, ".cursor", "rules", "rails-project.mdc"))).to be(false)
    end

    it "re-running the generator is idempotent (no duplicate entries)" do
      # Generator should be idempotent per docs/QUICKSTART.md ("The generator is idempotent").
      # Pipe answers for prompts: (a) all tools, (1) MCP mode, (n) no hook,
      # plus (n) to the "remove no-longer-selected tools" prompt that only
      # fires on re-install.
      result = @cli.run([ "bin/rails", "generate", "rails_ai_context:install", "--quiet" ],
                         stdin_input: "a\nn\n1\nn\n")
      expect(result.status.success?).to be(true), "re-install failed:\n#{result}"

      # What the first run wrote is there once, not twice.
      once = {
        ".gitignore"                      => /^\.ai-context\.json$/,
        ".codex/config.toml"              => /^\[mcp_servers\.rails-ai-context\]$/,
        "AGENTS.md"                       => /^#{Regexp.escape(RailsAiContext::ManagedBlock::BEGIN_MARKER)}$/,
        "CLAUDE.md"                       => /^#{Regexp.escape(RailsAiContext::ManagedBlock::BEGIN_MARKER)}$/,
        ".github/copilot-instructions.md" => /^#{Regexp.escape(RailsAiContext::ManagedBlock::BEGIN_MARKER)}$/
      }
      once.each do |relative, line|
        count = File.read(File.join(@builder.app_path, relative)).scan(line).size
        expect(count).to eq(1), "#{relative} has #{count} of #{line.source} after the re-run"
      end
    end

    it "survives stdin hitting EOF mid-prompt instead of raising NoMethodError" do
      # `stdin_input: nil` closes stdin immediately (see CliRunner#run), the
      # same as `< /dev/null` - every `ask` call gets nil back, not a string.
      result = @cli.run([ "bin/rails", "generate", "rails_ai_context:install", "--quiet" ])
      expect(result.status.success?).to be(true), "generator crashed on EOF stdin:\n#{result}"
      expect(result.output).not_to match(/NoMethodError/)
    end

    it "--defaults skips every prompt and completes non-interactively" do
      result = @cli.run([ "bin/rails", "generate", "rails_ai_context:install", "--quiet", "--defaults" ])
      expect(result.status.success?).to be(true), "generator --defaults run failed:\n#{result}"
    end
  end

  describe "CLI subcommands" do
    it "`rails-ai-context version` reports the gem version" do
      result = @cli.cli("version")
      expect(result.success?).to be(true), result.to_s
      expect(result.stdout).to include(RailsAiContext::VERSION)
    end

    it "`rails-ai-context --version` and `-v` also report the gem version" do
      %w[--version -v].each do |flag|
        result = @cli.cli(flag)
        expect(result.success?).to be(true), result.to_s
        expect(result.stdout).to include(RailsAiContext::VERSION)
      end
    end

    it "`rails-ai-context preset migration` and `rails ai:preset[migration]` run the same tool set" do
      cli_result = @cli.cli("preset", "migration")
      expect(cli_result.success?).to be(true), cli_result.to_s

      rake_result = @cli.run([ "bin/rails", "ai:preset[migration]" ])
      expect(rake_result.success?).to be(true), rake_result.to_s

      # Both surface the same "Running: X" tool steps, in the same order -
      # the single-source-of-truth PRESETS constant both consumers share.
      cli_steps = cli_result.output.scan(/Running: (\w+)/).flatten
      rake_steps = rake_result.output.scan(/Running: (\w+)/).flatten
      expect(cli_steps).to eq(rake_steps)
      expect(cli_steps).not_to be_empty
    end

    it "both surfaces reject an unknown preset by name and exit non-zero" do
      cli_result = @cli.cli("preset", "bogus")
      expect(cli_result.success?).to be(false), cli_result.to_s
      expect(cli_result.stderr).to include("Unknown preset: bogus")

      rake_result = @cli.run([ "bin/rails", "ai:preset[bogus]" ])
      expect(rake_result.success?).to be(false), rake_result.to_s
      expect(rake_result.stderr).to include("Unknown preset: bogus")
    end

    it "`rails-ai-context doctor` exits 0 and emits a readiness score" do
      result = @cli.cli("doctor")
      expect(result.success?).to be(true), result.to_s
      expect(result.output).to match(/readiness|score|check/i)
    end

    it "`rails-ai-context inspect` describes the installed state" do
      result = @cli.cli("inspect")
      expect(result.success?).to be(true), result.to_s
    end

    # The generated initializer holds a `configure` block, and the YAML used
    # to be skipped whenever one had run - so an in-Gemfile app's
    # .rails-ai-context.yml was inert on every booted command while
    # `--no-boot` read it, and the two answers disagreed by two tools.
    it "`tool --list` honours .rails-ai-context.yml beside the generated initializer" do
      yml = File.join(@builder.app_path, ".rails-ai-context.yml")
      init = File.join(@builder.app_path, "config", "initializers", "rails_ai_context.rb")
      moved = "#{init}.precedence-moved"
      original_init = File.read(init)
      File.write(yml, "---\nskip_tools:\n  - rails_query\n  - rails_read_logs\n")
      # The file is applied before this initializer, so an in-place edit here -
      # the idiom the gem's own remedy strings taught - survives the load.
      File.write(init, "#{original_init}\nRailsAiContext.configure do |config|\n" \
                       "  config.skip_tools << \"rails_get_routes\"\nend\n")

      with_edit = @cli.cli("tool", "--list")
      expect(with_edit.success?).to be(true), with_edit.to_s
      expect(with_edit.stdout).not_to match(/^\s+query\s/)
      expect(with_edit.stdout).not_to match(/^\s+read_logs\s/)
      expect(with_edit.stdout).not_to match(/^\s+routes\s/)
      expect(with_edit.stdout).to match(/^\s+schema\s/)

      File.write(init, original_init)
      with_block = @cli.cli("tool", "--list")
      expect(with_block.success?).to be(true), with_block.to_s
      expect(with_block.stdout).not_to match(/^\s+query\s/)
      expect(with_block.stdout).not_to match(/^\s+read_logs\s/)

      File.rename(init, moved)
      without_block = @cli.cli("tool", "--list")
      expect(without_block.success?).to be(true), without_block.to_s

      names = ->(out) { out.scan(/^ {2}(\S+)\s{2,}/).flatten.sort }
      expect(names.call(with_block.stdout)).to eq(names.call(without_block.stdout))
    ensure
      FileUtils.rm_f(File.join(@builder.app_path, ".rails-ai-context.yml"))
      File.rename(moved, init) if moved && File.exist?(moved)
      File.write(init, original_init) if original_init && File.exist?(init)
    end

    it "an unknown command exits non-zero without a Thor deprecation warning" do
      result = @cli.cli("frobnicate")
      expect(result.success?).to be(false), result.to_s
      expect(result.stderr).not_to match(/exit_on_failure/)
    end
  end

  describe "CLI tool invocations" do
    # Representative sample of the tools - covers the main output
    # channels (schema, routes, models, components, etc.). Running every tool
    # via subprocess per describe block would push wall-clock past 5
    # minutes; the in-process ToolRunner smoke spec (spec/cli_smoke_spec.rb)
    # covers them all.
    # `context` answers about one thing, so it is asked about one: called bare
    # it refuses, which is the documented exit 1 and not what this block is
    # for. The scaffolded Post is the app's own model.
    {
      "schema" => {}, "routes" => {}, "model_details" => {}, "controllers" => {},
      "conventions" => {}, "context" => { model: "Post" }, "get_gems" => {}
    }.each do |short, params|
      it "rake `ai:tool[#{short}]` exits 0" do
        result = @cli.rake_tool(short, params)
        expect(result.success?).to be(true), "#{short} failed:\n#{result}"
        expect(result.stdout).not_to be_empty
      end

      it "`rails-ai-context tool #{short}` exits 0" do
        args = params.flat_map { |k, v| [ "--#{k.to_s.tr('_', '-')}", v.to_s ] }
        result = @cli.cli_tool(short, args)
        expect(result.success?).to be(true), "#{short} failed:\n#{result}"
        expect(result.stdout).not_to be_empty
      end
    end

    it "every registered built-in tool is callable via CLI without crashing" do
      # Full-matrix subprocess sweep. Tools may return structured error
      # responses (missing required params) - that's fine, we only fail
      # on crashes (a signal, an exit above 1, or SafeCall's "Tool X
      # failed:" answer to a tool that raised) or timeouts.
      tools = RailsAiContext::Server.builtin_tools
      failures = []
      tools.each do |tool_class|
        short = RailsAiContext::CLI::ToolRunner.short_name(tool_class.tool_name)
        result = @cli.cli_tool(short)
        if result.status.signaled? || (result.exit_status && result.exit_status > 1) || result.crash
          failures << "#{short}: exit=#{result.exit_status}\n#{result.crash || result.stderr}"
        end
      end
      expect(failures).to be_empty, failures.join("\n\n")
    end
  end
end
