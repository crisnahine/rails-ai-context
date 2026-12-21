# frozen_string_literal: true

require "spec_helper"
require "rake"
require "tmpdir"

RSpec.describe "the ai:inspect summary" do
  let(:context) do
    {
      app_name: "Blog",
      rails_version: "8.1.0",
      ruby_version: "3.4.0",
      routes: {
        total_routes: 31,
        by_controller: {
          "posts" => [
            { verb: "GET", path: "/posts", action: "index" },
            { verb: "GET", path: "/posts/:id", action: "show" }
          ],
          "rails/conductor/inbound_emails" => [
            { verb: "GET", path: "/conductor", action: "index" }
          ]
        }
      }
    }
  end

  before { allow(RailsAiContext).to receive(:introspect).and_return(context) }

  # `ai:inspect` and the generated context files describe the same app. A count
  # qualified on one surface and bare on the other reads as two different
  # numbers for the same question.
  it "qualifies the route total the way the generated context files do" do
    expect(invoke_rake_task("ai:inspect"))
      .to include("Routes: 2 app routes across 1 routed controller (31 total incl. framework)")
  end

  # The models section is a Hash keyed by model name, or an { error: } Hash.
  context "when the app has models" do
    before { context[:models] = { "Post" => { table_name: "posts" }, "User" => { table_name: "users" } } }

    it "counts the models by name" do
      expect(invoke_rake_task("ai:inspect")).to include("Models: 2")
    end
  end

  context "when the app has architecture conventions" do
    before { context[:conventions] = { architecture: %w[api_only hotwire] } }

    it "words each key the way rails_get_conventions does" do
      expect(invoke_rake_task("ai:inspect")).to include("Architecture: API-only mode (no views/assets), Hotwire (Turbo + Stimulus)\n")
    end
  end

  # The Codex row named .codex/config.toml beside rails ai:context:codex,
  # which never writes it: only the install writes an MCP config.
  it "pairs each command with the files that command writes" do
    rows = invoke_rake_task("ai:inspect").lines.grep(/rails ai:context:/)

    expect(rows.grep(/Codex CLI/).first).to match(%r{Codex CLI\s+AGENTS\.md \+ app/models/AGENTS\.md \+ app/controllers/AGENTS\.md\s+rails ai:context:codex})
    expect(rows.join).not_to match(/mcp\.json|config\.toml|opencode\.json/)
  end

  # A failed introspector leaves { error: } under its key. Counting inside
  # that hash printed "Jobs: 0" as if the app had none.
  context "when the jobs introspector failed" do
    let(:context) do
      {
        app_name: "Blog", rails_version: "8.1.0", ruby_version: "3.4.0",
        jobs: { error: "boom" },
        _warnings: [ { introspector: "jobs", error: "boom" } ]
      }
    end

    it "names the failed section instead of counting zero jobs" do
      output = invoke_rake_task("ai:inspect")

      expect(output).not_to include("Jobs: 0")
      expect(output).not_to include("Mailers: 0")
      expect(output).to include("jobs skipped: boom")
    end
  end

  context "when a collector failed inside a section" do
    let(:context) do
      {
        app_name: "Blog", rails_version: "8.1.0", ruby_version: "3.4.0",
        _warnings: [ { introspector: "turbo", collector: "extract_turbo_frames", error: "boom" } ]
      }
    end

    it "says the section is partial and names the collector" do
      expect(invoke_rake_task("ai:inspect")).to include("turbo partial: extract_turbo_frames failed: boom")
    end
  end

  # The summary line states both versions at once. Answering one with a
  # refusal and the other with the interpreter running the task reads as a
  # fact about the app it is not.
  context "when the app declares no Ruby version" do
    around do |example|
      RailsAiContext.tier = :static
      example.run
    ensure
      RailsAiContext.tier = :runtime
    end

    it "prints the refusal rather than the running interpreter" do
      Dir.mktmpdir do |dir|
        static_context = RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(dir)).call
        allow(RailsAiContext).to receive(:introspect).and_return(static_context)

        output = invoke_rake_task("ai:inspect")

        expect(output).to include("Ruby [UNAVAILABLE: app declares none]")
        expect(output).not_to include("Ruby #{RUBY_VERSION}")
      end
    end
  end
end
