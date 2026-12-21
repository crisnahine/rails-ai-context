# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Serializers::CopilotInstructionsSerializer do
  let(:context) do
    serializer_context(
      schema: { adapter: "postgresql", total_tables: 5 },
      routes: { total_routes: 30 },
      models: { "User" => { associations: [ { type: "has_many", name: "posts" } ], validations: [] } },
      controllers: { controllers: { "UsersController" => { actions: %w[index show] } } }
    )
  end

  # With root files off, the overview and the guide live here; otherwise
  # copilot-instructions.md states them.
  before { allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false) }

  it "writes only the scoped files beside a copilot-instructions.md" do
    allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(true)
    Dir.mktmpdir do |dir|
      written = described_class.new(context).call(dir)[:written].map { |f| File.basename(f) }

      expect(written).to eq(%w[rails-models.instructions.md rails-controllers.instructions.md])
    end
  end

  it "generates .github/instructions/*.instructions.md with applyTo" do
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].size).to eq(4)

      models_file = File.read(File.join(dir, ".github", "instructions", "rails-models.instructions.md"))
      expect(models_file).to include("applyTo:")
      expect(models_file).to include("app/models/**/*.rb")
      expect(models_file).to include("User")

      ctrl_file = File.read(File.join(dir, ".github", "instructions", "rails-controllers.instructions.md"))
      expect(ctrl_file).to include("applyTo:")
      expect(ctrl_file).to include("app/controllers/**/*.rb")
      expect(ctrl_file).to include("UsersController")

      tools_file = File.read(File.join(dir, ".github", "instructions", "rails-mcp-tools.instructions.md"))
      expect(tools_file).to include("applyTo:")
      expect(tools_file).to include("Tools (#{RailsAiContext::Server.exposed_tools.size})")
      expect(tools_file).to include("rails_get_schema")
      expect(tools_file).to include('detail:"summary"')
    end
  end

  it "names every gem category, not the first six" do
    categories = %w[auth background_jobs testing api search storage admin]
    context[:gems] = {
      notable_gems: categories.map { |cat| { name: "#{cat}_gem", category: cat } }
    }
    Dir.mktmpdir do |dir|
      described_class.new(context).call(dir)
      content = File.read(File.join(dir, ".github", "instructions", "rails-context.instructions.md"))
      categories.each { |cat| expect(content).to include("- Gems, #{cat}: #{cat}_gem") }
    end
  end

  it "skips models file when no models" do
    context[:models] = {}
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].size).to eq(3) # context + controllers + mcp-tools
    end
  end

  it "skips controllers file when no controllers" do
    context[:controllers] = { controllers: {} }
    Dir.mktmpdir do |dir|
      result = described_class.new(context).call(dir)
      expect(result[:written].size).to eq(3) # context + models + mcp-tools
    end
  end

  it "skips unchanged files" do
    Dir.mktmpdir do |dir|
      first = described_class.new(context).call(dir)
      second = described_class.new(context).call(dir)
      expect(second[:written]).to be_empty
      expect(second[:skipped].size).to eq(first[:written].size)
    end
  end

  it "names the files it did not generate and why" do
    Dir.mktmpdir do |dir|
      empty = context.merge(models: {}, controllers: { controllers: {} })
      result = described_class.new(empty).call(dir)
      instructions = File.join(dir, ".github", "instructions")

      expect(result[:not_applicable]).to eq(
        File.join(instructions, "rails-models.instructions.md") => "no models",
        File.join(instructions, "rails-controllers.instructions.md") => "no controllers"
      )
    end
  end
end
