# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetControllers < BaseTool
      tool_name "rails_get_controllers"
      description "Get controller details: actions, before_action filters, strong params, and parent class. " \
        "Use when: adding/modifying controller actions, checking what filters apply, or reading action source code. " \
        "Filter with controller:\"PostsController\", drill into action:\"create\" for source code with line numbers."

      input_schema(
        properties: {
          controller: {
            type: "string",
            description: "Optional: specific controller name (e.g. 'PostsController'). Omit for all controllers."
          },
          action: {
            type: "string",
            description: "Specific action name (e.g. 'index', 'create'). Requires controller. Returns the action source code and applicable filters."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level for controller listing. summary: names + action counts. standard: names + action list (default). full: everything. Ignored when specific controller is given."),
          limit: {
            type: "integer",
            description: "Max controllers to return when listing. Default: 50."
          },
          offset: {
            type: "integer",
            description: "Skip this many controllers for pagination. Default: 0."
          }
        }
      )

      guide_row(
        order: 4,
        mcp: "rails_get_controllers(controller:\"X\", action:\"Y\")",
        cli_args: "controller=X action=Y",
        summary: "Action source + inherited filters + render map + private methods"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(controller: nil, action: nil, detail: "standard", limit: nil, offset: 0, server_context: nil)
        fetch_section(:controllers, subject: "Controller introspection") do |data|
          controllers = data[:controllers] || {}

          # Every read of the shared cache deep-copies the whole payload, so
          # the listing reads it once and hands the copy down.
          ctx = cached_context

          # Specific controller - always full detail (searches ALL controllers including framework)
          if controller
            # Payload owns the name-to-key rule, so this tool and the
            # rails-ai-context://controllers resource answer a name the same
            # way. The raw string stays the fallback for a key this hash lacks.
            key = Payload.find_controller(ctx, controller) || controller
            info = controllers[key]
            unless info
              return text_response(application_controller_answer(ctx, controllers)) if key.casecmp?("ApplicationController")

              constant = controller.end_with?("Controller") ? controller : "#{controller.camelize}Controller"
              gem_answer = gem_lookup_response("Controller", controller, runtime_constant_path(constant))
              return gem_answer if gem_answer

              recovery = "Call rails_get_controllers(detail:\"summary\") to see all controllers"
              return not_found_response("Controller", controller, Payload.app_controllers(ctx).keys.sort,
                recovery_tool: data[:unread_engine] ? "#{unread_engine_line(data)} #{recovery}" : recovery, note: static_gem_note(constant, kind: "controller"))
            end
            return error_response("Error inspecting #{key}: #{info[:error]}") if info[:error]

            chosen = resolution_note(controller, key)
            # Specific action - return source code
            if action
              answer = format_action_source(key, info, action)
              return chosen ? marked_response("#{chosen}\n\n#{response_text(answer)}", response_meta(answer)) : answer
            end

            text, hydration = format_controller(key, info, ctx)
            return hinted_response([ chosen, text ].compact.join("\n\n"), hydration)
          end

          app_controllers = Payload.app_controllers(ctx)

          # Pagination
          all_names = app_controllers.keys.sort
          page = paginate(all_names, offset: offset, limit: limit, default_limit: 50)
          paginated_names = page[:items]

          if paginated_names.empty? && page[:total] > 0
            return text_response(page[:hint])
          end

          pagination_hint = page[:hint].empty? ? "" : "\n#{page[:hint]}"

          # Listing mode
          case detail
          when "summary"
            lines = listing_header(page, data, action)
            paginated_names.each do |name|
              info = app_controllers[name]
              action_count = info[:actions]&.size || 0
              phrase = Serializers::SectionFacts.unread_marker(info) || count_phrase(action_count, "action")
              lines << "- **#{name}** - #{phrase}"
            end
            lines << "" << "_Use `controller:\"Name\"` for full detail._#{pagination_hint}"
            text_response(lines.join("\n"))

          when "standard"
            lines = listing_header(page, data, action)
            paginated_names.each do |name|
              info = app_controllers[name]
              lines << "- **#{name}** - #{Serializers::SectionFacts.actions_phrase(info)}"
            end
            lines << "" << "_Use `controller:\"Name\"` for filters and strong params, or `detail:\"full\"` for everything._#{pagination_hint}"
            text_response(lines.join("\n"))

          when "full"
            lines = listing_header(page, data, action)

            # Group sibling controllers that share the same parent and identical structure
            paginated_ctrl = app_controllers.select { |k, _| paginated_names.include?(k) }
            grouped = paginated_ctrl.keys.sort.group_by do |name|
              info = app_controllers[name]
              parent = resolved_parent(name, info, ctx)
              # Group by parent + actions + filters + params fingerprint
              if parent && parent != "ApplicationController"
                actions_sig = info[:actions]&.sort&.join(",")
                # The group renders one member's filter line for all of them,
                # so whatever that line prints has to tell the fingerprints
                # apart: a filter's own condition, and a skip's constraints.
                filters_sig = info[:filters]&.map { |f|
                  "#{f[:kind]}:#{f[:name]}#{filter_sig(f)}"
                }&.sort&.join(",")
                params_sig = Serializers::SectionFacts.strong_param_names(info).sort.join(",")
                # The rescue, rate limit and Turbo Stream lines are one
                # member's too, so a member with its own must not fold in.
                extras_sig = (Serializers::SectionFacts.rescue_handler_lines(info) + listing_extra_lines(info)).join(",")
                "#{parent}|#{actions_sig}|#{filters_sig}|#{params_sig}|#{extras_sig}"
              else
                name # unique key = no grouping
              end
            end

            grouped.each do |_key, names|
              # Only a parent other than ApplicationController gives a key
              # members share, so every group of three or more has one.
              if names.size > 2
                # Compress group: show once with all names
                info = app_controllers[names.first]
                parent = resolved_parent(names.first, info, ctx)
                lines << "## #{group_heading(names)}"
                lines << "- Members: #{names.join(', ')}"
                lines << "- Inherits: #{parent}"
                lines.concat(actions_lines(info))
                lines.concat(Serializers::SectionFacts.controller_summary_lines(
                  info, rescue_handlers: true, ctx: ctx, name: names.first, root: rails_app&.root&.to_s
                ))
                lines.concat(listing_extra_lines(info))
                lines << ""
              else
                names.each do |name|
                  info = app_controllers[name]
                  lines << "## #{name}"
                  lines.concat(actions_lines(info))
                  lines.concat(Serializers::SectionFacts.controller_summary_lines(
                    info, rescue_handlers: true,
                    ctx: ctx, name: name, root: rails_app&.root&.to_s
                  ))
                  lines.concat(listing_extra_lines(info))
                  lines << ""
                end
              end
            end
            lines << pagination_hint unless pagination_hint.empty?
            text_response(lines.join("\n"))
          end
        end
      end

      # The static walk stores the superclass as the source spells it, so two
      # namespaces that each define a BaseController arrive spelled the same.
      # The rendered chain resolves it, so the key has to resolve it too, and
      # against the full set the chain walk uses: an excluded base class is
      # still an ancestor.
      private_class_method def self.resolved_parent(name, info, ctx)
        Introspectors::ActionResolver.resolve_entry_name(
          Payload.controllers(ctx), info[:parent_class], name
        )
      end

      # The full listing's lines after the summary, for a lone controller and a group alike.
      # An inherited limit is named with its base in the controller's own detail.
      private_class_method def self.listing_extra_lines(info)
        lines = []
        own_limits = Array(info[:rate_limits]).reject { |limit| limit[:from] }
        lines << "- Rate limit: #{own_limits.map { |limit| limit[:text] }.join('; ')}" if own_limits.any?
        lines << "- Turbo Stream actions: #{info[:turbo_stream_actions].join(', ')}" if info[:turbo_stream_actions]&.any?
        lines
      end

      private_class_method def self.listing_header(page, data, action = nil)
        lines = [ "# Controllers (#{page[:total]})", "" ]
        # An action is one controller's, and the listing used to come back as
        # though none had been asked for.
        lines.push("_`action:\"#{action.to_s.truncate(60)}\"` names an action of one controller, so it needs `controller:` too; this is the listing._", "") if action
        lines.push(unread_engine_line(data), "") if data[:unread_engine]
        lines
      end

      # The formats the controller answers: its respond_to blocks, and a
      # template of another format beside its views, which Rails renders for
      # that format with no respond_to at all: an app's products/index.json.jbuilder
      # answers products.json, yet the line read "html, turbo_stream". A
      # plain html-only controller gets no line.
      private_class_method def self.formats_phrase(info, ctx, name)
        declared = Array(info[:respond_to_formats]).map(&:to_s)
        route_key = Payload.controller_route_key(ctx, name)
        templates = RailsAiContext::PathResolver.view_dirs(rails_app.root.to_s).flat_map do |dir|
          RailsAiContext::PathResolver.glob(dir, File.join(route_key, "*")).filter_map do |path|
            base = File.basename(path)
            parts = base.split(".")
            next if base.start_with?("_") || parts.size < 3 || !File.file?(path)

            [ parts[-2].sub(/\+.*\z/, ""), base ]
          end
        end
        extra = templates.reject { |format, _| declared.include?(format) || format == "html" }
                         .group_by(&:first).map { |format, found| "#{format} (#{found.map(&:last).sort.join(', ')})" }
        shown = declared + extra
        shown.any? ? shown.join(", ") : nil
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "formats_phrase")
      end

      # A bare name that matched a namespaced controller: `UsersController`
      # answered for Admin::UsersController without a word that it had.
      private_class_method def self.resolution_note(asked, key)
        return nil unless key.include?("::") && !asked.to_s.include?("::") && !asked.to_s.include?("/")

        "_There is no top-level `#{asked.to_s.truncate(60)}`; this is `#{key}`, the controller that name matches._"
      end

      # ApplicationController is every controller's base and no listed
      # controller of its own, so asking for it answered "not found" though
      # the app has one. What it declares is read off a controller that
      # inherits it.
      private_class_method def self.application_controller_answer(ctx, controllers)
        root = rails_app.root.to_s
        child = controllers.keys.sort_by { |name| [ name.count(":"), name ] }
                           .find { |name| controllers[name].is_a?(Hash) && controllers[name][:parent_class].to_s.delete_prefix("::") == "ApplicationController" }
        lines = [ "# ApplicationController", "" ]
        unless child
          lines << "The base the app's controllers inherit from. No controller read here inherits it directly, so what it declares is not read."
          undeclared = undeclared_filters_line([])
          lines.push("", undeclared) if undeclared
          lines.concat(base_rescue_lines)
          return lines.join("\n")
        end

        lines << "The base the app's controllers inherit from, not listed as a controller of its own. What it declares reaches every controller that inherits it; as #{child} reads it:"
        filters = RailsAiContext::ActionFilters.for_controller(ctx, child, root: root)[:inherited].select { |f| f[:from].to_s == "ApplicationController" }
        lines.push("", "## Filters", *filters.map { |f| filter_line(f) }) if filters.any?
        settings = RailsAiContext::Introspectors::ControllerSettings.resolve(ctx, child, root: root)[:settings].select { |s| s[:from].to_s == "ApplicationController" }
        lines.push("", "## Settings", *settings.map { |s| "- `#{s[:text]}`#{" _(through #{s[:via]})_" if s[:via]}" }) if settings.any?
        as_written = Array(ctx.dig(:controllers, :base_as_written, "ApplicationController"))
        lines.push("", "## Strong Params", *as_written.map { |sp| as_written_line(sp) }) if as_written.any?
        lines.push("", "_It declares no filter or setting the controllers below it inherit._") if filters.empty? && settings.empty?
        undeclared = undeclared_filters_line(filters.map { |f| f[:name].to_s })
        lines.push("", undeclared) if undeclared
        lines.concat(base_rescue_lines)
        lines.push("", "_Next: `rails_get_controllers(controller:\"#{child}\")` for a controller that inherits it_")
        lines.join("\n")
      end

      private_class_method def self.live_application_controller
        return nil unless booted_app?

        base = RailsAiContext::Introspectors::EagerLoad.constant("ApplicationController")
        base if base.is_a?(Class) && base.respond_to?(:_process_action_callbacks)
      end

      # Booted: what the running chain holds beyond the filters the source declares, a gem's on_load hook's included.
      private_class_method def self.undeclared_filters_line(declared)
        return STATIC_FILTERS if RailsAiContext.static_tier?

        base = live_application_controller or return nil

        root = rails_app.root.to_s
        located = Object.const_source_location("ApplicationController")&.first
        own_file = located && RailsAiContext::PortablePath.relativize(located, root)
        origins = RailsAiContext::Introspectors::RuntimeRegistries.undeclared_filters(base, declared, own_file, root)
        return nil if origins.empty?

        by = origins.group_by { |o| o[:added_by] }.sort_by { |gem, _| gem ? [ 0, gem ] : [ 1, "" ] }
                    .map { |gem, list| "#{list.size} #{gem ? "added by #{gem}" : "read from the running app"}" }
        "_Its running filter chain holds #{count_phrase(origins.size, "filter")} it does not declare, and " \
          "#{origins.one? ? "it reaches" : "they reach"} every controller below it: #{by.join(", ")}._"
      rescue StandardError => e
        RailsAiContext.debug_fail(e, nil, label: "undeclared_filters_line")
      end

      # An on_load hook's rescue_from lands on the framework base, so only the running class shows it; Rails' own are left out.
      private_class_method def self.base_rescue_lines
        base = live_application_controller or return []
        handlers = RailsAiContext::Introspectors::RuntimeRegistries.rescue_handlers(base, [], rails_app.root.to_s)
        return [] if handlers.empty?

        [ "", "## Rescue Handlers", "_Read from the running class; each reaches every controller below it._",
          *Serializers::SectionFacts.rescue_handler_lines(rescue_from: handlers).map { |line| "- `rescue_from` #{line}" } ]
      rescue StandardError => e
        RailsAiContext.debug_fail(e, [], label: "base_rescue_lines")
      end

      private_class_method def self.unread_engine_line(data)
        "The engine at `#{data[:unread_engine]}` is not read unbooted, so its controllers are not listed; boot the app to read them."
      end

      # A class that defines no action of its own is an answer, and dropping
      # the line left it reading as a walk that did not look. An unread entry
      # already gets a line of its own, so it is not said twice.
      private_class_method def self.actions_lines(info)
        return [] if Serializers::SectionFacts.unread_marker(info)

        [ "- Actions: #{Serializers::SectionFacts.actions_phrase(info)}" ]
      end

      # The group's filter line prints an active filter's `if:`, `unless:`
      # and condition, and a skip's constraints decide its tail. `only:` and
      # `except:` on an active filter are never rendered there.
      private_class_method def self.filter_sig(filter)
        own = ":#{filter[:if]}:#{filter[:unless]}:#{filter[:condition]}"
        return own unless filter[:skipped]

        "#{own}:skipped:#{filter[:only]}:#{filter[:except]}"
      end

      # A compressed group is headed by the namespace every member is really
      # in, and never by one taken from a single member's own class name. With
      # no namespace to name - a group of top-level controllers has none - the
      # heading names a member, because a count alone identifies nothing and
      # two such groups in one document would carry the same heading.
      private_class_method def self.group_heading(names)
        shared = shared_namespace(names)
        count = count_phrase(names.size, "controller")
        return "#{shared.join('::')}::* (#{count})" unless shared.empty?

        "#{names.first} and #{count_phrase(names.size - 1, "like it", plural: "like it")} (#{count})"
      end

      private_class_method def self.shared_namespace(names)
        names.map { |name| name.split("::")[0..-2] }.reduce do |common, segments|
          common.zip(segments).take_while { |a, b| a == b }.map(&:first)
        end
      end

      private_class_method def self.runtime_action(info, action_name)
        Array(info[:runtime_actions]).find { |a| a[:name].to_s == action_name.to_s }
      end

      # An action only the running class holds: where it is defined, and who added it.
      private_class_method def self.runtime_place(info, action_name)
        runtime = runtime_action(info, action_name)
        return "" unless runtime

        "#{" (`#{runtime[:label]}`)" if runtime[:label]}#{Serializers::SectionFacts.origin_tag(runtime)}"
      end

      def self.missing_action_message(controller_name, action_name, actions, ctx = cached_context)
        "Action '#{echo_input(action_name)}' not found in #{controller_name}#{runtime_built_clause(ctx, controller_name)}. " \
          "Available: #{actions.join(', ')}"
      end

      # Static, the calls in the controller's class body that build methods only running them names.
      def self.runtime_built_clause(ctx, controller_name)
        return "" unless RailsAiContext.static_tier?

        file = RailsAiContext::Payload.controller_file(ctx, controller_name)
        source = file && safe_read(rails_app.root.join(file).to_s)
        RailsAiContext::NegativeClaim.clause(RailsAiContext::Introspectors::ActionPresence.runtime_builders(source, controller_name),
                                             RailsAiContext::Introspectors::ActionPresence::BUILT_WHY)
      end

      private_class_method def self.format_action_source(controller_name, info, action_name)
        # An alias is the same class: its actions are read from the controller it names.
        target = info[:alias_of] && RailsAiContext::Payload.controllers(cached_context)[info[:alias_of]]
        return format_action_source(info[:alias_of], target, action_name) if target.is_a?(Hash) && !target[:alias_of]

        actions = info[:actions] || []
        # Case-insensitive action lookup for consistency with other tools
        action_name = actions.find { |a| a.to_s.downcase == action_name.to_s.downcase }&.to_s || action_name.to_s
        carried = RailsAiContext::Payload.controller_file(cached_context, controller_name)
        # Rails counts a public method a concern or a parent controller gives
        # among this controller's actions, though the listing takes one only
        # where a route names it.
        unlisted = nil
        unless actions.map(&:to_s).include?(action_name)
          unlisted = RailsAiContext::Introspectors::ActionSource.unlisted_action(rails_app.root, controller_name, action_name,
            file: carried, controllers: RailsAiContext::Payload.controllers(cached_context))
          unless unlisted
            return empty_response(missing_action_message(controller_name, action_name, actions))
          end

          action_name = unlisted[:name]
        end

        source_path = carried ? rails_app.root.join(carried) : nil
        source = source_path && safe_read(source_path.to_s)

        applicable = RailsAiContext::ActionFilters.for(cached_context, controller_name, action_name, source: source,
          root: rails_app.root.to_s)

        # Extract source code with line numbers
        source_with_lines = unlisted || (source && extract_method_with_lines(source_path, action_name, source: source,
          owner: controller_name))
        # An action from a concern or a parent controller has no def in this file.
        source_with_lines ||= RailsAiContext::Introspectors::ActionSource.find(rails_app.root, controller_name,
          action_name, file: carried, controllers: RailsAiContext::Payload.controllers(cached_context))
        elsewhere = source_with_lines&.dig(:file)
        elsewhere = nil if elsewhere == carried

        lines = [ "# #{controller_name}##{action_name}", "" ]
        lines << "**File:** `#{carried}`" if carried
        parent = source_with_lines&.dig(:owner)
        lines << "**Inherited:** from #{parent}, defined in `#{source_with_lines[:file]}`." if parent && parent != controller_name
        lines << "**Not listed:** #{RailsAiContext::Introspectors::ActionSource::UNLISTED_NOTE}" if unlisted

        if applicable.values.any?(&:any?)
          lines << "" << "## Applicable Filters"
          applicable[:chain].each { |f| lines << filter_line(f) }
          applicable[:skipped].each { |name| lines << "- ~~#{name}~~ _(skipped)_" }
        end

        # Each snippet is parsed once, for the params its filters reach and for the schema hints.
        snippet_trees = Hash.new { |memo, code| memo[code] = RailsAiContext::AstCache.parse_uncached(code) }
        filter_codes = applicable[:chain].filter_map { |f|
          extract_method_with_lines(source_path, f[:name].to_s, source: source, owner: controller_name)&.dig(:code)
        }.uniq
        # The code this action runs besides its own, for its schema hints at the end.
        reached = source ? filter_codes.dup : []

        if source_with_lines
          span = "lines #{source_with_lines[:start_line]}-#{source_with_lines[:end_line]}"
          lines << "" << "## Source (#{elsewhere ? "`#{elsewhere}`, #{span}" : span})"
          lines << "```ruby" << redacted(source_with_lines[:code], elsewhere || carried) << "```"

          # A snippet is parsed once here and kept out of the shared cache, which holds whole files.
          tree = RailsAiContext::AstCache.parse_uncached(source_with_lines[:code])
          ivars = RailsAiContext::Introspectors::ActionResolver.assigned_ivars(source_with_lines[:code], tree: tree)
          lines << "" << "## Instance Variables" << ivars.map { |v| "- `@#{v}`" }.join("\n") if ivars.any?

          called_methods = detect_called_private_methods(tree, source_path, source: source, owner: controller_name)
          reached.concat(called_methods.map { |pm| pm[:code] })
          if called_methods.any?
            lines << "" << "## Private Methods Called"
            called_methods.each do |pm|
              lines << "### #{pm[:name]} (lines #{pm[:start_line]}-#{pm[:end_line]})"
              lines << "```ruby" << redacted(pm[:code], carried) << "```"
            end
          end

          # Render map: redirects, renders, and side effects
          render_map = extract_render_map(source_with_lines[:code], tree, context: source)
          if render_map[:redirects].any? || render_map[:renders].any?
            lines << "" << "## Render Map"
            render_map[:redirects].each { |r| lines << "- **Redirect:** #{redacted(r, carried)}" }
            render_map[:renders].each { |r| lines << "- **Render:** #{redacted(r, carried)}" }
          end
          if render_map[:side_effects].any?
            lines << "" << "## Side Effects"
            render_map[:side_effects].each { |s| lines << "- #{redacted(s, carried)}" }
          end
        elsif (runtime = runtime_action(info, action_name))
          defined_at = runtime[:label] ? ", defined at `#{runtime[:label]}`" : ""
          lines << "" << "No `def #{action_name}` in the file defines it: the running class holds it#{defined_at}" \
                         "#{Serializers::SectionFacts.origin_tag(runtime)}."
          routes = RailsAiContext::RouteCoverage.all_by_controller(cached_context[:routes] || {})[
            RailsAiContext::Payload.controller_route_key(cached_context, controller_name)].to_a.select { |r| r[:action].to_s == action_name }
          lines << "" << "## Routes" << routes.map { |r| "- `#{r[:verb]} #{r[:path]}`" }.join("\n") if routes.any?
        else
          lines << "" << "_Could not extract source code. File: #{carried || "not recorded for #{controller_name}"}_"
        end

        # One action's answer used to carry every strong-params method in the
        # controller, so `create_params`' permit list read as the fields
        # `deactivate` accepts.
        action_params = params_methods_for_action(info[:strong_params], source_with_lines, applicable,
          tree: tree, filter_trees: filter_codes.lazy.map { |code| snippet_trees[code] })

        if action_params.any?
          lines << "" << "## Strong Params"
          action_params.each do |sp|
            if sp.is_a?(Hash)
              lines << "### #{sp[:name]}#{params_origin(sp)}"
              if sp[:as_written]
                lines << "- #{as_written_calls(sp)}"
              elsif sp[:unrestricted]
                lines << "- #{UNRESTRICTED}"
              else
                lines << "- requires: `:#{sp[:requires]}`" if sp[:requires]
                lines << "- permits: #{sp[:permits].map { |p| "`:#{p}`" }.join(', ')}" if sp[:permits]&.any?
                sp[:nested]&.each do |key, fields|
                  members = fields.is_a?(Hash) ? fields.map { |inner, v| permit_field_text({ inner => v }) } : fields.map { |f| permit_field_text(f, braced: true) }
                  lines << "- nested `#{key}:` #{members.map { |m| "`#{m}`" }.join(', ')}"
                end
                sp[:arrays]&.each { |a| lines << "- array: `#{a}: []`" }
                sp[:hashes]&.each { |h| lines << "- hash: `#{h}: {}`" }
                sp[:computed]&.each { |key, source| lines << "- nested, computed: `#{key}: #{source}`" }
              end
              body = extract_method_with_lines(source_path, sp[:name], source: source, owner: controller_name)
              reached << body[:code] if body
              lines << "```ruby" << redacted(body[:code], carried) << "```" if body
            else
              body = extract_method_with_lines(source_path, sp, source: source, owner: controller_name)
              if body
                reached << body[:code]
                lines << "```ruby" << redacted(body[:code], carried) << "```"
              else
                lines << "- `#{sp}`"
              end
            end
          end
        end

        # Hydrate with schema hints for models referenced in this action: its
        # source, the filters and private methods it runs, its strong params.
        # The whole file named models only other actions touch, and those
        # could push the action's own past hydration_max_hints.
        if RailsAiContext.configuration.hydration_enabled
          trees = [ tree, *reached.uniq.map { |code| snippet_trees[code] } ]
          hydration = Hydrators::ControllerHydrator.call_trees(trees, context: cached_context)
          hydration_text = hints_block(hydration)
          lines << "" << hydration_text unless hydration_text.empty?
        end

        hinted_response(lines.join("\n"), hydration)
      end

      # Detect private methods called within an action's source
      private_class_method def self.detect_called_private_methods(tree, source_path, source: nil, owner: nil)
        return [] unless File.exist?(source_path)
        return [] if File.size(source_path) > RailsAiContext.configuration.max_file_size

        candidates = Introspectors::AstWalk.each(tree.value)
          .filter_map { |node| node.name.to_s if node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) }.uniq

        full_source = source || RailsAiContext::SafeFile.read(source_path) || ""
        private_methods = Introspectors::ActionResolver.private_methods_from_source(full_source, owner: owner)
          .map { |m| m.split("(").first }

        called = candidates & private_methods
        called.filter_map do |method_name|
          body = extract_method_with_lines(source_path, method_name, source: source, owner: owner)
          next unless body
          { name: method_name, code: body[:code], start_line: body[:start_line], end_line: body[:end_line] }
        end.first(5) # Limit to 5 to avoid overwhelming response
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_called_private_methods")
      end

      # The params methods this action can reach: the ones its own body names,
      # plus the ones the filters that run before it name. With no source to
      # read, every method stays - a shorter list would be a guess.
      private_class_method def self.params_methods_for_action(strong_params, action_source, applicable, tree: nil, filter_trees: [])
        entries = Array(strong_params)
        return entries if entries.empty? || action_source.nil?

        filter_names = (applicable[:own] + applicable[:inherited]).filter_map { |f| f[:name].to_s }
        trees = [ tree || RailsAiContext::AstCache.parse_uncached(action_source[:code].to_s), *filter_trees ]
        reachable = filter_names.to_set
        trees.each do |parsed|
          Introspectors::AstWalk.each(parsed.value) do |node|
            reachable << node.name.to_s if node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
          end
        end

        entries.select do |sp|
          name = sp.is_a?(Hash) ? sp[:name].to_s : sp.to_s
          name.empty? || reachable.include?(name)
        end
      end

      UNRESTRICTED = "**WARNING:** `params.permit!` - all parameters allowed"

      private_class_method def self.params_origin(entry)
        " _(from #{entry[:from]})_" if entry[:from]
      end

      private_class_method def self.as_written_line(entry)
        "- `#{entry[:name]}`#{params_origin(entry)} #{as_written_calls(entry)}"
      end

      private_class_method def self.as_written_calls(entry)
        "shown as written, what it permits is not expanded: #{entry[:as_written].map { |call| "line #{call[:line]} `#{call[:text]}`" }.join("; ")}"
      end

      private_class_method def self.params_unread_line(origin)
        if origin[:added_by]
          "_Its `permitted_params` is built by #{origin[:added_by]} (`#{origin[:label]}`); the call that sets its params is not read._"
        else
          "_Its params are set by a call in `#{origin[:label]}` and are not read._"
        end
      end

      # One field of a permit list as Ruby spells it: `:name`, `[...]`, `key: [...]`, `key: {}` or `key: { ... }`, braced inside a list.
      private_class_method def self.permit_field_text(field, braced: false)
        return "[#{field.map { |f| permit_field_text(f, braced: true) }.join(', ')}]" if field.is_a?(Array)
        return ":#{field}" unless field.is_a?(Hash)

        key, value = field.first
        text = if value.is_a?(Hash)
          value.empty? ? "#{key}: {}" : "#{key}: { #{value.map { |inner, v| permit_field_text({ inner => v }) }.join(', ')} }"
        else
          "#{key}: [#{value.map { |f| permit_field_text(f, braced: true) }.join(', ')}]"
        end
        braced ? "{ #{text} }" : text
      end

      private_class_method def self.filter_line(filter)
        line = "- `#{filter[:kind]}` **#{filter[:name]}**#{Serializers::SectionFacts.filter_origin(filter)}"
        line += " (only: #{filter[:only].join(', ')})" if filter[:only]&.any?
        line += " (except: #{filter[:except].join(', ')})" if filter[:except]&.any?
        line + Serializers::SectionFacts.filter_condition_tail(filter)
      end

      # Extract render map from action source: redirects, renders, and side effects
      # context is the controller's whole source, whose before_actions name the records an action's ivars hold.
      private_class_method def self.extract_render_map(code, tree = RailsAiContext::AstCache.parse_uncached(code), context: nil)
        redirects, renders = render_and_redirect_calls(tree)
        side_effects = []
        # The job and service tools' own test of a database write, so the three tools agree on one line.
        writes = Introspectors::SideEffects.write_calls(tree.value, side_effect_scope,
          context: context && RailsAiContext::AstCache.parse_string(context).value).to_set.compare_by_identity
        enqueues = Introspectors::SourceCalls.enqueue_calls(code, enqueue_helpers, tree: tree).group_by { |hit| hit[:line] }
        calls = Introspectors::AstWalk.each(tree.value)
          .select { |node| node.is_a?(Prism::CallNode) && node.receiver }
          .group_by { |node| node.location.start_line }

        (calls.keys | enqueues.keys).sort.each do |number|
          Array(calls[number]).each do |call|
            effect = side_effect_text(call, writes)
            side_effects << effect if effect
          end
          Array(enqueues[number]).each { |hit| side_effects << "#{hit[:receiver]}.#{hit[:name]}" }
        end

        { redirects: redirects.uniq, renders: renders.uniq, side_effects: side_effects.uniq }
      rescue => e
        RailsAiContext.debug_fail(e, { redirects: [], renders: [], side_effects: [] }, label: "extract_render_map")
      end

      # `@post.save`, `Post.where(...).update_all`, `user.increment_logins!`, `Mailer.welcome(u).deliver_later`, or nil
      # for any other call. writes holds the calls SideEffects reads as a database write.
      private_class_method def self.side_effect_text(call, writes)
        name = call.name.to_s
        verb = case name
        when /\Aincrement_\w+!?\z/ then name
        when /\Adeliver(_later|_now)?!?\z/ then "deliver#{Regexp.last_match(1)}"
        else name.delete_suffix("!") if writes.include?(call) || unproven_record_write?(call)
        end
        "#{call.receiver.slice.squish}.#{verb}" if verb
      end

      # current_user, or an @post a parent controller's filter sets, is a record this file cannot prove.
      # Hash, Array and params answer delete too often to count it there.
      UNPROVEN_RECORD_WRITES = (Introspectors::SideEffects::NEEDS_RECORD - %w[delete delete!]).freeze

      private_class_method def self.unproven_record_write?(call)
        UNPROVEN_RECORD_WRITES.include?(call.name.to_s) && !Introspectors::SideEffects.non_record?(call.receiver)
      end

      # Each render and redirect_to call as the source writes its arguments.
      # Lines were matched one at a time and their ends trimmed, which cut the
      # brace closing a block in `render json: accounts.map { ... }` and the
      # parenthesis closing `t(".created")` in a redirect's notice.
      private_class_method def self.render_and_redirect_calls(parsed)
        redirects = []
        renders = []
        tree = parsed.value
        action = tree.statements.body.first.then { |node| node.name if node.is_a?(Prism::DefNode) }
        # format_var is the parameter of the respond_to block the node sits in, nil outside one.
        visit = lambda do |node, format_var|
          if node.is_a?(Prism::CallNode) && node.receiver.nil? && node.arguments
            case node.name
            when :redirect_to then redirects << redirect_text(node.arguments.arguments)
            when :render then renders << "render #{node.arguments.slice.squish}"
            end
          elsif action && implicit_format_render?(node, format_var)
            # `format.turbo_stream` with no block renders the action's own
            # template for that format, a render no `render` call names.
            renders << "render :#{action}, formats: :#{node.name} (implicit, from `#{format_var}.#{node.name}`)"
          end
          format_var = respond_to_parameter(node) || format_var
          node.compact_child_nodes.each { |child| visit.call(child, format_var) }
        end
        visit.call(tree, nil)
        [ redirects, renders ]
      end

      RESPONSE_FORMATS = %i[html json xml js turbo_stream csv text].freeze

      # `response.json` on an HTTP response is no format line: only the respond_to block's own parameter is.
      private_class_method def self.implicit_format_render?(node, format_var)
        node.is_a?(Prism::CallNode) && RailsAiContext::RespondToBlock.collector?(node.receiver, format_var) &&
          RESPONSE_FORMATS.include?(node.name) && node.arguments.nil? && node.block.nil?
      end

      # The name a `respond_to` block gives its format collector, or nil for any other node.
      private_class_method def self.respond_to_parameter(node)
        return unless node.is_a?(Prism::CallNode) && node.name == :respond_to && node.receiver.nil? && node.block.is_a?(Prism::BlockNode)

        RailsAiContext::RespondToBlock.collector(node.block)
      end

      # `redirect_to target (notice: ..., alert: ...)`: the flash it sets, and
      # none of the status or other options beside it.
      private_class_method def self.redirect_text(arguments)
        options, target = arguments.partition { |arg| arg.is_a?(Prism::KeywordHashNode) }
        flash = options.flat_map(&:elements).filter_map do |pair|
          key = pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) ? pair.key.unescaped : nil
          "#{key}: #{pair.value.slice.squish}" if %w[notice alert].include?(key)
        end
        "redirect_to #{target.map { |arg| arg.slice.squish }.join(", ")}#{" (#{flash.join(', ')})" if flash.any?}"
      end

      # Source as it is shown: every secret in it filtered, as search_code and
      # get_edit_context show the same lines.
      private_class_method def self.redacted(code, path)
        RailsAiContext::Redaction.redact_source(code, path: path)
      end

      private_class_method def self.extract_method_with_lines(file_path, method_name, source: nil, owner: nil)
        unless source
          return nil unless file_path && File.exist?(file_path)
          return nil if File.size(file_path) > RailsAiContext.configuration.max_file_size
        end
        RailsAiContext::Introspectors::ActionResolver.method_body(
          source || RailsAiContext::SafeFile.read(file_path) || "", method_name, owner: owner
        )
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "extract_method_with_lines")
      end

      STATIC_FILTERS = "_Static tier: only the filters the source declares; a filter a gem or an on_load hook adds is read only with the app booted._"

      # @return [Array(String, HydrationResult, nil)] the document and its schema hints
      private_class_method def self.format_controller(name, info, ctx)
        lines = [ "# #{name}", "" ]
        lines << "**Alias of:** `#{info[:alias_of]}`, the same class under a second name" if info[:alias_of]
        lines << "**Parent:** `#{resolved_parent(name, info, ctx)}`" if info[:parent_class]
        lines << "**API controller:** yes" if info[:api_controller]
        formats = formats_phrase(info, ctx, name)
        lines << "**Formats:** #{formats}" if formats
        declared = RailsAiContext::Introspectors::ControllerSettings.resolve(ctx, name, root: rails_app.root.to_s)
        lines << "**Layout:** #{RailsAiContext::Introspectors::ControllerSettings.layout_phrase(declared[:layout])}" if declared[:layout]

        lines << "" << "## Actions"
        built = runtime_built_clause(ctx, name)
        lines << if info[:actions]&.any?
          info[:actions].map { |a| "- `#{a}`#{runtime_place(info, a)}" }.join("\n")
        else
          "#{Serializers::SectionFacts.actions_phrase(info)}#{built}"
        end
        lines << "_Only the actions the source names#{built}._" if info[:actions]&.any? && !built.empty?

        chain = RailsAiContext::ActionFilters.for_controller(ctx, name, root: rails_app.root.to_s)
        if chain.values.any?(&:any?)
          lines << "" << "## Filters"
          chain[:chain].each { |f| lines << filter_line(f) }
          chain[:skipped].each { |skipped| lines << "- ~~#{skipped}~~ _(skipped)_" }
        end
        lines << "" << STATIC_FILTERS if RailsAiContext.static_tier?
        if info[:concerns_unread]&.any?
          lines << "" << "_#{RailsAiContext::Confidence::UNAVAILABLE} " \
                         "#{CountPhrase.call(info[:concerns_unread].size, "included module")} not read, " \
                         "so a filter declared there would be missing from this list: #{info[:concerns_unread].join(', ')}_"
        end

        if info[:strong_params]&.any?
          lines << "" << "## Strong Params"
          info[:strong_params].each do |sp|
            if sp.is_a?(Hash) && sp[:as_written]
              lines << as_written_line(sp)
            elsif sp.is_a?(Hash)
              permits_summary = (Array(sp[:permits]).map { |p| ":#{p}" } +
                                 Array(sp[:nested]).map { |key, fields| permit_field_text({ key => fields }) } +
                                 Array(sp[:arrays]).map { |key| "#{key}: []" } +
                                 Array(sp[:hashes]).map { |key| "#{key}: {}" } +
                                 Array(sp[:computed]).map { |key, source| "#{key}: #{source}" }).join(", ")
              shape = if sp[:unrestricted]
                " #{UNRESTRICTED}"
              else
                "#{sp[:requires] ? " (requires: :#{sp[:requires]})" : ""}#{permits_summary.empty? ? "" : " permits: #{permits_summary}"}"
              end
              lines << "- `#{sp[:name]}`#{params_origin(sp)}#{shape}"
            else
              lines << "- `#{sp}`"
            end
          end
        end
        if info[:params_unread]
          lines.push("", "## Strong Params") unless info[:strong_params]&.any?
          lines << params_unread_line(info[:params_unread])
        end

        if declared[:settings].any?
          lines << "" << "## Settings"
          declared[:settings].each do |setting|
            origin = [ ("from #{setting[:from]}" unless setting[:from] == name), ("through #{setting[:via]}" if setting[:via]) ].compact
            lines << "- `#{setting[:text]}`#{" _(#{origin.join(' ')})_" if origin.any?}"
          end
        end

        # Rescue handlers
        if info[:rescue_from]&.any?
          lines << "" << "## Rescue Handlers"
          Serializers::SectionFacts.rescue_handler_lines(info).each { |r| lines << "- `rescue_from` #{r}" }
        end

        # Rate limiting
        limits = Array(info[:rate_limits]).map { |limit| "#{limit[:text]}#{" _(from #{limit[:from]})_" if limit[:from]}" }
        if limits.one?
          lines << "" << "**Rate limit:** #{limits.first}"
        elsif limits.any?
          lines << "" << "**Rate limits:**"
          limits.each { |limit| lines << "- #{limit}" }
        end

        # Turbo Stream actions
        if info[:turbo_stream_actions]&.any?
          lines << "" << "## Turbo Stream Actions"
          info[:turbo_stream_actions].each { |a| lines << "- `#{a}`" }
        end

        # Hydrate with schema hints for models referenced in this controller
        carried = RailsAiContext::Payload.controller_file(ctx, name)
        if RailsAiContext.configuration.hydration_enabled && carried
          hydration = Hydrators::ControllerHydrator.call(rails_app.root.join(carried).to_s, context: ctx)
          hydration_text = hints_block(hydration)
          lines << "" << hydration_text unless hydration_text.empty?
        end

        # Cross-reference hints. The route key is the controller's path, which
        # the class name does not reproduce wherever an inflection is in play.
        ctrl_path = RailsAiContext::Payload.controller_route_key(ctx, name)
        # The model is a guess off the path, so it is only offered when the
        # payload carries one by that name.
        model_name = RailsAiContext::Introspectors::TableName.model_for(
          ctrl_path.split("/").last.singularize.camelize, nil, RailsAiContext::Payload.models(ctx)
        )
        # The full path, which is the directory Rails resolves templates in:
        # the basename reads another component's views on a namespaced app.
        add_next_hint(lines, pointer("rails_get_routes", %(controller:"#{ctrl_path}"), "for routes"),
                      (pointer("rails_get_model_details", %(model:"#{model_name}"), "for model") if model_name),
                      pointer("rails_get_view", %(controller:"#{ctrl_path}"), "for views"), lines: true)

        [ lines.join("\n"), hydration ]
      end
    end
  end
end
