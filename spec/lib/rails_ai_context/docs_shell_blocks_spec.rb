# frozen_string_literal: true

require "spec_helper"
require "open3"

# RECIPES.md put MCP calls (`rails_get_schema(table: "users")`) in ```bash
# fences, so a reader who pasted one into a terminal got a syntax error. A
# block marked bash is one a person may paste into a shell: it has to parse.
RSpec.describe "the shell blocks in the docs" do
  root = File.expand_path("../../..", __dir__)

  Dir[File.join(root, "{README.md,docs/*.md}")].sort.each do |path|
    File.read(path).scan(/^```bash\n(.*?)^```/m).flatten.each do |block|
      it "#{File.basename(path)}: `#{block.lines.first.strip}` parses as shell" do
        _, status = Open3.capture2e("bash", "-n", stdin_data: block)

        expect(status).to be_success
      end
    end
  end
end
