# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetApi < BaseTool
      tool_name "rails_get_api"
      section_renderer!
      description "Returns the app's API layer: api_only mode, serialization strategy (Jbuilder templates, " \
        "serializer classes), GraphQL schema size, API versioning, rate limiting, CORS origins, pagination gems, " \
        "and OpenAPI specs. " \
        "Use when: building or changing JSON endpoints, choosing a serialization approach, or checking how the " \
        "app handles versioning, CORS, rate limiting, or pagination. " \
        "Key params: detail (summary for one-liner, standard for per-area breakdown, full adds OpenAPI spec " \
        "files, API client codegen, and GraphQL internals)."

      input_schema(
        properties: {
          detail: RailsAiContext::DetailLevel.schema("Level of detail: summary (one-liner), standard (per-area breakdown), full (+ OpenAPI spec files, API client codegen, GraphQL resolvers/subscriptions/dataloaders)")
        }
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      BOOT_MIDDLEWARE_UNREAD = "middleware a gem inserts at boot is not read without booting"
      IN_STACK = "in the middleware stack; no initializer read for it"

      # The name each section key goes by in the one-liner.
      AREA_LABELS = {
        serializers: "serializers",
        graphql: "GraphQL",
        api_versioning: "API versioning",
        rate_limiting: "rate limiting",
        cors_config: "CORS config",
        pagination: "pagination gems"
      }.freeze

      def self.call(detail: "standard", server_context: nil)
        fetch_section(:api, unusable_message:
          "No API layer data available. Ensure the :api introspector is enabled in your " \
          "rails_ai_context configuration.\n\n" \
          "Example:\n```ruby\nRailsAiContext.configure do |config|\n  config.introspectors += [ :api ]\nend\n```") do |data|
          case detail
          when "summary"
            text_response(build_summary(data))
          when "standard"
            text_response(build_standard(data))
          when "full"
            text_response(build_full(data))
          end
        end
      end

      # What serializes responses, or nil when the app has no serializer layer.
      def self.serialization_found(data)
        return serialization_label(data[:serializers]) if serializers?(data)

        dirs = Array(data.dig(:serializers, :serializer_dirs))
        return if dirs.empty?

        "no serializer framework detected; the app has its own layer in " +
          dirs.map { |dir| "#{dir[:path]} (#{count_phrase(dir[:files], "file")})" }.join(", ")
      end

      class << self
        private

        def build_summary(data)
          parts = [ mode_label(data) ]
          parts << "Serialization: #{serialization_label(data[:serializers])}" if serializers?(data)
          parts << "GraphQL: #{graphql_label(data[:graphql])}" if data[:graphql].is_a?(Hash)
          parts << "Versions: #{data[:api_versioning].join(', ')}" if versioning?(data)
          rate = rate_limiting_label(data[:rate_limiting])
          parts << "Rate limiting: #{rate}" if rate
          parts << cors_summary(data[:cors_config]) if data[:cors_config].is_a?(Hash)
          parts << "Pagination: #{data[:pagination].join(', ')}" if pagination?(data)

          summary = parts.join(". ")
          missing = missing_areas(data)
          summary += ". Not detected: #{missing.join(', ')}." if missing.any?
          unanswered = unanswered_areas(data)
          summary += " Not answered without a booted app: #{unanswered.join(', ')} #{unavailable_text}." if unanswered.any?
          summary
        end

        def build_standard(data)
          lines = [ "# API Layer", "" ]
          lines << "- **Mode:** #{mode_label(data)}"
          lines << "- **Serialization:** #{answer(data, :serializers) { serialization_line(data) }}"
          lines << "- **GraphQL:** #{answer(data, :graphql) { graphql_line(data) }}"
          lines << "- **Versioning:** #{answer(data, :api_versioning) { versioning_line(data) }}"
          lines << "- **Rate limiting:** #{answer(data, :rate_limiting) { rate_limiting_line(data) }}"
          lines << "- **CORS:** #{answer(data, :cors_config) { cors_line(data[:cors_config]) }}"
          lines << "- **Pagination:** #{answer(data, :pagination) { pagination_line(data) }}"
          lines.join("\n")
        end

        # A key the introspector named as unanswered has no filesystem
        # finding behind it, so the negative wording would state a fact
        # nobody checked.
        def answer(data, key)
          unanswered?(data, key) ? unavailable_text : yield
        end

        def graphql_line(data)
          return graphql_label(data[:graphql]) if data[:graphql].is_a?(Hash)
          "not detected (no app/graphql directory)"
        end

        def versioning_line(data)
          if versioning?(data)
            dirs = Array(data[:api_versioning_dirs])
            source = dirs.any? ? dirs.join(", ") : "app/controllers/api/"
            return "#{data[:api_versioning].join(', ')} (#{source})"
          end
          "not detected (no api/v<number> directory with Ruby code under app/controllers, app/api or lib/api)"
        end

        def rate_limiting_line(data)
          rate_limiting_label(data[:rate_limiting]) ||
            if RailsAiContext.static_tier?
              "not detected (no Rack::Attack initializer, no rate_limit macro; #{BOOT_MIDDLEWARE_UNREAD})"
            else
              "not detected (no Rack::Attack in the middleware stack, no rate_limit macro)"
            end
        end

        def pagination_line(data)
          return data[:pagination].join(", ") if pagination?(data)
          "no pagination gem detected (pagy/kaminari/will_paginate)"
        end

        def build_full(data)
          lines = build_standard(data).lines.map(&:chomp)
          append_openapi(lines, data)
          append_client_generation(lines, data[:api_client_generation])
          append_graphql_details(lines, data[:graphql_details])
          append_serializer_classes(lines, data.dig(:serializers, :serializer_classes))
          lines.join("\n")
        end

        def append_openapi(lines, data)
          specs = data[:openapi_spec]
          lines << "" << "## OpenAPI Specs" << ""
          if unanswered?(data, :openapi_spec)
            lines << unavailable_text
          elsif specs.is_a?(Array) && specs.any?
            specs.each { |path| lines << "- `#{path}`" }
          else
            lines << "No OpenAPI/Swagger spec files detected."
          end
        end

        def append_client_generation(lines, codegen)
          return unless codegen.is_a?(Array) && codegen.any?

          lines << "" << "## API Client Generation" << ""
          codegen.each { |tool| lines << "- #{tool}" }
        end

        def append_graphql_details(lines, details)
          return unless details.is_a?(Hash) && details.any?

          lines << "" << "## GraphQL Details" << ""
          %i[resolvers subscriptions dataloaders].each do |key|
            values = details[key]
            next unless values.is_a?(Array) && values.any?
            lines << "- **#{key.to_s.capitalize}:** #{values.join(', ')}"
          end
        end

        # Standard truncates the class list to the first few names; full lists
        # everything, so only the longer lists need this section.
        def append_serializer_classes(lines, classes)
          return unless classes.is_a?(Array) && classes.size > 8

          lines << "" << "## Serializer Classes" << ""
          classes.each { |name| lines << "- #{name}" }
        end

        def mode_label(data)
          data[:api_only] ? "API-only app (config.api_only = true)" : "Full-stack app (config.api_only = false)"
        end

        def serializers?(data)
          serializers = data[:serializers]
          return false unless serializers.is_a?(Hash)
          serializers[:jbuilder].to_i > 0 || serializers[:rabl].to_i > 0 || (serializers[:serializer_classes].is_a?(Array) && serializers[:serializer_classes].any?)
        end

        def versioning?(data)
          data[:api_versioning].is_a?(Array) && data[:api_versioning].any?
        end

        def pagination?(data)
          data[:pagination].is_a?(Array) && data[:pagination].any?
        end

        def serialization_label(serializers)
          parts = []
          jbuilder = serializers[:jbuilder].to_i
          parts << "Jbuilder (#{count_phrase(jbuilder, "template")})" if jbuilder > 0
          rabl = serializers[:rabl].to_i
          parts << "RABL (#{count_phrase(rabl, "template")})" if rabl > 0

          classes = serializers[:serializer_classes]
          if classes.is_a?(Array) && classes.any?
            shown = classes.first(8).join(", ")
            shown += ", ..." if classes.size > 8
            parts << "#{count_phrase(classes.size, "serializer class")} (#{shown})"
          end

          parts.join(" + ")
        end

        def serialization_line(data)
          serialization_found(data) ||
            "none detected (no .jbuilder or .rabl templates, no serializer classes in app/serializers, app/blueprints or app/resources)"
        end

        def graphql_label(graphql)
          parts = [ count_phrase(graphql[:types], "type"), count_phrase(graphql[:mutations], "mutation") ]
          parts << count_phrase(graphql[:queries], "query") if graphql[:queries]
          parts << query_root_label(graphql[:query_root]) if !graphql[:queries] && graphql[:query_root]
          "#{parts.join(', ')} (app/graphql)"
        end

        def query_root_label(query_root)
          return "query fields declared through a macro in #{query_root[:file]}, not counted" if query_root[:macro_declared]

          "#{count_phrase(query_root[:fields], "query field")} in #{query_root[:file]}"
        end

        def rate_limiting_label(rate)
          return nil unless rate.is_a?(Hash)
          return "Rack::Attack (#{rate[:in_stack] ? IN_STACK : rate[:file] || 'config/initializers/rack_attack.rb'})" if rate[:rack_attack]
          return "Rails rate_limit macro (controller-level)" if rate[:rails_rate_limiting]
          nil
        end

        # The introspector returns nil both when no initializer configures CORS
        # and when cors.rb has no active origins call (Rails --api generates it
        # fully commented out), so the empty state covers both.
        def cors_line(cors)
          unless cors.is_a?(Hash)
            return RailsAiContext.static_tier? ? "not detected (no initializer inserts Rack::Cors; #{BOOT_MIDDLEWARE_UNREAD})" : "not detected (no Rack::Cors in the middleware stack)"
          end
          return "Rack::Cors (#{IN_STACK})" if cors[:in_stack]

          allows = Array(cors[:allows])
          return cors_allow_lines(cors, allows) if allows.any?

          origins = Array(cors[:origins]).map(&:to_s)
          return "#{cors[:file]} (origins: #{origins.join(', ')})" if origins.any?
          return "#{cors[:file]} (no allow block; inserts #{Array(cors[:inserts]).join(', ')})" if cors[:inserts]

          "#{cors[:file]} (every line commented out, no CORS rules active)"
        end

        # One line per `allow` block: a flat origin list read as though every
        # origin reached every resource, `*` included.
        def cors_allow_lines(cors, allows)
          rows = allows.map do |allow|
            resources = Array(allow[:resources])
            origins = Array(allow[:origins]).map do |origin|
              value = origin_label(origin)
              next "#{value} otherwise" if origin[:otherwise]

              origin[:condition] ? "#{value} if #{origin[:condition]}" : value
            end
            scope = resources.any? ? resources.join(", ") : "(no resource)"
            "  - `#{scope}` → #{origins.any? ? origins.join(', ') : '(no origins)'}"
          end
          ([ "#{cors[:file]} (#{count_phrase(allows.size, "allow block")})" ] + rows).join("\n")
        end

        # An origin list the initializer computes is still a configured list;
        # a block that hands back the request origin allows all of them.
        def cors_summary(cors)
          return "CORS configured (Rack::Cors in the middleware stack)" if cors[:in_stack]
          return "CORS initializer with nothing active in it (#{cors[:file]})" if cors[:commented_out]

          "CORS configured (#{cors[:file]})"
        end

        def origin_label(origin)
          return origin[:value].to_s unless origin[:computed]
          return "#{origin[:value]} (computed)" unless origin.key?(:echoes_request_origin)
          return "computed by a block that echoes the request Origin header (any origin is allowed)" if origin[:echoes_request_origin]

          "computed by a block"
        end

        def missing_areas(data)
          missing = []
          missing << "serializers" unless serializers?(data)
          missing << "GraphQL" unless data[:graphql].is_a?(Hash)
          missing << "API versioning" unless versioning?(data)
          missing << "rate limiting" unless rate_limiting_label(data[:rate_limiting])
          missing << "CORS config" unless data[:cors_config].is_a?(Hash)
          missing << "pagination gems" unless pagination?(data)
          missing - unanswered_areas(data)
        end

        def unanswered_areas(data)
          AREA_LABELS.filter_map { |key, label| label if unanswered?(data, key) }
        end
      end
    end
  end
end
