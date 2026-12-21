# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::PolicyBlockListener do
  def holds(condition, env: "test")
    source = "config.content_security_policy { |p| p.default_src :self } #{condition}\n"
    RailsAiContext::Introspectors::SourceIntrospector.walk_source(source, { policy: -> { described_class.new(names: [ :content_security_policy ], env: env) } })[:policy]
                                                       .map { |block| block.slice(:holds, :condition) }
  end

  {
    "if Rails.env.test?" => true,
    "if ::Rails.env.production?" => false,
    "if Rails.env.staging?" => false,
    "unless Rails.env.test?" => false,
    "if Rails.env.to_sym == :test" => true,
    "if Rails.env == :test" => false,
    "if Rails.env != \"test\"" => false,
    "if %i[test].include?(Rails.env)" => false,
    "if Rails.env.test? || ENV[\"X\"]" => true,
    "if Rails.env.production? && ENV[\"X\"]" => false
  }.each do |condition, expected|
    it "reads `#{condition}` in test as #{expected}" do
      expect(holds(condition)).to eq([ { holds: expected } ])
    end
  end

  it "reads local? the way the running Rails defines it" do
    expected = ActiveSupport::EnvironmentInquirer.public_method_defined?(:local?)
    expect(holds("if Rails.env.local?")).to eq([ { holds: expected } ])
  end

  it "names a condition it cannot read instead of deciding it" do
    expect(holds("if ENV[\"CSP\"]")).to eq([ { holds: nil, condition: "if ENV[\"CSP\"]" } ])
    expect(holds("if Rails.env.empty?")).to eq([ { holds: nil, condition: "if Rails.env.empty?" } ])
    expect(holds("if Rails.env.test? && ENV[\"X\"]")).to eq([ { holds: nil, condition: "if Rails.env.test? && ENV[\"X\"]" } ])
  end
end
