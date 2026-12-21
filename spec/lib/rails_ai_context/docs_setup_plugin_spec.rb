# frozen_string_literal: true

require "spec_helper"

# SETUP.md's plugin section keeps the steps and links to the pages that hold the rest.
RSpec.describe "the As a plugin section of SETUP.md" do
  docs = File.expand_path("../../../docs", __dir__)
  section = File.read(File.join(docs, "SETUP.md"))[/^### As a plugin\n.*?(?=^### )/m]

  def heading_ids(text)
    seen = Hash.new(0)
    text.gsub(/^```.*?^```/m, "").scan(/^#+ (.+)$/).flatten.map do |heading|
      id = heading.strip.gsub(/[`*]/, "").downcase.gsub(/[^a-z0-9 _-]/, "").tr(" ", "-")
      count = seen[id]
      seen[id] += 1
      count.zero? ? id : "#{id}-#{count}"
    end
  end

  it "stays short enough to read as setup steps" do
    expect(section.split.size).to be < 900

    bullets = section.scan(/^- \*\*.*?(?=^- \*\*|\z)/m)
    expect(bullets.size).to be > 5
    bullets.each do |bullet|
      expect(bullet.lines.count { |line| line.strip != "" }).to be <= 10, bullet.lines.first
    end
  end

  it "leaves the failed-start skip to TROUBLESHOOTING.md" do
    pages = Dir[File.join(docs, "*.md")].select { |path| File.read(path).include?("about 15 minutes") }

    expect(pages.map { |path| File.basename(path) }).to eq([ "TROUBLESHOOTING.md" ])
  end

  it "links to headings the other pages have" do
    links = section.scan(/\]\(([A-Z_]+\.md)#([^)]+)\)/)
    expect(links.map(&:first)).to include("GUIDE.md", "TROUBLESHOOTING.md")

    links.each do |page, id|
      expect(heading_ids(File.read(File.join(docs, page)))).to include(id), "#{page}##{id}"
    end
  end
end
