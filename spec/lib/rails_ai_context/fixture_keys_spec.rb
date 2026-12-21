# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::FixtureKeys do
  it "reads an ordinary top-level key as a fixture name" do
    expect(described_class.name?("admin")).to be(true)
    expect(described_class.name?(:one)).to be(true)
  end

  # ActiveRecord drops both, so `users(:DEFAULTS)` raises "No fixture named".
  it "does not read the DEFAULTS anchor or the _fixture key as one" do
    expect(described_class.name?("DEFAULTS")).to be(false)
    expect(described_class.name?("_fixture")).to be(false)
  end

  # ActiveRecord drops only the exact _fixture key, so `users(:_admin)` loads.
  it "reads another key that starts with an underscore as a fixture name, as parse does" do
    expect(described_class.name?("_admin")).to be(true)
    expect(described_class.parse("_admin:\n  name: a\n").keys).to eq(%w[_admin])
  end

  # Rails renders ERB first, so `row_<%= i %>` loads as row_0, row_1 and so on.
  it "does not read a label ERB computes as a fixture name" do
    expect(described_class.name?("row_#{RailsAiContext::ConfigYaml::ERB_OUTPUT}")).to be(false)
    expect(described_class.name?("erb_value_one")).to be(true)
  end

  describe ".parse" do
    it "parses one content once, so every reader of a file shares the parse" do
      content = "shared_once:\n  title: A\n"
      first = described_class.parse(content)

      expect(YAML).not_to receive(:safe_load)
      expect(described_class.parse(content.dup)).to equal(first)
      expect(first).to be_frozen
    end

    it "reads a file whose first line is an ERB tag, as Rails renders ERB before YAML" do
      parsed = described_class.parse(<<~YAML)
        <% password_digest = BCrypt::Password.create("password") %>

        one:
          email_address: one@example.com
          password_digest: <%= password_digest %>
      YAML

      expect(parsed).to eq("one" => { "email_address" => "one@example.com", "password_digest" => "#{RailsAiContext::ConfigYaml::ERB_OUTPUT}_1_" })
    end

    it "keeps the digits the file writes right after an output tag" do
      parsed = described_class.parse("one:\n  amount_cents: <%= dollars %>00\n  ip: 10.0.0.<%= n %>5\n")

      shown = parsed["one"].transform_values { |value| RailsAiContext::ConfigYaml.shown(value) }
      expect(shown).to eq("amount_cents" => "<%= ... %>00", "ip" => "10.0.0.<%= ... %>5")
    end

    it "drops an output tag alone on its line, which writes lines it cannot see" do
      parsed = described_class.parse("one:\n  name: a\n<%= extra_fixtures %>\ntwo:\n  name: b\n")

      expect(parsed.keys).to eq(%w[one two])
    end

    it "follows the DEFAULTS alias and drops the anchor, _fixture and the labels it ignores" do
      parsed = described_class.parse(<<~YAML)
        DEFAULTS: &DEFAULTS
          name: Default
        _fixture:
          model_class: Post
          ignore: base
        base:
          title: Base
        alice:
          <<: *DEFAULTS
          email: alice@example.com
      YAML

      expect(parsed).to eq("alice" => { "name" => "Default", "email" => "alice@example.com" })
    end

    it "takes an ignore list" do
      expect(described_class.parse("_fixture:\n  ignore: [a, b]\na: {x: 1}\nb: {x: 2}\nc: {x: 3}\n").keys).to eq(%w[c])
    end

    it "answers nil for a file it cannot read as fixtures, and an empty hash for an empty one" do
      expect(described_class.parse("one: [unclosed\n")).to be_nil
      expect(described_class.parse("- a\n- b\n")).to be_nil
      expect(described_class.parse("")).to eq({})
      expect(described_class.parse("# only a comment\n")).to eq({})
    end
  end
end
