# frozen_string_literal: true

require "spec_helper"

RSpec.describe "introspection warnings over MCP" do
  let(:warned_context) do
    base = RailsAiContext::Tools::Onboard.cached_context
    base.merge(_warnings: [ { introspector: "schema", error: "db down" } ])
  end

  it "onboard appends a partial-context note when introspection produced warnings" do
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(warned_context)
    response = RailsAiContext::Tools::Onboard.call(detail: "summary")
    expect(response.content.first[:text]).to include("Partial context")
    expect(response.content.first[:text]).to include("schema")
  end

  it "get_context appends the same note" do
    allow(RailsAiContext::Tools::GetContext).to receive(:cached_context).and_return(warned_context)
    response = RailsAiContext::Tools::GetContext.call(model: "Post")
    expect(response.content.first[:text]).to include("Partial context")
  end

  it "names a collector that failed inside a section apart from a section that failed" do
    context = warned_context.merge(_warnings: [ { introspector: "schema", error: "db down" }, { introspector: "turbo", collector: "extract_turbo_frames", error: "boom" } ])
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(context)

    text = RailsAiContext::Tools::Onboard.call(detail: "summary").content.first[:text]

    expect(text).to include("_Partial context: introspection failed for schema. Data from those sections is missing, not empty._")
    expect(text).to include("_Partial sections: extract_turbo_frames failed in turbo (boom). What those parts read is missing, not empty._")
  end

  it "names a collector failure once when a composed section reads it, at the end of the whole answer" do
    context = warned_context.merge(_warnings: [ { introspector: "models", collector: "model_callbacks", error: "boom" },
                                                { introspector: "turbo", collector: "extract_turbo_frames", error: "bang" } ])
    allow(RailsAiContext::Tools::BaseTool).to receive(:cached_context).and_return(context)

    text = RailsAiContext::Tools::GetContext.call(model: "Post").content.first[:text]

    expect(text.scan("model_callbacks failed").size).to eq(1), text
    expect(text).to include("_Partial answer: model_callbacks failed in the models section (boom). What it reads is missing here, not empty._")
    expect(text[text.index("_Partial answer")..]).not_to match(/^#+ /)
    expect(text).to include("_Partial sections: extract_turbo_frames failed in turbo (bang). What those parts read is missing, not empty._")
  end

  it "names a collector failure of a config section once, whether the section is asked for or composed" do
    context = warned_context.merge(_warnings: [ { introspector: "conventions", collector: "conv_part", error: "xboom" } ])
    allow(RailsAiContext::Tools::BaseTool).to receive(:cached_context).and_return(context)

    asked = RailsAiContext::Tools::GetConfig.call(section: "conventions").content.first[:text]
    composed = RailsAiContext::Tools::GetContext.call(model: "Post", include: [ "conventions" ]).content.first[:text]

    expect(asked.scan("conv_part failed").size).to eq(1), asked
    expect(composed.scan("conv_part failed").size).to eq(1), composed
  end

  it "keeps a composed section's note out of the next call" do
    context = warned_context.merge(_warnings: [ { introspector: "models", collector: "model_callbacks", error: "boom" } ])
    allow(RailsAiContext::Tools::BaseTool).to receive(:cached_context).and_return(context)
    RailsAiContext::Tools::GetContext.call(model: "Post")

    expect(RailsAiContext::Tools::GetRoutes.call.content.first[:text]).not_to include("model_callbacks")
  end

  it "emits nothing when there are no warnings" do
    clean_context = RailsAiContext::Tools::Onboard.cached_context.dup
    clean_context.delete(:_warnings)
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(clean_context)
    response = RailsAiContext::Tools::Onboard.call(detail: "summary")
    expect(response.content.first[:text]).not_to include("Partial context")
  end

  it "keeps the note after the response is truncated" do
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(warned_context)
    allow(RailsAiContext.configuration).to receive(:max_tool_response_chars).and_return(200)

    response = RailsAiContext::Tools::Onboard.call(detail: "full")
    text = response.content.first[:text]

    expect(text).to include("Response truncated")
    expect(text).to include("Partial context")
  end

  it "records the get_context call itself exactly once, even when a warnings note is appended" do
    allow(RailsAiContext::Tools::GetContext).to receive(:cached_context).and_return(warned_context)
    RailsAiContext::Tools::BaseTool.session_reset!

    RailsAiContext::Tools::GetContext.call(model: "Post")

    get_context_entries = RailsAiContext::Tools::BaseTool.session_queries.select { |q| q[:tool] == "rails_get_context" }
    expect(get_context_entries.size).to eq(1)
    expect(get_context_entries.first[:call_count]).to eq(1)
  end
end
