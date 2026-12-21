# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::FactsFormatter do
  let(:text) { described_class.render(IntrospectedFixture.context, full_json: "Run `x` for the JSON.") }

  it "renders the key dependencies from the gems the introspector emits" do
    expect(text).to include("## Key Dependencies")
    expect(text).to include("- devise (auth)")
  end

  it "renders the tables and associations the fixture declares" do
    expect(text).to include("## Tables")
    expect(text).to include("## Associations")
  end

  # rake's ai:inspect prints a text summary, so a footer naming it as the
  # full JSON sent the reader to the wrong command.
  it "closes with the caller's line for the full JSON" do
    expect(text).to end_with("---\nRun `x` for the JSON.")
  end

  it "lists a second database's tables beside the primary's, named by database" do
    columns = { columns: [ { name: "id" }, { name: "name" } ] }
    context = {
      app_name: "Blog",
      schema: {
        tables: { "posts" => columns, "comments" => columns },
        secondary_databases: { "animals" => { tables: { "dogs" => columns } } }
      }
    }

    out = described_class.render(context, full_json: "")

    expect(out).to include("## Tables (3)\n- posts (2 cols, 0 indexes, 0 FKs)\n- comments (2 cols, 0 indexes, 0 FKs)\n" \
      "- dogs (animals; 2 cols, 0 indexes, 0 FKs)\n")
  end

  # Read as a symbol, a computed name names an association no model declares.
  it "marks a computed association name instead of printing it as a symbol" do
    context = { models: { "Ticket" => { associations: [
      { type: "belongs_to", name: "user" },
      { type: "belongs_to", name: "owner_name", computed_name: true },
      { type: "has_one", name: ':"#{name.underscore}_search_data"', computed_name: true }
    ] } } }

    out = described_class.render(context, full_json: "")

    expect(out).to include("- Ticket: belongs_to :user, `owner_name` (computed) | " \
      "has_one `:\"\#{name.underscore}_search_data\"` (computed)\n")
  end

  # A booted app whose Application class sits at the top level has no module name.
  it "titles the facts Rails App when the context names no app" do
    expect(described_class.render({ app_name: nil }, full_json: "")).to start_with("# Rails App - Schema Facts\n")
  end

  # rails_get_conventions and the context files word an architecture key, so
  # the facts word it the same way.
  it "words each architecture key the way rails_get_conventions does" do
    out = described_class.render({ conventions: { architecture: %w[api_only hotwire custom_thing] } }, full_json: "")

    expect(out).to include("## Architecture\n- API-only mode (no views/assets)\n- Hotwire (Turbo + Stimulus)\n- Custom thing\n")
  end

  it "names a command each surface has for the full JSON" do
    rake = File.read(File.expand_path("../../../lib/rails_ai_context/tasks/rails_ai_context.rake", __dir__))
    binary = File.read(File.expand_path("../../../exe/rails-ai-context", __dir__))

    expect(rake).to include("Run `rails ai:context:json` for the full introspection as JSON, in .ai-context.json.")
    # Named as the run was typed: bundle exec, --app-path.
    expect(binary).to include("Run `\#{own_command('inspect')}` for the full introspection as JSON.")
  end
end
