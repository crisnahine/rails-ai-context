# frozen_string_literal: true

require "prism"

module RailsAiContext
  module Introspectors
    # Reads actual view template contents and extracts metadata:
    # partial references, Stimulus controller usage, line counts.
    # Separate from ViewIntrospector which focuses on structural discovery.
    #
    # The template extractors here are regex by design. The same matcher runs
    # over ERB, HAML, Slim and Phlex `.rb` views, and only the last of those has
    # a Ruby AST. Splitting the Phlex path onto listeners would mean two
    # definitions of "what a partial reference is" that could drift apart.
    # Only what nothing but Ruby reaches reads the AST: `phlex_view?`, and
    # `ruby_identifiers` for the Stimulus names a Ruby file sets.
    class ViewTemplateIntrospector < Base
      extend StaticTier
      static_tier :files_only

      # The buffer and path locals ERB itself sets are not the controller's.
      RENDER_LOCALS = %w[output_buffer virtual_path _request].freeze

      # A word character before the `@` makes it an address, and a second `@`
      # makes it a class variable; neither is an ivar the controller assigned.
      # A digit cannot open an ivar name either, so `:'@1x'` is a symbol.
      IVAR = /(?<![\w@])@([A-Za-z_]\w*)/

      # Both scans walk every views root (ViewFile.each), not app/views alone.
      def call
        {
          templates: scan_templates,
          partials: scan_partials
        }
      end

      # The one reader of a template's ivars, so `get_view` and this
      # introspector cannot disagree about what a template uses. Only the Ruby
      # inside ERB tags: over the whole file the regex read the CSS rule
      # `@page` as an ivar the controller assigns.
      def self.ivars_in(content, path: nil)
        code_in(content, path: path).scan(IVAR).flatten.uniq.reject { |v| RENDER_LOCALS.include?(v) }.sort
      end

      # ERB tag bodies, HAML or Slim Ruby, or any other template whole; string literals blanked where it is Ruby.
      def self.code_in(content, path: nil)
        text = content.to_s
        RunCache.fetch([ :code_in, path.to_s, text.frozen? ? text : text.dup.freeze ]) { read_code_in(text, path) }
      end

      def self.read_code_in(text, path)
        if (pieces = RailsAiContext::MarkupSource.pieces(text, path))
          return pieces.map { |code, ruby| ruby ? strip_string_literals(code) : code }.join("\n")
        end

        erb = path ? path.to_s.end_with?(".erb") : RailsAiContext::ErbSource.tagged?(text)
        return strip_string_literals(RailsAiContext::ErbSource.tag_bodies(text)) if erb
        return text unless path.to_s.end_with?(*RenderCalls::RUBY_TEMPLATE_EXTENSIONS)

        strip_string_literals(RailsAiContext::RubySource.without_comments(text))
      end
      private_class_method :read_code_in

      # Detect whether a view file is a Phlex view (Ruby DSL, not ERB)
      def self.phlex_view?(path, content)
        return false unless path.end_with?(".rb")

        # Check for Phlex class patterns: inherits from a View/Base class and defines view_template
        subclass = view_template = false
        AstWalk.each(AstCache.parse_string(content).value) do |node|
          subclass ||= node.is_a?(Prism::ClassNode) && !node.superclass.nil?
          view_template ||= node.is_a?(Prism::DefNode) && node.name == :view_template
        end
        subclass && view_template
      end

      # Extract component render calls from Phlex Ruby DSL
      # Matches: render ComponentName.new(...), render(ComponentName.new(...))
      # Also matches: render Components::Nested::Name.new(...)
      def self.extract_phlex_component_renders(content)
        components = Set.new
        RailsAiContext::RubySource.code_only(content).scan(RenderCalls::COMPONENT_RENDER).each do |match|
          components << match[0]
        end
        components.to_a.sort
      end

      # A data attribute written as HTML (`=`) or as a HAML/Ruby hash key
      # (`=>` or `:`). One builder so every scan reads all three spellings.
      def self.data_attr(name)
        /#{Regexp.escape(name)}["']?\s*(?:=>|=|:)\s*["']([^"']*)["']/
      end

      DATA_CONTROLLER_ATTR = data_attr("data-controller")

      # `data: { controller: "x" }` in markup, never the routing `url_for(controller: "x")`:
      # read only from the data hash's own keys.
      DATA_HASH_CONTROLLER = /(?<![\w-])controller:\s*["']([^"']+)["']/

      # Phlex keyword attribute: data_controller: "x".
      PHLEX_CONTROLLER_ATTR = /\bdata_controller:\s*["']([^"']+)["']/

      # Every Stimulus controller an element in this template declares.
      def self.stimulus_refs(content)
        (content.scan(DATA_CONTROLLER_ATTR).flat_map { |m| m[0].split } +
          data_hash_controllers(content) +
          content.scan(PHLEX_CONTROLLER_ATTR).flat_map { |m| m[0].split }).uniq
      end

      # The markup and the Ruby in its tags read apart; a name an ERB tag writes into the attribute is left out.
      def self.template_stimulus_refs(source)
        markup = without_html_comments(source).gsub(RailsAiContext::ErbSource::TAG, "<%%>")
        (stimulus_refs(markup) + stimulus_refs(RailsAiContext::ErbSource.tag_bodies(source))).reject { |name| name.include?("<%") }.uniq
      end

      def self.data_hash_controllers(content)
        content.to_enum(:scan, DATA_HASH).flat_map do
          hash = RailsAiContext::Brackets.span(content, Regexp.last_match.end(0), comments: :ruby) or next []
          keys = +""
          RailsAiContext::Brackets.each_top_level(hash[1...-1], comments: :ruby) { |piece, kind| keys << (kind == :group ? " " : piece) }
          keys.scan(DATA_HASH_CONTROLLER).flat_map { |m| m[0].split }
        end
      end
      private_class_method :data_hash_controllers

      # An app's own helper names its controller as surely as data-controller does.
      IDENTIFIER_HELPER = /\b(?:content|body)_controller\s*\(?\s*["']([\w-]+)["']/
      TARGET_ATTR = /\bdata-([\w-]+?)-target\s*[:=]/
      TARGET_KEY = /["']([\w-]+?)-target["']\s*(?:=>|:)/
      # One descriptor: optional `event.filter->`, `identifier#method`, then `:options`.
      ACTION_DESCRIPTOR = /(?:\A|\s)([\w:.@+-]+->)?([\w-]+)#\w+((?::\w+)*)(?=\s|\z)/
      # A markup key and its quoted value: `data-action="..."`, `"data-action" => "..."`,
      # `hiddenFieldAction: "..."`; `action_key_kind` decides whether it is an action.
      KEY_VALUE = /(?<![\w-])["']?([A-Za-z_][\w-]*)["']?\s*(?:=>|=|:)\s*(["'])((?:(?!\2).)*)\2/m
      DATA_HASH = /\bdata:\s*(?=\{)/
      # `data-action`, `confirm_actions`, `hiddenFieldAction`, `REFRESH_ACTION`. A bare
      # `action` outside a data hash can list routes, so it is read strictly.
      ACTION_KEY = /\A(?:[\w-]*[_-]actions?|[a-z]\w*Actions?|[A-Z][A-Z0-9_]*_ACTIONS?)\z/
      BARE_ACTION = /\A(?:actions?|ACTIONS?)\z/
      CONTROLLER_KEY = /\Adata[-_]controller\z/

      # Every identifier a file names, however: wider than `stimulus_refs`, since a
      # file that only sets a target or an action still says what it is called.
      def self.stimulus_identifiers(content, ruby: false)
        content = RailsAiContext::RubySource.without_comments(content) if ruby
        (stimulus_refs(content) + helper_identifiers(content, ruby) +
          [ TARGET_ATTR, TARGET_KEY ].flat_map { |pattern| content.scan(pattern).flatten } +
          (ruby ? ruby_identifiers(content) : action_identifiers(content))).uniq
      end

      # A helper call counts where Ruby makes it, not in a string or page text; HAML and Slim are read whole.
      def self.helper_identifiers(content, ruby)
        calls = content.to_enum(:scan, IDENTIFIER_HELPER).map { Regexp.last_match }
        return [] if calls.empty?

        return calls.map { |call| call[1] } unless ruby || RailsAiContext::ErbSource.tagged?(content)

        code = ruby ? RailsAiContext::RubySource.code_only(content) : RailsAiContext::ErbSource.masked(content, only: IDENTIFIER_HELPER)
        calls.filter_map { |call| call[1] if code[call.begin(0)] != " " }
      end
      private_class_method :helper_identifiers

      # Descriptors are read inside quoted values only, so `users#show` in
      # prose is not a controller.
      # The one rule for an action key, in markup and Ruby alike: a named action key
      # is read whole, a bare `action` strictly unless it sits in a data hash.
      def self.action_descriptors(name, values, in_data_hash:)
        if name.match?(ACTION_KEY) || (in_data_hash && name.match?(BARE_ACTION))
          values.flat_map { |value| descriptors_in(value) }
        elsif name.match?(BARE_ACTION)
          values.flat_map { |value| descriptors_in(value, strict: true) }
        else
          []
        end
      end

      def self.action_identifiers(content)
        found = content.scan(KEY_VALUE).flat_map { |key, _quote, value| action_descriptors(key, [ value ], in_data_hash: false) }
        content.to_enum(:scan, DATA_HASH).each do
          hash = RailsAiContext::Brackets.span(content, Regexp.last_match.end(0), comments: :ruby) or next
          found.concat(hash.scan(KEY_VALUE).flat_map { |key, _quote, value| action_descriptors(key, [ value ], in_data_hash: true) })
        end
        found
      end

      # `strict`: only a descriptor with an event or an option, since outside a data
      # hash a bare `controller#action` is as likely a Rails route.
      def self.descriptors_in(value, strict: false)
        value.scan(ACTION_DESCRIPTOR).filter_map do |event, identifier, options|
          identifier unless strict && event.nil? && options.empty?
        end
      end

      # A Ruby file's identifiers through its AST: `controller:` in a `data` hash
      # (`tag.div(data: {...})`, `data = {...}`), and an action key's or variable's value.
      def self.ruby_identifiers(source)
        return [] unless (source.include?("controller") && source.include?("data")) || source.match?(/action/i)

        root = AstCache.parse_uncached(source).value

        found = []
        AstWalk.each(root) do |node|
          # A method named for data attributes (`def data`, `def card_data`) returns a data hash.
          if node.is_a?(Prism::DefNode) && node.name.to_s.match?(/\A(?:\w+_)?data\z/)
            Array(node.body&.then { |b| b.is_a?(Prism::StatementsNode) ? b.body : [ b ] }).each { |n| data_controllers(n, found) }
            next
          end

          name, value =
            case node
            when Prism::AssocNode
              [ key_name(node.key), node.value ]
            when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::ConstantWriteNode
              [ node.name.to_s.delete_prefix("@"), node.value ]
            end
          next unless name

          data_controllers(value, found) if name == "data"
          found.concat(string_parts(value).flat_map(&:split)) if name.match?(CONTROLLER_KEY)
          found.concat(action_descriptors(name, string_parts(value), in_data_hash: false))
        end
        found.uniq
      rescue StandardError, ScriptError => e
        RailsAiContext.debug_fail(e, [], label: "ruby_identifiers")
      end

      def self.key_name(key)
        key.unescaped if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
      end

      # The literal text in a value: every string in it, both branches of a
      # conditional, the fixed parts of an interpolation.
      def self.string_parts(node)
        AstWalk.each(node).select { |n| n.is_a?(Prism::StringNode) }.map(&:unescaped)
      end

      def self.data_controllers(hash, found)
        return unless hash.is_a?(Prism::HashNode) || hash.is_a?(Prism::KeywordHashNode)

        hash.elements.each do |element|
          next unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode)

          key = element.key.unescaped
          if key == "controller"
            found.concat(element.value.unescaped.split) if element.value.is_a?(Prism::StringNode)
          else
            found.concat(action_descriptors(key, string_parts(element.value), in_data_hash: true))
          end
        end
      end
      private_class_method :key_name, :string_parts, :data_controllers

      # Extract helper method calls from Phlex views
      # Phlex views use include to pull in helpers, and call them directly
      PHLEX_HELPER_METHODS = %w[
        link_to image_tag content_for button_to form_with form_for
        content_tag tag number_to_currency number_to_human
        time_ago_in_words distance_of_time_in_words
        truncate pluralize raw sanitize dom_id
      ].freeze

      def self.extract_phlex_helper_calls(content)
        code = RailsAiContext::RubySource.code_only(content)
        PHLEX_HELPER_METHODS.select { |method| code.match?(/\b#{method}\b/) }
      end

      private

      def scan_templates
        templates = {}
        RailsAiContext::ViewFile.each(root).each do |path, relative|
          next if File.basename(path).start_with?("_") # skip partials
          next if RailsAiContext::ViewFile.in_layouts?(relative)
          # An asset that happens to sit under app/views is not a template:
          # counted as one, and the ivar regex read names out of its bytes.
          next unless RailsAiContext::ViewFile.template?(path)

          content = RailsAiContext::SafeFile.read(path) or next
          markup = self.class.strip_markup_comments(content)

          entry = {
            lines: content.lines.count,
            ivars: extract_ivars(content, path),
            partials: extract_partial_refs(markup, File.dirname(relative), path),
            stimulus: self.class.template_stimulus_refs(markup)
          }
          if self.class.phlex_view?(path, content)
            entry.merge!(
              components: self.class.extract_phlex_component_renders(markup),
              helpers: self.class.extract_phlex_helper_calls(markup),
              phlex: true
            )
          end
          templates[relative] = entry
        end
        templates
      end

      # A string literal inside a tag body is text the template prints, so a
      # `@handle` in it names no instance variable - a Slack user id in a
      # quoted string was reported as the template's interface. What a double
      # quoted string interpolates is code, and an ivar read there is real, so
      # only the interpolations survive.
      def self.strip_string_literals(ruby)
        # One line at a time. A Ruby literal may span lines and rarely does in
        # a template, while an apostrophe in a comment is ordinary: read as an
        # opening quote it swallowed every line up to the next apostrophe, and
        # every ivar in between with it. One pass, so whichever quote opens
        # first owns the literal: `"Don't"` is not the start of a single-quoted
        # string.
        ruby.lines.map { |line|
          line.gsub(STRING_LITERAL) do |literal|
            next "''" if literal.start_with?("'")

            RailsAiContext::MarkupSource.interpolations(literal, sigils: true).map { |code| "\#{#{strip_string_literals(code)}}" }.join(" ")
          end
        }.join
      end

      # Each part of a double-quoted body reads one way and nothing recurses, so Ruby memoizes the match.
      # shortcut: `#{}` holds braces three deep and a string with deeper ones is not read as a string; add a level when a real view needs one.
      BRACES = /\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\}/
      STRING_LITERAL = /"(?:[^"\\\n#]|\\.|#+(?:#{BRACES}|\\.|[^{"\\\n#]))*#*"|'(?:\\.|[^'\\\n])*'/

      # Blanks HAML `-#` comments (and what is indented under them), ERB `<%# %>`
      # tags and the text of HTML comments, keeping their lines so nothing else shifts.
      def self.strip_markup_comments(content)
        return content unless content.include?("-#") || content.include?("<%#") || content.include?("<%-#") || content.include?("<!--")

        block_indent = nil
        without_html_comments(content.gsub(/<%-?#.*?%>/m, "")).lines.map { |line|
          indent = line[/\A[ \t]*/].length
          if block_indent && (line.strip.empty? || indent > block_indent)
            "\n"
          elsif (opener = line.match(/\A([ \t]*)-#/))
            block_indent = opener[1].length
            "\n"
          else
            block_indent = nil
            line
          end
        }.join
      end

      HTML_COMMENT = /<!--.*?-->/m

      # ERB inside an HTML comment still runs, so its tags stay; a `<!--` written inside a tag opens no comment.
      def self.without_html_comments(content)
        return content unless content.include?("<!--")

        content.gsub(Regexp.union(RailsAiContext::ErbSource::TAG, HTML_COMMENT)) do |piece|
          next piece unless piece.start_with?("<!--")

          "<!--#{piece[4...-3].gsub(Regexp.union(RailsAiContext::ErbSource::TAG, /[^\n]/)) { |part| part.length > 1 ? part : " " }}-->"
        end
      end
      private_class_method :without_html_comments

      def extract_ivars(content, path = nil)
        self.class.ivars_in(content, path: path)
      end

      def scan_partials
        partials = {}
        RailsAiContext::ViewFile.each(root, "**/_*").each do |path, relative|
          next unless RailsAiContext::ViewFile.template?(path)
          content = RailsAiContext::SafeFile.read(path) or next
          markup = self.class.strip_markup_comments(content)
          code = self.class.code_in(markup, path: path)
          builders = RenderCalls.form_builders(markup, path: path)
          partials[relative] = {
            lines: content.lines.count,
            fields: extract_model_fields(code, builders.keys),
            helpers: extract_helper_calls(code),
            partials: extract_partial_refs(markup, File.dirname(relative), path, builders: builders)
          }
        end
        partials
      end

      EXCLUDED_METHODS = %w[
        each map select reject first last size count any? empty? present? blank?
        new build create find where order limit nil? join class html_safe
        to_s to_i to_f inspect strip chomp downcase upcase capitalize
        humanize pluralize singularize truncate gsub sub scan match split
        freeze dup clone length bytes chars reverse uniq compact flatten
        flat_map zip sort sort_by min max sum group_by
        persisted? new_record? valid? errors reload save destroy update
        delete respond_to? is_a? kind_of? send try
        abs round ceil floor
        strftime iso8601 beginning_of_day end_of_day ago from_now
      ].freeze

      # A partial handed its builder as a local declares no block, so the names
      # Rails guides (`f`) and the scaffold generator (`form`) use stand in.
      FORM_BUILDER_LOCALS = %w[f form].freeze

      def extract_model_fields(content, builders = [])
        fields = []
        # Only extract from @variable.field patterns (instance variable receivers)
        content.scan(/@\w+\.(\w+)/).each do |m|
          field = m[0]
          next if field.length < 3 || field.length > 40
          next if field.match?(/\A[0-9a-f]+\z/)
          next if field.match?(/\A[A-Z]/)
          next if EXCLUDED_METHODS.include?(field)
          next if field.start_with?("to_", "html_")
          next if field.end_with?("?", "!")
          fields << field
        end
        # Also extract from form helper symbols: f.text_field :name, form.select :status
        names = (FORM_BUILDER_LOCALS | builders).map { |name| Regexp.escape(name) }.join("|")
        content.scan(/(?<![\w.@])(?:#{names})\.\w+\s+:(\w+)/).each do |m|
          fields << m[0] if m[0].length >= 2
        end
        fields.uniq.first(15)
      end

      def extract_helper_calls(content)
        helpers = []
        # Custom helper methods (render_*, format_*); route helpers are left to the routes tool
        content.scan(/\b(render_\w+|format_\w+)\b/).each { |m| helpers << m[0] }
        helpers.uniq
      end

      def extract_partial_refs(content, folder = ".", path = nil, builders: RenderCalls.form_builders(content, path: path))
        refs = []
        spans = []
        # The partial or template a render call names, positionally or as a
        # keyword anywhere in its arguments, with or without parentheses.
        RenderCalls.render_calls(content, path: path).each do |at, args, block|
          spans << (at...(at + args.length))
          named = RenderCalls.rendered_names(args, block: block)
          # An interpolated name is decided at runtime, not a partial on disk.
          refs.concat(named.select { |name| name.match?(RenderCalls::PARTIAL_NAME) })
          chain = RenderCalls.render_line(args)[RenderCalls::IMPLICIT_RENDER, 1] if named.empty?
          partial = chain && !RenderCalls::RENDER_KEYWORD_ARGS.include?(chain.delete_prefix("@")) && builders.fetch(chain) do
            RenderedRecord.rendered_partial(chain, folder, root, @rendered_models ||= {}, booted: booted?, partials: partial_names)
          end
          refs << partial if partial
        end
        # A render call's own arguments were read above, where a `partial:`
        # key nested in its locals is no partial of its own.
        code = nil
        content.to_enum(:scan, RenderCalls::PARTIAL_ARG).each do
          match = Regexp.last_match
          next if spans.any? { |span| span.cover?(match.begin(0)) }

          code ||= ruby_code(content, path)
          next if code[match.begin(0)] == " "
          next if RenderCalls.nested_hash_key?(code, match.begin(0))

          refs << match[2] if match[2].match?(RenderCalls::PARTIAL_NAME)
        end
        # Phlex: render ComponentName.new(...) or render(ComponentName.new(...)); a render call found above is code already.
        content.to_enum(:scan, RenderCalls::COMPONENT_RENDER).each do
          match = Regexp.last_match
          at = match.begin(0)
          next unless spans.any? { |span| span.begin == at + "render".length } || (code ||= ruby_code(content, path))[at] != " "

          refs << match[1]
        end
        refs.uniq
      end

      # Only a tag that can hold what the partial scans read is parsed.
      def ruby_code(content, path)
        RenderCalls.code_text(content, RenderCalls.template_kind(content, path), /render|partial/)
      end

      # Globbed on its own: scan_partials reads each partial's references, which need the whole set first.
      def partial_names
        @partial_names ||= RenderCalls.partials_on_disk(root)
      end
    end
  end
end
