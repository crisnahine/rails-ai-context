# frozen_string_literal: true

require_relative "lib/rails_ai_context/version"

Gem::Specification.new do |spec|
  spec.name          = "rails-ai-context"
  spec.version       = RailsAiContext::VERSION
  spec.authors       = [ "crisnahine" ]
  spec.email         = [ "crisjosephnahine@gmail.com" ]

  spec.summary       = "Stop AI from guessing your Rails app. 35 tools give coding agents ground truth - schema, models, routes, conventions - on demand. MCP or CLI."
  spec.description   = <<~DESC
    rails-ai-context turns your running Rails app into the source of truth for AI
    coding assistants. Instead of guessing from training data or stale file reads,
    agents query 35 live tools (via MCP server or CLI) to get your actual schema,
    associations, routes, inherited filters, conventions, and test patterns.
    Semantic validation catches cross-file errors (wrong columns, missing partials,
    broken routes) before code runs - so AI writes correct code on the first try.
    Auto-generates context files for Claude Code, Cursor, GitHub Copilot,
    OpenCode, and Codex CLI. Works standalone or in-Gemfile.
  DESC

  spec.homepage      = "https://github.com/crisnahine/rails-ai-context"
  spec.license       = "MIT"

  spec.required_ruby_version = ">= 3.1.0"

  spec.metadata["homepage_uri"]      = spec.homepage
  spec.metadata["source_code_uri"]   = "#{spec.homepage}/tree/main"
  spec.metadata["changelog_uri"]     = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["documentation_uri"] = "https://crisnahine.github.io/rails-ai-context/docs.html"
  spec.metadata["bug_tracker_uri"]   = "#{spec.homepage}/issues"
  spec.metadata["funding_uri"]       = "https://github.com/sponsors/crisnahine"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.post_install_message = <<~MSG
    rails-ai-context installed!

    Standalone (no Gemfile entry needed):
      cd your-rails-app
      rails-ai-context init           # interactive setup
      rails-ai-context serve          # start MCP server

    Or add to Gemfile:
      gem "rails-ai-context", group: :development
      rails generate rails_ai_context:install
      rails ai:serve
  MSG

  # A `path:` or vendored Gemfile entry re-evaluates this outside a checkout,
  # where git's "not a git repository" would land on the host app's stderr.
  # There git lists nothing, and an empty list leaves the gem without its
  # executable, so `bundle exec rails-ai-context` finds none: the tree on
  # disk is the list instead.
  #
  # A git hook exports the committing repository to every command it runs -
  # GIT_DIR and GIT_INDEX_FILE, absolute in a submodule or a linked worktree,
  # and the index relative to that repository's top otherwise - so the
  # pre-commit hook's `bundle exec` listed the app's files here, or none:
  # git is asked about this directory alone.
  spec.files = Dir.chdir(__dir__) do
    listed = begin
      own_repository = { "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_INDEX_FILE" => nil }
      IO.popen(own_repository, [ "git", "ls-files", "-z" ], err: IO::NULL, &:read).split("\x0")
    rescue SystemCallError
      []
    end
    listed = Dir.glob("**/*", File::FNM_DOTMATCH).select { |f| File.file?(f) } if listed.empty?
    # What a user of the gem runs or reads, and the files those docs link to;
    # assistant files (AGENTS.md, CLAUDE.md) would read as instructions about the app that bundles it.
    linked = %w[
      CODE_OF_CONDUCT.md
      CONTRIBUTING.md
      docs/adr/0002-static-tier-declared-not-detected.md
      docs/adr/0005-workspace-mcp-entries.md
      docs/adr/0006-strong-params-resolve-as-ruby-runs.md
      docs/adr/0007-every-install-question-has-a-flag.md
      docs/adr/0011-claude-plugin-runs-the-installed-gem.md
      docs/adr/0012-one-plugin-server-serves-every-app-in-the-session.md
      docs/adr/0014-security-lists-union-across-tiers.md
      docs/adr/0015-a-failed-collector-is-a-warning.md
    ]
    listed.select do |f|
      linked.include?(f) ||
        (f.match?(%r{\A(lib|exe|app|config)/|\A(README|CHANGELOG|SECURITY)\.md\z|\ALICENSE\z|\Adocs/[^/]+\.md\z}) &&
          f != "docs/RELEASING.md")
    end
  end

  spec.bindir        = "exe"
  spec.executables   = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = [ "lib" ]

  # Core dependencies
  spec.add_dependency "mcp", ">= 0.13", "< 2.0"   # Official MCP Ruby SDK; schemas read via Tool#to_h (stable 0.13 to 1.x)
  spec.add_dependency "railties", ">= 7.0", "< 9.0"
  spec.add_dependency "thor", ">= 1.5", "< 3.0"   # 1.5 adds the built-in `tree` command docs/CLI.md lists
  spec.add_dependency "zeitwerk", "~> 2.5"         # 2.5 is what railties 7.0 allows

  # Reading Ruby source
  spec.add_dependency "prism", ">= 1.4", "< 3.0"            # Ruby parser - stdlib in 3.3+, gem for 3.1-3.2
  spec.add_dependency "concurrent-ruby", ">= 1.2", "< 3.0"  # Concurrent::Map for the process-wide caches (AST, path roots, introspector lookups)

  # Dev dependencies
  spec.add_development_dependency "rspec", "~> 3.13"
  spec.add_development_dependency "rake", "~> 13.0"
  spec.add_development_dependency "rubocop", "~> 1.65"
  spec.add_development_dependency "rubocop-rails-omakase", "~> 1.0"
  spec.add_development_dependency "combustion", "~> 1.4" # Test Rails engines in isolation
  spec.add_development_dependency "parallel_tests", "~> 5.0" # Opt-in e2e parallelization (rake e2e:parallel)
end
