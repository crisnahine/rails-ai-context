# frozen_string_literal: true

require "spec_helper"

# The rake tasks come from the Engine, which a standalone install never loads
# into the app (engine.rb registers them with `rake_tasks`), so `rails ai:doctor`
# is an unrecognized command there. The standalone page has to send its reader
# to the binary's own command instead.
RSpec.describe "docs/STANDALONE.md commands" do
  let(:doc) { File.read(File.expand_path("../../../docs/STANDALONE.md", __dir__)) }

  it "sends a standalone reader to the binary's doctor, not the rake task" do
    expect(doc).not_to include("`rails ai:doctor`")
    expect(doc).to include("`rails-ai-context doctor` warns")
  end
end
