# frozen_string_literal: true

require "spec_helper"

# The folders watch and live reload listen to were written out by hand in
# CLI.md, FAQ.md and twice in GUIDE.md, and the copies drifted: GUIDE.md named
# none of the folders a reader's files sit in (bin/, .github/workflows/), so a
# reader of it thought an edit there went unseen. CLI.md holds the one list,
# the others link to it, and the list follows the Fingerprinter's globs.
RSpec.describe "the watched folders in the docs" do
  def doc(name)
    File.read(File.expand_path("../../../docs/#{name}", __dir__))
  end

  let(:watch_section) { doc("CLI.md")[/^### `watch`\n.*?(?=^### )/m] }
  let(:fingerprinter) { RailsAiContext::Fingerprinter }

  it "names in CLI.md each top-level folder the Fingerprinter watches" do
    fingerprinter::WATCHED_DIRS.map { |dir| dir.split("/").first }.uniq.each do |dir|
      expect(watch_section).to include("`#{dir}/`"), dir
    end
  end

  it "names in CLI.md each folder outside those that holds a file a reader reads" do
    scope = fingerprinter::WATCHED_DIRS
    dirs = fingerprinter::WATCHED_FILES.map { |glob| File.dirname(glob).delete_prefix("{") }.uniq
                                       .reject { |dir| dir == "." || dir.include?("mise") || dir.start_with?(".config") }
                                       .reject { |dir| scope.any? { |other| dir == other || dir.start_with?("#{other}/") } }
    expect(dirs).not_to be_empty
    dirs.each { |dir| expect(watch_section).to include("`#{dir}/"), dir }
  end

  it "keeps no second copy of the list in GUIDE.md or FAQ.md" do
    %w[GUIDE.md FAQ.md].each do |name|
      expect(doc(name)).not_to include("`rakelib/`, `test/`"), name
      expect(doc(name)).to include("(CLI.md#watch)"), name
    end
  end
end
