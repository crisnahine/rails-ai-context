# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe RailsAiContext::McpConfigGenerator do
  let(:tools) { %i[claude cursor copilot opencode codex] }

  # Examples that omit standalone: exercise the in-Gemfile command shape.
  # Pin detection so the assertions do not depend on this repo's own
  # Gemfile.lock; explicit standalone: arguments bypass detection entirely.
  before do
    allow(RailsAiContext::InstallMode).to receive(:standalone?).and_return(false)
  end

  describe "#call" do
    it "writes through a link to the config it names, and leaves a link out of the app as it is" do
      Dir.mktmpdir do |outside|
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, "shared.json"), %({"mcpServers":{}}\n))
          File.symlink("shared.json", File.join(dir, ".mcp.json"))
          File.chmod(0o640, File.join(dir, "shared.json"))
          FileUtils.mkdir_p(File.join(dir, ".cursor"))
          File.write(File.join(outside, "cursor.json"), %({"mcpServers":{}}\n))
          File.symlink(File.join(outside, "cursor.json"), File.join(dir, ".cursor/mcp.json"))

          result = described_class.new(tools: %i[claude cursor], output_dir: dir, standalone: false).call

          expect(File.symlink?(File.join(dir, ".mcp.json"))).to be(true)
          expect(JSON.parse(File.read(File.join(dir, "shared.json")))["mcpServers"]).to have_key("rails-ai-context")
          expect(File.stat(File.join(dir, "shared.json")).mode & 0o777).to eq(0o640) unless Gem.win_platform?
          expect(File.symlink?(File.join(dir, ".cursor/mcp.json"))).to be(true)
          expect(File.read(File.join(outside, "cursor.json"))).to eq(%({"mcpServers":{}}\n))
          expect(result[:failed]).to eq([ File.join(dir, ".cursor/mcp.json") ])
        end
      end
    end

    # The folder was made ahead of the write's link check, and mkdir_p over
    # a link that leads nowhere raised EEXIST, which named no link.
    it "names a config under a folder link that leads nowhere as failed, and writes the others" do
      Dir.mktmpdir do |dir|
        File.symlink(File.join(dir, "nope/cursor"), File.join(dir, ".cursor"))
        File.symlink(File.join(dir, "nope/codex"), File.join(dir, ".codex"))

        result = described_class.new(tools: %i[claude cursor codex], output_dir: dir, standalone: false).call

        expect(result[:failed]).to contain_exactly(File.join(dir, ".cursor/mcp.json"), File.join(dir, ".codex/config.toml"))
        expect(result[:reasons].values).to all(include("leads nowhere"))
        expect(result[:written]).to eq([ File.join(dir, ".mcp.json") ])
        expect(File.exist?(File.join(dir, "nope"))).to be(false)
      end
    end

    context "install mode detection" do
      it "auto-detects standalone mode when standalone: is not given" do
        allow(RailsAiContext::InstallMode).to receive(:standalone?).and_return(true)

        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp).call

          entry = JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context"]
          expect(entry["command"]).to eq("rails-ai-context")
          expect(entry["args"]).to eq([ "serve" ])
        end
      end

      it "prefers an explicit standalone: value over detection" do
        allow(RailsAiContext::InstallMode).to receive(:standalone?).and_return(true)

        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :claude ], output_dir: dir, standalone: false, tool_mode: :mcp).call

          entry = JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context"]
          expect(entry["command"]).to eq("bundle")
          expect(entry["args"]).to eq([ "exec", "rails-ai-context", "serve" ])
        end
      end
    end

    context "with :mcp tool_mode" do
      it "generates .mcp.json for :claude with mcpServers key" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp).call
          expect(result[:written].size).to eq(1)

          content = JSON.parse(File.read(File.join(dir, ".mcp.json")))
          expect(content).to have_key("mcpServers")
          expect(content["mcpServers"]).to have_key("rails-ai-context")

          entry = content["mcpServers"]["rails-ai-context"]
          expect(entry["command"]).to eq("bundle")
          expect(entry["args"]).to eq([ "exec", "rails-ai-context", "serve" ])
        end
      end

      it "generates .cursor/mcp.json for :cursor with mcpServers key" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :cursor ], output_dir: dir, tool_mode: :mcp).call
          expect(result[:written].size).to eq(1)

          path = File.join(dir, ".cursor", "mcp.json")
          expect(File.exist?(path)).to be true
          content = JSON.parse(File.read(path))
          expect(content).to have_key("mcpServers")
          expect(content["mcpServers"]["rails-ai-context"]).to eq("command" => "ruby", "args" => [ "-e", described_class::LAUNCHER, "bundle", "exec", "rails-ai-context", "serve" ])
        end
      end

      it "generates .vscode/mcp.json for :copilot with servers key" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp).call
          expect(result[:written]).to eq([ File.join(dir, ".vscode", "mcp.json"), File.join(dir, ".github", "mcp.json") ])

          path = File.join(dir, ".vscode", "mcp.json")
          expect(File.exist?(path)).to be true
          content = JSON.parse(File.read(path))
          expect(content).to have_key("servers")
          expect(content).not_to have_key("mcpServers")

          entry = content["servers"]["rails-ai-context"]
          expect(entry["command"]).to eq("bundle")
          expect(entry["args"]).to eq([ "exec", "rails-ai-context", "serve" ])
        end
      end

      it "generates opencode.json for :opencode with mcp key and type local" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :opencode ], output_dir: dir, tool_mode: :mcp).call
          expect(result[:written].size).to eq(1)

          content = JSON.parse(File.read(File.join(dir, "opencode.json")))
          expect(content).to have_key("mcp")

          entry = content["mcp"]["rails-ai-context"]
          expect(entry["type"]).to eq("local")
          expect(entry["command"]).to eq([ "bundle", "exec", "rails-ai-context", "serve" ])
          expect(entry).not_to have_key("args")
        end
      end

      # The Cursor CLI, and Copilot CLI by its docs, start a server with PATH but no GEM_PATH, which rvm and chruby
      # need; the launcher puts the gem folders PATH holds back in GEM_PATH before it starts the command.
      it "starts Cursor's and Copilot CLI's servers through the GEM_PATH launcher, and no other tool's" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: tools, output_dir: dir, standalone: true).call

          launched = { "command" => "ruby", "args" => [ "-e", described_class::LAUNCHER, "rails-ai-context", "serve" ] }
          expect(JSON.parse(File.read(File.join(dir, ".cursor/mcp.json")))["mcpServers"]["rails-ai-context"]).to eq(launched)
          expect(JSON.parse(File.read(File.join(dir, ".github/mcp.json")))["mcpServers"]["rails-ai-context"]).to eq(launched.merge("tools" => [ "*" ]))
          expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context"]["command"]).to eq("rails-ai-context")
          expect(JSON.parse(File.read(File.join(dir, ".vscode/mcp.json")))["servers"]["rails-ai-context"]["command"]).to eq("rails-ai-context")
          expect(File.read(File.join(dir, ".codex/config.toml"))).to include(%(command = "rails-ai-context"\n))
        end
      end

      # As the Cursor CLI starts it: no GEM_PATH or GEM_HOME, and a gem folder's bin on PATH, as rvm and chruby leave it.
      it "puts the gem folders on PATH into GEM_PATH, keeping RubyGems' own, and leaves one the client passed" do
        Dir.mktmpdir do |dir|
          gems = File.join(File.realpath(dir), "gems")
          FileUtils.mkdir_p([ File.join(gems, "bin"), File.join(gems, "specifications") ])
          path = [ File.join(gems, "bin"), RbConfig::CONFIG["bindir"] ].join(File::PATH_SEPARATOR)
          print_gem_path = [ RbConfig.ruby, "-e", "print ENV['GEM_PATH'].to_s" ]
          run = ->(env) { Open3.capture2({ "PATH" => path }.merge(env), RbConfig.ruby, "-e", described_class::LAUNCHER, *print_gem_path, unsetenv_others: true).first }

          expect(run.({})).to eq("#{gems}#{File::PATH_SEPARATOR}")
          expect(run.({ "GEM_PATH" => "/given" })).to eq("/given")
        end
      end

      it "keeps a launcher entry current and takes it on removal, and leaves a ruby -e of someone else's" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, ".cursor/mcp.json")
          described_class.new(tools: [ :cursor ], output_dir: dir, standalone: true).call

          expect(described_class.new(tools: [ :cursor ], output_dir: dir, standalone: true).call[:skipped]).to eq([ path ])
          expect(described_class.remove(tools: [ :cursor ], output_dir: dir)).to eq([ path ])

          [ [ "ruby", "exec(*ARGV)" ], [ "/usr/bin/ruby", described_class::LAUNCHER ] ].each do |command, code|
            File.write(path, JSON.generate("mcpServers" => { "rails-ai-context" => { "command" => command, "args" => [ "-e", code, "rails-ai-context", "serve" ] } }))
            expect(described_class.remove(tools: [ :cursor ], output_dir: dir)).to eq([]), command
          end
        end
      end

      # Configs hold the launcher as text, and that text is how a later release knows the entry for the gem's.
      it "takes an entry holding the launcher as this release writes it, which a changed launcher must still read" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, ".cursor/mcp.json")
          FileUtils.mkdir_p(File.dirname(path))
          launcher = 'dirs = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).map { |dir| File.dirname(dir) }' \
                     '.select { |dir| File.directory?(File.join(dir, "specifications")) }.uniq; ' \
                     'ENV["GEM_PATH"] = [*dirs, ""].join(File::PATH_SEPARATOR) if dirs.any? && ENV["GEM_PATH"].to_s.empty? && ' \
                     'ENV["GEM_HOME"].to_s.empty?; exec(*ARGV)'
          File.write(path, JSON.generate("mcpServers" => { "rails-ai-context" => { "command" => "ruby", "args" => [ "-e", launcher, "rails-ai-context", "serve" ] } }))

          expect(described_class.remove(tools: [ :cursor ], output_dir: dir)).to eq([ path ])
        end
      end

      # Copilot CLI reads .github/mcp.json, never VS Code's file.
      it "writes Copilot's server into .github/mcp.json beside .vscode/mcp.json, and removal takes both" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :copilot ], output_dir: dir, standalone: true).call

          paths = [ File.join(dir, ".vscode/mcp.json"), File.join(dir, ".github/mcp.json") ]
          expect(result[:written]).to eq(paths)
          expect(JSON.parse(File.read(paths.last))).to eq("mcpServers" => { "rails-ai-context" => {
            "command" => "ruby", "args" => [ "-e", described_class::LAUNCHER, "rails-ai-context", "serve" ], "tools" => [ "*" ]
          } })
          expect(described_class.remove(tools: [ :copilot ], output_dir: dir)).to eq(paths)
          expect(paths.map { |path| File.exist?(path) }).to eq([ false, false ])
        end
      end

      it "keeps the tools list a user narrowed in .github/mcp.json" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".github"))
          File.write(File.join(dir, ".github/mcp.json"), JSON.generate("mcpServers" => {
            "rails-ai-context" => { "command" => "rails-ai-context", "args" => [ "serve" ], "tools" => [ "rails_get_schema" ] }
          }))

          described_class.new(tools: [ :copilot ], output_dir: dir, standalone: true).call
          result = described_class.new(tools: [ :copilot ], output_dir: dir, standalone: true).call

          expect(result[:skipped]).to include(File.join(dir, ".github/mcp.json"))
          entry = JSON.parse(File.read(File.join(dir, ".github/mcp.json"))).dig("mcpServers", "rails-ai-context")
          expect(entry).to eq("command" => "ruby", "args" => [ "-e", described_class::LAUNCHER, "rails-ai-context", "serve" ], "tools" => [ "rails_get_schema" ])
        end
      end

      # OpenCode adds the line itself to a file it loads; one the user wrote without it is theirs to keep that way.
      it "adds no $schema to an opencode.json it merges into" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, "opencode.json"), JSON.generate("theme" => "dark"))

          described_class.new(tools: [ :opencode ], output_dir: dir, tool_mode: :mcp).call

          expect(JSON.parse(File.read(File.join(dir, "opencode.json"))).keys).to eq(%w[theme mcp])
        end
      end

      # Codex keeps PATH when it clears the environment, and env_vars passes the rest of the Ruby setup by name, so
      # nothing of this machine's lands in the file.
      it "generates .codex/config.toml for :codex as TOML naming the Ruby environment it passes through" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call
          expect(result[:written].size).to eq(1)

          content = File.read(File.join(dir, ".codex", "config.toml"))
          expect(content).to include(%(env_vars = ["GEM_HOME", "GEM_PATH", "GEM_ROOT", "RUBY_VERSION", "BUNDLE_PATH"]\n))
          expect(content).not_to include("[mcp_servers.rails-ai-context.env]", "PATH = ", ENV.fetch("HOME"))
        end
      end

      # The timeout configures only the gem's server, so it holds the table back from no removal.
      it "keeps a startup timeout the user set, adds none beside it, and removal still takes the table" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, ".codex/config.toml")
          { "startup_timeout_sec = 90" => "startup_timeout_sec", "startup_timeout_ms = 45000" => "startup_timeout_" }.each do |line, key|
            FileUtils.mkdir_p(File.join(dir, ".codex"))
            File.write(path, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n#{line}\n))

            described_class.new(tools: [ :codex ], output_dir: dir, standalone: true).call

            content = File.read(path)
            expect(content).to include("\n#{line}\n")
            expect(content.scan(key).size).to eq(1), line
            expect(described_class.remove(tools: [ :codex ], output_dir: dir)).to eq([ path ]), line
            expect(File.exist?(path) ? File.read(path) : "").not_to include("[mcp_servers.rails-ai-context]")
          end
        end
      end

      it "merges the names the user's env_vars lists into the one it writes, and removal leaves that entry" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          path = File.join(dir, ".codex/config.toml")
          File.write(path, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\nenv_vars = ["GEM_HOME", "MY_TOKEN", { name = "CI", source = "local" }]\n))

          described_class.new(tools: [ :codex ], output_dir: dir, standalone: true).call
          described_class.new(tools: [ :codex ], output_dir: dir, standalone: true).call

          content = File.read(path)
          expect(content).to include(%(env_vars = ["GEM_HOME", "GEM_PATH", "GEM_ROOT", "RUBY_VERSION", "BUNDLE_PATH", "MY_TOKEN", { name = "CI", source = "local" }]\n))
          expect(content.scan("env_vars").size).to eq(1)
          expect(described_class.remove(tools: [ :codex ], output_dir: dir)).to eq([])
        end
      end

      # A table item names where Codex reads the variable, so the user's form of one of the gem's names wins.
      it "keeps the user's own form of a name the gem lists" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          path = File.join(dir, ".codex/config.toml")
          File.write(path, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\nenv_vars = ["FOO", { name = "GEM_HOME", source = "local" }]\n))

          described_class.new(tools: [ :codex ], output_dir: dir, standalone: true).call

          expect(File.read(path)).to include(%(env_vars = [{ name = "GEM_HOME", source = "local" }, "GEM_PATH", "GEM_ROOT", "RUBY_VERSION", "BUNDLE_PATH", "FOO"]\n))
          expect(described_class.remove(tools: [ :codex ], output_dir: dir)).to eq([])
        end
      end

      it "takes the table it wrote, env_vars and startup timeout included, on removal" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :codex ], output_dir: dir, standalone: true).call

          expect(described_class.remove(tools: [ :codex ], output_dir: dir)).to eq([ File.join(dir, ".codex/config.toml") ])
          expect(File.exist?(File.join(dir, ".codex/config.toml"))).to be false
        end
      end

      # The bytes each tool's file gets, pinned whole. Every writer branch
      # produces one of these five, so a shape change that moves a key, an
      # indent or the TOML args rendering fails here first.
      it "writes the same bytes for all five tools" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: tools, output_dir: dir, tool_mode: :mcp).call

          json_entry = <<~JSON.chomp
            {
              "command": "bundle",
              "args": [
                "exec",
                "rails-ai-context",
                "serve"
              ]
            }
          JSON
          json_entry = json_entry.gsub("\n", "\n    ")

          expect(File.read(File.join(dir, ".mcp.json"))).to eq(<<~JSON)
            {
              "mcpServers": {
                "rails-ai-context": #{json_entry}
              }
            }
          JSON

          launched = <<~JSON.chomp.gsub("\n", "\n    ")
            {
              "command": "ruby",
              "args": [
                "-e",
                #{JSON.generate(described_class::LAUNCHER)},
                "bundle",
                "exec",
                "rails-ai-context",
                "serve"
              ]
            }
          JSON

          expect(File.read(File.join(dir, ".cursor", "mcp.json"))).to eq(<<~JSON)
            {
              "mcpServers": {
                "rails-ai-context": #{launched}
              }
            }
          JSON

          expect(File.read(File.join(dir, ".vscode", "mcp.json"))).to eq(<<~JSON)
            {
              "servers": {
                "rails-ai-context": #{json_entry}
              }
            }
          JSON

          expect(File.read(File.join(dir, ".github", "mcp.json"))).to eq(<<~JSON)
            {
              "mcpServers": {
                "rails-ai-context": {
                  "command": "ruby",
                  "args": [
                    "-e",
                    #{JSON.generate(described_class::LAUNCHER)},
                    "bundle",
                    "exec",
                    "rails-ai-context",
                    "serve"
                  ],
                  "tools": [
                    "*"
                  ]
                }
              }
            }
          JSON

          expect(File.read(File.join(dir, "opencode.json"))).to eq(<<~JSON)
            {
              "$schema": "https://opencode.ai/config.json",
              "mcp": {
                "rails-ai-context": {
                  "type": "local",
                  "command": [
                    "bundle",
                    "exec",
                    "rails-ai-context",
                    "serve"
                  ]
                }
              }
            }
          JSON

          expect(File.read(File.join(dir, ".codex", "config.toml"))).to eq(<<~TOML)
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails-ai-context", "serve"]
            env_vars = ["GEM_HOME", "GEM_PATH", "GEM_ROOT", "RUBY_VERSION", "BUNDLE_PATH"]
            startup_timeout_sec = 30.0
          TOML
        end
      end

      it "generates all 6 configs when all tools selected" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: tools, output_dir: dir, tool_mode: :mcp).call
          expect(result[:written].size).to eq(6)

          expect(File.exist?(File.join(dir, ".mcp.json"))).to be true
          expect(File.exist?(File.join(dir, ".cursor", "mcp.json"))).to be true
          expect(File.exist?(File.join(dir, ".vscode", "mcp.json"))).to be true
          expect(File.exist?(File.join(dir, ".github", "mcp.json"))).to be true
          expect(File.exist?(File.join(dir, "opencode.json"))).to be true
          expect(File.exist?(File.join(dir, ".codex", "config.toml"))).to be true
        end
      end
    end

    context "merge logic" do
      it "merges into existing .mcp.json without overwriting other servers" do
        Dir.mktmpdir do |dir|
          existing = { "mcpServers" => { "other-server" => { "command" => "node" } } }
          File.write(File.join(dir, ".mcp.json"), JSON.pretty_generate(existing))

          described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp).call

          content = JSON.parse(File.read(File.join(dir, ".mcp.json")))
          expect(content["mcpServers"]).to have_key("other-server")
          expect(content["mcpServers"]).to have_key("rails-ai-context")
        end
      end

      it "merges into existing .vscode/mcp.json without overwriting other servers" do
        Dir.mktmpdir do |dir|
          vscode_dir = File.join(dir, ".vscode")
          FileUtils.mkdir_p(vscode_dir)
          existing = { "servers" => { "other-mcp" => { "command" => "npx" } } }
          File.write(File.join(vscode_dir, "mcp.json"), JSON.pretty_generate(existing))

          described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp).call

          content = JSON.parse(File.read(File.join(vscode_dir, "mcp.json")))
          expect(content["servers"]).to have_key("other-mcp")
          expect(content["servers"]).to have_key("rails-ai-context")
        end
      end

      it "merges into existing opencode.json without overwriting other MCP entries" do
        Dir.mktmpdir do |dir|
          existing = { "mcp" => { "other-tool" => { "type" => "local", "command" => [ "node" ] } }, "model" => "gpt-4" }
          File.write(File.join(dir, "opencode.json"), JSON.pretty_generate(existing))

          described_class.new(tools: [ :opencode ], output_dir: dir, tool_mode: :mcp).call

          content = JSON.parse(File.read(File.join(dir, "opencode.json")))
          expect(content["mcp"]).to have_key("other-tool")
          expect(content["mcp"]).to have_key("rails-ai-context")
          expect(content["model"]).to eq("gpt-4")
        end
      end

      # A fresh file in its place would drop every server somebody wrote there.
      it "leaves an app's own config that does not parse as JSON as it is, and asks for valid JSON" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".vscode"))
          broken = %({\n  "servers": { "github": { "url": "https://api.example/mcp" } }\n  "inputs": []\n}\n)
          path = File.join(dir, ".vscode/mcp.json")
          File.write(path, broken)

          result = described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:failed]).to eq([ path ])
          expect(File.read(path)).to eq(broken)
          expect(result[:reasons][path]).to include(
            "does not parse as JSON", "so it is left as it is. Make it valid JSON holding an object, and the next run merges into it"
          )
        end
      end

      # VS Code keeps its mcp.json as JSONC, trailing commas and all: every
      # run left such a config as it is and said to add the entry by hand,
      # and kept saying it once the entry was there.
      it "reads trailing commas as VS Code does, merging into the config and skipping it once current" do
        skip "json #{JSON::VERSION} reads no trailing commas" if Gem::Version.new(JSON::VERSION) < Gem::Version.new("2.9")

        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".vscode"))
          path = File.join(dir, ".vscode/mcp.json")
          File.write(path, %({\n  "servers": {\n    "github": { "command": "gh-mcp", "args": ["--stdio",], },\n  },\n}\n))
          write = -> { described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp, standalone: true).call }

          expect(write.call[:written]).to eq([ path, File.join(dir, ".github/mcp.json") ])
          expect(JSON.parse(File.read(path))["servers"].keys).to eq(%w[github rails-ai-context])

          File.write(path, %({\n  "servers": {\n    "github": { "command": "gh-mcp", },\n    ) +
                           %("rails-ai-context": { "command": "rails-ai-context", "args": ["serve",], },\n  },\n}\n))
          expect(write.call[:skipped]).to eq([ path, File.join(dir, ".github/mcp.json") ])
        end
      end

      it "reads OpenCode's config as OpenCode does, trailing commas and comments included" do
        skip "json #{JSON::VERSION} reads no trailing commas" if Gem::Version.new(JSON::VERSION) < Gem::Version.new("2.9")

        Dir.mktmpdir do |dir|
          path = File.join(dir, "opencode.json")
          File.write(path, %({\n  // ours\n  "mcp": {\n    "rails-ai-context": { "type": "local", "command": ["rails-ai-context", "serve",], },\n  },\n}\n))

          result = described_class.new(tools: [ :opencode ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:skipped]).to eq([ path ])
        end
      end

      # Claude Code reads .mcp.json with JSON.parse: a trailing comma or a
      # comment there leaves it no server, and every run called the file
      # unchanged once its entry was there.
      it "says a config its client reads as JSON cannot be read when it holds a trailing comma or comments" do
        entry = %("rails-ai-context": { "command": "rails-ai-context", "args": ["serve"] })
        { claude: [ ".mcp.json", %({\n  "mcpServers": {\n    #{entry},\n  },\n}\n), "Claude Code", "a trailing comma" ],
          cursor: [ ".cursor/mcp.json", %({\n  // ours\n  "mcpServers": { #{entry} }\n}\n), "Cursor", "comments" ] }.each do |tool, (file, text, client, what)|
          Dir.mktmpdir do |dir|
            path = File.join(dir, file)
            FileUtils.mkdir_p(File.dirname(path))
            File.write(path, text)

            result = described_class.new(tools: [ tool ], output_dir: dir, tool_mode: :mcp, standalone: true).call

            expect(result[:failed]).to eq([ path ]), tool.to_s
            expect(File.read(path)).to eq(text)
            expect(result[:reasons][path]).to eq("#{client} cannot read it: it holds #{what}, which JSON does not allow, so it " \
                                                 "is left as it is. Make it plain JSON by hand, and the next run merges into it")
          end
        end
      end

      # JSON.parse passes over comments; the file written back would have none.
      it "does not write back a config that holds comments, and skips it when it is current" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".vscode"))
          path = File.join(dir, ".vscode/mcp.json")
          commented = %({\n  // GitHub's server\n  "servers": { "github": { "url": "https://api.example/mcp" } }\n}\n)
          File.write(path, commented)

          result = described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:failed]).to eq([ path ])
          expect(File.read(path)).to eq(commented)
          expect(result[:reasons][path]).to include("holds comments")

          current = %({\n  /* ours */\n  "servers": { "rails-ai-context": { "command": "rails-ai-context", "args": ["serve"] } }\n}\n)
          File.write(path, current)
          result = described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:skipped]).to eq([ path, File.join(dir, ".github/mcp.json") ])
          expect(File.read(path)).to eq(current)
        end
      end

      # An empty file holds nothing to lose; an editor's byte order mark is
      # the file's.
      it "fills an empty config, and keeps a byte order mark" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), "\n")
          FileUtils.mkdir_p(File.join(dir, ".vscode"))
          File.write(File.join(dir, ".vscode/mcp.json"), %(\uFEFF{"servers": {"github": {"url": "https://api.example/mcp"}}}\n))

          result = described_class.new(tools: %i[claude copilot], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:written].size).to eq(3)
          expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys).to eq(%w[rails-ai-context])
          vscode = File.read(File.join(dir, ".vscode/mcp.json"))
          expect(vscode).to start_with("\uFEFF{")
          expect(JSON.parse(vscode.delete_prefix("\uFEFF"))["servers"].keys).to eq(%w[github rails-ai-context])
        end
      end

      # JSON is UTF-8; bytes that are not would make a rewrite fail midway.
      it "leaves a config that is not UTF-8 as it is" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, ".mcp.json")
          File.binwrite(path, %({"mcpServers": {"x": {"command": "caf\xE9"}}}\n).b)

          result = described_class.new(tools: %i[claude], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:failed]).to eq([ path ])
          expect(result[:reasons][path]).to include("not UTF-8")
          # An entry added by hand would leave a file JSON still cannot read.
          expect(result[:reasons][path]).to end_with("Save it as UTF-8, and the next run merges into it")
          expect(File.binread(path)).to eq(%({"mcpServers": {"x": {"command": "caf\xE9"}}}\n).b)
        end
      end

      # SETUP.md tells a user to point the bare name at the HTTP endpoint.
      it "keeps an HTTP entry under the bare name in place of the gem's, and says so" do
        Dir.mktmpdir do |dir|
          http = %({"mcpServers": {"rails-ai-context": {"url": "http://localhost:3000/mcp"}}}\n)
          File.write(File.join(dir, ".mcp.json"), http)
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          toml = %([mcp_servers.rails-ai-context]\nurl = "http://localhost:3000/mcp"\n)
          File.write(File.join(dir, ".codex/config.toml"), toml)

          result = described_class.new(tools: %i[claude codex], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:skipped].size).to eq(2)
          expect(File.read(File.join(dir, ".mcp.json"))).to eq(http)
          expect(File.read(File.join(dir, ".codex/config.toml"))).to eq(toml)
          expect(result[:notes].values).to all(eq("kept rails-ai-context, which reaches the gem's HTTP endpoint, in place of the gem's"))
        end
      end

      it "says an inline Codex table with a url reaches the gem's HTTP endpoint" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          File.write(File.join(dir, ".codex/config.toml"), %([mcp_servers]\nrails-ai-context = { url = "http://localhost:3000/mcp" }\n))

          result = described_class.new(tools: %i[codex], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:notes].values.first).to start_with("kept rails-ai-context, which reaches the gem's HTTP endpoint")
        end
      end

      # SETUP.md's "Ruby in Docker" entry, and keys a user adds to the gem's own.
      it "keeps an entry whose command the gem did not write, and the keys it never writes in one it did" do
        Dir.mktmpdir do |dir|
          docker = <<~JSON
            {
              "mcpServers": {
                "rails-ai-context": {
                  "command": "docker",
                  "args": ["compose", "exec", "-T", "web", "bundle", "exec", "rails-ai-context", "serve"],
                  "env": { "RAILS_ENV": "development" }
                },
                "other": { "command": "npx", "args": ["other-server"] }
              }
            }
          JSON
          File.write(File.join(dir, ".mcp.json"), docker)
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          File.write(File.join(dir, ".codex/config.toml"), <<~TOML)
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails-ai-context", "serve"]
            startup_timeout_sec = 60  # big app, slow boot
            cwd = "/work/app"
          TOML

          result = described_class.new(tools: %i[claude codex], output_dir: dir, standalone: false).call

          expect(File.read(File.join(dir, ".mcp.json"))).to eq(docker)
          expect(result[:notes][File.join(dir, ".mcp.json")])
            .to eq("kept rails-ai-context, which starts the gem's server with a command of its own, in place of the gem's")
          codex = File.read(File.join(dir, ".codex/config.toml"))
          expect(codex).to start_with(<<~TOML)
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails-ai-context", "serve"]
            startup_timeout_sec = 60  # big app, slow boot
            cwd = "/work/app"
          TOML
          expect(codex.scan("[mcp_servers.rails-ai-context]").size).to eq(1)
        end
      end

      it "keeps the comments in the gem's Codex table and its env table" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          path = File.join(dir, ".codex/config.toml")
          File.write(path, <<~TOML)
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails-ai-context", "serve"]
            # big app, slow boot
            startup_timeout_sec = 60

            [mcp_servers.rails-ai-context.env]
            # local only
            RAILS_ENV = "development"  # not production
          TOML

          first = described_class.new(tools: %i[codex], output_dir: dir, standalone: false).call
          second = described_class.new(tools: %i[codex], output_dir: dir, standalone: false).call

          codex = File.read(path)
          expect(codex).to include(%(args = ["exec", "rails-ai-context", "serve"]\n# big app, slow boot\nstartup_timeout_sec = 60\n))
          expect(codex).to include(%(\n# local only\nRAILS_ENV = "development"  # not production\n))
          expect(codex.scan("[mcp_servers.rails-ai-context.env]").size).to eq(1)
          expect([ first[:written], second[:skipped] ]).to eq([ [ path ], [ path ] ])
        end
      end

      it "merges into the gem's JSON entry, keeping the keys and env vars it never writes" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), JSON.generate(
            "mcpServers" => { "rails-ai-context" => { "command" => "rails-ai-context", "args" => [ "serve" ],
                                                      "env" => { "RAILS_ENV" => "development" }, "timeout" => 60 } }
          ))

          described_class.new(tools: %i[claude], output_dir: dir, standalone: false).call

          expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context"]).to eq(
            "command" => "bundle", "args" => %w[exec rails-ai-context serve], "env" => { "RAILS_ENV" => "development" }, "timeout" => 60
          )
        end
      end

      it "keeps an entry under the bare name with neither command nor url, and does not call it the HTTP endpoint" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), %({"mcpServers": {"rails-ai-context": {"type": "stdio"}}}\n))

          result = described_class.new(tools: %i[claude], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:notes].values).to eq([ "kept rails-ai-context, which runs something other than the gem's server, in place of the gem's" ])
        end
      end

      # A byte order mark hid the header on the first line, and a second
      # table of one name does not parse.
      it "reads a Codex config past a byte order mark, and keeps the mark" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          path = File.join(dir, ".codex/config.toml")
          File.write(path, %(\uFEFF[mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n))

          described_class.new(tools: %i[codex], output_dir: dir, tool_mode: :mcp, standalone: true).call

          toml = File.read(path)
          expect(toml).to start_with("\uFEFF[mcp_servers.rails-ai-context]\n")
          expect(toml.scan("[mcp_servers.rails-ai-context]").size).to eq(1)
          expect(toml).not_to include("ai:serve")

          expect(described_class.remove(tools: %i[codex], output_dir: dir)).to eq([ path ])
          expect(File.exist?(path)).to be(false)
        end
      end

      it "says where a config stopped parsing, when the parser says" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), %({"mcpServers": {"a": {} "b": {}}}\n))

          result = described_class.new(tools: %i[claude], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:reasons].values.first).to match(/\Ait does not parse as JSON( at line \d+,? column \d+)?, so it is left/)
        end
      end

      # A json before 2.9 stops at a trailing comma; a later one reads it, so
      # the comma is named only where the file has one.
      it "names a trailing comma as the likely stop only where the file has one" do
        stub_const("JSON::VERSION", "2.20.0")
        error = JSON::ParserError.new("unexpected character at line 1 column 9")

        expect(described_class.parse_problem(error, %({"a": 1,}))).to eq("it does not parse as JSON at line 1 column 9 (a trailing comma?)")
        expect(described_class.parse_problem(error, %({"a": 1 "b"}))).to eq("it does not parse as JSON at line 1 column 9")
        expect(described_class.parse_problem(error, %({"a": ",}"}))).to eq("it does not parse as JSON at line 1 column 9")
      end

      it "leaves out the location of a json that numbers each line after the first one too low" do
        error = JSON::ParserError.new("expected ',' or '}' after object value, got: '\"y\":' at line 2 column 23")

        stub_const("JSON::VERSION", "2.19.9")
        expect(described_class.parse_problem(error, %({"x": 1 "y": 2}))).to eq("it does not parse as JSON")
        stub_const("JSON::VERSION", "2.20.0")
        expect(described_class.parse_problem(error, %({"x": 1 "y": 2}))).to eq("it does not parse as JSON at line 2 column 23")
      end

      it "says where a commented config stopped parsing, not that it holds comments" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".vscode"))
          File.write(File.join(dir, ".vscode/mcp.json"), %({\n  // mine\n  "servers": { "x": 1 "y": 2 }\n}\n))

          result = described_class.new(tools: [ :copilot ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:reasons][File.join(dir, ".vscode/mcp.json")]).to match(/\Ait does not parse as JSON( at line 3,? column \d+)?, so it is left/)
        end
      end

      it "reads a // inside a string as no comment" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), %({"mcpServers": {"api": {"url": "https://x.example/mcp", "note": "a \\" // b"}}}\n))

          result = described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp, standalone: true).call

          expect(result[:written]).to eq([ File.join(dir, ".mcp.json") ])
          expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys).to eq(%w[api rails-ai-context])
        end
      end

      it "merges into existing .codex/config.toml without overwriting other sections" do
        Dir.mktmpdir do |dir|
          codex_dir = File.join(dir, ".codex")
          FileUtils.mkdir_p(codex_dir)
          existing = <<~TOML
            model = "o3"

            [mcp_servers.other-tool]
            command = "node"
            args = ["server.js"]
          TOML
          File.write(File.join(codex_dir, "config.toml"), existing)

          described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call

          content = File.read(File.join(codex_dir, "config.toml"))
          expect(content).to include("[mcp_servers.other-tool]")
          expect(content).to include("[mcp_servers.rails-ai-context]")
          expect(content).to include('model = "o3"')
        end
      end

      it "replaces existing rails-ai-context section in .codex/config.toml" do
        Dir.mktmpdir do |dir|
          codex_dir = File.join(dir, ".codex")
          FileUtils.mkdir_p(codex_dir)
          existing = <<~TOML
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails", "ai:serve"]
          TOML
          File.write(File.join(codex_dir, "config.toml"), existing)

          described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call

          content = File.read(File.join(codex_dir, "config.toml"))
          expect(content).not_to include("ai:serve")
          expect(content).to include('command = "bundle"')
        end
      end

      it "replaces existing rails-ai-context section including env sub-section" do
        Dir.mktmpdir do |dir|
          codex_dir = File.join(dir, ".codex")
          FileUtils.mkdir_p(codex_dir)
          existing = <<~TOML
            [mcp_servers.rails-ai-context]
            command = "bundle"
            args = ["exec", "rails", "ai:serve"]

            [mcp_servers.rails-ai-context.env]
            PATH = "/old/path"
            GEM_HOME = "/old/gem"

            [mcp_servers.other-tool]
            command = "node"
          TOML
          File.write(File.join(codex_dir, "config.toml"), existing)

          described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call

          content = File.read(File.join(codex_dir, "config.toml"))
          expect(content).not_to include("ai:serve")
          expect(content).not_to include("/old/path")
          expect(content).to include('command = "bundle"')
          expect(content).to include("[mcp_servers.other-tool]")
        end
      end
    end

    context "idempotency" do
      it "skips unchanged files on re-run" do
        Dir.mktmpdir do |dir|
          first = described_class.new(tools: tools, output_dir: dir, tool_mode: :mcp).call
          second = described_class.new(tools: tools, output_dir: dir, tool_mode: :mcp).call
          expect(second[:written]).to be_empty
          expect(second[:skipped].size).to eq(first[:written].size)
        end
      end
    end

    context "standalone mode" do
      it "uses rails-ai-context serve command for JSON configs" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :claude ], output_dir: dir, standalone: true, tool_mode: :mcp).call

          content = JSON.parse(File.read(File.join(dir, ".mcp.json")))
          entry = content["mcpServers"]["rails-ai-context"]
          expect(entry["command"]).to eq("rails-ai-context")
          expect(entry["args"]).to eq([ "serve" ])
        end
      end

      it "uses rails-ai-context serve command for OpenCode" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :opencode ], output_dir: dir, standalone: true, tool_mode: :mcp).call

          content = JSON.parse(File.read(File.join(dir, "opencode.json")))
          entry = content["mcp"]["rails-ai-context"]
          expect(entry["command"]).to eq([ "rails-ai-context", "serve" ])
        end
      end

      it "uses rails-ai-context serve command for Codex TOML" do
        Dir.mktmpdir do |dir|
          described_class.new(tools: [ :codex ], output_dir: dir, standalone: true, tool_mode: :mcp).call

          content = File.read(File.join(dir, ".codex", "config.toml"))
          expect(content).to include('command = "rails-ai-context"')
          expect(content).to include('args = ["serve"]')
        end
      end
    end

    # merge_json used to rescue JSON::ParserError only, so an existing but
    # unreadable config raised Errno::EACCES out of the whole install.
    context "when a config file cannot be read or written" do
      before { skip "root can read anything" if Process.uid.zero? }

      it "reports the unreadable file as failed and keeps going" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), "{}")
          File.chmod(0o000, File.join(dir, ".mcp.json"))

          result = described_class.new(tools: %i[claude cursor], output_dir: dir, tool_mode: :mcp).call

          expect(result[:failed]).to eq([ File.join(dir, ".mcp.json") ])
          expect(result[:written]).to eq([ File.join(dir, ".cursor/mcp.json") ])
        ensure
          File.chmod(0o600, File.join(dir, ".mcp.json"))
        end
      end

      it "reports an unwritable TOML config as failed" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, ".codex"))
          File.write(File.join(dir, ".codex/config.toml"), "[other]\n")
          File.chmod(0o500, File.join(dir, ".codex"))

          result = described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call

          expect(result[:failed]).to eq([ File.join(dir, ".codex/config.toml") ])
        ensure
          File.chmod(0o700, File.join(dir, ".codex"))
        end
      end

      it "does not raise out of .remove when the config cannot be read" do
        Dir.mktmpdir do |dir|
          File.write(File.join(dir, ".mcp.json"), "{}")
          File.chmod(0o000, File.join(dir, ".mcp.json"))

          expect(described_class.remove(tools: [ :claude ], output_dir: dir)).to eq([])
        ensure
          File.chmod(0o600, File.join(dir, ".mcp.json"))
        end
      end
    end

    context "with :cli tool_mode" do
      it "skips all MCP config generation" do
        Dir.mktmpdir do |dir|
          result = described_class.new(tools: tools, output_dir: dir, tool_mode: :cli).call
          expect(result[:written]).to be_empty
          expect(result[:skipped]).to be_empty
        end
      end
    end
  end

  # A folder of apps: one server per app in the folder's own configs, since
  # a client reads them from the folder it opened and from nowhere below.
  describe "workspace servers" do
    let(:servers) do
      [
        described_class::Server.new(name: "rails-ai-context-a", standalone: true, app_path: "a"),
        described_class::Server.new(name: "rails-ai-context-b", standalone: false, app_path: "group/b",
                                    gemfile: "group/b/Gemfile")
      ]
    end

    def generate(dir, tools: self.tools)
      described_class.new(tools: tools, output_dir: dir, tool_mode: :mcp, servers: servers).call
    end

    it "writes one entry per app, each naming its app and an in-Gemfile app's Gemfile" do
      Dir.mktmpdir do |dir|
        generate(dir)

        # Claude Code starts a server in the folder it was launched in.
        claude = JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]
        expect(claude.keys).to eq(%w[rails-ai-context-a rails-ai-context-b])
        expect(claude["rails-ai-context-a"]).to eq("command" => "rails-ai-context", "args" => %w[serve --app-path a])
        expect(claude["rails-ai-context-b"]).to eq(
          "command" => "bundle", "args" => %w[exec rails-ai-context serve --app-path group/b],
          "env" => { "BUNDLE_GEMFILE" => "group/b/Gemfile" }
        )

        # Cursor starts a project's server in its folder too, and its CLI passes ${workspaceFolder} on unexpanded;
        # Copilot CLI expands no variable naming the folder, and starts a server where it runs. Both go through the launcher.
        launched = claude.transform_values { |entry| entry.merge("command" => "ruby", "args" => [ "-e", described_class::LAUNCHER, entry["command"], *entry["args"] ]) }
        expect(JSON.parse(File.read(File.join(dir, ".cursor/mcp.json")))["mcpServers"]).to eq(launched)
        github = JSON.parse(File.read(File.join(dir, ".github/mcp.json")))["mcpServers"]
        expect(github.transform_values { |entry| entry.except("tools") }).to eq(launched)

        # VS Code names the folder its config sits in.
        vscode = JSON.parse(File.read(File.join(dir, ".vscode/mcp.json")))["servers"]
        expect(vscode["rails-ai-context-a"]).to eq(
          "command" => "rails-ai-context", "args" => [ "serve", "--app-path", "${workspaceFolder}/a" ]
        )
        expect(vscode["rails-ai-context-b"]).to eq(
          "command" => "bundle", "args" => [ "exec", "rails-ai-context", "serve", "--app-path", "${workspaceFolder}/group/b" ],
          "env" => { "BUNDLE_GEMFILE" => "${workspaceFolder}/group/b/Gemfile" }
        )

        opencode = JSON.parse(File.read(File.join(dir, "opencode.json")))["mcp"]
        expect(opencode["rails-ai-context-b"]).to eq(
          "type" => "local", "command" => %w[bundle exec rails-ai-context serve --app-path group/b],
          "environment" => { "BUNDLE_GEMFILE" => "group/b/Gemfile" }
        )
        expect(opencode["rails-ai-context-a"]).not_to have_key("environment")

        toml = File.read(File.join(dir, ".codex/config.toml"))
        expect(toml).to include(%([mcp_servers.rails-ai-context-a]\ncommand = "rails-ai-context"\nargs = ["serve", "--app-path", "a"]\n))
        expect(toml).to include(%(args = ["exec", "rails-ai-context", "serve", "--app-path", "group/b"]))
        b_env = toml[/^\[mcp_servers\.rails-ai-context-b\.env\]\n(.*?)(?=\n\[|\z)/m, 1]
        expect(b_env).to include(%(BUNDLE_GEMFILE = "group/b/Gemfile"))
        a_env = toml[/^\[mcp_servers\.rails-ai-context-a\.env\]\n(.*?)(?=\n\[|\z)/m, 1].to_s
        expect(a_env).not_to include("BUNDLE_GEMFILE")
      end
    end

    it "skips every file on a second identical run" do
      Dir.mktmpdir do |dir|
        generate(dir)
        result = generate(dir)
        expect(result[:written]).to be_empty
        expect(result[:skipped].size).to eq(6)
      end
    end

    # The bare entry serves the folder it starts in, and a workspace is no
    # app, so it can only fail.
    it "drops the bare entry and keeps everyone else's" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, ".mcp.json"), JSON.pretty_generate(
          "mcpServers" => { "rails-ai-context" => { "command" => "rails-ai-context", "args" => [ "serve" ] },
                            "other" => { "command" => "node" } }
        ))
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.write(File.join(dir, ".codex/config.toml"), <<~TOML)
          model = "o3"

          [mcp_servers.rails-ai-context]
          command = "rails-ai-context"
          args = ["serve"]

          [mcp_servers.rails-ai-context.env]
          PATH = "/old"

          [mcp_servers.other]
          command = "node"
        TOML

        generate(dir, tools: %i[claude codex])

        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys)
          .to eq(%w[other rails-ai-context-a rails-ai-context-b])
        toml = File.read(File.join(dir, ".codex/config.toml"))
        expect(toml).not_to match(/^\[mcp_servers\.rails-ai-context(\.env)?\]$/)
        expect(toml).not_to include("/old")
        expect(toml).to start_with(%(model = "o3"\n\n[mcp_servers.other]\ncommand = "node"\n\n[mcp_servers.rails-ai-context-a]))
        expect(toml).not_to include("\n\n\n")
      end
    end

    it "keeps a bare entry that starts the gem's server through Docker, and says so" do
      Dir.mktmpdir do |dir|
        docker = { "command" => "docker", "args" => %w[compose exec -T web bundle exec rails-ai-context serve] }
        File.write(File.join(dir, ".mcp.json"), JSON.generate("mcpServers" => { "rails-ai-context" => docker }))
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        table = %([mcp_servers.rails-ai-context]\ncommand = "docker"\nargs = ["compose", "exec", "-T", "web", "rails-ai-context", "serve"]\n)
        File.write(File.join(dir, ".codex/config.toml"), table)

        result = generate(dir, tools: %i[claude codex])

        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context"]).to eq(docker)
        expect(File.read(File.join(dir, ".codex/config.toml"))).to start_with(table)
        [ File.join(dir, ".mcp.json"), File.join(dir, ".codex/config.toml") ].each do |path|
          expect(result[:notes][path]).to eq("kept rails-ai-context, which starts the gem's server with a command of its own, in place of the gem's")
        end
      end
    end

    # The gem writes no entry without a command: an HTTP one under the bare
    # name is somebody's own.
    it "keeps a bare entry that runs no command" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, ".mcp.json"), JSON.generate("mcpServers" => {
          "rails-ai-context" => { "type" => "http", "url" => "http://localhost:6029/mcp" }
        }))

        generate(dir, tools: %i[claude])
        described_class.remove(tools: %i[cursor], output_dir: dir)

        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context rails-ai-context-a rails-ai-context-b])
        expect(described_class.remove(tools: %i[claude], output_dir: dir).size).to eq(1)
        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys).to eq(%w[rails-ai-context])
      end
    end

    it "keeps an app's own bare entry when it writes one" do
      Dir.mktmpdir do |dir|
        described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp, standalone: true).call
        described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp, standalone: true).call
        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys).to eq(%w[rails-ai-context])
      end
    end

    # ADR 0005: a workspace-named entry counts as the gem's only when it runs
    # rails-ai-context serve; any other is somebody's own, in JSON as in TOML.
    it "keeps a workspace-named entry that runs rails ai:serve, in a JSON config as in Codex's" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.write(File.join(dir, ".mcp.json"), JSON.generate("mcpServers" => {
          "rails-ai-context-a" => { "command" => "bundle", "args" => %w[exec rails ai:serve --app-path a] }
        }))
        File.write(File.join(dir, ".codex/config.toml"),
                   %([mcp_servers.rails-ai-context-a]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve", "--app-path", "a"]\n))

        result = generate(dir, tools: %i[claude codex])

        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"]["rails-ai-context-a"])
          .to eq("command" => "bundle", "args" => %w[exec rails ai:serve --app-path a])
        expect(File.read(File.join(dir, ".codex/config.toml"))).to include(%(args = ["exec", "rails", "ai:serve", "--app-path", "a"]))
        expect(result[:notes].values).to all(eq("kept rails-ai-context-a, which starts the gem's server with a command of its own, in place of the gem's"))
        expect(result[:notes].size).to eq(2)
      end
    end

    # Re-running init after an app went away, or after an app with the same
    # folder name arrived and renamed this one, leaves no entry behind that
    # can only fail or doubles another.
    context "with entries of ours from an earlier run" do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = dir
          FileUtils.mkdir_p(File.join(dir, "a"))
          FileUtils.mkdir_p(File.join(dir, "group/b"))
          FileUtils.mkdir_p(File.join(dir, "elsewhere"))
          example.run
        end
      end

      def entry(path, folder: nil)
        { "command" => "rails-ai-context", "args" => [ "serve", "--app-path", folder ? "#{folder}/#{path}" : path ] }
      end

      it "drops an entry whose app is gone and one that names a current app by an old name" do
        File.write(File.join(@dir, ".mcp.json"), JSON.generate("mcpServers" => {
          "rails-ai-context-gone" => entry("gone"),
          "rails-ai-context-b" => entry("group/b"),
          "rails-ai-context-elsewhere" => entry("elsewhere"),
          "rails-ai-context-http" => { "url" => "http://localhost:6029/mcp" },
          "mine" => { "command" => "node" }
        }))
        servers_without_b_name = [ servers.first,
                                   described_class::Server.new(name: "rails-ai-context-group-b", standalone: true, app_path: "group/b") ]

        described_class.new(tools: [ :claude ], output_dir: @dir, tool_mode: :mcp, servers: servers_without_b_name).call

        expect(JSON.parse(File.read(File.join(@dir, ".mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context-elsewhere rails-ai-context-http mine rails-ai-context-a rails-ai-context-group-b])
      end

      # A second entry for the same app, made by hand, is somebody's choice.
      it "keeps a hand-named entry for a current app" do
        File.write(File.join(@dir, ".mcp.json"), JSON.generate("mcpServers" => { "rails-ai-context-readonly" => entry("a") }))

        described_class.new(tools: [ :claude ], output_dir: @dir, tool_mode: :mcp, servers: servers).call

        expect(JSON.parse(File.read(File.join(@dir, ".mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context-readonly rails-ai-context-a rails-ai-context-b])
      end

      it "reads a stale entry's app through the name an earlier release wrote for the folder" do
        FileUtils.mkdir_p(File.join(@dir, ".cursor"))
        File.write(File.join(@dir, ".cursor/mcp.json"), JSON.generate("mcpServers" => {
          "rails-ai-context-gone" => entry("gone", folder: "${workspaceFolder}"),
          "rails-ai-context-elsewhere" => entry("elsewhere", folder: "${workspaceFolder}")
        }))

        described_class.new(tools: [ :cursor ], output_dir: @dir, tool_mode: :mcp, servers: servers).call

        expect(JSON.parse(File.read(File.join(@dir, ".cursor/mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context-elsewhere rails-ai-context-a rails-ai-context-b])
      end

      it "drops a stale Codex section and keeps the rest of the file" do
        FileUtils.mkdir_p(File.join(@dir, ".codex"))
        File.write(File.join(@dir, ".codex/config.toml"), <<~TOML)
          [mcp_servers.rails-ai-context-gone]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "gone"]

          [mcp_servers.rails-ai-context-gone.env]
          PATH = "/x"

          [mcp_servers.other]
          command = "node"
        TOML

        described_class.new(tools: [ :codex ], output_dir: @dir, tool_mode: :mcp, servers: servers).call

        toml = File.read(File.join(@dir, ".codex/config.toml"))
        expect(toml).not_to include("rails-ai-context-gone")
        expect(toml).to start_with(%([mcp_servers.other]\ncommand = "node"\n\n[mcp_servers.rails-ai-context-a]))
      end

      # An app that only a teammate's machine has, or one named through a
      # variable the tool expands, is no app this run can judge gone. A
      # numbered name the gem gave an app that has its own name now is its
      # own leftover: kept, the app had two servers.
      it "keeps entries it cannot judge, and drops a numbered one of its own" do
        FileUtils.mkdir_p(File.join(@dir, ".cursor"))
        File.write(File.join(@dir, ".cursor/mcp.json"), JSON.generate("mcpServers" => {
          "rails-ai-context-prod" => { "command" => "rails-ai-context", "args" => %w[serve --app-path ${userHome}/apps/prod] },
          "rails-ai-context-shared" => { "command" => "rails-ai-context", "args" => %w[serve --app-path /mnt/teammate-only/app] },
          "rails-ai-context-a-2" => entry("a", folder: "${workspaceFolder}")
        }))

        described_class.new(tools: [ :cursor ], output_dir: @dir, tool_mode: :mcp, servers: servers).call

        expect(JSON.parse(File.read(File.join(@dir, ".cursor/mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context-prod rails-ai-context-shared rails-ai-context-a rails-ai-context-b])
      end

      # taplo and Even Better TOML wrap a long array, one element a line.
      it "reads a Codex section a formatter wrapped as the gem's" do
        FileUtils.mkdir_p(File.join(@dir, ".codex"))
        File.write(File.join(@dir, ".codex/config.toml"), <<~TOML)
          [mcp_servers.rails-ai-context-gone]
          command = "bundle" # the app's bundle
          args = [
            "exec",
            'rails-ai-context',
            "serve", # the server
            "--app-path",
            "gone",
          ]

          [mcp_servers.other]
          command = "node"
        TOML

        described_class.new(tools: [ :codex ], output_dir: @dir, tool_mode: :mcp, servers: servers).call

        toml = File.read(File.join(@dir, ".codex/config.toml"))
        expect(toml).not_to include("rails-ai-context-gone")
        expect(toml).to start_with(%([mcp_servers.other]\ncommand = "node"\n\n[mcp_servers.rails-ai-context-a]))
      end

      # A comment over a header may be a key of the table before it, set
      # aside by hand, so it stays.
      it "keeps the comment over a stale section's header, and leaves no blank line at the end" do
        FileUtils.mkdir_p(File.join(@dir, ".codex"))
        current = described_class.new(tools: [ :codex ], output_dir: @dir, tool_mode: :mcp, servers: servers)
        current.call
        written = File.read(File.join(@dir, ".codex/config.toml"))
        File.write(File.join(@dir, ".codex/config.toml"), <<~TOML + written + <<~GONE)
          # about other
          [mcp_servers.other]
          command = "node"

        TOML

          # my old app
          [mcp_servers.rails-ai-context-gone]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "gone"]
        GONE

        current.call

        expect(File.read(File.join(@dir, ".codex/config.toml")))
          .to eq(%(# about other\n[mcp_servers.other]\ncommand = "node"\n\n) + written + "\n# my old app\n")
      end
    end

    it "carries the announced name in each entry's environment" do
      Dir.mktmpdir do |dir|
        announced = [ described_class::Server.new(name: "rails-ai-context-a", standalone: true, app_path: "a",
                                                  announce: "a-rails-ai-context") ]

        described_class.new(tools: %i[claude opencode codex], output_dir: dir, tool_mode: :mcp, servers: announced).call

        expect(JSON.parse(File.read(File.join(dir, ".mcp.json"))).dig("mcpServers", "rails-ai-context-a", "env"))
          .to eq("RAILS_AI_CONTEXT_SERVER_NAME" => "a-rails-ai-context")
        expect(JSON.parse(File.read(File.join(dir, "opencode.json"))).dig("mcp", "rails-ai-context-a", "environment"))
          .to eq("RAILS_AI_CONTEXT_SERVER_NAME" => "a-rails-ai-context")
        expect(File.read(File.join(dir, ".codex/config.toml"))).to include(%(RAILS_AI_CONTEXT_SERVER_NAME = "a-rails-ai-context"))
      end
    end

    # VS Code's mcp.json reads comments and trailing commas; a folder's is
    # the likelier to be kept by hand, so a workspace write leaves one it
    # cannot write back whole be.
    it "leaves a config with comments, or one that does not parse as JSON, alone" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".vscode"))
        jsonc = %({\n  // mine\n  "servers": { "github": { "url": "https://api.example/mcp" } }\n}\n)
        File.write(File.join(dir, ".vscode/mcp.json"), jsonc)

        result = generate(dir, tools: [ :copilot ])

        expect(result[:failed]).to eq([ File.join(dir, ".vscode/mcp.json") ])
        expect(File.read(File.join(dir, ".vscode/mcp.json"))).to eq(jsonc)
        expect(result[:reasons][File.join(dir, ".vscode/mcp.json")]).to include("it holds comments")

        File.write(File.join(dir, ".vscode/mcp.json"), %({\n  "servers": { "github": { "url": "https://api.example/mcp" } }\n  "inputs": []\n}\n))
        result = generate(dir, tools: [ :copilot ])
        expect(result[:reasons][File.join(dir, ".vscode/mcp.json")]).to include("does not parse as JSON")
      end
    end

    it "reports a config that is JSON but no object as failed and leaves it alone" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, ".mcp.json"), %([{"command": "x"}]\n))
        allow(RailsAiContext).to receive(:log_warn)

        result = generate(dir, tools: [ :claude ])

        expect(result[:failed]).to eq([ File.join(dir, ".mcp.json") ])
        expect(File.read(File.join(dir, ".mcp.json"))).to eq(%([{"command": "x"}]\n))
      end
    end

    it "reports a servers key that is not an object as failed and leaves the file alone" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, ".mcp.json"), %({"mcpServers": ["x"]}\n))
        allow(RailsAiContext).to receive(:log_warn)

        result = generate(dir, tools: [ :claude ])

        expect(result[:failed]).to eq([ File.join(dir, ".mcp.json") ])
        expect(File.read(File.join(dir, ".mcp.json"))).to eq(%({"mcpServers": ["x"]}\n))
      end
    end
  end

  # Codex's config is read by lines, with no TOML parser: what the gem needs
  # of a section is its command line and its env table.
  describe RailsAiContext::McpConfigGenerator::Toml do
    it "reads the strings at the start of a value, however a formatter wrapped them" do
      expect(described_class.strings(%("rails-ai-context" # the binary\n))).to eq([ "rails-ai-context" ])
      expect(described_class.strings(%('C:\\Ruby\\bin'\n))).to eq([ "C:\\Ruby\\bin" ])
      expect(described_class.strings(%(["serve", 'x'] # c\nnext = "no"\n))).to eq(%w[serve x])
      expect(described_class.strings(%([\n  "a", # one\n  "b",\n]\n))).to eq(%w[a b])
      expect(described_class.strings(%("say \\"hi\\" caf\\u00e9"\n))).to eq([ %(say "hi" caf\u00e9) ])
      expect(described_class.strings("3\n")).to eq([])
    end

    it "reads a section's command line from its own table, not its sub-tables" do
      lines = <<~TOML.lines
        [mcp_servers.rails-ai-context-a]
        command = "bundle"
        args = [
          "exec", "rails-ai-context", "serve",
        ]

        [mcp_servers.rails-ai-context-a.env]
        command = "not this"
        GEM_HOME = "/gems"
      TOML
      range, = described_class.sections(lines) { |found| found == "rails-ai-context-a" }.first

      expect(described_class.argv(lines, range)).to eq(%w[bundle exec rails-ai-context serve])
    end
  end

  # The sections are found by lines, so what sits around them must come
  # through byte for byte.
  describe "Codex TOML sections" do
    # In bytes both ways: Windows' text mode would write the \r\n here as
    # \r\r\n, and read every \r\n back as \n.
    it "writes its section in a Windows-line-ended file's own line ending, and skips it the next time" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.binwrite(File.join(dir, ".codex/config.toml"), %(model = "o3"\r\n))

        first = described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call
        second = described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call

        toml = File.binread(File.join(dir, ".codex/config.toml"))
        expect(toml.scan("\n").size).to eq(toml.scan("\r\n").size)
        expect([ first[:written].size, second[:skipped].size ]).to eq([ 1, 1 ])
      end
    end

    def write_codex(dir, content)
      FileUtils.mkdir_p(File.join(dir, ".codex"))
      File.write(File.join(dir, ".codex/config.toml"), content)
    end

    def codex(dir)
      File.read(File.join(dir, ".codex/config.toml"))
    end

    it "ends a section at the next table even with no blank line before it" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n[profiles.fast]\nmodel = "o4"\n))

        described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp).call

        expect(codex(dir)).to include(%([profiles.fast]\nmodel = "o4"\n))
        expect(codex(dir)).not_to include("ai:serve")
      end
    end

    it "leaves a comment over the next table with that table" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n\n# my server\n[mcp_servers.other]\ncommand = "node"\n))

        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(codex(dir)).to eq(%(# my server\n[mcp_servers.other]\ncommand = "node"\n))
      end
    end

    it "does not take another server whose name starts with ours for one of our sub-tables" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "old"\n\n[mcp_servers.rails-ai-context-a]\ncommand = "a"\n))

        described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call

        expect(codex(dir)).to include(%([mcp_servers.rails-ai-context-a]\ncommand = "a"\n))
        expect(codex(dir).scan("[mcp_servers.rails-ai-context]").size).to eq(1)
      end
    end

    # Ruby's inspect writes `\#{` and `\e`, neither of which TOML accepts.
    it "writes values as TOML basic strings" do
      Dir.mktmpdir do |dir|
        server = described_class::Server.new(name: "rails-ai-context-x", standalone: false, app_path: "x",
                                             gemfile: %(x/\#{y}/"q"/\e/Gemfile), announce: "x-rails-ai-context")

        described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, servers: [ server ]).call

        expect(codex(dir)).to include(%(BUNDLE_GEMFILE = "x/\#{y}/\\"q\\"/\\u001b/Gemfile"))
      end
    end

    def codex_path(dir) = File.join(dir, ".codex/config.toml")

    def write_server(dir)
      described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call
    end

    # TOML lets a key be quoted, and [mcp_servers."rails-ai-context"] is
    # [mcp_servers.rails-ai-context] to Codex: the table written beside it
    # declared the server twice, which Codex refuses to read.
    it "replaces a table whose name is quoted where it stands" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %(model = "o3"\n\n[mcp_servers."rails-ai-context"]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n\n) +
                         %([ mcp_servers . 'rails-ai-context' . env ]\nX = "1"\n\n[profiles.fast]\nmodel = "o4"\n))

        expect(write_server(dir)[:written]).to eq([ codex_path(dir) ])

        expect(codex(dir)).to start_with(%(model = "o3"\n\n[mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\n))
        expect(codex(dir)).to end_with(%(\n\n[profiles.fast]\nmodel = "o4"\n))
        expect(codex(dir)).not_to include(%("rails-ai-context"]), "'rails-ai-context'", "ai:serve")
        # The env var is the user's, and stays in the gem's env table.
        expect(codex(dir)).to include(%(\nX = "1"\n))
        expect(write_server(dir)[:skipped]).to eq([ codex_path(dir) ])
      end
    end

    it "keeps an env var the gem's table sets as a dotted key" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\nenv.MY_TOKEN = "keepme"\n))

        write_server(dir)

        expect(codex(dir)).to include(%(\n[mcp_servers.rails-ai-context.env]\n))
        expect(codex(dir)).to include(%(\nMY_TOKEN = "keepme"\n))
      end
    end

    it "keeps an env var whose name needs quotes, quoted, run after run" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\nenv = { TOKEN = "t", "DOT.KEY" = "q" }\n))

        write_server(dir)
        write_server(dir)

        expect(codex(dir)).to include(%(\nTOKEN = "t"\n"DOT.KEY" = "q"\n))
      end
    end

    it "keeps a dotted key the user typed in the gem's env table as written" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n\n[mcp_servers.rails-ai-context.env]\nPATH = "/old"\nproxy.url = "http://p"\n))

        write_server(dir)

        expect(codex(dir)).to include(%(\nproxy.url = "http://p"\n))
        expect(codex(dir)).not_to include("/old")
      end
    end

    it "merges two tables of the gem's server, one name quoted, into one" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %([mcp_servers."rails-ai-context"]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n\n[mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n))

        write_server(dir)

        expect(codex(dir).scan("[mcp_servers.").size).to eq(1)
        expect(codex(dir)).to start_with(%([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\n))
      end
    end

    # A table added beside an entry spelled any other way declares the
    # server twice; the entry cannot be rewritten in its own form either.
    it "leaves the gem's entry set as an inline table or with dotted keys as it is, and says why" do
      {
        "inline" => %([mcp_servers]\nrails-ai-context = { command = "rails-ai-context", args = ["serve"] }\n),
        "dotted" => %([mcp_servers]\nrails-ai-context.command = "rails-ai-context"\nrails-ai-context.args = ["serve"]\n),
        "root dotted" => %(model = "o3"\nmcp_servers.rails-ai-context.command = "rails-ai-context"\n),
        "inline mcp_servers" => %(mcp_servers = { rails-ai-context = { command = "rails-ai-context" } }\n),
        "a detached env table" => %([mcp_servers.rails-ai-context.env]\nX = "1"\n\n[mcp_servers]\nrails-ai-context.command = "x"\n)
      }.each do |form, content|
        Dir.mktmpdir do |dir|
          write_codex(dir, content)

          result = write_server(dir)

          expect(codex(dir)).to eq(content), form
          expect(result[:failed]).to eq([ codex_path(dir) ]), form
          expect(result[:reasons][codex_path(dir)]).to match(/inline table|dotted keys/), form
        end
      end
    end

    it "keeps someone else's inline entry under the gem's name in place of the gem's" do
      Dir.mktmpdir do |dir|
        content = %([mcp_servers]\nrails-ai-context = { url = "http://localhost:6029/mcp" }\n)
        write_codex(dir, content)

        result = write_server(dir)

        expect(codex(dir)).to eq(content)
        expect(result[:skipped]).to eq([ codex_path(dir) ])
        expect(result[:notes][codex_path(dir)]).to start_with("kept rails-ai-context")
      end
    end

    it "leaves a config that declares the gem's server twice as it is, and says so" do
      Dir.mktmpdir do |dir|
        content = %([mcp_servers]\nrails-ai-context = { command = "rails-ai-context" }\n\n[mcp_servers.rails-ai-context]\ncommand = "x"\n)
        write_codex(dir, content)

        result = write_server(dir)

        expect(codex(dir)).to eq(content)
        expect(result[:reasons][codex_path(dir)]).to start_with("it declares rails-ai-context twice, which Codex refuses to read")
      end
    end

    it "adds no table to a config whose mcp_servers is one inline table" do
      Dir.mktmpdir do |dir|
        content = %(mcp_servers = { github = { command = "gh-mcp" } }\n)
        write_codex(dir, content)

        result = write_server(dir)

        expect(codex(dir)).to eq(content)
        expect(result[:reasons][codex_path(dir)]).to start_with("its mcp_servers is an inline table")
      end
    end

    it "reads a header inside a multi-line string as the string's text" do
      Dir.mktmpdir do |dir|
        write_codex(dir, %(notes = """\n[mcp_servers.rails-ai-context]\ncommand = "old"\n"""\n))

        write_server(dir)

        expect(codex(dir)).to start_with(%(notes = """\n[mcp_servers.rails-ai-context]\ncommand = "old"\n"""\n\n[mcp_servers.rails-ai-context]\n))
      end
    end

    it "leaves the gem's inline entry in place on removal, and says why" do
      Dir.mktmpdir do |dir|
        content = %([mcp_servers]\nrails-ai-context = { command = "rails-ai-context", args = ["serve"] }\n)
        write_codex(dir, content)
        reasons = []

        cleaned = described_class.remove(tools: [ :codex ], output_dir: dir, warn: ->(_path, reason) { reasons << reason })

        expect(cleaned).to eq([])
        expect(codex(dir)).to eq(content)
        expect(reasons).to eq([ "it sets rails-ai-context as an inline table or with dotted keys, which the install does not " \
                                "rewrite, so it is left as it is. Remove it by hand" ])
      end
    end
  end

  describe "a config that is not ASCII" do
    def codex(dir) = File.join(dir, ".codex/config.toml")

    # Written in bytes, so the file has the \n line endings the expectation
    # reads back on Windows too, where text mode writes \r\n.
    it "reads a UTF-8 file whatever the locale says" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.binwrite(codex(dir), %(# café\n[mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails", "ai:serve"]\n))
        previous = Encoding.default_external
        begin
          silence_warnings { Encoding.default_external = Encoding::US_ASCII }
          described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call
        ensure
          silence_warnings { Encoding.default_external = previous }
        end

        content = File.binread(codex(dir)).force_encoding("UTF-8")
        expect(content).to start_with("# café\n[mcp_servers.rails-ai-context]\ncommand = \"rails-ai-context\"")
      end
    end

    it "writes every byte of a file that is not UTF-8 back as it came" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        latin1 = "# caf\xE9\n[profiles.fast]\nmodel = \"o4\"\n".b
        File.binwrite(codex(dir), latin1)

        described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call
        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(File.binread(codex(dir))).to eq(latin1)
      end
    end

    # json read the quoted name out of the bytes as UTF-8 that is not, and
    # matching it against the gem's names raised, ending init and dropping
    # doctor's MCP rows.
    it "reads a server whose quoted name is not UTF-8 as its bytes, and writes the gem's beside it" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        latin1 = "[mcp_servers.\"caf\xE9\"]\ncommand = \"x\"\n".b
        File.binwrite(codex(dir), latin1)

        result = described_class.new(tools: [ :codex ], output_dir: dir, tool_mode: :mcp, standalone: true).call

        expect(result[:written]).to eq([ codex(dir) ])
        # Codex refuses a config that is not UTF-8, which the install says.
        expect(result[:notes][codex(dir)]).to eq("Codex CLI cannot read it: it is not UTF-8, which TOML is")
        expect(File.binread(codex(dir))).to start_with(latin1 + "\n[mcp_servers.rails-ai-context]\n")
        expect(described_class.named_entries(codex(dir), :codex).map { |entry| entry[:name] }).to eq(%w[rails-ai-context])
        described_class.remove(tools: [ :codex ], output_dir: dir)
        expect(File.binread(codex(dir))).to eq(latin1)
      end
    end
  end

  describe ".serving_config" do
    around do |example|
      Dir.mktmpdir do |dir|
        @dir = File.realpath(dir)
        example.run
      end
    end

    def entry(app_path)
      { "command" => "rails-ai-context", "args" => [ "serve", "--app-path", app_path ] }
    end

    it "is the app's own config first" do
      write_file(@dir, "work/a/.mcp.json", "{}")
      write_file(@dir, "work/.mcp.json", JSON.generate("mcpServers" => { "rails-ai-context-a" => entry("a") }))
      expect(described_class.serving_config(File.join(@dir, "work/a"), :claude)).to eq(File.join(@dir, "work/a/.mcp.json"))
    end

    it "is a workspace's one or two levels up whose entry names the app" do
      write_file(@dir, "work/.mcp.json", JSON.generate("mcpServers" => { "rails-ai-context-b" => entry("group/b") }))
      write_file(@dir, "work/.codex/config.toml", %([mcp_servers.rails-ai-context-a]\ncommand = "rails-ai-context"\nargs = ["serve", "--app-path", "a"]\n))
      write_file(@dir, "work/opencode.json", JSON.generate("mcp" => { "rails-ai-context-a" => { "type" => "local", "command" => [ "rails-ai-context", "serve", "--app-path=a" ] } }))

      expect(described_class.serving_config(File.join(@dir, "work/group/b"), :claude)).to eq(File.join(@dir, "work/.mcp.json"))
      expect(described_class.serving_config(File.join(@dir, "work/a"), :codex)).to eq(File.join(@dir, "work/.codex/config.toml"))
      expect(described_class.serving_config(File.join(@dir, "work/a"), :opencode)).to eq(File.join(@dir, "work/opencode.json"))
    end

    it "reads the tool's name for its folder as that folder" do
      write_file(@dir, "work/.cursor/mcp.json", JSON.generate("mcpServers" => {
        "rails-ai-context-b" => { "command" => "rails-ai-context", "args" => [ "serve", "--app-path", "${workspaceFolder}/group/b" ] }
      }))
      expect(described_class.serving_config(File.join(@dir, "work/group/b"), :cursor)).to eq(File.join(@dir, "work/.cursor/mcp.json"))
    end

    it "is nothing when the config above serves other apps, or is no object" do
      write_file(@dir, "work/.mcp.json", JSON.generate("mcpServers" => { "rails-ai-context-a" => entry("a") }))
      write_file(@dir, "work/.vscode/mcp.json", "[1, 2]")
      expect(described_class.serving_config(File.join(@dir, "work/b"), :claude)).to be_nil
      expect(described_class.serving_config(File.join(@dir, "work/a"), :copilot)).to be_nil
    end

    it "ignores a server the gem did not write" do
      write_file(@dir, "work/.mcp.json", JSON.generate("mcpServers" => { "mine" => entry("a") }))
      expect(described_class.serving_config(File.join(@dir, "work/a"), :claude)).to be_nil
    end
  end

  describe ".remove" do
    it "removes only rails-ai-context entry from JSON config, preserving others" do
      Dir.mktmpdir do |dir|
        content = {
          "mcpServers" => {
            "rails-ai-context" => { "command" => "bundle", "args" => [ "exec", "rails", "ai:serve" ] },
            "other-server" => { "command" => "node", "args" => [ "server.js" ] }
          }
        }
        File.write(File.join(dir, ".mcp.json"), JSON.pretty_generate(content))

        cleaned = described_class.remove(tools: [ :claude ], output_dir: dir)
        expect(cleaned.size).to eq(1)

        result = JSON.parse(File.read(File.join(dir, ".mcp.json")))
        expect(result["mcpServers"]).not_to have_key("rails-ai-context")
        expect(result["mcpServers"]).to have_key("other-server")
      end
    end

    it "deletes JSON file entirely when rails-ai-context is the only entry" do
      Dir.mktmpdir do |dir|
        described_class.new(tools: [ :claude ], output_dir: dir, tool_mode: :mcp).call

        described_class.remove(tools: [ :claude ], output_dir: dir)
        expect(File.exist?(File.join(dir, ".mcp.json"))).to be false
      end
    end

    it "removes rails-ai-context section from TOML, preserving others" do
      Dir.mktmpdir do |dir|
        codex_dir = File.join(dir, ".codex")
        FileUtils.mkdir_p(codex_dir)
        toml = <<~TOML
          [mcp_servers.rails-ai-context]
          command = "bundle"
          args = ["exec", "rails", "ai:serve"]

          [mcp_servers.other-tool]
          command = "node"
        TOML
        File.write(File.join(codex_dir, "config.toml"), toml)

        cleaned = described_class.remove(tools: [ :codex ], output_dir: dir)
        expect(cleaned.size).to eq(1)

        result = File.read(File.join(codex_dir, "config.toml"))
        expect(result).not_to include("rails-ai-context")
        expect(result).to include("[mcp_servers.other-tool]")
      end
    end

    # OpenCode writes its "$schema" into any config it loads without one, so a file holding only that has no config.
    it "deletes an opencode.json that holds nothing but OpenCode's $schema once the entry goes" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "opencode.json")
        File.write(path, %({\n  "$schema": "https://opencode.ai/config.json",\n  "mcp": {"rails-ai-context": {"type": "local", "command": ["rails-ai-context", "serve"]}}\n}\n))

        expect(described_class.remove(tools: [ :opencode ], output_dir: dir)).to eq([ path ])
        expect(File.exist?(path)).to be false
      end
    end

    it "keeps an opencode.json whose own keys remain beside the $schema" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "opencode.json")
        File.write(path, JSON.generate("$schema" => "https://opencode.ai/config.json", "theme" => "dark",
                                       "mcp" => { "rails-ai-context" => { "type" => "local", "command" => %w[rails-ai-context serve] } }))

        described_class.remove(tools: [ :opencode ], output_dir: dir)

        expect(JSON.parse(File.read(path))).to eq("$schema" => "https://opencode.ai/config.json", "theme" => "dark")
      end
    end

    # The write goes through SafeFile.atomic_write; a spy is the only way to
    # see the helper itself, so this pins the end state it guarantees.
    it "leaves no temp file behind and writes the trimmed config" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, ".mcp.json")
        content = {
          "mcpServers" => {
            "rails-ai-context" => { "command" => "rails-ai-context", "args" => %w[serve] },
            "other-server" => { "command" => "node" }
          }
        }
        File.write(path, JSON.pretty_generate(content))

        described_class.remove(tools: [ :claude ], output_dir: dir)

        expect(Dir.glob(File.join(dir, "*.tmp"), File::FNM_DOTMATCH)).to be_empty
        expect(JSON.parse(File.read(path))["mcpServers"].keys).to eq([ "other-server" ])
      end
    end

    # A workspace entry is one of ours too, and a dropped tool leaves none.
    # One that only shares the name - a hand-made HTTP entry - is its
    # maker's, and stays.
    it "removes every entry the gem wrote, workspace ones included" do
      Dir.mktmpdir do |dir|
        own = ->(app) { { "command" => "bundle", "args" => [ "exec", "rails-ai-context", "serve", "--app-path", app ] } }
        File.write(File.join(dir, ".mcp.json"), JSON.generate(
          "mcpServers" => { "rails-ai-context-a" => own.("a"), "rails-ai-context-b" => own.("b"),
                            "rails-ai-context-prod" => { "url" => "https://prod.example/mcp" },
                            "rails-ai-contextual" => {}, "other" => {} }
        ))
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.write(File.join(dir, ".codex/config.toml"), <<~TOML)
          [mcp_servers.rails-ai-context-a]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "a"]

          [mcp_servers.rails-ai-context-a.env]
          PATH = "/x"

          [mcp_servers.other]
          command = "node"

          [mcp_servers.rails-ai-context-b]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "b"]
        TOML

        cleaned = described_class.remove(tools: %i[claude codex], output_dir: dir)

        expect(cleaned.size).to eq(2)
        expect(JSON.parse(File.read(File.join(dir, ".mcp.json")))["mcpServers"].keys)
          .to eq(%w[rails-ai-context-prod rails-ai-contextual other])
        expect(File.read(File.join(dir, ".codex/config.toml"))).to eq(%([mcp_servers.other]\ncommand = "node"\n))
      end
    end

    # An entry is the gem's to take only by its name and a command form the gem writes, holding nothing the gem
    # never writes; every other one that runs the gem is the user's, and is reported as kept.
    it "takes only the entries the gem wrote, and reports the ones that run the gem and stay" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, ".mcp.json")
        File.write(path, JSON.generate("mcpServers" => {
                                         "rails-ai-context-a" => { "command" => "rails-ai-context", "args" => %w[serve --app-path a] },
                                         "rails-ai-context-gone" => { "command" => "rails-ai-context", "args" => %w[serve --app-path gone],
                                                                      "env" => { "RAILS_AI_CONTEXT_SERVER_NAME" => "gone" } },
                                         "my-api" => { "command" => "rails-ai-context", "args" => %w[serve --app-path a] },
                                         "rails-ai-context" => { "command" => "docker",
                                                                 "args" => %w[compose run --rm web bundle exec rails-ai-context serve] },
                                         "rails-ai-context-b" => { "command" => "bundle", "args" => %w[exec rails-ai-context serve --app-path b],
                                                                   "env" => { "BUNDLE_GEMFILE" => "b/Gemfile", "RAILS_ENV" => "test" } },
                                         "rails-ai-context-c" => { "command" => "rails-ai-context", "args" => %w[serve --app-path c], "cwd" => "c" },
                                         "other" => { "command" => "node" }
                                       }))
        reported = []

        cleaned = described_class.remove(tools: [ :claude ], output_dir: dir, report: ->(*args) { reported << args })

        expect(cleaned).to eq([ path ])
        expect(JSON.parse(File.read(path))["mcpServers"].keys).to eq(%w[my-api rails-ai-context rails-ai-context-b rails-ai-context-c other])
        expect(reported).to eq([ [ path, %w[rails-ai-context-a rails-ai-context-gone], {
                                 "my-api" => "its name is not one rails-ai-context writes",
                                 "rails-ai-context" => "its command is not one rails-ai-context writes",
                                 "rails-ai-context-b" => "it holds env.RAILS_ENV, which rails-ai-context never writes",
                                 "rails-ai-context-c" => "it holds cwd, which rails-ai-context never writes"
                               }, %w[my-api rails-ai-context rails-ai-context-b rails-ai-context-c] ] ])
      end
    end

    it "takes only the Codex tables the gem wrote, and reports the ones that run the gem and stay" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        path = File.join(dir, ".codex/config.toml")
        File.write(path, <<~TOML)
          [mcp_servers.rails-ai-context-a]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "a"]

          [mcp_servers.rails-ai-context-a.env]
          PATH = "/x"

          [mcp_servers.rails-ai-context]
          command = "docker"
          args = ["compose", "run", "web", "rails-ai-context", "serve"]

          [mcp_servers.rails-ai-context-b]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "b"]

          [mcp_servers.rails-ai-context-b.env]
          RAILS_ENV = "test"

          [mcp_servers.rails-ai-context-c]
          command = "rails-ai-context"
          args = ["serve", "--app-path", "c"]
          tool_timeout_sec = 30

          [mcp_servers.mine]
          command = "bundle"
          args = ["exec", "rails-ai-context", "serve"]
        TOML
        reported = []

        described_class.remove(tools: [ :codex ], output_dir: dir, report: ->(*args) { reported << args })

        expect(File.read(path)).not_to include("rails-ai-context-a]")
        expect(File.read(path)).to include("[mcp_servers.rails-ai-context]", "RAILS_ENV", "tool_timeout_sec", "[mcp_servers.mine]")
        expect(reported).to eq([ [ path, %w[rails-ai-context-a], {
                                 "rails-ai-context" => "its command is not one rails-ai-context writes",
                                 "rails-ai-context-b" => "it holds keys of its own, which rails-ai-context never writes",
                                 "rails-ai-context-c" => "it holds keys of its own, which rails-ai-context never writes",
                                 "mine" => "its name is not one rails-ai-context writes"
                               }, %w[rails-ai-context rails-ai-context-b rails-ai-context-c mine] ] ])
      end
    end

    it "reports a Codex config once, where it takes only an HTTP table" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        path = File.join(dir, ".codex/config.toml")
        File.write(path, %([mcp_servers.rails-ai-context]\nurl = "http://localhost:6029/mcp"\n\n) +
                         %([mcp_servers.rails-ai-context-x]\ncommand = "docker"\nargs = ["exec", "-i", "web", "rails-ai-context", "serve"]\n))
        reported = []

        described_class.remove(tools: [ :codex ], output_dir: dir, http_entries: true, report: ->(*args) { reported << args })

        expect(reported).to eq([ [ path, %w[rails-ai-context], { "rails-ai-context-x" => "its command is not one rails-ai-context writes" },
                                   %w[rails-ai-context-x] ] ])
      end
    end

    it "takes an HTTP table above a command table out of a Codex config and keeps the user's server below" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        path = File.join(dir, ".codex/config.toml")
        File.write(path, %([mcp_servers.rails-ai-context-http]\nurl = "http://localhost:6029/mcp"\n\n) +
                         %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n\n) +
                         %([mcp_servers.mine]\ncommand = "mine"\nargs = []\n))

        described_class.remove(tools: [ :codex ], output_dir: dir, http_entries: true)

        expect(File.read(path)).to eq(%([mcp_servers.mine]\ncommand = "mine"\nargs = []\n))
      end
    end

    it "reports the entries that stay where it cannot write the config back" do
      Dir.mktmpdir do |outside|
        Dir.mktmpdir do |dir|
          shared = File.join(outside, "shared.json")
          File.write(shared, JSON.generate("mcpServers" => {
                                             "rails-ai-context" => { "command" => "rails-ai-context", "args" => %w[serve] },
                                             "rails-ai-context-x" => { "command" => "docker", "args" => %w[exec -i web rails-ai-context serve] },
                                             "rails-ai-context-own" => { "command" => "./bin/own-mcp", "args" => %w[rails-ai-context] }
                                           }))
          File.symlink(shared, File.join(dir, ".mcp.json"))
          reported = []

          described_class.remove(tools: [ :claude ], output_dir: dir, warn: ->(*) { }, report: ->(*args) { reported << args })

          expect(reported).to eq([ [ File.join(dir, ".mcp.json"), [], { "rails-ai-context-x" => "its command is not one rails-ai-context writes" },
                                     %w[rails-ai-context-x] ] ])
        end
      end
    end

    it "leaves a config that holds comments as it is, and names the entries to remove" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".vscode"))
        commented = %({\n  // ours\n  "servers": { "rails-ai-context": { "command": "rails-ai-context", "args": ["serve"] } }\n}\n)
        File.write(File.join(dir, ".vscode/mcp.json"), commented)
        said = []

        cleaned = described_class.remove(tools: [ :copilot ], output_dir: dir, warn: ->(path, reason) { said << [ path, reason ] })

        expect(cleaned).to be_empty
        expect(File.read(File.join(dir, ".vscode/mcp.json"))).to eq(commented)
        expect(said).to contain_exactly([ File.join(dir, ".vscode/mcp.json"), a_string_including("so it is left as it is", "Remove rails-ai-context from it by hand") ])
      end
    end

    # Claude Code's JSON reader refuses comments, so its config holding one
    # is no config of the client's to clean.
    it "says a config its client reads as JSON cannot be read when it holds comments" do
      Dir.mktmpdir do |dir|
        commented = %({\n  // ours\n  "mcpServers": { "rails-ai-context": { "command": "rails-ai-context", "args": ["serve"] } }\n}\n)
        File.write(File.join(dir, ".mcp.json"), commented)
        said = []

        described_class.remove(tools: [ :claude ], output_dir: dir, warn: ->(path, reason) { said << [ path, reason ] })

        expect(File.read(File.join(dir, ".mcp.json"))).to eq(commented)
        expect(said).to contain_exactly([ File.join(dir, ".mcp.json"),
                                          "Claude Code cannot read it: it holds comments, which JSON does not allow, so it is " \
                                          "left as it is. Remove its rails-ai-context entries by hand" ])
      end
    end

    # Dropping a tool leaves a file it cannot read as it is, and says so
    # when the file names the gem.
    it "says why it leaves a config that does not parse, and only when it names the gem" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".vscode"))
        File.write(File.join(dir, ".vscode/mcp.json"), %({"servers": {"rails-ai-context": {"command": "rails-ai-context"}))
        File.write(File.join(dir, ".mcp.json"), %({"mcpServers": {"other": {}))
        said = []

        cleaned = described_class.remove(tools: %i[copilot claude], output_dir: dir, warn: ->(path, reason) { said << [ path, reason ] })

        expect(cleaned).to be_empty
        expect(said).to contain_exactly(
          [ File.join(dir, ".vscode/mcp.json"), a_string_including("does not parse as JSON", "Remove its rails-ai-context entries by hand") ]
        )
      end
    end

    # In bytes both ways: Windows' text mode would write each \r\n here as
    # \r\r\n, and read every \r\n back as \n.
    it "keeps a Codex config's Windows line endings" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        crlf =%(model = "o3"\r\n\r\n[mcp_servers.rails-ai-context]\r\ncommand = "rails-ai-context"\r\nargs = ["serve"]\r\n\r\n[mcp_servers.other]\r\ncommand = "node"\r\n)
        File.binwrite(File.join(dir, ".codex/config.toml"), crlf)

        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(File.binread(File.join(dir, ".codex/config.toml"))).to eq(%(model = "o3"\r\n\r\n[mcp_servers.other]\r\ncommand = "node"\r\n))
      end
    end

    it "keeps the blank lines inside a multi-line string of the user's" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        before = <<~TOML
          developer_instructions = """
          Rule one.



          Rule two.
          """
          notes = '''
          a


          b'''

          [mcp_servers.rails-ai-context]
          command = "bundle"
          args = ["exec", "rails-ai-context", "serve"]

          [mcp_servers.other]
          command = "other"
        TOML
        File.write(File.join(dir, ".codex/config.toml"), before)

        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(File.read(File.join(dir, ".codex/config.toml")))
          .to eq(before.sub(%([mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails-ai-context", "serve"]\n\n), ""))
      end
    end

    it "keeps the user's spacing around the gem's table, dropping only the one blank line the cut leaves" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.write(File.join(dir, ".codex/config.toml"), %(a = 1\n\n\n[mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n\n\n[other]\nb = 2\n))

        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(File.read(File.join(dir, ".codex/config.toml"))).to eq(%(a = 1\n\n\n\n[other]\nb = 2\n))
      end
    end

    it "drops the blank line under the gem's table when it starts the file" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, ".codex"))
        File.write(File.join(dir, ".codex/config.toml"), %([mcp_servers.rails-ai-context]\ncommand = "rails-ai-context"\nargs = ["serve"]\n\n\n[other]\nb = 2\n))

        described_class.remove(tools: [ :codex ], output_dir: dir)

        expect(File.read(File.join(dir, ".codex/config.toml"))).to eq(%(\n[other]\nb = 2\n))
      end
    end

    it "takes the gem's entry out of the file a link names, and keeps the link" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "shared.json"), JSON.generate("mcpServers" => { "rails-ai-context" => { "command" => "rails-ai-context", "args" => %w[serve] } }))
        File.symlink("shared.json", File.join(dir, ".mcp.json"))

        cleaned = described_class.remove(tools: [ :claude ], output_dir: dir)

        expect(cleaned).to eq([ File.join(dir, ".mcp.json") ])
        expect(File.symlink?(File.join(dir, ".mcp.json"))).to be(true)
        expect(JSON.parse(File.read(File.join(dir, "shared.json")))).to eq({})
      end
    end

    it "deletes nothing outside the app, through a linked file or a linked directory, and says why" do
      Dir.mktmpdir do |outside|
        Dir.mktmpdir do |dir|
          shared = File.join(outside, "shared.json")
          File.write(shared, JSON.generate("mcpServers" => { "rails-ai-context" => { "command" => "rails-ai-context", "args" => %w[serve] } }))
          File.symlink(shared, File.join(dir, ".mcp.json"))
          FileUtils.mkdir_p(File.join(outside, "codex"))
          toml = %([mcp_servers.rails-ai-context]\ncommand = "bundle"\nargs = ["exec", "rails-ai-context", "serve"]\n)
          File.write(File.join(outside, "codex/config.toml"), toml)
          File.symlink(File.join(outside, "codex"), File.join(dir, ".codex"))
          said = []

          cleaned = described_class.remove(tools: %i[claude codex], output_dir: dir, warn: ->(path, reason) { said << [ path, reason ] })

          expect(cleaned).to be_empty
          expect(File.read(shared)).to include("rails-ai-context")
          expect(File.read(File.join(outside, "codex/config.toml"))).to eq(toml)
          expect(File.symlink?(File.join(dir, ".mcp.json"))).to be(true)
          expect(said.map(&:first)).to contain_exactly(File.join(dir, ".mcp.json"), File.join(dir, ".codex/config.toml"))
          expect(said.map(&:last)).to all(include("symlink"))
        end
      end
    end

    it "returns empty array when file does not exist" do
      Dir.mktmpdir do |dir|
        cleaned = described_class.remove(tools: [ :claude ], output_dir: dir)
        expect(cleaned).to be_empty
      end
    end
  end
end
