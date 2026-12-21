# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Scans for Hotwire/Turbo usage: frames, streams, model broadcasts.
    class TurboIntrospector < Base
      extend StaticTier
      static_tier :files_only

      BROADCAST_CALL = /\Abroadcast_\w+_to\z/
      BROADCAST_KINDS = %w[app/controllers app/services app/jobs app/workers app/channels].freeze

      # A mention of these helpers anywhere in a controller is the signal,
      # whether called, referenced or guarded. Vocabulary, not structure, so
      # regex rather than a listener. Matched on RubySource.without_comments
      # text, so a helper named only in a comment does not count.
      NATIVE_HELPER = /turbo_native_app\?|hotwire_native_app\?/
      NATIVE_NAVIGATION = Regexp.union(%w[
        recede_or_redirect_to resume_or_redirect_to refresh_or_redirect_to
        recede_or_redirect_back_or_to resume_or_redirect_back_or_to refresh_or_redirect_back_or_to
      ])

      ID_ATTRIBUTE = /\sid\s*=\s*(?:"([^"]*)"|'([^']*)')/i

      MORPH_META_NAME = /\bname["']?\s*(?:=>|=|:)\s*["']turbo-refresh-method["']/
      MORPH_META_CONTENT = /\bcontent["']?\s*(?:=>|=|:)\s*["']morph["']/
      MORPH_HELPERS = %w[turbo_refreshes_with turbo_refresh_method_tag].freeze

      def call
        broadcasts = scan_broadcasts
        {
          turbo_frames: extract_turbo_frames,
          turbo_streams: extract_turbo_stream_templates,
          stream_actions: extract_stream_actions,
          model_broadcasts: broadcasts[:models],
          explicit_broadcasts: broadcasts[:explicit],
          stream_subscriptions: extract_stream_subscriptions,
          morph_meta: detect_morph_meta,
          permanent_elements: extract_permanent_elements,
          turbo_drive_settings: extract_turbo_drive_settings,
          turbo_stream_responses: extract_turbo_stream_responses,
          turbo_native: detect_turbo_native
        }
      end

      # A Turbo stream's parts from a call's positional arguments, as Turbo's stream_name_from names it:
      # a symbol or a string is a literal, anything else an expression (`@product`, `current_user`) only
      # the running app can name. Arrays flatten, as Turbo joins their elements. Nil for an interpolated
      # name or a splat, whose parts are unknown.
      def self.call_stream_parts(call)
        nodes = call&.arguments&.arguments&.reject { |arg| arg.is_a?(Prism::KeywordHashNode) }
        return nil if nodes.nil? || nodes.empty?

        parts = []
        until nodes.empty?
          node = nodes.shift
          case node
          when Prism::ArrayNode then nodes.unshift(*node.elements)
          when Prism::SymbolNode, Prism::StringNode then parts << { literal: node.unescaped }
          when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode, Prism::SplatNode then return nil
          else parts << { expr: RailsAiContext::Redaction.source_slice(node.slice) }
          end
        end
        parts.empty? ? nil : parts
      end

      private

      def views_dir
        File.join(root, "app/views")
      end

      def extract_turbo_frames
        frames = []
        each_view_call("turbo_frame_tag") do |file, call, line_num, original|
          frames << { id: frame_id(call), src: frame_src(call), file: file, line: line_num, snippet: original.strip }
        end
        frames
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_turbo_frames")
      end

      def extract_stream_subscriptions
        subscriptions = []
        each_view_call("turbo_stream_from") do |file, call, line_num, original|
          subscriptions << { stream: subscription_stream(call), parts: subscription_parts(call), file: file, line: line_num, snippet: original.strip }
        end
        subscriptions
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_stream_subscriptions")
      end

      # One read of every views root per run, in path order, for every views collector.
      # shortcut: holds every markup view's text for the call; stream per file if memory matters.
      def view_files
        return @view_files if defined?(@view_files)

        # Memoized only once complete: a raise part way through would leave later collectors
        # reading a truncated list.
        files = []
        RailsAiContext::ViewFile.each(root, RailsAiContext::ViewFile::MARKUP_GLOB).each do |path, relative|
          real = File.realpath(path)
          next unless SafePath.contained?(real, File.realpath(views_root_of(path)))

          content = RailsAiContext::SafeFile.read(real) or next
          file = path.sub("#{root}/", "")
          content = RailsAiContext::Redaction.source_slice(content, path: file)
          files << { file: file, relative: relative, content: content, code: file.end_with?(".erb") ? without_erb_comments(content) : content }
        rescue Errno::ENOENT, Errno::EACCES, Errno::ELOOP
          next
        end
        @view_files = files
      end

      # The views root a path was found under, for the containment check that
      # keeps a symlink escaping the tree out of the answer.
      def views_root_of(path)
        RailsAiContext::ViewFile.root_for(path, PathResolver.view_dirs(root)) || views_dir
      end

      # An ERB comment tag and a Ruby comment in a code tag run nothing, so both are blanked;
      # every line and offset stays.
      def without_erb_comments(content)
        return content unless content.include?("<%")

        content.gsub(RailsAiContext::ErbSource::TAG) do |tag|
          match = Regexp.last_match
          body = match[1].to_s
          next tag.tr("^\n", " ") if RailsAiContext::ErbSource.comment?(body)

          from = match.begin(1) - match.begin(0)
          tag[0...from] + RailsAiContext::RubySource.without_comments(body, cache: false) + tag[(from + body.length)..]
        end
      end

      # Views are not Ruby, so they are read line by line: each line calling `name` yields its
      # root-relative file, the call's text, its 1-based number and the line as written.
      def each_view_call(name)
        pattern = /(?<![\w.])#{name}\b/
        view_files.each do |entry|
          code = entry[:code]
          erb = entry[:file].end_with?(".erb")
          originals = nil
          offset = 0
          code.each_line.with_index(1) do |line, line_num|
            if (at = line =~ pattern)
              originals ||= entry[:content].lines
              call = (erb && erb_call_text(code, offset + at, name)) || line
              yield entry[:file], call, line_num, originals[line_num - 1]
            end
            offset += line.length
          end
        end
      end

      # The call starting at `start` through its last argument, read from its tag's parsed
      # body so wrapped arguments are in and a following statement is not; nil outside a tag.
      def erb_call_text(code, start, name)
        open = code.rindex("<%", start) or return nil
        tag = RailsAiContext::ErbSource::TAG.match(code, open)
        return nil unless tag && tag.begin(0) == open && tag.begin(1) <= start && start < tag.end(1)

        body = tag[1]
        at = body[0...(start - tag.begin(1))].bytesize
        call = AstWalk.each(AstCache.parse_uncached(body).value).find do |node|
          node.is_a?(Prism::CallNode) && node.name == name.to_sym && node.message_loc&.start_offset == at
        end or return nil

        stop = (call.closing_loc || call.arguments&.location || call.message_loc).end_offset
        body.byteslice(at...stop)
      end

      # The first argument as written, minus a symbol colon or string quotes:
      # `:post` and `"post"` are the frame `post`, while `dom_id(@post, :edit)`
      # stays whole because the split happens at a top-level comma only.
      def frame_id(line)
        text = call_arguments(line, "turbo_frame_tag") or return "(dynamic)"

        first = first_argument(text)
        return "(dynamic)" if first.empty? || first.start_with?("%") || first == "do"

        bare_stream_name(first.sub(/\A:(?=["'])/, ""))
      end

      # The argument text of a call written `name args` or `name(args)`, up to
      # the tag's `%>` or a block's `do`; a group left open on this line runs to
      # the end of it. A `(` after a space opens an argument, not the call.
      def call_arguments(line, name)
        match = line.match(/(?<![\w.])#{name}(?:(\()|\s+)/) or return nil
        if match[1] && (group = RailsAiContext::Brackets.span(line, match.begin(1), comments: :ruby))
          return group[1..-2]
        end

        line[match.end(0)..].sub(/\s*(?:-?%>|\bdo\b).*\z/m, "").strip
      end

      def first_argument(text)
        top_level_arguments(text).first.to_s
      end

      # Splits on commas outside any bracket, so `[a, :b]` and `f(x, :y)` stay
      # one argument; an argument wrapped whole in parentheses is its inside.
      def top_level_arguments(text)
        args = [ +"" ]
        RailsAiContext::Brackets.each_top_level(text, comments: :ruby) do |piece, kind|
          next if kind == :comment

          kind == :char && piece == "," ? args << +"" : args.last << piece
        end
        args.map(&:strip).reject(&:empty?).map do |arg|
          arg.start_with?("(") && RailsAiContext::Brackets.span(arg, 0, comments: :ruby) == arg ? arg[1..-2].strip : arg
        end
      end

      # The src value whole, up to the comma or bracket that ends it at the top
      # level: a match that stopped at the first `)` cut
      # `product_comments_path(@product)` short of its own.
      def frame_src(line)
        start = line =~ /\bsrc:\s*/ or return nil
        value = +""
        RailsAiContext::Brackets.each_top_level(line[(start + Regexp.last_match(0).length)..], comments: :ruby) do |piece, kind|
          break if kind == :comment || (kind == :char && [ ",", ")", "}" ].include?(piece))

          value << piece
        end
        value = value.sub(/\s*(?:-?%>|\bdo\b).*\z/m, "").strip
        value.empty? ? nil : bare_stream_name(value)
      end

      # `turbo_stream_from :notifications`, `"notifications"`, `@room`,
      # `current_user, :notifications`, `"post_#{@post.id}"`: a symbol colon
      # and quotes go, an interpolation reads as its last call (`post_{id}`).
      def subscription_stream(line)
        args = call_arguments(line, "turbo_stream_from")&.strip
        return "(dynamic)" if args.nil? || args.empty?

        return normalize_interpolation(args) if args.include?("#")

        top_level_arguments(args).map { |arg| bare_stream_name(arg) }.join(", ")
      end

      # Only a whole symbol loses its colon and only a whole string its quotes,
      # an interpolated one keeping its `#{}`; an array or a call keeps every
      # character it was written with. Frame ids and srcs are unquoted the same way.
      def bare_stream_name(arg)
        result = AstCache.parse_uncached(arg)
        statements = result.value.statements.body
        return arg unless result.errors.empty? && statements.size == 1

        node = statements.first
        case node
        when Prism::StringNode, Prism::SymbolNode then node.unescaped
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
          node.opening_loc && node.closing_loc ? arg.byteslice(node.opening_loc.end_offset...node.closing_loc.start_offset) : arg
        else arg
        end
      end

      def normalize_interpolation(text)
        text.gsub(/["']/, "").gsub(/#\{(.+?)\}/) { "{#{Regexp.last_match(1).strip.split(".").last}}" }
      end

      def extract_turbo_stream_templates
        stream_templates.map { |_path, relative| relative }.sort
      end

      def stream_templates
        RailsAiContext::ViewFile.each(root, "**/*.turbo_stream.erb")
      end

      def extract_stream_actions
        actions = Hash.new(0)
        stream_templates.each do |path, _relative|
          content = RailsAiContext::SafeFile.read(path) or next
          content = without_erb_comments(content)
          content.scan(/turbo_stream\.(\w+)/).each { |action| actions[action[0]] += 1 }
          content.scan(/<turbo-stream\s+action=["'](\w+)["']/).each { |action| actions[action[0]] += 1 }
        end
        actions
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "extract_stream_actions")
      end

      # One parse per file: a model file feeds both lists. Concerns stay in,
      # and a concern's macro is reported under the concern's own name.
      # `broadcast_*_to` calls sit inside callbacks, lambdas and method
      # bodies, so they are found by name wherever they appear.
      def scan_broadcasts
        models = []
        explicit = []
        seen = Set.new
        # A model outside app/models also sits under another kind's directory.
        [ :models, *BROADCAST_KINDS ].each do |kind|
          records = kind == :models ? model_sources(skip_concerns: false) : SourceScan.each(root, kind: kind, skip_concerns: false)
          records.each do |record|
            next unless seen.add?(record.path)

            walked = walk_broadcasts(record.source)
            models.concat(model_entries(record, walked[:macros])) if kind == :models
            explicit.concat(explicit_entries(record, walked[:calls]))
          end
        end

        { models: models.sort_by.with_index { |b, i| [ b[:model], b[:line], i ] }, explicit: explicit }
      rescue => e
        RailsAiContext.debug_fail(e, { models: [], explicit: [] }, label: "scan_broadcasts")
      end

      def model_entries(record, hits)
        owner = nil
        hits.filter_map do |hit|
          next unless hit[:receiver].nil?

          owner ||= owner_name(record)
          { model: owner, macro: hit[:name], stream: macro_stream(hit), streams: macro_streams(hit, owner),
            file: record.file, line: hit[:line], snippet: hit[:snippet] }
        end
      end

      def explicit_entries(record, hits)
        owner = nil
        hits.map do |hit|
          owner ||= owner_name(record)
          {
            method: hit[:name],
            stream: call_stream(hit[:arguments]),
            parts: stream_parts(hit[:arguments], hit[:computed]),
            # The class the call sits in, which an expression such as `user` is read against.
            owner: owner,
            target: hit[:options][:target]&.to_s,
            partial: hit[:options][:partial]&.to_s,
            file: record.file,
            line: hit[:line],
            snippet: hit[:snippet]
          }
        end
      end

      # A stream as the parts Turbo builds its name from: a literal (a symbol
      # or a string) or an expression, which rails_get_turbo_map resolves to
      # the record it names. A record streams under its GlobalID, so
      # `[product, :reviews]` in a model and `@product, :reviews` in a view are
      # one stream when both name a Product. Nil for an interpolated name,
      # which only its text can be compared by. A `broadcast_*_to` call takes
      # its stream as every positional argument, so `user, :notifications`
      # and `[user, :notifications]` are the same two parts.
      def stream_parts(arguments, computed)
        parts = Array(arguments).flatten.map do |value|
          case value
          when Symbol then { literal: value.to_s }
          when String
            return nil if value.match?(/\A["'].*#\{/m)

            Array(computed).include?(value) ? { expr: value } : { literal: value }
          else return nil
          end
        end
        parts.empty? ? nil : parts
      end

      # The streams a broadcast macro sends to (turbo-rails broadcastable.rb):
      # `broadcasts` and `broadcasts_refreshes` to the stream they name, the
      # model's plural by default, on create, and to the record itself on
      # update and destroy; the `_to` forms to what the method a symbol names,
      # or a lambda, returns for the record.
      def macro_streams(hit, owner)
        first = hit[:arguments].first
        named = first.is_a?(Symbol) || (first.is_a?(String) && !Array(hit[:computed]).include?(first))
        case hit[:name]
        when "broadcasts", "broadcasts_refreshes"
          plural = named ? first.to_s : owner.to_s.underscore.tr("/", "_").pluralize
          [ [ { literal: plural } ], [ { expr: "self" } ] ]
        else
          parts = named ? [ { expr: first.to_s } ] : lambda_parts(first.to_s)
          parts && [ parts ]
        end
      end

      # `->(card) { [card.board, :cards] }`: each part read against the record
      # the lambda is given, so `card.board` is the record's own `board`.
      def lambda_parts(source)
        lambda = first_node(AstCache.parse_string(source).value) { |node| node.is_a?(Prism::LambdaNode) } or return nil
        param = lambda.parameters&.parameters&.requireds&.first
        param_name = param.respond_to?(:name) ? param.name : nil
        body = lambda.body&.body&.last or return nil
        elements = body.is_a?(Prism::ArrayNode) ? body.elements : [ body ]
        parts = elements.map do |element|
          case element
          when Prism::SymbolNode, Prism::StringNode then { literal: element.unescaped }
          when Prism::CallNode
            reads_param = element.receiver.is_a?(Prism::LocalVariableReadNode) && element.receiver.name == param_name
            return nil unless reads_param && element.arguments.nil?

            { expr: element.name.to_s }
          when Prism::LocalVariableReadNode
            return nil unless element.name == param_name

            { expr: "self" }
          else return nil
          end
        end
        parts.empty? ? nil : parts
      rescue StandardError => e
        RailsAiContext.debug_fail(e, nil, label: "lambda_parts")
      end

      def first_node(node, &block)
        return node if yield(node)

        node.compact_child_nodes.each do |child|
          found = first_node(child, &block)
          return found if found
        end
        nil
      end

      # A view's `turbo_stream_from` arguments as stream parts, by the rule `call_stream_parts` keeps.
      def subscription_parts(line)
        code = line[/(?<![\w.])turbo_stream_from\b.*?(?=\s*-?%>|\s*\bdo\b|\z)/m] or return nil
        self.class.call_stream_parts(first_node(AstCache.parse_string(code).value) { |node| node.is_a?(Prism::CallNode) && node.name == :turbo_stream_from })
      rescue StandardError => e
        RailsAiContext.debug_fail(e, nil, label: "subscription_parts")
      end

      # A concerns directory is an autoload root, so its path name carries no
      # `Concerns::` segment; every scan here names a class through this.
      def owner_name(record)
        DeclaredConstant.resolve(record.source, record.path_name.delete_prefix("Concerns::"))
      end

      def walk_broadcasts(source)
        SourceIntrospector.walk_source(source, {
          macros: -> { Listeners::MethodCallListener.new(names: Listeners::MacrosListener::BROADCAST_MACROS) },
          calls: -> { Listeners::MethodCallListener.new(pattern: BROADCAST_CALL) }
        })
      end

      # The bare macros stream to the model's own plural; the `_to` forms
      # name a stream only when the first argument is a symbol, a string or
      # a bare identifier. A lambda is a stream this reading cannot name.
      def macro_stream(hit)
        case hit[:name]
        when "broadcasts" then "self (model plural)"
        when "broadcasts_refreshes" then "self (model plural, refreshes)"
        else
          first = hit[:arguments].first
          first.to_s if first.is_a?(Symbol) || first.to_s.match?(/\A\w+\z/)
        end
      end

      # `"post_#{post.id}"` reads as `post_{id}`; a symbol, a string or a bare
      # identifier as itself; anything else is dynamic. Several arguments
      # are one stream, labelled part by part as a subscription is.
      def call_stream(arguments)
        labels = Array(arguments).flatten.map do |argument|
          text = argument.to_s
          next normalize_interpolation(text) if text.match?(/\A["'].*#\{/)
          next text if argument.is_a?(Symbol) || text.match?(/\A\w+\z/)

          return "(dynamic)"
        end
        labels.empty? ? "(dynamic)" : labels.join(", ")
      end

      # Turbo reads the refresh method from a meta tag in the head. A layout writes it as
      # markup, in either quote; turbo-rails writes it from `turbo_refresh_method_tag(:morph)`,
      # and `turbo_refreshes_with method: :morph` provides it to the head from any view.
      def detect_morph_meta
        view_files.any? do |entry|
          code = entry[:code]
          (MORPH_HELPERS.any? { |name| code.include?(name) } && morph_helper?(entry)) ||
            (RailsAiContext::ViewFile.in_layouts?(entry[:relative]) && code.match?(MORPH_META_NAME) && code.match?(MORPH_META_CONTENT))
        end
      rescue => e
        RailsAiContext.debug_fail(e, false, label: "detect_morph_meta")
      end

      # The view's Ruby holds `turbo_refreshes_with(method: :morph)` or `turbo_refresh_method_tag(:morph)`.
      def morph_helper?(entry)
        content = entry[:content]
        ruby = if entry[:file].end_with?(".erb")
          RailsAiContext::ErbSource.compiled(content)
        else
          Array(RailsAiContext::MarkupSource.pieces(content, entry[:file])).map(&:first).join("\n")
        end
        AstWalk.each(AstCache.parse_string(ruby).value).any? do |node|
          next false unless node.is_a?(Prism::CallNode) && node.receiver.nil?

          args = Array(node.arguments&.arguments)
          value = case node.name
          when :turbo_refreshes_with then args.last.is_a?(Prism::KeywordHashNode) ? option(args.last) { |key| key == "method" } : nil
          when :turbo_refresh_method_tag then args.first
          end
          (value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::StringNode)) && value.unescaped == "morph"
        end
      rescue StandardError => e
        RailsAiContext.debug_fail(e, false, label: "morph_helper? #{entry[:file]}")
      end

      def extract_permanent_elements
        elements = []
        view_files.each do |entry|
          content = entry[:content]
          found = markup_permanent_elements(content)
          found.concat(helper_permanent_elements(content)) if entry[:file].end_with?(".erb") && content.match?(/turbo[_-]permanent/)
          found.sort_by.with_index { |(line, _id), i| [ line, i ] }.each { |_line, id| elements << { file: entry[:relative], id: id } }
        end

        elements.uniq
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "extract_permanent_elements")
      end

      # `[line, id]` for each element written with the attribute, the id as written.
      def markup_permanent_elements(content)
        return [] unless content.match?(/data-turbo-permanent/i)

        # Masked so the `>` of an ERB tag inside an attribute does not end the element.
        masked = content.gsub(RailsAiContext::ErbSource::TAG) { |tag| tag.tr("^\n", "_") }
        masked.to_enum(:scan, /<[^>]*data-turbo-permanent[^>]*>/i).map do
          from = Regexp.last_match.begin(0)
          found = Regexp.last_match[0].match(ID_ATTRIBUTE)
          group = found && (found[1] ? 1 : 2)
          [ masked[0...from].count("\n") + 1, found && content[from + found.begin(group)...from + found.end(group)] ]
        end
      end

      # `[line, id]` for each options hash a Rails tag helper writes the attribute
      # from, `data: { turbo_permanent: }` or `"data-turbo-permanent":`; a nil value writes none.
      def helper_permanent_elements(content)
        src = RailsAiContext::ErbSource.compiled(content)
        header = RailsAiContext::ErbSource.compiled_header_lines(src)
        found = []
        AstWalk.each(AstCache.parse_string(src).value) do |node|
          next unless node.is_a?(Prism::HashNode) || node.is_a?(Prism::KeywordHashNode)

          data = option(node) { |key| key == "data" }
          value = option(node) { |key| key == "data-turbo-permanent" } ||
                  (data.is_a?(Prism::HashNode) && option(data) { |key| key.tr("_", "-") == "turbo-permanent" })
          next if !value || value.is_a?(Prism::NilNode)

          id = option(node) { |key| key == "id" }
          found << [ node.location.start_line - header, id.respond_to?(:unescaped) ? id.unescaped : id&.slice ]
        end
        found
      rescue StandardError => e
        RailsAiContext.debug_fail(e, [], label: "helper_permanent_elements")
      end

      # The value of the first literal key the block accepts.
      def option(hash)
        hash.elements.each do |element|
          return element.value if element.is_a?(Prism::AssocNode) && element.key.respond_to?(:unescaped) && yield(element.key.unescaped)
        end
        nil
      end

      # A markup attribute, never a Ruby key: a quote or colon before it, or `=>` after it, is a helper's option.
      HTML_TURBO_FALSE = /(?<![\w"':-])data-turbo\s*=(?!>)\s*(["']?)false\1(?![\w-])/
      HTML_TURBO_ACTION = /(?<![\w"':-])data-turbo-action\s*=(?!>)/
      HTML_TURBO_PRELOAD = /(?<![\w"':-])data-turbo-preload(?![\w"'-])(?!\s*(?:=>|:))/

      def extract_turbo_drive_settings
        counts = empty_drive_settings
        view_files.each do |entry|
          content = entry[:code]
          counts[:"data-turbo-false"] += content.scan(HTML_TURBO_FALSE).size
          counts[:"data-turbo-action"] += content.scan(HTML_TURBO_ACTION).size
          counts[:"data-turbo-preload"] += content.scan(HTML_TURBO_PRELOAD).size
          helper_drive_settings(entry).each { |setting| counts[setting] += 1 } if content.include?("turbo")
        end

        counts
      rescue => e
        RailsAiContext.debug_fail(e, empty_drive_settings, label: "extract_turbo_drive_settings")
      end

      # The Drive settings a tag helper's options write: `data: { turbo: false }` dasherized as
      # Rails does, or a top-level `"data-turbo": false`. A key nested under data: gains a prefix.
      def helper_drive_settings(entry)
        ruby = template_ruby(entry) or return []
        under_data = Set.new.compare_by_identity
        found = []
        AstWalk.each(AstCache.parse_string(ruby).value) do |node|
          next unless node.is_a?(Prism::HashNode) || node.is_a?(Prism::KeywordHashNode)
          next if under_data.include?(node)

          literal_options(node).each do |key, value|
            if key == "data" && value.is_a?(Prism::HashNode)
              under_data << value
              literal_options(value).each { |name, v| found << drive_setting("data-#{name.tr('_', '-')}", v) }
            else
              found << drive_setting(key, value)
            end
          end
        end
        found.compact
      rescue StandardError => e
        RailsAiContext.debug_fail(e, [], label: "helper_drive_settings")
      end

      # The Ruby a template runs: ERB compiled, or the code HAML and Slim split from markup.
      def template_ruby(entry)
        if (pieces = RailsAiContext::MarkupSource.pieces(entry[:content], entry[:file]))
          pieces.filter_map { |code, ruby| code if ruby }.join("\n")
        elsif entry[:file].end_with?(".erb")
          RailsAiContext::ErbSource.compiled(entry[:content])
        end
      end

      def literal_options(hash)
        hash.elements.filter_map do |element|
          [ element.key.unescaped, element.value ] if element.is_a?(Prism::AssocNode) && element.key.respond_to?(:unescaped)
        end
      end

      # A nil value writes no attribute; `data-turbo` turns Drive off only as "false".
      def drive_setting(attribute, value)
        return if value.is_a?(Prism::NilNode)

        case attribute
        when "data-turbo" then :"data-turbo-false" if value.is_a?(Prism::FalseNode) || (value.respond_to?(:unescaped) && value.unescaped == "false")
        when "data-turbo-action" then :"data-turbo-action"
        when "data-turbo-preload" then :"data-turbo-preload"
        end
      end

      # Every Drive setting the map reports, each at zero: one list for the
      # counted and failed paths alike.
      def empty_drive_settings
        { "data-turbo-false": 0, "data-turbo-action": 0, "data-turbo-preload": 0 }
      end

      # One walk over app/controllers feeding every collector that needs it,
      # the way scan_broadcasts already reads app/models once. Each collector
      # scanning for itself read and parsed the same files four times. The
      # memo is assigned either way, so a failure is not re-walked on every
      # later call.
      def scan_controllers
        @scan_controllers ||= build_controller_scan
      end

      def build_controller_scan
        include_found = false
        helpers = []
        navigation = []
        responses = []

        # Concerns stay in: a native include or turbo_stream response can live in one.
        # A raise mid-walk keeps the entries already collected.
        guarded do
          SourceScan.each(root, kind: "app/controllers", skip_concerns: false) do |record|
            source = record.source
            guarded { include_found ||= native_navigation_included?(source) }
            guarded { helpers << record.file if RailsAiContext::RubySource.without_comments(source).match?(NATIVE_HELPER) }
            guarded { RailsAiContext::RubySource.without_comments(source).scan(NATIVE_NAVIGATION) { |m| navigation << { file: record.file, method: m } } }
            guarded { responses.concat(stream_responses_in(record)) }
          end
        end

        # Each list is ordered under its own collector's rescue: an entry the
        # comparison cannot order costs that list its order, not the section.
        guarded { helpers.sort! }
        guarded { navigation.sort_by! { |r| [ r[:file], r[:method] ] } }
        guarded { responses.uniq! }
        guarded { responses.sort_by! { |r| [ r[:controller], r[:action] ] } }

        {
          native_include: include_found,
          native_helpers: helpers,
          native_navigation: navigation,
          turbo_stream_responses: responses
        }
      rescue => e
        RailsAiContext.debug_fail(e, { native_include: false, native_helpers: [], native_navigation: [], turbo_stream_responses: [] }, label: "scan_controllers")
      end

      # One collector raising costs its own list, not the section.
      def guarded
        yield
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "scan_controllers collector")
      end

      def native_navigation_included?(source)
        walked = SourceIntrospector.walk_source(source, {
          includes: -> { Listeners::GenericMacroListener.new(:include) }
        })
        Array(walked[:includes]).any? { |hit| hit[:values].include?("Turbo::Native::Navigation") }
      end

      # Tying a `format.turbo_stream` call to the action it sits in needs
      # block scope, which the listeners do not track. Line scanning stays.
      def stream_responses_in(record)
        controller_name = owner_name(record)

        found = []
        current_action = nil
        RailsAiContext::RubySource.without_comments(record.source).each_line do |line|
          if (match = line.match(/^\s*def\s+(\w+)/))
            current_action = match[1]
          end

          if current_action && line.match?(/format\.turbo_stream|respond_to\s*.*turbo_stream/)
            found << { controller: controller_name, action: current_action }
          end
        end
        found
      end

      def detect_turbo_native
        scanned = scan_controllers
        {
          detected: scanned[:native_include],
          native_helpers: scanned[:native_helpers],
          native_navigation: scanned[:native_navigation],
          native_conditionals: detect_native_conditionals
        }
      rescue => e
        RailsAiContext.debug_fail(e, { detected: false, native_helpers: [], native_navigation: [], native_conditionals: 0 }, label: "detect_turbo_native")
      end

      def detect_native_conditionals
        count = 0
        view_files.each do |entry|
          count += ViewTemplateIntrospector.code_in(entry[:content], path: entry[:file]).scan(NATIVE_HELPER).size
        end

        count
      rescue => e
        RailsAiContext.debug_fail(e, 0, label: "detect_native_conditionals")
      end

      def extract_turbo_stream_responses
        scan_controllers[:turbo_stream_responses]
      end
    end
  end
end
