# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # The app's Rails version, which picks the rules the static tier answers by.
    module RailsVersion
      module_function

      # The running Rails when booted, else the lockfile's; nil when neither says.
      def of(root)
        return Rails.version if defined?(Rails) && Rails.respond_to?(:version) && !RailsAiContext.static_tier?

        GemLock.for(root).rails_version
      end

      # An unknown version takes the newest rules. A plain boundary takes its own prereleases
      # (8.0 means 8.0.a and on), the way Rails' gem_version checks write it.
      def at_least?(version, release)
        return true if version.nil?

        boundary = Gem::Version.new(release)
        boundary = Gem::Version.new("#{release}.a") unless boundary.prerelease?
        Gem::Version.new(version) >= boundary
      end
    end
  end
end
