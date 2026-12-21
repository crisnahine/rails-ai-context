# frozen_string_literal: true

require "spec_helper"
require "rails/generators"
require "generators/rails_ai_context/install/install_generator"

RSpec.describe RailsAiContext::Install::AiTool do
  describe ".all" do
    it "lists the five supported tools in prompt order" do
      expect(described_class.all.map(&:key)).to eq(%i[claude cursor copilot opencode codex])
    end

    it "numbers them from one" do
      expect(described_class.all.map(&:number)).to eq(%w[1 2 3 4 5])
    end
  end

  describe ".find" do
    it "finds by key" do
      expect(described_class.find(:cursor).name).to eq("Cursor")
    end

    it "finds by string key" do
      expect(described_class.find("cursor").key).to eq(:cursor)
    end

    it "returns nil for a key it does not know" do
      expect(described_class.find(:emacs)).to be_nil
    end
  end

  # Golden: these are what the generator and the exe printed and cleaned up
  # before the tables moved here. Byte for byte, or the swap is not safe.
  describe "identity, against what the tables held" do
    GOLDEN = {
      claude: {
        name: "Claude Code",
        files: "CLAUDE.md + .claude/rules/",
        context_paths: %w[CLAUDE.md .claude/rules],
        mcp_config: { path: ".mcp.json", root_key: "mcpServers", format: :mcp_json, client: "Claude Code", jsonc: false },
        legacy_paths: [ ".claude/rules/rails-ui-patterns.md", ".claude/rules/rails-accessibility.md" ]
      },
      cursor: {
        name: "Cursor",
        files: "AGENTS.md + .cursor/rules/",
        context_paths: %w[AGENTS.md .cursor/rules],
        mcp_config: { path: ".cursor/mcp.json", root_key: "mcpServers", format: :mcp_json, legacy_folder_variable: "${workspaceFolder}",
                      client: "Cursor", jsonc: false, launcher: true },
        legacy_paths: [ ".cursor/rules/rails-ui-patterns.mdc" ]
      },
      copilot: {
        name: "GitHub Copilot",
        files: ".github/copilot-instructions.md + .github/instructions/",
        context_paths: %w[.github/copilot-instructions.md .github/instructions],
        mcp_config: { path: ".vscode/mcp.json", root_key: "servers", format: :vscode_json, folder_variable: "${workspaceFolder}",
                      client: "VS Code", jsonc: true },
        legacy_paths: [ ".github/instructions/rails-ui-patterns.instructions.md" ]
      },
      opencode: {
        name: "OpenCode",
        files: "AGENTS.md + app/models/AGENTS.md + app/controllers/AGENTS.md",
        context_paths: %w[AGENTS.md app/models/AGENTS.md app/controllers/AGENTS.md],
        mcp_config: { path: "opencode.json", root_key: "mcp", format: :opencode_json, client: "OpenCode", jsonc: true,
                      env_key: "environment", schema: "https://opencode.ai/config.json" },
        legacy_paths: []
      },
      codex: {
        name: "Codex CLI",
        files: "AGENTS.md + app/models/AGENTS.md + app/controllers/AGENTS.md",
        context_paths: %w[AGENTS.md app/models/AGENTS.md app/controllers/AGENTS.md],
        mcp_config: { path: ".codex/config.toml", root_key: nil, format: :codex_toml, client: "Codex CLI" },
        legacy_paths: []
      }
    }.freeze

    GOLDEN.each do |key, expected|
      describe key do
        let(:tool) { RailsAiContext::Install::AiTool.find(key) }

        it "keeps its name" do
          expect(tool.name).to eq(expected[:name])
        end

        it "keeps the files line the prompt printed" do
          expect(tool.files).to eq(expected[:files])
        end

        it "keeps the context files cleanup removes" do
          expect(tool.context_paths).to eq(expected[:context_paths])
        end

        it "keeps its MCP config shape" do
          expect(tool.mcp_config).to eq(expected[:mcp_config])
        end

        it "keeps its legacy leftovers" do
          expect(tool.legacy_paths).to eq(expected[:legacy_paths])
        end
      end
    end
  end

  # The tables that used to live in four places are now views onto this one.
  # The golden values above are the pin; these only prove the wiring.
  describe "the views its consumers read" do
    it "feeds the install program's menu" do
      surface = Class.new do
        attr_reader :lines
        def initialize = @lines = []
        def say(text = "", _level = :plain) = @lines << text
        def ask(_prompt) = "a"
      end.new

      RailsAiContext::Install::Program.select_ai_tools(surface)
      menu = surface.lines.join("\n")
      RailsAiContext::Install::AiTool.all.each do |tool|
        expect(menu).to include("#{tool.number}. #{tool.name.ljust(16)} -> #{tool.files}")
      end
    end

    it "feeds the MCP config table" do
      expect(RailsAiContext::McpConfigGenerator::TOOL_CONFIGS)
        .to eq(described_class.mcp_configs_by_key)
    end

    # VS Code reads .vscode/mcp.json; Copilot CLI reads .github/mcp.json and never VS Code's file.
    it "gives GitHub Copilot a config per client family, and expands a tool to its configs' keys" do
      expect(described_class.find(:copilot).mcp_configs.keys).to eq(%i[copilot copilot_cli])
      expect(described_class.mcp_configs_by_key[:copilot_cli]).to include(path: ".github/mcp.json", root_key: "mcpServers", entry_defaults: { "tools" => [ "*" ] })
      expect(described_class.mcp_config_keys(%i[copilot codex])).to eq(%i[copilot copilot_cli codex])
      expect(described_class.mcp_config_keys(%i[copilot_cli])).to eq(%i[copilot_cli])
    end

    it "feeds the legacy cleanup list" do
      expect(RailsAiContext::LegacyCleanup::LEGACY_FILES).to eq(described_class.legacy_files)
    end

    # A CLI-mode summary listed `.codex/config.toml` for Codex CLI although
    # CLI mode writes no MCP config.
    it "labels a tool's files without its MCP config where none is written" do
      described_class.all.each do |tool|
        expect(tool.files.split(" + ")).not_to include(*tool.mcp_config_paths)
      end
    end

    it "names every context file a tool writes in its line" do
      described_class.all.each do |tool|
        expect(tool.files.split(" + ").map { |path| path.delete_suffix("/") }).to eq(tool.context_paths)
      end
    end
  end
end
