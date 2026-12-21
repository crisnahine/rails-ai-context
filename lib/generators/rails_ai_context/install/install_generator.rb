# frozen_string_literal: true

require "fileutils"
require "pathname"
require "json"
require "open3"
require "ripper"
require "shellwords"
require "thor/line_editor"

# Thor's interactive `ask` reads the line through Reline once the `readline`
# library is available, and Reline writes cursor control escape sequences
# (hide/show cursor, clear line) to support in-place editing - it does this
# even when neither end of the process is attached to a real terminal.
# Restrict it to genuine TTY sessions so piped or redirected runs (CI, `rails
# generate ... < /dev/null`, captured logs) get plain prompt text instead of
# raw escape codes; Thor already falls back to a plain, escape-free reader
# when this returns false.
class Thor
  module LineEditor
    class Readline
      def self.available?
        return false unless $stdin.tty? && $stdout.tty?

        begin
          require "readline"
        rescue LoadError
        end

        Object.const_defined?(:Readline)
      end
    end
  end
end

module RailsAiContext
  module Generators
    class InstallGenerator < Rails::Generators::Base
      desc "Install rails-ai-context: creates initializer, MCP config, and generates initial context files."

      # Rails drops an option a generator does not declare, so a mistyped flag,
      # or one this version predates, would run an install nobody asked for.
      check_unknown_options!

      def self.exit_on_failure?
        true
      end

      class_option :defaults, type: :boolean, default: false,
        desc: "Skip all interactive prompts and use each prompt's documented default (for CI/non-interactive use)"

      class_option :mcp_only, type: :boolean, default: false,
        desc: "Write the MCP config and nothing else: no CLAUDE.md, AGENTS.md, rules files or .ai-context.json"

      class_option :tools, type: :string,
        desc: "AI tools to set up, comma-separated, without asking: claude, cursor, copilot, opencode, codex or all"

      class_option :mcp, type: :boolean, default: false,
        desc: "Write the MCP config and the context files (the MCP setup, the first install's default), without asking"

      class_option :cli, type: :boolean, default: false,
        desc: "Write the context files and no MCP config (the CLI setup), without asking"

      class_option :prune, type: :boolean, default: false,
        desc: "Without asking, remove the generated files of AI tools dropped from the selection, " \
              "the gem's MCP entries on a switch to the CLI setup, the generated context files on a switch to the MCP-only setup, and legacy files"

      class_option :hook, type: :boolean, default: false,
        desc: "Install the pre-commit hook that checks staged Ruby, ERB and JavaScript files, without asking"

      BARE_GUARD_PATTERN = RailsAiContext::Install::InitializerFile::BARE_GUARD

      # The install in Program's order, this generator's own steps called at
      # their place: the initializer and the record, the pre-commit hook and
      # the context files. The flags are read first, so a bad one stops the
      # install before anything is asked or written.
      def install
        given = given_answers
        answers = RailsAiContext::Install::Program::Answers.new(tools: given[:tools], setup: given[:setup], prune: options[:prune],
                                                                defaults: options[:defaults])
        # A record that will not read stops the run below, and reading it here would warn about it a second time.
        unless RailsAiContext::Install::SelectionRecord.unreadable(root: install_root)
          RailsAiContext::UnbootedSettings.read(install_root).notes.each { |note| say note, :yellow }
        end
        run = RailsAiContext::Install::Program.run(answers, surface: program_surface, root: install_root) do |step, so_far|
          @selected_formats = so_far.tools
          @tool_mode = so_far.setup.tool_mode
          @context_files = so_far.setup.context_files
          case step
          when :boot then @hook_plan = plan_validation_hook
          when :record
            create_initializer
            create_yaml_config
          when :hook then install_validation_hook(@hook_plan)
          when :context then generate_context_files
          end
        end
        @held = run.held
        @plugin_off = run.plugin_off
        @removed_context_files = run.removed_context
      rescue RailsAiContext::Install::Program::RecordRefused => e
        say "Error: #{e.message}", :red
        exit 1
      end

      # The :standard preset's comment, its introspectors named from the
      # preset itself and wrapped under the line, so the list cannot fall
      # behind the code the way a typed copy did.
      def self.standard_preset_comment
        names = RailsAiContext::Configuration::PRESETS[:standard].map(&:to_s)
        lines = [ "#   :standard - #{CountPhrase.call(names.size, 'core introspector')} (" ]
        names.each_with_index do |name, index|
          word = "#{name}#{index == names.size - 1 ? ')' : ','}"
          if lines.last.end_with?("(")
            lines[-1] += word
          elsif lines.last.length + word.length + 1 > 74
            lines << "#               #{word}"
          else
            lines[-1] += " #{word}"
          end
        end
        lines.join("\n")
      end

      # All config sections with their marker comment and content.
      # Each section is identified by its marker (e.g., "── AI Tools ──").
      # On re-install, only sections NOT already present are appended.
      CONFIG_SECTIONS = {
        "AI Tools" => <<~SECTION,
            # ── AI Tools ──────────────────────────────────────────────────────
            # Which AI tools to generate context files for (selected during install)
            # Run `rails generate rails_ai_context:install` to change selection
            # config.ai_tools = %i[claude cursor copilot opencode codex]  # default: all

            # Tool invocation mode:
            #   :mcp - MCP primary + CLI fallback (default, requires `rails ai:serve`)
            #   :cli - CLI only (no MCP server needed, uses `rails 'ai:tool[NAME]'`)
            # config.tool_mode = :mcp

            # Whether this gem writes context files at all. false is MCP-only:
            # the server and the CLI still answer, and CLAUDE.md, AGENTS.md,
            # the rules directories and .ai-context.json are left alone.
            # config.context_files = true
        SECTION
        "Introspection" => <<~SECTION,
            # ── Introspection ─────────────────────────────────────────────────
            # Introspector preset:
            #   :full     - all #{CountPhrase.call(RailsAiContext::Configuration::PRESETS[:full].size, 'introspector')} (default)
            #{standard_preset_comment}
            # config.preset = :full

            # Context mode: :compact (default, ≤150 lines) or :full (dumps everything)
            # config.context_mode = :compact

            # Max lines for CLAUDE.md in compact mode
            # config.claude_max_lines = 150

            # Whether to generate root files (CLAUDE.md, AGENTS.md, etc.)
            # Set false to only generate split rules (.claude/rules/, .cursor/rules/, etc.)
            # config.generate_root_files = true

            # Anti-Hallucination Protocol: 6-rule verification section embedded in every
            # generated context file. Forces AI to verify facts before writing code.
            # Default: true. Set false to skip the protocol entirely.
            # config.anti_hallucination_rules = true

            # Every tool answer ends with one line asking the agent to offer you a
            # GitHub issue when rails-ai-context answered wrong. Set false to leave it out.
            # config.report_issue_line = true
        SECTION
        "Models & Filtering" => <<~SECTION,
            # ── Models & Filtering ────────────────────────────────────────────
            # Models to exclude from introspection
            # config.excluded_models += %w[AdminUser InternalThing]

            # Framework association names hidden from model output
            # (ActiveStorage, ActionText, ActionMailbox, Noticed associations are excluded by default)
            # config.excluded_association_names += %w[my_custom_framework_assoc]

            # Controllers to exclude from listings
            # config.excluded_controllers += %w[Admin::BaseController]

            # Route prefixes to hide with app_only filter
            # config.excluded_route_prefixes += %w[sidekiq/]
        SECTION
        "MCP Server" => <<~SECTION,
            # ── MCP Server ────────────────────────────────────────────────────
            # Cache TTL in seconds for introspection data
            # config.cache_ttl = 60

            # Max characters for any single tool response (safety net)
            # config.max_tool_response_chars = 200_000

            # Live reload: auto-invalidate MCP tool caches on file changes
            #   :auto - enable if `listen` gem is available (default)
            #   true  - enable, raise if `listen` gem is missing
            #   false - disable entirely
            # config.live_reload = :auto

            # Auto-mount HTTP MCP endpoint (for HTTP transport)
            # config.auto_mount = false
            # config.http_path = "/mcp"
            # config.http_port = 6029
        SECTION
        "File Size Limits" => <<~SECTION,
            # ── File Size Limits ──────────────────────────────────────────────
            # Increase for larger projects
            # config.max_file_size = 5_000_000         # Per-file read (5MB)
            # config.max_test_file_size = 1_000_000    # Test file read (1MB)
            # config.max_schema_file_size = 10_000_000 # schema.rb parse (10MB)
            # config.max_view_total_size = 10_000_000  # Doctor view-size threshold (10MB)
            # config.max_view_file_size = 1_000_000    # Accepted and stored; no check reads it (1MB)
            # config.max_search_results = 200          # Max search results per call
            # config.max_validate_files = 50           # Max files per validate call
        SECTION
        "Extensibility" => <<~SECTION,
            # ── Extensibility ─────────────────────────────────────────────────
            # Register additional MCP tool classes alongside the #{CountPhrase.call(RailsAiContext::Server.builtin_tools.size, 'built-in tool')}
            # config.custom_tools = ["MyApp::CustomTool"]  # class name as string - resolved after boot

            # Exclude specific built-in tools by name
            # config.skip_tools = %w[rails_security_scan]
        SECTION
        "Security" => <<~SECTION,
            # ── Security ──────────────────────────────────────────────────────
            # Paths excluded from code search
            # config.excluded_paths += %w[vendor/cache]

            # File patterns blocked from search and read tools
            # config.sensitive_patterns += %w[config/secrets.yml]
        SECTION
        "Database Query Tool" => <<~SECTION,
            # ── Database Query Tool (rails_query) ─────────────────────────────
            # Per-query statement timeout in seconds. Default: 5.
            # config.query_timeout = 5

            # Hard cap on rows returned by a single query (1..1000).
            # Prevents accidentally pulling a million-row table into the
            # AI's context. Default: 100.
            # config.query_row_limit = 100

            # Column names a query may not touch: one that names any of them
            # is rejected before it runs, and a returned column of that name
            # comes back [FILTERED]. The defaults already list password_digest,
            # encrypted_password, api_key, access_token and the like, and a
            # built-in list is checked on top of them.
            # config.query_redacted_columns += %w[my_app_specific_secret]

            # rails_query is DISABLED outside development and test by default. Setting
            # this to true is rarely correct - only do so if you have
            # audit logging + access controls around your AI client.
            # config.allow_query_in_production = false
        SECTION
        "Log Reading" => <<~SECTION,
            # ── Log Reading (rails_read_logs) ─────────────────────────────────
            # Default tail length when reading a log file. Larger values
            # surface more context but cost more AI tokens per call.
            # config.log_lines = 50
        SECTION
        "Hydration" => <<~SECTION,
            # ── Hydration ─────────────────────────────────────────────────────
            # When enabled, MCP tool responses include schema hints telling
            # the AI which related tools to call next. Helps agents
            # traverse the introspection graph efficiently. Default: true.
            # config.hydration_enabled = true

            # Maximum number of hydration hints embedded per tool response.
            # config.hydration_max_hints = 5
        SECTION
        "Search" => <<~SECTION,
            # ── Search ────────────────────────────────────────────────────────
            # Narrow the Ruby fallback to these extensions. Unset, it searches
            # every file, as ripgrep does, so the two backends agree.
            # config.search_extensions = %w[rb js erb yml yaml json ts tsx vue svelte haml slim]

            # Where to look for concern source files. Left unset, every
            # app/concerns and app/*/concerns directory is discovered. Setting this replaces
            # that list, so it can narrow as well as reach outside app/.
            # config.concern_paths = %w[app/models/concerns lib/concerns]
        SECTION
        "Frontend" => <<~SECTION
            # ── Frontend Framework Detection ─────────────────────────────────
            # Auto-detected from package.json, config/vite.json, etc. Override only if needed.
            # A path outside the app root is read for package.json, lockfiles, bundler config and its tsconfig.json.
            # config.frontend_paths = ["app/frontend", "../web-client"]
        SECTION
      }.freeze

      no_tasks do
      def create_initializer
        initializer_path = "config/initializers/rails_ai_context.rb"
        full_path = install_root.join(initializer_path)
        return engine_initializer_note(full_path) if engine_root

        if File.exist?(full_path)
          update_existing_initializer(full_path)
        else
          create_new_initializer(full_path.to_s)
        end
      end

      # Where every file of this install goes. An engine's bin/rails boots its
      # dummy app, so there Rails.root is test/dummy, while the generator was
      # run from the engine's root: the folder an editor is opened at, the
      # one every rails-ai-context command run there reads as the app
      # (CLI::AppRoot), and the one Rails' own generators write to. Writing
      # half the install to each root left neither working.
      def install_root
        engine_root || Rails.root
      end

      # The engine's root when the generator runs from one, nil in an app.
      def engine_root
        Pathname.new(ENGINE_ROOT) if defined?(ENGINE_ROOT)
      end

      # This process booted the dummy app, which describes the dummy app. The
      # engine's root is read the way its MCP server reads it, from the
      # engine's own source, by the binary run there in the engine's bundle:
      # the files then say what the server answers.
      def generate_engine_context
        env = { "BUNDLE_GEMFILE" => install_root.join("Gemfile").to_s }
        command = %w[bundle exec rails-ai-context context]
        # The MCP configs were written a step ago.
        # The legacy question was asked here; the child has nothing to ask.
        run = -> { system(env, *command, "--no-mcp-refresh", chdir: install_root.to_s, in: File::NULL) }
        ok = defined?(::Bundler) && ::Bundler.respond_to?(:with_original_env) ? ::Bundler.with_original_env(&run) : run.call
        return if ok

        say "  Could not write the context files - run `#{command.join(' ')}` in #{install_root}", :red
      end

      # An engine gets no initializer. Rails runs an engine's
      # config/initializers in every app that mounts it, and the gemspec
      # packages them, so this one would configure rails-ai-context inside
      # each host app. The settings live in .rails-ai-context.yml, which
      # nothing outside the engine's repository reads.
      def engine_initializer_note(path)
        relative = path.relative_path_from(install_root)
        if File.exist?(path)
          say "#{relative} is inside the engine, where Rails runs it in every app that mounts the engine " \
              "and the gemspec ships it - delete it; .rails-ai-context.yml holds the settings", :red
        else
          say "No #{relative} in an engine: Rails would run it in every app that mounts the engine. " \
              "The settings go in .rails-ai-context.yml", :yellow
        end
      end

      # The answers given as flags, read once.
      def given_answers
        @given_answers ||= begin
          RailsAiContext::Install::Program.given_answers(tools: options[:tools], cli: options[:cli],
                                                         mcp_only: options[:mcp_only], mcp: options[:mcp])
        rescue ArgumentError => e
          say "Error: #{e.message}", :red
          exit 1
        end
      end

      # Thor's `ask` returns nil when stdin hits EOF (e.g. piping fewer answers
      # than prompts, or `< /dev/null`), which crashes the very next `.strip`
      # call. Every prompt in this generator treats an empty answer as "use
      # the default", so collapsing both the EOF case and `--defaults` to ""
      # here lets each call site's existing empty-string handling do the rest.
      def ask_safe(statement, **opts)
        return "" if options[:defaults]
        ask(statement, **opts).to_s
      end

      # The install program's voice on this entry: Thor's say with colours,
      # ask_safe so --defaults answers every prompt with its default.
      def program_surface
        @program_surface ||= RailsAiContext::Install::Surface.new(
          lambda { |text, level|
            colour = { emph: :yellow, ok: :green, warn: :red, muted: :yellow }[level]
            colour ? say(text, colour) : say(text)
          },
          ->(prompt) { ask_safe(prompt) }
        )
      end

      def create_new_initializer(path)
        # Always write uncommented so re-install can detect previous selection
        tools_line = build_ai_tools_line

        tool_mode_line = build_tool_mode_line

        content = "# frozen_string_literal: true\n\nRailsAiContext.configure do |config|\n"

        # AI Tools section gets dynamic values from user selection
        content += <<~SECTION
            # ── AI Tools ──────────────────────────────────────────────────────
            # Which AI tools to generate context files for (selected during install)
            # Run `rails generate rails_ai_context:install` to change selection
          #{tools_line}

            # Tool invocation mode:
            #   :mcp - MCP primary + CLI fallback (default, requires `rails ai:serve`)
            #   :cli - CLI only (no MCP server needed, uses `rails 'ai:tool[NAME]'`)
          #{tool_mode_line}
          #{build_context_files_line}

        SECTION

        # All remaining sections use defaults (commented out). They go through
        # the same reindent the update path uses: the AI Tools section above
        # carries the configure body's indent and these are written flush, so
        # appending them raw left the file with two indents, and the guard wrap
        # preserved the gap by indenting both equally. One blank line between
        # sections and none before `end`, as the app's Rubocop wants it.
        sections = CONFIG_SECTIONS.except("AI Tools") # already added with dynamic values
        content += sections.values.map { |section_content| reindent_section_content(section_content, content) }.join("\n")

        content += "end\n"
        content, = ensure_initializer_guard(content)

        create_file path, content
        say "Created #{Pathname.new(path).relative_path_from(install_root)} with all " \
            "#{CountPhrase.call(CONFIG_SECTIONS.size, "config section")}", :green
      end

      def update_existing_initializer(full_path)
        existing = File.read(full_path)
        # Wrapped in the guard, a BOM would move into the constant's name and fail the boot.
        bom, existing = RailsAiContext::SafeFile.split_bom(existing)
        if RailsAiContext::UnbootedSettings.writes(existing).nil?
          _level, text = RailsAiContext::Install::SelectionRecord.messages({ initializer: :unparsed }).first
          return say text, :red
        end
        changes = []

        # The sections go in first, so a selection line they bring commented out is made live in this run.
        missing = CONFIG_SECTIONS.reject { |name, _| existing.include?("── #{name}") }
        unplaced = missing.keys
        missing.each do |name, section_content|
          block = configure_block(existing) or break

          insert_point = configure_block_end_index(existing, block)
          # A blank line above the section unless one is there, or the block
          # is empty, and none below it: the line before `end` stays code.
          above = existing[0...insert_point].sub(/[ \t]+\z/, "")
          gap = above.end_with?("\n\n") || (block.empty && above.end_with?("\n")) ? "" : "\n"
          section = reindent_section_content(section_content, existing)
          section = section.gsub(/(?<=# )config\./, "#{block_parameter(block)}.")
          existing = "#{above}#{gap}#{section}#{existing[insert_point..]}"
          changes << "section: #{name}"
          unplaced.delete(name)
        end

        existing, changed = update_config_line(existing, :ai_tools, @selected_formats)
        changes << "ai_tools" if changed
        existing, changed = update_config_line(existing, :tool_mode, tool_mode)
        changes << "tool_mode" if changed
        existing, changed = update_config_line(existing, :context_files, context_files?)
        changes << "context_files" if changed

        existing, changed = ensure_initializer_guard(existing)
        changes << "guard" if changed
        # What this adds is written in LF; a file checked out in CRLF keeps one ending throughout.
        existing = existing.gsub(/\r?\n/, "\r\n") if existing.include?("\r\n")

        if unplaced.any?
          say "No RailsAiContext.configure block in #{full_path.relative_path_from(install_root)} to add " \
              "#{unplaced.join(', ')} to - left them out", :yellow
        end
        if changes.any?
          RailsAiContext::SafeFile.atomic_write(full_path.to_s, bom + existing, root: install_root.to_s)
          say "Updated #{full_path.relative_path_from(install_root)}: #{changes.join(', ')}", :green
        elsif unplaced.empty?
          say "#{full_path.relative_path_from(install_root)} is up to date - no changes needed", :green
        end
      rescue RailsAiContext::SafeFile::LinkedOut
        say "Left #{full_path.relative_path_from(install_root)} as it is - #{RailsAiContext::SafeFile::LINKED}", :yellow
      rescue *RailsAiContext::SafeFile::DENIED
        say "Could not write #{full_path.relative_path_from(install_root)} - check its permissions", :red
      end

      # A key's line, rewritten where it stands. An assignment in the shape
      # the record writes keeps its indentation and whatever follows the
      # value, and is left alone when it already holds the value; any other
      # assignment is left alone with a warning, and the commented-out default
      # becomes the generated line. A key with no line is not added: it comes
      # with its section.
      # Returns [new_content, changed?]
      def update_config_line(content, key, value)
        record = RailsAiContext::Install::SelectionRecord
        edited, status = record.edit_config_line(content, key, value, insert: false)
        if (conflict = record.conflict_message(key, status))
          say conflict.last, :red
          return [ content, false ]
        end
        return [ edited, status == :updated ] unless status == :absent

        block = configure_block(content) or return [ content, false ]
        param = block_parameter(block)
        region = (content.byteslice(0, content.lines.first(block.call_line - 1).sum(&:bytesize)).length...
                  content.byteslice(0, block.close_offset(content)).length)
        comments = Ripper.lex(content).filter_map { |position, type, _| position if type == :on_comment }
        position = region.begin
        while (match = content.match(/^([ \t]*)#[ \t]*#{param}\.#{key}[ \t]*=.*$/, position)) && match.end(0) <= region.end
          if comments.include?([ content[0...match.begin(0)].count("\n") + 1, match[1].bytesize ])
            return [ "#{match.pre_match}#{match[1]}#{param}.#{record.config_line(key, value).delete_prefix('config.')}#{match.post_match}", true ]
          end

          position = match.end(0)
        end
        [ content, false ]
      end

      def configure_block(content)
        RailsAiContext::Install::InitializerFile.configure_block(content)
      end

      # Where the block closes: the start of its closing line when `end` or
      # `}` begins that line, else right before it. A character index.
      def configure_block_end_index(content, block)
        index = content.byteslice(0, block.close_offset(content)).length
        line_start = (content.rindex("\n", index - 1) || -1) + 1
        content[line_start...index].strip.empty? ? line_start : index
      end

      def block_parameter(block)
        block.param || "config"
      end

      def ensure_initializer_guard(content)
        return upgrade_bare_guard(content) if guarded_initializer?(content)

        # Ruby reads a magic comment only above the first token, so the comments that open the file stay above the guard.
        leading = content[/\A(?:[ \t]*(?:#.*)?\r?\n)*/]
        leading = "" if !leading.include?("#") || content.delete_prefix(leading).strip.empty?
        header = leading.empty? ? "" : "#{leading.rstrip}\n\n"
        body = content.delete_prefix(leading)
        body = "#{body}\n" unless body.end_with?("\n")

        wrapped = "#{header}#{RailsAiContext::Install::InitializerFile::GUARD_LINE}\n#{indent_content(body)}end\n"
        [ wrapped, wrapped != content ]
      end

      # Upgrades an initializer still on the bare `if defined?(RailsAiContext)`
      # guard (written before this gem checked respond_to?(:configure)) in place.
      # No-op if the guard is already the current form.
      def upgrade_bare_guard(content)
        lines = content.lines
        RailsAiContext::Install::InitializerFile.bare_guard_lines(content).each do |line|
          lines[line - 1] = lines[line - 1].sub(BARE_GUARD_PATTERN) do
            "#{Regexp.last_match(1)}#{RailsAiContext::Install::InitializerFile::GUARD_LINE}"
          end
        end
        upgraded = lines.join
        [ upgraded, upgraded != content ]
      end

      def reindent_section_content(section_content, content)
        indent = configure_body_indent(content)
        section_content.lines.map do |line|
          next line if line == "\n"

          "#{indent}#{line.sub(/\A[ \t]{0,2}/, "")}"
        end.join
      end

      def configure_body_indent(content)
        block = configure_block(content) or return "  "

        "#{content.lines[block.call_line - 1][/\A[ \t]*/]}  "
      end

      def guarded_initializer?(content)
        file = RailsAiContext::Install::InitializerFile
        file.configures?(content) ? file.any_guard_before_configure?(content) : file.guarded?(content)
      end

      def indent_content(content)
        content.lines.map { |line| line == "\n" ? line : "  #{line}" }.join
      end

      # The three selection lines, at the configure body's indent. Always
      # written uncommented, so a re-run reads the same answers the last one
      # recorded.
      def build_ai_tools_line
        "  #{RailsAiContext::Install::SelectionRecord.config_line(:ai_tools, @selected_formats)}"
      end

      def build_tool_mode_line
        "  #{RailsAiContext::Install::SelectionRecord.config_line(:tool_mode, tool_mode)}"
      end

      def build_context_files_line
        "  #{RailsAiContext::Install::SelectionRecord.config_line(:context_files, context_files?)}"
      end

      def tool_mode
        @tool_mode == :cli ? :cli : :mcp
      end

      def context_files?
        @context_files.nil? ? true : @context_files
      end

      # Git's own answer, not a `.git` directory in the install root: a submodule
      # has a `.git` file, a monorepo app has its `.git` above it, and
      # core.hooksPath moves the hooks elsewhere, where a hook written to
      # .git/hooks would never run. `--git-path` and `--git-common-dir` answer
      # relative to the directory they run in. The prefix is where the app
      # sits in the work tree; git runs a hook at the top of it.
      def git_repository
        out, status = Open3.capture2("git", "rev-parse", "--git-path", "hooks", "--show-prefix", "--show-toplevel",
                                     "--git-common-dir", chdir: install_root.to_s, err: File::NULL)
        # Paths that are no UTF-8 cannot be named in the hook as text.
        out = out.dup.force_encoding(Encoding::UTF_8)
        return nil unless status.success? && out.valid_encoding?

        hooks, prefix, toplevel, common_dir = out.lines.map(&:chomp)
        return nil if toplevel.to_s.empty?

        root = install_root.to_s
        { hooks: Pathname.new(File.expand_path(hooks, root)), prefix: prefix.to_s.delete_suffix("/"),
          toplevel: File.expand_path(toplevel, root), common_dir: File.expand_path(common_dir.to_s, root) }
      rescue SystemCallError
        nil
      end

      # Whether git tracks any file of the app, asked from inside it.
      def app_tracked?
        out, status = Open3.capture2("git", "ls-files", "-z", "--", ".", chdir: install_root.to_s, err: File::NULL)
        status.success? && !out.empty?
      rescue SystemCallError
        false
      end

      # In binary mode: text mode on Windows writes each newline as CRLF, and
      # the sh that Git for Windows runs a hook with reads the CR as part of
      # every command.
      def write_validation_hook(path, dir, script)
        FileUtils.mkdir_p(dir)
        File.binwrite(path, script)
        FileUtils.chmod(0o755, path)
      end

      # Why a hook that runs rails-ai-context but is not one this version
      # wrote, as it stands, is left alone. It may be the gem's, changed by
      # hand since, or somebody's own that calls the gem among other checks,
      # so nothing here suggests replacing it.
      def hand_changed_hook(path, content, listed, app)
        if listed
          "#{path} validates #{listed.join(', ')} and was changed by hand - add #{app} to it the same way"
        elsif content.include?("# rails-ai-context apps:")
          "#{path} names its apps in a form this version cannot read - add #{app} to it by hand"
        else
          "#{path} already runs rails-ai-context and is not a hook this version wrote as it stands, so it is left " \
            "as it is - make sure it passes deleted files over, as the current hook does"
        end
      end
      def create_yaml_config
        # `initializer: false` because this generator writes that file itself,
        # a few steps earlier and better: it replaces the commented-out
        # default in place, where the module would insert a line and leave the
        # comment behind. One writer per file, and it is not this call.
        result = RailsAiContext::Install::SelectionRecord.write(
          @selected_formats, root: install_root,
          extra_yaml: { "tool_mode" => @tool_mode.to_s, "context_files" => context_files? },
          initializer: false
        )

        RailsAiContext::Install::SelectionRecord.messages(result).each do |level, text|
          say text, { ok: :green, muted: :yellow, warn: :red }.fetch(level)
        end
      end

      # Writes what plan_validation_hook settled; planned now when not given.
      def install_validation_hook(plan = :unplanned)
        # Planned in the body: a denied read there is rescued below, as a default argument's would not be.
        plan = plan_validation_hook if plan == :unplanned
        return unless plan

        kind, text, colour, hook_path, hooks, script = plan
        write_validation_hook(hook_path, hooks, script) if kind == :write
        say text, colour
      rescue *RailsAiContext::SafeFile::DENIED
        say "Could not write #{hook_path || 'the pre-commit hook'} - check its permissions", :red
      end

      # The pre-commit hook's question, asked with the install's others before
      # anything is written, and what its step then does: nil for nothing,
      # [:say, text, colour] or [:write, text, colour, path, hooks dir, script].
      def plan_validation_hook
        repo = git_repository or return
        # No hook at an engine's root, whose rake tasks are app:ai:* and run
        # in the dummy app. The hook ran `rails 'ai:tool[validate]'` when this
        # was written; it now runs the gem's CLI, which reads an engine from
        # source, but has not been offered at an engine's root yet.
        if engine_root
          return [ :say, "  Skipped pre-commit hook (not offered at an engine's root, whose tasks run in the dummy app as app:ai:*)", :yellow ]
        end

        # A core.hooksPath outside the repository is shared by every
        # repository that uses it, so this app's hook does not belong there.
        unless RailsAiContext::SafePath.inside?(repo[:hooks], repo[:toplevel]) || RailsAiContext::SafePath.inside?(repo[:hooks], repo[:common_dir])
          return [ :say, "  Skipped pre-commit hook (core.hooksPath points outside this repository, at #{repo[:hooks]}, " \
              "where every repository using it would run it - add it there by hand)", :yellow ]
        end

        app = repo[:prefix].empty? ? "." : repo[:prefix]
        # An app below the top of a repository it is not tracked in - one
        # under a dotfiles repository at $HOME - is not that repository's to
        # validate.
        unless app == "." || app_tracked?
          return [ :say, "  Skipped pre-commit hook (#{install_root} is not tracked in the git repository at #{repo[:toplevel]} - " \
              "commit it there, then run this again)", :yellow ]
        end

        hook_path = repo[:hooks].join("pre-commit")
        hook = RailsAiContext::Install::ValidationHook
        apps = [ app ]
        standalone = RailsAiContext::InstallMode.standalone?
        # A hook manager's link (lefthook, husky) is its own arrangement, and a
        # write through one lands where it leads, wherever that is.
        if File.symlink?(hook_path)
          return [ :say, "  Skipped pre-commit hook (#{hook_path} is a symlink - add it by hand where it leads)", :yellow ]
        end

        if File.exist?(hook_path)
          content = File.binread(hook_path)
          unless content.include?("rails-ai-context")
            return [ :say, "  Skipped pre-commit hook (existing hook found - add manually)", :yellow ]
          end

          coverage = hook.coverage(content)
          unless coverage
            listed = hook.listed(content)
            return if listed&.include?(app)

            return [ :say, "  Skipped pre-commit hook (#{hand_changed_hook(hook_path, content, listed, app)})", :yellow ]
          end

          # An earlier version's hook, unchanged: rewritten in the current form,
          # which leaves deleted files out and checks an app that cannot boot,
          # without asking again for the apps that took it. A hook for this
          # app alone takes this install's form; one for several keeps its own.
          if coverage.legacy && coverage.apps.include?(app)
            form = coverage.apps.one? ? standalone : coverage.standalone
            return [ :write, "  Updated the pre-commit validation hook from an earlier version", :green, hook_path, repo[:hooks],
                     hook.script(coverage.apps, standalone: form) ]
          end
          return if coverage.apps.include?(app)

          # Another app in the same repository: the hook is rewritten to cover
          # this one too, in the form it was written in. An earlier hook for
          # one app takes this install's form, as above: before v5.14 either
          # install wrote the rake form, so that form says nothing.
          standalone = coverage.standalone unless coverage.legacy && coverage.apps.one?
          apps = coverage.apps + [ app ]
        end

        where = app == "." ? "" : " in #{repo[:toplevel]}"
        question = if apps.one?
          "Install a pre-commit hook#{where} that checks staged Ruby, ERB and JavaScript files for syntax errors? (y/N)"
        else
          "Add #{app} to the pre-commit hook#{where} that checks staged Ruby, ERB and JavaScript files for syntax errors? (y/N)"
        end
        answer = options[:hook] ? "y" : ask_safe(question).strip.downcase
        return unless answer == "y"

        done = apps.one? ? "  Installed pre-commit validation hook" : "  Added #{app} to the pre-commit validation hook"
        [ :write, done, :green, hook_path, repo[:hooks], hook.script(apps, standalone: standalone) ]
      end

      def generate_context_files
        unless context_files?
          say ""
          say "MCP-only install: no context files written.", :yellow
          return
        end

        say ""
        say "Generating AI context files...", :yellow
        return generate_engine_context if engine_root

        unless Rails.application
          say "  Skipped (Rails app not fully loaded). Run `rails ai:context` after install.", :yellow
          return
        end

        require "rails_ai_context"

        # The configuration was loaded at boot, before the questions above:
        # without the answers the files came out in the mode the app had
        # before, MCP form under a choice of CLI.
        config = RailsAiContext.configuration
        config.ai_tools = @selected_formats
        config.tool_mode = tool_mode
        config.context_files = context_files?

        begin
          result = RailsAiContext.generate_context(format: @selected_formats)
          style = RailsAiContext::ContextFileReport.style(:emoji)
          RailsAiContext::ContextFileReport.each_line(result, style, root: install_root) do |bucket, text|
            say "  #{text}", RailsAiContext::ContextFileReport.color(bucket)
          end
        rescue => e
          say "  ❌ #{@selected_formats.join(', ')}: #{e.message}", :red
        end
      end
      end # no_tasks

      def show_instructions
        say ""
        say "=" * 50, :cyan
        say " rails-ai-context installed!", :cyan
        say "=" * 50, :cyan
        say ""
        say "Your setup:", :yellow
        RailsAiContext::Install::AiTool.all.each do |tool|
          next unless @selected_formats.include?(tool.key)
          files = context_files? ? tool.files_label(mcp: tool_mode == :mcp) : "MCP config only"
          plugin = @plugin_off ? "the rails-ai-context plugin (off here: see below)" : "the rails-ai-context plugin"
          files = context_files? ? "#{plugin}; #{files}" : plugin if Array(@held).include?(tool.key)
          say "  ✅ #{tool.name.ljust(16)} -> #{files}"
        end
        unless context_files? || @removed_context_files
          say ""
          say "  Left alone on purpose: CLAUDE.md, AGENTS.md, the rules directories and .ai-context.json.", :yellow
        end
        say ""
        say engine_root ? "Commands, at the engine's root:" : "Commands:", :yellow
        # What the server serves, skip_tools and custom_tools applied.
        commands = summary_commands(RailsAiContext::Server.exposed_tools.size)
        width = commands.map { |command, _| command.size }.max
        commands.each { |command, note| say "  #{command.ljust(width)}  # #{note}" }
        say ""
        if @tool_mode == :mcp
          say "Next step, before the MCP tools appear:", :yellow
          RailsAiContext::Install::Program.next_steps(@selected_formats, root: install_root).each { |line| say "  #{line}" }
        else
          say "CLI tools:", :yellow
          example = engine_root ? "bundle exec rails-ai-context tool schema --table users" : "rails 'ai:tool[schema]' table=users"
          say "  AI agents can run `#{example}` directly."
          say "  No MCP server needed - tools work from the terminal."
        end
        say ""
        show_more_tools
        committed = [ ("context files" if context_files?), ("MCP configs" if tool_mode == :mcp && (@selected_formats - Array(@held)).any?) ].compact
        say "Commit the #{committed.join(' and ')} so your team benefits!", :green if committed.any?
      end

      no_tasks do
      # The commands the summary offers, each as [command, note], in the form
      # that works where the generator was run: the rake tasks in an app, and
      # the binary in the engine's bundle at an engine's root, where the rake
      # tasks are app:ai:* and run in the dummy app. An MCP-only install
      # writes no context files, so there are none to regenerate; doctor at
      # an engine's root diagnoses the dummy app and reads the install there.
      def summary_commands(tool_count)
        tools = CountPhrase.call(tool_count, "tool")
        if engine_root
          cli = "bundle exec rails-ai-context"
          [
            ([ "#{cli} context", "Regenerate context files" ] if context_files?),
            [ "#{cli} tool schema", "Run any of the #{tools} from CLI" ],
            ([ "#{cli} serve", "Start MCP server (#{CountPhrase.call(tool_count, 'live tool')})" ] if tool_mode == :mcp),
            [ "#{cli} facts", "Print concise schema facts summary" ],
            [ "#{cli} preset architecture", "Run a multi-tool preset (architecture, debugging, migration)" ],
            [ "#{cli} doctor", "Check AI readiness" ],
            [ "#{cli} inspect", "Print the introspection as JSON" ]
          ].compact
        else
          [
            ([ "rails ai:context", "Regenerate context files" ] if context_files?),
            [ "rails 'ai:tool[schema]'", "Run any of the #{tools} from CLI" ],
            ([ "rails ai:serve", "Start MCP server (#{CountPhrase.call(tool_count, 'live tool')})" ] if tool_mode == :mcp),
            [ "rails ai:facts", "Print concise schema facts summary" ],
            [ "rails 'ai:preset[architecture]'", "Run a multi-tool preset (architecture, debugging, migration)" ],
            [ "rails ai:doctor", "Check AI readiness" ],
            [ "rails ai:inspect", "Print introspection summary" ]
          ].compact
        end
      end

      # The tools this install did not pick, each with the task that adds it.
      # None when every tool is picked; and an MCP-only install, which writes
      # no context files, only gets the re-run that picks them, as does an
      # engine, whose root has no ai:context:<tool> tasks.
      def show_more_tools
        unselected = RailsAiContext::Install::AiTool.all.reject { |tool| @selected_formats.include?(tool.key) }
        return if unselected.empty?

        say "To add more AI tools later:", :yellow
        if context_files? && !engine_root
          tasks = unselected.to_h { |tool| [ "rails ai:context:#{tool.key}", tool.name ] }
          width = tasks.keys.map(&:size).max
          tasks.each { |task, name| say "  #{task.ljust(width)}  # Generate for #{name}" }
        end
        say "  rails generate rails_ai_context:install  # Re-run to pick tools"
        say ""
      end
      end # no_tasks
    end
  end
end
