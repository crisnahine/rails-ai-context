# frozen_string_literal: true

require "spec_helper"

# CUSTOM_TOOLS.md's "Using BaseTool features" promised caching and pagination
# but its example subclassed MCP::Tool and called no BaseTool helper at all.
# Run the example as written, so it has to use them and has to work.
RSpec.describe "docs/CUSTOM_TOOLS.md BaseTool example" do
  let(:example_code) do
    text = File.read(File.expand_path("../../../docs/CUSTOM_TOOLS.md", __dir__))
    section = text[/^## Using BaseTool features\n(.*?)^## /m, 1]
    section[/```ruby\n(.*?)```/m, 1]
  end

  after { Object.send(:remove_const, :RailsListModelNames) if Object.const_defined?(:RailsListModelNames) }

  it "pages the cached model names through BaseTool" do
    expect(example_code).to include("BaseTool", "cached_context", "paginate")

    Object.class_eval(example_code, "docs/CUSTOM_TOOLS.md")
    text = RailsListModelNames.call(limit: 2).content.first[:text]
    names = RailsAiContext::Tools::BaseTool.cached_context[:models].keys.sort

    expect(text.lines.first(2).map(&:strip)).to eq(names.first(2))
    expect(text).to include("Use offset:2 for next page")
  end
end
