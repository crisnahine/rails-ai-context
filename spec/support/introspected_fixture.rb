# frozen_string_literal: true

# One introspected context for the whole suite, built from the static
# fixture app instead of hand-typed hashes - a spec reading it cannot
# encode a payload shape production never produces, which is how the dead
# engines and turbo keys stayed green for months. It runs the real
# Introspector rather than a copy of its loop, so the passes that run after
# the introspectors (route narrowing, the schema adapter, warnings,
# redaction) reach the specs too.
module IntrospectedFixture
  ROOT = File.expand_path("../fixtures/static_app", __dir__)

  def self.context
    @context ||= begin
      config = RailsAiContext.configuration
      tier, introspectors = RailsAiContext.tier, config.introspectors
      RailsAiContext.tier = :static
      config.introspectors = RailsAiContext::Introspector::INTROSPECTOR_MAP.keys
      RailsAiContext::Introspector.new(RailsAiContext::StaticApp.new(ROOT)).call.freeze
    ensure
      RailsAiContext.tier = tier
      config.introspectors = introspectors
    end
  end
end
