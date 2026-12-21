# frozen_string_literal: true

require "spec_helper"

# The FAQ calls standalone an equal path, then answered regenerate, watch and
# doctor with rake tasks only. Rake tasks load through the Railtie, so a
# standalone user who copied them got "Don't know how to build task".
# Every answer that names a rake task names the standalone command too.
RSpec.describe "docs/FAQ.md for standalone users" do
  text = File.read(File.expand_path("../../../docs/FAQ.md", __dir__))
  answers = text.split(/^### /).drop(1).map { |part| part.split("\n", 2) }

  answers.select { |_heading, body| body.to_s.match?(/\brails ai:/) }.each do |heading, body|
    it "gives the standalone command beside the rake task in \"#{heading}\"" do
      body.scan(/\brails ai:(\w+)/).flatten.uniq.each do |task|
        expect(body).to match(/\brails-ai-context #{task}\b/), "#{heading}: rails ai:#{task} has no rails-ai-context #{task}"
      end
    end
  end
end
