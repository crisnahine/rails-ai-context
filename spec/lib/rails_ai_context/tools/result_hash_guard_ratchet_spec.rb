# frozen_string_literal: true

require "spec_helper"

# The introspector result stays a plain hash this program, so every tool
# still hand-rolls "is this a usable section or an error hash?". A typed
# result object is staged behind the section-fetch seam, not built here.
# Until then this count only goes down: adding another hand-rolled guard is
# a red build, and the number drops as tools move onto the shared seam.
RSpec.describe "Hand-rolled result-hash guards" do
  # Across all of lib, not just the tools: the serializers and the facts
  # formatter ask the same question about the same hashes, and pinning only
  # the tools left the rest free to grow. The ceiling is the count lib holds
  # now: lower it in the same change that moves a guard onto the seam.
  CEILING = 20

  # The receiver may be indexed (`models[name][:error]`) and the error asked
  # for with key? as well as [], so a guard written either way is counted.
  GUARD = /\.is_a\?\(Hash\)\s*&&\s*!\s*[\w.]+(?:\[[^\]]*\])*(?:\[:error\]|\.key\?\(:error\))|unless\s+\w+\.is_a\?\(Hash\)\s*&&\s*!/

  it "does not grow" do
    lib_root = File.expand_path("../../../../../lib", __FILE__)

    # SectionFetch is where the check is supposed to live.
    owner = File.join(lib_root, "rails_ai_context", "tools", "section_fetch.rb")

    counts = (Dir.glob(File.join(lib_root, "**", "*.rb")) - [ owner ]).to_h { |file|
      hits = File.readlines(file).reject { |l| l.strip.start_with?("#") }.count { |l| l.match?(GUARD) }
      # Keyed by path: lib has more than one base.rb.
      [ file.delete_prefix("#{lib_root}/"), hits ]
    }.reject { |_, n| n.zero? }

    total = counts.values.sum

    expect(total).to be <= CEILING,
      "Hand-rolled result-hash guards rose to #{total} (ceiling #{CEILING}). " \
      "Route the new section read through the shared seam instead.\n" \
      "#{counts.sort_by { |_, n| -n }.map { |f, n| "  #{f}: #{n}" }.join("\n")}"
  end
end
