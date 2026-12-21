# frozen_string_literal: true

require "spec_helper"

# docs/STANDALONE.md and docs/TROUBLESHOOTING.md each carried their own copy
# of the standalone troubleshooting entries, and the two drifted: each held
# checks the other lacked. One page answers, the other links to it.
RSpec.describe "standalone troubleshooting in the docs" do
  def doc(page)
    File.read(File.expand_path("../../../docs/#{page}", __dir__))
  end

  it "answers each standalone trouble on the troubleshooting page only" do
    standalone = doc("STANDALONE.md")
    troubleshooting = doc("TROUBLESHOOTING.md")

    expect(standalone).not_to include('### "YAML config not loading"')
    expect(standalone).not_to include("GemNotFound\" on")
    expect(standalone).to include("TROUBLESHOOTING.md#standalone-mode-issues")
    expect(troubleshooting).to include("## Standalone mode issues")
    expect(troubleshooting).to include('### "YAML config not loading"')
  end
end
