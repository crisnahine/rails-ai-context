# frozen_string_literal: true

require "spec_helper"
require "yaml"

# The real-server specs skip without their URL, and the full suite sets none, so a
# spec that no URL-setting CI step names never runs anywhere and stays green.
RSpec.describe "the real database server specs in CI" do
  let(:root) { File.expand_path("../../..", __dir__) }

  def url_steps
    ci = YAML.safe_load_file(File.join(root, ".github/workflows/ci.yml"), aliases: true)
    ci["jobs"].values.flat_map { |job|
      (job["steps"] || []).filter_map { |step|
        env = (job["env"] || {}).merge(step["env"] || {})
        urls = env.keys.grep(/\ARAC_TEST_\w+_URL\z/)
        [ urls, step["run"].to_s.split ] if urls.any?
      }
    }
  end

  it "runs every spec that reads a server URL in a CI step that sets that URL" do
    steps = url_steps
    missing = Dir[File.join(root, "spec/**/*_spec.rb")].sort.flat_map { |path|
      file = path.delete_prefix("#{root}/")
      File.read(path).scan(/RAC_TEST_\w+_URL/).uniq.reject { |url|
        steps.any? { |urls, words| urls.include?(url) && words.include?(file) }
      }.map { |url| "#{file} (#{url})" }
    }

    expect(missing).to be_empty
  end
end
