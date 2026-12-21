# frozen_string_literal: true

module RailsAiContext
  module Tools
    # Asking for an introspection section and answering honestly when it is
    # unusable are one operation. A tool names the section and what to call
    # it; everything that could make the answer dishonest - the section was
    # never introspected, the introspector raised, the data source was
    # absent, the tier cannot serve it - is handled here, and the block only
    # ever sees real data. An API-only app is the block's to name, through
    # api_only_note, when its listing comes back empty.
    module SectionFetch
      PARTIAL_SECTIONS = :rails_ai_context_partial_sections

      # Whether a section can be rendered at all: a hash carrying :error (the
      # introspector raised) or :unavailable (the data source was absent) is
      # not empty data, it is no data. Every surface asks here.
      def self.usable?(data)
        data.is_a?(Hash) && !data[:error] && !data[:unavailable]
      end

      # @param unusable_message [String] the answer when the section was never
      #   introspected. An introspector that raised is still reported as
      #   "<subject> failed: <error>": telling the user to enable an
      #   introspector that is enabled and broken sends them the wrong way.
      # @return the block's value, or a text response explaining why not.
      def fetch_section(key, subject: nil, remedy: nil, unusable_message: nil)
        if (refusal = static_refusal_for(key))
          return refusal
        end

        data = cached_context[key]
        unless data.is_a?(Hash) && !data[:error]
          if (note = unavailable_note(data))
            return text_response(note)
          end

          return text_response(unusable_message) if unusable_message && !data.is_a?(Hash)

          # Anything that is not a hash is not a section this tool can read,
          # and asking it for `[:error]` raises - which SafeCall would then
          # report as the tool failing, the dishonest answer this seam exists
          # to prevent.
          unless data.is_a?(Hash)
            return text_response("#{subject} not available. #{remedy || "Add :#{key} to introspectors."}")
          end

          return text_response("#{subject} failed: #{data[:error]}")
        end

        if (note = unavailable_note(data))
          return text_response(note)
        end

        # Every answer built inside the block, an early return included, carries the note.
        begin
          outer = Thread.current[PARTIAL_SECTIONS]
          Thread.current[PARTIAL_SECTIONS] = [ *outer, key ]
          call = Thread.current[:rails_ai_context_call]
          (call[:sections] ||= []) << key if call
          yield data
        ensure
          Thread.current[PARTIAL_SECTIONS] = outer
        end
      end

      # The sections the answer being built reads through fetch_section, a
      # composed tool's included, since the composer's answer holds its text.
      def self.open_sections
        (Array(Thread.current[PARTIAL_SECTIONS]) + Array(Thread.current[:rails_ai_context_call]&.dig(:sections))).uniq
      end

      # One line per collector that failed inside the section, so a part that
      # raised reads as missing, not as an app that has none (ADR 0015).
      def self.partial_notes(context, key)
        failures = Array(context.is_a?(Hash) ? context[:_warnings] : nil).select do |warning|
          warning.is_a?(Hash) && warning[:collector] && warning[:introspector].to_s == key.to_s
        end
        failures.map do |warning|
          "Partial answer: #{warning[:collector]} failed in the #{key} section (#{warning[:error]}). " \
            "What it reads is missing here, not empty."
        end
      end

      private

      # Driven by the introspector's own declaration rather than by whatever
      # the section hash happens to hold, so a runtime-only section refuses
      # for the reason it actually cannot answer.
      def static_refusal_for(key)
        return nil unless RailsAiContext.static_tier?

        introspector = RailsAiContext::Introspector::INTROSPECTOR_MAP[key]
        return nil unless introspector.respond_to?(:answers_statically?)
        return nil if introspector.answers_statically?

        text_response(unavailable_text)
      end
    end
  end
end
