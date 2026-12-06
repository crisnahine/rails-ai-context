# frozen_string_literal: true

module RailsAiContext
  # What a claim of absence could not read. A suffix rather than a predicate,
  # so a "not found" keeps its finding and only its wording weakens.
  module NegativeClaim
    module_function

    # @param names [Array<String>] what was not read
    # @param why [String] what that may mean for the claim
    # @return [String] ", but A, B are not read here (why)", or "" when nothing went unread
    def clause(names, why, count: names.size)
      return "" if names.empty?

      ", but #{names.join(', ')} #{count == 1 ? 'is' : 'are'} not read here (#{why})"
    end

    # @param record [Hash] a model record from ModelIntrospector
    # @return [Array<String>] each class-body call no reader expanded, as "`monetize` (line 2)"
    def macros(record)
      Array(record && record[:macros_unread]).map do |call|
        "`#{call[:name]}` (#{call[:file] ? "#{call[:file]}:#{call[:line]}" : "line #{call[:line]}"})"
      end
    end
  end
end
