# frozen_string_literal: true

require "spec_helper"

# docs/CONFIGURATION.md's Full config and a GUIDE.md comment registered a
# custom tool by bare constant. A class under app/ is not autoloadable while
# initializers run, so a copied example aborted boot with NameError. Every
# example must pass the class name as a string, as CUSTOM_TOOLS.md says.
RSpec.describe "custom_tools examples in the docs" do
  root = File.expand_path("../../../", __dir__)
  pages = Dir[File.join(root, "docs", "*.md")] + [ File.join(root, "README.md") ]

  pages.each do |path|
    it "names each custom tool as a string in #{File.basename(path)}" do
      File.readlines(path).each_with_index do |line, i|
        list = line[/config\.custom_tools\s*=\s*\[([^\]]*)\]/, 1]
        next if list.nil? || list.strip.empty?

        list.split(",").map(&:strip).each do |entry|
          expect(entry).to match(/\A["'][^"']+["']\z/), "#{File.basename(path)}:#{i + 1} passes #{entry} as a bare constant"
        end
      end
    end
  end
end
