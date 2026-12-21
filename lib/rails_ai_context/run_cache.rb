# frozen_string_literal: true

module RailsAiContext
  # Answers kept for one introspection run and dropped when it ends. A file
  # list or a stat asked by every section is answered once, and nothing
  # outlives the run, so an MCP tool called later still sees files added since.
  module RunCache
    KEY = :rails_ai_context_run_cache
    # Where a held hash keeps the collector failures each of its values recorded.
    FAILURES = Object.new.freeze

    module_function

    # A nested run shares the outer one's answers; the outer one drops them.
    def around
      return yield if Thread.current[KEY]

      begin
        Thread.current[KEY] = {}
        yield
      ensure
        Thread.current[KEY] = nil
      end
    end

    # A run against one app: the shared answers, and a static app's own inflections.
    def around_app(*app, &block)
      around { PathResolver.scoped_to(app.first) { AppInflections.around(*app, &block) } }
    end

    # What an open run holds was read before this moment; the run goes on empty.
    def clear
      Thread.current[KEY]&.clear
    end

    def active?
      !Thread.current[KEY].nil?
    end

    class << self
      # Set by a server: keeps a value past the run for as long as the context it holds is fresh.
      attr_accessor :keeper
    end

    # A value read from the app's files that a server may keep across calls; elsewhere it lasts the run.
    # The keeper holds the failures beside the value, for a later run to record again.
    def kept(key)
      fetch(key) do
        next yield unless RunCache.keeper

        fresh = false
        value, failures = RunCache.keeper.call(key) { fresh = true; RailsAiContext.recording_failures { yield } }
        RailsAiContext.record_failures(failures) unless fresh
        value
      end
    end

    # An answer kept per object and key, found by the object's identity so a tree stays the one read.
    def fetch_for(name, object, key)
      held = (fetch([ name ]) { {}.compare_by_identity }[object] ||= {})
      remembered(held, key) { yield }
    end

    # Outside a run the block answers every time.
    def fetch(key)
      store = Thread.current[KEY]
      return yield unless store

      remembered(store, key) { yield }
    end

    # A collector that failed while the value was read leaves every section
    # that reads the value partial, so each read records the failure again.
    def remembered(held, key)
      if held.key?(key)
        RailsAiContext.record_failures(held[FAILURES]&.[](key))
        return held[key]
      end

      value, recorded = RailsAiContext.recording_failures { yield }
      (held[FAILURES] ||= {})[key] = recorded if recorded.any?
      held[key] = value
    end
  end
end
