# frozen_string_literal: true

require "spec_helper"

RSpec.describe "RailsAiContext.debug_fail" do
  let(:error) { RuntimeError.new("boom") }

  around do |example|
    previous = ENV["DEBUG"]
    example.run
    previous.nil? ? ENV.delete("DEBUG") : ENV["DEBUG"] = previous
  end

  def with_debug(value)
    value.nil? ? ENV.delete("DEBUG") : ENV["DEBUG"] = value
    captured = StringIO.new
    original = $stderr
    $stderr = captured
    yield
    captured.string
  ensure
    $stderr = original
  end

  it "returns the fallback" do
    ENV.delete("DEBUG")
    expect(RailsAiContext.debug_fail(error, [], label: "thing")).to eq([])
  end

  it "returns falsey fallbacks rather than skipping past them" do
    ENV.delete("DEBUG")
    expect(RailsAiContext.debug_fail(error, false, label: "thing")).to be(false)
    expect(RailsAiContext.debug_fail(error, 0, label: "thing")).to eq(0)
    expect(RailsAiContext.debug_fail(error, label: "thing")).to be_nil
  end

  it "writes nothing without DEBUG" do
    output = with_debug(nil) { RailsAiContext.debug_fail(error, [], label: "thing") }
    expect(output).to eq("")
  end

  it "writes the label and the error message to stderr under DEBUG" do
    output = with_debug("1") { RailsAiContext.debug_fail(error, [], label: "detect_form_builders") }
    expect(output).to eq("[rails-ai-context] detect_form_builders failed: boom\n")
  end

  describe "inside collecting_failures" do
    it "records each failure by its label and keeps the first error" do
      ENV.delete("DEBUG")
      value, failures = RailsAiContext.collecting_failures do
        RailsAiContext.debug_fail(error, [], label: "extract_turbo_frames")
        RailsAiContext.debug_fail(RuntimeError.new("again"), [], label: "extract_turbo_frames")
        RailsAiContext.debug_fail(RuntimeError.new("other"), nil, label: "detect_morph_meta")
        :answered
      end

      expect(value).to eq(:answered)
      expect(failures).to eq([ { collector: "extract_turbo_frames", error: "boom" }, { collector: "detect_morph_meta", error: "other" } ])
    end

    it "records nothing for a rescue that loses nothing" do
      ENV.delete("DEBUG")
      _, failures = RailsAiContext.collecting_failures { RailsAiContext.debug_fail(error, label: "eager_load_dir app/models", missing: false) }

      expect(failures).to eq([])
    end

    it "records nothing outside the block, and a nested run does not leak into the outer one" do
      ENV.delete("DEBUG")
      RailsAiContext.debug_fail(error, [], label: "before")
      _, outer = RailsAiContext.collecting_failures do
        _, inner = RailsAiContext.collecting_failures { RailsAiContext.debug_fail(error, [], label: "inner") }
        expect(inner).to eq([ { collector: "inner", error: "boom" } ])
        RailsAiContext.debug_fail(error, [], label: "outer")
      end

      expect(outer).to eq([ { collector: "outer", error: "boom" } ])
      expect(Thread.current[RailsAiContext::COLLECTOR_FAILURES]).to be_nil
    end
  end

  it "still returns the fallback under DEBUG" do
    result = nil
    with_debug("1") { result = RailsAiContext.debug_fail(error, { a: 1 }, label: "thing") }
    expect(result).to eq({ a: 1 })
  end
end
