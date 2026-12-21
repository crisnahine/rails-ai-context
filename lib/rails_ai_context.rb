# frozen_string_literal: true

require "zeitwerk"

# Rails 7.0's activesupport names Logger without requiring it; after a failed
# boot that copy is the one on the load path.
require "logger"

# The static tier boots no Rails, so the core extensions the gem leans on load here.
# active_support first: on 7.1 array/conversions calls ActiveSupport.deprecator as it loads.
require "active_support"
require "active_support/core_ext/string/inflections"
require "active_support/core_ext/string/filters"
require "active_support/core_ext/object/deep_dup"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/array/conversions"

# Same reason, for two stdlib constants. `Set` is autoloaded on newer Rubies
# and not on the oldest one supported here; `Date` is never autoloaded. Both
# resolved only because booting Rails, or whichever file happened to load
# first, had already required them - so the standalone CLI died on
# `SelectionRecord::Date` with no Rails in the process.
require "set"
require "date"

# Provide Data.define on Ruby 3.1 (no-op on 3.2+) before any value object is
# autoloaded. Defines a top-level constant, so it stays outside Zeitwerk.
require_relative "rails_ai_context/polyfill/data"

loader = Zeitwerk::Loader.for_gem
loader.inflector.inflect("devops_introspector" => "DevOpsIntrospector", "cli" => "CLI", "vfs" => "VFS")
loader.ignore("#{__dir__}/generators")
loader.ignore("#{__dir__}/rails-ai-context.rb")
loader.ignore("#{__dir__}/rails_ai_context/polyfill")
# Zeitwerk 2.5, which an app's bundle may lock, names a module after a
# directory with no Ruby in it, and RailsAiContext::Data would shadow ::Data.
loader.ignore("#{__dir__}/rails_ai_context/data")
loader.ignore("#{__dir__}/rails_ai_context/tasks")
loader.setup

