# frozen_string_literal: true

require "spec_helper"

# GUIDE.md's cherry-pick examples added turbo and auth on top of :standard,
# which already holds both. introspectors is a plain list, so a copied example
# ran each of them twice and doctor counted introspectors that never ran apart.
RSpec.describe "cherry-pick examples in GUIDE.md" do
  lines = File.readlines(File.expand_path("../../../docs/GUIDE.md", __dir__))

  # The preset a `+=` line builds on: one set at most three lines above it,
  # unless an "# Or ..." comment between them starts another way.
  base = lambda do |index|
    lines[[ index - 3, 0 ].max...index].reverse_each do |before|
      return nil if before.match?(/^\s*#\s*Or\b/)

      preset = before[/^\s*#?\s*config\.preset = :(\w+)/, 1]
      return preset.to_sym if preset
    end
    nil
  end

  picks = lines.each_with_index.filter_map do |line, index|
    added = line[/^\s*#?\s*config\.introspectors \+= %i\[([^\]]*)\]/, 1]
    preset = added && base.call(index)
    [ index + 1, preset, added.split.map(&:to_sym) ] if preset
  end

  it "finds the examples it checks" do
    expect(picks.map { |_, preset, _| preset }).to include(:standard)
  end

  picks.each do |number, preset, added|
    it "line #{number} adds only introspectors that :#{preset} leaves out" do
      expect(added & RailsAiContext::Configuration::PRESETS.fetch(preset)).to be_empty
    end
  end
end
