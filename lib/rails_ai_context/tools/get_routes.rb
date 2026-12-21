# frozen_string_literal: true

module RailsAiContext
  module Tools
    class GetRoutes < BaseTool
      tool_name "rails_get_routes"
      description "Get routing table: HTTP verbs, paths, controller#action, route names. " \
        "Use when: building links/redirects, checking available endpoints, verifying route helpers exist. " \
        "Filter with controller:\"users\". The default detail names each route's helper; use detail:\"summary\" for counts or detail:\"full\" for a table with constraints."

      input_schema(
        properties: {
          controller: {
            type: "string",
            description: "Filter routes by controller name (e.g. 'users', 'api/v1/posts')."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level. summary: route counts per controller. standard: paths, actions and route helpers (default). full: a table of everything, names and constraints included."),
          limit: {
            type: "integer",
            description: "Max routes to return. Default: depends on detail level."
          },
          offset: {
            type: "integer",
            description: "Skip routes for pagination. Default: 0."
          },
          app_only: {
            type: "boolean",
            description: "Leave out the routes Rails' engines and gems draw on their own (Active Storage, Action Mailbox and its conductor, " \
                         "Turbo Native navigation, Rails' info and mailer-preview pages). Routes the app's route files declare stay, " \
                         "devise_for's and the health check's included. A controller filter searches every route. Default: true."
          }
        }
      )

      def self.framework_controller?(name)
        RailsAiContext::RouteCoverage.framework_controller?(name)
      end

      HINTED_FILTERS = 3

      GEM_DRAWN_NOTE = "_Read from source: #{RailsAiContext::RouteCoverage::GEM_DRAWN} (Active Storage, Action Mailbox, conductor) " \
                       "are read only with the app booted, so no count here includes them._"

      # The filters this controller actually runs, read the way every other
      # surface reads them, so a skipped one is never named here. The cut is
      # stated rather than silent. A filter that runs on some actions only says
      # which, so a route whose action skips it is not read as guarded by it.
      def self.filter_hint(ctrl_class, ctx)
        chain = RailsAiContext::ActionFilters.for_controller(ctx, ctrl_class, root: rails_app&.root&.to_s)
        names = chain[:chain].map { |f| "#{f[:name]}#{filter_scope(f)}" }
        return nil if names.empty?

        rest = names.size - HINTED_FILTERS
        "#{names.first(HINTED_FILTERS).join(', ')}#{rest.positive? ? " (+#{rest} more)" : ''}"
      end

      def self.filter_scope(filter)
        scope = +""
        scope << " (only: #{Array(filter[:only]).join(', ')})" if Array(filter[:only]).any?
        scope << " (except: #{Array(filter[:except]).join(', ')})" if Array(filter[:except]).any?
        scope + RailsAiContext::Serializers::SectionFacts.skip_condition_tail(filter)
      end
      private_class_method :filter_scope

      guide_row(
        order: 8,
        mcp: "rails_get_routes(controller:\"X\")",
        cli_args: "controller=X",
        summary: "Routes with code-ready helpers and controller filters inline"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      GRAPE_LIMIT = 100

      # A mounted app answers on a path and has no controller#action, so
      # no controller group can hold it. Counting it and then dropping it left
      # the one endpoint a reader was looking for named nowhere.
      private_class_method def self.mounted_apps_lines(mounted_apps, engine_routes = [], grape = {}, list_grape: true)
        lines = []
        unless mounted_apps.empty?
          lines << "" << "## Mounted Apps (#{mounted_apps.size})"
          mounted_apps.each do |app|
            row = app[:path] ? "- **#{app[:engine]}** at `#{app[:path]}`" : "- **#{app[:engine]}**"
            row += " (`#{app[:condition]}`)" if app[:condition]
            endpoints = Array(grape&.dig(app[:engine]))
            if endpoints.any? && !list_grape
              row += " (#{count_phrase(endpoints.size, "Grape endpoint")}, listed at detail:\"standard\")"
            end
            lines << row
            if list_grape
              endpoints.first(GRAPE_LIMIT).each { |endpoint| lines << "  - #{RailsAiContext::Introspectors::GrapeEndpoints.line(endpoint)}" }
              lines << "  - _#{endpoints.size - GRAPE_LIMIT} more, in #{endpoints.map { |e| e[:file] }.uniq.first(3).join(', ')}_" if endpoints.size > GRAPE_LIMIT
            end
          end
          lines << "_A mounted app's own routes are in its table, not in the count above._"
        end
        lines.concat(engine_routes_lines(engine_routes))
      end

      # Routes in an engine's table are counted apart from the app's on both tiers. Booted
      # reads the engine's whole table; static reads what the app's route files draw into it.
      private_class_method def self.engine_routes_lines(engine_routes)
        unread, drawn = Array(engine_routes).partition { |group| group[:unavailable] }
        lines = []
        lines << "" << "## Routes drawn into mounted engines" if drawn.any?
        drawn.each do |group|
          whole = group[:whole_table] ? " in the engine's whole table, gem-drawn ones included" : ""
          unexpanded = group[:dynamic_routes].to_i.positive? ? ", #{count_phrase(group[:dynamic_routes], "dynamic construct")} not expanded" : ""
          lines << "- **#{group[:engine]}**#{mounted_at(group)}: #{count_phrase(Array(group[:routes]).size, "route")}#{whole}#{unexpanded}, not in the count above"
        end
        lines << "" << "## Mounted engines whose routes were not read" if unread.any?
        unread.each do |group|
          lines << "- **#{group[:engine]}**#{mounted_at(group)}: #{RailsAiContext::Confidence.unavailable(group[:unavailable])}"
        end
        lines
      end

      # App controllers first: sorted plainly, `action_mailbox/` and
      # `active_storage/` lead the alphabet, so on an app with more
      # framework routes than the page limit the app's own would
      # paginate out of sight. Every listing that pages reads this order.
      private_class_method def self.app_first(by_controller)
        by_controller.sort_by { |ctrl, _| [ framework_controller?(ctrl) ? 1 : 0, ctrl ] }
      end

      private_class_method def self.mounted_at(group)
        at = if group[:mount] then " at `#{group[:mount]}`"
        elsif group[:mount_computed] then " at a path the routes compute"
        else " (not mounted by the app's routes)"
        end
        at += " (also #{also_mounted_at(group)})" if group[:also_mounted_at]
        at
      end

      private_class_method def self.also_mounted_at(group)
        group[:also_mounted_at].map { |path| "`#{path}`" }.join(", ")
      end

      # The routes a controller filter matches in the engines' tables, one
      # group per controller labelled with its engine, listed like the app's.
      private_class_method def self.engine_controller_groups(engine_routes, needles)
        Array(engine_routes).each_with_object({}) do |group, found|
          matches = Array(group[:routes]).select { |r| needles.any? { |n| path_segments_match?(r[:controller].to_s, n, tail: true) } }
          where = group[:mount] || group[:mount_computed] ? "" : ", not mounted by the app's routes"
          where += ", also mounted at #{also_mounted_at(group)}" if group[:also_mounted_at]
          matches.group_by { |r| r[:controller] }.each do |ctrl, rows|
            found["#{ctrl} (in #{group[:engine]}'s table#{where})"] = rows
          end
        end
      end

      def self.call(controller: nil, detail: "standard", limit: nil, offset: 0, app_only: true, server_context: nil)
        controller = nil if controller.to_s.strip.empty?
        fetch_section(:routes, subject: "Route introspection") do |routes|
          by_controller = routes[:by_controller] || {}
          offset = [ offset.to_i, 0 ].max

          # Every read of the shared cache deep-copies the whole payload, so
          # the listing reads it once and hands the copy down.
          ctx = cached_context

          # Routes with no controller#action (a mounted engine or Rack app)
          # never enter by_controller; surface their count so the
          # header's arithmetic adds up instead of silently dropping them.
          unattributed_count = routes[:unrouted_mounts] || Array(routes[:mounted_engines]).size

          # Filter out internal Rails routes by default, remembering how many
          # were dropped so headers can say the count is app-only, not the total.
          # A controller filter names the routes it wants, so it searches the
          # whole table: `controller:"active_storage/blobs"` is asked for by name.
          excluded_framework_count = 0
          if app_only && controller.nil?
            framework_ctrls = by_controller.select { |k, _| framework_controller?(k) }
            excluded_framework_count = framework_ctrls.values.sum { |actions| RailsAiContext::RouteCoverage.dedupe_put_patch_routes(actions).size }
            by_controller = by_controller.reject { |k, _| framework_controller?(k) }
          end

          # Filter by controller - accepts "posts", "PostsController", "posts_controller", "Api::V1::Posts"
          if controller
            normalized = RailsAiContext::Payload.controller_route_key(ctx, controller)
            normalized_alt = RailsAiContext::Payload.route_needle(controller)
            # Exact first, then a trailing run of segments, so a short name reaches a namespaced
            # controller. Never a substring: `orders` must not catch `orders/ai_data`.
            needles = [ normalized, normalized_alt ].map(&:to_s).reject(&:empty?)
            exact = by_controller.select { |k, _| needles.include?(k.downcase) }
            filtered = exact.any? ? exact : by_controller.select { |k, _|
              needles.any? { |n| path_segments_match?(k, n, tail: true) }
            }
            filtered = filtered.merge(engine_controller_groups(routes[:engine_routes], needles))
            if filtered.empty?
              # The whole controller list would bury the sentence saying the name matched none.
              known = by_controller.keys.reject { |k| framework_controller?(k) }.sort
              # Booted, a dynamic route has no controller, so it cannot be the one asked for.
              # Read from source, the table never holds what engines and gems draw at boot,
              # so `active_storage/blobs` matching nothing says nothing about the app.
              static = routes[:confidence] == RailsAiContext::Confidence::STATIC
              unexpanded = static ? routes[:dynamic_routes].to_i : 0
              missed = []
              missed << "#{count_phrase(unexpanded, "dynamic construct")} not expanded" if unexpanded.positive?
              missed << "#{RailsAiContext::RouteCoverage::GEM_DRAWN} not read without booting" if static
              unread = ". #{missed.join(" and ").upcase_first}, so a route for this controller may be missing from this table." if missed.any?
              return empty_response("No routes for '#{echo_input(controller)}'. Controllers: " \
                                    "#{known.first(20).join(', ')}#{" ... and #{known.size - 20} more" if known.size > 20}#{unread}")
            end
            by_controller = filtered
          end

          # Combine PUT/PATCH duplicates (Rails generates both for update routes)
          by_controller = by_controller.transform_values { |actions| RailsAiContext::RouteCoverage.dedupe_put_patch_routes(actions) }
          filtered_total = by_controller.values.sum(&:size)
          count_label = count_phrase(filtered_total, "route")
          from_source = routes[:confidence] == RailsAiContext::Confidence::STATIC && controller.nil?
          if excluded_framework_count > 0 && controller.nil?
            count_label += ", excluding #{count_phrase(excluded_framework_count, "framework route")}"
            count_label += " drawn in the app's route files" if from_source
          end
          # "engine mount" named the wrong thing: a plain Rack app attached
          # with `mount` or with `match ... to:` is not an engine, and both
          # land in this count.
          # A filtered answer is about one controller, and no mounted app
          # belongs to one.
          mounted_apps = controller ? [] : Array(routes[:mounted_engines]).select { |m| m.is_a?(Hash) && m[:engine] }
          if unattributed_count > 0 && controller.nil?
            count_label += " and #{count_phrase(unattributed_count, "mounted app")}"
          end
          # Dropping the count of what the static tier could not expand let a
          # partial list read as the whole routing table, which is the one
          # thing an unbooted answer must not do. All three detail levels share
          # this label. Gated on `controller` because the caveat is about the
          # whole table, and a filtered answer is not that.
          count_label += RailsAiContext::RouteCoverage.suffix(routes, gem_drawn: false) if controller.nil?

          case detail
          when "summary"
            # Separate app routes from framework routes for cleaner output
            app_routes = controller ? by_controller : by_controller.reject { |k, _| framework_controller?(k) }
            framework_routes = controller ? {} : by_controller.select { |k, _| framework_controller?(k) }

            lines = [ "# Routes Summary (#{count_label})", "" ]

            # Group sibling routes with identical verb patterns (e.g., bonus/*)
            signatures = app_routes.to_h do |ctrl, actions|
              [ ctrl, [ ctrl.include?("/") ? ctrl.split("/").first : nil, actions.size, actions.map { |r| r[:verb] }.sort.join(",") ] ]
            end
            siblings = signatures.values.tally
            grouped = app_routes.keys.sort.group_by do |ctrl|
              signature = signatures[ctrl]
              signature.first && siblings[signature] > 2 ? signature : ctrl
            end

            grouped.each do |_key, ctrls|
              if ctrls.size > 2
                namespace = ctrls.first.split("/").first
                actions = app_routes[ctrls.first]
                verbs = actions.map { |r| r[:verb] }.tally.map { |v, c| "#{c} #{v}" }.join(", ")
                short_names = ctrls.map { |c| c.split("/").last }
                lines << "- **#{namespace}/*** (#{short_names.join(', ')}) - #{count_phrase(actions.size, "route")} each (#{verbs})"
              else
                ctrls.each do |ctrl|
                  actions = app_routes[ctrl]
                  verbs = actions.map { |r| r[:verb] }.tally.map { |v, c| "#{c} #{v}" }.join(", ")
                  lines << "- **#{ctrl}** - #{count_phrase(actions.size, "route")} (#{verbs})"
                end
              end
            end

            # Show framework routes as a compact summary
            if framework_routes.any?
              total_fw = framework_routes.values.sum(&:size)
              fw_names = framework_routes.keys.map { |k| k.split("/").first }.uniq.join(", ")
              lines << "- _#{fw_names} framework routes: #{total_fw} total_"
            end

            lines.concat(mounted_apps_lines(mounted_apps, controller ? [] : routes[:engine_routes], routes[:grape_endpoints], list_grape: false))
            lines << "" << GEM_DRAWN_NOTE if from_source

            if routes[:api_namespaces]&.any?
              lines << "" << "API namespaces: #{routes[:api_namespaces].join(', ')}"
            end
            lines << "" << "_Use `controller:\"name\"` to see routes for a specific controller._"
            text_response(lines.join("\n"))

          when "standard"
            # List whatever survived the app_only filter. Re-splitting here
            # dropped the framework routes from the body while the header kept
            # counting them, so `app_only:false` announced 50 routes and showed
            # 24 of them.
            flat_routes = app_first(by_controller).flat_map { |ctrl, actions| actions.map { |r| r.merge(_ctrl: ctrl) } }
            page = paginate(flat_routes, offset: offset, limit: limit, default_limit: 150)

            lines = [ "# Routes (#{count_label})", "" ]
            current_ctrl = nil

            page[:items].each do |r|
              ctrl = r[:_ctrl]
              if ctrl != current_ctrl
                current_ctrl = ctrl
                # Camelizing the route key knows none of the app's acronyms,
                # so `api/v1/html_pages` missed `Api::V1::HTMLPagesController`
                # and that group printed no filters while its siblings did.
                by_key = RailsAiContext::Payload.controller_for_route_key(ctx, ctrl)
                ctrl_class = by_key ? by_key.first : "#{ctrl.camelize}Controller"
                ctrl_data = by_key ? by_key.last : ctx.dig(:controllers, :controllers, ctrl_class)
                ctrl_summary = ""
                if ctrl_data
                  filters = filter_hint(ctrl_class, ctx)
                  formats = ctrl_data[:respond_to_formats]
                  parts = []
                  parts << "filters: #{filters}" if filters
                  parts << "formats: #{formats.join(', ')}" if formats&.any?
                  ctrl_summary = " (#{parts.join(' | ')})" if parts.any?
                end
                lines << "## #{ctrl}#{ctrl_summary}"
              end

              params = RouteCoverage.path_params(r[:path])
              params_part = params.any? ? " [#{params.join(', ')}]" : ""
              helper_part = if r[:name]
                args = params.any? ? "(#{params.map { |p| p == 'id' ? '@record' : ":#{p}" }.join(', ')})" : ""
                " `#{r[:name]}_path#{args}`"
              else
                ""
              end
              condition = r[:condition] ? " (`#{r[:condition]}`)" : ""
              lines << "- `#{r[:verb]}` `#{r[:path]}` → #{r[:action]}#{helper_part}#{params_part}#{condition}"
            end

            lines.concat(mounted_apps_lines(mounted_apps, controller ? [] : routes[:engine_routes], routes[:grape_endpoints]))

            if excluded_framework_count > 0 && controller.nil?
              lines << "" << "_#{count_phrase(excluded_framework_count, "framework route")} hidden. " \
                             "Use `app_only:false` to include them._"
            end
            lines << "" << GEM_DRAWN_NOTE if from_source

            lines << "" << page[:hint] unless page[:hint].empty?
            text_response(lines.join("\n"))

          when "full"
            flat_routes = app_first(by_controller).flat_map { |ctrl, actions| actions.map { |r| r.merge(_ctrl: ctrl) } }
            page = paginate(flat_routes, offset: offset, limit: limit, default_limit: 200)

            lines = [ "# Routes Full Detail (#{count_label})", "" ]
            lines << "| Verb | Path | Controller#Action | Name |"
            lines << "|------|------|-------------------|------|"
            page[:items].each do |r|
              path = "`#{r[:path]}`"
              path += " `#{r[:constraints]}`" if r[:constraints]
              path += " (`#{r[:condition]}`)" if r[:condition]
              cells = [ r[:verb], path, "#{r[:_ctrl]}##{r[:action]}", r[:name] || "-" ]
              # A merged verb is `PATCH|PUT`, and a bare pipe splits the row.
              lines << "| #{cells.map { |cell| table_cell(cell) }.join(' | ')} |"
            end
            lines.concat(mounted_apps_lines(mounted_apps, controller ? [] : routes[:engine_routes], routes[:grape_endpoints]))
            lines << "" << GEM_DRAWN_NOTE if from_source

            if routes[:api_namespaces]&.any?
              lines << "" << "## API namespaces: #{routes[:api_namespaces].join(', ')}"
            end
            lines << "" << page[:hint] unless page[:hint].empty?
            text_response(lines.join("\n"))
          end
        end
      end
    end
  end
end
