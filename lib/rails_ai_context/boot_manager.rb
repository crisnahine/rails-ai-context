# frozen_string_literal: true

require "timeout"
require_relative "output_guard"

module RailsAiContext
  # Boots the host Rails app by requiring config/environment.rb, with three
  # protections a bare require lacks:
  #
  #   1. stdout quarantine - boot output goes to stderr so the stdio MCP
  #      protocol channel stays clean.
  #   2. a timeout - initializers that block on unreachable services (a
  #      database, Redis) fail loudly instead of hanging the server forever.
  #   3. a broad rescue - real-world boot failures are ScriptError
  #      (SyntaxError, LoadError) at least as often as StandardError; both
  #      become a structured Result instead of a raw crash.
  #
  # Dependency-free on purpose: standalone mode loads this file before the
  # host app's Bundler.setup runs, so it must not pull in the rest of the gem.
  module BootManager
    class BootError < StandardError; end

    # A dedicated subclass for the timeout case lets callers (the CLI's
    # failure branch) distinguish "boot never finished" from other boot
    # failures without parsing error message text.
    class BootTimeoutError < BootError; end

    # An initializer calling exit() or abort(). A distinct class so the CLI's
    # degrade path can name the mode without parsing message text.
    class BootExitError < BootError; end

    # Raised only by guard's own timer. Rescuing Timeout::Error would also
    # catch an initializer's Net::OpenTimeout or Net::ReadTimeout and call it
    # a slow boot. Not a StandardError, so an app's `rescue => e` cannot
    # swallow it, the same as the stdlib's own timer.
    class BootDeadline < Exception; end # rubocop:disable Lint/InheritException

    DEFAULT_TIMEOUT = 60

    # A stdio server's client is waiting for the answer to `initialize`, and
    # Claude Code and the MCP Inspector give up after about 30 seconds. So a
    # stdio server bounds the boot below that, and a hung boot ends in the
    # static tier (from rake, in an error the client can show) while the
    # client still listens. Answering `initialize` before the boot instead
    # would load the MCP SDK and json ahead of the app's bundle, and the
    # tools/list that follows depends on the app's own config.
    STDIO_TIMEOUT = 20

    class << self
      # The limit when RAILS_AI_CONTEXT_BOOT_TIMEOUT is unset. A stdio server
      # sets it to STDIO_TIMEOUT before it boots.
      attr_writer :default_timeout

      def default_timeout
        @default_timeout || DEFAULT_TIMEOUT
      end
    end

    # Bundler names every gem the bundle lacks; an app missing its whole bundle
    # is thousands of characters. DEBUG keeps the full list.
    MISSING_GEMS = /\ACould not find ((?:[^\s,]+, )+[^\s,]+) in (.+)\z/
    MISSING_GEMS_SHOWN = 3

    def self.shorten_missing_gems(line)
      match = line.to_s.match(MISSING_GEMS)
      return line if match.nil? || ENV["DEBUG"]

      gems = match[1].split(", ").uniq
      listed = gems.size > MISSING_GEMS_SHOWN ? "#{gems.size} gems (first few: #{gems.first(MISSING_GEMS_SHOWN).join(', ')})" : gems.join(", ")
      "Could not find #{listed} in #{match[2]}"
    end

    # Ruby quotes the method name differently across versions.
    CONFIGURE_WITHOUT_GEM = /undefined method .?configure.? for (module )?RailsAiContext/

    Result = Struct.new(:status, :error, keyword_init: true) do
      def booted?
        status == :booted
      end

      # Bundler::GemRequireError names the gem it failed to require and
      # nothing about why; the incompatibility that actually raised is in
      # `cause`. Walk to the deepest one, capped so a cycle cannot hang.
      def root_cause
        cause = error&.cause
        10.times do
          break unless cause&.cause

          cause = cause.cause
        end
        cause
      end

      # One-line summary safe to relay to an AI client or a terminal. It
      # carries the cause too: the footer this feeds is the only place most
      # callers ever see, and a gem name with no reason is not actionable.
      # `full:` keeps a long missing-gem list whole, for a command that stops on the failure.
      def failure_summary(full: false)
        return nil if booted?

        summary = one_line(error, full)
        cause = root_cause
        cause ? "#{summary} (cause: #{one_line(cause, full)})" : summary
      end

      def one_line(e, full = false)
        line = e.message.to_s.lines.first&.strip
        "#{e.class}: #{full ? line : BootManager.shorten_missing_gems(line)}"
      end

      # An unguarded `RailsAiContext.configure` in config/initializers has
      # nothing to call where the gem is not loaded, and the bare
      # NoMethodError does not say what to do about it. Every surface that
      # relays a boot failure relays these lines with it.
      def configure_hint
        return [] unless failure_summary.to_s.match?(CONFIGURE_WITHOUT_GEM)

        [
          "config/initializers calls RailsAiContext.configure, but the app does not bundle the gem.",
          "Either `bundle add rails-ai-context --group development`, or move those",
          "settings into .rails-ai-context.yml, which standalone mode reads."
        ]
      end
    end

    # Attempts to boot the Rails app rooted at app_root. Returns a Result;
    # never raises for boot problems, including an initializer that exits.
    # This process belongs to the standalone binary, not to the app, and the
    # caller has a static tier to answer from - so an exit here is a boot
    # failure like any other. `guard` still lets the exit stand for callers
    # running inside the app's own process.
    def self.boot!(app_root: Dir.pwd, timeout: DEFAULT_TIMEOUT)
      environment_rb = File.join(app_root, "config", "environment.rb")
      unless File.exist?(environment_rb)
        return Result.new(
          status: :failed,
          error: BootError.new("No Rails app found in #{app_root} (missing config/environment.rb)")
        )
      end

      result = guard(timeout: timeout, announce_exit: false) { require environment_rb }
      return result unless result.booted?
      return result if defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application

      Result.new(status: :failed, error: BootError.new("config/environment.rb loaded but defined no Rails application"))
    rescue SystemExit => e
      # Bundler in a terminal exits on a missing gem; keeping its error as the cause lets callers name it.
      error = begin
        raise BootExitError, "App called exit(#{e.status}) during boot", cause: e.cause
      rescue BootExitError => raised
        raised
      end
      Result.new(status: :failed, error: error)
    end

    # The same three protections for callers that boot through their own
    # mechanism - the rake tasks go through Rake's environment task so app
    # hooks on it still run.
    def self.guard(timeout: DEFAULT_TIMEOUT, announce_exit: true)
      OutputGuard.quarantine_stdout do
        Timeout.timeout(timeout, BootDeadline) { yield }
      end
      Result.new(status: :booted)
    rescue SystemExit => e
      # The exit stands for callers booting inside the app's own process (the
      # rake tasks), where it is an explicit process-level decision. Its own
      # message is already on stderr; without this line nothing says the call
      # came from here. `boot!` turns the exit into a boot failure and prints
      # that instead, so it asks for no notice rather than the same sentence
      # twice.
      $stderr.puts "[rails-ai-context] App called exit(#{e.status}) during boot." if announce_exit
      raise
    rescue BootDeadline
      # The timer's own message ("execution expired") names neither the
      # app nor the configured limit - wrap it so a slow-booting app produces
      # actionable guidance instead of a cryptic stdlib message.
      Result.new(status: :failed, error: BootTimeoutError.new("Boot did not finish within #{timeout}s"))
    rescue StandardError, ScriptError => e
      Result.new(status: :failed, error: e)
    end

    # One parse of RAILS_AI_CONTEXT_BOOT_TIMEOUT for every boot surface, so a
    # bad value degrades the same way everywhere.
    def self.env_timeout
      Integer(ENV.fetch("RAILS_AI_CONTEXT_BOOT_TIMEOUT", default_timeout))
    rescue ArgumentError
      $stderr.puts "[rails-ai-context] WARNING: RAILS_AI_CONTEXT_BOOT_TIMEOUT=#{ENV['RAILS_AI_CONTEXT_BOOT_TIMEOUT']} is not a number - using #{default_timeout}s"
      default_timeout
    end
  end
end
