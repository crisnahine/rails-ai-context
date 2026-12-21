# frozen_string_literal: true

require "spec_helper"

# A listener row says what the listener reads; the routes walk rules sit in
# their own section, which the two routes rows link to.
RSpec.describe "the listener tables in INTROSPECTORS.md" do
  let(:doc) { File.read(File.expand_path("../../../docs/INTROSPECTORS.md", __dir__)) }
  let(:rows) { doc.scan(/^\| (\w+Listener) \|(.*)$/) }

  it "keeps each row a summary" do
    expect(rows.size).to be > 40
    expect(rows.select { |_, cell| cell.split.size > 300 }.map(&:first)).to eq([])
  end

  it "links the routes listeners' rows to the routes walk rules, which keep a paragraph for each" do
    rules = doc[/^### Routes walk rules\n.*?(?=^### )/m]
    expect(rules).not_to be_nil

    %w[RoutesDslListener MountListener].each do |name|
      expect(rows.assoc(name).last).to include("](#routes-walk-rules)"), name
      expect(rules).to include("#{name} "), name
    end
  end
end
