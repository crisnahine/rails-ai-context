# frozen_string_literal: true

require "spec_helper"

# GUIDE.md keeps a second options table beside docs/CONFIGURATION.md. Its
# query_allowed_columns row left out that the list also overrides
# query_redacted_columns, and its sample initializer (and CONFIGURATION.md's)
# registered custom_tools by bare constant, which CUSTOM_TOOLS.md says aborts
# boot for a class under app/. Pin both to the code.
RSpec.describe "option references in the docs" do
  root = File.expand_path("../../..", __dir__)
  read = ->(page) { File.read(File.join(root, page)) }

  it "says in both tables that query_allowed_columns overrides query_redacted_columns" do
    %w[docs/GUIDE.md docs/CONFIGURATION.md].each do |page|
      row = read.call(page).lines.find { |line| line.start_with?("| `query_allowed_columns`") }
      expect(row).to include("`query_redacted_columns`"), "#{page}: #{row}"
    end
  end

  it "releases a name listed in both query_allowed_columns and query_redacted_columns" do
    config = RailsAiContext::Configuration.new
    config.query_redacted_columns = %w[internal_notes]
    config.query_allowed_columns = %w[internal_notes]

    expect(RailsAiContext::SecretColumns.new(config: config).secret?("internal_notes")).to be(false)
  end

  it "registers custom_tools by class name string in every page" do
    pages = Dir[File.join(root, "docs/*.md")].map { |path| path.delete_prefix("#{root}/") } + %w[README.md]
    bare = pages.select { |page| read.call(page).match?(/custom_tools\s*=\s*\[\s*[A-Z]/) }

    expect(bare).to be_empty
  end
end
