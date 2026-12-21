# frozen_string_literal: true

require "spec_helper"

# GUIDE.md had Claude Desktop users hand-write a `bundle exec` entry with a
# `cwd` key, while SETUP.md says that client starts servers from its own
# folder with its own PATH and sends them to `mcp-entry`. The guide now sends
# them there too.
RSpec.describe "the Claude Desktop setup in GUIDE.md" do
  let(:guide) { File.read(File.expand_path("../../../docs/GUIDE.md", __dir__)) }
  let(:section) { guide[/^### Claude Desktop\n.*?(?=^### )/m] }

  it "prints the entry with mcp-entry rather than a hand-written command" do
    expect(section).not_to be_nil
    expect(section).to include("rails-ai-context mcp-entry")
    expect(section).not_to include("\"cwd\"")
    expect(section).not_to include("\"command\": \"bundle\"")
  end
end
