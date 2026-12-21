# frozen_string_literal: true

require "spec_helper"

# docs/SECURITY.md's one configuration example assigned sensitive_patterns
# with `=`, which swaps the default list for the four patterns it named, so
# a reader who copied it to add one file had config/database.yml and the
# credentials served again. Run every line the docs show for the list.
RSpec.describe "sensitive_patterns examples in the docs" do
  docs = Dir[File.expand_path("../../../docs/*.md", __dir__)]
  examples = docs.flat_map do |path|
    File.readlines(path).filter_map do |line|
      code = line.chomp[/\A\s*(?:#\s*)?(config\.sensitive_patterns\s*(?:=|\+=|<<).*)\z/, 1]
      [ File.basename(path), code.strip ] if code
    end
  end

  it "finds the examples it checks" do
    expect(examples.map(&:first)).to include("SECURITY.md")
  end

  examples.each do |page, code|
    it "keeps the default patterns after #{page}'s `#{code}`" do
      defaults = RailsAiContext::Configuration.new.sensitive_patterns
      RailsAiContext.configuration = RailsAiContext::Configuration.new
      RailsAiContext.configure { |config| config.instance_eval(code.sub(/\Aconfig\./, "self.")) }

      expect(RailsAiContext.configuration.sensitive_patterns).to include(*defaults)
      expect(RailsAiContext::SafePath.sensitive?("config/database.yml")).to be(true)
    ensure
      RailsAiContext.configuration = RailsAiContext::Configuration.new
    end
  end
end
