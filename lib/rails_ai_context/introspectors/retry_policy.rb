# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # A job's retry macro as a reader would write it: the exception list, then its options in
    # the order below, read off the call so a multi-line macro reads the same.
    module RetryPolicy
      # Sidekiq's backoff and its last-retry handler take only a block.
      BLOCK_MACROS = %i[sidekiq_retry_in sidekiq_retries_exhausted].freeze
      MACROS = (%i[retry_on discard_on sidekiq_options] + BLOCK_MACROS).freeze
      # ActiveJob runs a retry_on block once the attempts run out, and a discard_on block when it
      # discards, in place of re-raising, so the entry shows it as the block macros do.
      BLOCK_SOURCE = (%i[retry_on discard_on] + BLOCK_MACROS).freeze
      RETRY_ON_OPTIONS = %i[attempts wait queue priority jitter].freeze

      module_function

      # @param hits [Array<Hash>] GenericMacroListener results for MACROS
      # @return [Array<String>] each macro with its block as written
      def entries(hits)
        build(hits) { |entry, block| block ? "#{entry} #{block}" : entry }
      end

      # The listing form: a block is named, its body left to the job's page.
      # @return [Array<String>]
      def labels(hits)
        build(hits) { |entry, block| block ? "#{entry} (block)" : entry }
      end

      def build(hits)
        Array(hits).filter_map do |hit|
          options = hit[:option_nodes] || {}
          entry = case hit[:macro]
          when :retry_on then yield(with_options("retry_on #{hit[:values].join(', ')}", options), hit[:block])
          when :discard_on then yield("discard_on #{hit[:values].join(', ')}", hit[:block])
          when :sidekiq_options then "sidekiq retry: #{source_of(options[:retry])}" if options[:retry]
          when *BLOCK_MACROS then yield(hit[:macro].to_s, hit[:block] || "")
          end
          entry && RailsAiContext::Redaction.source_slice(entry.strip)
        end
      end

      def with_options(entry, options)
        RETRY_ON_OPTIONS.each { |key| entry += ", #{key}: #{source_of(options[key])}" if options[key] }
        entry
      end

      # The expression as written, on one line: a wait is as often `5.seconds`
      # or a lambda as a number.
      def source_of(node)
        NodeSource.text(node).gsub(/\s+/, " ")
      end
    end
  end
end
