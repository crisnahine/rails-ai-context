# frozen_string_literal: true

require "pathname"
require "open3"
require "json"
require "prism"

module RailsAiContext
  module Tools
    class Validate < BaseTool
      tool_name "rails_validate"
      description "Validate syntax and semantics of Ruby, ERB, and JavaScript files in a single call. " \
        "Use when: after editing files, before committing, to catch syntax errors and Rails-specific issues. " \
        "Pass files:[\"app/models/user.rb\"], use level:\"rails\" for semantic checks (missing partials, route helpers, " \
        "column refs in validates/permit/callbacks)."

      def self.max_files
        RailsAiContext.configuration.max_validate_files
      end

      input_schema(
        properties: {
          files: {
            type: "array",
            items: { type: "string" },
            description: "File paths relative to Rails root (e.g. ['app/models/post.rb', 'app/views/posts/index.html.erb'])"
          },
          level: {
            type: "string",
            enum: %w[syntax rails],
            description: "Validation level. syntax: check syntax only (default, fast). rails: syntax + semantic checks (partial existence, route helpers, column refs in validates/permit/callbacks)."
          }
        },
        required: %w[files]
      )

      guide_row(
        order: 5,
        mcp: "rails_validate(files:[...], level:\"rails\")",
        cli_args: "files=a.rb,b.rb level=rails",
        summary: "Syntax + semantic validation (run after each edit)"
      )

      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      # ── Main entry point ─────────────────────────────────────────────

      VALID_LEVELS = %w[syntax rails].freeze

      def self.call(files:, level: "syntax", server_context: nil)
        # Both spellings, because the JSON form this used to suggest is not
        # something the CLI accepts - following the advice produced
        # "file not found" with the literal brackets in the name.
        if files.nil? || files.empty?
          return text_response(
            "No files provided. Pass paths relative to Rails root - " \
            "CLI: `--files app/models/post.rb app/models/user.rb`, " \
            "MCP: `files: [\"app/models/post.rb\"]`."
          )
        end
        return text_response("Too many files (#{files.size}). Maximum is #{max_files} per call.") if files.size > max_files
        return text_response("Unknown level: '#{echo_input(level)}'. Valid values: #{VALID_LEVELS.join(', ')}") unless VALID_LEVELS.include?(level)

        # Every check below keys on the path as written from the Rails root.
        files = files.map { |file| file.is_a?(String) ? root_relative(file) : file }
        results = []
        passed = 0
        total = 0
        # Brakeman scans the app once, so findings are grouped by file before the loop and print
        # under their own file.
        brakeman = level == "rails" ? ValidateSemantics.check_brakeman_security(files) : {}

        files.each do |file|
          if file.nil? || file.strip.empty?
            results << "- (empty) - skipped (empty filename)"
            next
          end

          located = RailsAiContext::SafePath.locate(file, under: rails_app.root.to_s)
          case located.refusal
          when :sensitive then results << "\u2717 #{echo_input(file)} - Path not allowed (sensitive file)"
          when :traversal then results << "\u2717 #{echo_input(file)} - Path not allowed (#{traversal_reason(file)})"
          when :outside then results << "\u2717 #{echo_input(file)} - Path not allowed (it resolves outside the Rails root)"
          when :too_large then results << "\u2717 #{echo_input(file)} - file too large"
          when :missing
            if File.directory?(rails_app.root.join(file))
              results << "\u2717 #{echo_input(file)} - a directory, not a file. Name the files in it to check."
            else
              suggestion = find_file_suggestion(file)
              hint = suggestion ? " Did you mean '#{suggestion}'?" : ""
              results << "\u2717 #{echo_input(file)} - file not found.#{hint}"
            end
          end

          total += 1
          next unless located.ok?

          real_path = Pathname.new(located.realpath)
          ok, msg, warnings = if file.end_with?(".rb")
            validate_ruby(real_path)
          elsif file.end_with?(".html.erb") || file.end_with?(".erb")
            validate_erb(real_path)
          elsif file.end_with?(*JAVASCRIPT_EXTENSIONS)
            validate_javascript(real_path)
          else
            results << "- #{file} - skipped (unsupported file type)"
            total -= 1
            next
          end

          # A check that could not judge the file says why rather than passing it.
          if ok == :skipped
            results << "- #{file} - skipped (#{msg})"
            total -= 1
            next
          end

          if ok
            results << "\u2713 #{file} - syntax OK"
            passed += 1
          else
            results << "\u2717 #{file} - #{msg}"
          end

          (warnings || []).each { |w| results << "  \u26A0 #{w}" }

          if level == "rails" && ok
            rails_warnings = ValidateSemantics.check_rails_semantics(file, real_path)
            rails_warnings.each { |w| results << "  \u26A0 #{w}" }
          end

          brakeman.delete(file)&.each { |w| results << "  \u26A0 #{w}" }
        end

        # A finding for a file the loop never printed a heading for. The
        # message names the file, and no indent claims it for another.
        brakeman.each_value { |found| found.each { |w| results << "\u26A0 #{w}" } }

        output = results.join("\n")
        output += "\n\n#{passed}/#{total} files passed"
        # A failed validation is the tool's core negative verdict, not
        # advisory guidance - flag it as an MCP error so CLI callers exit
        # non-zero. Mirrors the SQL-error promotion in query.rb.
        return error_response(output) if passed < total

        text_response(output)
      end

      # ── Ruby validation ──────────────────────────────────────────────

      # SafePath refuses these by how they are written, before looking at the
      # disk, so `app/models/../models/x.rb` is refused though it lands inside
      # the root, and saying "outside Rails root" sent the caller looking for
      # the wrong mistake.
      private_class_method def self.traversal_reason(file)
        if file.include?("\0") then "it contains a NUL byte"
        elsif RailsAiContext::SafePath.absolute?(file) then "an absolute path; name it relative to the Rails root"
        else "it contains '..'; name it relative to the Rails root without '..'"
        end
      end

      # A file of the same name in a common Rails directory, then anywhere under
      # app/, that the tool would validate: never the path asked for, a
      # directory, or a link that resolves nowhere.
      private_class_method def self.find_file_suggestion(file)
        root = rails_app.root.to_s
        basename = File.basename(file)
        asked = File.expand_path(file, root)
        %w[app/models app/controllers app/views app/helpers app/jobs app/mailers
           app/services app/channels lib config].each do |dir|
          candidate = File.join(dir, basename)
          next if File.join(root, candidate) == asked

          located = RailsAiContext::SafePath.locate(candidate, under: root)
          return candidate if located.ok? || located.refusal == :too_large
        end

        RailsAiContext::FileWalk.each_file(File.join(root, "app"), root: root)
          .select { |path| File.basename(path) == basename && path != asked }.min&.delete_prefix("#{root}/")
      rescue => e
        RailsAiContext.debug_fail(e, nil, label: "find_file_suggestion")
      end

      private_class_method def self.validate_ruby(full_path)
        result = AstCache.parse(full_path.to_s, ruby: app_ruby_version)
        return too_deep(result.cut_line) if result.respond_to?(:cut_line)

        basename = File.basename(full_path.to_s)
        warnings = result.warnings.map do |w|
          "#{basename}:#{w.location.start_line}:#{w.location.start_column}: warning: #{w.message}"
        end

        if result.success?
          [ true, nil, warnings ]
        else
          errors = result.errors.first(5).map do |e|
            "#{basename}:#{e.location.start_line}:#{e.location.start_column}: #{e.message}"
          end
          [ false, errors.join("\n") + grammar_note, warnings ]
        end
      rescue => _e
        validate_ruby_subprocess(full_path)
      end

      # The parse stops where the text nests deeper than AstCache reads, so an error there would be the cut's, not the file's.
      private_class_method def self.too_deep(line)
        [ :skipped, "it nests deeper than #{AstCache::MAX_NESTING} brackets on line #{line}, " \
                    "so its syntax was not checked past that line", [] ]
      end

      # Booted, the interpreter running this is the app's own; statically the app's declared Ruby, else this one.
      private_class_method def self.app_ruby_version
        (GemLock.for(rails_app.root.to_s).ruby_version if RailsAiContext.static_tier?) || RUBY_VERSION
      end

      # JRuby or TruffleRuby names its own version, not the Ruby it implements, so the
      # running Ruby's grammar may reject what the app's engine accepts.
      private_class_method def self.grammar_note
        return "" unless RailsAiContext.static_tier?

        lock = GemLock.for(rails_app.root.to_s)
        return "" if lock.ruby_version || lock.ruby_engine.nil?

        "\n(checked with Ruby #{RUBY_VERSION}'s grammar; the app declares #{lock.ruby_engine} and no Ruby version, " \
          "and that engine may implement an older Ruby)"
      end

      private_class_method def self.validate_ruby_subprocess(full_path)
        result, status = Open3.capture2e("ruby", "-c", full_path.to_s)
        if status.success?
          [ true, nil, [] ]
        else
          error_lines = result.lines
            .reject { |l| l.strip.empty? || l.include?("Syntax OK") }
            .first(5)
            .map { |l| l.strip.sub(full_path.to_s, File.basename(full_path.to_s)) }
          [ false, error_lines.any? ? error_lines.join("\n") : "syntax error", [] ]
        end
      end

      # ── ERB validation ───────────────────────────────────────────────

      # Rails compiles a template into a method body, so `yield` parses and a
      # top-level `break` does not; the verdict comes from the same shape.
      ERB_METHOD = [ "# encoding: utf-8\ndef __erb_syntax_check\n", "\nend" ].freeze
      # The same with the template inside a brace block too. A keyword the
      # template leaves unpaired then fails on its own line, where in the
      # method alone it pairs with the wrapper's `end` and Prism blames that.
      ERB_BLOCK = [ "# encoding: utf-8\ndef __erb_syntax_check\nproc {\n", "\n}\nend" ].freeze

      private_class_method def self.validate_erb(full_path)
        content = File.binread(full_path).force_encoding("UTF-8")
        erb_src = RailsAiContext::ErbSource.compiled(content)

        result = parse_erb(erb_src, ERB_METHOD)
        if result.respond_to?(:cut_line)
          return too_deep(result.cut_line - ERB_METHOD[0].count("\n") - RailsAiContext::ErbSource.compiled_header_lines(erb_src))
        end
        return [ true, nil, [] ] if result.success?

        [ false, erb_errors(erb_src, content.lines.size, result).join("\n") + grammar_note, [] ]
      rescue => e
        [ false, "ERB check error: #{e.message}", [] ]
      end

      private_class_method def self.parse_erb(erb_src, wrapper)
        AstCache.parse_string("#{wrapper[0]}#{erb_src}#{wrapper[1]}", ruby: app_ruby_version)
      end

      # Each error on the template line it names. One outside the template is
      # the wrapper's, so the brace-block parse is asked where the unpaired
      # keyword sits; when neither parse places the error inside, it is where
      # the template ends, still waiting for a closing `)`, `}` or `end`.
      private_class_method def self.erb_errors(erb_src, template_lines, result)
        header = RailsAiContext::ErbSource.compiled_header_lines(erb_src)
        found = erb_errors_within(result, ERB_METHOD, header, template_lines)
        return found.first(5) if found.any?

        nested = parse_erb(erb_src, ERB_BLOCK)
        found = erb_errors_within(nested, ERB_BLOCK, header, template_lines)
        return found.first(5) if found.any?

        # What both wrappers report is the template's; the rest names a
        # wrapper. An older Prism (1.4) words the two apart and places both
        # past the template, so there what names no wrapper is the template's:
        # an `if` left open, not the `def` it was wrapped in.
        messages = result.errors.map(&:message).uniq
        nested_messages = nested.errors.map(&:message).uniq
        shared = messages & nested_messages
        own = (messages + nested_messages).uniq.grep_v(WRAPPER_MESSAGE)
        picked = if shared.any? then shared elsif own.any? then own else messages end
        picked.first(5).map { |message| "end of template: #{message}" }
      end

      # What a parse says about the wrapper itself: its `def`, its braces, the
      # input running out before them.
      WRAPPER_MESSAGE = /`def` statement|'\{'\.\.'\}'|unexpected '\}'|end-of-input|top level context/

      # ERB writes its magic comments above the template's first line, and the
      # wrapper's opening lines come before those.
      private_class_method def self.erb_errors_within(result, wrapper, header, template_lines)
        offset = wrapper[0].count("\n") + header
        result.errors.filter_map do |e|
          line = e.location.start_line - offset
          "line #{line}: #{e.message}" if line.between?(1, [ template_lines, 1 ].max)
        end.uniq
      end

      # ── JavaScript validation ────────────────────────────────────────

      JAVASCRIPT_EXTENSIONS = %w[.js .mjs .cjs].freeze

      # What CommonJS rejects only because the source is an ES module. Node
      # retries a .js file whose package declares no type as a module on
      # exactly these, so none of them is the file's own error.
      ESM_ONLY_SYNTAX = Regexp.union(
        "Cannot use import statement outside a module",
        "Unexpected token 'export'",
        "Cannot use 'import.meta' outside a module",
        "await is only valid in async functions and the top level bodies of modules",
        /Identifier '(?:module|exports|require|__filename|__dirname)' has already been declared/
      )

      # A tag opening where an expression should start is JSX, which node
      # does not parse, rather than a broken script.
      JSX_TAG = %r{<(?:/?[A-Za-z]|>)}

      # A decorator: `@` opening a name or a parenthesis where a class or a
      # member starts, `export @dec class` included - never straight after
      # a name, a `.` or a closing bracket. Babel, TypeScript and esbuild
      # compile one; Node 22 parses none.
      DECORATOR = /(?<![\p{Alnum}_$.)\]])(?:export\s+(?:default\s+)?)?@[\p{Alpha}_$(]/

      # Flow reads its pragma - `// @flow`, `/* @flow strict */` - from the
      # comments a file opens with.
      LEADING_COMMENTS = %r{\A(?:#![^\n]*)?(?:\s|//[^\n]*|/\*.*?\*/)*}m
      FLOW_PRAGMA = /@flow\b/

      # A slash opens a regular expression where a value is expected: after
      # one of these characters or keywords. After a name, a number, `)` or
      # `]` it divides.
      REGEX_AFTER = "(,=:[!&|?{};+-*%<>~^".chars.freeze
      REGEX_KEYWORDS = %w[return typeof instanceof in of new delete void throw case do else yield await].freeze

      # Where Babel reads its configuration, besides a "babel" key in package.json.
      BABEL_CONFIGS = %w[babel.config.js babel.config.cjs babel.config.mjs babel.config.cts babel.config.json
                         .babelrc .babelrc.js .babelrc.cjs .babelrc.mjs .babelrc.cts .babelrc.json].freeze

      # `node -c file.js` leaves the module system to Node, and for a .js file
      # whose package declares no type Node 22 decides it by retrying as a
      # module - a retry the check skips, so every Stimulus controller passed,
      # broken or not. The source goes to node on stdin with its type spelled
      # out, which parses it for real and writes nothing next to the app.
      private_class_method def self.validate_javascript(full_path)
        @node_state ||= node_state
        return javascript_without_node(full_path, @node_state) unless @node_state == :ok

        source = RailsAiContext::SafeFile.read(full_path)
        return [ false, "could not read file", [] ] unless source

        type = javascript_module_type(full_path)
        ok, output = node_check(source, type || "commonjs")
        ok, output = node_check(source, "module") if !ok && type.nil? && node_message(output).to_s.match?(ESM_ONLY_SYNTAX)
        return [ true, nil, [] ] if ok

        line = output[/^\[stdin\]:(\d+)$/, 1]&.to_i
        error = node_error(output, line, File.basename(full_path.to_s))
        compiled = compiled_syntax(full_path, source, output, line, error)
        compiled ? [ :skipped, compiled ] : [ false, error, [] ]
      end

      # Why what node stopped at is no verdict on the file: syntax node does
      # not parse that the app's own toolchain compiles, so a commit is
      # never stopped for it. JSX and a decorator are told by where node
      # stopped. In a file that declares Flow, or one Babel compiles, any
      # syntax may be the toolchain's, and node's error is named beside the
      # skip. nil where nothing compiles the file and node's error is its
      # own - TypeScript's annotations in a .js file among them, which
      # neither TypeScript nor esbuild takes there.
      private_class_method def self.compiled_syntax(full_path, source, output, line, error)
        text = source.lines[line - 1].to_s if line
        if node_message(output) == "SyntaxError: Unexpected token '<'" && text&.match?(JSX_TAG)
          return "line #{line} is JSX, which node does not parse"
        end

        column = caret_column(output)
        return "line #{line} is a decorator, which node does not parse" if column && text&.index(DECORATOR, column) == column
        return "it is Flow (@flow), which node does not parse; node stops at #{error}" if source[LEADING_COMMENTS].match?(FLOW_PRAGMA)

        config = babel_config(full_path)
        "Babel compiles it (#{config}), taking syntax node does not parse; node stops at #{error}" if config
      end

      # The Babel configuration a file is compiled with, named from the app's
      # root: one in its directory or any above it, up to the top of the
      # app's repository, where a JavaScript workspace keeps one for every
      # package in it - or the app's root outside one. nil for none.
      private_class_method def self.babel_config(full_path)
        root = File.realpath(rails_app.root.to_s)
        top = RailsAiContext::SafePath.git_root(root) || root
        dir = File.dirname(full_path.to_s)
        shown = ->(path) { Pathname.new(path).relative_path_from(Pathname.new(root)).to_s }
        while dir == top || dir.start_with?("#{top}/")
          name = BABEL_CONFIGS.find { |config| File.file?(File.join(dir, config)) }
          return shown.(File.join(dir, name)) if name

          manifest = File.join(dir, "package.json")
          return %("babel" in #{shown.(manifest)}) if babel_key?(manifest)

          dir = File.dirname(dir)
        end
        nil
      end

      private_class_method def self.babel_key?(manifest)
        return false unless File.file?(manifest)

        data = RailsAiContext::PackageJson.json(RailsAiContext::SafeFile.read(manifest).to_s)
        data.is_a?(Hash) && data.key?("babel")
      rescue JSON::ParserError
        false
      end

      # :ok, :missing, or :broken for a node on PATH that cannot start (a
      # missing shared library), whose loader error would read as every
      # file's syntax error.
      private_class_method def self.node_state
        _, status = Open3.capture2e("node", "--version")
        status.success? ? :ok : :broken
      rescue SystemCallError
        :missing
      end

      private_class_method def self.node_check(source, type)
        output, status = Open3.capture2e("node", "--check", "--input-type=#{type}", stdin_data: source)
        [ status.success?, output ]
      end

      # How Node itself decides: the extension, else the "type" of the nearest
      # package.json, looked for no higher than the app root. nil when that
      # package declares none, which is when Node tries both.
      private_class_method def self.javascript_module_type(full_path)
        case File.extname(full_path.to_s)
        when ".mjs" then return "module"
        when ".cjs" then return "commonjs"
        end

        root = File.realpath(rails_app.root.to_s)
        dir = File.dirname(full_path.to_s)
        while dir == root || dir.start_with?("#{root}/")
          manifest = File.join(dir, "package.json")
          if File.file?(manifest)
            type = (RailsAiContext::PackageJson.json(RailsAiContext::SafeFile.read(manifest).to_s)["type"] rescue nil)
            return %w[module commonjs].include?(type) ? type : nil
          end
          dir = File.dirname(dir)
        end
        nil
      end

      # Node prints "[stdin]:LINE", the source line, a caret under the fault
      # and then "SyntaxError: message".
      private_class_method def self.node_message(output)
        output.lines.map(&:strip).find { |l| l.match?(/\A[A-Z]\w*Error: /) }
      end

      # Shaped like the Ruby check's answer: file:line:column: message.
      private_class_method def self.node_error(output, line, basename)
        message = node_message(output)
        unless line && message
          lines = output.lines.map(&:strip).reject(&:empty?).first(3).map { |l| l.gsub("[stdin]", basename) }
          return lines.any? ? lines.join("\n") : "syntax error"
        end

        column = caret_column(output)
        "#{basename}:#{line}#{":#{column}" if column}: #{message}"
      end

      # Where on its line node stopped: the caret under the source line it
      # prints, which keeps that line's tabs.
      private_class_method def self.caret_column(output)
        output.lines.map(&:chomp).find { |l| l.match?(/\A\s*\^+\s*\z/) }&.index("^")
      end

      # Without node, balanced brackets are all that is known, which is no
      # verdict on the syntax; an unmatched one still is.
      private_class_method def self.javascript_without_node(full_path, state)
        why = state == :broken ? "node is on PATH but `node --version` fails" : "node is not installed"
        ok, message, = validate_javascript_fallback(full_path)
        return [ :skipped, "#{why}, so only bracket balance was checked" ] if ok

        [ false, "#{message} (#{why}; this is a bracket check only)", [] ]
      end

      private_class_method def self.validate_javascript_fallback(full_path)
        content = RailsAiContext::SafeFile.read(full_path)
        return [ false, "could not read file", [] ] unless content
        stack = []
        openers = { "{" => "}", "[" => "]", "(" => ")" }
        closers = { "}" => "{", "]" => "[", ")" => "(" }
        in_string = nil; in_line_comment = false; in_block_comment = false; escaped = false; prev_char = nil
        # A slash where a regex may start waits for the next character, which
        # can still make it a comment; inside the regex a class `[...]` may hold `/`.
        regex_ok = true; word = nil; slash = false; in_regex = false; in_class = false
        # last: the last character that was not a space, a name or a number.
        # postfix: the `+` or `-` just read follows a value, so a second one ends it.
        last = nil; postfix = false; regex_start = nil; no_regex_line = false
        chars = content.chars
        i = 0

        # The end of the file ends an open regex the way a line break does.
        while i < chars.length || in_regex
          char = chars[i] || "\n"
          if in_line_comment then (in_line_comment = false if char == "\n"); prev_char = char; i += 1; next end
          if in_block_comment then (in_block_comment = false if prev_char == "*" && char == "/"); prev_char = char; i += 1; next end
          if in_string
            if escaped then escaped = false
            elsif char == "\\" then escaped = true
            elsif char == in_string then in_string = nil
            end
            prev_char = char; i += 1; next
          end
          if slash
            slash = false
            # `/>` after `}` closes a JSX tag such as <Item key={i} />.
            in_regex = true unless char == "/" || char == "*" || (char == ">" && last == "}")
          end
          if in_regex
            # JavaScript allows no line break in a regex, escaped or not.
            if escaped && char != "\n" then escaped = false
            elsif char == "\\" then escaped = true
            # A regex never spans lines, so a slash that opens none closing on
            # its line divides: read the line again from after it, and open no
            # other regex on it, which keeps the rereading linear.
            elsif char == "\n"
              in_regex = in_class = escaped = false; no_regex_line = true
              i = regex_start + 1; prev_char = "/"; regex_ok = true; word = nil; last = "/"
              next
            elsif in_class then in_class = false if char == "]"
            elsif char == "[" then in_class = true
            elsif char == "/" then in_regex = false; regex_ok = false; word = nil; last = nil; prev_char = nil; i += 1; next
            end
            prev_char = char; i += 1; next
          end

          if char.match?(/[\w$]/)
            word = prev_char&.match?(/[\w$]/) && word ? word + char : char
            prev_char = char; i += 1; next
          end
          no_regex_line = false if char == "\n"

          case char
          when '"', "'", "`" then in_string = char; regex_ok = false; word = nil; last = nil
          when "/"
            if prev_char == "/" then in_line_comment = true
            # `</` opens a JSX closing tag.
            elsif !no_regex_line && prev_char != "<" && (word ? REGEX_KEYWORDS.include?(word) : regex_ok)
              slash = true; regex_start = i
            else regex_ok = true; word = nil; last = char
            end
          when "*"
            if prev_char == "/" then in_block_comment = true
            else regex_ok = true; word = nil; last = char
            end
          else
            unless char.match?(/\s/)
              after_value = word ? !REGEX_KEYWORDS.include?(word) : !regex_ok
              if (char == "+" || char == "-") && prev_char == char && postfix
                regex_ok = false; postfix = false
              else
                regex_ok = REGEX_AFTER.include?(char)
                postfix = (char == "+" || char == "-") && after_value
              end
              word = nil; last = char
            end
            if openers.key?(char) then stack << char
            elsif closers.key?(char)
              return [ false, "line #{content[0..i].count("\n") + 1}: unmatched '#{char}'", [] ] if stack.empty? || stack.last != closers[char]
              stack.pop
            end
          end
          prev_char = char
          i += 1
        end

        stack.empty? ? [ true, nil, [] ] : [ false, "unmatched '#{stack.last}'", [] ]
      end
    end
  end
end
