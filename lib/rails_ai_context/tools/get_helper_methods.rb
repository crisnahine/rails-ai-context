# frozen_string_literal: true

require "set"

module RailsAiContext
  module Tools
    class GetHelperMethods < BaseTool
      tool_name "rails_get_helper_methods"
      description "Get the app's Rails helper modules: method signatures, the view helpers controllers declare with helper_method, " \
        "and which views call each helper. Helper modules that gems add are not listed. " \
        "Use when: finding available view helpers, checking what helper methods exist, or understanding shared view logic. " \
        "Specify helper:\"ApplicationHelper\" for full detail, or omit to list all helpers with method counts."

      input_schema(
        properties: {
          helper: {
            type: "string",
            description: "Helper module name (e.g. 'ApplicationHelper', 'UsersHelper'). Omit to list all helpers."
          },
          detail: RailsAiContext::DetailLevel.schema("Detail level. summary: names + method counts. standard: names + method signatures (default). full: method signatures + view cross-references."),
          offset: {
            type: "integer",
            description: "Skip this many helpers for pagination. Default: 0."
          },
          limit: {
            type: "integer",
            description: "Max helpers to return. Default: 50."
          }
        }
      )

      guide_row(
        order: 19,
        mcp: "rails_get_helper_methods",
        summary: "App helpers with view cross-references"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      def self.call(helper: nil, detail: "standard", offset: 0, limit: nil, server_context: nil)
        blank = blank_name_response("helper", helper)
        return blank if blank

        root = rails_app.root.to_s
        real_root = File.realpath(root).to_s
        helper_dirs = PathResolver.dirs_for(root, "app/helpers")
        max_size = RailsAiContext.configuration.max_file_size
        # The places dirs_for looked, extra_app_paths and code roots included.
        searched = PathResolver.search_patterns(root, "app/helpers").map { |pattern| "#{pattern}/" }

        if helper_dirs.empty?
          # "not found" invites an agent to add helpers to an app that chose
          # not to have any.
          note = api_only_note("app/helpers", dir: "app/helpers")
          return text_response(note) if note

          # A helper_method in a controller hands the views a helper too, so an app
          # with no helper files still has helpers to list.
          declared = declared_helper_methods(real_root) unless helper
          if declared.blank?
            return text_response("No helpers directory found. Searched #{searched.to_sentence(two_words_connector: " and ", last_word_connector: " and ")}.")
          end
        end

        real_helper_dirs = helper_dirs.map { |d| File.realpath(d).to_s }
        helper_files = helper_dirs.flat_map { |d| safe_glob(d, "**/*.rb", real_root) }.uniq.sort.select do |path|
          source = RailsAiContext::SafeFile.read(path)
          source.nil? || Introspectors::HelperNames.view_helper?(source, path, real_helper_dirs.find { |d| path.start_with?("#{d}/") } || File.dirname(path))
        end

        declared ||= declared_helper_methods(real_root) unless helper
        if helper_files.empty? && declared.blank?
          return text_response("No helper files found in #{searched.to_sentence(two_words_connector: " or ", last_word_connector: " or ")}.")
        end

        # Specific helper - full detail
        if helper
          return show_helper(helper, helper_files, real_helper_dirs, real_root, max_size, detail)
        end

        # List all helpers
        list_helpers(helper_files, real_helper_dirs, real_root, detail, declared, offset: offset, limit: limit)
      end

      # A helper lives under app/helpers, a pack, an in-repo engine or a
      # configured extra path; only its path under whichever one holds it
      # carries the namespace.
      private_class_method def self.relative_under(file_path, helper_dirs)
        dir = helper_dirs.find { |d| file_path.start_with?("#{d}#{File::SEPARATOR}") }
        dir ? file_path.delete_prefix("#{dir}#{File::SEPARATOR}") : File.basename(file_path)
      end

      # Module name from the path under app/helpers, so nested helpers keep
      # their namespace (admin/dashboard_helper.rb => Admin::DashboardHelper).
      # app/helpers/concerns is its own autoload root (railties globs
      # "{*,*/concerns}"), so concerns/formattable.rb defines Formattable,
      # not Concerns::Formattable.
      # The constant the file declares wins over the path, as in a plugin's namespaced helper.rb.
      private_class_method def self.module_name_for(file_path, helper_dirs)
        path_name = relative_under(file_path, helper_dirs).delete_prefix("concerns/").delete_suffix(".rb").camelize
        Introspectors::DeclaredConstant.named(RailsAiContext::SafeFile.read(file_path), path_name)
      end

      private_class_method def self.show_helper(name, helper_files, helper_dirs, root, max_size, detail)
        # Find by module name (with or without namespace) or file name.
        # Exact relative-path matches win before basename fallbacks so a
        # top-level DashboardHelper isn't shadowed by admin/dashboard_helper.
        # The app's acronyms decide the path, and this process has none of
        # them, so paths are compared the way DeclaredConstant compares them.
        underscore = name.underscore.delete_suffix("_helper")
        names = [ name, "#{underscore}_helper" ]
        on_path = ->(path) { names.any? { |n| Introspectors::DeclaredConstant.path_for?(path, n) } }
        matches = helper_files.select { |f| module_name_for(f, helper_dirs).casecmp?(name) }
        matches = helper_files.select { |f| on_path.call(relative_under(f, helper_dirs).delete_suffix(".rb")) } if matches.empty?
        if matches.empty?
          names << underscore
          matches = helper_files.select { |f| on_path.call(File.basename(f, ".rb")) }
        end
        file_path = matches.first

        unless file_path
          available = helper_files.map { |f| module_name_for(f, helper_dirs) }.uniq
          return gem_lookup_response("Helper", name, runtime_helper_path(name) || runtime_constant_path(name)) ||
            not_found_response("Helper", name, available,
              recovery_tool: "Call rails_get_helper_methods() to see all helpers", note: static_gem_note(name, kind: "helper"))
        end

        if File.size(file_path) > max_size
          return text_response("Helper file too large: #{file_path} (#{File.size(file_path)} bytes, max: #{max_size})")
        end

        source = RailsAiContext::SafeFile.read(file_path)
        return text_response("Could not read helper file: #{file_path}") unless source
        relative_path = file_path.sub("#{root}/", "")
        module_name = module_name_for(file_path, helper_dirs)

        lines = [ "# #{module_name}", "" ]
        lines << "**File:** `#{relative_path}` (#{count_phrase(source.lines.size, "line")})"

        # Two roots can hold the same relative path, so one module name can have
        # more than one file behind it. Everything below is this file only.
        # A basename selector also matches same-named helpers in other
        # namespaces; those declare a different module, so they are named
        # apart rather than counted as this one.
        same_module, other_modules = matches.partition { |f| module_name_for(f, helper_dirs) == module_name }
        if same_module.size > 1
          others = same_module.drop(1).map { |f| "`#{f.sub("#{root}/", "")}`" }
          lines << "**Also defined in:** #{others.join(', ')}"
        end
        if other_modules.any?
          named = other_modules.map { |f| "`#{module_name_for(f, helper_dirs)}` (`#{f.sub("#{root}/", "")}`)" }
          lines << "**Same file name, different module:** #{named.join(', ')}"
        end

        # Parse method signatures
        methods = view_callable(source)
        if methods.any?
          lines << "" << "## Methods (#{methods.size})"
          methods.each { |m| lines << "- `#{m}`" }
        else
          lines << "" << "_No public methods defined._"
        end

        # For standard/full: show included modules
        if detail != "summary"
          included = included_modules(source)
          if included.any?
            lines << "" << "## Includes"
            included.each { |i| lines << "- #{i}" }
          end
        end

        # For full detail: cross-reference with views
        if RailsAiContext::DetailLevel.full?(detail)
          method_names = methods.map { |m| m.split("(").first }
          if method_names.any?
            view_refs = find_view_references(method_names, root)
            if view_refs.any?
              lines << "" << "## View References"
              view_refs.each do |method_name, views|
                view_list = views.first(5).join(", ")
                more = views.size > 5 ? " +#{views.size - 5} more" : ""
                lines << "- `#{method_name}` used in: #{view_list}#{more}"
              end
            else
              lines << "" << "_No view references found for these helper methods._"
            end
          end
        end

        # Cross-reference hints, to the views and the controller the helper is
        # named for, and only those the app has: ApplicationHelper has no
        # controller of its own to send the reader to.
        route_key = relative_under(file_path, helper_dirs).delete_suffix(".rb").delete_suffix("_helper")
        views = RailsAiContext::PathResolver.view_dirs(root).any? { |dir| Dir.exist?(File.join(dir, route_key)) }
        controller = Payload.controller_for_route_key(cached_context, route_key)&.first
        add_next_hint(lines, (pointer("rails_get_view", %(controller:"#{route_key}"), "for views") if views),
                      (pointer("rails_get_controllers", %(controller:"#{controller}"), "for controller") if controller))

        text_response(lines.join("\n"))
      end

      private_class_method def self.list_helpers(helper_files, helper_dirs, root, detail, declared, offset: 0, limit: nil)
        helpers_data = helper_files.filter_map do |file_path|
          relative = file_path.sub("#{root}/", "")
          module_name = module_name_for(file_path, helper_dirs)

          source = RailsAiContext::SafeFile.read(file_path)
          methods = source ? view_callable(source) : []

          {
            name: module_name,
            path: relative,
            methods: methods,
            method_count: methods.size
          }
        end

        sorted = helpers_data.sort_by.with_index { |h, i| [ -h[:method_count], i ] }
        page = paginate(sorted, offset: offset, limit: limit, default_limit: 50)

        lines = [ "# Helpers (#{helpers_data.size})", "" ]

        case detail
        when "summary"
          page[:items].each do |h|
            lines << "- **#{h[:name]}** - #{count_phrase(h[:method_count], "method")}"
          end
          lines << "- **helper_method in controllers** - #{count_phrase(declared.size, "method")}" if declared.any?
          lines << "" << "_Use `helper:\"Name\"` for method signatures._"

        when "standard", "full"
          page[:items].each do |h|
            lines << "## #{h[:name]} (`#{h[:path]}`)"
            if h[:methods].any?
              h[:methods].each { |m| lines << "- `#{m}`" }
            else
              lines << "- _(no public methods)_"
            end
            lines << ""
          end
          append_declared(lines, declared)
        end

        if detail == "full"
          locked = booted_app? ? [] : locked_gem_helpers(root)
          if locked.any?
            lines << "## Framework Helpers" << "_Named from the gems the lockfile holds; the helpers were not read from the gems._"
            lines.concat(locked) << ""
          end

          lines << if booted_app?
            "_Helper modules that gems or on_load hooks add are not listed here; the helper_method names they declare are, read from the running app._"
          elsif locked.any?
            "_Other helpers that gems or on_load hooks add are not listed here._"
          else
            "_Helpers that gems or on_load hooks add are not listed here._"
          end
          lines << "_Use `helper:\"Name\"` with `detail:\"full\"` for view cross-references._"
        end

        lines << "" << page[:hint] unless page[:hint].empty?
        text_response(lines.join("\n"))
      end

      # View helpers a gem ships, by its lockfile name, with the versions that ship them when not all do.
      LOCKED_GEM_HELPERS = [
        [ "Turbo", "turbo-rails", %w[turbo_frame_tag turbo_stream_from turbo_stream] ],
        # Pagy 43 moved its helpers onto the @pagy object (@pagy.series_nav, @pagy.info_tag).
        [ "Pagy", "pagy", %w[pagy_nav pagy_info], "< 43" ],
        [ "Kaminari", "kaminari", %w[paginate page_entries_info] ],
        [ "WillPaginate", "will_paginate", %w[will_paginate page_entries_info] ],
        [ "SimpleForm", "simple_form", %w[simple_form_for simple_fields_for] ],
        [ "Pundit", "pundit", %w[policy pundit_user] ],
        [ "CanCanCan", "cancancan", %w[can? cannot?] ],
        [ "MetaTags", "meta-tags", %w[set_meta_tags display_meta_tags] ],
        [ "Shakapacker", "shakapacker", %w[asset_pack_path asset_pack_url image_pack_path image_pack_url] ],
        [ "Webpacker", "webpacker", %w[asset_pack_path asset_pack_url image_pack_path image_pack_url], ">= 6.0.0.beta.1" ],
        [ "Webpacker", "webpacker", %w[asset_pack_path asset_pack_url], "< 6.0.0.beta.1" ],
        [ "Vite", "vite_rails", %w[vite_asset_path vite_asset_url], ">= 3.0.9" ],
        [ "Vite", "vite_rails", %w[vite_asset_path], "< 3.0.9" ]
      ].freeze
      DEVISE_PATTERN = "names follow each `devise_for` scope: `current_<scope>`, `<scope>_signed_in?`, `<scope>_session`"
      private_constant :LOCKED_GEM_HELPERS, :DEVISE_PATTERN

      # The helper names the gems the lockfile holds ship at their locked versions.
      def self.locked_gem_helper_names(root)
        lock = GemLock.for(root)
        LOCKED_GEM_HELPERS.each_with_object(Set.new) do |(_label, gem_name, names, bound), found|
          version = lock.version(gem_name)
          found.merge(names) if version && ships?(version, bound)
        end
      end

      # Static only: one line per locked gem, its helper names checked against the locked version.
      private_class_method def self.locked_gem_helpers(root)
        lock = GemLock.for(root)
        lines = lock.present?("devise") ? [ "- **Devise:** #{devise_helpers}" ] : []
        LOCKED_GEM_HELPERS.each do |label, gem_name, names, bound|
          version = lock.version(gem_name)
          lines << "- **#{label}:** #{names.map { |name| "`#{name}`" }.join(', ')}" if version && ships?(version, bound)
        end
        lines
      end

      private_class_method def self.ships?(version, bound)
        bound.nil? || Gem::Requirement.new(bound).satisfied_by?(Gem::Version.new(version))
      rescue ArgumentError
        false
      end

      # Devise names its helpers by each devise_for mapping, so only a scope the routes spell gives a name.
      private_class_method def self.devise_helpers
        scopes = Introspectors::RouteIntrospector.new(rails_app).devise_scopes
        names = scopes.compact.flatten.uniq.flat_map { |scope| [ "current_#{scope}", "#{scope}_signed_in?", "#{scope}_session" ] }
        return "#{DEVISE_PATTERN}; no `devise_for` scope was read here" if names.empty?

        listed = names.map { |name| "`#{name}`" }.join(", ")
        scopes.include?(nil) ? "#{listed}; for a `devise_for` not read here, #{DEVISE_PATTERN}" : listed
      rescue StandardError => e
        RailsAiContext.debug_fail(e, DEVISE_PATTERN, label: "devise_helpers")
      end

      private_class_method def self.append_declared(lines, declared)
        return if declared.empty?

        lines << "## Declared in controllers with helper_method (#{declared.size})"
        declared.each do |d|
          lines << "- `#{d[:name]}` (#{d[:owner]}#{", `#{d[:path]}`" if d[:path]})#{Serializers::SectionFacts.origin_tag(d[:origin])}"
        end
        lines << ""
      end

      private_class_method def self.included_modules(source)
        Introspectors::AstWalk.each(AstCache.parse_string(source).value).flat_map do |node|
          next [] unless node.is_a?(Prism::CallNode) && node.name == :include && node.receiver.nil?

          Array(node.arguments&.arguments).map { |arg| arg.slice.gsub(/\s+/, " ") }
        end
      end

      private_class_method def self.view_callable(source)
        Introspectors::ActionResolver.public_methods_in(source, module_function: true)
          .map { |m| Introspectors::ActionResolver.signature(m) }.uniq
      end

      # The names `helper_method` hands the views, which a template calls and is never passed.
      def self.helper_method_names(root)
        declared_helper_methods(File.realpath(root).to_s).to_set { |d| d[:name] }
      rescue SystemCallError
        Set.new
      end

      # Every helper_method the views get: the app's own source, and booted, what the running app declares.
      private_class_method def self.declared_helper_methods(real_root)
        declared = controller_helper_methods(real_root)
        declared + runtime_helper_methods(declared, real_root)
      end

      # What `helper_method` in a controller, or in a lib module a controller includes, hands
      # the views that controller renders. Only a file that names the macro is walked, once.
      private_class_method def self.controller_helper_methods(real_root)
        controllers = PathResolver.dirs_for(real_root, "app/controllers").flat_map do |dir|
          real_dir = File.realpath(dir).to_s
          safe_glob(dir, "**/*.rb", real_root).sort.map do |path|
            relative = path.delete_prefix("#{real_dir}/").delete_prefix("concerns/").delete_suffix(".rb")
            [ path, relative.camelize, nil ]
          end
        end
        lib = LibModules.new(real_root)
        declared = controllers.flat_map { |entry| declared_helpers(real_root, entry, lib) }
        declared + lib.found.flat_map { |entry| declared_helpers(real_root, entry, nil) }
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "controller_helper_methods")
      end

      # Booted: the app base is read too, since a gem's on_load hook declares its helpers on the framework base.
      # Each controller's own come from a context another call already built; building one here costs seconds.
      private_class_method def self.runtime_helper_methods(declared, root)
        return [] unless booted_app?

        named = declared.map { |d| d[:name] }
        base = Introspectors::EagerLoad.constant("ApplicationController")
        found = base.is_a?(Class) ? [ [ "ApplicationController", Introspectors::RuntimeRegistries.helper_methods(base, named, root) ] ] : []
        found += Payload.app_controllers(built_context || {}).map { |name, info| [ name, Array(info.is_a?(Hash) ? info[:runtime_helper_methods] : nil) ] }
        found.flat_map { |owner, helpers| helpers.map { |h| { name: h[:name], owner: owner, path: h[:label], origin: h } } }
             .reject { |h| named.include?(h[:name]) }.uniq { |h| h[:name] }
      rescue StandardError => e
        RailsAiContext.debug_fail(e, [], label: "runtime_helper_methods")
      end

      # The helper_method names one file declares; with `lib`, also notes the lib modules it includes.
      # A module kept in its outer constant's file comes with its node's range, and only calls inside it count.
      private_class_method def self.declared_helpers(real_root, (path, name, range), lib)
        source = RailsAiContext::SafeFile.read(path) or return []
        listeners = {}
        listeners[:calls] = -> { Introspectors::Listeners::GenericMacroListener.new(:helper_method, any_receiver: true) } if source.include?("helper_method")
        listeners[:mixins] = Introspectors::Listeners::MixinsListener if lib&.may_include?(source)
        return [] if listeners.empty?

        result = Introspectors::SourceIntrospector.walk_source(source, listeners)
        lib&.note(result[:mixins])
        calls = Array(result[:calls])
        calls = calls.select { |call| call[:offset] && range.cover?(call[:offset]) } if range
        names = calls.flat_map { |call| Array(call[:args]).map(&:to_s) }.uniq
        owner = range ? name : Introspectors::DeclaredConstant.named(source, name)
        names.map { |helper| { name: helper, owner: owner, path: path.delete_prefix("#{real_root}/") } }
      end

      # The lib modules the controllers include, as [path, constant, range]; concerns are read as controllers already.
      # shortcut: one level, lib only; a module those modules include is not followed.
      class LibModules
        attr_reader :found

        def initialize(real_root)
          @real_root = real_root
          @dirs = PathResolver.dirs_for(real_root, "lib")
          @segments = @dirs.flat_map { |dir| Dir.glob("**/*.rb", base: dir) }.to_set { |file| PathResolver.loose_key(File.basename(file, ".rb")) }
          @lookups = {}
          @found = []
        end

        # A prefilter before the parse: the source mixes something in and names a constant a lib file could hold, wherever it is written.
        def may_include?(source)
          return false if @segments.empty? || !source.match?(/\b(?:include|prepend)\b/)

          source.scan(/\b[A-Z][\w:]*/).any? { |written| written.split("::").any? { |segment| @segments.include?(PathResolver.loose_key(segment)) } }
        end

        def note(mixins)
          Array(mixins).each do |mixin|
            next unless %i[include prepend].include?(mixin[:macro])

            # Controllers share most candidates, so each is looked up once.
            found = Introspectors::DeclaredConstant.lookup(mixin[:name], nesting: Introspectors::DeclaredConstant.record_nesting(mixin), exists: lambda do |candidate|
              @lookups.fetch(candidate) { @lookups[candidate] = lookup(candidate) || false }
            end)
            hit = found && @lookups[found]
            @found << hit if hit && !@found.include?(hit)
          end
        end

        private

        def lookup(constant)
          own = path_for(constant)
          return [ own, constant, nil ] if own

          outer = constant.rpartition("::").first
          path = !outer.empty? && path_for(outer)
          node = path && Introspectors::DeclaredConstant.module_node(AstCache.parse(path).value, constant)
          node && [ path, constant, node.location.start_offset...node.location.end_offset ]
        end

        def path_for(constant)
          found = PathResolver.constant_file(@dirs, constant)
          path = found && File.realpath(found)
          path if path && RailsAiContext::SafePath.contained?(path, @real_root)
        end
      end
      private_constant :LibModules

      private_class_method def self.find_view_references(method_names, real_root)
        # A strict locals comment (Rails 7.1 on) makes each name it declares a local, which a bare read never sends to a helper.
        strict = Introspectors::RailsVersion.at_least?(Introspectors::RailsVersion.of(real_root), "7.1")
        views = markup_views(real_root).filter_map do |real, relative|
          content = RailsAiContext::SafeFile.read(real)
          next unless content

          declared = strict ? Array(GetPartialInterface.extract_magic_comment_locals(content)) : []
          [ relative, template_ruby(content, real).flat_map { |ruby| called_names(ruby, declared) }.to_set ]
        end

        method_names.each_with_object({}) do |method_name, references|
          matching_views = views.filter_map { |relative, names| relative if names.include?(method_name) }
          references[method_name] = matching_views if matching_views.any?
        end
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "find_view_references")
      end

      # The Ruby a markup template runs, in sources that each parse alone: ERB compiled, the HAML or Slim
      # code joined, and each line those readers could not split, parsed alone.
      # shortcut: HAML and Slim code carries no `end`, so a block there keeps its locals to the template's end.
      private_class_method def self.template_ruby(content, path)
        pieces = RailsAiContext::MarkupSource.pieces(content, path)
        return [ RailsAiContext::ErbSource.compiled(content) ] unless pieces

        code, whole = pieces.partition { |_, ruby| ruby }
        [ code.map(&:first).join("\n"), *whole.map(&:first) ]
      end

      # The names the template's Ruby calls on the view, as Prism scopes its locals: a block parameter or an
      # assignment makes a bare read a local, and a strict local is one where Ruby would read a local.
      private_class_method def self.called_names(ruby, strict_locals)
        Introspectors::AstWalk.each(AstCache.parse_string(ruby).value).filter_map do |node|
          next unless node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
          next if node.variable_call? && strict_locals.include?(node.name.to_s)

          node.name.to_s
        end
      end

      # Every markup view across the app's views roots, as [realpath, name it renders by].
      private_class_method def self.markup_views(real_root)
        dirs = PathResolver.view_dirs(real_root)
        real_dirs = Hash.new { |cache, dir| cache[dir] = File.realpath(dir) }
        RailsAiContext::ViewFile.each(real_root, RailsAiContext::ViewFile::MARKUP_GLOB).filter_map do |path, relative|
          real = safe_glob_realpath(path, real_dirs[RailsAiContext::ViewFile.root_for(path, dirs)], real_root)
          [ real, relative ] if real
        end
      end
    end
  end
end
