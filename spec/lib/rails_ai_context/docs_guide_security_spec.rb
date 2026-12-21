# frozen_string_literal: true

require "spec_helper"

# GUIDE.md's Security section names the gem's network calls and how to turn the version check off.
RSpec.describe "the Security section of GUIDE.md" do
  let(:section) do
    File.read(File.expand_path("../../../docs/GUIDE.md", __dir__))[/^## Security\n.*?(?=^## )/m]
  end

  it "names the network calls the gem makes and how to turn the version check off" do
    expect(section).not_to match(/no outbound network/i)
    expect(section).to include("rails_search_docs")
    expect(section).to include("fetch: true")
    expect(section).to include("rubygems.org")
    expect(section).to include(RailsAiContext::UpdateCheck::OPT_OUT_ENV)
  end
end