module RailsAiContext
  # How much of a static-tier reason a per-answer footer carries.
  STATIC_REASON_HEAD = 140

  # Where debug_fail records a collector's failure while an introspector runs.
  COLLECTOR_FAILURES = :rails_ai_context_collector_failures

  LIB_DIR = __dir__

  class Error < StandardError; end
  class ConfigurationError < Error; end

  # A resource read with nothing to hand back: a name the app does not have,
  # or a file over the size cap. It carries the reason and what the client
  # can use instead (`available:`), for the error the read answers with.
  class ResourceUnavailable < Error
    attr_reader :data

    def initialize(message, **data)
      super(message)
      @data = data
    end
  end

  class << self
    # Global configuration
    attr_writer :configuration

    # True while a stdio session is serving JSON-RPC.
    attr_accessor :stdio_open

    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      configuration.recording_block_assignments { |config| yield(config) }
    end

    # Warn through Rails.logger when available, stderr otherwise. Introspection
    # runs in contexts where Rails.logger is nil (early-boot rake tasks, engine
    # dummy apps); a logging call that raises inside a rescue block defeats the
    # fault isolation the rescue exists to provide.
    def log_warn(message)
      if !stdio_open && defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger
        Rails.logger.warn(message)
      else
        $stderr.puts(message)
      end
    end

    # Report a swallowed error under DEBUG and hand back the value the rescue
    # body would have returned, so a fault-isolating rescue is one line:
    #
    #   rescue => e
    #     RailsAiContext.debug_fail(e, [], label: "detect_form_builders")
    #
    # Writes $stderr directly rather than through log_warn. DEBUG output is for
    # whoever is watching the terminal; log_warn would bury it in Rails.logger
    # the moment an app is booted. The label is an argument because it is often
    # not the enclosing method name.
    #
    # Inside collecting_failures the failure is also recorded, so the section
    # can say which part of it is missing rather than empty (ADR 0015).
    # `missing: false` is for a rescue whose caller still reads the same
    # facts another way, so the answer lacks nothing.
    def debug_fail(error, fallback = nil, label:, missing: true)
      $stderr.puts("[rails-ai-context] #{label} failed: #{error.message}") if ENV["DEBUG"]
      Thread.current[COLLECTOR_FAILURES]&.push({ collector: label.to_s, error: error.message.to_s }) if missing
      fallback
    end

    # The block's value and the failures debug_fail recorded while it ran,
    # one per collector label with its first error.
    def collecting_failures
      outer = Thread.current[COLLECTOR_FAILURES]
      failures = Thread.current[COLLECTOR_FAILURES] = []
      value = yield
      [ value, failures.uniq { |failure| failure[:collector] } ]
    ensure
      Thread.current[COLLECTOR_FAILURES] = outer
    end

    # The block's value and the failures debug_fail recorded while it ran.
    # They still reach the enclosing collecting_failures, raise or not.
    def recording_failures
      outer = Thread.current[COLLECTOR_FAILURES]
      recorded = Thread.current[COLLECTOR_FAILURES] = []
      [ yield, recorded ]
    ensure
      Thread.current[COLLECTOR_FAILURES] = outer
      outer&.concat(recorded) if recorded
    end

    # Failures recorded once, as if debug_fail recorded them here.
    def record_failures(failures)
      Thread.current[COLLECTOR_FAILURES]&.concat(failures) if failures
    end

    # Operating tier. :runtime means the host app booted and live reflection
    # is available; :static means only source files are being analyzed.
    # Defaults to :runtime because in-app usage (railtie, rake tasks) only
    # reaches this code after a successful boot.
    attr_writer :tier

    def tier
      @tier || :runtime
    end

    def static_tier?
      tier == :static
    end

    # The environment every tier answers with: the booted app's own, or what
    # Rails itself would read from the shell.
    def environment_name
      return Rails.env.to_s if !static_tier? && defined?(Rails) && Rails.respond_to?(:env)

      ENV["RAILS_ENV"] || ENV["RACK_ENV"] || "development"
    end

    # One-line explanation of why the static tier is active (boot failure
    # summary, or a note that --no-boot was requested). Nil in runtime tier.
    attr_accessor :static_reason

    # Why the static tier is active: :requested (--no-boot), :source_only
    # (no config/environment.rb) or :boot_failed. Nil in runtime tier.
    attr_accessor :static_kind

    # The doctor command for this app as the binary was run: a workspace's
    # server names its app with --app-path, and a bare `doctor` run where the
    # client stands finds a folder of apps.
    attr_writer :doctor_command

    def doctor_command
      @doctor_command || "rails-ai-context doctor"
    end

    # A boot failure naming every unresolved gem runs to thousands of characters; the
    # footer gets the head, and the CLI banner and `doctor` carry the whole of it.
    def static_reason_brief
      reason = static_reason
      return reason if reason.nil? || reason.length <= STATIC_REASON_HEAD

      "#{reason[0, STATIC_REASON_HEAD].rstrip}..."
    end

    # The gem loads its files lazily, so a gem cleanup or uninstall under a
    # running server breaks every call that reaches a file not loaded yet.
    def files_gone?
      !Dir.exist?(LIB_DIR)
    end

    # A client starts a new stdio server on reconnect; an HTTP one stays up until its process restarts.
    def files_gone_message
      fix = if stdio_open
        "Reconnect the server (in Claude Code: /mcp, then Reconnect) or restart the AI client."
      else
        "Restart the process serving it (`rails-ai-context serve --transport http`, or the Rails server where the app " \
          "mounts it), then reconnect the client."
      end
      "rails-ai-context #{VERSION}'s files at #{File.dirname(LIB_DIR)} are gone: a gem cleanup or uninstall removed them " \
        "while this server ran. #{fix}"
    end

    # What a request that needs a file the gem cannot load answers, logged as well: its callers rescue the
    # LoadError, which past them ends the process, and every tool with it.
    def load_error_message(error)
      (files_gone? ? files_gone_message : error.message).tap { |text| $stderr.puts "[rails-ai-context] #{text}" }
    end

    # Quick access to introspect the current Rails app
    # Returns a hash of all discovered context
    def introspect(app = nil)
      app ||= default_app
      Introspector.new(app).call
    end

    # Generate context files (CLAUDE.md, .cursor/rules/, etc.).
    # format: nil means the recorded selection; all when nothing is recorded.
    # Always one serializer call for every format: opencode and codex share
    # AGENTS.md, and generating one format at a time defeats that dedup.
    # `context:` is an introspection of `app` already in hand.
    def generate_context(app = nil, format: nil, context: nil)
      app ||= default_app
      # An explicit format names a file, so `ai:context:claude` still writes
      # it. Without one, an MCP-only install writes nothing at all.
      return { written: [], skipped: [] } if format.nil? && !configuration.context_files

      selected = configuration.ai_tools
      # Only an unset selection means "all". An explicit empty list means
      # none, which is what the serializer has always done with `format: []`.
      format ||= selected.nil? ? :all : selected
      # One run for both halves: the serializers scan app/services again, and
      # the introspection just read those files.
      RunCache.around_app(app) do
        context ||= introspect(app)
        Serializers::ContextFileSerializer.new(context, format: format).call
      end
    end

    # Start the MCP server programmatically
    def start_mcp_server(app = nil, transport: :stdio)
      app ||= default_app
      Server.new(app, transport: transport).start
    end

    # The app object introspection runs against: the booted Rails app in
    # runtime tier, a filesystem-rooted stand-in in static tier.
    def default_app
      if static_tier?
        StaticApp.new(configuration.app_root || Dir.pwd)
      else
        Rails.application
      end
    end
  end
end

# Rails integration - loaded by Bundler.require after Rails is booted
require_relative "rails_ai_context/engine" if defined?(Rails::Engine)
