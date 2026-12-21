# frozen_string_literal: true

require "spec_helper"

# docs/CONFIGURATION.md gave the sensitive_patterns default as 34 patterns
# after the list in Configuration#initialize had grown to 37. A reader who
# swaps in their own list checks it against this count, so pin it to the code.
RSpec.describe "docs/CONFIGURATION.md defaults" do
  let(:text) { File.read(File.expand_path("../../../docs/CONFIGURATION.md", __dir__)) }

  it "gives the sensitive_patterns count the code ships" do
    count = text[/\| `sensitive_patterns` \| Array \| (\d+) patterns \|/, 1]

    expect(count).not_to be_nil
    expect(count.to_i).to eq(RailsAiContext::Configuration.new.sensitive_patterns.size)
  end
end
