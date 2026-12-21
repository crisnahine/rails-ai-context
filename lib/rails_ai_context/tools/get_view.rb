# frozen_string_literal: true

require "pathname"

module RailsAiContext
  module Tools
    class GetView < BaseTool
      tool_name "rails_get_view"
      description "Get view templates, partials, and their Stimulus/partial references. " \
        "Use when: editing ERB views, checking which partials a page renders, or finding Stimulus controller usage. " \
        "Filter with controller:\"posts\" for all views, or path:\"posts/index.html.erb\" for one file's content."

      input_schema(
        properties: {
          controller: {
            type: "string",
            description: "Filter views by controller name (e.g. 'posts', 'comments'). Lists all templates for that controller."
          },
          path: {
            type: "string",
            description: "Specific view path relative to app/views (e.g. 'posts/index.html.erb'). Returns full content."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level. summary: file list with line counts. standard: file list with partials/stimulus refs (default). full: template content.")
        }
      )

      guide_row(
        order: 9,
        mcp: "rails_get_view(controller:\"X\")",
        cli_args: "controller=X",
        summary: "Templates with ivars, Turbo wiring, Stimulus refs, partial locals"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(controller: nil, path: nil, detail: "standard", server_context: nil)
        data = cached_context[:view_templates]

        # The section is missing, failed or never ran (static tier). The introspector
        # reads only files, so run it here; the plain disk list is the last resort.
        if data.nil? || data[:error] || data[:unavailable]
          data = view_templates_from_disk
          return read_from_disk(controller: controller, path: path, detail: detail) unless data
        end

        templates = data[:templates] || {}
        partials = data[:partials] || {}

        # Specific path - return file content
        if path
          return read_view_file(path)
        end

        # Filter by controller (also checks partials for directories like "shared/")
        # Special case: "layouts" reads from app/views/layouts/ (excluded from normal listing)
        if controller&.downcase == "layouts"
          return list_layouts(detail)
        end

        if controller
          # Normalize: accept "PostsController", "posts", "posts_controller", "Admin::PostsController"
          ctrl_lower = RailsAiContext::Payload.controller_route_key(cached_context, controller)
          ctrl_lower_alt = controller.downcase.delete_suffix("controller")
          filtered_templates = templates.select { |k, _|
            k_down = k.downcase
            k_down.start_with?(ctrl_lower + "/") || k_down.start_with?(ctrl_lower_alt + "/")
          }
          filtered_partials = partials.select { |k, _|
            k_down = k.downcase
            k_down.start_with?(ctrl_lower + "/") || k_down.start_with?(ctrl_lower_alt + "/")
          }

          if filtered_templates.empty? && filtered_partials.empty?
            # Gate on the UNFILTERED maps, not the filter miss: an API-only
            # app can still have real views (mailer templates, most
            # commonly), so a controller filter that simply doesn't match
            # anything must not be reported as "views don't exist here".
            if templates.empty? && partials.empty?
              note = api_only_note("app/views", dir: "app/views")
              return text_response(note) if note
            end

            all_dirs = view_directories(templates, partials)
            suggestion = find_closest_match(ctrl_lower, all_dirs)
            hint = suggestion ? " Did you mean '#{suggestion}'?" : ""
            dirs_note = if all_dirs.any?
              " Directories with views: #{all_dirs.join(', ')}"
            elsif layout_files.any?
              " The app has only layouts, listed by `controller:\"layouts\"`."
            else
              " No view directories found (API-only apps typically have none)."
            end
            gem_answer = gem_lookup_response("View folder", controller, runtime_view_path(ctrl_lower))
            return gem_answer if gem_answer

            return empty_response([ "No views for '#{echo_input(controller)}'.#{hint}#{dirs_note}", static_engine_views_note, static_gem_note ].compact.join("\n\n"))
          end

          templates = filtered_templates
          partials = filtered_partials
        end

        # Unfiltered zero-template case: no controller given and the app
        # genuinely has no views anywhere (as opposed to a filter simply not
        # matching anything, handled above).
        if controller.nil? && templates.empty? && partials.empty?
          note = api_only_note("app/views", dir: "app/views")
          return text_response(note) if note
        end

        layouts = controller ? [] : layout_files

        case detail
        when "summary"
          all_dirs = view_groups(templates, partials)
          lines = views_header_lines(templates, partials, layouts, controller: controller)
          all_dirs.each do |ctrl|
            ctrl_templates = views_in_group(templates, ctrl)
            ctrl_partials = views_in_group(partials, ctrl)
            file_count = ctrl_templates.size + ctrl_partials.size
            # Skip redundant section header when filtered to a single controller
            lines << "## #{group_heading(ctrl)} (#{count_phrase(file_count, "file")})" unless controller && all_dirs.size == 1
            ctrl_templates.sort.each do |name, meta|
              parts = meta[:partials]&.any? ? " renders: #{meta[:partials].join(', ')}" : ""
              stim = meta[:stimulus]&.any? ? " stimulus: #{meta[:stimulus].join(', ')}" : ""
              comps = meta[:components]&.any? ? " components: #{meta[:components].join(', ')}" : ""
              phlex_tag = meta[:phlex] ? " [phlex]" : ""
              alternate = (note = view_alternate_of(name)) ? " #{note}" : ""
              lines << "- #{name} (#{count_phrase(meta[:lines], "line")}#{phlex_tag})#{alternate}#{parts}#{comps}#{stim}"
            end
            ctrl_partials.sort.each do |name, meta|
              alternate = (note = view_alternate_of(name)) ? " #{note}" : ""
              lines << "- #{name} (#{count_phrase(meta[:lines], "line")})#{alternate}"
            end
            lines << ""
          end
          text_response(lines.join("\n"))

        when "standard"
          # One read per template: the listing, the partial locals and the
          # hydrator below all want the same file.
          sources = Hash.new { |h, name| h[name] = read_view_content(name).first }
          metadata = Hash.new { |h, name| h[name] = extract_view_metadata(name, sources[name]) }
          # A partial is rendered from any folder, by a template or by another partial.
          renderers = (data[:templates] || {}).merge(data[:partials] || {})
          on_disk = (data[:partials] || {}).keys.to_set { |name| Introspectors::RenderCalls.canonical_name(name) }
          all_dirs = view_groups(templates, partials)
          lines = views_header_lines(templates, partials, layouts, controller: controller)

          form_builders, component_usage = form_helpers_and_components(controller, templates.keys + partials.keys, sources)
          if form_builders&.any?
            lines << "**Form builders:** #{form_builders.map { |name, count| "#{name} (#{count})" }.join(', ')}" << ""
          end
          if component_usage&.any?
            lines << "**ViewComponents:** #{component_usage.first(10).join(', ')}" << ""
          end

          all_dirs.each do |ctrl|
            ctrl_templates = views_in_group(templates, ctrl)
            ctrl_partials = views_in_group(partials, ctrl)
            next if ctrl_templates.empty? && ctrl_partials.empty?

            lines << "## #{group_heading(ctrl)}" unless controller && all_dirs.size == 1
            ctrl_templates.sort.each do |name, meta|
              detail_parts = [ view_alternate_of(name) ].compact
              extra = metadata[name]

              if meta[:phlex]
                # Phlex views: show components, helpers, stimulus, ivars
                # Prefer introspector-level data, fall back to extract_view_metadata
                components = meta[:components]&.any? ? meta[:components] : extra[:components]
                helpers = meta[:helpers]&.any? ? meta[:helpers] : extra[:helpers]
                detail_parts << "ivars: #{extra[:ivars].join(', ')}" if extra[:ivars]&.any?
                detail_parts << "components: #{components.join(', ')}" if components&.any?
                detail_parts << "helpers: #{helpers.join(', ')}" if helpers&.any?
                detail_parts << "stimulus: #{meta[:stimulus].join(', ')}" if meta[:stimulus]&.any?
                detail_parts << "turbo: #{extra[:turbo].join(', ')}" if extra[:turbo]&.any?
              else
                # ERB/Haml/Slim views: existing behavior
                detail_parts << "renders: #{meta[:partials].join(', ')}" if meta[:partials]&.any?
                detail_parts << "stimulus: #{meta[:stimulus].join(', ')}" if meta[:stimulus]&.any?
                detail_parts << "ivars: #{extra[:ivars].join(', ')}" if extra[:ivars]&.any?
                detail_parts << "turbo: #{extra[:turbo].join(', ')}" if extra[:turbo]&.any?
              end

              phlex_tag = meta[:phlex] ? " [phlex]" : ""
              details = detail_parts.any? ? " - #{detail_parts.join(' | ')}" : ""
              lines << "- **#{name}** (#{count_phrase(meta[:lines], "line")}#{phlex_tag})#{details}"
            end
            ctrl_partials.sort.each do |name, meta|
              fields = meta[:fields]&.any? ? " fields: #{meta[:fields].join(', ')}" : ""
              helpers = meta[:helpers]&.any? ? " helpers: #{meta[:helpers].join(', ')}" : ""
              locals = extract_partial_locals(name, renderers, sources, on_disk)
              locals_str = locals&.any? ? " **locals:** #{locals.join(', ')}" : ""
              alternate = (note = view_alternate_of(name)) ? " #{note}" : ""
              lines << "- #{name} (#{count_phrase(meta[:lines], "line")})#{alternate}#{fields}#{helpers}#{locals_str}"
            end
            lines << ""
          end

          # Hydrate: inject schema hints for models inferred from view instance variables
          if RailsAiContext.configuration.hydration_enabled && controller
            # The same reader the introspector uses, so the hydrator cannot
            # be handed a name the listing never showed: a bare scan read a
            # CSS `@page` rule and a handle inside a quoted string as ivars.
            all_ivars = templates.flat_map { |path, _meta| metadata[path][:ivars] }.uniq
            hydration = Hydrators::ViewHydrator.call(all_ivars, context: cached_context)
            hydration_text = hints_block(hydration)
            lines << hydration_text << "" unless hydration_text.empty?
          end

          hinted_response(lines.join("\n"), hydration)

        when "full"
          if controller
            lines = [ "# Views: #{controller}/", "", *layout_lines(controller) ]
            shortened = false
            # Combine all content first for cross-template Tailwind compression.
            # Each file is the app's source, so its secrets are filtered as
            # they are when one template is read by path.
            all_content = (templates.sort + partials.sort).map do |name, _meta|
              raw, refusal = read_view_content(name)
              next [ name, nil, refusal ] if refusal

              stripped = strip_svg(raw)
              shortened ||= stripped != raw
              [ name, RailsAiContext::Redaction.redact_source(stripped, path: name), nil ]
            end
            # A file that could not be read says so outside the fence, so the
            # reason is never shown as the file's text.
            combined = all_content.map { |name, c, refusal|
              refusal ? "## #{name}\n_Not shown: #{refusal}._\n" : "## #{name}\n```#{RailsAiContext::ViewFile.fence(name)}\n#{c}\n```\n"
            }.join("\n")
            compressed = compress_tailwind(combined)
            if shortened || compressed != combined
              lines << "_Inline SVG icons and repeated class strings are shortened here; read a file by `path:` for its exact text._" << ""
            end
            lines << compressed
            text_response(lines.join("\n"))
          else
            # List available controllers when no controller specified.
            # Directories only: the root bucket is not a name `controller:`
            # accepts, and offering it is the dead end this grouping exists to
            # end. The `path:` line below is what reaches those files.
            all_dirs = view_directories(templates, partials)
            lines = [ "# Views - Full Detail", "", "_Specify a controller to see template content:_", "" ]
            all_dirs.each do |ctrl|
              count = views_in_group(templates, ctrl).size + views_in_group(partials, ctrl).size
              lines << "- `controller:\"#{ctrl}\"` (#{count_phrase(count, "file")})"
            end
            lines << "- `controller:\"layouts\"` (#{count_phrase(layouts.size, "layout")})" if layouts.any?
            lines << "" << "_Or use `path:\"controller/action.html.erb\"` for a specific file._"
            text_response(lines.join("\n"))
          end
        end
      end

      # A template at the root of app/views belongs to no directory. Splitting
      # its key on "/" made its own filename the group name: the group matched
      # no file, the row was dropped, and the header went on counting it.
      ROOT_GROUP = "(app/views root)"

      private_class_method def self.view_group(key)
        key.include?("/") ? key.split("/").first : ROOT_GROUP
      end

      # Every group the maps hold, root last so a directory listing reads as
      # one.
      private_class_method def self.view_groups(templates, partials)
        (templates.keys + partials.keys).map { |k| view_group(k) }.uniq.sort_by { |g| [ g == ROOT_GROUP ? 1 : 0, g ] }
      end

      # The directories a reader can filter by. The root group is not one.
      private_class_method def self.view_directories(templates, partials)
        view_groups(templates, partials).reject { |g| g == ROOT_GROUP }
      end

      # A directory keeps its trailing slash; the root bucket is already
      # spelled as a phrase.
      private_class_method def self.group_heading(group)
        group == ROOT_GROUP ? group : "#{group}/"
      end

      private_class_method def self.views_in_group(map, group)
        return map.select { |k, _| !k.include?("/") } if group == ROOT_GROUP

        map.select { |k, _| k.start_with?("#{group}/") }
      end

      # The views section counts the whole app; a controller filter lists fewer views, so those are counted.
      private_class_method def self.form_helpers_and_components(controller, names, sources)
        unless controller
          views = RailsAiContext::Payload.section(cached_context, :views) || {}
          return [ views[:form_builders_detected], views[:component_usage] ]
        end

        reader = Introspectors::ViewIntrospector
        counts = Hash.new(0)
        names.each { |name| reader.form_builders_in(name, sources[name].to_s).each { |helper, count| counts[helper] += count } }
        [ reader.ranked(counts), names.flat_map { |name| reader.components_in(name, sources[name].to_s) }.uniq.sort ]
      end

      # Layouts sit outside the template and partial maps, so a heading naming
      # only those two numbers never added up to the files under app/views.
      private_class_method def self.views_header_lines(templates, partials, layouts, controller: nil)
        parts = [ count_phrase(templates.size, "template"), count_phrase(partials.size, "partial") ]
        parts << count_phrase(layouts.size, "layout") if layouts.any?

        lines = [ "# Views (#{parts.join(', ')})", "" ]
        lines << static_engine_views_note << "" if static_engine_views_note
        lines << "_Layouts are listed by `controller:\"layouts\"`._" << "" if layouts.any?
        lines + layout_lines(controller)
      end

      private_class_method def self.layout_lines(controller)
        name = controller && RailsAiContext::Payload.find_controller(cached_context, controller)
        layout = name && Introspectors::ControllerSettings.resolve(cached_context, name, root: rails_app.root.to_s)[:layout]
        layout ? [ "**Layout:** #{Introspectors::ControllerSettings.layout_phrase(layout)}", "" ] : []
      end

      # The template map excludes app/views/layouts, so the directory is the
      # only statement of what is in it. Named the way Rails looks them up, so
      # a layout another views root shadows is one layout.
      private_class_method def self.layout_files
        RailsAiContext::ViewFile.layouts(rails_app.root.to_s).map(&:last).uniq.sort
      end

      private_class_method def self.list_layouts(detail)
        files = layout_files
        return text_response("No app/views/layouts/ directory found.") if files.empty?

        lines = [ "# Layouts (#{count_phrase(files.size, "file")})", "" ]
        files.each do |relative|
          located = RailsAiContext::ViewFile.locate(rails_app.root.to_s, relative, view_locales)
          next unless located.ok?

          real = located.realpath
          if RailsAiContext::DetailLevel.full?(detail)
            content = RailsAiContext::SafeFile.read(real) || "(error reading)"
            shown = RailsAiContext::Redaction.redact_source(content, path: relative)
            lines << "## #{relative}" << "```#{RailsAiContext::ViewFile.fence(relative)}" << shown << "```" << ""
          else
            content = RailsAiContext::SafeFile.read(real) || ""
            lines << "- #{relative} (#{count_phrase(content.lines.size, "line")})"
          end
        end
        text_response(lines.join("\n"))
      end

      private_class_method def self.read_view_file(path)
        content, result = RailsAiContext::ViewFile.read(rails_app.root.to_s, path, view_locales)
        case result.refusal
        when :traversal, :outside then return error_response("Path not allowed: #{echo_input(path)}")
        when :sensitive then return error_response("Path not allowed: #{echo_input(path)} (sensitive file)")
        when :too_large then return text_response("File too large: #{path}")
        when :missing
          dir = Pathname.new(File.dirname(path.to_s.delete_prefix("app/views/"))).cleanpath.to_s
          # The folder is a name: as a glob, each `{a,b}` in it doubled the work on every view file.
          siblings = RailsAiContext::ViewFile.each(rails_app.root.to_s)
            .filter_map { |_file, relative| relative if File.dirname(relative).casecmp?(dir) }.sort.first(10)
          hint = siblings.any? ? " Files in #{dir}/: #{siblings.join(', ')}" : ""
          return empty_response([ "View not found: #{echo_input(path)}.#{hint}", static_engine_views_note ].compact.join("\n\n"))
        end
        return text_response("Could not read file: #{path}") unless content

        # A file the caller named by path is shown either way; only a
        # template is fenced as erb, because fencing a JPEG's bytes as ERB
        # said it was one.
        unless RailsAiContext::ViewFile.template?(result.relative)
          shown = RailsAiContext::Redaction.redact_source(content, path: result.relative)
          return text_response("# #{result.relative}\n\n_No template handler renders this file._\n\n```\n#{shown}\n```")
        end

        # The file as written: an agent edits the view from this text.
        content = RailsAiContext::Redaction.redact_source(content, path: result.relative)
        text_response("# #{result.relative}\n\n```#{RailsAiContext::ViewFile.fence(result.relative)}\n#{content}\n```")
      end

      # Strip inline SVG blocks - they're visual noise that buries the signal AI needs.
      # Replaces <svg ...>...</svg> with a compact placeholder.
      private_class_method def self.strip_svg(content)
        content.gsub(/<svg\b[^>]*>.*?<\/svg>/m, "<!-- svg icon -->")
      end

      # Compress repeated long Tailwind class strings so the meaningful markup stays readable.
      # Each later copy of a repeated class="..." becomes class="..." with a
      # /* .cls-N */ label, which the first copy carries too.
      private_class_method def self.compress_tailwind(content)
        class_counts = Hash.new(0)
        # Count class strings longer than 60 chars
        content.scan(/class="([^"]{60,})"/).each { |m| class_counts[m[0]] += 1 }

        # Only compress classes that appear 3+ times
        repeated = class_counts.select { |_, count| count >= 3 }
        return content if repeated.empty?

        result = content.dup
        repeated.each_with_index do |(cls, _count), idx|
          label = "/* .cls-#{idx + 1} */"
          first = true
          result.gsub!("class=\"#{cls}\"") do
            if first
              first = false
              "class=\"#{cls}\" #{label}"
            else
              "class=\"...\" #{label}"
            end
          end
        end
        result
      end

      # [text, nil], or [nil, reason] when the file was not read; the reason never stands in for the text.
      private_class_method def self.read_view_content(relative_path)
        return [ nil, "file not found" ] if relative_path.nil? || relative_path.to_s.empty?

        content, result = RailsAiContext::ViewFile.read(rails_app.root.to_s, relative_path, view_locales)
        refusal = case result.refusal
        when :sensitive then "access denied"
        when :traversal, :outside then "path not allowed"
        when :too_large then "file too large"
        when :missing then "file not found"
        else "error reading file" unless content
        end
        refusal ? [ nil, refusal ] : [ content, nil ]
      end

      # Extract instance variables and Turbo wiring from a view template
      private_class_method def self.extract_view_metadata(relative_path, content)
        return { ivars: [], turbo: [], components: [], helpers: [] } if content.nil?

        ivars = Introspectors::ViewTemplateIntrospector.ivars_in(content, path: relative_path)

        # Turbo Frame IDs and turbo_stream_from channels, from calls the template's Ruby makes
        ruby, code = Introspectors::ViewIntrospector.template_ruby(relative_path, content)
        calls = lambda do |pattern|
          ruby.to_enum(:scan, pattern).filter_map do
            match = Regexp.last_match
            match[1] unless code[match.begin(0)] == " "
          end
        end
        turbo = []
        calls.(/turbo_frame_tag\s+["']([^"']+)["']/).each { |id| turbo << "frame:#{id}" }
        calls.(/turbo_frame_tag\s+:(\w+)/).each { |id| turbo << "frame:#{id}" }
        calls.(/turbo_stream_from\s+["']([^"']+)["']/).each { |name| turbo << "stream:#{name}" }
        # A quoted name was read above. Any other first argument is its own
        # stream, even when its text sits inside a frame id or another name.
        calls.(/turbo_stream_from\s+([^,\s]+)/).each do |arg|
          val = arg.strip
          turbo << "stream:#{val}" unless val.start_with?('"') || val.start_with?("'")
        end

        result = { ivars: ivars, turbo: turbo.uniq }

        # For Phlex views (.rb), extract component renders and helper calls
        if Introspectors::ViewTemplateIntrospector.phlex_view?(relative_path, content)
          result[:components] = Introspectors::ViewTemplateIntrospector.extract_phlex_component_renders(content)
          result[:helpers] = Introspectors::ViewTemplateIntrospector.extract_phlex_helper_calls(content)
        end

        result
      rescue => e
        RailsAiContext.debug_fail(e, { ivars: [], turbo: [], components: [], helpers: [] }, label: "extract_view_metadata")
      end

      private_class_method def self.extract_partial_locals(partial_name, renderers, sources, on_disk)
        reader = Introspectors::RenderCalls
        key = reader.canonical_name(partial_name)
        locals = Set.new

        reaches = ->(name, ref) { ref && reader.partial_key(ref, File.dirname(name), on_disk) == key }

        renderers.each do |name, meta|
          next unless Array(meta[:partials]).any? { |ref| reaches.(name, ref) }

          reader.render_calls(sources[name].to_s, path: name).each do |_at, args, block|
            locals.merge(reader.render_locals(args)) if reaches.(name, reader.rendered_name(args, block: block))
          end
        end

        locals.to_a.sort
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_partial_locals")
      end

      # The view_templates section read now, or nil when there are no views
      # to read or the introspector fails again.
      private_class_method def self.view_templates_from_disk
        return nil if RailsAiContext::PathResolver.view_dirs(rails_app.root.to_s).empty?

        Introspectors::ViewTemplateIntrospector.new(rails_app).call
      rescue StandardError => e
        RailsAiContext.debug_fail(e, nil, label: "view_templates_from_disk")
      end

      private_class_method def self.read_from_disk(controller:, path:, detail:)
        if RailsAiContext::PathResolver.view_dirs(rails_app.root.to_s).empty?
          note = api_only_note("app/views", dir: "app/views")
          return text_response(note) if note

          return text_response("No app/views directory found.")
        end

        if path
          return read_view_file(path)
        end

        # This listing prints the same `controller:"layouts"` pointer the
        # payload listing does, so it has to answer it the same way.
        return list_layouts(detail) if controller&.downcase == "layouts"

        # List views from disk
        files = RailsAiContext::ViewFile.each(rails_app.root.to_s)
          .reject { |_path, relative| RailsAiContext::ViewFile.in_layouts?(relative) }
          .select { |path, _relative| RailsAiContext::ViewFile.template?(path) }
          .map { |_path, relative| relative }
          .sort

        if controller
          ctrl_lower = RailsAiContext::Payload.controller_route_key(cached_context, controller)
          ctrl_lower_alt = controller.downcase.delete_suffix("controller")
          files = files.select { |t|
            t_down = t.downcase
            t_down.start_with?(ctrl_lower + "/") || t_down.start_with?(ctrl_lower_alt + "/")
          }
        end

        templates, partials = files.partition { |f| !File.basename(f).start_with?("_") }
        lines = views_header_lines(templates, partials, controller ? [] : layout_files, controller: controller)
        lines << "_The templates could not be read, so this is the file list at any detail level; read a file by `path:` for its content._" << ""
        files.each { |f| lines << [ "- #{f}", view_alternate_of(f) ].compact.join(" - ") }
        text_response(lines.join("\n"))
      end
    end
  end
end
