# frozen_string_literal: true

require "json"

module RailsAiContext
  module Tools
    class GetConfig < BaseTool
      tool_name "rails_get_config"

      # One part of the answer. `tool_name` is the tool that answered it, a retired
      # name for every section but app; skip_tools turns the section off by it.
      Section = Data.define(:name, :tool_name, :params, :summary) do
        def app?
          name == "app"
        end

        # The class that renders it; the app section is GetConfig's own.
        def renderer
          BaseTool.tool_class(tool_name)
        end

        def on?(config = RailsAiContext.configuration)
          !config.skipped_tool_names.include?(tool_name)
        end

        # On, and rails_get_config is the gem's own tool, with no custom one in its place.
        def served?(config = RailsAiContext.configuration)
          on?(config) && RailsAiContext::Server.served_tool("rails_get_config", config).equal?(GetConfig)
        end

        def off_message
          "The `#{name}` section of rails_get_config is turned off in this app: skip_tools lists #{tool_name} " \
            "(.rails-ai-context.yml or config/initializers/rails_ai_context.rb). Take it out of skip_tools to use it."
        end
      end

      SECTIONS = [
        Section.new(name: "app", tool_name: "rails_get_config", params: [],
                    summary: "database, auth, assets, cache, session, queue, Action Cable, middleware, initializers"),
        Section.new(name: "gems", tool_name: "rails_get_gems", params: %i[category offset limit], summary: "notable gems by category"),
        Section.new(name: "frontend", tool_name: "rails_get_frontend_stack", params: %i[detail],
                    summary: "JS framework, build tool, TypeScript, package manager"),
        Section.new(name: "api", tool_name: "rails_get_api", params: %i[detail],
                    summary: "serializers, GraphQL, versioning, CORS, rate limiting, pagination"),
        Section.new(name: "engines", tool_name: "rails_get_engines", params: [], summary: "mounted engines and Rack apps"),
        Section.new(name: "conventions", tool_name: "rails_get_conventions", params: [], summary: "architecture and patterns"),
        Section.new(name: "autoload", tool_name: "rails_get_autoload", params: [], summary: "Zeitwerk paths, inflections"),
        Section.new(name: "active_support", tool_name: "rails_get_active_support", params: [],
                    summary: "concerns, notifications, on_load hooks"),
        Section.new(name: "env", tool_name: "rails_get_env", params: %i[detail],
                    summary: "names of environment variables and credentials keys"),
        Section.new(name: "env_config", tool_name: "rails_get_env_config", params: %i[environment offset limit],
                    summary: "config/environments/*.rb per environment"),
        Section.new(name: "i18n", tool_name: "rails_get_i18n", params: %i[locale offset limit], summary: "locales, locale files, coverage")
      ].freeze

      def self.section_named(name)
        SECTIONS.find { |section| section.name == name.to_s.downcase }
      end

      # The section a retired tool name stands for, or nil.
      def self.retired_section(tool_name)
        SECTIONS.find { |section| !section.app? && section.tool_name == tool_name.to_s }
      end

      def self.sections_on(config = RailsAiContext.configuration)
        SECTIONS.select { |section| section.on?(config) }
      end

      # Each parameter's schema, less the description that names its sections.
      PARAM_SCHEMAS = {
        detail: [ {}, "summary, standard (default) or full." ],
        category: [
          { type: "string", enum: Introspectors::GemIntrospector::NOTABLE_GEMS.values.map { |gem| gem[:category].to_s }.uniq + %w[all] },
          "only this category. Default: all."
        ],
        environment: [ { type: "string" }, "only this environment (e.g. \"production\")." ],
        locale: [ { type: "string" }, "only this locale (e.g. \"fr\")." ],
        offset: [ { type: "integer" }, "skip this many entries. Default: 0." ],
        limit: [ { type: "integer" }, "max entries. Default: 50." ]
      }.freeze

      # The schema over the given sections: a parameter none of them reads is
      # left out, and `section` is required once app, its default, is not among them.
      def self.schema_for(sections, any_section: false)
        default = sections.any?(&:app?)
        about = default ? "Default: app." : "Required: the app section is turned off in this app."
        properties = { section: { type: "string", enum: sections.map(&:name), description: "Which section to answer. #{about}" } }
        properties[:section].delete(:enum) if any_section
        PARAM_SCHEMAS.each do |param, (schema, text)|
          readers = sections.select { |section| section.params.include?(param) }
          next if readers.empty?

          text = "#{readers.map(&:name).join(', ')}: #{text}"
          properties[param] = param == :detail ? RailsAiContext::DetailLevel.schema(text) : schema.merge(description: text)
        end
        default ? { properties: properties } : { properties: properties, required: [ "section" ] }
      end

      def self.description_for(sections)
        listed = sections.map { |section| "#{section.name} (#{'default: ' if section.app?}#{section.summary})" }
        "Get the app's configuration, one section per call. section#{' (required)' if sections.none?(&:app?)}: #{listed.join(', ')}."
      end

      # The schema that validates a call takes any section and every parameter, so `call` gives
      # the one refusal for a section that is off or unknown; tools/list publishes the sections that are on.
      VALIDATING_SCHEMA = ArgumentSchema.new(schema_for(SECTIONS, any_section: true))
      description(description_for(SECTIONS))

      def self.input_schema(*args)
        args.empty? ? VALIDATING_SCHEMA : super
      end

      def self.input_schema_value
        MCP::Tool::InputSchema.new(schema_for(sections_on))
      end

      def self.description_value
        description_for(sections_on)
      end

      # The row calls the default section, or the first one on when app is off.
      def self.guide_row
        app, others = sections_on.partition(&:app?)
        names = others.map(&:name).join(", ")
        summary = [ ("App config (database, auth, assets, cache, queue)" if app.any?),
                    ("`section` picks #{app.any? ? 'another' : 'one'}: #{names}" unless names.empty?) ].compact.join("; ")
        first = others.first unless app.any?
        GuideRow.new(order: 20, mcp: first ? %(rails_get_config(section:"#{first.name}")) : "rails_get_config",
                     cli_args: ("section=#{first.name}" if first), summary: summary)
      end

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(section: nil, detail: nil, category: nil, offset: nil, limit: nil, environment: nil, locale: nil, server_context: nil)
        on = sections_on.map(&:name).join(", ")
        return error_response(RailsAiContext::Server.skipped_tool_message(tool_name)) if on.empty?

        asked = section_named(section.nil? ? "app" : section)
        return error_response("`section` does not take '#{echo_input(section)}'. It takes: #{on}.") unless asked

        refusal = off_refusal(section)
        return error_response(refusal) if refusal

        given = { detail: detail, category: category, offset: offset, limit: limit, environment: environment, locale: locale }.compact
        # A rendered section answers as a composed tool, which leaves its Partial answer lines to this one.
        response = asked.app? ? app_section : append_note(render(asked, given), partial_section_banner)
        append_note(response, unread_note(asked.name, given.keys - asked.params))
      end

      # The refusal of a call whose section (nil for none, which asks for `app`) the settings turn off, or nil.
      # The workspace router gives it too, before the app's own server starts, so both say the same.
      def self.off_refusal(section, config = RailsAiContext.configuration)
        asked = section_named(section.nil? ? "app" : section)
        return nil if asked.nil? || asked.on?(config)
        return section_required_message(config) if section.nil?

        "#{asked.off_message} The sections that are on: #{sections_on(config).map(&:name).join(', ')}."
      end

      # A retired name's answer: its section's, ending with the call to make
      # instead, which carries the arguments the section reads. A refusal ends as it is.
      def self.with_retired_note(response, section, arguments)
        response.error? ? response : append_note(response, retired_note(section, arguments))
      end

      # The refusal of a parameter no section reads in a retired name's call, naming its own section's; or nil.
      def self.retired_refusal(section, arguments)
        unknown = unknown_param_names(arguments.keys, input_schema.to_h[:properties])
        unknown_param_response(unknown, section.params.map(&:to_s)) if unknown.any?
      end

      # A value goes into the call only when it reads the same in a code span, an MCP call and a shell command.
      CALL_SAFE = /\A[\w.-]+\z/

      # Every other value, and one too long to echo whole, is named after the call.
      def self.retired_note(section, arguments)
        spanned, outside = arguments.slice(*section.params).partition do |_, value|
          value.is_a?(Integer) || value == true || value == false || (value.is_a?(String) && value.match?(CALL_SAFE) && echo_input(value) == value)
        end
        read = spanned.map { |key, value| "#{key}:#{JSON.generate(value)}" }.join(", ")
        call = pointer(section.tool_name, read)
        same = ", with the same #{outside.map { |key, _| "`#{key}`" }.join(' and ')}" if outside.any?
        cli_form("\n\n_#{section.tool_name} is now #{call}#{same}; call that instead._") if call
      end

      # The renderer answers as a tool another tool called, so an answered call is recorded here.
      private_class_method def self.render(section, given)
        section.renderer.call(**given.slice(*section.params)).tap { |response| record_call unless response.error? }
      end

      private_class_method def self.section_required_message(config)
        "`section` is required in this app: skip_tools lists rails_get_config, which turns the default `app` section off. " \
          "It takes: #{sections_on(config).map(&:name).join(', ')}."
      end

      # Only a detail the caller sent is normalized, so a section that does
      # not read it can say so.
      def self.normalize_detail(kwargs)
        kwargs[:detail].nil? ? kwargs : super
      end

      private_class_method def self.unread_note(section, unread)
        return nil if unread.empty?

        names = unread.map { |name| "`#{name}`" }.join(", ")
        "\n\n_The `#{section}` section does not read #{names}, so #{unread.size > 1 ? 'they were' : 'it was'} ignored._"
      end

      private_class_method def self.app_section
        if static_refusal_for(:config) && (rackup = rackup_lines).any?
          return text_response(([ unavailable_text ] + rackup).join("\n"))
        end

        fetch_section(:config, subject: "Config introspection", remedy: "Add :config to introspectors or use `config.preset = :full`.") do |data|
          lines = [ "# Application Configuration", "" ]

          # Several values below (cache store, queue adapter, Action Cable)
          # differ per environment; name the one that produced them.
          lines << "- **Environment:** #{rails_env_name} (values below reflect this environment)"

          # Database - critical for query syntax decisions
          db_config = detect_database
          lines << "- **Database:** #{db_config}" if db_config

          # Auth framework - affects every controller
          auth = detect_auth_framework
          lines << "- **Auth:** #{auth}" if auth

          # Assets/CSS - uses frontend framework introspector data when available
          assets = detect_assets_stack
          lines << "- **Assets:** #{assets}" if assets

          # Action Cable - the cable config Action Cable's server loaded
          cable = detect_action_cable
          lines << "- **Action Cable:** #{cable}" if cable

          # Active Storage service
          storage = detect_active_storage
          lines << "- **Active Storage:** #{storage}" if storage

          # Action Mailer: the introspector's one reading, the delivery
          # method on its own line and the rest after it.
          mailer = data[:mailer].is_a?(Hash) ? data[:mailer] : {}
          lines << "- **Mailer delivery:** #{mailer[:delivery_method]}" if mailer[:delivery_method]

          lines << "- **Cache store:** #{data[:cache_store]}" if data[:cache_store]
          lines << "- **Session store:** #{data[:session_store]}" if data[:session_store]
          lines << "- **Timezone:** #{data[:timezone]}" if data[:timezone]
          lines << "- **Queue adapter:** #{data[:queue_adapter]}" if data[:queue_adapter]
          mailer_rest = mailer.except(:delivery_method)
          lines << "- **Mailer config:** #{mailer_rest.map { |k, v| "#{k}: #{v}" }.join(', ')}" if mailer_rest.any?

          lines.concat(middleware_lines(data[:middleware_stack]))
          lines.concat(rackup_lines)

          if data[:initializers]&.any?
            # List every initializer - stock ones often carry active code
            # (filter_parameter_logging, assets), so hiding them misleads.
            lines << "" << "## Initializers"
            data[:initializers].each do |i|
              note = initializer_note(i)
              lines << (note ? "- `#{i}` - #{note}" : "- `#{i}`")
            end
          end

          if data[:current_attributes]&.any?
            lines << "" << "## CurrentAttributes"
            data[:current_attributes].each { |c| lines << current_attributes_line(c, data.dig(:current_attribute_details, c)) }
          end

          text_response(lines.join("\n"))
        end
      end

      private_class_method def self.current_attributes_line(name, detail)
        line = "- `#{name}`"
        return line unless detail

        attributes = Array(detail[:attributes]).map { |a| a[:default] ? "#{a[:name]} (default `#{a[:default]}`)" : a[:name] }
        line += ": #{attributes.join(', ')}" if attributes.any?
        line += "; hooks: #{detail[:hooks].map { |h| "`#{h}`" }.join(', ')}" if Array(detail[:hooks]).any?
        line
      end

      # Middleware Rails or a development gem puts in every stack.
      DEV_MIDDLEWARE = %w[
        Propshaft::Server WebConsole::Middleware ActionDispatch::Reloader
        Bullet::Rack ActiveSupport::Cache::Strategy::LocalCache
      ].freeze

      # The live stack split the way the middleware section splits it: the
      # app's own classes with their files, everything else as an addition.
      private_class_method def self.middleware_lines(stack)
        return [] unless stack&.any?

        excluded = RailsAiContext.configuration.excluded_middleware
        stacked = stack.reject { |m| excluded.include?(m) || DEV_MIDDLEWARE.include?(m) }
        owned = owned_middleware
        return [] if stacked.empty? && owned.to_h.empty?

        lines = [ "", "## Custom Middleware" ]
        if owned.nil?
          lines << "- Not checked which of these the app owns: the middleware introspector did not answer"
        elsif owned.any?
          owned.each { |name, file| lines << "- `#{name}` (#{file})" }
        else
          lines << "- No custom middleware in app/middleware/ or lib/middleware/"
        end

        added = stacked.reject { |m| owned.to_h.key?(m) }
        if added.any?
          lines << "### Added to the stack"
          added.each { |m| lines << "- `#{m}`" }
        end
        lines
      end

      # The static refusal reads config.ru alone rather than building every section,
      # and only when the middleware introspector the booted tier reads it through is on.
      private_class_method def self.rackup_lines
        calls = if RailsAiContext.static_tier?
          RailsAiContext.configuration.introspectors.include?(:middleware) ? Introspectors::MiddlewareIntrospector.rackup(rails_app.root.to_s) : []
        else
          Array(Payload.section(cached_context, :middleware)&.dig(:rackup))
        end
        return [] if calls.empty?

        lines = [ "", "## config.ru (runs before the Rails middleware stack)" ]
        calls.each do |call|
          next lines << "- not read: #{call[:unread]}, so the middleware it adds is unknown" if call[:unread]

          where = [ "line #{call[:line]}", ("inside `map #{call[:within]}`" if call[:within]), call[:condition] ].compact.join(", ")
          lines << if call[:call] == "map"
            "- `map #{call[:target]}` (#{where}) - its own Rack app; requests under it never reach Rails' router"
          else
            "- `use #{call[:target]}` (#{where})"
          end
        end
        lines
      end

      # What the middleware introspector found the app owns, by class name; nil
      # when it did not answer (off in the preset, failed), so nothing was checked.
      private_class_method def self.owned_middleware
        section = Payload.section(cached_context, :middleware)
        return nil unless section

        Array(section[:custom_middleware])
          .to_h { |entry| [ entry[:class_name], entry[:file] ] }
          .compact
      end

      # One-line descriptions for initializers Rails generates in every app.
      STOCK_INITIALIZER_NOTES = {
        "assets.rb" => "asset pipeline paths/version",
        "content_security_policy.rb" => "Content-Security-Policy headers",
        "cors.rb" => "cross-origin request rules",
        "filter_parameter_logging.rb" => "hides sensitive params in logs",
        "inflections.rb" => "custom singular/plural rules",
        "permissions_policy.rb" => "browser feature permissions",
        "wrap_parameters.rb" => "JSON params wrapping"
      }.freeze

      # A short note for a config/initializers file: flags a file that holds
      # nothing and one that is entirely commented out, otherwise describes
      # known stock initializers.
      private_class_method def self.initializer_note(name)
        path = rails_app.root.join("config", "initializers", name).to_s
        if File.exist?(path)
          content = RailsAiContext::SafeFile.read(path)
          if content
            # A zero-byte file has no line to be a comment, which took the
            # same branch and sent a reader to open it for the config it
            # supposedly holds.
            return "empty" if content.strip.empty?

            active = content.each_line.any? do |line|
              stripped = line.strip
              !stripped.empty? && !stripped.start_with?("#")
            end
            return "all commented out" unless active
          end
        end
        return "framework default toggles" if name.start_with?("new_framework_defaults")
        STOCK_INITIALIZER_NOTES[name]
      rescue StandardError
        nil
      end

      private_class_method def self.detect_database
        env = Rails.configuration.database_configuration&.dig(Rails.env) rescue nil
        return nil unless env.is_a?(Hash)

        # A multi-database environment nests one block per database; the first is the app's own.
        adapter = env["adapter"] || env.values.find { |v| v.is_a?(Hash) }&.dig("adapter")
        adapter && SchemaAdapter.display(adapter.to_s)
      end

      # The auth section's rule, read from the files when the section did not
      # run: an Authentication concern alone is as often hand-written as
      # generated, so it does not make an app a Rails 8 authentication one.
      private_class_method def self.detect_auth_framework
        auth = Payload.section(cached_context, :auth)
        rails_auth = auth ? auth.dig(:authentication, :rails_auth) : Introspectors::AuthIntrospector.rails_auth?(rails_app.root)

        if auth&.dig(:authentication, :devise)&.any? || Payload.gem?(cached_context, "devise")
          "Devise"
        elsif rails_auth
          "Rails 8 authentication (built-in)"
        elsif Payload.gem?(cached_context, "rodauth-rails")
          "Rodauth"
        elsif Payload.gem?(cached_context, "sorcery")
          "Sorcery"
        elsif Payload.gem?(cached_context, "clearance")
          "Clearance"
        else
          parts = []
          models = Array(auth&.dig(:authentication, :has_secure_password))
          parts << "has_secure_password on #{models.join(', ')}" if models.any?
          concern = %w[app/controllers/concerns/authentication.rb app/models/concerns/authentication.rb]
            .find { |path| File.exist?(rails_app.root.join(path)) }
          parts << "the app's own Authentication concern (`#{concern}`)" if concern
          "#{parts.join(', ')}; no authentication gem or generator" if parts.any?
        end
      end

      private_class_method def self.detect_assets_stack
        parts = []

        # Use frontend framework introspector data when available
        frontend = Payload.section(cached_context, :frontend_frameworks)
        if frontend
          # Frameworks (React, Vue, etc.)
          (frontend[:frameworks] || {}).each_key { |fw| parts << fw.to_s.capitalize }

          # Build tool
          build = frontend[:build_tool]
          parts << build.to_s.capitalize if build && !build.to_s.empty?

          # CSS/component libraries
          (frontend[:component_libraries] || []).each do |lib|
            lib_str = lib.to_s.downcase
            parts << "Tailwind" if lib_str.include?("tailwind")
            parts << "Bootstrap" if lib_str.include?("bootstrap")
            parts << lib.to_s unless lib_str.include?("tailwind") || lib_str.include?("bootstrap")
          end
        end

        # The gems are read rather than the :assets section: assets is a
        # full-preset introspector, so the standard preset would lose the line.
        propshaft = Payload.gem?(cached_context, "propshaft")
        sprockets = Payload.gem?(cached_context, "sprockets-rails") ||
                    Payload.gem?(cached_context, "sprockets")
        parts << "Propshaft" if propshaft
        parts << "Sprockets" if sprockets && !propshaft
        parts << "Import Maps" if File.exist?(rails_app.root.join("config/importmap.rb"))

        parts.uniq!
        parts.any? ? parts.join(", ") : nil
      end

      # Action Cable's railtie loads the current environment's cable.yml block into
      # the server config; config.action_cable has no adapter of its own.
      private_class_method def self.detect_action_cable
        return nil unless defined?(ActionCable) && ActionCable.respond_to?(:server)

        cable = ActionCable.server.config.cable
        return nil unless cable

        adapter = cable[:adapter] || cable["adapter"]
        adapter.to_s.empty? ? "configured" : adapter.to_s
      rescue StandardError
        nil
      end

      private_class_method def self.detect_active_storage
        return nil unless defined?(ActiveStorage)

        service_name = Rails.application.config.active_storage.service
        service_name.to_s if service_name
      rescue StandardError
        nil
      end
    end
  end
end
