# frozen_string_literal: true

require "spec_helper"

# The full list of what redaction filters sat inside the rails_search_code
# entry of docs/TOOLS.md, though it governs every tool that shows source or
# logs, and docs/SECURITY.md's Redaction section neither held it nor linked
# to it. It lives in the security doc now, and the tools link there.
RSpec.describe "redaction rules in the docs" do
  def doc(page)
    File.read(File.expand_path("../../../docs/#{page}", __dir__))
  end

  def anchors(text)
    text.scan(/^#+ (.+)$/).flatten.map { |title| title.downcase.gsub(/[^\p{L}\p{N} _-]/, "").tr(" ", "-") }
  end

  it "states the rules once, in the security doc, and the tools reference links to them" do
    security = doc("SECURITY.md")
    tools = doc("TOOLS.md")
    rule = "Redaction treats a value under a secret-named key as a secret"

    expect(security.scan(rule).size).to eq(1)
    expect(tools).not_to include(rule)
    expect(tools).to include("SECURITY.md#what-reads-as-a-secret")
  end

  it "links from the tools reference only to security headings that exist" do
    linked = doc("TOOLS.md").scan(/SECURITY\.md#([\w-]+)/).flatten.uniq

    expect(linked - anchors(doc("SECURITY.md"))).to be_empty
  end
end
