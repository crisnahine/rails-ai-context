# frozen_string_literal: true

module RailsAiContext
  # Who added an entry a booted class's registry holds, read off the `source_location` of its block
  # or method alone: Rails itself, a gem, the app, or a place no reader can open. No file is read.
  module RuntimeOrigin
    module_function

    RAILS_SOURCE = %r{github\.com/rails/rails(?:[/#?]|\z)}

    # @param location [Array(String, Integer), nil] a `source_location`
    # @param root [String] the app root
    # @return [:framework, Hash, nil] `{ added_by:, label: }` for a gem, `{ reflection_only: true, label: }`
    #   for the app, nil for a place outside both; the label is a portable `file:line`
    def of(location, root)
      path, line = location
      return nil unless path.is_a?(String)

      found = RunCache.fetch([ :runtime_origin, path, root.to_s ]) { by_path(path, root.to_s) }
      found.is_a?(Hash) ? found.merge(label: "#{found[:label]}:#{line}") : found
    end

    def by_path(path, root)
      spec = PortablePath.owning_gem(path)
      if spec && PortablePath.gem_file?(path, root)
        return :framework if rails?(spec)

        label = PortablePath.portable(path, root)
        return label && { added_by: spec.name, label: label }
      end
      relative = PortablePath.relativize(path, root)
      { reflection_only: true, label: relative } unless relative == path || PortablePath.gem_path?(path, root)
    end

    # A Rails framework gem says so in its own metadata; no list of names to keep current.
    def rails?(spec)
      uris = [ (spec.homepage if spec.respond_to?(:homepage)) ]
      uris.concat(spec.metadata.values_at("source_code_uri", "homepage_uri")) if spec.respond_to?(:metadata) && spec.metadata.is_a?(Hash)
      uris.any? { |uri| uri.to_s.match?(RAILS_SOURCE) }
    end
  end
end
