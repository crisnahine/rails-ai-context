# frozen_string_literal: true

require "spec_helper"

# GUIDE.md called every tool idempotent while six declared idempotent_hint:
# false, so a reader of the guide was told the opposite of what an MCP client
# reads from the same server. The guide now names the tools that are not.
RSpec.describe "the tool annotations GUIDE.md states" do
  let(:guide) { File.read(File.expand_path("../../../docs/GUIDE.md", __dir__)) }
  let(:paragraph) { guide.lines.find { |line| line.start_with?("Every tool is **read-only**") } }

  it "names exactly the tools that are not idempotent" do
    not_idempotent = RailsAiContext::Server.builtin_tools
      .reject { |tool| tool.annotations_value.idempotent_hint }
      .map(&:tool_name)

    expect(paragraph).not_to be_nil
    expect(paragraph.scan(/`(rails_\w+)`/).flatten.sort).to eq(not_idempotent.sort)
  end

  it "calls read-only only what every tool declares" do
    expect(RailsAiContext::Server.builtin_tools.map { |tool| tool.annotations_value.read_only_hint }.uniq).to eq([ true ])
  end
end
