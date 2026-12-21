# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetContext < BaseTool
      tool_name "rails_get_context"

      # Each include key and the call it bundles, run only when the app serves that tool.
      INCLUDE_MAP = {
        "stimulus"    => [ "rails_get_stimulus", { detail: "standard" } ],
        "turbo"       => [ "rails_get_turbo_map", { detail: "standard" } ],
        "services"    => [ "rails_get_service_pattern", { detail: "standard" } ],
        "jobs"        => [ "rails_get_job_pattern", { detail: "standard" } ],
        "conventions" => [ "rails_get_config", { section: "conventions" } ],
        "helpers"     => [ "rails_get_helper_methods", { detail: "standard" } ],
        "env"         => [ "rails_get_config", { section: "env", detail: "summary" } ],
        "callbacks"   => [ "rails_get_callbacks", { detail: "standard" } ],
        "tests"       => [ "rails_get_test_info", { detail: "full" } ],
        "config"      => [ "rails_get_config", { section: "app" } ],
        "gems"        => [ "rails_get_config", { section: "gems" } ],
        "security"    => [ "rails_security_scan", { detail: "summary" } ]
      }.freeze

      description "Get cross-layer context in a single call - controller (and action): its source, model, routes and views; " \
        "model: model details, schema and tests; feature: the feature analysis and schema tables. " \
        "Stimulus, tests for a controller and the rest come only with include. " \
        "Use when: you need full context for implementing a feature or modifying an action. " \
        "Specify controller:\"PostsController\" action:\"create\" to get the action, its model, routes and views in one call."

      input_schema(
        properties: {
          controller: {
            type: "string",
            description: "Controller name (e.g. 'PostsController'). Returns action source, filters, strong params, routes, views."
          },
          action: {
            type: "string",
            description: "Specific action name (e.g. 'create'). Requires controller. Returns full action context."
          },
          model: {
            type: "string",
            description: "Model name (e.g. 'Post'). Returns schema, associations, validations, scopes, callbacks, tests."
          },
          feature: {
            type: "string",
            description: "Feature keyword (e.g. 'post'). Like analyze_feature but includes the schema columns of matching models."
          },
          include: {
            type: "array",
            items: { type: "string" },
            description: "Additional context to bundle: #{INCLUDE_MAP.keys.map { |key| "'#{key}'" }.join(', ')}. Appends these to any mode."
          }
        }
      )

      guide_row(
        order: 1,
        mcp: "rails_get_context(model:\"X\")",
        cli_args: "model=X",
        summary: "**Start here** - model + schema + tests in one call (controller: gives routes and views)"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(controller: nil, action: nil, model: nil, feature: nil, include: nil, server_context: nil)
        base_text = if controller && action
          controller_action_context(controller, action)
        elsif controller
          controller_context(controller)
        elsif model
          model_context(model)
        elsif feature
          feature_context(feature)
        else
          return error_response("Provide at least one of: controller, model, or feature.")
        end

        base_text = sections(base_text, *include_sections(include)) if include.is_a?(Array) && include.any?

        ctx = begin
          cached_context
        rescue StandardError
          nil
        end

        text_response(base_text, suffix: introspection_warnings_note(ctx))
      end

      # The sections that have text, with a rule between them.
      private_class_method def self.sections(*texts)
        texts.compact.reject(&:empty?).join("\n\n---\n\n")
      end

      private_class_method def self.section_text(response)
        response_text(response) unless empty?(response)
      end

      private_class_method def self.controller_action_context(controller_name, action_name)
        # Controller + action source + private methods + instance vars
        ctrl_result = compose_without_hints(GetControllers, controller: controller_name, action: action_name)
        ctrl_text = controller_text(ctrl_result, controller_name, action_name)

        # Infer model from controller
        snake = RailsAiContext::Payload.controller_route_key(cached_context, controller_name)
        model_name = snake.split("/").last.singularize.camelize

        model_text = section_text(compose(GetModelDetails, model: model_name))
        routes_text = section_text(compose(GetRoutes, controller: snake))
        view_result, view_note = controller_views(snake)
        text = sections(ctrl_text, model_text, routes_text, view_section(view_result, view_note))
        extras = []

        # Cross-reference: controller ivars vs view ivars. The action's own
        # source, the methods it calls and the before filters that run for it
        # (a scaffold's `show` is empty and set_post sets @post) are the
        # controller's half; a body this app cannot read skips the cross-check.
        action_body = action_source(controller_name, action_name)
        resolver = RailsAiContext::Introspectors::ActionResolver
        ctrl_ivars = Set.new(action_body ? resolver.assigned_ivars(action_body) : [])
        origins = action_body ? ivar_origins(controller_name, action_name, action_body) : {}
        ctrl_ivars.merge(origins.keys)
        view_ivars = Payload.view_ivars(cached_context, "#{snake}/#{action_name}")
        rendered = action_body ? rendered_with_formats(action_body) : []
        other_templates = rendered.map(&:first).uniq.reject { |t| t == action_name }
        rendered.each do |tmpl, format|
          next if tmpl == action_name

          view_ivars.merge(Payload.view_ivars(cached_context, "#{snake}/#{tmpl}", format: format))
        end
        view_ivars.merge(action_body ? resolver.rendered_ivars(action_body) : [])
        # Without the view side's section every controller ivar reads as
        # unused, so no cross-check is the honest answer.
        if Payload.section(cached_context, :view_templates)
          ivar_check = cross_reference_ivars(ctrl_ivars, view_ivars, rendered_templates: other_templates, api_only: api_only_app?,
                                                                     origins: origins.except(*(action_body ? resolver.assigned_ivars(action_body) : [])))
          extras << ivar_check if ivar_check
        end

        if RailsAiContext.configuration.hydration_enabled
          ivar_models = Hydrators::ViewHydrator.model_names((ctrl_ivars | view_ivars).to_a)
          extras << schema_hints([ ctrl_result, view_result ], ivar_models)
        end

        [ text, *extras ].reject(&:empty?).join("\n\n")
      end

      # One Schema Hints block for the models the sections' hints name and the
      # extra names, or none when a section's answer already carries a block.
      private_class_method def self.schema_hints(responses, names = [])
        return "" if responses.any? { |response| hydrated?(response) }

        names = responses.flat_map { |response| hint_models(response) } + names
        return "" if names.empty?

        Hydrators::HydrationFormatter.format(Hydrators::ModelHints.resolve(names, context: cached_context))
      end

      # The controller section. With rails_get_controllers off it is empty, so a controller
      # or an action the app does not have is answered here as that tool answers it.
      private_class_method def self.controller_text(result, name, action = nil)
        ctx = cached_context
        return response_text(result) if own_served?(GetControllers)

        key = Payload.find_controller(ctx, name)
        known = key || name.to_s.strip.casecmp?("ApplicationController")
        return response_text(not_found_response("Controller", name, Payload.app_controllers(ctx).keys.sort)) unless known

        (action && key && missing_action_text(ctx, key, action)).to_s
      end

      private_class_method def self.missing_action_text(ctx, name, action)
        controllers = Payload.controllers(ctx)
        info = controllers[name]
        return nil unless info.is_a?(Hash)

        name, info = info[:alias_of], controllers[info[:alias_of]] if controllers[info[:alias_of]].is_a?(Hash)
        actions = Array(info[:actions]).map { |a| (a.is_a?(Hash) ? a[:name] : a).to_s }
        return nil if actions.any? { |a| a.casecmp?(action.to_s) }
        return nil if RailsAiContext::Introspectors::ActionSource.unlisted_action(rails_app.root, name, action.to_s,
                                                                                 file: Payload.controller_file(ctx, name), controllers: controllers)

        GetControllers.missing_action_message(name, action, actions, ctx)
      end

      # The templates for a controller, read from the directory Rails would
      # resolve: the full controller_path, never its last segment. An app that
      # keeps a flat app/views still gets an answer, and it is labelled,
      # because those templates are not the ones this controller renders by
      # convention - on a namespaced app they belong to another component
      # entirely.
      #
      private_class_method def self.view_section(view_result, view_note)
        return nil if empty?(view_result)

        [ view_note, response_text(view_result) ].compact.join("\n")
      end

      # @return [Array(MCP::Tool::Response, String, nil)] the view section and
      #   a note naming the directory it came from
      private_class_method def self.controller_views(snake)
        namespaced = compose_without_hints(GetView, controller: snake, detail: "standard")
        return [ namespaced, "_Views from `app/views/#{snake}`._" ] unless empty?(namespaced)

        basename = snake.to_s.split("/").last
        return [ namespaced, nil ] if basename.nil? || basename == snake

        flat = compose_without_hints(GetView, controller: basename, detail: "standard")
        return [ namespaced, nil ] if empty?(flat)

        [ flat, "_No templates under `app/views/#{snake}`; these are `app/views/#{basename}`, which Rails resolves for this controller only if it sets its own view path._" ]
      end

      # The action's body out of the file the payload carried for the
      # controller - never a path rebuilt from the class name.
      private_class_method def self.action_source(controller_name, action_name)
        carried = Payload.controller_file(cached_context, controller_name)
        return nil unless carried

        source = safe_read(File.join(rails_app.root.to_s, carried))
        return nil unless source

        RailsAiContext::Introspectors::ActionResolver.method_body(source, action_name, owner: controller_name)
          &.dig(:code)
      end

      private_class_method def self.cross_reference_ivars(ctrl_ivars, view_ivars, rendered_templates: [], api_only: false, origins: {})
        return nil if ctrl_ivars.empty? && view_ivars.empty?

        lines = [ "## Instance Variable Cross-Check" ]
        all = (ctrl_ivars | view_ivars).sort

        used_label = api_only ? "used in response" : "used in view"
        missing_label = api_only ? "referenced in response but NOT set in controller" : "used in view but NOT set in controller"
        unused_label = api_only ? "not rendered in response" : "not used in view"

        missing_ivars = []
        all.each do |ivar|
          in_ctrl = ctrl_ivars.include?(ivar)
          in_view = view_ivars.include?(ivar)
          set_by = origins[ivar] ? "set by `#{origins[ivar]}`" : "set in controller"
          if in_ctrl && in_view
            lines << "- \u2713 @#{ivar} - #{set_by}, #{used_label}"
          elsif in_view && !in_ctrl
            lines << "- \u2717 @#{ivar} - #{missing_label}"
            missing_ivars << ivar
          elsif in_ctrl && !in_view
            lines << "- \u26A0 @#{ivar} - #{set_by} but #{unused_label}"
          end
        end

        # The other template runs in this request, so its ivars are this
        # action's to set, whether it renders it on success (`render :show`)
        # or on failure (`render :new`).
        if missing_ivars.any? && rendered_templates.any?
          templates = rendered_templates.map { |t| "`#{t}`" }.join(", ")
          lines << ""
          lines << "_Note: This action also renders #{templates}, so that template's instance variables are counted here: " \
                   "this action or a filter it runs has to set them._"
        end

        lines.join("\n")
      end

      # [template, format] for each template the action renders; one inside a
      # `format.json { ... }` block renders that format's template only.
      private_class_method def self.rendered_with_formats(action_body)
        found = []
        visit = lambda do |node, format, collector|
          if node.is_a?(Prism::CallNode)
            template = node.receiver.nil? && node.name == :render && rendered_template(node)
            found << [ template, format ] if template
            format = node.name.to_s if format_block?(node, collector)
            collector = RailsAiContext::RespondToBlock.collector(node.block) if node.name == :respond_to && node.block.is_a?(Prism::BlockNode)
          end
          node.compact_child_nodes.each { |child| visit.call(child, format, collector) }
        end
        visit.call(RailsAiContext::AstCache.parse_uncached(action_body).value, nil, :format)
        found.uniq
      end

      # `format.json { ... }`; `format.any(:html, :json) { ... }` names no one format.
      private_class_method def self.format_block?(call, collector = :format)
        call.block.is_a?(Prism::BlockNode) && call.arguments.nil? && RailsAiContext::RespondToBlock.collector?(call.receiver, collector)
      end

      # A string with a slash is a template path, which may sit under another controller.
      private_class_method def self.rendered_template(render)
        first = render.arguments&.arguments&.first
        if first.is_a?(Prism::KeywordHashNode)
          first = first.elements.find do |pair|
            pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == "action"
          end&.value
        end
        name = first.unescaped if first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
        name unless name.nil? || name.include?("/")
      end

      # { ivar => the method that sets it } for the before and around
      # filters that run on the action, and the methods its body calls by
      # bare name, read from the controller's file, the ancestor or concern a
      # filter comes from.
      private_class_method def self.ivar_origins(controller_name, action_name, action_body)
        ctx = cached_context
        resolver = RailsAiContext::Introspectors::ActionResolver
        root = rails_app.root.to_s
        own = controller_source(ctx, controller_name)
        chain = RailsAiContext::ActionFilters.for(ctx, controller_name, action_name, root: root)[:chain]
        named = chain.select { |f| %w[before around].include?(f[:kind].to_s) }.map { |f| [ f[:name].to_s, f ] }
        called = RailsAiContext::Introspectors::AstWalk.each(RailsAiContext::AstCache.parse_uncached(action_body).value)
          .filter_map { |node| node.name.to_s if node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) }
          .uniq.reject { |name| name == action_name }.map { |name| [ name, {} ] }

        (named + called).each_with_object({}) do |(name, filter), found|
          sources = [ [ own, controller_name ], [ controller_source(ctx, filter[:from]), filter[:from] ],
                      [ concern_source(root, filter[:from_concern]), nil ] ].select(&:first)
          body = sources.lazy.filter_map { |source, owner| own_method_body(source, name, owner) }.first
          next unless body

          resolver.assigned_ivars(body).each { |ivar| found[ivar] ||= name }
        end
      end

      # The instance method of exactly this name that the owner defines itself.
      private_class_method def self.own_method_body(source, name, owner = nil)
        resolver = RailsAiContext::Introspectors::ActionResolver
        method = resolver.own_methods_in(source, owner).find { |m| m[:scope] == :instance && m[:name] == name }
        method && resolver.body_of(source, method)&.dig(:code)
      end

      private_class_method def self.controller_source(ctx, controller_name)
        carried = controller_name && Payload.controller_file(ctx, controller_name)
        carried && safe_read(File.join(rails_app.root.to_s, carried))
      end

      private_class_method def self.concern_source(root, concern)
        path = concern && RailsAiContext::ConcernPaths.find_file(root, concern)
        path && safe_read(path)
      end

      private_class_method def self.controller_context(controller_name)
        ctrl_result = compose_without_hints(GetControllers, controller: controller_name)
        ctrl_text = controller_text(ctrl_result, controller_name)
        snake = RailsAiContext::Payload.controller_route_key(cached_context, controller_name)

        routes_text = section_text(compose(GetRoutes, controller: snake))
        view_result, view_note = controller_views(snake)
        text = sections(ctrl_text, routes_text, view_section(view_result, view_note))
        [ text, schema_hints([ ctrl_result, view_result ]) ].reject(&:empty?).join("\n\n")
      end

      private_class_method def self.model_context(model_name)
        # Normalize: try as-is, then singularized, then classified
        ctx = cached_context
        models = Payload.models(ctx)
        key = fuzzy_find_key(models.keys, model_name)

        resolved_name = key || model_name

        model_result = compose(GetModelDetails, model: resolved_name)

        # If model not found, fail fast - don't leak partial results from sub-tools.
        # A model the app has still gets its schema and tests when model details is turned off.
        served = own_served?(GetModelDetails)
        return response_text(not_found_response("Model", model_name.to_s.strip, models.keys.sort)) if key.nil? && !served
        return response_text(model_result) if empty?(model_result) && served

        table = key && models[key][:table_name]
        sections(response_text(model_result), (section_text(compose(GetSchema, table: table)) if table),
                 section_text(compose(GetTestInfo, model: resolved_name, detail: "standard")))
      end

      private_class_method def self.include_sections(includes)
        includes.uniq { |key| key.to_s.downcase }.map do |key|
          name, args = INCLUDE_MAP[key.to_s.downcase]
          next "_`include` does not take '#{echo_input(key)}'. It takes: #{INCLUDE_MAP.keys.join(', ')}._" unless name

          off = include_off_message(name, args)
          next "_#{off}_" if off

          begin
            response_text(tool_class(name).call(**args))
          rescue => e
            "_Error loading #{key}: #{e.message}_"
          end
        end
      end

      # Why the app does not serve an include's tool or config section, or nil when it does.
      private_class_method def self.include_off_message(name, args)
        section = GetConfig.section_named(args[:section]) if name == "rails_get_config"
        return section.off_message if section && !section.on?

        RailsAiContext::Server.skipped_tool_message(name) unless section ? section.served? : own_served?(tool_class(name))
      end

      private_class_method def self.feature_context(feature_name)
        # Start with full-stack feature analysis
        analyze_result = compose(AnalyzeFeature, feature: feature_name)
        parts = [ response_text(analyze_result) ]
        related = []
        matched_models = []

        # Enrich with schema columns for matching models
        ctx = begin; cached_context; rescue; nil; end
        if ctx
          models = Payload.models(ctx)
          matched_tables = Set.new

          models.each_key do |model_name|
            next unless AnalyzeFeature.feature_word_match?(model_name, feature_name) ||
                        AnalyzeFeature.feature_word_match?(models[model_name][:table_name], feature_name)
            matched_models << model_name
            table_name = models[model_name][:table_name]
            next unless table_name && matched_tables.add?(table_name)

            parts << section_text(compose(GetSchema, table: table_name))
          end

          # When the feature analysis listed no controllers (or is turned
          # off), name the controllers whose name holds the keyword.
          analyzed = own_served?(AnalyzeFeature) && !analyze_result.error? && !empty?(analyze_result)
          unless analyzed && AnalyzeFeature.matched_controllers(ctx, feature_name).any?
            related_ctrls = Payload.controllers(ctx).select { |c_name, _| AnalyzeFeature.feature_word_match?(c_name, feature_name) }
            if related_ctrls.any?
              related << "## Related Controllers (by name)"
              related_ctrls.each do |c_name, c|
                actions = (c[:actions] || []).map { |a| a.is_a?(Hash) ? a[:name] : a }.compact
                related << "- **#{c_name}** - #{actions.join(', ')}"
              end
            end
          end
        end

        text = [ sections(*parts), related.join("\n") ].reject(&:empty?).join("\n\n")
        return text unless text.empty? && !own_served?(AnalyzeFeature)

        # With rails_analyze_feature off, only model and controller names were matched.
        return "The model names that hold '#{echo_input(feature_name)}': #{matched_models.sort.join(', ')}." if matched_models.any?

        "No matches found for '#{echo_input(feature_name)}'. No model or controller name holds this keyword.#{AnalyzeFeature.model_names_hint(ctx)}"
      end
    end
  end
end
