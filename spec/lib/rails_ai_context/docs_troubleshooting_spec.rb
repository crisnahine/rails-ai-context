# frozen_string_literal: true

require "spec_helper"

# GUIDE.md's fix for context files that are too large was to set
# context_mode = :compact, which is already the default: a user who followed it
# changed nothing. A remedy that sets an option has to set it away from its default.
RSpec.describe "the troubleshooting remedies in GUIDE.md" do
  let(:section) do
    File.read(File.expand_path("../../../docs/GUIDE.md", __dir__))[/^### Context files are too large\n.*?(?=^### )/m]
  end

  it "sets each option it names to something other than its default" do
    settings = section.scan(/^config\.(\w+) = (.+)$/)
    expect(settings).not_to be_empty

    defaults = RailsAiContext::Configuration.new
    settings.each do |name, value|
      expect(defaults.public_send(name).inspect).not_to eq(value.strip), name
    end
  end
end
