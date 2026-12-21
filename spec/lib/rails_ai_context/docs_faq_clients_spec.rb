# frozen_string_literal: true

require "spec_helper"

# The FAQ answered "Which AI tools are supported?" with the five tools the
# install writes a config for, and its Windsurf answer never said how to
# connect Windsurf, so a user of any other client read that it was not
# supported. README, SETUP and CLI give such clients `mcp-entry`.
RSpec.describe "docs/FAQ.md on MCP clients" do
  let(:text) { File.read(File.expand_path("../../../docs/FAQ.md", __dir__)) }

  def answer(heading)
    text[/^### #{Regexp.escape(heading)}\n(.*?)(?=^#)/m, 1]
  end

  it "points other clients at mcp-entry where it names the supported tools" do
    expect(answer("Which AI tools are supported?")).to include("rails-ai-context mcp-entry")
  end

  it "says how to connect the client its Windsurf heading names" do
    expect(answer("...Copilot Workspace / Cursor Composer / Windsurf?")).to include("rails-ai-context mcp-entry")
  end
end
