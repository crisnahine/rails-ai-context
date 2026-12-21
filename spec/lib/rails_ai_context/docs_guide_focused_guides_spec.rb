# frozen_string_literal: true

require "spec_helper"

# The list of docs pages is kept by hand in README.md, docs/index.md and the
# "Focused guides" table of GUIDE.md. GUIDE's copy had left out
# Compatibility, so a reader starting from the single-file guide never saw the
# supported-versions matrix. Every page the gem ships is linked from it.
RSpec.describe "the Focused guides table in GUIDE.md" do
  docs = File.expand_path("../../../docs", __dir__)

  def focused_guides(docs)
    guide = File.read(File.join(docs, "GUIDE.md"))
    guide[/^## Focused guides\n(.*?)^---$/m, 1].scan(/\]\(([A-Z_]+\.md)\)/).flatten
  end

  it "links every docs page but itself, the home page and the release notes for maintainers" do
    pages = Dir[File.join(docs, "*.md")].map { |path| File.basename(path) } - %w[GUIDE.md index.md RELEASING.md]

    expect(focused_guides(docs)).to match_array(pages)
  end
end
