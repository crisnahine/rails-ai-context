# frozen_string_literal: true

require "spec_helper"
require "rails/generators"
require "generators/rails_ai_context/install/install_generator"

# Live reload only notifies clients; max_search_results counts emitted lines.
RSpec.describe "live reload and search cap wording" do
  root = File.expand_path("../../..", __dir__)
  copies = {
    "the install template" => -> { RailsAiContext::Generators::InstallGenerator::CONFIG_SECTIONS.values.join("\n") },
    "Configuration" => -> { File.read(File.join(root, "lib/rails_ai_context/configuration.rb")) },
    "GUIDE.md" => -> { File.read(File.join(root, "docs/GUIDE.md")) },
    "ARCHITECTURE.md" => -> { File.read(File.join(root, "docs/ARCHITECTURE.md")) },
    "CONTRIBUTING.md" => -> { File.read(File.join(root, "CONTRIBUTING.md")) }
  }

  copies.each do |name, read|
    describe name do
      let(:text) { read.call.gsub(/\s+/, " ") }

      it "does not say live reload drops the tool caches" do
        expect(text).not_to match(/invalidates? (MCP tool )?caches|cache invalidation/i)
      end

      it "does not count max_search_results in results" do
        expect(text).not_to match(/max search results per call/i)
      end
    end
  end

  it "tells the initializer's reader that answers follow edits without live reload" do
    section = RailsAiContext::Generators::InstallGenerator::CONFIG_SECTIONS["MCP Server"]
    expect(section).to include("Answers follow edits either way")
  end
end
