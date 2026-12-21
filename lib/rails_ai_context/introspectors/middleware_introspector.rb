# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Discovers custom Rack middleware in app/middleware/ and detects
    # middleware inserted via initializers.
    class MiddlewareIntrospector < Base
      extend StaticTier
      static_tier :alternate_source

      # Only what the files say: the app's own middleware, the insertions its
      # config makes, the exceptions app and config.ru. The stack and the count come from
      # app.middleware, and answering them from a rescue reported an app
      # with no middleware at all rather than an app nobody could ask.
      def static_call
        inserted = detect_middleware_from_initializers
        {
          custom_middleware: discover_custom_middleware(inserted),
          middleware_from_initializers: inserted,
          exceptions_app: exceptions_app,
          rackup: rackup.presence,
          unavailable_sections: %w[middleware_stack middleware_count]
        }.compact
      end

      # @return [Hash] custom middleware files and middleware stack analysis
      def call
        inserted = detect_middleware_from_initializers
        custom = discover_custom_middleware(inserted)
        {
          custom_middleware: custom,
          middleware_stack: extract_middleware_stack,
          middleware_count: middleware_count(custom),
          middleware_from_initializers: inserted,
          exceptions_app: exceptions_app,
          rackup: rackup.presence
        }.compact
      end

      private

      MIDDLEWARE_DIRS = %w[app/middleware lib/middleware].freeze

      def discover_custom_middleware(inserted)
        exceptions_class = @exceptions_app_name
        from_dirs = MIDDLEWARE_DIRS.flat_map { |dir| middleware_files(File.join(root, dir)) }
                                   .reject { |entry| exceptions_class && entry[:class_name] == exceptions_class }
        from_dirs + inserted_middleware_files(inserted, from_dirs)
      end

      # An app keeps its middleware wherever it likes: the insertions name the
      # classes, and the app owns one its autoload roots or its config declare.
      def inserted_middleware_files(inserted, already)
        seen = already.map { |entry| entry[:class_name] }
        listed = already.to_h { |entry| [ entry[:file], entry ] }
        inserted.filter_map do |entry|
          next if entry[:action] == "delete" || seen.include?(entry[:middleware])

          autoloaded = PathResolver.file_for_constant(root, entry[:middleware])
          path = autoloaded || @declared_in_config&.dig(entry[:middleware])
          next unless path

          # A file the directory pass could not read has no declared name; the insertion supplies it.
          if (same = listed[path.sub("#{root}/", "")])
            same[:class_name] ||= entry[:middleware]
            seen << entry[:middleware]
            next
          end

          described = describe_middleware(path, entry[:middleware])
          # A config file that reopens a gem's class (`class Rack::Attack` adding throttles)
          # declares it without implementing the middleware.
          next if autoloaded.nil? && !described&.dig(:has_call_method)

          seen << entry[:middleware]
          described
        end
      end

      def owned_file(name)
        PathResolver.file_for_constant(root, name) || @declared_in_config&.dig(name)
      end

      # The class `config.exceptions_app` names, which renders errors rather
      # than wrapping requests.
      def exceptions_app
        return nil unless @exceptions_app_name

        path = owned_file(@exceptions_app_name)
        { class_name: @exceptions_app_name, file: path&.sub("#{root}/", "") }.compact
      end

      def middleware_files(middleware_dir)
        return [] unless Dir.exist?(middleware_dir)

        FileWalk.glob(middleware_dir, "**/*.rb", root: root).filter_map { |path| describe_middleware(path) }
      end

      # The name comes from the declaration: a class under lib/middleware may
      # be `Middleware::RequestTracker` or a bare `RequestTracker`.
      def describe_middleware(path, name = nil)
        content = RailsAiContext::SafeFile.read(path)
        return { file: path.sub("#{root}/", ""), class_name: name, error: "unreadable or over max_file_size" }.compact unless content

        own_name = (name || File.basename(path, ".rb").camelize).split("::").last
        class_name = name || declared_name(content, own_name)

        methods = SourceIntrospector.walk(path, {
          methods: -> { Listeners::MethodsListener.new(include_initialize: true) }
        })[:methods]
        # A helper class nested in or beside the middleware is its own owner; the file's
        # name picks the middleware.
        owner = methods.map { |m| ActionResolver.owner_name(m) }
                       .find { |name| name.split("::").last == own_name }
        own = ActionResolver.own_methods(methods, owner || ActionResolver.default_owner(content, methods))

        info = {
          file: path.sub("#{root}/", ""),
          class_name: class_name,
          has_call_method: own.any? { |m| m[:name] == "call" },
          initializes_app: own.any? { |m|
            m[:name] == "initialize" && m[:params].any? { |p| p[:type] == :required && p[:name] == "app" }
          }
        }

        # Vocabulary matching, not structure: what a middleware body talks
        # about is the signal, and no AST node carries that. Regex stays, on
        # the code alone, so a comment does not tag the middleware.
        code = RubySource.without_comments(content)
        patterns = []
        patterns << "authentication" if code.match?(/auth|token|session|jwt/i)
        patterns << "rate_limiting" if code.match?(/rate.?limit|throttl/i)
        patterns << "logging" if code.match?(/log|Logger/i)
        patterns << "cors" if code.match?(/cors|origin|Access-Control/i)
        patterns << "caching" if code.match?(/cache|Cache-Control|etag/i)
        patterns << "error_handling" if code.match?(/rescue|error|exception/i)
        patterns << "tenant" if code.match?(/tenant|subdomain|account/i)
        info[:detected_patterns] = patterns if patterns.any?

        info
      rescue => e
        { file: path.sub("#{root}/", ""), error: e.message }
      end

      def declared_name(content, own_name)
        DeclaredConstant.declared_names(content, path_name: own_name).find { |declared| declared.split("::").last.casecmp?(own_name) } || own_name
      end

      # config.ru's own `use` and `map` run before Rails.application, so
      # app.middleware never lists them. A `map` that runs the app itself only
      # puts a path prefix, its own `use` calls and its nested Rack apps in front of it.
      def self.rackup(root)
        path = File.join(root, "config.ru")
        # Most config.ru files only `run` the app, and loading the parser to learn that costs more than the read.
        source = SafeFile.read(path) if File.file?(path)
        return [] unless source&.match?(/\b(?:use|map)\b/)

        # Prism recovers from a syntax error with nodes the file does not hold.
        parsed = AstCache.parse_string(source)
        return [ { unread: "config.ru does not parse" } ] if parsed.errors.any?

        calls = SourceIntrospector.walk_dispatch(parsed, { calls: -> { Listeners::ConditionalMacroListener.new(:use, :map, :run) } })[:calls]
        inside = calls.group_by { |call| call[:parent_offset] }
        rails = [ "Rails.application", AppKind.application_class(root) ].compact
        runs_app = ->(map) { Array(inside[map[:offset]]).any? { |c| c[:macro] == :run && rails.include?(c[:values].first.to_s.delete_prefix("::")) } }
        calls.flat_map do |call|
          target = call[:values].first
          next [] if call[:parent_offset] || call[:macro] == :run || !target.is_a?(String)
          next [ rackup_entry(call) ] unless call[:macro] == :map && runs_app.call(call)

          inside[call[:offset]].filter_map do |c|
            rackup_entry(c).merge(within: written(call)) if %i[use map].include?(c[:macro]) && c[:values].first.is_a?(String) && !(c[:macro] == :map && runs_app.call(c))
          end
        end
      end

      private_class_method def self.rackup_entry(call)
        { call: call[:macro].to_s, target: call[:macro] == :map ? written(call) : call[:values].first, line: call[:location], condition: call[:condition] }.compact
      end

      # A map path as the file writes it: a string literal quoted, an expression as its source.
      private_class_method def self.written(call)
        target = call[:values].first
        call[:args].first.to_s == target ? target.inspect : target
      end

      def rackup
        self.class.rackup(root)
      end

      def extract_middleware_stack
        app.middleware.map do |middleware|
          name = middleware.name || middleware.klass.to_s
          { name: name, category: categorize_middleware(name) }
        end
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_middleware_stack")
      end

      def middleware_count(custom)
        {
          total: app.middleware.size,
          custom: custom.size
        }
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "middleware_count")
      end

      # config/application.rb and the environment files change the stack as
      # often as an initializer does.
      def middleware_config_files
        PathResolver.initializer_paths(root) +
          PathResolver.environment_paths(root) +
          [ File.join(root, "config/application.rb") ].select { |path| File.file?(path) }
      end

      def app_class
        return @app_class if defined?(@app_class)

        @app_class = AppKind.application_class(root)
      end

      # One walk per config file: the stack changes it makes, and the classes
      # it declares, which are the app's own wherever they are defined.
      def detect_middleware_from_initializers
        @declared_in_config = {}
        additions = middleware_config_files.flat_map do |path|
          walked = SourceIntrospector.walk(path, {
            middleware: -> { Listeners::MiddlewareConfigListener.new(app_class: app_class) },
            classes: Listeners::ClassDefinitionListener
          })
          Array(walked[:classes]).each { |klass| @declared_in_config[klass[:name]] ||= path }
          walked[:middleware].map { |m| { middleware: m[:middleware], action: m[:action], file: path.sub("#{root}/", "") } }
        end
        exceptions, stack = additions.uniq.partition { |entry| entry[:action] == "exceptions_app" }
        @exceptions_app_name = exceptions.last&.dig(:middleware)
        stack
      end

      def categorize_middleware(name)
        case name
        when /ActionDispatch::SSL|ForceSSL/ then "security"
        when /Session|Cookie/ then "session"
        when /Cache|ETag|Conditional/ then "caching"
        when /Logger|RequestId/ then "logging"
        when /Static|Files/ then "static_files"
        when /Rack::Attack/ then "rate_limiting"
        when /Cors|CORS/ then "cors"
        when /Executor|Reloader/ then "rails_internal"
        when /ActionDispatch/ then "request_handling"
        when /ActiveRecord/ then "database"
        else "other"
        end
      end
    end
  end
end
