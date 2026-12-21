# frozen_string_literal: true

require "spec_helper"

# GUIDE.md is one file of about 1,900 lines, read through its table of
# contents. The contents had left out "Live Reload (MCP)", so a reader never
# learned the server picks up edits. Every top-level section is in it, linked
# by the anchor GitHub gives the heading.
RSpec.describe "the table of contents in GUIDE.md" do
  guide = File.read(File.expand_path("../../../docs/GUIDE.md", __dir__))

  def anchor(heading)
    "#" + heading.downcase.gsub(/[^a-z0-9 -]/, "").tr(" ", "-")
  end

  it "links every section that follows it" do
    contents, body = guide.split(/^## Table of Contents\n/, 2).last.split(/^---$/, 2)
    sections = body.scan(/^## (.+)$/).flatten

    expect(contents.scan(/\]\((#[^)]+)\)/).flatten).to eq(sections.map { |heading| anchor(heading) })
  end
end
