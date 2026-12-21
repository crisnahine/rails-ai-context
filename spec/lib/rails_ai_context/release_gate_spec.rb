# frozen_string_literal: true

require "spec_helper"
require "yaml"

# CI and the release share one matrix, so this pins the seams: the callers, the input,
# and what the release-only steps run.
RSpec.describe "the release workflow" do
  let(:matrix_path) { "./.github/workflows/unit-matrix.yml" }

  def workflow(name)
    YAML.safe_load_file(File.expand_path("../../../.github/workflows/#{name}", __dir__), aliases: true)
  end

  def matrix_steps
    workflow("unit-matrix.yml")["jobs"]["test"]["steps"]
  end

  # The steps the release gate turns on. A `!` in the condition is the CI-only
  # path, which must not count as coverage of what a publish runs.
  def release_only_script
    matrix_steps.select { |step|
      condition = step["if"].to_s
      condition.include?("inputs.release_gate") && !condition.include?("!inputs.release_gate")
    }.map { |step| step["run"].to_s }.join("\n")
  end

  # release.yml grants itself contents: write and id-token: write for the
  # publish. A called workflow that states nothing inherits them on every
  # test leg, Linux and the macOS and Windows ones, which run third-party gem code.
  it "runs every unit matrix job with no more than read access" do
    jobs = workflow("unit-matrix.yml")["jobs"]

    expect(jobs.transform_values { |job| job["permissions"] }).to eq(jobs.keys.to_h { |name| [ name, { "contents" => "read" } ] })
  end

  it "installs ripgrep before the steps that run the specs" do
    ripgrep = matrix_steps.index { |step| step["name"].to_s.match?(/ripgrep/i) }
    first_run = matrix_steps.index { |step| step["name"].to_s.match?(/run specs/i) }

    expect(ripgrep).not_to be_nil
    expect(ripgrep).to be < first_run
  end

  it "runs the same unit matrix the per-commit CI runs" do
    expect(workflow("release.yml")["jobs"]["test"]["uses"]).to eq(matrix_path)
    expect(workflow("ci.yml")["jobs"]["test"]["uses"]).to eq(matrix_path)
  end

  it "asks the release gate for the orderings a publish needs" do
    expect(workflow("release.yml")["jobs"]["test"]["with"]).to eq("release_gate" => true)
  end

  it "publishes only after the unit matrix and the e2e gate" do
    expect(workflow("release.yml")["jobs"]["publish"]["needs"]).to contain_exactly("test", "e2e-gate")
  end

  # 27377 is kept because it caught a real cross-example cache leak that a
  # random seed had waved through on the same commit.
  it "runs the three fixed seeds and defined order on the release path" do
    script = release_only_script

    expect(script).to include("1 27377 90210")
    expect(script).to include("--seed")
    expect(script).to include("--order defined")
  end

  # CI covers this in its own lint job, which the release does not have.
  it "runs RuboCop on the release path, on a leg the matrix keeps" do
    rubocop = matrix_steps.find { |step| step["run"].to_s.include?("rubocop --parallel") }
    ruby, rails = rubocop["if"].to_s.scan(/matrix\.(?:ruby|rails) == '([\d.]+)'/).flatten
    matrix = workflow("unit-matrix.yml")["jobs"]["test"]["strategy"]["matrix"]

    expect(release_only_script).to include("rubocop --parallel")
    expect(matrix["ruby"]).to include(ruby)
    expect(matrix["rails"]).to include(rails)
    expect(matrix["exclude"]).not_to include("ruby" => ruby, "rails" => rails)
  end

  # The MCP registry lists the release's mcpb, so the release packs it from the
  # mcpb folder a PR can review, never from a file an older release holds.
  it "packs the mcpb from the mcpb folder, stamped and validated before the upload" do
    script = workflow("release.yml")["jobs"]["publish"]["steps"].map { |step| step["run"].to_s }.join("\n")
    stamp = script.index("mcpb/manifest.json")
    validate = script.index("validate mcpb/manifest.json")
    pack = script.index("pack mcpb rails-ai-context-mcp.mcpb")
    upload = script.index("upload \"$TAG\" rails-ai-context-mcp.mcpb")

    expect(script).not_to include("gh release download")
    expect([ stamp, validate, pack, upload ]).to all(be_an(Integer))
    expect([ stamp, validate, pack, upload ]).to eq([ stamp, validate, pack, upload ].sort)
  end

  # Without this step every CI leg would install ripgrep, run no examples and pass.
  it "runs the specs on the per-commit path" do
    ci_only = matrix_steps.select { |step| step["if"].to_s.include?("!inputs.release_gate") }

    expect(ci_only.map { |step| step["run"].to_s }).to include("bundle exec rspec")
  end

  # The macOS and Windows legs are a job of their own, so the checks above,
  # which read the test job, say nothing about them.
  it "runs the specs on the macOS and Windows legs, on both paths" do
    steps = workflow("unit-matrix.yml")["jobs"]["os"]["steps"]
    ci_only, release_only = steps.select { |step| step["if"].to_s.include?("inputs.release_gate") }
      .partition { |step| step["if"].to_s.include?("!inputs.release_gate") }
      .map { |group| group.map { |step| step["run"].to_s } }

    expect(ci_only).to include(a_string_starting_with("bundle exec rspec"))
    expect(release_only).to include(a_string_starting_with("bundle exec rspec"))
  end
end
