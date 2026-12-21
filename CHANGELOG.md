# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [5.41.0] - 2026-12-22

### Changed

- **A collector that fails no longer empties its section in silence.** An
  introspector answers one section from many collectors, and each one rescued
  its own error and returned an empty value, so a frame parser that raised
  left `rails_get_turbo_map` with no Turbo Frames heading and no word why. The
  section now keeps the parts that worked, and `_warnings` records the failed
  part as `{ introspector:, collector:, error: }` beside the whole sections
  that failed, which keep their `{ introspector:, error: }` entry. A tool that
  reads the section ends its answer with one `Partial answer:` line per failed
  collector, and the context files, `rails ai:inspect` and `doctor` list them
  too. `docs/adr/0015-a-failed-collector-is-a-warning.md` has the rules.
- **thor 1.5 or newer is required.** The gemspec allowed thor 1.2, and the
  `tree` command `docs/CLI.md` lists first ships in thor 1.5, so it failed on
  the older releases the gemspec let in.
- **The mcpb bundle is built from the repo.** Each release uploaded a file
  copied from v0.7.1 that held one shell script and was no bundle. The release
  now packs `mcpb/`, a manifest and a launcher, stamped with the tag's
  version. The launcher runs `rails-ai-context serve` in the app folder picked
  at install, so the gem must be installed for the app's Ruby. When the
  desktop client's PATH lacks the gem, or runs it on a Ruby other than the one
  the app's `.ruby-version`, `.tool-versions` or `mise.toml` names, it takes
  PATH, `GEM_HOME` and `GEM_PATH` from a login shell started in the app
  folder. It runs on macOS and Linux.
- **A Rails prerelease takes the rules of the release it leads to.**
  `8.0.0.rc1` compared lower than `8.0`, so the static tier read an app on a
  release candidate by the older release's rules at every version check:
  SQLite defaults, sprockets, autoload paths, validators,
  `nulls_not_distinct`. Every check now goes through one comparison where a
  version boundary takes its own prereleases, and a rule that changed at a
  prerelease (7.1.0.rc1 for SQLite defaults) starts there.
- **A tool that could not answer says so as an error.**
  `rails_get_edit_context` with neither `near` nor `line`, every `**Error:**`
  answer of `rails_migration_advisor`, and the "Error inspecting" answers of
  `rails_get_model_details`, `rails_get_callbacks` and
  `rails_get_controllers` now come back as MCP errors, so the CLI exits 1 for
  them where it exited 0. The text is the same.
  `rails-ai-context preset architecture` exits non-zero when every tool in the
  preset failed, and prints each failure on stderr as `[error] name: ...`.
- **Some answers changed shape.** A note on a JSON answer goes into its
  `_notes` list, where it was glued after the closing brace and the answer no
  longer parsed. Every paged tool prints a `_cache_key: ..._` line under its
  Showing line when another page follows, and `rails_get_schema` and
  `rails_get_stimulus` print the shared `Showing 2-2 of 3` line with the
  range. `rails_get_context` prints one Schema Hints block for a controller or
  an action, where it printed two. A static resource whose introspector is
  off answers with error -32602 naming the introspector to add, where it read
  as empty data. The security facts list a conditional
  `skip_forgery_protection` under `skipped_for`, where they called CSRF
  skipped for the whole app. A `rails_session_context` mark written as the
  call's own params (`get_schema:table:users`) is recorded as one entry with
  that call.
- **For code that builds on the gem.** `rails_get_controllers` and
  `rails_get_view` mark their schema hints in `_meta` (`hint_models`,
  `hydrated`), a composed tool can leave a sub-tool's hints block out with
  `compose_without_hints`, and `AnalyzeFeature.matched_controllers` is
  public. `RailsAiContext::TestHelper` finds a tool the way the server serves
  it, so `skip_tools`, a custom tool that replaces a built-in and a turned-off
  section all apply; `assert_tool_findable` fails for a class the server does
  not serve, and the asserts work in Minitest spec-style tests, where they
  crashed. The `Server::TOOLS` deprecation notice prints once on stderr
  without `DEBUG`.
- **Docs moved.** GUIDE.md no longer keeps its own parameter table per tool:
  each entry links its section of TOOLS.md, which now also holds the facts
  only those tables had (case-insensitive lookups, what each detail level
  returns, how search results are sized, the checks `rails_validate` runs).
  SETUP.md's plugin section keeps the setup steps; how the plugin finds the
  app, picks a Ruby and loads its rules moved to GUIDE.md, and what `doctor`
  reads moved to TROUBLESHOOTING.md. Every copy-paste prompt in PROMPTS.md
  names one version floor, 5.35.1.

### Fixed

- **Routes match what Rails draws in more cases.** A `namespace` with
  `as: nil` or `path: nil` no longer gives its routes the namespace's name and
  path, so the static answer stops listing an `admin_posts_path` Rails never
  defines. A mount under `scope "/a", path: "b"` is listed at `/a`, where
  Rails serves it, a Grape `group` inside a `params` block keeps the
  endpoint's params, and `resources :photos, as: NAME` names its index helper
  `[INFERRED]_path`, not `[INFERRED]_index`. On a running server, a
  `routes.rb` edit that raises on reload gives an error naming the cause,
  where `rails_get_routes` served the routes drawn before the error as if
  that were all of them. `detail:"full"` lists the app's own routes before
  the framework's, and about 15 more route, mount and engine answers are
  fixed, `with_options` and a mount's `as:` among them.
- **Model details and callbacks no longer borrow facts from other classes.**
  On the static tier, a file holding `Legacy::Payment` and `Payment` no
  longer gives one class's validations to the other, a nested class's
  attachment is no longer filed on the outer model, and
  `validates_with A, B` keeps both validators where it kept the first.
  `rails_get_callbacks` at `detail:"full"` keeps a callback's `if:` or
  `unless:`, so a conditional callback no longer reads as one that always
  runs. Associations, callbacks, validations and delegations written in a
  reopened `ActiveRecord::Base` or `ApplicationRecord`, a `class_eval` or an
  `on_load` block now reach every model under that base, with `declared_in`
  naming the base. A base class written inside its subclasses' namespace is
  found, so an interaction or service no longer reads as one that takes no
  inputs. About 25 more, in `rails_get_concern`, `rails_dependency_graph` (a
  centered graph lists only its own cycles and STI trees), `rails_diagnose`
  and `rails_get_conventions`.
- **Schema answers follow the database and the migrations.** With no schema
  dump, migrations replay in version order, not file-name order, and a
  private helper called from `dir.down` no longer replays on the way up,
  which dropped real columns. A `structure.sql` key on a quoted column is no
  longer split into columns that do not exist, a MySQL `schema.rb` is no
  longer labelled SQLite, and a booted app shows the database's column
  default, not a stale one from `schema.rb`. The standard `rails_get_schema`
  listing shows `created_at` and `updated_at`, which it hid. On SQLite
  without `dbstat`, `rails_runtime_info` says table sizes were not read,
  where it showed made-up sizes as measured. About 20 more, in multi-database
  notes, MySQL defaults and `database.yml` with ERB branches.
- **`rails_migration_advisor` and `rails_validate` advise steps that work.**
  The fix for an unindexed foreign key is `add_index :posts, :user_id`, not a
  generator command whose migration fails. The advisor names the model of the
  right database when two databases share a table name, takes Rails'
  `{limit}` and `{precision,scale}` type syntax in `create_table`, reads
  `db/migrate` for a secondary database that uses it, and says a plain
  `add_index` takes a SHARE lock on PostgreSQL, which blocks writes. Its
  Strong Migrations section no longer claims a NOT NULL check the gem does
  not have, and about 8 more warnings are fixed.
- **Controller answers name the right filters and params.** On a booted
  Devise app every controller counted as a Devise controller, so
  `rails_get_controllers` said `PostsController` ran no authentication filter
  and did run `configure_permitted_parameters`; only Devise's own controllers
  count now. Strong params keep string keys and braced hashes in `permit` and
  `expect`. A filter guarded by `action_name == :create`, which never holds
  since `action_name` is a string, is no longer reported as guarding
  `create`. In the full listing, grouped controllers show each member's own
  filter conditions, rate limits and `rescue_from`. `respond_to` formats are
  read when the block parameter is not named `format`, there and in
  `rails_generate_test` and `rails_get_context`.
  `rails_get_config(section:"api")` no longer says "no serializers" for an
  app with its own serializer layer, and about 12 more are fixed.
- **Partials and components get the locals and calls they take.**
  `rails_get_partial_interface` keeps a one-letter local such as `f`, and no
  longer lists `current_user` (a `helper_method`), `session`, `cookies` or
  `controller` as locals the caller must pass. `rails_get_component_catalog`
  writes usage examples that run: positional params stay positional, a Phlex
  slot is called by its own name, and props come from the component's own
  `initialize`, not a nested class's. `rails_get_view` stops listing ERB
  delimiters and Ruby locals as Stimulus controllers, reads form fields
  whatever the builder is named, keeps a Turbo Stream whose name sits inside
  a frame id, and serves the default template for a name without extension,
  not a locale copy. `rails_get_helper_methods` no longer says there are no
  helpers when only controllers declare them. About 12 more.
- **`rails_get_turbo_map` and `rails_get_stimulus` read what Turbo and
  Stimulus run.** Morph set with the turbo-rails helper reads as morph, where
  the map said `morph: no`. A stream fed by a lambda broadcast is no longer
  warned as unwired, and a splat or unreadable `turbo_stream_from` is listed
  as a stream the gem cannot read, not as one with no matching broadcast.
  `data: { turbo: false }` and `turbo_preload` count, a `controller:` filter
  narrows the stream responses and templates too, and permanent elements and
  Drive settings are found when views live outside `app/views`. Stimulus
  values typed by their default get that type, and a registered name with an
  underscore gets the right markup and view list. In
  `rails_get_config(section:"frontend")`, vite-plugin-ruby is no longer
  reported as the app's UI framework. About 10 more.
- **Config answers stop reading comments and guesses as settings.** A
  commented-out `TaggedLogging` line, Apartment block or `ShardSelector`
  mention no longer reports the feature as on. `rails_get_config` no longer
  says the app has no middleware of its own when the middleware introspector
  did not run; it says that was not checked. A default locale such as
  `:"zh-CN"` or `pt-BR` is read whole on the static tier, `ENV.fetch` with a
  block that raises is no longer called a default, a `compose.yaml` and a
  `Dockerfile.dev` are found, and a `database.yml` adapter set inside an ERB
  `if` no longer reads as the last branch's. `rails_get_env` names encrypted
  columns and the credentials file where it said nothing was detected. About
  25 more, among them `rails_runtime_info` giving the Redis hit rate and
  memory where it dumped all of INFO, and `rails_read_logs` with
  `level: ERROR` on a JSON log leaving out trace and warning lines.
- **Job, service and mailer answers stay with the right class.**
  `rails_get_job_pattern` and `rails_get_service_pattern` no longer fail on a
  block written with `_1` or `it`. A second job in one file shows its own
  `perform` and calls, `retry_on` and `discard_on` blocks are listed, and the
  standard listing shows every retry handler. `rails_get_service_pattern`
  finds callers that name a service from inside its namespace, where it said
  there were none, and keeps the options a nested service inherits from its
  namespace's base. On a booted app a channel's protected helper is no longer
  listed as an action, and `rails_get_mailers` lists a mailbox callback
  written as a block. About 10 more.
- **`rails_generate_test` writes tests that pass on correct code.** It no
  longer asserts one `respond_to` branch's media type for every request,
  gives a unique foreign key the id of a parent it builds where it added one
  to the fixture's number, tries strings from a column's inclusion list where
  it sent `MyString`, and honors `type: system` when the subject is a file. A
  commented-out `doorkeeper_authorize!` no longer marks a controller as
  Doorkeeper. `rails_get_test_info`'s signed-in example signs a user in, a
  request spec that uses a route's optional part credits its controller in
  `rails_analyze_feature`, and about 8 more are fixed.
- **Security facts read the policy Rails runs.** The CSP file the generator
  writes fully commented out, and a commented-out `permissions_policy.rb`, no
  longer read as configured. `content_security_policy_report_only = false`
  reads as enforcing, where it read as report-only. A policy is read from the
  environment file Rails loads for the running env, each policy's directives
  come from its own block, and a block under a `Rails.env` condition the
  source cannot settle is listed with that condition. `rails_security_scan`
  given one real file and one mistyped one scans the real one and names the
  missing one, where it called both clean.
- **`rails_performance_check` grades N+1 queries by the preloads that reach
  them.** A preload in one branch no longer counts for every branch, a nested
  loop is graded against its own query's preloads, not the outer query's,
  and a single record's preloads count for its collections. A query method or
  scope on a preloaded association counts as a new query, and a localized
  view's partial renders in its own format. `model:"X"` keeps the index
  findings of a model with its own `table_name`, a controller whose
  `Model.all` scan fails is reported as failed, not clean, and the all-clear
  says which databases were not checked.
- **`rails_query` plans and prints more queries right.** `EXPLAIN ANALYSE`,
  a spelling PostgreSQL also reads, is handled like `EXPLAIN ANALYZE`, where
  it was refused. The VOLATILE function check reads a function whose name the
  plan quotes, a pipe or line break in a column alias no longer breaks the
  table header, and a plan refused for a secret column says how to release
  it.
- **`rails_validate`, `rails_search_code` and `rails_review_changes` flag
  what is wrong, not what is fine.** `rails_validate` no longer reports
  option values like `on: :create` as missing columns, treats a Rails
  `encrypts` attribute as needing its column so a missing one is caught,
  finds a missing route whose name starts with an asset word, sees a
  `turbo_stream_from` that is there, accepts JavaScript holding a regex
  literal when node is absent, and uses node only when `node --version`
  exits 0. `rails_search_code`'s trace labels a caller by its folder before
  its name, so a job is no longer a View, and counts a Cucumber step as a
  test. `rails_review_changes` warns about an unindexed key added inside
  `create_table` or `change_table`, quotes git's own error when git refuses a
  repo, and says git is not installed where it answered
  `Tool failed: Errno::ENOENT`. About 8 more.
- **`rails_get_context`, `rails_onboard` and `rails_analyze_feature` give
  what they promise.** `rails_onboard` at full detail shows its
  Internationalization section, which it never printed, and its Turbo Stream
  template fallback finds templates. `rails_analyze_feature` lists the auth
  controllers, routes and Devise views for an authentication feature, the
  components the feature's views use, and the ENV reads in the feature's own
  models. Tool descriptions that promised Stimulus, tests, callers,
  enqueuers or code context the answer never held now say what each mode or
  detail level returns, in `rails_get_context`, `rails_get_service_pattern`,
  `rails_get_job_pattern`, `rails_performance_check`, `rails_runtime_info`,
  `rails_review_changes` and `rails_get_component_catalog`. About 8 more.
- **Context files carry the same facts as the tools.** Full-mode context
  files list Sidekiq workers, and use the same rules, warnings and pattern
  names as the rest where they kept their own drifted copies; the Cursor and
  Copilot rule files share one copy of the models and controllers rules.
  `rails-schema.md` puts enums on the right table when a model's class name
  is not its table's, and the Claude schema rule names `db/structure.sql`
  when `database.yml` sets `schema_format: sql`.
- **Install, uninstall and init leave files as they found them.**
  `rails-ai-context init` no longer crashes with `NameError` when the
  initializer appends to a list setting. Uninstall no longer deletes the
  wrong lines of a Codex config that has an HTTP table above the gem's
  table, leaves a symlinked pre-commit hook alone with a warning where it
  wrote through it, and names the plugin step it could not take where it
  dropped it in silence. Install reads an initializer that calls
  `Object::RailsAiContext.configure`, says a failed initializer write failed
  where it said unchanged, names the real parse error in a JSONC config that
  has comments, and keeps a hand-made entry on a workspace re-run. A
  `skip_tools` write after a guarded `return` no longer counts as certain,
  and a symbol pushed onto `skip_tools` turns the tool off on the booted tier
  too. The app's Ruby is read from every file mise reads, in mise's order,
  and from the Gemfile when the lockfile lists no gems. About 15 more, among
  them the OpenCode and Codex lines naming the `AGENTS.md` files written into
  `app/`, and the init summary keeping `bundle exec`.
- **`doctor` and the CLI give advice that works.** `doctor` with an
  unreadable `.mcp.json` says to make it readable, where it said to run the
  install that fails on the same file; with no `routes.rb` it no longer sends
  the user to the app root they are in; and it skips an `APP_PATH` outside
  the folder, as the server does. The CLI drops empty entries in a comma list
  (`a.rb,,b.rb`) as MCP does. `rails ai:inspect` no longer prints `Jobs: 0`
  when the jobs introspector failed. A tool whose introspector raised names
  the error, where `rails_get_component_catalog`, `rails_performance_check`
  and the `api` and `frontend` sections of `rails_get_config` said to enable
  the introspector, and a Ruby locale file that does not parse no longer
  crashes the server on a bad argument.
- **Answers hide home paths, and show values that are no secret.**
  A tool failure's message loses its absolute paths as its `At:` line did,
  and introspector errors in every tool lose home and gem paths as
  `rails_security_scan` already did. Config values
  with `sk_` or `pk_` inside a word, values under a location name such as
  `token_url`, and plain numbers of 16 or more digits are shown, where they
  were hidden as credentials.
- **The docs say what the gem does.** GUIDE.md no longer says the gem makes
  no network requests: it names the two calls it can make
  (`rails_search_docs` with `fetch: true`, and the standalone binary's daily
  version check) and the `RAILS_AI_CONTEXT_NO_UPDATE_CHECK=1` opt-out. It no
  longer calls every tool idempotent, names the six that are not, and no
  longer calls `database_stats` PostgreSQL-only. The full config example in
  CONFIGURATION.md registered a custom tool by bare constant, which aborts
  boot; FAQ.md and STANDALONE.md no longer send a standalone install to rake
  tasks it does not have; PROMPTS.md no longer tells the agent to run the
  retired conventions tool; four INTROSPECTORS.md rows no longer stop short
  at a pipe on GitHub. Older entries in this file use only the Keep a
  Changelog headings, and 5.16.0 no longer lists fixes for bugs that never
  shipped. About 30 more corrections across GUIDE, CONFIGURATION,
  TROUBLESHOOTING, RECIPES and ARCHITECTURE.
- Known limit: `rails_diagnose` can order a controller's ancestors
  differently from Ruby when a mixed-in module prepends another module that
  is also reached by another path. With five or fewer mixins no difference
  was seen.
- Known limit: the CSP and permissions policy reader does not see an early
  exit at the top of an initializer (`return unless Rails.env.production?`),
  so it reports that file's policy in other environments too.

## [5.40.0] - 2026-12-22

### Security

- Fixes for privately reported issues; details follow in an advisory.

### Changed

- `rails_query` refuses in every environment but development and test unless
  `allow_query_in_production` is set. A staging or demo app was allowed before.

## [5.39.2] - 2026-12-07

### Fixed

- **The HTTP transport starts on Puma 8.1.4.** Puma 8.1.4 gave its launcher's
  `setup_signals` an argument, and the server's own stop handling took none,
  so `serve --transport http` died at start with "wrong number of arguments
  (given 1, expected 0)". It now passes Puma's arguments through, on every
  Puma version.

- **Text nested thousands of brackets deep no longer ends the process.**
  Prism recurses once per level and can run out of native stack before its
  own nesting cap; on Windows that ended the process with no error. A Ruby
  file or ERB tag that nests brackets or interpolations deeper than 250 levels
  is now parsed only up to that point, a HAML attribute hash that deep is left
  unread, and `validate` says the file nests too deep and was not checked past
  that line instead of reporting a syntax error there. Nesting by keywords
  (`if`, `begin`) is not counted.

- **A "none" or "not found" names the class macros it could not read.** On
  the static tier a model that calls a macro no reader expands
  (`has_paper_trail`, `monetize`, `acts_as_list`, a `class_eval` string) got
  answers that denied what the macro adds. The model record now carries
  `macros_unread`, and the tools say what they did not read.
  `rails_validate` keeps a missing column, callback method or route helper as
  a warning, but drops `Fix: add migration` when such a macro may add the
  column, names the macro beside a callback method it cannot find, and says
  how many dynamic route constructs the static read left out.
  `rails_get_callbacks` names the macro where it said "No callbacks defined",
  and its listing names the models that have one, ten by name and the rest
  counted. `rails_get_model_details` names every such call in one line, with
  one count, and says when the static read expanded its validations
  (`devise :validatable`); a `class_eval` string in the model's own file no
  longer reads as a gem. `rails_dependency_graph` says any of the macros it
  names may add associations, and `rails_migration_advisor` names them too, and `rails_get_controllers` says
  that a gem's or an `on_load` hook's filters are read only with the app
  booted, in the `ApplicationController` answer too. `rails_get_callbacks`
  shows a callback name built by interpolation as written and says it is
  built at runtime.
- **Gem macros, middleware and helpers are no longer judged by a fixed list
  of gem names or file names alone.** `rails_get_model_details` lists every
  class-body call no reader expands under "Other class macros", as written
  with its arguments redacted, on both tiers, so `rolify`, `paginates_per`,
  `attr_encrypted` and `enumerize :status, in: [...]` show up with their
  values. `rails_onboard` titles its encrypted-data section by the
  Active Record `encrypts` macro it reads. `rails_get_config(section:"api")`
  reads `Rack::Attack` and `Rack::Cors` from the middleware stack on a booted
  app, `Rack::Attack` from any initializer whose code names it, and CORS rules
  from any initializer that inserts `Rack::Cors`, so an initializer not named
  after the gem no longer reads as "not detected". A `cors.rb` left fully
  commented out is reported only when no other initializer and no booted
  stack holds `Rack::Cors`. The payload marks a stack-only find with
  `in_stack: true`, and a static "not detected" says that middleware a gem
  inserts at boot is not read.
  `rails_get_helper_methods` no longer names gem helpers the app's gems do
  not have: its table listed `pagy_nav` for pagy 43, which has none, and
  `current_user` whatever the Devise scope. Its static `detail:"full"` answer names them
  from the lockfile: a gem's line prints only when the lockfile holds it,
  Pagy's `pagy_nav` and `pagy_info` only below pagy 43, and Devise's names
  come from each `devise_for` scope the route files spell (`current_member`
  for `devise_for :members`), or as the `current_<scope>` pattern when no
  scope is read. The section says the names come from the lockfile and were
  not read from the gems. `rails_validate` drops its list of Devise route names. Booted, the
  app's `url_helpers` and view helpers answer, so Devise's
  `session_path(resource_name)` and the like pass. Statically, those view
  helpers pass when the lockfile has `devise` and the call passes the scope;
  a bare `new_session_path` is still reported. A missing route helper
  says how many dynamic route constructs, such as `devise_for`, were not read.
  The helper Rails names a mount by is no longer reported on the static
  tier: the mount's `as:` or its app's name (`sidekiq_web_path` for
  `mount Sidekiq::Web`), under the names of the scopes around it
  (`admin_sidekiq_web_path` inside `namespace :admin`), and an app engine's
  `engine_name`. The routes payload carries those names in `mount_route_names`.
- **Derived tools no longer turn partial facts into conclusions.**
  `rails_generate_test` writes a skipping example for a length rule whose
  bound is a proc or a constant, where it wrote `.is_at_most((proc))`, which
  raised when the spec ran; integer bounds and a literal `in:` range keep the
  matcher. An inclusion list read as a constant's name (`in: STATUSES`) gets a
  skipping example too, where it wrote `.in_array(STATUSES)`, which raised
  `NameError` when the spec loaded. Devise's `:validatable` read statically
  now carries the options Devise declares, so its email uniqueness is a conditional `skip` and no
  longer a plain `validate_uniqueness_of(:email)` that fails. Both model test
  generators end with a comment naming the class macros whose behaviour the
  cases do not cover. `rails_migration_advisor` names the table's class
  macros under the lines that name a dropped column, as it already did when
  no line names it. `rails_review_changes` warns on a removed class macro,
  such as `:validatable` cut from `devise` or a dropped `has_paper_trail`.
  A macro counts as removed when no call of the same name on the new side
  holds its symbol, string and constant arguments, so dropping
  `after_save AuditLogger` warns, while editing a scope's lambda, adding
  an `enum` value or moving a `serialize` coder to `coder:` does not.
  `rails_analyze_feature` and `rails_get_context` print a model's macros, and
  `rails_get_test_info` names the suite's shared examples.
- **A lookup no longer says "not found" for what a gem defines.** On a booted
  app, a model, concern, controller, mailer, view folder, partial or helper
  method the app's own files do not hold is looked up in the runtime, and the
  answer names the gem, its version and the file in it, such as
  `Devise::SessionsController` or `link_to`. A helper method a route macro
  defines, such as Devise's `current_user`, is found too: routes Rails 8
  draws on first use are drawn before the lookup. Nothing the gem holds is listed,
  no gem file is read, and a constant still waiting on its autoload is
  answered from the file Ruby registered, without loading it. A name under a
  namespace still waiting on its autoload is "not found", and the answer says
  what defines it was not read. On the static tier the "not found" says that
  only the app's own files are read and a gem may define it, unless the app
  declares the name: then it says which file declares it and why the lookup
  does not list it, so an abstract `ApplicationRecord` reads as abstract. `rails_validate`
  no longer reports a partial a gem's views hold on a booted app, and
  statically says a gem may define one.
  `rails_get_mailers` says that its listing leaves out gem mailers, and
  `rails_get_schema` names a gem's loaded model on a table no app model reads.
- **A booted model answer reads the registries Rails keeps, not only the
  source.** Callbacks, default scopes, scopes and first-party macros that a
  gem or runtime code adds were denied ("No callbacks defined.") or dropped.
  The booted tier now compares the model's callback chains, `default_scopes`,
  scope methods, `nested_attributes_options`, `encrypted_attributes`,
  `stored_attributes`, attribute aliases, non-column attributes, serialized
  columns, `readonly_attributes` and `normalized_attributes` with what the
  source declared, and lists each extra. Non-column attributes and serialized
  columns are compared only on a model that has connected, since their types
  load the schema. A counter cache column Rails 7.0
  marks read-only for a child's `belongs_to` is left out, and a column runtime
  code makes read-only is listed whatever its name. A callback or default scope is
  tagged with the gem that added it, or as read from the running app. A
  scope or macro is always tagged as read from the running app: a scope's
  method lives in Active Record's own file, and a macro's registry keeps no
  file. A gem's block callback is named by its `file:line` inside the gem,
  callbacks sit where Rails runs them, and a loop's interpolated callback
  name lists the names it made. The `rails_get_callbacks` listing prints the
  callbacks a gem adds alike to several models once, at the end under the
  gem, and each of those models says how many it holds from that gem. What Rails adds itself (including the scopes
  Active Storage, Action Text and `delegated_type` make from a line the
  source declares), the `validate` chain, and anything from outside the app
  and its gems are left out. A gem's scope moves from Class methods to
  Scopes, and `rails_generate_test` only asserts that it exists.
  `rails_validate` asks the running class before reporting a missing column
  or callback method, so a gem's `tag_list` is no longer "add migration", a
  column the running class does not have keeps its `Fix:` line beside a macro
  the source does not expand,
  and a missing callback method on a model that includes a module is
  reported again on a booted app; a method every object has, such as
  Kernel's `format`, does not count as the model's. `rails_get_model_details`
  says how many methods reflection reports for a model whose file defines
  some, and lists the names a gem or the app defines beyond the file, one
  line per gem tagged with it; Rails' own methods are left out. An unread
  class macro is listed as written, and an unread class macro, concern or
  base class says that what the running class holds from it is in the
  answer and only the rest is not read. None of this entry changes the
  static tier.
- **A booted controller answer reads its actions, rescue handlers and
  `helper_method` names from the running class, not only the source.** An
  action a `define_method` loop, a gem's `class_eval` or an `inherited` hook
  defines read as "(no public actions)", `rails_get_context` said it was not
  found, and `rails_validate` said to add a `def` for it. The booted tier now
  lists such an action with its `file:line` and tag, and an `action` lookup
  answers with that place and its routes. `rescue_from` handlers a gem or an
  `on_load` hook adds are listed and tagged, and `rails_get_helper_methods`
  lists the `helper_method` names a gem declares (`can?`), leaving out Rails'
  own. It reads them from the running `ApplicationController`, and each
  controller's own from a context another call already built, so it builds
  no context of its own. `rails_validate` asks the running class before it reports a route's
  action as missing, and an action the running class defines nowhere keeps
  its `Fix:` line even beside a module it could not read, unless its own
  `action_missing` or a template in one of its view paths could answer the
  route. Asked for `ApplicationController`,
  `rails_get_controllers` counts the filters its running chain holds that it
  does not declare, names the gems that added them, and lists the rescue
  handlers its running class holds. On the static tier, a controller whose
  class body calls `define_method` with a computed name, or `class_eval` with
  a string, names that call and its line where it lists actions, where an
  action lookup misses, and in `rails_validate`'s note on a route's action.
- **Strong params set outside `params` are no longer left out.** A
  `permit` call on another receiver, such as Devise's
  `devise_parameter_sanitizer.permit(:sign_up, keys: [:name])`, was dropped,
  so `rails_get_controllers` showed the filter and no strong params. Both
  tiers now list it under its method, with its line and the call as written,
  secrets filtered, and say what it permits is not expanded;
  `ApplicationController`'s answer lists it too, and the controllers below
  it do not. `rails_generate_test` does not take it as the controller's
  create params. Booted, a controller built at runtime with no file of its
  own (an ActiveAdmin resource) says where its `permitted_params` is defined
  and that the params are not read: the app file and line that sets them, or,
  when a gem builds the method from the app's call, that gem and its line.
- **Booted model details on Rails 7.0 no longer walk every model once per
  model.** The counter cache columns a child's `belongs_to` marks read-only
  are collected once per run.

## [5.39.1] - 2026-10-31

### Fixed

- **A comment, a string or a heredoc is no longer read as code.** About 150
  answers came from a regex that matched text Ruby never runs: a
  commented-out line, a word inside a string, a line inside a heredoc or an
  `=begin` block. Each of those readers now reads only the code, through
  Prism, the existing listeners, or the new `RubySource`, which blanks
  comments and string bodies while keeping every line and column. The
  sections below list what each surface stops reporting and what it now
  finds.
- **ERB.** A `<%%` escape is text, as Erubi prints it. A Ruby comment inside a
  code tag (`<% # render "old" %>`) counts for nothing, and text inside
  `<!-- -->` is no markup, while ERB inside it still runs.
- **Views and partials** (`rails_get_view`, `rails_get_partial_interface`).
  A render inside a string, a comment or plain page text is no render, and a
  `partial:` key inside another helper's hash (`data: { partial: }`) is no
  partial. A form builder named in a string no longer renames a record
  render. A partial's locals leave out its own variables and what a
  commented-out loop names, and read `local_assigns` and `defined?` only from
  Ruby. `formats:` and `partial:` inside a string value, a jbuilder line's
  trailing comment and a Turbo Stream builder named in a comment no longer
  move a render site. `rails_get_view` prints the form builders (with
  counts) and components the views it lists use, which it never printed
  before.
  `rails_get_helper_methods` lists every module an `include` names
  (`include A, B`, `include Rails.application.routes.url_helpers`) and none a
  heredoc holds.
- **Turbo** (`rails_get_turbo_map`). A frame, stream action or Drive
  attribute inside an ERB comment, or a Ruby comment in a code tag, is not
  counted. A frame's `src:` and a
  subscription's parts on the next line of a wrapped call are read, so the
  stream wiring stops warning about a mismatch that is not there. A
  permanent element's id comes from its `id` attribute, never `data-id`, and
  elements whose attributes hold ERB, or that a tag helper writes, are found.
  `format.turbo_stream` in a comment is no stream response.
- **Stimulus** (`rails_get_stimulus`). A commented import, registration,
  `extends`, `static targets`, `this.x()` call or Turbo event listener counts
  for nothing. An arrow-function class field is an action, a wrapped import
  is read, a class written on one line has its methods, and lifecycle lists
  only the hooks the class defines (`this.observer.disconnect()` is no
  hook). A commented alias entry and a commented plugin import in
  `vite.config` are skipped.
- **Controllers and actions** (`rails_get_context`, `rails_get_controllers`,
  `rails_get_edit_context`, `rails_search_code`). Only a real assignment sets
  an ivar: `@post == x` and `@post.title = x` do not. `render action: :show`
  and `render "edit"` are read, so are methods called under a modifier `if`
  and filters written as `private def`. A file that declares another class
  first no longer lends that class's method. The class a method belongs to
  respects nesting and `class << self`, so `class Error < StandardError; end`
  on the line above no longer names it. An action's Side Effects lines are
  redacted as its source listing is, so a key passed to the receiver reads
  `[FILTERED]`.
- **Validate** (`rails_validate`, rails level). A route or helper inside a
  heredoc or `=begin` block no longer silences a missing-route warning, and
  every line of a multi-line `helper_method` counts. A controller set through
  `data: { controller: }` is checked, and one in an HTML comment is not. An
  email address in a string is no ivar, and a comparison is no assignment. A
  commented broadcast or subscription is not checked. The memory warning
  reads the call: a scope or association chain (`Post.active.map`,
  `current_user.posts.each`) warns, and a chain over `params`, a string, a
  literal, or a call that takes arguments (`JSON.parse(body).map`,
  `Dir.glob(x).map`) does not.
- **analyze_feature.** Tag-helper `data: { controller: }` is read, ERB inside
  `data-controller` gives no names and an HTML-commented one gives none, the
  test count reads `it(...)`, `specify` and `it { }` one-liners and skips
  heredoc text, and every `ENV.fetch` form is listed.
- **Conventions and test info** (`rails_get_config(section:"conventions")`,
  `rails_get_test_info`). The create action ends at its own `end` inside a
  namespace module, and commented code adds no permission check, rescue,
  read-only page, default locale or UI language. Japanese flash text with
  kanji is Japanese. Devise test helpers and route helpers count only where
  the code uses them.
- **Models, concerns and performance.** A custom validate method's body is
  read when the def has parameters or a trailing comment. A heredoc adds no
  structure line, makes no model abstract, and holds no concern macro. A
  multi-line macro and an `included { }` block are read whole. A class whose
  superclass sits on the next line is found. A comment naming
  `Rails::Engine` makes no Rack app an engine. Strict locals read every
  default, as Rails' own pattern does, a word in a scope's SQL string calls
  no scope, a comparison or an `order` on a counter column is not a write,
  and `Model.all` in a comment is not flagged.
- **Jobs and services** (`rails_get_job_pattern`,
  `rails_get_service_pattern`). Commented `queue_as`, broadcasts, mailers,
  `include` words and `.success` calls count for nothing, and heredoc text
  adds no guard clause. `queue_as proc { }.call` is a computed queue, not a
  Proc. A mailer whose parent is the app's own mailer base is listed. A
  whenever runner names the job it enqueues or performs
  (`ReportJob.new.perform`), or no class so its command shows. A rescue modifier rescues StandardError, and a service named only
  in a comment has no caller there.
- **Config and data files.** The credentials example is read as YAML, so a
  block scalar adds no key and nested keys keep their full path; one that is
  not YAML is read line by line, by indentation. A
  `=begin` block sets no default locale. `::ENV[...]`, `::ENV.fetch` and
  `ENV["X"] ||=` count as ENV reads. Shards come from the database list,
  in the guide's layout too, and `shard_count:` is no shard. A computed puma
  setting reads as unknown, while `ENV[...] || 2` keeps its default. A
  commented health route is no health check, an `ENV.fetch` default names the
  adapter, doctor finds a password in a flow-style mapping, the schema
  version comes from the `define` call, mise's `[tools.ruby]` table is read,
  and a `CREATE TABLE` or `CREATE VIEW` inside a PostgreSQL function body or
  string is not a table or view.
- **generate_test, diagnose, migration_advisor, review_changes.** A
  paren-less `create :post` counts, a `def` inside a heredoc names no sign-in
  helper, a string in an inclusion list is a value, and a `%r{}` format is
  read like `/.../`. `diagnose` takes no receiver from a string.
  `:null => false` and `{ null: false }` get the NOT NULL warning. A
  validation moved into a
  heredoc or wrapped in `=begin` is reported as removed.
- **Install and boot.** `::RailsAiContext.configure` is the gem's call, a
  heredoc line is not, and a guard that is only a comment or closes before
  the call does not count, in doctor and in the install alike: the install
  wraps a call no guard covers, and upgrades a bare guard with a note after
  it. The generator leaves heredoc text alone and keeps every magic comment
  above the guard it adds. The static tier reads heredoc escapes and `%W`
  and `%I` lists. The CLI finds the app a Rails 5.1 engine's `bin/rails`
  names through `__FILE__`, and a Rails 4.2 or 5.0 engine's `test/dummy` or
  `spec/dummy`.

## [5.39.0] - 2026-10-31

### Changed

- **The website is built from the repository.** `scripts/site.rb` fills in
  `site/index.html` with the install prompt from `docs/PROMPTS.md`, the tool
  list and the counts from the registry, and the answers it shows, recorded by
  running the gem's own binary against the sample app in `site/sample_app`;
  every page under `docs/` is rendered beside it with the same layout, at the
  same URLs as before, except the docs index, which moves from the site root
  to `docs.html`. `.github/workflows/pages.yml` builds it on a pull
  request and deploys it from `main`, which replaces the Jekyll build of
  `docs/`. The README leads with a figure of real answers in place of the
  GIFs, which are gone with `demo/`. The packaged gem gains the two files the
  README now links: `CODE_OF_CONDUCT.md` and ADR 0002.
- **The glossary is `GLOSSARY.md`.** It was `CONTEXT.md`; every doc, ADR and
  code comment that points at it uses the new name. The gem does not ship it.
- **A new `opencode.json` starts with `"$schema": "https://opencode.ai/config.json"`**,
  the line OpenCode adds itself to a config it loads without one. An existing
  `opencode.json` gets none added, and removing the gem's entry deletes an
  `opencode.json` left holding only that line.
- **The Codex setup docs say why the first step of a new session can lack the
  rails tools.** Codex waits about one second
  (`mcp_optional_startup_grace_ms`) for a server still starting, so the first
  step of a session, `codex exec` above all, can run while the app boots.
  `required = true` in the server's table (Codex 0.100 or later) makes Codex
  wait. The install does not write it.

### Fixed

- **The Cursor CLI starts the server under rvm and chruby.** It starts a
  server with only `HOME`, `LOGNAME`, `PATH`, `SHELL`, `TERM` and `USER`, so
  `bundle` or `rails-ai-context` found no gems and the server never started.
  The `.cursor/mcp.json` entries now run the command through a one-line
  `ruby -e` launcher, which sets `GEM_PATH` from the gem folders on `PATH`
  when the client passed neither `GEM_PATH` nor `GEM_HOME`, keeping RubyGems'
  own folders, and changes nothing when it passed either. `.github/mcp.json`
  gets the same launcher: Copilot CLI 1.0.105 passes the whole environment,
  but GitHub's docs say only `PATH` is passed. The install recognizes the
  launcher as its own, so a re-run keeps the entry current and removal takes
  it; the Cursor editor asks once to turn the rewritten entry back on.
  Windows entries get no launcher.
- **Windows entries start through `cmd /d /c`.** `/d` skips the registry's
  AutoRun commands, whose output, a `chcp` line for one, would reach the
  client ahead of the server's first message. An entry an earlier release
  wrote with `cmd /c` stays the gem's, and the next install rewrites it.
- **Copilot CLI finds the server.** It reads
  `.github/mcp.json` (and `.mcp.json`), never `.vscode/mcp.json`, so choosing
  `copilot` now writes `.github/mcp.json` too: `mcpServers`, each entry with
  `command`, `args`, an optional `env` and `"tools": ["*"]`. A `tools` list
  you narrowed there is kept. In a folder of apps its entries use bare
  relative paths, since Copilot CLI expands no variable naming the folder.
  Copilot CLI loads it only in a folder you trust, and `copilot mcp list`
  shows it. Removal and uninstall take the entry out of both files, and
  `rails ai:doctor` checks the new one as "GitHub Copilot CLI". Copilot in
  JetBrains IDEs reads that file only under `servers` and starts a server in
  the IDE's own folder, so it takes the entry `rails-ai-context mcp-entry`
  prints.
- **Codex no longer starts the server with this machine's saved Ruby
  environment.** `.codex/config.toml` held the `PATH`, `GEM_HOME` and the
  rest from the install, which a Ruby switch left stale. The gem's table now
  lists `env_vars = ["GEM_HOME", "GEM_PATH", "GEM_ROOT", "RUBY_VERSION",
  "BUNDLE_PATH"]`, which Codex passes from the shell it started in beside the
  `PATH` it always keeps, and `startup_timeout_sec = 30.0`, since Codex waited
  only 10 s for a server before 0.120 and the server boots the app first. A
  timeout you set is kept and none is added beside it, and a removal still
  takes the table, since the timeout configures only the gem's server.
  `env_vars` names you added are merged into the list. The next install or
  context run replaces a table an earlier release wrote. The install no longer adds `.codex/config.toml` to `.gitignore`,
  since the file is committed like the other MCP configs, and takes out the
  line an earlier release added. `rails ai:doctor` drops the
  "Codex env snapshot" check and no longer counts the Codex config as a file
  never to commit; its MCP config check warns about an entry that still holds
  a saved environment and fails it when the saved `PATH` no longer reaches the
  command.
- **Cursor's entries in a folder of apps start.** They named each app from
  `${workspaceFolder}`, which the Cursor CLI passes to the server as literal
  text. They are now written like Claude Code's, `rails-ai-context serve
  --app-path shop` with a relative `BUNDLE_GEMFILE`: the CLI starts the
  server in the folder it runs in, and the editor in the project's folder.
  VS Code keeps `${workspaceFolder}`. An entry an earlier release wrote is
  still read, and the next `init` in the folder rewrites it.
- **The guide's Cursor table gives the tools guide rule's real scope.**
  `.cursor/rules/rails-mcp-tools.mdc` has been `alwaysApply: true` since
  5.38.2, and the table in `docs/GUIDE.md` still said the agent loaded it only
  on request.

## [5.38.2] - 2026-10-29

### Added

- **Every tool answer ends with one line** asking the AI to offer you a GitHub
  issue when rails-ai-context itself answered wrong, missed something or
  failed, or could do better. It comes once per answer (a composite tool's
  parts leave it out), under a `_report` key in a JSON answer, and costs about
  40 tokens. `config.report_issue_line = false` leaves it out.
- **The root file says when model tests are not named the usual way.** An
  app where more than a quarter of the model specs are named
  `user_model_spec.rb` gets one clause on the test command line pointing at
  `rails_get_test_info`. Agents had guessed `spec/models/user_spec.rb`; naming
  both paths instead made them open the first without looking.

### Changed

- **The root content is written once, into a file every chosen AI tool
  reads.** Cursor reads `CLAUDE.md` and `AGENTS.md` as it reads its own
  always-on rules, and VS Code Copilot attaches both beside
  `copilot-instructions.md`, so a copy for each tool loaded the same text two
  or three times in one session. `AGENTS.md` now carries it. `CLAUDE.md` holds
  only `@AGENTS.md`, which Claude Code expands at launch, unless Claude Code is
  the only tool chosen. `.github/copilot-instructions.md` stays a whole copy,
  byte for byte the same as `AGENTS.md`, because most Copilot surfaces read no
  other file. On a 149-model app the files Claude Code loads at session start
  went from about 13,400 tokens to about 5,000.
- **`.cursorrules` is no longer written.** Cursor calls it legacy. A run
  takes out the block an earlier release wrote and keeps your own lines; a
  file that held only the block is deleted. Picking Cursor writes `AGENTS.md`.
- **The overview and tools rules are written only where no root file states
  them,** that is with `generate_root_files = false`: `.claude/rules/rails-context.md`
  and `rails-mcp-tools.md`, `.cursor/rules/rails-project.mdc` and
  `rails-mcp-tools.mdc`, `.github/instructions/rails-context.instructions.md`
  and `rails-mcp-tools.instructions.md`. A rules file an earlier run wrote and
  this one does not is removed, and the run reports `Removed: <path>` or
  `Removed the generated block from <path>`. `doctor` counts such a file as
  out of date. The tools rule written then carries the root file's guide, loads
  in every session in Cursor too, and no longer carries a table of every tool.
- **Every context file has a byte budget.** The compact root file stays within
  12,000 bytes as well as `claude_max_lines`, full mode within 24,000, a rules
  file within 8,000 and a tools rule that stands in for the root file within
  12,000. A list line is at most 240 characters and ends with `...N more`; the
  tools answer the rest, and a cut services or jobs list names the tool that has
  it whole. A file cut to fit says so where the cut is. These files share the agent's context
  with your own instructions, and Codex reads at most 32 KiB of project docs in
  all.
- **The root file names its 10 most connected models,** each on one line, and
  where a list is cut, says it is whole in `rails_get_model_details`.
- **The tools guide says each thing once and plainly.** Each example is in the
  form the tool mode uses (MCP calls, or commands in CLI mode). There is one
  Rules list, each rule with its reason, and no all-caps emphasis, which Claude
  Code's docs say makes Claude over-apply a rule. Its first rule maps each
  question a file read answers worse (a table's columns, a model's associations,
  an action's filters, a model's tests) to the call that answers it. The tool
  names are listed only in CLI mode, where `tool NAME --help` gives a command's
  parameters, since an MCP client lists its tools itself. The six rules of the
  protocol keep their wording minus the capitals, in the plugin's `rules.md` too.
- **The root file's app conventions are under `## Conventions`,** apart from
  the tools guide's `### Rules`. The MCP fallback line says `tool --list` lists
  the tools and `tool NAME --help` gives the parameters. A root file an earlier
  run wrote for a tool the record does not name stays planned for, so it is
  kept current instead of read stale beside a second copy.
- **Each rules file declares one scope** (always, by paths, or on request),
  which one adapter per AI tool writes as `paths:`, `globs:` and `alwaysApply`,
  or `applyTo`.

### Fixed

- **On prism 1, an initializer that does not parse names the right line** for
  an error that is not about a missing closer (an operator with nothing after
  it named the `configure` line), and the `if` rather than its `elsif` for a
  conditional left open.

## [5.38.1] - 2026-10-29

### Fixed

- **An app whose bundle resolves prism 2 can install this gem.** The gemspec
  now takes `prism >= 1.4, < 3.0`, and a CI leg runs the suite on prism 2.1.0.
- **An initializer that does not parse names the line of the unclosed string,
  heredoc, `def` or `if` under prism 2 too,** which reports a missing closer at
  its opener. An error at the end of the input names the file's last line.

## [5.38.0] - 2026-10-27

### Security

- **Source text the context records is filtered where it is read.** That covers
  a turbo frame's `src`, a turbo line, a broadcast's call, a job's retry macro
  and `queue_as` block, a model's scope body, callback block and condition
  lambda, validation and macro options, attribute and column defaults, branch
  conditions, route constraints and stream parts. `rails_get_turbo_map`,
  `rails_get_callbacks`, `rails_get_job_pattern`, `.ai-context.json` and every
  generated file show the filtered text.
- **A GitHub, Stripe, AWS, Slack or other vendor token, a JWT or a private key
  is filtered wherever it appears in the assembled context,** also where no key
  name stands beside it (a route path, a queue name, a column default) and
  inside a `Set`, `Struct` or `Data` value. `gho_`, `ghr_`, `github_pat_` and
  `ASIA` tokens are recognized, and an app password written as four groups of
  four letters under a secret key is filtered.
- **A gem server credential is filtered whole in every form a project writes
  it.** It is found by its name (`BUNDLE_<HOST>`, `bundle config <host>
  <credentials>`, `Bundler.settings`, `ENV[...]`, `ENV.store`, `ENV.fetch`
  defaults, fish `set -x`, cmd `setx`, PowerShell, a Dockerfile `ENV` or
  exec-form `RUN`, `.bundle/config`, a key used as a URL's user) and read as one
  word in single, double, `$'...'`, backtick, `%q` and unclosed quotes, in
  adjacent parts, and in a value that holds spaces. A credential split over
  lines is filtered too: a YAML block scalar, a quote that spans lines, a
  heredoc, a value after a trailing backslash or on the line after its name, and
  `name` and `value` keys of one object (JSON, YAML, container env entries, CI
  variables). A value written under a credential's name on the next lines (a
  scalar, a list, a nested mapping, a JSON string) or in sibling keys of its
  object (`Name` and `Value`, `key` and `val`, `ParameterKey` and
  `ParameterValue`) is filtered, and a descriptive key such as `description`
  stays. The code after the value is kept.
- **More ways a project sets a gem server credential are read.** They are a flag
  or a quoted host after `bundle config`, a host with a port, a variable as the
  host, `BUNDLE_GITHUB__COM`, `Set-Item` and `New-Item` in PowerShell,
  `Bundler.settings` calls, `printf` and `%` formats, `%q|...|`, `&quot;`
  quotes, Markdown tables and bold names, and a name next to another setting in
  a `sed` expression.
- **Where a line names a gem server credential in a form the scanner does not
  know, every literal after the name is filtered and only references stay.** The
  forms are an operator such as `?=`, `+=` or `:=`, a space, a quoted host key
  and a markup tag. A statement the line leaves open (an operator, an open
  bracket or call, a value on the next line, a Ruby value that ends in `||`,
  `&&`, `or`, `and`, `+`, `?`, `:` or `\`, an open `do`, `begin`, `if` or
  `case`, a method chain or string on the next line) holds the same rule for the
  lines after it, and a shell or Dockerfile `\` continuation carries it across
  comment lines, blank lines and white space after the backslash.
- **A literal inside a credential's value is filtered and a reference to one is
  kept.** `"$GEM_CREDS"`, `"$(cat /run/secrets/x)"`, `ENV[...]` and a Ruby
  variable stay as written, a default inside `${NAME:-...}` or a template is
  filtered, and so is a literal after `||`, `&&`, `+`, `? :`, `then` or `else`,
  in a method chain (`.sub`, `.join`), in a block and in an `ENV.fetch` default
  or block. A literal inside a command substitution, backticks, a template
  function call or ERB is filtered and the command's own words stay. An
  identifier or a call that reads a value is kept, and so is a message string
  after `abort` or `raise`.
- **Every `gem.*` Bundler setting that has a value is filtered, except the nine
  `bundle gem` reads:** `changelog`, `coc`, `mit`, `bundle`, `ci`,
  `github_username`, `linter`, `rubocop` and `test`. `rails_get_env` follows the
  same rule.
- **A Dockerfile's `ENV NAME value` line is filtered like `ENV NAME=value`,**
  with the instruction in any case, a trailing comment, and a first word that is
  a secret. `ENV NAME $VAR` and `${VAR}` are shown as written. A lowercase `env
  NAME value` line counts as a Docker instruction only in a Dockerfile, a
  Containerfile, `Dockerfile.<name>`, `Dockerfile-<name>`, `Dockerfile_<name>`
  and `*.dockerfile`, so a source file named like one is not read as one.
- **A key used as a URL's user is filtered when it has more than four digits in
  a row or more than one group of digits,** and a query log tag whose key
  follows a digit, a dot or a dash in a SQL comment has its value filtered. A
  plain user name such as `appuser2024` is shown.
- **`.npmrc`, `.yarnrc` and `.bundle/config` are on the default
  `sensitive_patterns`.** Every directory walk and constant lookup (models,
  controllers, jobs, migrations, base classes, concerns, route files, views,
  partials, Stimulus and Turbo listings) also leaves out a Ruby, template or
  JavaScript file under `sensitive_patterns`, so such a file adds no name or
  structure to any tool. The same list covers every template extension the view
  reader handles (rabl, arb, liquid, markdown, prawn and plain html among them),
  the `app/graphql` listings and the template counts, and a custom `app/`
  directory a sensitive pattern covers is left out of the convention list. The
  gate stays on when the default app cannot be built.
- **`rails_review_changes` lists a changed file under its own name when the path
  holds a byte outside ASCII, a quote, a backslash or a control character, and
  checks that name against `sensitive_patterns`.**
- **`rails_read_logs` no longer shows the cut first line of the window a long
  log is tailed through.**
- **`rails_search_code` and the unbooted settings read ignore a ripgrep config
  named by `RIPGREP_CONFIG_PATH`,** so they read only the files they read
  without one.
- **`rails_get_edit_context` picks redaction rules by the file's own name,** and
  tells a log, YAML or JSON file by its extension in any case.
- **The booted server withholds what the static tier withholds.** A pattern that
  `config/application.rb` or an environment file adds to `sensitive_patterns` or
  `excluded_paths`, or a tool it adds to `skip_tools`, is kept when
  `.rails-ai-context.yml` sets the same list, and an initializer that assigns
  one of these lists keeps the file's entries too.
- **On the booted tier, a model file under `sensitive_patterns` is left out of
  every answer,** with no file line, scope or method, as on the static tier. A
  model whose base file is under `sensitive_patterns` stays listed as one the
  gem cannot read, and `rails_get_schema` no longer says the base's table has no
  model.
- **`doctor`'s literal-secret check reads keys by the names the tools redact
  by.** `master_key`, `pepper` and `signing_key` are caught, and a descriptor
  such as `token_ttl` is not.

### Added

- **The Claude Code plugin serves a session started in a folder of several Rails
  apps.** One server lists each tool once with an `app` argument, starts that
  app's own server at the first call that names it, lists that app's custom
  tools once it runs (left out: the tools its `skip_tools` turns off), serves
  its resources at `rails-ai-context://apps/<app>/...`, and answers a call for
  an app whose server stops as a tool error with that server's last lines. The
  session-start rules come in that folder too, with a line naming the apps.
  `CLI::AppRoot.target` gives the one answer the server, the hook, `doctor` and
  the settings reader share. On Windows the plugin still serves one app per
  session: started in a folder of apps, its server connects with no tools and
  names each app and the `--app-path` command that runs its tools.
- **The plugin's server instructions name the app they serve** and say that
  paths in answers are relative to it. They give the `rails-ai-context
  --app-path <dir> tool <name>` form for another app, and stay under Claude
  Code's 4096-character cut with many apps by naming the first ones and how many
  more.
- **`RailsAiContext::UnbootedSettings.read(root)` returns an app's settings as
  its boot would apply them, read without running anything.** What it could not
  read is reported per file, line and key.
- **Exclusion constraints show up in the schema answer on every tier:**
  schema.rb's `t.exclusion_constraint`, structure.sql's `ADD CONSTRAINT ...
  EXCLUDE`, migrations' `add_exclusion_constraint` and
  `remove_exclusion_constraint`, and the live PostgreSQL connection.
- **An app with no schema dump gets its PostgreSQL enum types, check constraints
  and generated columns in the schema answer.** They are replayed from
  `create_enum`, `add_enum_value`, `rename_enum_value`, `rename_enum` and
  `drop_enum`, on a secondary database too.
- **The schema keeps a foreign key's name when it is not the one Rails gives,
  and a check constraint's `validate: false`.** Both are read from schema.rb,
  structure.sql (pg_dump, mysqldump and `NOT VALID`), migrations and the live
  connection, and `get_schema` shows them. A SQLite dump keeps no key name, as
  the SQLite adapter reads none.

### Changed

- **`sensitive_patterns`, `excluded_paths` and `skip_tools` are the union of the
  YAML and every value the code adds, whichever runs first, on every tier.**
  Assigning one of them in Ruby no longer drops the entries the YAML lists. See
  docs/adr/0014.
- **The static tier, `tool --list`, `init`, `doctor` at an engine's root and the
  recorded selection read `ai_tools`, `tool_mode`, `context_files` and
  `anti_hallucination_rules` in the boot's order:** application.rb and the
  environment's file, then the YAML, then the initializers, the last literal
  winning. An initializer's `config.ai_tools = %i[]` reads as no tool, as at
  boot. The plugin's session hook reads the settings with the gem's own reader
  when the installed release has it.
- **One rule decides which constant a written name means, the one Ruby uses.** A
  name written from the root (`::Priced`) is the top-level constant alone. Any
  other name is tried in each enclosing scope outward, then in the class's
  ancestors, then at the top level. A qualified name finds its head that way and
  reads the rest inside it. Every resolver in the gem asks it, including the
  ones for concern, parent controller, test subject and helper module names.
- **What a class declares through its superclasses, its concerns and the class
  methods it calls comes from one walk.** Models, controller filters and
  settings, jobs, gem column macros, rendered records and Devise modules share
  it, so a rule about run order holds for all of them. A model's validations are
  listed base first, in the order Rails runs them. A model's macros no longer
  carry an internal `owner` field.
- **A table name the source computes is shown as set by that setting, and no
  table is guessed for the model.** That covers `self.table_name =
  ENV.fetch(...)` and a prefix, suffix or `pluralize_table_names` only the
  running app knows. Generated tests, guide examples, habtm join tables and the
  schema lookup stop deriving one, and `migration_advisor` asks for the table
  name.
- **Both tiers build a model's record the same way,** so the static tier's
  scopes carry the same fields as the booted tier's (name, body, required
  params, confidence). A `has_many` or `has_one` declared with `as:` carries the
  role as `as` on both tiers. The static model answers say that a gem which adds
  associations at boot is not listed.
- **The SQL gate, the structure.sql reader and the migration replay read SQL
  text through one scanner that knows each database family's quoting**
  (backslash escapes, `E''`, dollar quotes, doubled quotes, backtick and bracket
  names, comments). What the SQL gate accepts and refuses is unchanged.
- **One module decides how schema.rb writes a column for each database family
  and Rails version.** The structure.sql reader, the migration replay and the
  live connection go through it, so the three tiers agree on a column's type,
  sizes and default.
- **A long-running server keeps the static tier's index of constants across tool
  calls while the app's fingerprint holds.** A controller or feature call after
  the first two no longer re-reads every Ruby file under the autoload
  directories (about half a second on an app with 3,000 such files). The index
  holds each name's file and no parse tree, about 2 MB on a large app where a
  tree-holding index took 11 to 35 MB. A constant's file is looked up only in
  the autoload directories with an entry its first segment spells, which cut the
  static model and controller passes of an app with about 300 autoload
  directories from 5.5s and 12.6s to 3.2s and 2.9s of CPU.
- **Each introspector that opens files outside the watched folders declares them
  as `READS`, and the per-call snapshot and the fingerprint watch the union.** A
  tree a reader walks, such as `public/**/*.json` for OpenAPI specs, is walked
  for its own extensions only. `rails_get_api` no longer looks for a spec under
  `public/system/` or `public/uploads/`.
- **`excluded_paths` has one reading: gitignore rules from the app root, as
  `rails_search_code` already read them.** The frontend scan and the doctor's
  secret-file walk honour an entry written as a path from the root
  (`app/javascript/legacy`) or a glob (`backups/*`), where they matched folder
  names only. A change to `excluded_paths` applies to the declared autoload
  roots without a restart.
- **The truncation footer names `detail:"summary"` only for a tool that takes
  `detail`,** and otherwise lists the tool's own params. `rails_get_autoload`
  reports `mode: zeitwerk` without probing, and the `zeitwerk_available` key is
  gone.
- **`rails_get_job_pattern` and `rails_get_service_pattern` list side effects
  from one shared list.** A database write names the methods it saw on one line
  (`database write (save!, update)`), and both tools give the same answer for
  the same body.
- **Every route entry carries a `position`, its place in draw order,** so a
  reader can tell which route Rails matches a path against first.
- **`init`, `init` in a folder of apps, the install generator and the first
  `rails ai:context` run the install in one order:** every question first (AI
  tools, setup, what to remove, legacy files, the pre-commit hook), then the
  removals, the record, the MCP configs, `.gitignore`, the hook and the context
  files. Nothing is removed until every question is answered. The question about
  the files v5.0.0 stopped writing is asked with the others, and `--prune` in a
  folder of apps removes those files before any app is recorded.
- **`doctor` judges each MCP config by the install's own verdict for it,** so
  the two no longer disagree, and it names every config the install cannot merge
  into in one sentence. A Codex config that declares the gem's server twice in a
  form the install keeps now gets the edit named, where `doctor` said to run the
  install and the install changed nothing.
- **In a folder of several apps, each app's server starts as the `ruby` on
  `PATH` in the app's folder and runs the newest copy of the gem that Ruby
  has.** A shim version manager (rbenv, asdf, mise) picks the Ruby the app's
  `.ruby-version`, `.tool-versions` or mise file names. A Ruby without the gem
  answers a tool call by naming that Ruby and the `gem install` to run, and the
  first answer says when a version file names another Ruby than the one the
  server runs.
- **An app's server that stops under the plugin starts again at its next call,**
  and a plugin session whose bundle has its own copy of the gem stays connected
  when that copy stops, with the refusal and what the copy printed.
- **A plugin serve that cannot serve after the gem has loaded answers the
  handshake with the reason and no tools, and exits 0.** Exiting 1 made Claude
  Code skip the plugin in every folder for 15 minutes. That covers an engine
  root with no app source, an app whose boot fails while the static tier cannot
  read its `skip_tools`, and any error the command raises. The server answers
  `initialize` with the client's protocol revision where it knows it.
- **In a folder of several apps, an app's server boots under the typed limit (60
  seconds, or `RAILS_AI_CONTEXT_BOOT_TIMEOUT`),** not the 20 seconds a client's
  handshake allows, and the server tells Claude Code when an app's resource list
  changes. Outside that folder a slow boot names `MCP_TIMEOUT` beside
  `RAILS_AI_CONTEXT_BOOT_TIMEOUT`.
- **The session-start rules above several apps follow each app's settings.**
  None print where every app turns them off, rule 3 names a `rails_get_config`
  section only where no app skips it (an app with the rules off included), and an
  app whose bundle locks an older copy of the gem is said to be served by that
  copy, with no rules printed for it. The hook finds the
  user's own memory in the config folder Claude Code reads, a
  `CLAUDE_CONFIG_DIR` from managed or user settings included.
- **`init` above several apps whose committed settings turn the plugin on writes
  no Claude Code server, names the per-app servers an earlier run left in
  `.mcp.json`, and `--prune` removes them.** It also names the local settings
  file that turns the plugin off there. At a monorepo root whose `bin/rails`
  boots an app below, `init` sets that app up from the root with `--app-path`.
  With a gem older than this release, the plugin's refusal in that folder names
  the `--app-path` commands the model can run meanwhile.
- **`doctor` and `uninstall` count a session started above several apps among
  the sessions that run the plugin for each of them.**

### Fixed

#### Routes

- **Static routes follow Rails for the options of `namespace`.** `namespace
  :admin, shallow: true` draws the nested member routes shallow (`admin_item` at
  `/admin/items/:id`), a verb route or `root` with `as: nil` has no name and a
  later route can take it, and `namespace :v1, module: nil` routes to
  `posts#index` on Rails 7.0 to 8.0 and to `v1/posts#index` on 8.1.
- **A method defined in a routes file and called with arguments draws its routes
  and mounts where it is called, under the caller's namespace.** Each parameter
  is bound to the literal argument or its default, and a call the walk cannot
  read is still counted as a construct it could not expand. (#613)
- **A mount reads its constant as Ruby does.** `mount UI` inside `module Admin`
  is `Admin::UI` when the app keeps that class in its own file, `mount UI` in
  `class Admin < Panel` is `Panel::UI`, and `mount ::Users` in a Grape API under
  `module V1` is the top-level `Users`. (#614)
- **A route pass that fails part way leaves the controllers section as the
  introspector wrote it,** where it narrowed the actions of the controllers
  reached before the error.

#### Views

- **A form helper whose parenthesised arguments span lines names its builder.**
  `form_with(\n model: @post\n) do |f|` makes `render f` a render site of the
  builder's partial. (#615)
- **A template whose strict locals comment declares a name no longer counts as a
  view reference of the helper with that name** on Rails 7.1 and later, where
  the bare name reads the local. `rails_get_helper_methods` still lists a view
  that calls the helper with parentheses (`title("Home")`). (#619)
- **A `render` call names the partials Rails renders for every form it takes.**
  A partial layout (`layout: "posts/frame"`), a collection's `spacer_template:`,
  a block-form `render layout: "posts/frame" do`, a block passed with `&`, and a
  braced options hash are read, in `rails_validate`, the view tools and
  `rails_analyze_feature` alike. `render partial: "row", layout: "x" do` renders
  only the layout, and `render layout: "x"` with no block and no `partial:`
  names none.
- **The view reader skips what is not a partial or a call.** `render { "body" }`
  names no partial, a `.jbuilder`, `.builder` or `.ruby` template's multi-line
  call is read as Ruby, a Phlex form helper keeps its block (only an ERB
  template ends a call at `%>`), and an unclosed `(` no longer makes the reader
  scan the rest of the template once per call. A partial rendered in ERB without
  parentheses keeps the locals of a hash broken across lines.

#### Models and concerns

- **A name written from the root reaches the top-level constant.** `include
  ::Priced` inside `module Shop` lists `Shop::Tool` under `Priced`, and the same
  holds for a controller's `include ::Exportable` inside `module Admin`, for
  `model_details --no-boot`, and for the class a test, a parent controller's
  class method and a helper module name in a namespace.
- **A model or controller that includes a name its superclass's mixin nests
  reads the nested module, as Ruby does.** With `Tracker::Taggable` and a
  top-level `Taggable`, `model_details` and `controllers` show the nested
  module's associations and filters on both tiers, and `rails_get_concern` lists
  the model that includes it. (#608)
- **A namespaced model lists the concern Ruby picks.** `include Publishable`
  inside `module Admin` is `Admin::Publishable` with its own methods when the
  app has it, and `include ::Publishable` stays the top-level one. (#610)
- **A class-method macro a model's base defines gives one association or
  callback per call, with that call's arguments and options,** on both tiers
  (`def self.has_notes(name) = has_many name, as: :notable`). A call the static
  tier cannot bind lists its association as computed. `set_callback :save,
  :after, :x` is listed in the place Rails runs it.
- **`onboard` no longer credits Devise modules from a concern's `prepended do`
  block to a model that includes the concern.** (#612)
- **`enum :state, {...}, validate: true` lists the inclusion validator Rails
  adds,** on both tiers. A subclass that redefines a `belongs_to` as optional
  keeps the presence validator its base adds, and the presence validators a
  required `belongs_to` adds are listed in the order Rails registers them. An
  app locked to Rails 7.0 lists no enum validator.
- **A table prefix and suffix reach the models Rails gives them to.** An
  abstract base's `table_name_prefix` and `table_name_suffix` reach its models
  (`Widget < LegacyRecord` is `legacy_widgets_v1`), a class nested in a model
  takes the model's prefix and not a doubled one, and
  `"#{table_name_prefix}things"` and a habtm `join_table:` read the prefix
  through the superclass chain. A model listed as an error keeps who sets its
  table.
- **A concern or module named inside a class body is found in Ruby's order.**
  Each enclosing scope's own constants come first, then the class's ancestors (a
  module an included module includes, a superclass's prepended modules before
  the superclass, no module twice), then the top level. Only the `include` and
  `prepend` lines above the one being resolved count, and an `include` inside a
  method does not.
- **The static tier mixes modules in as Rails runs them.** A Concern included by
  another Concern goes to the including class, an `included do` or `prepended
  do` block's lines join the including class ahead of the Concern, a Concern the
  class already has runs nothing again, a `def self.included(base)` hook that
  includes a module into `base` adds it right after the module, and `concerning
  :Topic do ... end` gives the class a `Class::Topic` Concern.
- **The static tier reads a namespace the way Zeitwerk loads it.** A file that
  opens a namespace around its own class and adds to it (`module Shop; include
  X; class Order; end; end` in `shop/order.rb`, also with another class beside
  `Order`) mixes `X` into `Shop`, several such files count in eager load order
  after the namespace's own file, and one namespace under several autoload roots
  runs `app/models` before `app/models/concerns`, as Rails' sorted glob gives
  them.
- **A namespaced constant name (`Billing::Invoice`) finds only a file that
  declares that namespaced constant,** not a file that declares a top-level
  `Invoice`.
- **The static tier orders and filters autoload roots as Rails does for the
  app's Rails version.** A root added with `config.autoload_paths` or
  `config.autoload_lib` comes before `app/*`, an `eager_load_paths` one comes
  before it from Rails 7.1 and after it on 7.0, and a `paths.add` one comes
  after it. On Rails 7.0 a `paths.add ..., autoload: true` root comes before a
  `config.autoload_paths` one, a `paths.add` root written after its `config`
  list was first read is left out (an `autoload_once` one too), and
  `config.autoload_paths = [...]` replaces the earlier `paths.add` roots.
  Anything but a literal list leaves the roots as they were, and a splat, a
  union, a sum in either order and `.uniq` add to them. A literal `Dir[...]` or
  `Dir.glob` in the assignment is expanded to the folders it matches, as at
  boot. A namespace reopened in `lib` and in `app/models` gets its mixins in
  Ruby's order, and `lib`'s file for a constant wins over `app`'s.
- **Some roots are not read.** A lib directory kept out of autoloading by
  `config.autoload_lib(ignore:)`, a root that is `vendor/bundle`,
  `node_modules`, `tmp` or `log` or sits under `vendor/bundle` or
  `node_modules`, and an installed bundle (a `<engine>/<version>/` folder holding
  `gems` and `specifications`) are left out. `Vendor::Bundle` and other
  namespaces under a `vendor/bundle` folder inside an autoload root are read, and
  so are folders such as `lib/vendor`, `lib/log` and `app/models/log`.
- **A job lists the `retry_on` and `discard_on` handlers and the callbacks its
  superclasses and concerns declare, in the order ActiveJob keeps them,**
  including a `prepend: true` callback, an `included` block's callbacks, a
  callback a plain module adds in `def self.included(base)`, and one a class
  method declares (written as the call runs it, `after_perform :logit, if: -> {
  true }`). A callback whose arguments run across lines reads
  `before_perform(:a, :b)`.
- **A job reads its superclass once.** Its kind and inherited settings come from
  one resolution, a worker shows the Sidekiq retry setting of the nearest class
  that sets one, a job that sets `self.queue_name_prefix =` shows the prefixed
  queue, and an enqueue call from a class is resolved through the enclosing
  class's whole ancestor list before a top-level job of the same name.
- **An abstract job is a base, not a worker.** A class whose entry point
  (`perform` or `execute`, the nearest one up its chain) only raises, or that
  sets `self.abstract_class = true` or calls `abstract!`, is listed with the
  bases and left out of the workers and jobs. A worker's line count is its own
  class's lines, not its file's.
- **A method defined inside the block of a macro call is not listed as a public
  method of the enclosing class** by `rails_get_service_pattern` or any other
  tool that lists a class's methods (a DSL's `params do ... end` runs the block
  on a class it builds). `class_eval`, `with_options`, `included` and
  `class_methods` blocks keep theirs.
- **A Mongoid document no longer lists callbacks from a module the app mixes
  into every ActiveRecord model.** A gem tree macro (`acts_as_tree`) on an
  abstract base counts as each subclass's parent key in the missing-index check,
  and a class method body that starts by deleting a key from something other
  than a parameter is read instead of costing the model's whole entry.

#### Controllers

- **A controller's strong params method is read from the class or module Ruby
  finds it in first.** A concern's `post_params` hides the parent's and is
  listed itself. Including again a module a parent already included adds
  nothing, and a prepended module wins over the class. (#609)
- **An `include` inside a Concern's `class_methods do` block no longer lists
  that module's methods as controller actions.** (#611)
- **The static filter chain follows Rails.** `prepend: true` on `before_action`,
  `after_action` and `around_action` goes to the head. Including a concern again
  in a subclass brings back no filter a parent already got, and a skip between
  the two holds. A filter a plain module's `def self.included(base)` declares
  with `base.before_action` is added at each include. A class method a
  controller calls through another class method declares with the outer call's
  arguments.
- **A controller's skip records and parent read the right source.**
  `controllers` no longer strikes a filter through when a second controller in
  the same file skips it, a parent the listing leaves out is read from its own
  class body, and a parent written as a qualified name (`Shop::BaseController`,
  `::Admin::Base`) is the one Ruby picks. A block filter is named by its
  app-relative file when the app's root is spelled through a link.

#### Schema and migrations

- **A MySQL structure.sql or a replayed `execute` keeps a table whose string
  escapes a quote with a backslash (`DEFAULT 'it\'s'`),** where it vanished from
  the schema with no note. Defaults and comments are decoded as the server
  stores them (`'C:\\temp'` reads as `C:\temp`), and a semicolon inside a string
  or a table comment no longer cuts the statement.
- **structure.sql keeps what a quoted name holds.** An index whose quoted name
  holds a character outside a word (`"idx-c"`, `"Weird Name"`, `"índice"`,
  `` `d key` ``), a foreign key, check or unique constraint (also one added by
  `ALTER TABLE ... ADD CONSTRAINT`, as pg_dump and mysqldump write it), an index
  key, a column's collation, a schema, a schema-qualified table, a column
  comment, an extension, an enum column type and a `nextval` default whose
  quoted name holds a hyphen, a space, a doubled quote or any character outside
  a word are read, and so is a table after a string or comment that never
  closes. A `nextval` default names its sequence quoted as PostgreSQL prints it
  (`nextval('"Odd_seq"'::regclass)`).
- **A PostgreSQL identifier is quoted the way `quote_ident` does,** in
  structure.sql, the migration replay and `migration_advisor`: keywords
  (`"user"`, `"order"`, and the words only a later release quotes, `json` and
  `merge_action`, from the union of PostgreSQL 13 to 17) and a name with a dollar
  sign, in a `nextval` default, a renamed column inside a check or index
  expression and a `using:` cast.
- **A replayed PostgreSQL `CREATE TABLE ... AS SELECT` reads `IS [NOT] DISTINCT
  FROM` as part of its select item,** so the table keeps its columns. A select
  item whose top-level operator is a comparison or boolean predicate is typed
  boolean on PostgreSQL and integer on MySQL, and a MySQL string alias with a
  backslash-escaped quote names its column as MySQL does. SQL a migration
  executes reads quoted names the way the database does in `DROP TABLE`, in
  `CREATE TABLE ... AS` (its name, its column list, the selected table, its
  alias and a cast's type) and in a default's cast, and on PostgreSQL an
  unquoted name in the column list, the selected table and its alias folds to
  lower case. (#616)
- **A replayed MySQL integer default written in e-notation is stored the way
  MySQL stores it:** `2.5e0` is 2 and `2.5` is 3. A boolean default is cast the
  way Rails casts it (`"0"` is false), and a PostgreSQL uuid primary key gets
  the `gen_random_uuid()` default Rails gives it. (#617)
- **A replayed `remove_column` and `rename_column` follow the column into
  everything that names it.** On MySQL and SQLite a remove keeps an index on the
  columns that are left and drops it when none is left. On PostgreSQL a remove
  also drops every index whose include list, where clause or expression names
  the column and every check and exclusion constraint that names it, and a
  rename follows the column into those, into sort order and into generated
  columns. A composite foreign key that holds the column goes with it.
- **A replayed column keeps its comment, collation, enum type and MySQL `size:`,
  and a table keeps its comment.** `change_column` keeps a comment unless given,
  drops an array flag, a `size:` or an enum type it does not name, and treats
  collation as Rails does for the database and version.
- **A replayed `remove_foreign_key` with no column acts on the key the app's
  database drops.** That is the first key the database lists: by name on
  PostgreSQL, with MySQL's names compared upper-cased (so `_` sorts after the
  letters) and MariaDB's byte by byte, and the last declared on SQLite. With
  `name:` it acts on that key. Rails 8.1 prefers the key on `<to_table
  singular>_id`, for `validate_foreign_key` always and for `remove_foreign_key`
  only in a migration written for 8.1 or later. The server comes from the app's
  established connection; where none has named it, the replay takes MySQL's order
  and the schema note says so whenever MariaDB would drop another key.
- **On SQLite the replay keeps the foreign key order through every call that
  rebuilds the table.** That covers `add_column` with `null: false` and no
  default, a key column or (Rails 7.2 and later) a stored virtual column,
  `add_reference` and `remove_reference` (once per column and key), and
  `add_timestamps` (one rebuild from Rails 7.1). A statement inside
  `create_table`'s block and an `if_exists:` call that finds nothing rebuild
  nothing.
- **Replayed foreign key calls follow Rails for the database.**
  `validate_foreign_key` changes nothing on MySQL, MariaDB and SQLite, where
  Rails raises, and a key made with `validate: false` there is a validated key. A
  `t.foreign_key` or `t.remove_foreign_key` inside `create_table` or
  `change_table`, and a top-level `remove_timestamps`, are replayed, and a
  revert swaps `from:` and `to:` of `change_column_comment` and
  `change_table_comment`.
- **Schema answers read the version a migration was written for.** A migration
  written for Rails 7.0 or earlier drops a MySQL text column's collation on its
  own `change_column` unless it names one (a block's `t.change` keeps it), on
  Rails 7.1 and later. A default index name is not shortened on Rails 7.0, and
  from 7.1 not in the calls such a migration runs through the 7.0 compatibility
  layer (`add_index`, `rename_table`, a block's `t.index`, `index:` and, in
  `create_table`, `t.references`); `add_reference`, a `change_table` block's
  `t.references` and `rename_column` follow the app's Rails alone, and the
  advisor's duplicate-index warning uses the app's rule. `create_table :t, id:
  :uuid` in a migration written for 5.0 or earlier gets `uuid_generate_v4()` on
  PostgreSQL, and `id: "uuid"` (a string) a uuid key with no default. On Rails
  7.0 `change_column_null` with a literal `nil` sets NOT NULL on PostgreSQL and
  allows NULL on MySQL and SQLite; from 7.1 a migration written for 7.0 or
  earlier sets NOT NULL in its own call and every other call raises, so the
  column stays.
- **A datetime with no precision shows `precision: nil` on every tier** (schema.rb,
  structure.sql, replay, connection), as schema.rb writes it, where it read as
  6. A migration or `Schema[x.y]` file written for 6.1 or earlier gives a
  datetime that spelling, and one written for 5.2 or earlier gives `timestamps`
  that spelling. `get_schema` shows `datetime, precision: nil` and the advisor's
  rollback writes it.
- **structure.sql reads column types as schema.rb writes them.** A decimal of
  scale 0 shows no `scale:`, a `bit` or `bit varying` column is named and sized,
  a `money` column has scale 2, a SQLite `text(n)` keeps its limit, a column of
  a PostgreSQL domain is its base type with none of the domain's sizes (a
  default cast to the domain is dropped), and a foreign key name that matches
  `SchemaDumper.fk_ignore_pattern` is left out on every tier, so an `fk_rails_`
  name left by a rename no longer shows. The booted tier uses the connection's
  pattern, keeps a SQLite text or blob limit and lists the index behind a unique
  or exclusion constraint with the constraint only. An app that sets the pattern
  is told, in the schema answer, that a read without booting cannot apply it.
- **Every table has one `schema.name` key on every tier, its real name as Rails
  sees it.** A name holding a dot, a quote, a hyphen or a space is listed under
  that name (a table `x.y` in schema `other` and a table `y` in schema `x` are
  two tables, and a sequence named with a dot keeps its name), and `schema --table my-table` finds it by the
  name it was written with or a quoted spelling of it. Quoting happens only
  where SQL or Ruby source is written.
- **Schema answers read odd search paths and names.** A PostgreSQL search path
  with a quote, comma or backslash in a schema name is read whole, from
  `database.yml` and from the connection, an empty quoted entry (`""`) is
  dropped, a serial's sequence name is cut to 63 bytes at a character boundary,
  and a SQLite virtual table's column written in single quotes, brackets,
  backticks or double quotes with a space, comma or doubled quote in the name is
  listed, from schema.rb, structure.sql and the connection.
- **`get_schema` and `migration_advisor` do not state a table absent when a
  replay skipped migration helper calls.** The answer names the skipped calls
  (file:line) and says a table they create is missing from it. A habtm whose
  other table's name is computed is listed as `habtm_join_tables_unnamed`, and
  `rails_performance_check` says `Assumed:` when the replay assumed MySQL's
  foreign key order.
- **`migration_advisor` writes `remove_column` and `change_type` migrations that
  run and roll back to the same column.** The remove drops the column's foreign
  keys, covering indexes and checks first, with every option the schema shows,
  and rolling back restores the whole table. Rollbacks keep an enum's
  `enum_type:`, an array or json default as a literal, a type SQL spells as a
  string, MySQL's `unsigned:` and `size:`, a collation and a comment, and a
  MariaDB json column comes back as `:json`. It warns where the up does more
  than a plain drop, and PostgreSQL `change_type` adds `using:` for a cast
  PostgreSQL will not do alone. It warns when `remove_column` drops a column
  that a composite foreign key held by a table in another PostgreSQL schema
  references, and does not call the drop reversible without that warning.
- **`migration_advisor` on Rails 7.0 does not write a foreign key call 7.0
  cannot run.** For a key over several columns it warns, and when another
  table's key references the dropped column it gives the `execute` line that
  drops it on PostgreSQL and MySQL and says no call can on SQLite. The SQL that
  drops and restores a key over several columns names the constraint the
  database has, also when the schema hides that name. On SQLite the warning says
  `remove_column` usually fails there and the rollback cannot restore the key as
  one. With the Rails version unknown, a key over several columns on SQLite gets
  the `remove_foreign_key` call Rails 7.1 and later run, labelled as an
  assumption, and a static read that names no Rails version says so and stamps
  7.0.
- **structure.sql with a very long run of blanks, parentheses, brackets, commas
  or quotes in a definition reads in linear time on Ruby 3.1,** where a domain
  with 16000 blanks took 5 to 13 seconds.

#### Settings

- **The static tier and the plugin's server start in a checkout of this gem's
  own source, or an app that vendors one under another folder name.** They read
  the gem's code as the app's settings and refused. A folder that holds
  `rails-ai-context.gemspec` is left out, except the app's own `config/` folder.
- **A boot that fails after `config/application.rb` ran serves the static tier
  with every key's literal,** where it served the defaults and dropped `preset`,
  `excluded_models`, `server_name` and `http_port`. A typo in a setting no
  longer resets `ai_tools` to all five.
- **The static tier no longer refuses a whole app when a file's top level reads
  a frozen constant of `RailsAiContext::Configuration` (`PRESETS`) or a list
  joined from literals (`%w[a] + %w[b]`).** (#620)
- **The settings read without a boot count a write only where the boot would run
  it.** Only a configure block's param and `RailsAiContext.configuration` count,
  a write under `if`, `case`, a proc or `after_initialize` is reported and left
  to the YAML or the default, `defined?(RailsAiContext)` and
  `RailsAiContext.respond_to?` are the only guards (`defined?(Rails::Console)`
  or `ENV.respond_to?` make nothing run), a top-level `return`, `next` or `raise`
  that a condition may take makes what follows conditional, and a write inside
  another library's configure block with the same param name is not the gem's. An
  in-place edit (`<<`, `push`, `append`, `concat`, `unshift`, `prepend`,
  `delete`, `clear`, `replace`, a `!` call, `[]=`) is followed in order, as the
  boot runs it. `send`, `tap`, `then`, `method`, `alias` and `instance_eval` on a
  setting or the configuration are reported per file and line, and so is an
  element taken from the list an add hands back and then changed in place
  (`config.excluded_models.dup.concat(%w[x]).first << "x"`). A list that hides
  things (`excluded_models` and the like) keeps what was read before it.
- **The unbooted reader and the boot agree on odd values.** An `ai_tools` name
  that is no known tool is kept and writing context files refuses it by name, a
  negative number literal is read, a write to `config.rails_ai_context` is
  reported as unread, a control escape in a literal is reported, and an
  initializer that sets `sensitive_patterns`, `excluded_paths` or `skip_tools`
  to `nil` or a single string no longer raises inside the boot.
- **On a booted app, `RailsAiContext.configuration.server_name = "x"` in
  `config/application.rb` or an environment file is no longer overwritten by
  `.rails-ai-context.yml`.** `Configuration#ai_tools` no longer keeps the first
  app's selection after `app_root` changes, and `Configuration::PRESETS` cannot
  be changed through its lists.
- **`init`, `tool --help`, `context --no-boot`, `doctor` and the session-start
  hook say which file and line of Ruby could not be read without a boot, and
  what answers in its place.** `init` gives no tool count when `skip_tools`
  cannot be read, `tool --list` in such an app prints the reason and exits 1,
  `rails ai:context` names the initializer whose write the boot keeps, and
  `context --no-boot` writes the tools an initializer chose.
- **The settings reader works under a C locale** when the app's folder or an
  initializer's name is not ASCII, and a configure block guarded by a modifier
  `if defined?(RailsAiContext)` is read as running.

#### Install

- **An app that never loads Action Controller boots with the gem on Rails 7.1
  and 7.2.** Before Rails 8.0 every engine's routes are drawn at boot, and the
  gem's MCP route named a controller whose base class such an app never loads,
  so the boot stopped with a NameError.
- **`uninstall`, `--prune` and the switch to the MCP-only setup leave a
  `CLAUDE.md`, `AGENTS.md` or `.cursorrules` whose rails-ai-context markers do
  not pair up as it is, and name it.** Before, they removed everything from the
  first BEGIN to the only END, the user's lines between them included.
- **A context file or initializer that starts with a byte order mark keeps it
  first.** The gem's block goes after the mark, a file 5.37 wrote with the block
  above the mark gets it back at the front on the next write, and a generator
  re-run keeps the mark in front of the `defined?(RailsAiContext)` guard instead
  of moving it into the constant's name.
- **`init`, `init` in a folder of apps, the install generator and the first
  `rails ai:context` stop before anything is written, and name the file,** when
  `.rails-ai-context.yml` or `config/initializers/rails_ai_context.rb` cannot
  take the write the answers make (read-only, an unwritable folder, or a link
  out of the app). Before, the files were written for the new selection while
  the record kept naming the old one.
- **A generator re-run finds the initializer's configure block by parsing the
  file.** The missing sections go inside it whatever the block parameter is
  called, with a comment after it, in the brace form, or with a heredoc line
  that starts with `end`, and a CRLF file keeps CRLF (on Windows it comes back
  with LF, as Ruby reads it there). An initializer with code
  after the block, or a guard like `return unless defined?(RailsAiContext)`, no
  longer gets sections outside the block or a second guard. A file that does not
  parse, or has no configure block, is left as it is and named.
- **A file the user made read-only, and a folder link that leads nowhere, no
  longer stop the run.** A context file, MCP config, initializer or `.gitignore`
  that cannot be written is left and named, the files under a dead link are
  named as left behind it, and a pre-commit hook that is a link, or that its
  permissions keep from rewriting, is left and named while the run goes on.
- **`uninstall` and `--prune` remove an MCP entry only when the gem wrote it.**
  An entry of yours that runs the gem stays and is named with its file,
  `uninstall` removes an HTTP entry under the gem's name from
  `.codex/config.toml`, and "files removed" is no longer said for a tool whose
  config kept your entry. Above several apps, `--prune` removes the per-app
  servers the gem wrote, an app's that is gone too.
- **The install and `doctor` word an MCP config they cannot merge into the same
  way** ("Make it valid JSON holding an object", "Delete one of them by hand"),
  `doctor` says "Save .codex/config.toml as UTF-8" for a Codex config that is
  not, and `init` in a folder of apps names each app's record the way it names
  its `.gitignore`.
- **`init` and `doctor` give one answer for a local `enabledPlugins` value that
  is no boolean:** it turns the committed plugin off, since only `true` turns a
  plugin on.
- **A binary run from a checkout, or one RubyGems did not activate, loads the
  gem from its own copy,** so another installed release cannot take
  `InitializerSettings` or redefine constants. `init` also names the pre-commit
  hook when a denied read stops its plan.
- **A new selection line goes into a configure block whose `do |config|` line
  ends in a comment, and never into a heredoc that quotes a configure block.**
- **A tool's `--help` note names only the file when the stopping setting has no
  line number, and names the binary's command in a folder that holds only
  `config/boot.rb` or an `app/` folder with no Ruby file.** `tool NAME --help`
  notes that the tool may be off wherever `skip_tools` cannot be read, and in a
  folder with no app prints no rake form that cannot run there.

#### Plugin

- **A Claude Code settings file, `.claude.json` or `.mcp.json` with comments or
  a trailing comma reads the same on json 3 as on json 2.** json 3 refuses both
  unless asked, so the plugin checks read such a file as empty and missed the
  settings and servers it holds.
- **The plugin's server answers under a C or unset locale.** It reads a request
  line outside ASCII, runs in a folder named outside ASCII (it crashed and
  turned the plugin off for 15 minutes), answers its own refusal to a non-ASCII
  line, and reports a failed resource read.
- **A folder whose only Rails mark is a `bin/rails` that boots an app below it
  (a monorepo root) serves that app,** for every command and the plugin, instead
  of saying "using app at ./" and then "No Rails app found".
- **A call the plugin's router fails on answers a tool error instead of no
  answer,** and a `ping` from an app's server gets an empty result.
- **In a folder of several apps, each app's server runs the Ruby its own version
  file names under rbenv, asdf or mise shims,** even when the session pinned
  another, and gets none of the session Ruby's gems. The router stops a server
  that stopped answering before it starts another, stops every server when the
  session ends, names a signal that killed one, and exits 0 when the session
  ends while a bundled copy is stopping.
- **In a folder of several apps, the first tool list leaves out what an app's
  `skip_tools` turns off.** A call for a skipped tool or section is answered at
  once, and the router refuses a tool early only for a `skip_tools` entry the
  YAML or an outright write in the running environment gives (a write under a
  condition, in a block that runs later or in another environment's file starts
  the app and relays the call). A call for a tool an app does not serve names
  `skip_tools` beside the release, a request an app's custom tool makes of the
  client mid-call (sampling, elicitation, roots) is answered with an error, a
  call cancelled before it reaches its app's server is dropped, and the router
  reads each app's settings once.
- **In a folder of apps, a mise file whose tools name no Ruby is passed over,
  and one that names a Ruby it cannot read stops the walk,** so a parent
  folder's `.ruby-version` gives no false version note. `tools.ruby = "x"`,
  `tools.ruby.version = "x"` and an inline `tools = { ruby = "x" }` are read.
- **The session hook no longer lets warnings printed as the gem loads reach the
  session,** and no longer names a `rails_get_config` section that a
  `skip_tools` list joined from literals turns off.

#### Tools

- **Redaction no longer rewrites what holds no secret.** `bundle config gem.coc
  true` and `BUNDLE_GEM__TEST` are shown, a snake_case name holding `sk_live_`
  (`use_sk_live_credentials`) is kept, a Bundler setting without a credential
  (`BUNDLE_PATH`, `BUNDLE_JOBS`, `build.*`) no longer swallows the credential
  after it on the line, a placeholder (`changeme`, `user:password`,
  `<user>:<token>`) is shown, and an apostrophe earlier in a comment no longer
  hides a credential written in single quotes after it. A YAML alias or tag, a
  JSON number or array, a shell test on `$BUNDLE_...`, a name in a list, a Ruby
  expression after the value, a credential name written as the value of a
  constant, `op read` references and bracketed or angle-bracket placeholders are
  no longer filtered or cut. A line with an invalid byte no longer stops
  redaction, and `redact_source` reads UTF-16 text.
- **Source and log redaction run in linear time on Ruby 3.1.** A long URL user,
  spaces after a secret's name, spaces in a private key's body, a long run of
  capitals, a long word in a SQL comment, many Bundler settings, quotes or
  backslashes on one line took seconds or minutes.
- **A response cut at the size limit ends on a whole line and closes an open
  code fence,** an indented list-item fence included, so the footer and the
  static-tier banner read as prose. `rails_get_turbo_map` no longer leaves the
  rest of its answer inside an open code block when a subscription has no line
  to show.
- **A running server sees edits to files its tools read outside the watched
  folders:** OpenAPI and Swagger specs (`openapi.json`,
  `swagger/v1/swagger.yaml`, `docs/*.yml`, `public/**`), `config/vite.json` and
  `.rabl` templates. Build output, `node_modules` and upload folders no longer
  drop the cache, the build folder an app configures (`public_output_path`,
  `publicOutputDir`) no longer moves the fingerprint, and an autoload root added
  after the server started or reached through a deploy link is looked up and
  kept app-relative, also after the link moves to the next release.
- **Watching an autoload root follows where it sits.** A folder
  `config/application.rb` adds to the autoload paths before the folder exists is
  looked up and watched once it is made. A root that `excluded_paths` names, or
  that sits under `vendor`, `tmp` or `log`
  (`Rails.root.join("vendor/engines/billing/lib")`), and an in-repo path gem's
  `lib` there, is searched for constants but not watched and is read fresh on
  every call. No lookup, per-call check or file watcher enters a `node_modules`
  or `vendor/bundle` folder at any depth inside `app/*`, a declared root or an
  in-repo path gem's `lib`.
- **A routed controller's view folder that cannot be listed costs the
  controllers section a warning,** where every tool failed, and a failed section
  is named once. `rails_get_context(feature:)` adds a table's schema once
  however many models share the table. A name the kept index files under an
  edited file gives no answer instead of `NoMethodError`.
- **`rails_generate_test` writes RSpec model specs that pass.** It no longer
  writes `validate_presence_of` for a required `belongs_to`, makes a unique
  column's value from the record's own value so an email stays an email, skips
  an inclusion on a boolean or an enum, an inclusion list that is a method call,
  and a format the made-up value matches, and writes a real
  `validate_acceptance_of`, `validate_confirmation_of` (with its matching
  field) or `validate_absence_of` matcher, or a skip that says what to assert or
  supply, not an empty body. A uniqueness check builds its subject from
  placeholders (from the factory when there is one) and duplicates a saved
  record, where it ran against an unsaved one or a record with every attribute
  nil. In the static tier, a model whose table name the source computes skips the
  examples that need a record and says its columns are unknown.
- **A record `rails_generate_test` makes up from placeholders passes the model's
  rules, and fails closed on what it cannot satisfy.** It satisfies length,
  numericality (also on a string column, with a numeric string of the right
  length), acceptance (`accept:` values), confirmation, format and absence
  rules, takes a range's first value, a listed symbol as a string on a string
  column, an enum's first key, an inclusion's first listed value, the inclusion's
  value where the enum is computed, and the subclass name in an STI parent's type
  column (none for the base class), and carries the password and confirmation of
  a `has_secure_password` or Devise model. `validates_with`, a validator class,
  an unknown rule kind, an option the gem does not honor, a list it cannot read, a
  lambda or proc in a create-time rule, a format it cannot satisfy, a custom
  `validate`, an attachment or other attribute that is no column and an enum
  whose mapping the source computes (a TODO names it as `Model#attribute`) make
  the examples that need the record skip, naming the rule and what to supply.
  Strings it writes (an exclusion list, a quoted pattern, a backslash in a rule)
  are valid Ruby, and the note that attributes may need adjusting comes before
  the parent a request spec makes up.
- **`rails_generate_test` writes request specs, minitests and system specs that
  save their records.** Each required parent is created and its id sent, also
  for a controller under a nested route (`/posts/:post_id/comments`, where the
  route parent is created first, named in the path and used as the record's
  owning key); with no factory or fixture the parents and the record come from
  placeholders, and a parent's fixture is used as it is where the app has one. A
  required polymorphic parent is made as a model whose `has_many` or `has_one`
  names the role with `as:` (an STI owner is the base class that declares the
  role, and `*_type` holds the base's name), and what needs a parent whose role
  no model fills skips and says why. A create or destroy gives a unique number,
  date or time one more than the record's own value, covers a unique column the
  controller does not permit, and skips with a reason for a unique column with
  no such value. A minitest builds a made-up record or route parent in a method
  the first test that needs it calls, also for a nested controller with no model
  of its own, so one the model rejects fails only the tests that use it, and a
  system spec builds each route parent once as a let. A singular `resource
  :profile` builds the record it reads first, and a controller with no model and
  no `:id` (a singular dashboard) is requested without a record. A record named
  `app`, `record`, `request`, `response`, `controller`, `routes`,
  `integration_session`, `change`, `page`, `visit`, `name`, `store`, `Skip`,
  `Create`, `Build`, `Include`, `Send`, `SignIn` or any other name an example
  group or factory call uses gets a `_record` let, ivar or `_copy` local, so it
  does not replace the example group's own.
- **`rails_generate_test` service specs call `.call` only on a class that
  defines one and `new.call` for an instance `call`,** read `call` and
  `initialize` from the service class itself, skip with the arguments named when
  the service needs them, and no longer claim a controller reads no params when
  an action permits inline.
- **`rails_validate` finds a rendered partial the way Rails does:** any template
  handler, the rendering controller's folder and each parent controller's, then
  `application/`, never `shared/` for a bare name and none in `layouts/` for a
  layout, so HAML and Slim partials are no longer reported missing. It checks the
  keys `params.expect(post: [...])` and `params.fetch(:post, {}).permit(...)`
  permit, as it does after `require`, and no longer checks a bare
  `params.permit(:page, :sort)` against the controller's model.
- **`rails_analyze_feature` counts a controller as tested by a request spec that
  sends a request one of its routes answers first in draw order** (a literal
  path, a `"POST /path"` describe string, a route helper, `visit`, also one
  interpolated at the start of a path string), so a slug or catch-all route
  (`/:slug`, `/*path`) takes no credit for other controllers' request specs.
  Requests are read from the Ruby AST. A helper in `expect(response).to
  redirect_to(posts_path)` of another controller's spec marks nothing tested.
  (#618)
- **`rails_performance_check` reports a missing counter cache unless the
  `belongs_to` that points back has an active one.** It finds that `belongs_to`
  by `inverse_of:`, `foreign_key:` or the class it names (resolved from the
  child's namespace outward, whatever the inflection), reads the counter column
  each side uses as Rails does, and reads a `belongs_to` or `has_many` from the
  model's concerns and bases.
- **`rails_get_job_pattern` and `rails_get_service_pattern` count database
  writes by what the call is.** `update_all`, `delete_all`, `delete_by`,
  `update_column(s)`, `insert_all`, `upsert`, `touch`, `touch_all`,
  `increment!`, class-level counters and raw SQL through a connection
  (`execute`, `exec_update`, `exec_insert`, `exec_delete`; a literal `SELECT` is
  a read) count, and `File.open(path, mode: "w")` is a file write. A persistence
  call that no Hash, Array, Set or String answers (`save`, `destroy`, `touch`,
  `find_or_create_by` and the like) counts on anything but a file, a path,
  `session`, `cookies`, `flash` or a cache or Redis client, and `update`,
  `create` or `delete` counts on a model, a chain of record or relation methods
  from one, or a local, instance variable or parameter that holds a record. A
  known record origin wins over the `session`, `cookies`, `flash`, cache and
  Redis names, so `Session.find(1).destroy` and `CacheEntry.delete_all` count.
  `Rails.cache.delete`, `hash.delete(key)`, `params[:user].delete(:password)`,
  `Order.pluck(:id).delete`, `Order.first.attributes.delete`, `File.delete`,
  `ENV.delete`, `Stripe::Customer.create` and `Tempfile.create` do not. A job or
  service file with bytes that are not valid UTF-8 is read.
- **`rails_diagnose` suggests a column or association for an undefined method on
  an instance and a scope or class method on a class,** and a `package.json` or
  `tsconfig.json` that starts with a byte order mark is read, so the app no
  longer looks like it has no JS packages and TypeScript turned off.
- **`rails_dependency_graph` centered on a model counts only models, and
  `rails_onboard` prints its Action Text line again.**
- **`rails_search_code` reads an `excluded_paths` entry with a slash from the
  app root whatever folder the process runs in** and finds a file whose path
  below the root holds the root's own spelling. `rails_read_logs` says a log's
  last line is longer than the part it reads, where it said a non-empty log was
  empty, and `rails_search_docs` with `fetch: true` answers the fetched guide
  when its cache file is read-only.
- **The tool guide's examples name a model whose table is known,** or the
  placeholder model with the placeholder table.

## [5.37.0] - 2026-10-25

### Security

- **Install and uninstall leave a `.gitignore` or initializer that links out of
  the app as it is, and name it.** They wrote through such a link before, and
  the legacy rule-file cleanup deletes nothing a symlinked rules folder carries
  out of the app.
- **Uninstall and the dropped-tool cleanup no longer delete or edit a file that
  a symlinked directory carries out of the app.** Such a file is left in place
  and named as left behind a symlink the cleanup does not follow.

### Changed

- **The Claude Code plugin needs rails-ai-context 5.36.9 or later**, the first
  release whose `doctor` and update notice know it; an older one sent you to
  `init`, which adds a second server beside the plugin's. With an older gem the
  plugin's server connects with no tools and says to update it.
- **`rails_validate` with `level: "rails"` has Brakeman parse only the files it
  checks and the app's models, so one file no longer costs a whole-app scan.**
  The models keep a query on a model at the confidence a full scan gives it. On
  a generated app of 30-line models they took one file's scan from 0.02s to
  0.32s at 250 models and from 0.04s to 0.92s at 700 (Brakeman 8.1.0, best of
  3). A view's warning that comes from its controller's params shows when both
  files are passed; `rails_security_scan` still scans the whole app. (#529)
- **`TestHelper#execute_tool` raises when the tool returns an error, and
  `execute_tool_with_error` fails the test when the call succeeds.** Before,
  both helpers returned whatever the tool answered, so a test on a broken tool
  passed. A suite that read an error text through `execute_tool` should call
  `execute_tool_with_error` instead. (#593)
- **The env section reads each source file once and keeps its scan until the
  files change.** The ENV scan and the HTTP client check share one read, and the
  result lives beside the shared context, so a repeated call costs milliseconds
  rather than about a second. The read runs without holding the shared cache's
  lock, so other tools do not wait on it. (#597)
- **Doctor introspects once.** The introspector health check and the context
  files' dry run read the same run, so doctor takes about half the time on a
  large app, and the health check no longer reports introspectors that fail only
  when run alone. (#598)

### Fixed

- **A standalone run on a Windows Ruby reached through a link keeps this gem's
  paths ahead of Ruby's own lib directories.** setup-ruby unpacks Ruby in one
  folder and runs it through a link to it from the tool cache: there RbConfig
  names Ruby's directories by the link's target while the load path names them
  by the link. The paths put back after the app's boot were matched to
  RbConfig's spelling, found none, and went last, behind Ruby's own copies, so a
  gem with a default-gem twin (prism, json) could load half from each. Ruby's
  own entries are now found by the mark Ruby gives them, the one RubyGems
  inserts gem paths by.
- **A route in a resource block whose path has a dynamic segment takes no name,
  and the resource's own route keeps its name.** A route like
  `delete "groups/:group_id" => "users#remove_group"` inside `resources :users`
  was named after the resource (`user`), so `DELETE /users/:id` lost its name.
  Rails gives such a route no name unless it has `as:`.
- **A response cut at the size limit ends on a whole line.** It was cut
  mid-line, so the last line could read as half a fact, such as an index named
  on no columns.
- **A static route whose path ends in a slash or holds `//` gets the helper name
  Rails gives it.** The name is built from the cleaned path, so
  `/reports/daily/` is `reports_daily`, not `reports_daily_`. (#540)
- **`get_routes` and `analyze_feature` pass a glob segment to the route
  helper.** `get "docs/*section", as: :doc` now reads `doc_path(:section)` with
  `[section]`, since Rails requires the key. Both tiers list the glob among the
  route's params. (#541)
- **A static verb route named by a symbol takes its URL from `path:`.** `get
  :stats, path: "statistics"` in a member block is `/heroes/:id/statistics`, and
  the helper and action still come from the symbol. A computed `path:` is
  counted as a construct the static tier could not expand. (#542)
- **Both tiers name the root route when `GET /` also answers another verb or any
  verb.** The static tier gave none for `match "/", via: [:get, :post]`, and the
  booted tier gave none for `via: :all`. (#589)
- **Static routes read an in-repo engine's routes whatever order the
  introspectors run in.** When the engines section ran first, the routes section
  reported the engine as needing a boot. (#587)
- **`routes` lists a large table in seconds.** Summary folding and the PATCH/PUT
  merge each rescanned every route per route. A namespace of 2000 controllers
  took 24s and now takes 2s, with the same output. (#601)
- **Static routes list a resource's block and concern routes before its default
  ones, the order Rails matches them.** The static list put `/heroes/:id` ahead
  of `/heroes/search`, unlike Rails and the booted tier. A member block that
  draws `post :update` no longer splits the resource's own PATCH and PUT update
  routes into two rows. (#528)
- **Static routes match Rails for a singular resource's bare verb, a resource at
  `path: ""`, and a multi-name `resources` block.** `get :avatar` in `resource
  :profile` is `avatar_profile`, `resources :pages, path: ""` is `/:id`, and
  `resources :users, :groups do ... end` draws the block under each. (#508)
- **Static routes name a resource nested in a `member` or `collection` block the
  way Rails does.** `resources :posts do member { resources :votes } end` names
  its routes `votes` and `vote_tally`, not `post_votes` and `post_vote_tally`.
- **A `scope` inside a static resource block goes before the resource's path and
  name, as Rails draws it.** `scope "x"` inside `resource :settings` gives
  `/x/settings/inner`, and `scope "y", as: "why"` inside `resources :posts`
  names `why_post_qux`. A shallow resource's member and nested routes take the
  scope after the shallow path and prefix.
- **A static route in a `scope` with `as:` inside a `member`, `collection` or
  `new` block keeps that `as:` in its name, as Rails gives it.** `member {
  scope("qq", as: "qux") { get :mm } }` in `resources :heroes` is
  `mm_qux_hero`, not `mm_hero`.
- **Static routes draw a canonical action given in a member, collection or new
  scope at that scope's path, named without the action.** `get :show, on:
  :member, path: "sh"` in `resources :heroes` is named `hero`, not `show_hero`,
  and without `path:` it is `/heroes/:id`. A singular resource's bare verbs are
  member routes, so `get :index` in `resource :profile` is `/profile`, not
  `/profile/index`.
- **Static routes give the controller Rails does for a route inside a namespace
  or `scope module:` within a resource block.** `resources :posts do namespace
  :admin do get :foo end end` routes to `admin/posts#foo`, not `posts#foo`.
- **get_autoload lists an app's custom inflections whatever the inflections
  block calls its parameter.** A rule written as `inflections(:en).acronym "X"`,
  on `_1` or `it`, on a local holding `inflections(:en)`, or inside
  `instance_eval` is listed too, as Rails applies all of them. (#583)
- **Without a boot, a table and a route helper get the names Rails gives them
  under the app's own inflections.** The static tier now reads the literal
  `irregular`, `plural`, `singular`, `uncountable`, `acronym` and `human` rules
  in the app's initializers and applies them for that run only, in tool answers,
  generated context files and resource reads alike, so `Hero` reads `heroes` and
  `resources :staffers` names `staff_path`. The rules never reach another app,
  another thread or the booted tier. (#521)
- **Without a boot, a constant's file is the one Zeitwerk loads it from.** With
  `acronym 'JsonLd'`, `include JsonLdHelper` reads
  `app/helpers/json_ld_helper.rb`, found by the file name and not the
  underscored constant, so its filters are no longer reported as not read, and a
  lib module's `helper_method`s are listed when its path splits an app acronym.
  Where only a Zeitwerk inflector override spells a name, the file counts when
  it declares that constant, and when several such files share a name, the one
  that declares it is taken. (#521)
- **Without a boot, get_mailers names a mailbox and its routing target with the
  app's acronym.** Each mailbox takes the class its file declares, and a route
  takes the mailbox whose file its target names, so an app with
  `inflect.acronym "SMS"` gets `SMSMailbox`, as Action Mailbox and Zeitwerk do,
  even when the acronym is computed in a loop. (#571)
- **The static tier reads a PostgreSQL unlogged table.** A `CREATE UNLOGGED
  TABLE` in `db/structure.sql` or in a migration's `execute` was missing from
  the schema, though Rails lists it as a table. (#543)
- **The static tier keeps a float column's limit as Rails dumps it.** A MySQL
  `double` reads as `float, limit: 53` and a PostgreSQL `real` as `float, limit:
  24` (Rails 7.2.2 and later), from structure.sql and from replayed migrations.
  A PostgreSQL `real[]` column reads with limit 24, as Rails reads its element.
  (#546)
- **A table whose name only starts with `schema_migrations` or
  `ar_internal_metadata` is listed.** Tables such as `schema_migrations_archive`
  were hidden on both tiers, and the static tier called them missing. The booted
  tier now hides the bookkeeping tables under the app's `table_name_prefix` and
  `table_name_suffix`, as SchemaDumper does. `rails_query` no longer treats a
  prefixed `ar_internal_metadata.key` as a secret column. The static schema
  summary no longer reports `schema_migrations` missing when db/schema.rb
  declares it; the declared-table list leaves out the bookkeeping tables, as the
  table list does. (#547)
- **A hand-written `db/schema.rb` gets its `t.timestamps` columns and index
  names on the static tier.** `created_at` and `updated_at` were missing, and an
  index declared without `name:` had a blank name instead of Rails'
  `index_<table>_on_<columns>`. In a `Schema[4.2]` or older file the timestamps
  allow NULL, as Rails' 4.2 compatibility gives them. (#592)
- **A `get_schema` JSON page lists only its own tables' check constraints and
  generated columns.** On a large app those app-wide lists filled the response
  cap and pushed out `tables_without_model_file` and `gem_owned_tables`. (#595)
- **`migration_advisor` writes migrations that run and roll back to the same
  column.** A `references` or `belongs_to` type on `add_column` now writes
  `add_reference` with the key's `type:` and `foreign_key:`, keeping a
  `foreign_key:` that `options` gives, and its strong_migrations hints add no
  key when that is `foreign_key: false`. `change_type`'s `down` and
  `remove_column` carry the column's limit, precision, scale, `array:`, null and
  default, a boolean or number default as its literal, and `create_table` puts
  `options` on its line. `create_table` keeps the app's key type unless the
  options really pass `id:`; a string option that contains "id:" no longer drops
  it. A reference whose table the app does not have (`editor` with no `editors`
  table) is named as a role: the answer says to place it with `add_association`
  and gives the `belongs_to` its model needs, and no longer offers the generator
  line that would add a foreign key to a missing table; with strong_migrations,
  it notes that `add_reference` builds its index without
  `algorithm: :concurrently`. (#507)
- **`migration_advisor` refuses a `new_name` or `create_table` column name that
  is not a plain identifier, and writes the index `title:string:index` asks
  for.** It returns the same "Invalid column name" error other actions give, and
  `uniq` writes a unique index. `title:index` is an indexed string, and a
  reference's `uniq` writes `index: { unique: true }`, as the Rails generator
  reads them. (#526)
- **Schema replay leaves an existing column or index alone when `add_column` or
  `add_index` passes `if_not_exists: true`.** The static schema no longer swaps
  the column's type or lists the index twice. From Rails 7.1 an `add_reference`
  keeps an existing column and index the same way on every adapter. An existing
  foreign key or check constraint is skipped under `if_not_exists: true` outside
  SQLite, whose table rebuild adds them again. A check constraint
  exists when its name matches, the given one or the `chk_rails_` name Rails
  derives from the table and expression. A foreign key exists when one to the
  same table matches the way the app's Rails compares them: 7.0 by table alone,
  7.1 and 8.0 also by a column the call gives, and 8.1 by the column, the
  default `<table>_id` when none is given, and a given primary key. (#545)
- **Schema replay moves foreign keys through `rename_table` and
  `rename_column`.** A key keeps pointing at the renamed table and column, as
  the database's dump shows. A column inside a composite foreign key or
  composite primary key follows the rename too. (#512)
- **Schema replay drops every table `drop_table` names, and the join table
  `drop_join_table` names.** The static schema no longer lists tables those
  migrations removed. (#544)
- **Recent migrations list only the schema calls a migration makes.**
  `change_column_null` no longer also reads as `change_column`, `remove_columns`
  reads as `remove_column`, and a name in a comment is not counted. A call on
  the migration's connection still counts, also through a local or a
  `with_connection` block parameter. (#548)
- **A class built with `::Class.new(...) do ... end` inside a model gets its own
  associations, scopes and validations on the static tier.** They were credited
  to the model around it, and the nested class showed none. (#538)
- **Static `model_details` lists the values of `enum :status, active: 0,
  archived: 1`.** Rails reads every bare keyword after the name as a value,
  `prefix:` included, and the static tier now does the same, where it used to
  show the source text as computed. (#537)
- **A concern macro called with `**hash` no longer takes a keyword's default
  when the hash may set it.** The rules that depend on that keyword are listed
  as not decided from the source, unless a literal `key:` pair follows the
  spread. (#579)
- **The conventions section reads every model file when it detects patterns.**
  An app with more than 500 model files lost versioning, polymorphic and the
  other patterns that only showed up in a later file. (#585)
- **A booted STI base lists only its direct subclasses as its children.** A
  grandchild was listed beside them, which disagreed with the static tier and
  with the grandchild's own parent. (#531)
- **A file that does not compile leaves out only the files whose constants
  resolve to it.** Names now resolve the way Ruby resolves them where they are
  written, so a broken `Legacy::ApplicationRecord` no longer marks every
  top-level model as unloadable, and a broken `Admin::ApplicationController` no
  longer takes every top-level controller. Inside a namespace that defines its
  own class of that name, a broken top-level one blocks nothing. (#578)
- **`rails_get_concern` names a concern that another concern includes, and the
  classes that get it through that concern.** Before, a concern included only by
  another concern read as "Nothing under app/ includes this concern." A module
  passes its concern on the same way wherever its file sits, so the classes that
  include it are listed too. Each includer is labelled by its own declaration,
  `(concern)` or `(module)`, never by its folder, a module that wires a
  validator is named by the module holding the `validates` call, and a plugin's
  `concerns/group.rb` declaring `Billing::Group` is no longer taken for the
  app's `Group`. A constant written inside `module A::B` resolves the way Ruby
  resolves it there, never through `A`, for includers, a model's or controller's
  concerns, a controller's base class and a spec's described class. A class
  written `class ::Foo` inside a module is named Foo, for everything declared in
  it, and a constant used in a `Class.new` block resolves from the scope around
  the assignment. A class written `class Shop::Draft` inside `module Shop` is
  Shop::Draft, as Ruby's lexical lookup finds the enclosing Shop, and
  Shop::Shop::Draft below a `Shop = Class.new`: a constant written with `=`,
  with `||=` where the name does not exist yet, or in a multiple assignment
  counts as declared for every name read after it, in models, tests, Grape APIs
  and mixin records alike. A module read out of another file finds its includes
  through its own nesting, so `include Marks` in `module Shop::Tagging` inside
  `module Shop`, in `module Foo::Tagging` inside `class ::Foo`, or in a
  `Module.new` block reaches the module Ruby includes. A `Struct.new`,
  `Module.new` or `Data.define` block owns its includes and declarations as a
  `Class.new` block does. A receiver such as `Post.prepend(X)` inside
  `Blog::Post` resolves through the nesting it is written in. A class assigned
  as `Shop::Draft = Class.new(Base) do` inside `module Shop` is Shop::Draft, and
  `class Billing::Invoice` inside another module is Billing::Invoice when the
  file declares Billing above it, as Ruby's lexical lookup finds them. A model's
  `self.table_name` is read off the class its written name resolves to the same
  way, so `class Shop::Order` inside `module Shop` and `class ::Order` beside it
  each keep their own. An `||=` and every segment of a compact path find a
  constant the superclass declares when the file declares that superclass above
  the class, as Ruby's lookup does, and so does a route constant read in a class
  whose superclass writes it. `self::Sub =` inside Ledger is Ledger::Sub, and a
  class opened in a `Class.new` block is named from the scope around the block,
  as Ruby defines it. What a `Foo ||= Class.new(Base) do ... end` block declares
  belongs to Foo when the `||=` assigns it, so
  `Part ||= Class.new(ApplicationRecord) do` inside Widget is the model
  Widget::Part with its associations; when Foo already exists the block never
  runs, so nothing in it, a class opened in it included, is credited to
  anything. (#514)
- **Static model associations match the model's reflections.** A name declared
  twice is listed once, with the options of the declaration that runs last, and
  the associations a concern adds sit where the concern is included. Across a
  class and its bases they list as `reflect_on_all_associations` does on Rails
  7.0 to 8.1: the outermost base's first, each where it last ran. A child's
  association replaces a base's of the same name whatever the macro, and one a
  base's class method declares wins over the class's own, at the place the class
  calls that method, when the class calls it after declaring its own.
- **A file that declares a module as `X = Module.new do ... end` is named for
  that module, as the `module X` form is.** An acronym the app registers names
  it, and such a file under app/controllers or app/serializers is read as a
  mixin, not as a controller or serializer class. (#514)
- **`rails_dependency_graph` gives a polymorphic belongs_to only the models
  whose `as:` association points at its own model.** Two models with `belongs_to
  :record, polymorphic: true` no longer share targets, and the false cycle that
  came from it is gone. An `as:` pointed at an STI subclass or base reaches the
  classes of that family above and below it. A polymorphic `as:` whose class
  cannot be named adds its model to no belongs_to list. (#551)
- **A focused `rails_dependency_graph(model:)` costs about what the whole graph
  does.** It finds the links into each model from one index built once, where it
  used to rescan every model for every node. (#602)
- **`rails_onboard` names a payment model by a whole word of its name.**
  Airplane, Explanation, FloorPlan and Discharge are no longer listed as payment
  models; PaymentPlan, Billing::Invoice, Subscription and Plan still are. (#553)
- **Seeds list only the models the app has.** Plain Ruby classes built in a seed
  file (`Date`, `Time`, `Random`, `Set`, a service object) are no longer
  reported as seeded models; booted, a record class a gem defines, such as
  `ActiveStorage::Blob`, still counts. (#570)
- **`rails_dependency_graph` with `show_sti` shows every level of an STI tree.**
  A grandchild such as `SportsCar < Car < Vehicle` is now drawn under its own
  parent, on both tiers, where before only the base's direct subclasses showed.
- **`rails_generate_test` writes no failing `validate_uniqueness_of` for a
  uniqueness rule with `conditions:`.** A lambda option on a validation read
  from reflection is now kept as `(proc)`, so the generator falls back to its
  plain example, as it does for other options it cannot read.
- **A controller declared beside another in its file gets only its own filters
  and strong params.** The booted tier read skips and filter options from the
  whole file, and both tiers read strong params from it, so one class showed the
  other's; each is now read from its own class body. A booted job in such a file
  also shows its own `queue_as` block source.
- **performance_check keeps a controller's N+1 risks when one of its views
  renders records whose `to_partial_path` is computed.** The scan used to crash
  on that render and drop every risk in the controller, without a word. (#573)
- **performance_check rates an N+1 as preloaded only when a preload call names
  that association at its top level.** A `where(user: ...)`, a `joins(:user)` or
  a nested `includes(comments: :user)` no longer turns a missing
  `includes(:user)` into "no action needed". A preload written without
  parentheses (`includes :user`), in an action or a scope, is read as one.
  (#574)
- **The N+1 scan no longer slows down with actions times views.** It builds its
  template and partial lookups once, so 2,400 actions over 2,700 views take
  about 5s where they took 20s. (#517)
- **performance_check reads every model the app loads, whatever its superclass
  is written as.** A subclass of a second abstract base, an STI child or a class
  under `ActiveRecord::Base` now gets the missing counter_cache, Model.all and
  eager-load checks. (#568)
- **The GraphQL resolver list names only resolver classes.** An app that keeps
  its resolvers in `app/graphql/resolvers` no longer gets a fake `Resolvers`
  entry for the folder. (#588)
- **API versioning lists only `api/v<number>` folders.** A resource namespace
  such as `api/vendors` or `api/videos` is no longer reported as an API version.
  (#569)
- **`get_controllers` action detail lists every private method the action
  calls.** One passed as an argument (`paginate(scope)`) or with a call chained
  on it (`visible_posts.size`) now shows with its source, and a name that only
  appears in a comment no longer does. (#586)
- **A controller is an API controller only when its chain reaches
  `ActionController::API`.** Without booting, a parent named `APIController` or
  `API::BaseController` under `ApplicationController` was read as an API
  controller, so it lost its layout and got JSON tests. It now keeps its layout
  and gets HTML tests. A child of an API-only `ApplicationController` is now
  marked as an API controller. (#539)
- **The security section no longer says CSRF protection is on in an API-only
  app.** When `ApplicationController` inherits `ActionController::API`, which
  leaves out `RequestForgeryProtection`, `csrf` reports it as not included. An
  API app that includes `RequestForgeryProtection` back reports it as enabled
  only when `protect_from_forgery` turns it on, and as off when it never does.
  The answer says CSRF is off when `verify_authenticity_token` does not run,
  names a `skip_before_action :verify_authenticity_token` after protection as
  skipped, and, when ApplicationController cannot load, reads
  `default_protect_from_forgery` and the file's own protect and skip calls.
  (#572)
- **A controller or job file that declares a second controller or job lists both
  without booting.** Each class is read from its own body, so one no longer
  takes the other's actions, filters or queue, an error class nested in a worker
  is not a worker, and a second controller routes by its own name. A class
  declared beside a job is listed only when its own chain reaches a job or
  worker base, and a controller declared in a file named for another routes by
  its own class name, as Rails' `controller_path` does. (#513)
- **Views list the templates of a folder named layouts anywhere but
  app/views/layouts.** An admin/layouts controller and an app checked out under
  a folder named layouts kept no templates, because the check read the path on
  disk. (#575)
- **A layout in a subfolder of app/views/layouts is listed, by its path under
  layouts/.** The views answer and `get_view controller:"layouts"` read only the
  top level, so `layouts/admin/application` and its slots were missing, and a
  nested file of the same name would have merged with the top-level layout.
  get_turbo_map finds the morph meta tag in a layout in a subfolder of
  `layouts/`. (#576)
- **get_view shows the locals each partial is rendered with.** Both `render
  "posts/form", post: @post` and `render partial: "posts/form", locals: { ... }`
  are read, from templates and from other partials, and only from calls that
  name that partial. `rails_get_partial_interface` reads locals by the same
  rule: a call split over lines keeps every key, a nested hash's keys are not
  listed, and `render "x", locals: {...}` is one local named `locals`, as Rails
  passes it. `rails_get_partial_interface` reads `json.partial!` in hash form
  the way jbuilder does (every key beside `partial:`, `as:`, `collection:` and
  `cached:` is a local unless `locals:` is given); a partial rendered with
  `collection:` or `object:` lists the record local Rails gives it (the `as:`
  name or the partial's own, plus `_counter` and `_iteration` for a collection);
  and a bare name Rails finds under `application/` reaches that partial in both
  tools. (#525)
- **get_view returns a view named by path exactly as written.** Inline SVGs and
  repeated class strings were rewritten in the text an agent edits from. The
  full layouts listing shows each layout as written, and a controller's full
  listing says when it shortened icons and repeated classes. (#511)
- **The generated guide names a partial in app/views/application as
  `application/<name>`.** It printed a `shared/` path that does not exist.
  (#536)
- **get_turbo_map reads a parenthesized `turbo_frame_tag(:comments)` or
  `turbo_stream_from(:notifications)` call.** The frame id and stream name used
  to come out as `(dynamic)`, and the map warned about a stream that does not
  exist. Only `turbo_stream_from` itself counts, so `my_turbo_stream_from` is no
  phantom subscription, and `turbo_stream_from (:a), :b` lists both streams.
  (#577)
- **rails_get_stimulus writes the value and class attributes Stimulus reads for
  names with an acronym or a digit.** `apiURL` is `data-x-api-u-r-l-value` and
  `step2Count` is `data-x-step2-count-value`, from Stimulus's own `dasherize`.
  (#560)
- **partial_interface credits a local only with calls made on the local
  itself.** `@user.admin?` and `post.user.avatar` no longer show up as calls on
  a `user` local. (#563)
- **helper_methods counts a view as using a helper only where it calls the
  helper by name.** `@post.subtitle`, the CSS class `icon-edit` and `helper_m10`
  no longer count, and in an ERB view neither do plain markup and strings. A
  framework helper is named only where a view calls it by its own name, so
  `@current_user_id` and `current_user_path` no longer list Devise's
  `current_user`. A HAML or Slim view is read the way haml and slim parse it, so
  a tag such as `%title`, page text such as `follow @shop`, and comments name no
  helper and no ivar. Attribute lists, object refs, continued lines, `:ruby`
  filters and `#{}` in text still count, and a quote inside `#{...}` no longer
  hides the Ruby after it. Ruby strings in a view are read the way Ruby reads
  them, so `"by #@author"` counts `@author` and an escaped `"\#{@x}"` counts
  nothing. (#562)
- **helper_methods `detail:"full"` takes time in step with the views' total size
  instead of its square.** On 2,000 views (16 MB) it runs about three times
  faster. Each view is read once, and files no longer join into one name across
  their boundary. (#596)
- **component_catalog lists a prop's allowed values when its constant table ends
  in `.freeze`.** (#581)
- **view and context schema hints no longer warn about a missing model for an
  ivar that holds no model.** `@stats` and `@chart_data` used to warn about
  `Stat` and `ChartDatum` models that never existed. (#580)
- **`rails_security_scan` and `rails_validate` read `./app/x.rb` (and
  `././app/x.rb`) as `app/x.rb` and a folder name as that folder only.** A `./`
  path used to be reported clean and `app/controllers/admin` picked up
  `admin_controller.rb`. (#522)
- **`rails_review_changes` shows a file's staged and unstaged changes together,
  as `git diff HEAD` does.** A staged validation removal is still reported after
  a later edit to the same file. (#523)
- **`rails_review_changes` shows a namespaced controller's own routes and names
  a namespaced model with its namespace.**
  `app/controllers/admin/posts_controller.rb` no longer gets the top-level
  `PostsController`'s routes. (#557)
- **`rails_review_changes` counts a foreign key as indexed only by an
  `add_index` on its own table that leads with it, or with its polymorphic
  `[type, id]` pair.** An index on another table or column, or one that names
  the key only in its `where:`, no longer hides a missing index, and one
  `index: false` flags only its own reference. (#558)
- **`rails_review_changes` warns when a change removes a `validates_presence_of`
  line or any other `validates_*` macro.** A line rewritten as `validates :name,
  ...` still reads as kept. A method named `validate_email` is no longer read as
  a validation. (#559)
- **`rails_validate` asks for no migration for a validated attribute the model
  defines as a method, and finds a callback method a parent class defines on the
  static tier.** A parent outside the app's files is no longer reported as
  missing the method. (#509)
- **`rails_validate` warns about `Model.all` in the controller
  `rails_performance_check` found it in.** It matches the full path, so
  `admin/posts_controller.rb` does not take `posts_controller.rb`'s finding.
  (#594)
- **`rails_get_edit_context` takes the method that actually holds the match.** A
  line below a method that already ended keeps its window and names only the
  class, and an endless method no longer takes in the next one. (#524)
- **`rails_validate` checks the instance variables of views under a folder named
  `layouts`, such as `app/views/admin/layouts/`.** Only `app/views/layouts/` is
  skipped, since that is where the app's layouts are.
- **`rails_get_test_info` with `detail: "full"` lists each factory's attributes
  and traits.** It looked for the file under a doubled path, so it never found
  one and printed only the factory names. Each factory file's traits stay under
  its own path, so two files named `users.rb` in different folders no longer
  lose one's traits; the JSON context's `factory_traits` are keyed by that path,
  as `factory_names` already were. Each factory's attributes are read as
  FactoryBot declares them, `do ... end` blocks, `association`, `sequence` and
  bare names included, with transient ones marked, callbacks left out, and each
  trait's and child factory's attributes listed under it. (#561)
- **`rails_generate_test` and `rails_get_test_info` no longer give
  `UsersController` the spec of `UserController`.** The app's learned test
  layout tried the singular name for controllers too. (#555)
- **`rails_generate_test` writes a Minitest file that parses when a model
  declares an association with a computed name.** That association is left out,
  as the RSpec output already did. (#554)
- **`rails_generate_test` writes a Minitest `ORDER BY` assert only for a scope
  that sorts.** A scope that joins `orders` or filters a `bordered` column no
  longer gets a test that fails on its first run. (#556)
- **`rails_generate_test` writes shoulda matchers that pass for an optional
  `belongs_to`, a scoped or case-insensitive uniqueness, and an enum with
  explicit values, string values, a prefix, or `scopes: false` or
  `instance_methods: false`.** Each matcher now carries the qualifier the
  declaration needs. Where an option can't be read or told to the matcher, it
  falls back to the plain example: a reflection check for the association, the
  validation's kind for the uniqueness, the values for the enum. The hash form
  (`enum status: {...}, _instance_methods: false`) reads that key as the option,
  not as a second enum, and on Rails 7.0, whose enum ignores
  `instance_methods:`, the enum keeps its value methods. (#510)
- **`rails_analyze_feature` lists a service's or job's ENV names only when its
  path under `app/services` or `app/jobs` holds the feature word.** A folder
  above the app (`Users`, the app's own name) matched every file. (#549)
- **`rails_analyze_feature` says a model, controller, job or service has no test
  unless a test is named for it or describes it.** Before, any test whose path
  merely contained the name hid the gap, such as `postmark_event_spec.rb` for
  Post or `user_mailer_spec.rb` for User. `rails_review_changes` reads the same
  rule, so a controller has no test changes unless a changed test is named for
  it or describes it, and the `posts_routing_spec.rb` and
  `posts_request_spec.rb` rspec-rails writes count for `PostsController`. Those
  names count only in a controller test folder, and a controller's name is never
  singularized, so `spec/models/post_spec.rb` is no test of `PostsController`
  and `user_controller_spec.rb` none of `UsersController`. A test under a
  namespace folder covers only the subject in that namespace:
  `spec/controllers/admin/posts_controller_spec.rb` no longer counts for a
  top-level `PostsController`. A model spec named `widget_model_spec.rb` counts
  for `Widget`, the suffix `rails_get_test_info` already looks up. The tests an
  in-repo engine or pack keeps in its own `spec/` or `test/` count for that
  component's classes only. A test filed anywhere else counts when any of its
  example groups (`describe`, `context`, `feature`, nested or not) names the
  subject's declared constant, resolved from the modules around it as Ruby
  resolves it, or its minitest class does without `Test`, so
  `spec/jobs/sweep_spec.rb` describing `Jobs::Sweep` covers
  `app/jobs/scheduled/sweep.rb`. A test filed under a subject's name counts
  unless its top-level example groups or test class describe another class the
  app declares, and a controller test outside `controllers/` and `functional/`
  (request, routing, integration, system), or a minitest
  `ActionDispatch::IntegrationTest` anywhere, counts for the controller it is
  filed as whatever it describes, since it reaches that controller through the
  routes. (#552)
- **`rails_get_context` with `feature:` adds the schema of only the models its
  feature word names as whole words.** `post` no longer brings in
  `PostmarkEvent` or controllers that merely start with the word. (#550)
- **Running the install again keeps an `ai_tools`, `tool_mode` or
  `context_files` line it does not rewrite, and says so.** An array spread over
  several lines got its first line replaced and the initializer stopped parsing.
  (#504)
- **Context files, MCP configs and the selection record write through a symlink
  to the file it names, and keep that file's mode.** A link that leads out of
  the app, or nowhere, is left as it is and reported. Before, the write replaced
  the link with a copy and reset the mode. A write into a directory a symlink
  carries out of the app is refused too. Removing the gem's MCP entry through a
  symlinked config takes it out of the file the link names and keeps the link,
  and nothing a symlink carries out of the app is deleted. A fetched guide in
  `rails_search_docs` is still answered when `tmp/` is a symlink out of the app;
  it is not cached there, and the answer names no path. Uninstall and the
  dropped-tool cleanup take the gem's block out of a root file that is a symlink
  into the app (CLAUDE.md -> AGENTS.md), and a context file under a folder
  symlink that leads nowhere is reported as left instead of stopping the run.
  (#505)
- **Removing the Codex entry leaves the rest of `.codex/config.toml` as it
  was.** Blank lines inside a `"""` or `'''` string were squeezed, which changed
  the value Codex reads. Your blank lines around the removed table are kept;
  only the one the cut leaves is dropped. (#519)
- **A context run keeps an MCP entry whose command the gem did not write, such
  as SETUP.md's Docker entry, and says so.** When it rewrites its own entry it
  merges into it, so keys and env vars it never writes (`cwd`,
  `startup_timeout_sec`, `RAILS_ENV`) stay, and so do comments in the gem's
  Codex table and its env table. A Codex env var set as a dotted key in the
  gem's table survives, and a workspace write keeps a bare `rails-ai-context`
  entry that starts the server through Docker, naming it in its note. A Codex
  env var whose name needs quotes keeps them, and a line you typed in the gem's
  env table stays. (#506)
- **`.claude/rules/rails-models.md` lists the first 30 models and counts the
  rest**, as the other models rules do. On a large app it grew to about 190 KB
  and loaded on every model edit. (#530)
- **`database_stats` and the runtime table sizes leave out `schema_migrations`
  and `ar_internal_metadata` on PostgreSQL and MySQL too.** Every database
  family now applies the schema's own rule, including the app's table prefix and
  suffix, so the counts name only the tables the schema lists.
- **A static run of an app with no `config/routes.rb` answers no routes, as the
  booted tier does.** Doctor no longer lists `routes` as a failing introspector
  there, and the routes section says there was no route file to parse.
- **`facts` lists the tables of every database in `database.yml`.** A second
  database's tables were missing from the list and the count. Each one now reads
  `- dogs (animals; 2 cols, 0 indexes, 0 FKs)`. (#527)
- **The `facts` title reads `Rails App` for an app whose Application class has
  no module.** It used to read `#  - Schema Facts`. (#604)
- **`rails 'ai:tool[NAME]'` accepts a trailing `JSON=1` or `RAILS_ENV=test`, the
  form `docs/GUIDE.md` shows.** The task passed them to the tool as params, so
  it failed. (#534)
- **`session_context` status keeps one row per call when a param holds `|` or a
  line break.** (#600)
- **`tool search_code --pattern -h` searches for `-h`.** `-h` and `-j` right
  after a flag that takes a value are read as that value. After a boolean flag
  they are still help and JSON. `tool NAME --json -h` prints the tool's help
  without booting the app. (#535)
- **`tool --json` and `JSON=1` answer every refusal with the envelope on stdout,
  at exit 1.** An unknown tool, unknown param, missing value or failed boot
  printed nothing on stdout. Now `"error": true` carries the message, "did you
  mean" included. A call whose `-j` is left for the tool answers a failed boot
  with the envelope too. A run that stops before the tool starts says "The tool
  did not run: rails-ai-context stopped before it could. stderr says why." from
  the binary and from `rails 'ai:tool[NAME]'` alike. (#590)
- **The standalone server's bind warning describes its own Host check on every
  mcp SDK.** Below mcp 0.23 it said every tool answers anyone, but the server
  refuses a non-loopback Host there too. (#599)
- **A cached answer goes stale when a root file a reader reads changes, and when
  a file is renamed.** The fingerprint now covers the Dockerfile, Procfile,
  compose, CI and deploy configs, `.env` examples, JS lockfiles, framework and
  bundler configs, the manifests in a declared `frontend_paths` folder (inside
  the app or outside it) and in the JS workspace root above the app, Ruby
  version files, `bin/` scripts and config `.yaml`, each taken from the list its
  reader reads, and hashes each file's path with its mtime. `watch` and live
  reload also watch `bin/`, `.github/workflows` and the other folders those
  files sit in. A `.github/workflows` folder that is itself a symlink is never
  walked or watched. (#515)
- **An app whose folder path has brackets, braces, a star or a question mark
  gets the same answers as one under a plain folder.** The fingerprint walk,
  doctor and every introspector globbed with the app root inside the pattern, so
  `/Users/me/work [old]/shop` found no models, jobs, helpers, rake tasks, packs,
  locales, environments, credentials, mailer previews, migrations or test files,
  and watch and live reload never saw a change. Every glob now matches below the
  root and reads the root as a path; patterns the app configures still glob as
  before. (#532)
- **`watch --no-boot` picks up a folder added under `app/` while it runs.** Each
  rewrite drops the cached folder lists, as a server does, so the new folder's
  models reach the context files. (#533)
- **The env section names a service on a `.co.uk`, `.com.au`, `.co.nz` or
  `.or.jp` host by its own label.** Such services were shown as "Co" or "Com",
  and two in one file merged into one row. (#566)
- **A resource read answers from the shared context the tools read.** Each read
  ran a full introspection outside the shared cache; it now costs what a tool
  call costs, and concurrent reads introspect once. (#516)
- **Percentages print the exact share.** 29 of 100 i18n keys showed 28.9%
  because the floor ran on a float a hair under 29; the math is now exact.
  (#591)
- **Gemfile groups match Bundler.** A gem's `groups:` option is read, and
  `group:` inside a `group` block adds to the block's groups instead of
  replacing them. (#582)
- **The context file's env section lists every name rails_get_config lists.**
  Lowercase, one-letter and underscore-first ENV names are no longer dropped.
  (#567)
- **A lambda in `config.log_tags` reads as computed at request time.** The
  active_support and observability sections no longer print a Proc address and
  an absolute path that change on every boot. (#584)
- **The frontend framework label keeps a version range as written.** `^18.2.0 ||
  ^19.0.0` read as "React 18.2.019.0.0"; a single requirement still loses its
  leading operator. (#564)
- **The credentials section lists key names under the file Rails read.** With
  `config/credentials/<env>.yml.enc` present, its keys are no longer shown under
  `config/credentials.yml.enc`, and `master_key_source` names the key Rails
  uses, or `missing`; a static run picks that key by the locked Rails version's
  rule. A credentials file that is a symlink counts as the file it stands in
  for. Credentials at a custom `config.credentials.content_path` get their own
  `custom` entry with the key names, and a path outside the app root shows as
  `(outside the app root)`. (#565)
- **A static run reports the credentials files it can see.** The `default` entry
  no longer comes back as `error: "inspection failed"` without a boot. It lists
  the file and key-file presence, and no key names, since nothing is decrypted
  without a boot.
- **A static run reports `require_master_key` as the app sets it.** Without a boot
  the credentials section said `false` whatever the config said; it now reads a
  literal `config.require_master_key = true/false` from `config/application.rb`,
  the environment file or an initializer, following a `require_relative` into
  `config/` the way Ruby runs it, and answers Rails' default, `false`, when none
  of them sets it. A value it cannot read (an expression, a condition, a `load`
  or a required file outside `config/`) reports as unavailable. Only a call, or a
  send that names the setting, counts as a mention, so the name in a string or
  after `__END__` leaves the answer at Rails' default.
- **`rails_analyze_feature` names each related model the class Rails would
  load.** In the static tier a through association reads its class from its
  source, and a singular association keeps its name singular, so
  `belongs_to :preferences` is `Preferences` and
  `has_many :followers, through: :subscriptions, source: :user` is `User`. The
  dependency graph, the N+1 scan, the turbo map and the foreign key index check
  use the same rule, and rendered records read a through association's class off
  its source on the hop's model, wherever an autoload root keeps that model, a
  pack or an engine included. The receiver a view renders through counts as a
  model only when the model directories hold its file, so `render @cart.items`
  with a `Cart` service still renders items. A hop or source counts when the
  model's file, its included concerns or its parent models declare it, with its
  `class_name`, a parent being read by the constant its superclass names; one
  the app's source does not declare names no model. A `class_name` wins over
  `source_type`, as Rails reads it, here and in the dependency graph. A
  polymorphic `belongs_to` names no related model there, in the N+1 scan or in
  the turbo map, since Rails reads its class from each row; the dependency graph
  still draws it as a polymorphic interface.
- **A rendered record whose model constant only a Zeitwerk `inflect` override
  spells keeps its parent's associations and its own `to_partial_path`.**
  `render @html_page.links`, a through association across such a model and
  `render @html_pages` name the partial Rails renders, in the view,
  partial-interface and N+1 answers.
- **A view's "renders:" list names the partial Rails renders for a bare
  `render @records`.** It reads the model's own `to_partial_path` and the view's
  controller namespace, the way partial_interface does, so `render @comments` in
  an admin view lists `admin/comments/comment`, and a has_many with a
  `class_name` lists that class's partial. It used to list the plural model
  name. The records' model comes from the names the view writes
  (`@post.comments`, `@comments`), read from the model directories only, so a
  service or presenter under the view's namespace is never taken for the
  records. A lone name with no model file falls back to its default partial,
  prefixed with the controller namespace, when that partial exists in any view
  root; otherwise a local keeps its name and an ivar names none, since Rails
  never looks a partial up by the ivar's name. A form helper's block parameter,
  whatever it is called and in a `do` or a brace block, renders the partial its
  builder's `to_partial_path` names (`form` for FormBuilder), and a builder's
  own `fields` and `fields_for` keep its builder class, as
  `FormBuilder#fields_for` passes it on, while a builder handed to a partial
  as a local reads as FormBuilder's and a local assigned a builder reads as that
  builder. Which locals a template binds is read from its Ruby the way Ruby
  binds them, so a `<script>`, an HTML or Slim/HAML attribute or a string under
  the same name never turns a builder's `fields` block into a record's, nor, in
  ERB and Phlex, another block's parameter; the builder is read only off a real
  helper call and the block that helper takes, so prose naming fields, a
  `fields:` key, a `%i[fields]` symbol before a loop, a record's own `fields`
  called on an ivar, a constant, a chain or a local the view assigns or a plain
  block binds (`post = Post.new`, `[Post.new].each do |post|`), or iterated
  (`@post.fields(:visible).each do |field|`), or a brace block inside the
  helper's arguments changes nothing. This holds in the "renders:" list and in
  partial_interface, which reads builders from the same comment-stripped markup
  as the view scan and finds a bare `render form` at the form partial beside the
  view, as get_view does.
- **partial_interface finds a record's default partial kept in another view
  root.** It reads the same partials set the view scan reads, built once a call,
  so a partial in a root added with `config.paths["app/views"] <<` is credited
  to the views that render it.
- **performance_check follows the partial Rails renders for `render @records` in
  a namespaced controller.** The controller's namespace prefixes the record's
  partial whether or not that file exists, and
  `prefix_partial_path_with_controller_namespace = false` turns the prefix off,
  the rule views and partial_interface use.
- **get_concern finds a concern nested in its namespace's file.**
  `module Shop; module Tagging; extend ActiveSupport::Concern` kept in `shop.rb`
  is looked up as `Shop::Tagging`, as Zeitwerk loads it with `Shop`, and the
  concern listing and rails_get_active_support name it instead of the namespace
  that only holds it. Each concern a file holds is read from its own module:
  rails_get_concern and rails_get_active_support read its macros, callbacks and
  `included` blocks from its own body, leaving out the modules it nests, so a
  concern no longer shows a nested concern's associations or counts its
  `included` block, and rails_get_concern with a namespace's name answers not
  found and suggests the concerns it holds. A file whose module holds only
  constant writes and modules is a namespace too,
  `Error = Class.new(StandardError)` included, a concern defined beside a file's
  class is listed and answered by name while the class is not, and a module
  nested in a concern is listed only when it extends ActiveSupport::Concern
  itself, whether it is written as a module, with `self::` or with an assigning
  `||=`. A not-found answer from any tool suggests the nearest spellings and a
  namespace's members together, five at most.
- **A concern's associations, filters, devise modules, actions and strong params
  leave out the modules it nests, a `Module.new` one included, unless the
  concern includes or prepends that module itself.** Ruby runs a nested module's
  body for that module alone, so the model and controller tools no longer credit
  a nested concern's `included` block or macros to the outer concern's
  includers. A module the concern includes or prepends is the constant Ruby's
  lookup reaches first, for every tool that reads it (associations, callbacks,
  validations, scopes, filters, layouts, actions, devise modules and strong
  params): one declared in the file that names it, or nested in its outer
  constant's file, comes before a top-level module of the same name, unless that
  file declares it below an include that runs as the file loads. A top-level
  module the concern includes is followed too, through three levels of
  includes, for its actions, devise modules and strong params.
- **A class's own include finds a module nested in one it included earlier.**
  After `include Holdy`, a later `include Taggable` in the class body reads
  `Holdy::Taggable` before the top-level `Taggable`, as Ruby looks constants up
  through the class's ancestors, and a module it prepended comes before the ones
  it includes after it. A mixin written from the top level (`include ::Taggable`)
  reads the top-level module only, in the class body, a concern's `included`
  block and a hook's `base.include`. A module only the superclass includes is
  not read this way yet.
- **Static routes draw a block over a literal list once per element, as Rails
  runs it.** `%w[groups g].each do |root_path|` listed one set of routes under
  `/[INFERRED]/...`. It now lists `/groups/...` and `/g/...`, each with the name
  Rails gives it, and a name an earlier pass took stays unnamed. A route inside
  a block over a list the source does not spell out counts as a construct the
  static tier could not expand. A `draw` inside the block follows each element's
  file, and a bound element reads as a literal in `only:` and `except:`. A
  concern defined in the block keeps its element wherever it is applied, and a
  block that assigns or changes its own variable is drawn once with that
  variable unknown, so its routes count as dynamic constructs; a call in it to a
  method the routes file defines counts too, so the table never reads as
  complete. The same goes for a block that hands its string to a pattern match
  (`x => y`) or an attribute setter. Inside a block Ruby runs more than once
  that the static tier does not unroll, such as `2.times`, `LOC.each_key` or an
  `each` over a list it cannot read, every routing call and every call to a
  method the routes file defines counts as such a construct, since Rails draws
  them once per pass, while a mount or a verb route to a Rack app in such a
  block is listed once as a mounted app; a `tap`, `then` or `yield_self` block
  still draws in place, the calls it makes on the mapper it takes as its
  parameter (`tap { |m| m.get "x" }`, an optional `|m = 1|` too) included, and
  so does a `tap` or `yield_self` with no receiver. A list of symbols, or of
  strings under `# frozen_string_literal: true`, cannot be changed, so its block
  is unrolled unless it assigns the variable.
- **A static route to an app a constant holds is drawn where Rails draws it.**
  `mount APPS[:admin] => "/admin"` and `mount HANDLERS[:x], at: "/x"` are listed
  at their path with an inferred app, where they were named `APPS.[]` and
  `HANDLERS.[]`. A verb route to such a value, such as
  `get "y", to: HANDLERS[:x]` or `get "y" => HANDLERS[:x]`, counts as a
  construct the static tier could not expand: it was listed as a mounted app
  named `HANDLERS.[]`, so the table showed one route fewer than Rails draws. A
  verb route to a constant the routes file assigns once, at its top level,
  inside a module, through a path such as `Cfg::HOME =` or with `||=`, reads it
  as Ruby looks the reference up, through Module.nesting where it is read and
  then the top level: with `TO = "posts#index"`, `get "a", to: TO` is a route to
  posts#index, `ALIAS = HealthCheck` names the app HealthCheck, and a lambda
  counts as a construct the static tier could not expand. An app the file builds
  with `.new` is named as booted Rails names it: an instance
  (`Rack::Builder.new { ... }`, `HealthCheck.new`, `AL.new` with
  `AL = HealthCheck`) by its class, a `Class.new` by its constant. A constant
  holding any other call reads as that call written in place: a verb route to
  `"posts#index".freeze` or `ENV.fetch(...)` counts as a construct the static
  tier could not expand, a mount of `HealthCheck.app(1)` held in a constant is
  named `HealthCheck.app`, one of `APPS[:a]` is listed with an `[INFERRED]` app,
  and one of a call with a block (`Rack::Builder.app do`) counts as not
  expanded. A verb route to a bare all-caps constant the file does not assign,
  or assigns more than once, is no longer listed as a mounted app.
- **A static route option given as a constant is no longer read as the
  constant's name.** A `controller:`, `action:`, `as:`, `param:` or
  `shallow_prefix:` given as a constant is marked inferred, in the names of the
  shallow routes under it too. A scope, namespace, resource or route whose path,
  module, verbs, `shallow:` or `on:` come from a constant, such as
  `scope path: PREFIX`, `namespace :api, module: MOD`, `match "x", via: VERBS`
  or `get :preview, on: ON`, or from a computed prefix (`scope PREFIX do`),
  counts as a construct the static tier could not expand.
- **A static verb route to a redirect, a held value or a Rack app takes the name
  Rails gives it.** So does a mount, so a later `get "health_check"` after
  `mount HealthCheck` is unnamed: an engine takes the railtie name its file
  gives it (an isolated engine its namespace's), a constant ending in `Engine`
  whose file is not in the app takes none, a bare `mount UI` inside the
  `module Admin` that declares it is named Admin::UI and takes admin_ui, and
  `as: nil` leaves a mount unnamed on Rails 8.1, and when no Rails version is
  known, and named before 8.1. The route drawn at the same path or name after it
  is unnamed, as it is live, where it used to take the name.
- **A resource's own `shallow_path:` and `shallow_prefix:` place and name its
  shallow routes and its children's, as the scope Rails draws it in does.**
  `resources :posts, shallow_path: "sp"` with a shallow child lists `/sp/c/:id`,
  where it listed `/c/:id`.
- **A mount inside `scope nil` keeps its path.** `scope nil` adds no path
  segment, as Rails reads it.
- **A Rack app mounted or matched inside `resources`, `member` or `collection`
  is listed at the path Rails attaches it, such as `/posts/:post_id/hc`.** It
  was listed at the bare `at:` path. One inside a resource the static walk
  cannot read, or a block in a resource that does not draw in place, has no
  known path.
- **A Rack app in a routing concern, a routes-file method, a literal list's
  loop or a `resources :a, :b` block is listed at each place Rails draws it,
  with that place's path.** A concern's app is listed at each `concerns` call
  and `concerns:` option (`/adm/hc` under `namespace :adm`, `/posts/:post_id/hc`
  on a resource), with the conditions around that call, then those the concern
  or method is defined under, then its own. A concern or method defined in each
  arm of an `if`/`else` or `case` is drawn at the site once per arm, under that
  arm's condition; a later definition replaces an earlier one when every branch
  it is written under is one the earlier one is written under (a branch counts
  by its text, so a second `if ENV["A"]` block is the same branch), and an
  earlier one that a later definition under one `if`/`unless` may replace
  carries the opposite of that branch. Each arm names its routes from the names
  taken before the site, and a later route finds a name taken if either arm
  took it. A loop's `at:`, path, scope or
  `as:` is read through the variable it binds. A concern the file never applies,
  applies only in a file another `draw` reads, or redefines before any
  `concerns` call still lists its apps once with no path, and a method called
  with arguments lists them once where it is written. A constant a replayed body
  writes counts as one write.
- **A route in a routing concern or routes-file method defined under
  `if`/`unless`/`case` carries that condition, and a concern defined in each arm
  draws each arm's routes.** Only the last arm's routes were listed, with no
  condition.
- **A mount path written as a symbol is the path Rails draws.**
  `mount App, at: :hc`, `mount App => :hc` and `get :metrics, to: App` list
  `/hc` and `/metrics`, where they listed no path. A symbol naming a canonical
  action inside a member, collection or singular resource scope, or with `on:`,
  sits at the scope's own path (`get :index, to: App` in a collection is
  `/posts`), as a verb route's symbol does; a string keeps its segment.
- **The booted tier names a module mounted as a Rack app by the module's name,
  as `rails routes` prints it.** It printed `Module`.
- **A replayed column of a native type name reads the way the adapter reads it
  back.** On PostgreSQL, `t.column :ratio, :real` is a float of limit 24 on
  Rails 7.2.2 and later, and an array spelling such as `text[]` stays an array
  of its element type. A MySQL `double`, `real` or `float8` is a float of limit
  53, and MySQL's `serial` is a not null unsigned bigint, as a key or a column,
  and the unique index MySQL adds for a serial column is listed under its name,
  or `<name>_2` when that is taken. A `tinyint(1)` is a boolean on MySQL and an
  integer of limit 1 on SQLite. An `int2` is an integer of limit 2, a
  `varchar(40)` a string of limit 40, and a `bool` a boolean, as Rails' dump
  writes them. A MySQL table an `execute` creates reads with MySQL's rules, and
  an adapter with no family reads with PostgreSQL's.
- **A PostgreSQL serial reads by the same name from schema.rb, structure.sql, a
  replayed migration and the booted tier.** A column whose nextval default names
  its own `<table>_<column>_seq` is a `serial`, or a `bigserial` when it is a
  bigint, as Rails' dump writes it. An integer key `create_table` makes is a
  serial unless a default is given or Migration[5.0] gives it one. A bigserial
  that is the table's whole key reads as the default bigint key, while a
  bigserial column of a composite key stays a bigserial. `change_column` keeps a
  serial a serial whatever the new type, until a new default replaces the
  sequence, and keeps a key with no sequence of its own
  (`id: :bigint, default: nil`, a `Migration[5.0]` key, an `execute`'s
  `bigint PRIMARY KEY`) an integer. A key `create_table` declares `serial` or
  `smallserial` stays a serial through `change_column`. Once a serial's sequence
  no longer follows its name (after `rename_column`, after `rename_table` for
  any column but the key, after `change_column_default`, or in a
  `CREATE TABLE AS` copy) it reads as the integer the dump writes, with the old
  sequence as its default where one stays. A serial renamed away and back is a
  serial again, as the dump reads a serial by the names it has at the end, and a
  serial that `change_column` retypes once its sequence no longer follows its
  names keeps the new type. A new serial whose `<table>_<column>_seq` a table,
  an index or a renamed-away serial already holds gets the `_seq1` (or the next
  free) sequence PostgreSQL picks, and every path reads a numbered `seq` suffix
  as the serial's own. `rename_table` renames the key's sequence only where the
  app's Rails version would: 7.1 to 8.1 cut the table name to fit PostgreSQL's
  63 bytes, while 7.0 does not and PostgreSQL cuts the result. A nextval of any
  other sequence stays the column's default, and an INHERITS child, from
  structure.sql or a replayed `execute`, gets its parent's columns that way, the
  default bigint key's nextval included.
- **A replayed PostgreSQL child table follows the parent it INHERITS.** A
  parent's `change_column`, `change_column_default` or `change_column_null` runs
  on each child's column as PostgreSQL applies it, even where the parent already
  had that value; a column the parent adds or renames changes in the child too,
  one the parent drops goes unless the child declares it, and a renamed sequence
  shows in the child's default. A child that declares one of its parent's
  columns NOT NULL keeps it NOT NULL until such a statement on the parent
  reaches it. A `create_table` with `INHERITS (...)` in its options gets its
  parents' columns and keeps a parent it cannot find as unresolved, as an
  executed CREATE TABLE does, and a drop under CASCADE drops the tables that
  inherit from it and the foreign keys to it.
- **A replayed MySQL column is unsigned where the statement that makes it says
  so.** A key, a column, a reference or an `unsigned_integer` keeps it, and
  `change_column` drops it unless the call gives it again, as Rails rebuilds the
  column from the call's options.
- **A replayed MySQL or MariaDB auto-increment column, a serial among them,
  stays NOT NULL through `change_column_null` and `change_column`, as the server
  keeps it.** `auto_increment: false` releases it.
- **A replayed reference's id column reads its type and sizes as the dump writes
  them.** `type: :unsigned_integer` is an unsigned integer on MySQL, and
  `limit:` reads as the dump writes it, in `create_join_table` too.
- **A key column a migration declares reads as the key `create_table` implies.**
  `t.primary_key` with or without a type, `primary_key: true` and `add_column`
  of a `primary_key` type give a not null key of the declared type, and an
  integer key its own sequence on PostgreSQL.
- **A replayed composite primary key's columns are not null on PostgreSQL and
  MySQL, as those databases make them.** SQLite leaves them nullable.
- **A replayed `timestamp` reads as the datetime the PostgreSQL and SQLite dumps
  write, and stays a timestamp on MySQL.** A time, timestamp or timestamptz
  keeps the precision schema.rb writes on every path: only a datetime's 6 is
  left out, and only MySQL drops a 0. A dump that writes `precision: nil`
  (PostgreSQL's plain timestamp, MySQL's `datetime(0)`) reads with no precision.
- **A replayed `create_table` the migration skips stays skipped.** A temporary
  table named by a string no longer appears in the replayed schema, and
  `if_not_exists: true` on a table that exists no longer adds the block's
  columns to it. An executed `CREATE TABLE IF NOT EXISTS` leaves an existing
  table as it is, and a `create_table ..., force:` replaces the table it names.
- **A replayed PostgreSQL nextval default reads as the dump writes it, and
  follows a key sequence that `rename_table` renames.** One that names the
  column's own sequence is a serial.
- **A replayed column whose default is nil has no default, as the dump writes
  it, and a `change_column_default` or `add_column` with a proc default keeps
  that default.** A reverted `change_column_default` sets its `from:` value. A
  proc default reads as the dump writes it (`-> { "now()" }`), and one whole
  PostgreSQL literal in one, such as `-> { "'y'::character varying" }`, reads as
  Rails decodes it, booleans, arrays and dates through the column's type, while
  any other expression keeps its proc; a bare MySQL literal or number in one
  reads as its value. A replayed SQLite proc default reads as the app's Rails
  reads it back: a quoted or bare literal is its value, and an expression with
  no function is no default. A boolean proc default goes through Rails' boolean
  cast on SQLite and MySQL, PostgreSQL's `TRUE`, `('a')::text` and boolean array
  words read as the server stores them, and a bare MySQL number reads as MySQL
  stores it for the column's type (`2.5` on an integer reads `3`, `007` on a
  string `7`, `1e3` anywhere `1000`, a decimal's rounded to the column's scale
  with no negative zero, `07` on a year `2007` whether create_table or
  change_column_default sets it, and one with a trailing point such as `1.` as
  its value); on a date or time column, for a value MySQL refuses, and for one
  no double holds on a float or double column, it keeps its proc, and the rest
  of the migration file still replays.
- **A UNIQUE that a replayed or hand-written CREATE TABLE declares is the key
  the database makes.** MySQL lists an index named for its first column, and
  PostgreSQL one constraint per column list named `<table>_<columns>_key`, or
  the unique index behind it for a Rails 7.0 app.
- **The migration replay reads Rails' PostgreSQL unique constraints.**
  `t.unique_constraint` in `create_table` and `change_table`,
  `add_unique_constraint` and `remove_unique_constraint` add and drop the
  constraint the dump lists, and `using_index:` takes the index over.
- **A unique constraint's `nulls_not_distinct` shows on every schema path.**
  structure.sql, a replayed migration, schema.rb and the booted connection read
  it as Rails 8.0 and later dump it, Rails 7.1 and 7.2 dumps leave it out, and
  `rails_get_schema` prints it beside the constraint. A structure.sql index
  reads `NULLS NOT DISTINCT` only for Rails 7.1 on, since Rails 7.0 cannot dump
  the option.
- **A replayed decimal reads as the dump writes it.** A precision with no scale
  is scale 0 on every adapter, and a default at scale 0 is whole as Rails casts
  it (`2.5` reads `2`), while MySQL's own `decimal(10,0)` still rounds a default
  the server gets unscaled; any other default reads in the column's scale
  (`"0.0"`). A `numeric` column is a decimal with no sizes, as `type_to_sql`
  writes it, and MySQL's plain `decimal` has precision 10.
- **Array and decimal defaults read as Rails dumps them on every schema path.**
  Each PostgreSQL array element goes through the column's type, with NULL as
  nil, quotes and backslashes decoded and floats as floats, and an `ARRAY[...]`
  default is no longer cut at its first comma. A decimal default is rounded to
  its scale and cut to a whole number at scale 0, so `numeric(5) DEFAULT 2.5`
  reads `2`. A replayed PostgreSQL array default written as a Ruby array or an
  array-literal string reads the same way, so `[1, 2.5]` on a float column reads
  `[1.0, 2.5]` and `"{a,b}"` reads `["a", "b"]`.
- **A PostgreSQL column default that Rails cannot read as a value or a function
  shows as no default, as schema.rb has it.** The structure.sql reader and the
  migration replay showed `ARRAY[...]`, `'a' || 'b'`, `(1 + 1)`, `CURRENT_TIME`
  and similar expressions as `-> { ... }`; they now follow Rails'
  `has_default_function?` and give a proc only for what it accepts.
- **A structure.sql column with a quoted name that is not a plain word is
  read**, PostgreSQL's `?column?` and names with spaces or doubled quotes among
  them, with their `ALTER COLUMN` defaults.
- **A MySQL `CREATE TABLE` in a migration's `execute` or a hand-written
  structure.sql keeps an index written without quotes or a name as an index.**
  `INDEX (a)`, `KEY k (b)` and `FULLTEXT (t)` read as made-up columns. They now
  take the name MySQL gives them, and in a structure.sql a functional key reads
  as Rails' connection reads it.
- **A table a migration's `execute` makes with `CREATE TABLE ... AS SELECT`, or
  `create_table` with `as:`, is read with the columns its database gives it,
  where the replay can trace them.** MySQL keeps their not null and defaults,
  PostgreSQL keeps neither, and SQLite types each column by its affinity. A
  column it cannot trace stays untyped, and a column it cannot name or a query
  it cannot read is counted in the schema note, so such a table never reads as
  complete when it is not. It reads the query's own FROM, outside parentheses
  and quotes, reads past DISTINCT and keeps the column `DISTINCT ON (k)` or
  `DISTINCT(k)` names, and reads each select item with the database's own
  quotes and numbers (dollar-quoted strings, `0x` and `0b` numbers, `x''`
  blobs, a timestamp's precision, interval fields), so it keeps a bare alias
  after any complete expression: a quoted one with every character in it, a
  string one on MySQL and SQLite, a bare PostgreSQL one folded to lower case,
  and a keyword that ends the item (`time w` names `w`). MySQL reads adjacent
  strings as one, named by the first (`'a' 'b'` names `a`), and a number with a
  leading zero reads in base ten. A computed column is named as each database
  names it: on PostgreSQL as its FigureColname does (a function's name, a
  cast's argument or its type, a CASE's ELSE or `case`, a scalar subquery its
  own first column's name, a subquery selecting a star unnamed,
  `IS NORMALIZED` `is_normalized`, `?column?` for an operator or a constant),
  on MySQL and SQLite by its text. A literal column
  is typed as MySQL 8.4's dump types it; MariaDB gives one no default and types
  some integers smaller, which the replay cannot tell apart. MySQL's form
  without AS makes its table, a MySQL column list before the SELECT keeps the
  keys it declares and orders the columns as MySQL does (the declared ones the
  query does not select, then the selected ones), and a query in parentheses
  reads its own columns.
- **A migration's `create_table` or `change_table` block reads its columns,
  indexes and references whatever its parameter is named, `it` and `_1`
  included.** Rails hands the block the table under any name, but the static
  tier read a block's calls only on `t`, so `do |table|` added an empty table. A
  block parameter of any other kind (`reversible do |dir|`,
  `find_each { |t| ... }`) is still not read as the table.
- **A SQLite structure.sql types each column the way Rails' SQLite type map
  reads it.** A `REAL`, `NUM` or other type the map does not match reads with no
  type, as booted Rails reads it, where it read as float or as its own name;
  `number`, `clob`, `point`, `nvarchar`, `jsonb` and `smalldatetime` read as
  decimal, text, integer, string, json and datetime; an uppercase `BIGINT` reads
  as integer, as the dumper writes it; and a column that declares no type is
  listed, not dropped. An `UNSIGNED BIG INT` reads as a plain integer, since
  only MySQL's columns carry an unsigned mark, and a default reads as Rails'
  SQLite adapter reads it: without the parentheses SQLite drops, a boolean's
  `1`, `0`, `'t'` or `'f'` as Rails' boolean type casts it, an empty string as
  no default, and an expression that is no function as no default. A primary key
  declared without NOT NULL allows NULL, as SQLite and booted Rails read it. A
  `DEFAULT TRUE` or `DEFAULT FALSE` reads as the app's Rails dumps it: no
  default before 8.1; on 8.1.0 to 8.1.3 the uppercase words, which a number
  column casts to 0 or 0.0 and a date or time column to none; and on 8.1.4
  either case as a boolean, which a string column dumps as "t" or "f", a float
  or decimal as 1.0 or 0.0, and an integer, a whole decimal or a date or time
  column as no default.
- **A MySQL structure.sql column of a type the reader does not name is typed as
  Rails reads it.** A `point` or `multipoint` column and a `year` read as
  integers, as Rails' MySQL type map matches them, a `bit` reads as binary with
  its limit, and a `geometry` has no type, as booted Rails gives. A bare `bit`
  reads as the `bit(1)` MySQL makes it, limit 1, in a structure.sql, an executed
  CREATE TABLE and a replayed migration, and a MariaDB `uuid` has no type, as
  booted Rails reads it.
- **A migration helper module assigned with `Module.new`, such as
  `MigrationHelpers = Module.new do`, replays the helpers it defines as a
  `module` statement does.** A migration that includes it no longer drops the
  columns those helpers add from the replayed schema.
- **A migration's `self.execute` replays like a bare `execute`, and a migration
  table helper class whose name keeps an underscore, such as `Shop_Items`, names
  its table by its file.**

### Removed

- **An expression index read from `db/schema.rb` no longer carries an
  `expression: true` key.** It now has the same name, columns and uniqueness
  shape as the structure.sql reader and the booted tier give it. (#605)
- **`ActionResolver.own_actions`, `PortablePath.relativize_all` and
  `McpConfigGenerator.sub_table` are gone.** Nothing called them. (#518)
- **`McpController.mcp_transport` and `.reset_transport!` are gone.** They only
  forwarded to `McpEdge`. The bind warning and the Host check now read one
  loopback list. (#603)

## [5.36.9] - 2026-10-23

### Security

- **`rails_read_logs` and `rails_query` hide a value under a plural secret name
  or a list of codes** (#606). A secret word ending a name in its plural (`api_keys`,
  `tokens`, `secrets`, `passwords`, `accessTokens`) named no secret, and
  neither did `recovery_codes`, `backup_codes`, `recoveryCodes` or
  `backupCodes`, so their values came back from a log line, inline or bound,
  and `rails_query` returned such a column. A list or hash logged under a
  secret name is now filtered whole, on one line or spread over lines, where
  only its first element was, and so are a query parameter with a secret word
  anywhere in its bracketed name (`user[password][new]=`) and every value of
  `API_KEYS=a,b`. In a log line a count stays shown (`tokens_used`,
  `token_count`, `prompt_tokens: 12`, `inputTokens: 12`), and so do `keys`,
  `primary_keys` and `cache_keys`; `rails_query` still refuses a column whose
  name holds `token` unless `query_allowed_columns` lists it.

### Added

- **The repository is a Claude Code plugin marketplace.** `claude plugin install
  rails-ai-context --marketplace crisnahine/rails-ai-context --scope project`
  adds the MCP server and gives each session in a Rails app the six rules the
  context files open with (unless the app's own files carry them or its config
  turns them off), and writes no context files or MCP config. It runs the
  installed rails-ai-context, for the `ruby` on `PATH`, Windows included.
  Where it cannot serve (no gem for that Ruby, an older one, a Ruby too old,
  several apps or none) its server still connects, with no tools, and tells
  the session why, naming the Ruby and the folder it ran in, since Claude Code
  skips a plugin server that failed to start in every new session for 15
  minutes. Its command line names no versioned folder, so one
  `allowedMcpServers` entry admits it across updates. See
  [SETUP.md](docs/SETUP.md#as-a-plugin).
- **`doctor` knows the plugin.** It reads Claude Code's settings, install
  registry, `/mcp` toggles and MCP policy per session folder, as Claude Code
  does. Where the plugin serves the app it counts as Claude Code's MCP config;
  where it does not run, `doctor` says why (not installed, a local marketplace
  folder that is gone, turned off in `/mcp`, blocked by the MCP or marketplace
  policy, naming each rule and the file that holds it, or a managed settings
  file Claude Code cannot read) instead of sending you to `init`. A
  `.mcp.json`, user scope or local scope server of the gem's, an HTTP one
  included, that a session would start beside it is a warning naming the
  commands that remove it, since Claude Code would list every tool twice. Where
  Claude Code never ran, as on CI, what the plugin needs is a warning, so a
  STRICT run stays green. Where an organization deploys `managed-mcp.json`,
  which starts its own servers alone, `doctor` judges Claude Code by it; it
  follows a `CLAUDE_CONFIG_DIR` set in the settings' `env` block, and warns
  about one there or in the environment that is not an absolute path, which no
  one can read from outside a session.

### Changed

- **The install writes no Claude Code server where the app's committed settings
  turn the plugin on.** `init`, the install generator and `context` leave
  `.mcp.json` alone there and say why, so doctor's fix to remove an old entry
  lasts; `init` in a folder holding one app does the same where that folder's
  committed settings turn the plugin on, and writes the app's own `.mcp.json`
  for sessions started in the app. Its summary marks the plugin off where it
  does not start for you. Where only your own settings turn the plugin on,
  Claude Code's next step says to turn the `.mcp.json` server off with `/mcp`.
- **The update notice in a plugin's server says to reconnect it.** It named
  `init`, which would add a second server beside the plugin's.
- **`uninstall` names the Claude Code plugin** that runs the installed gem, and
  the commands that turn it off for the app (one per folder whose local
  settings its sessions read) and take it out, before it suggests removing the
  gem.

### Fixed

- **A YAML alias in `.rails-ai-context.yml` no longer stops the app's boot.**
  The loader refused aliases and the error escaped the engine's initializer.
  Aliases now apply, and YAML that will not load warns and keeps the defaults.
  So does a value of the wrong shape, such as a nested list for `ai_tools`, a
  list for `preset` or a mapping for a number, which raised past the
  initializer too, in one short line however many aliases the file nests. A
  number written as text reads as that number: `1e5` had read as 1, a
  `query_timeout` of `010` as 8, and a quoted number failed the tools that
  compare it.
- **`rails-ai-context init` and `context` read an odd config file as the
  loader does** (#520). A file holding a list, not settings, and a `tool_mode`
  that is not a name stopped both with a Ruby error. They now warn and keep the
  default, as the loader does.
- **A number setting from a configure block is checked when it is set.** Text
  such as an ENV lookup, a negative count or a list was stored as given for the
  settings with no writer of their own, and a tool failed on it later. It now
  reads as the number it is written as, and a wrong value raises ArgumentError
  at boot, as `cache_ttl` already did; from the YAML file it warns and keeps
  the default. `live_reload_debounce` likewise takes a finite number of
  seconds, zero or more.
- **A query log tag in a statement's trailing comment is read as a tag.**
  `rails_read_logs` read the comment as SQL, so where the statement named a
  secret column, the first tag's value (`/*application='App'*/`) was
  filtered. A tag is now filtered only when its key names a secret, in the
  `key='value'` and `key:value` forms; MySQL's `/*!` and `/*+` stay SQL.
- **`live_reload: "false"` in `.rails-ai-context.yml` no longer turns live
  reload on.** Any name was taken and meant auto. `true` and `false`, as
  booleans or text, and `auto` now count; anything else warns and keeps auto
  from the file, and raises ArgumentError from a configure block.
- **A Ruby file the app cannot read no longer stops the static tier.** Since
  5.36.8 the static tier reads the security settings an app's Ruby config
  writes, and one file it could not open made every answer an error; no boot
  loads that file either, so it now names no setting.
- **A `BUNDLE_GEMFILE` inherited from another project is named.** The app
  booted against that bundle and failed with a bare LoadError; the warning
  bundle exec already had now covers the variable on its own.
- **A running server survives `gem cleanup`.** The gem loads its files as it
  needs them, so a tool call after its copy was removed raised a LoadError that
  ended the server. A call that needs a file it has not loaded yet now answers
  with an error that says to reconnect the server, or over HTTP to restart the
  process serving it.
- **A boot failure names the Ruby the app pins** when another one runs and the
  failure can come from that, a missing gem or a load error, as when a client
  starts in a monorepo's root that pins its own.
- **No update notice where the app's lockfile names the version running.**
  That lockfile decides the copy that serves the app, so `gem update` changed
  nothing there.
- **A lockfile rewritten within the clock's resolution is read again.** The
  app's bundle was cached by modification time alone, so a second write in the
  same tick kept the first answer.
- **An app whose bundle has its own path runs its own copy.** Where `bundle
  config set path`, a deployment bundle or `BUNDLE_PATH` put the gem under
  the app, the installed copy served it and the app's boot loaded the
  bundle's copy over it, two copies in one process, whichever version the
  bundle locked. The bundle's path is now read as Bundler reads its settings.

## [5.36.8] - 2026-10-23

### Security

- **The static tier keeps the security settings the app's Ruby config writes.**
  No initializer runs without a boot, so on the static tier (`--no-boot`, or a
  boot that failed) a `sensitive_patterns`, `excluded_paths` or `skip_tools`
  value set in a `RailsAiContext.configure` block was dropped, and a file the
  block made sensitive was searched and read. The static tier now reads every
  Ruby file of the app that names the gem, without running it: a file under
  `config/`, and the top level of any other, whole, and a method's body
  elsewhere (a tool's, a helper's) for what it writes, with tests, installed
  gems and generator templates left out. The literal values those files write
  to the three keys are added to the YAML's; a removal is left out, the
  stricter reading. A value it cannot read, such as one built from a constant
  or the environment, a pattern changed in place, or the configuration reached
  through `send`, stops the static tier with an error that names the file and
  line.
- **A sensitive pattern covers its file wherever it sits.**
  `config/database.yml` and the other patterns with a `/` matched only at the
  app root, so an engine's, a pack's or a test/dummy app's copy was read by
  every file tool, and `**/id_rsa` missed an `id_rsa` at the root. A pattern
  now reads the way a `.gitignore` line does: one with a `/` names its file
  below the root too, a leading `/` anchors it at the root, a trailing `/`
  names a folder and everything in it, and `**/` stands for any number of
  folders, none included.
  A file a link brings in is also asked by its name in the app's repository, so
  a link to a pack's `config/` folder cannot hide the `config/` a pattern looks
  for. `doctor`'s gitignore check reads the files below the root the same way.
  A path a caller names that is longer than 4096 bytes, which no file system
  holds, is answered as not found before any pattern reads it.
- **`rails_search_code` reads a path the way the file system does.** A path
  with a `.` segment (`./`, `config/.`) made ripgrep print `./config/...`, and a
  link inside the app to `config/` made it print the link's name, so no
  sensitive pattern matched and a sensitive file's lines came back. The path is
  now cleaned, and one inside the app is searched as the folder it leads to.
- **`rails_search_code` and `rails_review_changes` keep a private key's body
  hidden on every line they show.** A search row is redacted with its whole
  file, but ripgrep searched files over `max_file_size`, which the redaction
  does not read, so each body line of a PEM key in such a file came back on its
  own, unfiltered. ripgrep now skips those files as the Ruby search does, and a
  file named as the path over the limit answers "File too large". A diff hunk
  that opened inside a key showed its body lines the same way; each diff line
  is now redacted with the whole side of the file it comes from, the hunk
  header's line too. The diff is read with the repository's colour, external
  diff and textconv settings off, and a diff over `max_file_size` or a merge
  conflict's combined diff shows no lines. A submodule's change shows as the
  commits it moves between, where `diff.submodule=diff` printed its files'
  lines unredacted. A changed file that is not UTF-8 is read, where the tool
  stopped with an encoding error.
- **`rails_read_logs` filters a secret column's value written inline in a
  statement.** MySQL and MariaDB run no prepared statements, so Active Record
  logs every value inline with backquoted names, and `insert_all` and
  `upsert_all` write their rows inline on every adapter. Password hashes,
  tokens and reset keys came back from INSERT, UPDATE and WHERE lines, from the
  `CAST()` and `LOWER()` a uniqueness validation writes, and from the database
  errors that repeat a row's values. A value compared with a secret column
  (through a JSON path too), listed for it with `IN` or `BETWEEN`, inserted
  under it, or bound to its placeholder is now filtered whatever quotes the
  names and the value carry, and so is a value whose column cannot be told in a
  statement that names a secret column, every value of an `INSERT` with no
  column list, and a secret-named key in JSON a value holds. PostgreSQL's
  failing row is filtered whole, as it names no column, MySQL's duplicate entry
  unless Rails named the index after columns that hold no secret, PostgreSQL's
  duplicate key when the key names a secret, and the statement excerpt a MySQL
  syntax error quotes; a message cut off is filtered to the end of its line. A
  JSON log line's strings are read the same way, a value under a secret's key
  and a JSON logger's binds included.
- **`rails_get_config(section: "env")` hides a DSN or a webhook URL wherever it
  is set.** A Dockerfile `ENV` or `ARG` value, an `.env.example` value and a
  default in code went through the generic redaction only, which reads a URL's
  password but not a key before `@` or a token in the path, so a Sentry DSN or
  a Slack webhook printed in full where the Kamal section hid the same value.
  Those values now read `[FILTERED]` when their shape can carry a secret: a URL
  whose user part is a key or a password, a webhook's address, a token in a
  query, a key-like run of letters and digits, and a `BUNDLE_<HOST>` gem server
  credential. Paths, hosts and local or public URLs still show. An
  `.env.example` value in quotes keeps a `#`, where the part after it printed
  as a comment, and an inline comment is hidden when it holds a secret's shape.
- **`rails_get_view` and `rails_get_partial_interface` match a path as plain
  text.** A missing view's folder and a partial's name were globbed as written,
  so each `{a,b}` group doubled the work for every view file, and one crafted
  path held a server thread for minutes.
- **`rails_query` refuses a `PROCEDURE` clause on MySQL and MariaDB.**
  MariaDB's `SELECT ... PROCEDURE ANALYSE()` returns each column's lowest and
  highest values, lengths and null counts, a secret column's included, under
  names of its own that the result redaction does not read. `SHOW PROCEDURE
  STATUS` still runs.
- **The patterns that find a URL's password, a JWT and an `sk-` key read a
  line in time that grows with its length.** The URL pattern tried a scheme from
  each letter of a run, and the JWT and `sk-` patterns read to a run's end from
  every repeat in it, so a 100 KB log line or env value took 15 to 35 seconds. A
  URL's password is now read from its `://`, after a shell default's `:-` too,
  and a JWT and an `sk-` key are read so that a run of repeats costs its length.

## [5.36.7] - 2026-10-22

### Security

- **`rails_query` reads a dollar-quote tag the way PostgreSQL does, and runs
  one statement at the wire.** The gate read a `$tag$` that followed a
  non-ASCII byte, or whose tag held one, as a string boundary where the server
  read it as part of a name, so text the gate believed was one quoted value was
  several statements to the server, and a crafted statement could run a write.
  The tag grammar now matches the server's: a non-ASCII byte counts as a letter
  in a tag and before one. On top of that, the statement and its plan now run
  over the extended protocol (one statement per message), so even a text that
  slipped past the gate cannot carry a second statement to the server. A generic
  plan's unbound parameter, which only that protocol refuses, falls back to a
  plan that runs nothing.
- **`rails_query` reads `--` on MySQL the way the server does.** MySQL starts a
  `--` comment before any control character, not whitespace alone; the gate
  accepted whitespace only, so a `--` before a control byte hid code from the
  checks that the server still ran, and a secret column could leave under a
  harmless name. The comment rule now ends at a control byte too.
- **`rails_read_logs` filters a secret column's logged bind values.** Active
  Record filters a bind only when `config.filter_parameters` names it, which
  older apps often leave at `[:password]`, so a token or reset key logged in
  full. A `["name", "value"]` bind pair whose name is a secret now has its
  value filtered, alongside the existing name-and-value rules.
- **The standalone HTTP server refuses a non-loopback Host of its own.** It
  binds a loopback address and hands the SDK no allowed hosts, so only a
  loopback Host is its own. mcp 1.x refuses the rest itself; the gemspec floor
  is 0.13, and 0.13 to 0.22 check nothing, so a web page the developer opened
  could reach the endpoint by DNS rebinding. The server now makes that check
  across every supported SDK, as `docs/SECURITY.md` says it does.

## [5.36.6] - 2026-10-22

### Removed

- **The mixin reader no longer reads `prepend_mod_with` and its siblings.**
  An app defines those macros, not Rails, and each app picks its own module
  namespace, while the listener assumed one application's `EE::` and `JH::`.
  A class that calls them now lists only the mixins it writes with `include`,
  `prepend` and `extend`.

### Fixed

- **`rails_migration_advisor` puts an association in the class its table
  belongs to** (#500). Every STI subclass reads its base's table, so the
  `belongs_to` went to whichever subclass sorted first (`CallForEvidence`, not
  `Edition`) and the base and every other subclass had no association. The
  `has_many` on the other end had the same problem: a `users` table owned by
  `Principal` got its subclass `AnonymousUser`. A subclass that sets a table
  of its own still owns that one, and the Strong Migrations `ignored_columns`
  step for `remove_column` names the base too, where it named the subclass
  that shares the table's name. A base that raised while the app was read is
  still the owner: its entry now keeps its file, table and parent, as the
  static tier's now does. A subclass whose file the booted app cannot load
  keeps its parent too, so it is not read as a second owner.
- **`rails_migration_advisor` writes the `class_name` Rails needs to reach the
  class that owns the table** (#502). The `has_many` had none, so
  `has_many :budget_phases` looked for a `BudgetPhase` where `Budget::Phase`
  reads the table. Rails looks a name up in the model's namespace first, so
  `has_many :comments` on `Admin::Post` now says `class_name: "::Comment"`
  where an `Admin::Comment` would shadow it, and a name that already reaches
  its class gets none. The static tier cannot see the app's acronyms, so there
  `ai_match` still names `AIMatch`: a redundant `class_name` runs, and a
  missing one raises.
- **A model file that declares a second model lists both, each with its own
  declarations** (#503). On the static tier the second class was missing, and
  its associations, validations and enums were the first class's:
  `PaymentRefund` beside `Payment` in payment.rb answered "No matches" while
  `Payment` gained a `belongs_to :payment`. Each class now takes its table
  from its own name, an abstract class beside a model no longer drops the
  model, and a model assigned with `Class.new` is listed too. A class that
  shares a file is listed when it reaches a record base through the app's own
  classes; one on a gem's base is not guessed at. A model's own file still
  wins over another file that declares the same class, and what that other
  file adds is not merged in.

  A module nested in the model's file and included by it is read as the
  model's: its scopes and macros were missing, and its associations,
  validations and enums had been counted only because every line of the file
  was. It is named as Ruby reaches it, `Payment::Trackable` where the static
  tier said `Trackable`.

  The booted tier gave each class in the file the validations of all of them.
  A Mongoid document beside another was missing, and the first took its
  fields, associations and validations. `rails_performance_check` counted the
  next class's `has_many` as the first one's. Each now reads its own
  declarations and those of the modules in its file that it includes.
- **Two models whose names differ only in case stay apart.** An app with both
  `Checkin` and `CheckIn` had every association to either drawn to one of them
  in `rails_dependency_graph`, and named that one in `rails_analyze_feature`,
  `rails_get_controllers`, `rails_get_turbo_map`, `rails_validate`,
  `rails_performance_check` and `rails_migration_advisor`. An exact spelling
  now wins over a match that ignores case, even one in a nearer namespace. The
  lookup behind them builds its index of model names once per run, where it
  rebuilt it for every association it resolved.
- **`rails_analyze_feature` finds a model by its class name.** A feature such
  as `AIMatchResult` was downcased into one word, `aimatchresult`, which no
  name's words match, so the answer was "No matches" and then suggested that
  same name. A class name now matches split at its capitals, which
  `AIMatchResult` needs, and also as written, which a name joined by an app
  acronym needs (`Token::ICal` in `token/ical.rb`). A model's test is looked
  for by the name of its own file, which carries the app's inflection, so
  `Token::ICal` no longer reads as untested beside its `ical_token_spec.rb`.
- **`rails_performance_check` names a namespaced model's `Model.all` by its
  qualified name.** `Admin::Post.all` was reported as `Post.all`, and a
  `Post.all` that reaches no model, or reaches a class that is not one, was
  reported too. The constant is now resolved through the controller's
  `Module.nesting`, so a compact `class Admin::PostsController` reaches
  `::Post` where a nested one reaches `Admin::Post`.

## [5.36.5] - 2026-10-19

### Added

- **`rails_get_edit_context` takes a `line`.** It shows `context_lines` either
  side of that line, so a line from a stack trace needs no text to search for.
  `near` is needed only without one.

### Fixed

- **`rails_diagnose` shows the code around the line it was given** (#495). It
  searched for the method name and opened on its first mention, a comment
  included, so the failing line was missing from the code shown in 18 of 30
  real calls on one app. It also reads a setter's name (`title=`) and an index
  call's (`[]`), and names their nil receiver.
- **`rails_migration_advisor` points a foreign key at the key of a table not
  keyed by `id`** (#496): `foreign_key: { primary_key: :bid }`, where
  `foreign_key: true` made PostgreSQL refuse the migration. A table with a
  composite primary key, and a `t.references` table the schema lacks, get no
  foreign key and a line saying why.
- **`rails_migration_advisor` types a reference the way the key it points at
  is typed** (#501). A reference to an `integer` key gets `type: :integer`
  and the key's `limit:` when it has one, and on MySQL one to an `unsigned`
  key gets `unsigned: true`. It wrote Rails' default signed bigint, and MySQL
  and MariaDB refuse a foreign key whose column differs from the key, so the
  migration failed. PostgreSQL, which accepted the bigint, now gets the
  matching type too. A `serial` key gives `integer` and a `smallserial` one
  `smallint`, where the reference used to get a sequence of its own that
  filled it with a made-up owner. SQLite, where every key is an integer,
  still gets no type.
- **`rails_analyze_feature` lists every service, view and spec whose name
  matches** (#497), wherever it sorts. Only the files it reads stop at 500 per
  directory, and the closing note says which directory past them was matched
  by name alone. The test gap list reads the name of every test, so it is no
  longer left out on a suite of more than 500.
- **`conventions` counts the TypeScript, JSX and Vue files of
  `app/javascript`** (#498), and the `.ruby` templates of `app/views`. One
  app's `app/javascript` read 78 files; it holds 922. An edit to one of those
  files, or to a `.jbuilder` or `.builder` view, now refreshes the cached
  answers, as one to a `.js` or `.erb` file did.
- **`rails_migration_advisor`'s Strong Migrations warning for `add_association`
  rewrites the `add_reference` it wrote** (#499). It named the reference as the
  table (`add_foreign_key :listings, :owner`) and added a second key after the
  migration had added one. On PostgreSQL it now gives the reference with
  `disable_ddl_transaction!` and a concurrent index, the key in its own
  `add_foreign_key ... validate: false` (strong_migrations before 2.5.2 flags any
  foreign key inside `add_reference`), then `validate_foreign_key` with
  the real table and column. On MySQL it moves the key to a separate
  migration, as strong_migrations 2.7 and later require; an older locked version,
  which does not check a MySQL key, gets no warning. A reference with no
  foreign key gets only the concurrent index on PostgreSQL and nothing on
  MySQL, and SQLite, which strong_migrations does not check, gets nothing. A
  reference whose column already exists gets no warning, since its migration
  fails first, and an undecided database gets one line when the reference has
  a key.

## [5.36.4] - 2026-10-16

### Added

- **The standalone binary says when a newer release is out.** A copy installed
  with `gem install` stayed at its version until someone thought to update it.
  It now asks rubygems.org for the latest version at most once a day, in a
  detached child process, and keeps the answer under `$XDG_STATE_HOME`
  (`~/.local/state/rails-ai-context/latest`). A command run in a terminal prints
  one line on stderr naming the Ruby to update under and the two commands to
  run. The MCP server adds the line to its instructions and to the end of
  `rails_onboard` for the agent to pass on, or asks for a restart when the new
  version is already installed. `RAILS_AI_CONTEXT_NO_UPDATE_CHECK=1` turns it
  off. It is off in CI, on a prerelease, for an older version run on purpose
  (`_5.30.0_`) and in a copy the app's bundle runs. Nothing is installed for you.

### Fixed

- **The code reads prism 2 the way it reads prism 1.** prism's main branch
  (2.0.0.rc1) parses with the running Ruby's grammar when it is given none,
  replaced `MissingNode` with `ErrorRecoveryNode`, and leaves an unterminated
  heredoc without a closing location. The gem now names the newest grammar
  when it parses and lexes, reads either recovery node, and ends an
  unterminated heredoc at its body. The gemspec still requires prism below 2.0.

## [5.36.3] - 2026-10-15

### Fixed

- **`rails_diagnose` names an instance variable receiver with its `@`, and takes it from the line the error names.**
  `@widget.name` read as `widget`, so the advice named a variable the action does
  not have. The receiver also came from the first call of the method in the file,
  not from the line. A line that does not call the method on a plain name now
  gets no receiver instead of another line's. 5.36.2 and earlier versions had the
  gap.
- **`rails_generate_test` says which sign-in helper names it looked for.** The
  TODO read "this app's tests define no sign-in helper" for a suite that signs in
  through a helper with another name. It now reads "no `sign_in` or `log_in`
  helper in this app's test helpers".
- **A `change_table` migration lists what its block does.** `rails://migrations`
  showed `"actions": []` for a migration that adds columns through
  `change_table`, and `migration_stats` left it out of `total_add_column`. The
  table calls in the block (`t.string`, `t.references`, `t.index`, `t.remove` and
  the others) are read from the AST. A `create_table` block's columns are not
  counted.
- **`rails_search_code` trace says how many sibling methods and internal calls it
  left out.** It listed 10 siblings and 15 internal calls and stopped. The list
  now ends with "_...and N more_".
- **`rails_get_job_pattern` reads sidekiq-scheduler entries from every
  `config/sidekiq*.yml`.** A schedule kept in `config/sidekiq_production.yml`,
  one file per environment, showed no `Schedule`, so a worker that runs every
  night read like dead code. Each file's entry is shown with its file name.
- **`rails_get_config(section:"conventions")` counts the rake tasks of
  `lib/tasks` and the templates of `app/views`.** The directory counts took
  `.rb` files only: `lib/tasks` read 2 files for 67, and `app/views` never
  appeared.
- **`rails_get_test_info` counts only `*_spec.rb` under `spec/` in an RSpec
  suite.** A `*_test.rb` helper in `spec/support` was counted as a test file. A
  Minitest suite still counts both `*_spec.rb` and `*_test.rb`.
- **`rails_migration_advisor` writes a reference and a new table with the key
  type the app uses.** On a schema of `id: :uuid` tables, `add_reference` made a
  bigint column that PostgreSQL refuses to key to a uuid, and `create_table`
  made the one bigint table. `add_reference` and `t.references` take the key type
  of the table they point at (the app's type when the schema lacks that table),
  and `create_table` takes the type most of the app's tables share.
- **`rails_review_changes` matches `files` by whole path or directory.**
  `files: ["Gemfile"]` also returned `Gemfile.lock`. A directory such as
  `app/models` still matches the files under it.
- **`rails_analyze_feature` says which directories it stopped reading.** It reads
  the first 500 files of a directory, and a service, view or test past that was
  missed with no word. The answer now ends with the directories it did not
  finish. The "first 500 scanned" note no longer shows when exactly 500 files were
  read.

## [5.36.2] - 2026-10-15

### Fixed

- **`rails_onboard` and `rails_get_schema` name every database
  `rails_performance_check` names.** A database database.yml configures with no
  dump on disk and no migrations of its own, or with `database_tasks: false` and
  no committed dump, was left out of both. `rails_onboard` now lists it as
  "(tables not read)", and `rails_get_schema` says why: "Its tables are not
  listed: db/extra_schema.rb is not on disk". A replica stays out of all three,
  and so does a database whose dump is the primary's. The schema rules file
  gives the primary no heading of its own when it is the only database with
  tables. For a `schema_dump` the gem cannot follow, the reason now reads
  "`schema_dump` in its database.yml entry names no file to read" on
  `rails_get_schema` and `rails_performance_check`. 5.36.1 and earlier versions
  had the gap.
- **On the static tier a model of the primary database whose table db/schema.rb
  does not declare says so.** `rails_get_model_details`, `rails_onboard` and the
  generated files named the conventional table, `widgets`, with no word that
  db/schema.rb holds no such table, and model details pointed to
  `rails_get_schema` for it. They now answer "`widgets` missing from
  db/schema.rb", and model details leaves out the pointer for a table it says is
  missing. A model whose table or database the static tier cannot be sure of is
  left unjudged: one of another database, one on a connection of its own
  (`establish_connection` in its class or a base), one whose table name a
  computed `table_name`, affix or `pluralize_table_names` shapes, one with a
  concern or base the static tier could not read, a table in another schema, and
  tables read from db/structure.sql or the migrations, since a replay can miss a
  table raw SQL creates. 5.36.1 and earlier versions had the gap.
- **The static tier reads the table name prefix of a module whose name camelize
  does not give.** A module file such as app/models/sdg.rb that declares
  `module SDG` with `table_name_prefix` was keyed as `Sdg`, so `SDG::Goal` got
  the table `goals` where Rails reads `sdg_goals`. The module is now named as it
  declares itself. 5.36.1 and earlier versions had the gap.
- **The static tier builds no table name from an affix it could not read.**
  `ActiveRecord::Base.table_name_prefix = ENV.fetch("P", "")` gave every model a
  table such as `[INFERRED]widgets`. An affix or `pluralize_table_names` the app
  computes is now left out of the guessed name, and a later computed assignment
  hides an earlier literal one, as it does when the app runs. 5.36.1 and earlier
  versions had the gap.
- **`rails_session_context(mark:)` says a tool skip_tools turned off is turned
  off.** It answered "Unknown tool" for a tool the gem has, where a call of the
  tool says it is turned off. Both now give the same answer, by the tool's full
  or short name. 5.36.1 and earlier versions had the gap.

## [5.36.1] - 2026-10-15

### Fixed

- **On PostgreSQL the refusal of a name on the read-only VOLATILE list says the
  list trusts the server's own function or a C function.** 5.36.0 answered "an
  extension's C function", narrower than the rule it applies: any C function of
  that name is trusted, since only a superuser can create one.
- **The docs say which reads of a `rails_query` call run with no time limit.**
  `docs/TOOLS.md` and `docs/SECURITY.md` said every statement a call sends is
  bounded, and the reads of a setting's own value for the settings note, new in
  5.36.0, are not. They wait on no lock. `docs/SECURITY.md` also said `PRAGMA
  query_only` is refused by name: a `PRAGMA` statement is no read, and the
  `pragma_query_only` function is the one refused by name.
- **`docs/TOOLS.md` says when `rails_get_mailers` names where a mailer's actions
  come from.** A mailer with no action of its own names a gem base it reaches
  without passing `ApplicationMailer`, such as `Devise::Mailer`. It names none
  past `ApplicationMailer` and never Rails' own base, on both tiers, as 5.36.0
  does. The page said any gem base was named.

## [5.36.0] - 2026-10-14

### Security

- **On PostgreSQL a name on the read-only VOLATILE list vouches for the server's
  own function and an extension's C function alone.** The list trusted a name in
  any schema, so a VOLATILE function the app defined under one of those names
  ran. While the database holds a VOLATILE function of a listed name in another
  language outside `pg_catalog`, every call of the name is now refused, and the
  refusal says so. 5.35.2 and earlier versions had the gap.
- **On PostgreSQL 18 a set operation over a secret column is refused, as it is
  on older servers.** PostgreSQL 18 plans a set operation over the tables
  themselves, and the plan check that refuses a secret column passed through a
  set operation did not read that shape. A set operation now counts every column
  its inputs hand up as a use of that column. 5.35.2 and earlier versions had
  the gap on PostgreSQL 18.

### Changed

- **On SQLite a call of `changes()`, `total_changes()` or
  `last_insert_rowid()` is refused also where the app has a table of the same
  name.** The counter answers for the connection that runs the statement,
  which is `rails_query`'s own. 5.35.1 and 5.35.2 ran such a call when a table
  carried the counter's name. Read the counter on the app's own connection, in
  `bin/rails runner` or the console.
- **The packaged gem holds only what a user of the gem runs or reads.** That is
  `lib/`, `exe/`, `app/`, `config/`, the README, the changelog, the license,
  `SECURITY.md`, the user docs in `docs/`, and the files those docs link to
  (`CONTRIBUTING.md` and three ADRs), so every link works in the unpacked gem.
  5.35.2 also packed the files that serve the repository alone: `AGENTS.md`,
  `CLAUDE.md`, `CONTEXT.md`, `CODE_OF_CONDUCT.md`, `docs/RELEASING.md`, the
  other ADRs, `docs/agents/`, the docs site config, `.rspec`, `.rubocop.yml`,
  `.ruby-version`, `Rakefile` and `server.json`. A tool that indexes an app's
  bundle could read the two assistant files as instructions about the app.

### Fixed

- **On PostgreSQL a read with `TABLESAMPLE` runs.** The name of the sampling
  method (`BERNOULLI`, `SYSTEM`) was read as a call of a VOLATILE function, and
  the statement was refused. The statement never calls it, so it is no longer
  read as a call. A VOLATILE function called anywhere in the statement, one
  named like a sampling method included, is still refused. 5.35.2 refused the
  read.
- **On PostgreSQL an `EXISTS` inside an `EXISTS` over a table with a secret
  column runs.** The plan puts a Result node over the inner scan, and the plan
  check counted every column of that scan as passed through, so the statement
  was refused with a sentence saying it passed the secret column on. A Result
  node is now read like a join: a column counts only where the Result names
  it. A plain read of a few columns under a condition that holds no column
  (`WHERE EXISTS (...)`) runs for the same reason. 5.35.2 refused them.
- **On PostgreSQL `EXPLAIN (GENERIC_PLAN)` answers the plan.** The plan check
  planned the statement under it without the option, so a statement with `$1` in
  it answered an SQL error. It is now planned with the option, read as the
  server reads it: its last value counts, quoted or not. A server older than
  PostgreSQL 16 has no such option and still answers its error. 5.35.2 answered
  the error.
- **On PostgreSQL the `pg_sequences` view can be read.** It reads each
  sequence's value through `pg_sequence_last_value`, a VOLATILE function that
  writes nothing, and the statement was refused. The function now joins the
  list of read-only VOLATILE functions. `nextval`, `setval`, `currval` and
  `lastval` are still refused. 5.35.2 refused the view.
- **A query leaves a transaction the app opened with a raw `BEGIN` open, with
  its writes.** Active Record does not count such a transaction, so on
  PostgreSQL the query sent its own `BEGIN` and then `ROLLBACK`, which ended
  the app's transaction and threw its writes away; the answer also missed the
  rows the transaction had written. PostgreSQL now reads the server's own
  transaction status and guards inside a savepoint there, under the same
  read-only transaction and statement timeout. On MySQL and MariaDB the answer
  is the refusal an open transaction gets ("MySQL cannot make a transaction
  that is already open read-only"), where 5.35.2 answered the server's error
  1568, and no `BEGIN`, which would commit the app's transaction, is sent. On
  a SQLite file the statement runs on the app's own connection and reads the
  transaction's rows, where 5.35.2 answered from the file without them.
  5.35.2 and every earlier version ended the transaction on PostgreSQL.
- **On PostgreSQL a statement another session cancels is answered as the SQL
  error it is.** A `pg_cancel_backend` from another session raises the same
  error class as the statement timeout, and 5.35.2 answered "Query exceeded <N>
  second timeout". The server's message tells the two apart, so a cancel now
  answers `SQL error: PG::QueryCanceled: ERROR:  canceling statement due to user
  request`. A real timeout keeps its sentence. A server that writes its messages
  in another language still answers a cancel as the timeout.
- **A query that reads a setting `rails_query` sets for each statement says so,
  and gives the session's own value.** `SHOW statement_timeout` answered the
  bound the tool set for the statement (`2s`) with nothing to say it was not the
  session's (`50s`), and so did `transaction_read_only` on PostgreSQL, and the
  statement limit (`max_execution_time` or `max_statement_time`) and
  `lock_wait_timeout` on MySQL and MariaDB, by `@@` (the name backquoted or
  not), by `SHOW VARIABLES` or by MariaDB's
  `information_schema.SESSION_VARIABLES`. The answer now ends with a note, for
  example "statement_timeout here is the value rails_query sets for each
  statement it runs. The session's own: statement_timeout 50s." A name used as
  an alias or a column, one in a string or a comment, and a global value on
  MySQL and MariaDB get no note. 5.35.2 and earlier gave no note.
- **On PostgreSQL 13 and 14 a temporary table runs, with its secret column
  filtered.** Before PostgreSQL 15 a plan names the session's temporary schema
  by its number (`pg_temp_3`), where the column reads name it `pg_temp`, so
  5.35.2 refused every statement over a temporary table there as one whose
  columns could not be read. A whole row of a temporary table that holds a
  secret column stays refused.
- **On SQLite a column whose own name starts with `pragma_` runs.** A
  `pragma_*` name is now refused where SQLite reads it as the pragma function:
  called, or where a table stands (after `FROM`, `JOIN` or `IN`, after a comma
  of a `FROM` list, inside a parenthesis that opens one, or after a schema and a
  dot there), bare, quoted or as a string. Anywhere else it is a column's or an
  alias's name, and the statement runs. 5.35.1 and 5.35.2 refused such a name
  wherever it stood, so `SELECT id FROM t WHERE pragma_flag = 1` was refused.
- **On SQLite a secret column name covers only the columns SQLite reads it as.**
  SQLite folds ASCII letters alone, so `"é"` and `"É"` are two columns, and the
  secret column rule now compares names that way there. With `"É"` in
  `query_redacted_columns`, `SELECT "é" FROM t` runs and `SELECT *` filters `É`
  alone; every earlier version refused `é` too and filtered both. A name is
  still read with every letter folded for what it means, so a column that folds
  to a built-in name or one the heuristic flags stays secret, and so does one a
  configured name folds to when no column spells that name as SQLite folds it.
  PostgreSQL, MySQL and MariaDB fold every letter as before.
- **On SQLite a statement that names a view over a pragma function or a
  counter that tells of the connection is refused, by the view and the
  function.** The view's definition runs on `rails_query`'s own connection, so
  `CREATE VIEW v AS SELECT name FROM pragma_database_list` answered without
  the app's attached databases, and a view calling `changes()` answered for the
  wrong connection, both as a success. 5.35.1 and 5.35.2 refused the function
  written in the statement alone. A view over a pragma function that describes
  the schema or the database file, such as `pragma_table_info`, runs.
- **Every preset names each database's adapter and lists the databases.** On
  `preset: standard`, which runs no `multi_database` introspector, the static
  tier called the primary's adapter `unknown` in `rails_onboard` and in the
  generated files, named no adapter beside a second database, and left the `-
  Databases:` line out of CLAUDE.md and `.claude/rules/rails-context.md`. The
  context now carries the app databases list on every preset, and where the
  `multi_database` introspector failed, so these answer what `preset: full`
  answers. 5.35.2 and earlier versions had the gap.
- **A model whose class body raises is named with what it raised.** Ruby
  registers a class before its body runs, so a model file that raised partway
  down its class was listed as `[VERIFIED]` with only what ran before the
  raise, and with no word that loading it failed. It is now named with the
  error, as a file that raises before its class opens has been since 5.35.2.
  5.35.2 and earlier versions listed it.
- **A booted model keeps its STI hierarchy while nothing has queried its
  database.** A model whose table is in a second database, and so not in
  `db/schema.rb`, lost its STI parent, children and type column until a first
  query connected that database. The table is now read as not known to lack the
  type column, as the static tier reads it, and a model with no STI parent or
  child still answers no STI. An abstract base, such as the class a second
  database connects through, is no STI parent. 5.35.2 and earlier versions had
  the gap.
- **The static mailer list adds the actions a mailer inherits from the app's own
  mailers.** A `ShopMailer < BaseMailer` listed only the actions in its own
  file, where Rails delivers the parent's public methods too and the booted tier
  lists them. Each name now takes the visibility the nearest class gives it, so
  a method the child makes private, under `private` or with `private :name`,
  stays out. The methods of `ApplicationMailer` itself stay out too, as the
  booted tier leaves them out, and on both tiers a mailer with no action of its
  own names where they come from only for a parent past the app's own mailers,
  such as `Devise::Mailer`, and none past `ApplicationMailer`. 5.35.2 and
  earlier versions had the gap.
- **`rails_get_schema` says when two databases share `db/schema.rb`.** Rails
  dumps both the first database and the one named `primary` to that file, so it
  holds whichever was dumped last. A table of the other database was called
  missing from the connected one, with advice to run `rails db:migrate`, which
  changes nothing. The answer now says "_main and primary both dump to
  db/schema.rb, so it may describe primary. Not in main: events._", and asked
  for that table it says the same, with no word of a migration. 5.35.2 and
  earlier versions had the gap.
- **The conventions section says how many entries each of its lists of five
  leaves out.** `rails_get_config(section: "conventions")` shows the first five
  authorization checks, denials, flash notices, flash alerts and not-found
  patterns, and now ends a longer list with `- _...and N more._`. Every earlier
  version cut each list at five and said nothing about the rest.
- **`rails_runtime_info` shows Sidekiq's queue counts as the app's only when
  Sidekiq is the Active Job adapter.** Under another adapter the jobs section
  says live queue stats are only read from Sidekiq and names that adapter. When
  the app also has Sidekiq workers of its own, Sidekiq's counts follow under a
  `### Sidekiq` heading that says they are those workers' counts. Since 4.3.1
  any app with Sidekiq loaded got Sidekiq's counts under the adapter's name,
  where they read as that adapter's queue.

## [5.35.2] - 2026-10-14

### Security

- **On MySQL and MariaDB a quote character inside a string does not change
  which databases a statement is read to name.** The secret column rule reads
  the columns of every database a statement names. In 5.35.1, the first release
  with that read, a quote character inside a string could keep the rule from
  seeing that the statement named another database. A secret column of a table
  or of a view in that database then came back. Each name before a dot is now
  read backward from its dot, so nothing written before the name changes how it
  is read. The refusals are the ones 5.35.1 gives. This gap is in 5.35.1
  alone: earlier versions read no other database, which the 5.35.1 notes cover.
- **On MySQL and MariaDB a `[` outside a string or a quoted name is refused.**
  MariaDB reads `[name]` as a quoted name when the session's sql_mode holds
  `MSSQL`, and the statement checks read a bracket as an ordinary character. In
  a session with that mode the checks and the server could read one statement
  two ways. `rails_query` does not read the session's mode, so it now refuses
  the bracket on both servers. 5.35.1 and every earlier version had the gap,
  on an app whose connection runs in that mode.
- **On MySQL and MariaDB a query leaves no value behind on the app's
  connection.** A user variable assignment (`:=`) and `LAST_INSERT_ID` called
  with an argument each set a value that stayed on the pooled connection after
  the query returned, which a read-only transaction does not stop. Both are now
  refused. 5.35.1 and every earlier version ran them.
- **On PostgreSQL what a foreign scan sends to the remote server is read like
  what the plan runs itself.** A condition, a sort or a group on a secret
  column of a `postgres_fdw` foreign table ran on the remote server, where the
  plan checks did not read it. So a statement could test the column's value,
  also through a view that renames the column and under a `column_name`
  option. The remote statement the plan prints is now read, and such a
  statement answers "Blocked: the query's plan uses the secret column
  `<column>`". Fetching the column returns `[FILTERED]` as before. A statement
  whose plan holds a foreign scan costs one more catalog read. Only the remote
  statement of `postgres_fdw` is read: another foreign data wrapper prints
  keys of its own. 5.35.1 and every earlier version had the gap.
- **On PostgreSQL a join that the remote server runs is traced to its
  tables.** When `postgres_fdw` sends a whole join to the remote server, the
  plan names the tables with their aliases in one line of the scan, which the
  plan checks did not read, so the secret column rule did not reach those
  tables. The tables and aliases of that line are now read like any scan's: a
  secret column is `[FILTERED]` in place and a whole row is refused, as for a
  local table. 5.35.1 and every earlier version had the gap.
- **On PostgreSQL the check for a secret column passed through a subquery
  reads a name with two spaces in a row or a dotted capital I.** In 5.35.1
  that check missed a secret column whose name holds either one. A statement
  that passes such a column through a subquery, a CTE or a set operation is
  now refused as for any other secret column. 5.35.0 refused it, so the gap is
  in 5.35.1 alone.
- **On SQLite a virtual table built on a relation that is not read is refused
  however its definition is written.** 5.35.1 read a relation's name in the
  `content=` option of a full-text table and in the table a vocabulary lists.
  A virtual table that named the relation another way ran, and returned the
  rows or words of a refused view, a shadow table or the page modules. The
  module and every argument can now name a relation, except the columns a
  full-text table (fts3, fts4, fts5) declares and the type an `fts5vocab`
  table ends with (`row`, `col` or `instance`). An argument with `=` is read
  whole, whatever its name, and comments are taken out first. The module is
  read after the table's own name, so a name that spells a module changes
  nothing: 5.35.1 read such a name as the module, and the rule for a virtual
  table that holds a secret column did not reach that table. The answers are
  the ones 5.35.1 gives. The gap needs a virtual table the app itself created.
  5.35.0 and earlier returned such a table's rows too.
- **On SQLite a relation whose name holds an apostrophe is matched where it
  is written in single quotes.** SQLite reads a name in single quotes where a
  table is expected, with the apostrophe doubled inside. The secret column
  rule spelled a name in double quotes and in backticks and missed that
  spelling, so a statement or a definition that used it was not held to the
  rule for that relation. 5.35.1 and every earlier version had the gap, on an
  app with a relation so named.

### Changed

The three refusals below go out under a patch number. Each closes a guard gap,
and the maintainer chose 5.35.2 for them, outside step 1 of `docs/RELEASING.md`.

- **On MySQL and MariaDB a statement with a user variable assignment (`:=`) is
  refused.** The answer is "Blocked: a user variable assignment (`:=`) is not
  run. It leaves a value on the pooled connection after the query returns,
  which a read-only transaction does not stop." A statement that numbers its
  rows with `@n := @n + 1` ran before and is refused now. Use a window
  function, `ROW_NUMBER() OVER (...)`, which MySQL 8 and MariaDB 10.2 and
  later have. A `:=` inside a string or a quoted name is data and runs, with
  one case apart: a statement with a backslash before a quote inside a string.
  The second reading of a backslash ends the string at that quote, and where
  that leaves the `:=` outside a string the statement is refused. Write the
  quote doubled.
- **On MySQL and MariaDB `LAST_INSERT_ID` with an argument is refused.** The
  answer is "Blocked: LAST_INSERT_ID with an argument is not run. It sets a
  value that stays on the pooled connection after the query returns, which a
  read-only transaction does not stop. LAST_INSERT_ID() with no argument
  runs." The call is matched on the raw text, like the session functions, so
  it is refused inside a string too.
- **On MySQL and MariaDB a statement with a `[` outside a string or a quoted
  name is refused.** The answer is "Blocked: a `[` outside a string or a
  quoted name is not run. MariaDB reads it as the start of a quoted name when
  the session's sql_mode holds MSSQL, and rails_query does not read the
  session's mode. Quote a name in backticks." MySQL, and MariaDB outside that
  mode, run no statement that holds one. In a session with that mode, write
  `` `name` `` for `[name]`. A `[` inside a string or a backticked name runs,
  with one case apart: a statement with a backslash before a quote inside a
  string, as in `'O\'Brien'` beside `REGEXP '[a-z]'`. The second reading of a
  backslash ends the string at that quote, and where that leaves the `[`
  outside a string the statement is refused. Such a statement ran before.
  Write the quote doubled.

### Fixed

- **A write that follows a `WITH` clause is refused as the write it is.**
  `WITH ... INSERT INTO ...` answered "Blocked: SELECT INTO creates a table".
  It now answers "Blocked: contains INSERT", and `REPLACE` and `MERGE` after a
  `WITH` clause are named the same way. A real `SELECT ... INTO` keeps its
  sentence.
- **A refusal names a view, a table and a relation as the database spells
  them.** It named them case folded, with a run of spaces as one space, so a
  view called `Hq  Odd View` was named `hq odd view`, which no relation is
  called. Two names that differ by a run of spaces alone are one name to the
  rule, and the refusal names the first of them it read.
- **A view refused over a table that is not read is said to name it.** The
  answer ended "its definition reads `<table>`, which is not read", and the
  rule tests whether the definition names the table. It now ends "its
  definition names `<table>`, which is not read".
- **The answer for a view that leads too deep drops its count.** It reads "The
  view `<view>` leads through more databases than rails_query follows, so the
  secret columns it could read cannot be told and no statement that names it
  runs." The "(3 rounds)" after "follows" told a user nothing.
- **The note for a row limit of one says "1 row shown".** It said "1 rows
  shown; the query returned more".
- **On PostgreSQL a sequence can be queried.** `SELECT last_value FROM
  <sequence>` and `SELECT * FROM <sequence>` ran on 5.35.0, and 5.35.1 answered
  that the sequence's columns could not be read. A sequence is now read like a
  table that holds no secret column.
- **On PostgreSQL a whole row of a table with no secret column runs when
  another table shares its alias or its name with a number after it.** 5.35.1
  refused such a statement when a subquery used the same alias for a table
  that holds a secret column, or when a table named like `name_2` stood beside
  it, and the refusal named the other table. 5.35.0 ran it. The number the
  planner adds to an alias is now taken off for the members of an Append or a
  Merge Append alone, and a refusal over a whole row names the relation whose
  row the statement reads.
- **On PostgreSQL a block comment inside a block comment is read as the server
  reads it.** PostgreSQL nests block comments, and the gate ended one at the
  first `*/`, so `SELECT 1 /* a /* b */ c */ AS n` answered PostgreSQL's
  syntax error. It now runs.
- **On SQLite a statement that runs past `query_timeout` answers the timeout
  when a writer takes the lock while it runs.** It answered that the database
  was locked and the query did not run. The query process now takes its read
  lock before it prepares the statement, so no lock stops the statement from
  there on. The locked answer is given for a lock the query process is still
  waiting on when it gives up or when the deadline passes.
- **On a SQLite file database a statement that names something the app's
  connection alone holds runs on that connection.** While that connection
  holds a temp object or an attachment, a statement runs there when it names a
  temp object, `sqlite_temp_master` or `sqlite_temp_schema`, the `temp` schema
  or an attached database, or calls a pragma function (`pragma_table_info(...)`,
  `pragma_table_list` and the rest) or `dbstat`, since an argument can name any
  of them.
  The query process has none of them, so it answered an empty list, the rows of
  a main table of the same name, or "unknown database". The answer now ends
  with the note that the query ran without a time limit. A name is matched
  anywhere in the statement, in any letter case and inside a string too.
  Finding this out takes two more reads before a statement on a file database
  where a query process can run: eight where there were six.
- **The full generated file lists the first database's recent migrations
  under its own name.** With a first database not named `primary` and another
  one that is, the heading read `### Recent Migrations: primary`. It now names
  the first database, as in `### Recent Migrations: animals`.
- **The database marks and the first database's own name do not depend on the
  preset.** On `preset: standard`, or any `introspectors` list without
  `multi_database`, `rails_get_schema`, `rails_onboard`,
  `rails_performance_check` and the generated files lost the mark of a
  database another environment configures, such as `cache (production only)`,
  and called a first database with another name `primary`. They now read the
  app databases list there, as on `full`, and `rails_onboard` names a
  secondary's adapter.
- **The model, controller, job, mailer and channel lists hold a class only
  while its own constant names it.** A class whose constant was removed stays
  loaded until the garbage collector takes it, so a list could hold it in one
  run and lose it in the next. Such a class is now left out. A constant still
  waiting to autoload counts as naming its class. The lists of a class's
  children follow the same rule: a model's STI children, the classes a base job
  or mailer is inherited by, and the abstract bases.
- **A model file that raises before its class opens costs that model alone.**
  A failing `require` at the top of the file, or a raise above the class line,
  made the whole models section answer an error. The file is now named with
  what it raised, and the other models stay listed.
- **The refusal over a secret column says where `query_allowed_columns` is
  set on either install.** It said to add the name "in an initializer", which
  does nothing on a standalone install. It now ends "add "x" to
  query_allowed_columns in .rails-ai-context.yml (or in
  config/initializers/rails_ai_context.rb where the app bundles the gem)."
- **`rails_runtime_info` says when table sizes or index usage could not be
  read.** A read that failed or ran out of time left its part of the database
  section out with no word. The section now says "_Table sizes were not read:
  the read failed or took longer than query_timeout._", and at `detail:
  "full"` "_Index usage was not read: the read failed or took longer than
  query_timeout._"

## [5.35.1] - 2026-10-13

### Security

- **`rails_query` sends no statement to an adapter with no database family.**
  On SQL Server, Oracle, CockroachDB and any other adapter outside PostgreSQL,
  MySQL and SQLite it ran the statement with the text checks alone, with no
  read-only transaction and no timeout. It now answers with the adapter's
  name, and it opens no connection to do so.
- **MySQL bounds a statement that starts with WITH or EXPLAIN ANALYZE.** The
  `MAX_EXECUTION_TIME` hint bound only a statement that starts with SELECT, so
  one that starts with WITH or EXPLAIN ANALYZE ran with no time limit. The
  session's `max_execution_time` now bounds those too and is put back after the
  statement, also when the statement fails. It does not cover `EXPLAIN` or
  `SHOW`, where a wait on a lock ends at the session's `lock_wait_timeout`.
- **`rails_query` keeps a column secret when `Redaction`'s secret words name
  it.** Columns such as `passwd`, `salt`, `credentials` and `pepper` were
  returned by `rails_query` while log and config redaction filtered those
  words. They are now refused by name and filtered in results, so a column
  name is secret in every tool or in none.
- **An `encrypts` column stays secret when `query_allowed_columns` lists it.**
  The statement check let an allowed name through, and on MySQL and SQLite a
  query that gave the column an alias returned the stored value. The check now
  refuses the name on every database family, and the refusal says the allowed
  list does not release it.
- **On PostgreSQL a statement whose plan cannot be read does not run.** The
  checks that keep a secret column out of a result read the statement's plan,
  and a statement ran without them when planning timed out or failed. Every
  statement except `SHOW` now runs only with a plan. An `EXPLAIN` is planned
  as the statement it explains. A planning timeout is answered as the timeout,
  and a planning error as the SQL error.
- **`rails_query` refuses `LOCK IN SHARE MODE` and `FOR KEY SHARE`.** MySQL
  and MariaDB ran `LOCK IN SHARE MODE` inside the read-only transaction, where
  it locks the rows it reads. The gate now refuses it wherever it refuses
  `FOR SHARE`, with `NOWAIT`, `SKIP LOCKED`, `OF` or `WAIT` after it too.
- **A view cannot rename a secret column past `rails_query`.** On MySQL,
  MariaDB and SQLite a view that selects a secret column under another name
  returned its values. A statement that names such a view is now refused with
  the view and the column. So is a view built on it, a view whose definition
  has a wildcard and names a table that holds a secret column, and a view
  whose definition cannot be read on a database that holds secret columns. A
  definition is read with its comments taken out, and a view's name is matched
  whatever characters it holds. `query_allowed_columns` releases a column by
  name as before, and an `encrypts` column stays secret. On PostgreSQL a plain
  view keeps the filter on the one column. A materialized view stores its
  rows, so no result column of it is traced to a table column, and one whose
  definition names a secret column returned it under another name. A
  statement that reads such a materialized view is now refused, through a
  view over it too.
- **A generated column that reads a secret column is secret.** On every database
  family its values were returned under its own name. A statement that names it
  is now refused and its values come back `[FILTERED]`. Two tables can each have
  a generated column of one name. That name is secret when either column reads a
  secret column, and it is held as an `encrypts` column when either reads one.
- **The secret column rule knows every relation a statement reads.** It read the
  columns of the connection's own database, or of the search path, and no
  others. So a secret column of a table anywhere else came back under an alias
  or through an expression. The rule now follows what a statement reaches. On
  MySQL and MariaDB it reads every database the statement's text names. On
  PostgreSQL it reads materialized views and foreign tables, every schema the
  statement's text names, and every relation the plan names. On SQLite it reads
  the temp schema and every attached database. Then it reads the databases or
  schemas that the definitions of the views in the statement name, and follows
  those views three reads deep. On PostgreSQL only a materialized view's
  definition is followed, since the plan reads through a plain view. A statement
  that names a view that leads deeper is refused with the view's name. A
  relation whose columns cannot be read is not queried.
- **On PostgreSQL two aliases that differ only by case are two relations.**
  The plan checks folded an alias to lower case, so a whole-row read of one
  relation was taken for a read of the other. An alias is now read as the plan
  prints it.
- **On SQLite the database file's raw pages are not read.** `sqlite_dbpage`,
  `sqlite_dbdata` and `sqlite_dbptr` return the file's pages and cells, and
  every stored value is in them, secret columns included. A statement that
  names one is now refused.
- **On SQLite a shadow table of a virtual table is not read.** A virtual
  table, such as a full-text one, keeps what it stores in shadow tables under
  other column names, so a secret column's values came back from there. A
  statement that names a shadow table is now refused, and the refusal names
  the virtual table to query. Before SQLite 3.37 a table whose name starts
  with a virtual table's name and an underscore is read as a shadow table.
- **On SQLite a virtual table that holds a secret column is refused whole.** A
  search or a function over a virtual table reads a column by its position, with
  no name written, so it returned or confirmed a secret column's values. A
  statement that names such a table is now refused. So is one that names an
  `fts5vocab` or `fts4aux` table over it, which lists its words, and one that
  names a view over any of these tables. Only the columns a virtual table
  declares decide this, so a full-text table whose own name reads like a secret
  name runs. A virtual table whose definition names a refused view, or a table
  that is not read, is refused with its `fts5vocab` or `fts4aux` table too.
- **`rails_query` also keeps nonce and initialization vector columns secret.**
  A column whose name holds `nonce`, or is `iv` or ends in `_iv`, is refused
  by name and filtered in results. `query_allowed_columns` releases one by
  name, as for any name the heuristic flags.
- **`authentication_string` is a built-in secret name.** MySQL keeps password
  hashes in a column of that name, and `rails_query` returned it. A statement
  that names it is now refused, and its values come back `[FILTERED]`.
- **A column's name is compared the way the database compares it.** MySQL
  folds a letter that Ruby's `downcase` leaves as it is, so a secret column's
  name written with that letter passed the name check. Names in a statement
  and in the schema are now folded the same way before they are compared.
- **A column-alias list is refused in every spelling.** `rails_query` refuses
  a list such as `t(a, b, c)`, since it renames the columns a wildcard
  returns. The check read one spelling of the list, so a list written another
  way passed it and returned secret columns under other names. The gate now
  reads the list by its shape on every family, whatever the quoting of its
  names, with or without `AS`, and with `MATERIALIZED` or `NOT MATERIALIZED`
  before its body. One name after a function call, such as
  `generate_series(1, 5) AS g(n)`, still runs, and so does a list over
  `VALUES` rows.
- **On MySQL, MariaDB and SQLite a `*` inside a subquery is refused when the
  statement names a table that holds a secret column.** Such a statement names
  no secret column, so it ran, and a comparison with the subquery or a new name
  around it could tell or return a secret value. It is now refused with the
  table and the column, and the refusal says to name the columns in the
  subquery. `EXISTS (SELECT * ...)` and `count(*)` still run, and MySQL's
  `(TABLE t)` counts as a `*`. PostgreSQL keeps its plan checks. SQLite reads a
  string as a table's name wherever a name can stand, so there a string equal to
  such a table's name counts as that name. SQLite's `x IN t` is its shorthand
  for `x IN (SELECT * FROM t)`. It ran with no `*` written, and it is now held
  to the same rule.
- **On MySQL and MariaDB the statement text checks hold under both readings of a
  backslash in a string.** MySQL reads a backslash in a string as an escape,
  unless the session's sql_mode holds `NO_BACKSLASH_ESCAPES`. The checks read it
  as an escape alone. In a session with that mode a string ended earlier than
  the checks took it to, and the text after it ran unchecked. Each check now
  reads the statement both ways, and a statement that either reading refuses is
  refused. A refusal that the second reading alone gives says so. `rails_query`
  does not read the session's mode.
- **On SQLite a result column named `name:1` is filtered.** SQLite gives a
  second result column of the same name the name `name:1`. The result filter
  read that whole name, so a secret column that came back twice was returned
  once in clear. The filter now reads the name without the suffix.
- **On SQLite a dollar-quoted span is read as code.** SQLite has no dollar
  quoting, and the checks skipped the text between two `$tag$` marks as if it
  were a string. They now read it.
- **`SHOW` with a `WHERE` clause is refused.** MySQL's statement timeout holds
  `SELECT` only, so a `SHOW ... WHERE` filter ran past `query_timeout`. It is
  now refused on every family and `SHOW ... LIKE` still runs. The refusal
  names the `information_schema` query to use.
- **More `SHOW` forms are refused.** `SHOW FULL PROCESSLIST`,
  `SHOW REPLICA STATUS`, `SHOW ALL SLAVES STATUS`, `SHOW ALL REPLICAS STATUS`,
  `SHOW BINARY LOGS`, `SHOW BINARY LOG STATUS`, `SHOW RELAYLOG EVENTS`,
  `SHOW ENGINE ... STATUS`, `SHOW PROFILE`, `SHOW PROFILES`,
  `SHOW OPEN TABLES`, `SHOW EXPLAIN FOR`, `SHOW ANALYZE FOR`,
  `SHOW USER_STATISTICS`, `SHOW CLIENT_STATISTICS` and the `SHOW WSREP_` forms
  ran on MySQL and MariaDB. Most of them tell of other sessions' statements,
  of replication hosts and users, or of the rows a log holds. They now get the
  refusal `SHOW PROCESSLIST` gets.
- **A function that returns a whole table as one value is refused.**
  PostgreSQL's `table_to_xml`, `schema_to_xml`, `database_to_xml` and the rest
  of the `_to_xml` family returned a table, its secret columns included, as
  one XML value. A call to one is now refused by name.
- **Relations that hold sampled values, other sessions' statements or stored
  credentials are not read.** No check on a column's name applies to what they
  hold, so a query on one ran and returned it. A statement that names one is now
  refused. On PostgreSQL they include `pg_stats`, `pg_stats_ext`,
  `pg_statistic`, `pg_statistic_ext`, `pg_largeobject`, `pg_stat_activity` and
  the functions it reads through, `pg_stat_statements`,
  `pg_prepared_statements`, `pg_cursors`, `pg_authid`, `pg_shadow`,
  `pg_db_role_setting`, `pg_user_mapping`, `pg_user_mappings`,
  `pg_subscription`, `pg_foreign_server`, `pg_foreign_data_wrapper`,
  `pg_foreign_table`, `pg_settings`, `pg_show_all_settings()`,
  `pg_show_all_file_settings()`, `pg_hba_file_rules` and
  `pg_ident_file_mappings`. There the plan is checked too, so a view over one of
  them is refused, the `information_schema` views of user mappings and foreign
  servers among them. On MySQL and MariaDB they include the whole `mysql`
  schema, `performance_schema`, `sys`, `processlist`, `general_log`, `slow_log`,
  `column_statistics`, `column_stats`, `global_priv`, and in
  `information_schema` `INNODB_TRX`, `INNODB_LOCKS`, `INNODB_LOCK_WAITS`, the
  `INNODB_FT_` tables, `USER_STATISTICS`, `CLIENT_STATISTICS`, `PROFILING` and
  `OPTIMIZER_TRACE`. On SQLite they include `sqlite_stat1`, `sqlite_stat3`,
  `sqlite_stat4` and `sqlite_stmt`, which lists the connection's own
  statements with their literals. docs/SECURITY.md lists every name. Each name
  is refused on the database family that has it, wherever it stands in the
  statement. So an app table called `slow_log` or `processlist` is refused on
  MySQL and MariaDB.
- **On PostgreSQL a role's password hash and its stored settings are secret
  columns.** `pg_authid.rolpassword` and `pg_db_role_setting.setconfig` were
  returned, also through the views PostgreSQL builds on them. Both names are
  now built-in secret names. A view that reads neither column still runs, so
  `pg_roles` and `pg_user` answer, and `pg_roles.rolconfig` comes back
  `[FILTERED]`.
- **PostgreSQL settings that can hold a password are not read.**
  `SHOW primary_conninfo` and `current_setting('primary_conninfo')` returned a
  connection string with its password, and `SHOW ALL` listed it.
  `primary_conninfo`, `ssl_passphrase_command`, `archive_command`,
  `restore_command`, `archive_cleanup_command` and `recovery_end_command` are
  now refused, and so is a setting whose own name reads as a secret, such as
  `app.jwt_secret`. On PostgreSQL `SHOW ALL` is refused and `SHOW` takes a
  setting's plain name. `current_setting` runs only with the name written as
  one plain string, so the gate can read which setting it returns.
- **`EXPLAIN FOR CONNECTION` is refused.** On MySQL and MariaDB it showed the
  plan of the statement another session was running. It is now refused there,
  also when it is written with `DESCRIBE` or `DESC`.
- **A function called by a quoted name is refused.** The checks that read a
  function's name read it bare, so a function whose name was written in
  quotes, backticks or brackets passed them. A quoted name followed by a
  parenthesis is now refused on every family. On PostgreSQL the functions a
  statement's text names are checked beside those its plan prints, since a
  plan prints no row of a `VALUES` list and no `LIMIT` expression.
- **A database whose columns cannot be read is not queried.** When the schema
  read failed, `rails_query` ran the statement with no column of the schema to
  check its text against. It now answers "The columns of the <name> database
  could not be read, so its secret columns cannot be told and no query runs on
  it." The primary alone falls back to the schema in the cached context.
- **On PostgreSQL a result column is filtered when its table's columns cannot
  be read and that table holds a secret column.** The trace from a result
  column to its table column skipped a table whose column names it could not
  read, so a secret column of that table could come back under another name.
  Such a column is now filtered when its table holds a secret column. When the
  table cannot be told either, it is filtered when any table does.
- **The reads a `rails_query` call makes beside the query have a time limit on
  PostgreSQL, MySQL and MariaDB.** Those reads, such as the schema read behind
  the secret column rule, had no time limit, so a call against a table another
  session had locked waited until the lock went. Each family now bounds them the
  way it bounds the query, a wait on a lock included. The query has
  `query_timeout` to itself. The schema read, the PostgreSQL plan with its
  function lookup, and the column trace share a second `query_timeout`, and each
  is charged the time it ran. A read that runs out of time ends the call with an
  error that names those reads, so the statements of a call take about twice
  `query_timeout` at most.
  On MySQL and MariaDB a wait on a lock ends at `query_timeout` rounded up to a
  whole second, and `explain: true` is bounded while it waits on a lock too.
  `SHOW`, `DESCRIBE` and a plain `EXPLAIN` have that lock wait limit alone
  there, since the statement limit does not cover them. On SQLite those reads
  run on the app's own connection with no statement limit, and a wait on another
  writer ends at that connection's busy timeout.
- **`rails_runtime_info` reads table sizes, index usage and pending migrations
  under `query_timeout` on PostgreSQL, MySQL and MariaDB.** They had no time
  limit, so a locked table held the answer until the lock went. Each read now
  ends at `query_timeout`, a wait on a lock included.
- **A `query_timeout` under a millisecond still bounds the statement.** On
  PostgreSQL and MySQL it rounded to zero, which turns the statement limit
  off. PostgreSQL, MySQL and MariaDB now bound the statement at one
  millisecond.
- **SQLite no longer chooses the app's own connection from an error message.**
  `rails_query` runs a SQLite statement in a child process that it ends at
  `query_timeout`. It ran the statement again on the app's own connection, with
  no time limit, when the child's error message read like a missing function,
  module or collation, and text from the statement could reach that message. The
  choice is now made from which step failed in the child. A statement runs on
  the app's own connection in four cases: an in-memory database, a platform
  without `fork`, a statement the child could not prepare, and a transaction
  open on the app's connection. A statement that fails while it runs in the
  child is answered with its SQL error and is not run again. On
  the app's own connection a statement that returns rows slowly now ends a few
  rows after `query_timeout` passes, since an interrupt lands only between two
  rows. One long step still cannot be ended there, so the answer keeps its
  "without a time limit" note.
- **On MySQL and MariaDB no statement runs on a connection Rails replaced.**
  Rails reconnects a connection it lost before the transaction begins, and the
  new session has no read-only transaction and no time limit. The statement is
  now sent only on the session that holds both. On any other the answer is an
  error that starts "The <name> database stopped answering during the query:"
  and says the statement was not sent.
- **`rails_query` holds `LIMIT ALL`, `LIMIT NULL` and a negative limit to the
  row cap.** The three mean no limit, and the query fetched every row before
  the cap cut the answer. They now read as no limit of the query's own and
  fetch one row past the cap, with the note that rows were held back.
- **A SQLite database whose file is not there is refused by name, and no file
  is created.** In 5.35.0 the connection created an empty database file.
  `rails_query` now answers with an error that names the database and
  `bin/rails db:prepare`, with or without `database`. `rails_runtime_info`
  does the same for a named database. With none, its Database section says the
  primary does not exist yet and the other sections still answer. A database
  written as a `file:` URI is checked at the path inside the URI, or at the
  whole name on a SQLite build that reads no URIs.
- **`rails_runtime_info` creates no Solid Cache database.** Under an
  environment whose Solid Cache SQLite file was not there, the cache section's
  read created an empty one. The section now says the database does not exist
  yet.
- **`skip_tools` holds inside composite answers.**
  `rails_get_context(include:)` ran `rails_security_scan` and `rails_get_env`
  when `skip_tools` listed them. An include whose tool is turned off is now
  answered by saying so, and that tool does not run. `rails_get_context`,
  `rails_diagnose` and `rails_review_changes` build every other section the
  same way: from a built-in tool only when the app serves it. A section left
  out is named in one line at the end of the answer.

### Removed

Ten tools that each answered one section of the app's configuration leave
`tools/list`, and `rails_get_config` answers all of them through a new
`section` parameter (ADR-0010). The tool count is now **35** (was 45).

- **Ten tools are now sections of `rails_get_config`.** They are
  `rails_get_gems` (`section:"gems"`), `rails_get_frontend_stack`
  (`"frontend"`), `rails_get_api` (`"api"`), `rails_get_engines`
  (`"engines"`), `rails_get_conventions` (`"conventions"`),
  `rails_get_autoload` (`"autoload"`), `rails_get_active_support`
  (`"active_support"`), `rails_get_env` (`"env"`), `rails_get_env_config`
  (`"env_config"`) and `rails_get_i18n` (`"i18n"`). `rails_get_config()` with
  no `section` answers `app`, what it answered before.
- **The sections' parameters ride on `rails_get_config`.** They are `detail`
  (read by `frontend`, `api` and `env`), `category` (`gems`), `environment`
  (`env_config`), `locale` (`i18n`), and `offset` and `limit` (`gems`,
  `env_config`, `i18n`). A parameter the asked section does not read is named
  in the answer as ignored.
- **`rails_onboard` drops `quick`.** It takes `summary`, `standard` and
  `full`, the levels every other tool with `detail` takes, and `summary` is
  the one-paragraph overview `quick` gave.
- **`tools/list` is smaller.** Measured as the JSON of every tool's
  definition, it was 47,802 characters (about 11,950 tokens at four characters
  per token) and is now 41,275 characters (about 10,320 tokens).

#### Migration notes

- **Old names keep working where a name is typed.** The CLI resolves `gems`,
  `rails_get_gems`, `frontend_stack` and every other old short and full name to
  its section, and `--json` reports `rails_get_config`. A call to a retired
  name, from the CLI or over MCP, is answered from its section and ends with a
  line naming the call to make instead. That line is the command under
  `tool_mode: :cli` and the MCP call under `:mcp`, and it carries only the
  arguments the section reads. A value goes into the call when it is a number, a
  boolean, or at most 80 characters of letters, digits, `_`, `.` and `-`. Any
  other value is named after the call, as in "_rails_get_i18n is now
  `rails_get_config(section:"i18n")`, with the same `locale`; call that
  instead._" `rails_session_context(mark:)` takes a retired name too, and
  records it as `rails_get_config` with its section. Update saved prompts to the
  new call: `rails_get_gems(category:"auth")` becomes
  `rails_get_config(section:"gems", category:"auth")`.
- **`skip_tools` keeps its meaning.** An old tool name turns its section off,
  so an app that skipped `rails_get_env` still keeps the `env` section off.
  `rails_get_config` turns off the `app` section only. A section that is off
  leaves the published `section` list, the tool description, the parameters
  only it reads and the guide row. A call that names it anyway is told it is
  turned off. The tool leaves `tools/list` only when all eleven names are
  listed.
- **With the `app` section off, `section` is required.** `app` is the default,
  so once `skip_tools` lists `rails_get_config` the published schema marks
  `section` required and the description says so. A call with no `section` is
  answered with the sections that are on, and the guide row shows a call to
  the first of them.
- **A custom `rails_get_config` still replaces the built-in.** An app that
  lists `rails_get_config` in `skip_tools` and registers a custom tool with
  that name gets the custom tool in the built-in's place. The ten sections go
  with the built-in, so a retired name such as `rails_get_gems` is then an
  unknown tool, and no answer points at a section.
- **A custom tool that reuses a retired name is served as its own tool.** A
  custom `rails_get_gems` answers a call to that name. The gem's own hints
  still mean the built-in section, and they print it as
  `rails_get_config(section:"gems")`.
- **Ruby callers are unchanged.** `RailsAiContext::Tools::GetGems.call` and
  the other nine classes still answer. They are out of the MCP registry, so
  `Tools::BaseTool.registered_tools` no longer lists them. The test helper's
  `execute_tool("rails_get_gems")` still finds the class.
- **`rails_get_context(include:)` takes the same keys.** `config`, `gems`,
  `env` and `conventions` now run as `rails_get_config` sections.
- **The session context names `rails_get_config`.** A section call is recorded
  as `rails_get_config` with its section, also when a retired name made the
  call. A section call answered with an error is not recorded.
- **The CLI's `--environment` is a section's filter only after `env_config`.**
  After `config --section env_config`, in any capitalisation, it is the
  section's filter and leaves `RAILS_ENV` alone, as it does after
  `env_config`. After any other section it sets `RAILS_ENV`.
- **`rails_onboard(detail:"quick")` becomes `detail:"summary"`.** Over MCP a
  `quick` call is refused with the three valid levels. The CLI's
  `--detail quick` warns with them and answers at `standard`.
- **Apps on SQL Server, Oracle or CockroachDB lose `rails_query`.** It answers
  with the adapter's name and runs nothing (ADR-0008). It ran there with no
  read-only transaction and no timeout. On SQL Server and Oracle the `LIMIT`
  its row cap appended is a syntax error, so a query without its own row limit
  failed. Add `rails_query` to `skip_tools` to take it out of `tools/list`.
  `rails_runtime_info` still answers, and says table sizes and index usage are
  not available for the adapter.
- **`query_allowed_columns` no longer releases an `encrypts` column.** A query
  that names one is refused, and the refusal says the allowed list does not
  release it. Its values come back `[FILTERED]` under `SELECT *`. Take the
  column out of the query.
- **`rails_query` refuses more column names.** A column named `salt`, `passwd`,
  `credentials`, `pepper`, `authentication_string`, `rolpassword` or
  `setconfig`, one whose name holds `nonce`, and one named `iv` or ending in
  `_iv` is refused by name and comes back `[FILTERED]` under `SELECT *`. Each of
  `salt`, `passwd`, `credentials` and `pepper` counts as a whole name and as one
  part of a name split at its underscores. So `salt_rounds`, `aws_credentials`
  and `pepper_spray` are refused, and `salty`, `basalt` and `peppermint` are
  not. To read one that holds no secret, list its name in
  `query_allowed_columns`.
- **On MySQL, MariaDB and SQLite a query over a view that reads a secret
  column is refused.** It ran on 5.35.0 and returned what the view selected.
  The refusal names the view and the column. Query the tables the view reads,
  or list the column in `query_allowed_columns` when it holds no secret. An
  `encrypts` column is not released that way. On PostgreSQL the same holds for
  a materialized view.
- **A secret column in another database or schema is refused by name.** A
  statement that names a schema or database beside the connection's own, such as
  `SELECT api_token AS t FROM other_db.users`, ran on 5.35.0. The rule now reads
  the columns there, so the statement is refused. Name the other columns, or
  list the name in `query_allowed_columns` when it holds no secret. A statement
  that names a view that leads through more than three reads of further
  databases or schemas is not run, and the answer names the view.
- **On SQLite a virtual table with a secret column, a shadow table and the
  page modules are refused.** A query on a full-text table that holds a secret
  column ran on 5.35.0. So did one on a shadow table of a virtual table, on an
  `fts5vocab` table over it and on `sqlite_dbpage`. Keep the secret column out
  of the virtual table, or query the table it was copied from. A shadow
  table's refusal names the virtual table to query.
- **On SQLite only the pragma functions that describe the schema or the file
  run.** They are `pragma_table_info`, `pragma_table_xinfo`,
  `pragma_table_list`, `pragma_index_list`, `pragma_index_info`,
  `pragma_index_xinfo`, `pragma_foreign_key_list`, `pragma_foreign_key_check`,
  `pragma_integrity_check`, `pragma_quick_check`, `pragma_user_version`,
  `pragma_application_id`, `pragma_schema_version`, `pragma_page_size`,
  `pragma_page_count`, `pragma_freelist_count`, `pragma_encoding`,
  `pragma_auto_vacuum`, `pragma_journal_mode`, `pragma_compile_options` and
  `pragma_pragma_list`. Every other `pragma_*` function ran on 5.35.0 and is
  refused now, and so are `changes()`, `total_changes()` and
  `last_insert_rowid()`. Read those values on the app's own connection, in
  `bin/rails runner` or the console.
- **A statement over 1,000,000 bytes is refused.** 5.35.0 took a statement of
  any length. Every text check reads the whole statement, so its length is
  checked before any of them. Send a shorter statement: 100,000 ids in an `IN`
  list are about 700,000 bytes. The text checks also give up when they have run
  longer than `query_timeout`, with a refusal that says so.
- **A generated column that reads a secret column is refused by name.** A
  query that names it ran on 5.35.0. Take it out of the query, or list its
  name in `query_allowed_columns` when it holds no secret.
- **On MySQL, MariaDB and SQLite `SELECT *` inside a subquery is refused over a
  table with a secret column.**
  `WITH x AS (SELECT * FROM users) SELECT * FROM x` ran on 5.35.0, and is
  refused now when `users` holds a secret column. Name the columns in the
  subquery. On SQLite `WHERE id IN users` ran too, and is
  refused the same way: write `IN (SELECT id FROM users)`. There a string equal
  to the name of such a table, as in `WHERE role = 'users'`, refuses a statement
  with a `*` inside a subquery or with that `IN` form.
- **On MySQL and MariaDB a statement has to pass under both readings of a
  backslash.** A statement with a backslash before a quote inside a string, such
  as `'it\'s'`, ran on 5.35.0 when the checks passed it with the backslash read
  as an escape. It is refused now when the checks refuse it with the backslash
  read as an ordinary character, as MySQL reads it under `NO_BACKSLASH_ESCAPES`.
  Write a quote inside a string doubled, as in `'it''s'`, so that both readings
  agree.
- **`SHOW ... WHERE` is refused.** Use `SHOW ... LIKE`, or select from
  `information_schema`: `SELECT table_name FROM information_schema.tables
  WHERE table_schema = DATABASE()`.
- **`rails_query` no longer reads statistics, session and credential
  relations.** A query on one ran on 5.35.0 and is refused now. Each name is
  refused on the database family that has it. On PostgreSQL they are
  `pg_stat_activity`, `pg_stats`, `pg_settings` and the other catalog names
  docs/SECURITY.md lists. On MySQL and MariaDB they are `performance_schema`,
  `processlist`, `general_log`, `slow_log`, `column_statistics`,
  `column_stats`, `global_priv`, the listed `information_schema` tables and
  anything under `mysql.` or `sys.`. On SQLite they are `sqlite_stat1`,
  `sqlite_stat3`, `sqlite_stat4` and `sqlite_stmt`. A name is matched as a
  whole word wherever it stands, inside a string literal too, so an app table
  named `slow_log` is refused on MySQL and MariaDB. The `mysql` and `sys`
  schemas are matched as a name before a dot, with string literals masked, so
  `'mysql.com'` runs. An alias named `sys` or `mysql` before a dot is refused
  there, and so is a double-quoted string that holds `mysql.`. Give such an
  alias another name, and write such a string in single quotes. Read the
  refused relations with the database's own client.
- **On PostgreSQL `SHOW ALL` and six settings are refused.** `SHOW ALL`,
  `SHOW "work_mem"` with quotes, and `SHOW` or `current_setting` of
  `primary_conninfo`, `ssl_passphrase_command`, `archive_command`,
  `restore_command`, `archive_cleanup_command` or `recovery_end_command` ran
  on 5.35.0. Show one setting by its plain name: `SHOW work_mem`, or
  `current_setting('work_mem')`. On PostgreSQL a statement that holds one of
  the six names anywhere is refused.
- **A function whose name is written in quotes cannot be called.**
  `SELECT "upper"('x')` ran on 5.35.0 and is refused now. Write the name
  without quotes. A function whose name needs quotes, such as a mixed-case one
  on PostgreSQL, cannot be called through `rails_query`.
- **The `rails_query` refusals say "secret column".** They said "sensitive
  column", and now use the glossary's word. A script that matches on the old
  words in a refusal has to match on the new ones. The config keys keep their
  names.
- **`query_timeout` takes a positive number only.** Zero, a negative value or
  a value that is no number raises `ArgumentError` in an initializer, as
  `query_row_limit` does. In `.rails-ai-context.yml` it is reported and the
  default of 5 seconds is kept. In 5.35.0 zero turned the timeout off on
  PostgreSQL and MySQL. Set a larger number for a slow query. A fraction of a
  second is allowed.
- **A CLI call with a value its parameter cannot take exits 1.** `--format xml`
  on `schema`, `--limit abc` and `--no-limit` exited 0 in 5.35.0, the first two
  with a warning on stderr and the parameter's default. A script that leaned on
  the fallback has to pass a value the parameter takes. The Fixed entry "The CLI
  refuses a value a parameter does not take" gives the answers. `--detail` alone
  still warns and falls back.
- **Some CLI calls that exited 0 now exit 1.** Beside the refused values above,
  they are a `rails_query` timeout, a `rails_query` call the production guard
  refuses, a database that cannot be reached, a failing `explain: true`, a
  failed Brakeman scan in the bundle or outside it, a crash inside a section
  of `rails_get_context`, `rails_diagnose` or
  `rails_review_changes`, and an unexpected failure in `rails_onboard`,
  `rails_diagnose`, `rails_generate_test`, `rails_review_changes`,
  `rails_runtime_info`, `rails_session_context`, `rails_get_context` or
  `rails_search_code`. Over MCP the same answers carry `isError`.
- **Regenerate the context files.** Run `rails ai:context` or
  `rails-ai-context context` so the tool guide and tables name the new call.

### Added

- **`rails_query` and `rails_runtime_info` take `database`.** It is an app
  database's name from `config/database.yml`, checked when the tool runs. With
  none they read the primary, the database `ActiveRecord::Base` is connected
  to. A misspelled name is answered with the closest one. A database only
  other environments configure, a replica and one with `database_tasks` off
  included, is answered with the environments that configure it. One only a
  dump names is refused with the reason. On the static tier both tools are
  unavailable as a whole, with or without `database`.
- **Another database is reached through a connection handler of its own.** The
  handler lasts for the call, so the app's pools are untouched and two calls
  at once never share a pool. The database's secret columns are read from its
  own schema. It has `query_timeout`, rounded up to whole seconds, to connect
  in unless its entry sets `connect_timeout`. On MySQL and MariaDB a read on
  it ends after twice `query_timeout` plus 5 seconds unless its entry sets
  `read_timeout`, so a server that goes silent ends the call. PostgreSQL's
  driver has no read timeout, so a PostgreSQL server that goes silent after it
  connects is not ended by the client.
- **A query that misses a table another database holds names that database.**
  The SQL error ends with the database that holds the table and the `database`
  value to use. A failing `explain: true` carries the same pointer.
- **`rails_runtime_info` checks `database` whatever the `section`.** A name it
  cannot reach is an error for every section, and a section that does not read
  `database` says so.
- **`rails_runtime_info` names a database no connection reaches.** It says what
  stopped the connection and what to do, as the `rails_query` answer under Fixed
  does. For a named database that is an error for the call. With none, the
  Database section says so about the primary and the other sections still
  answer.
- **A database whose adapter gem is not in the bundle is named with the gem to
  add.** The answer reads "The <name> database cannot be reached: its
  <adapter> adapter did not load. Add the <gem> gem to the Gemfile and run
  `bundle install`." `rails ai:doctor` gives the same reason and fix, and
  `rails_runtime_info` with no `database` still answers its other sections.
- **Under a named database `rails_runtime_info` shows that database's own
  pending migrations.** For a replica it says Rails runs no migrations on it.
  For a database whose entry turns `database_tasks` off it says "_Rails runs
  no migrations on <name>: its database.yml entry turns `database_tasks`
  off._"
- **A SQLite database other than the primary that lives in memory is refused
  by name.** That is `:memory:`, or a `file:` URI with `mode=memory`. It
  exists only inside the process that created it, and a new connection would
  open an empty one. `rails ai:doctor` and `rails_runtime_info` leave such a
  database out of their pending migrations check.
- **`.ai-context.json` carries `primary_name` where the primary has another
  name.** The key sits in the `multi_database` section and holds the primary's
  `config/database.yml` name. An app whose primary is named `primary` has no
  such key.

### Changed

- **Statistics say when an adapter has none.** On an adapter with no database
  family, `rails_runtime_info` says table sizes and index usage are not
  available for that adapter, and the database stats say the same of row
  estimates.
- **`rails_query` reads the schema in a few statements, whatever the number of
  tables.** The secret column rule read each table's columns with a statement of
  its own on every call, about 1.5 seconds on a 300-table PostgreSQL schema and
  2 seconds on MySQL. One catalogue read per family now lists every table's
  columns, and one each reads the view definitions and the generated columns.
  With the lookups beside them that is four statements at most on MySQL and
  MariaDB, five on PostgreSQL and six on SQLite. A statement that names another
  schema or database, or a view that names one, adds the reads of that one. Any
  other statement adds none.
- **`rails_get_service_pattern` says which files its count leaves out.** A
  listing that counts fewer services than the service directories hold Ruby
  files adds one line with the number left out and the kinds: base classes,
  concerns, modules with no entry point that other code mixes in, mailers and
  files too large to read. It names up to five of each kind, and the base
  classes are named above the listing as before.

### Fixed

- **Every file requires the standard library it names.** Twelve files used
  `JSON`, `YAML`, `URI`, `Pathname`, `FileUtils`, `RbConfig`, `DidYouMean`,
  `Prism`, `Time.parse` or `iso8601` and worked only when another library had
  loaded it first. On a Ruby that does not load the library by itself that
  showed as "uninitialized constant" or "undefined method".
- **`rails_onboard` answers on the static tier for an app with Solid
  databases.** On a default Rails 8 app `tool onboard --no-boot` answered
  "Onboard error: undefined method 'to_sentence'". The gem called an
  ActiveSupport extension that only a booted app had loaded. It now loads the
  extension itself.
- **A tool that fails unexpectedly is an error result.** `rails_onboard`,
  `rails_diagnose`, `rails_generate_test`, `rails_review_changes`,
  `rails_runtime_info`, `rails_session_context`, `rails_get_context` and
  `rails_search_code` answered an exception they did not plan for as ordinary
  text, so the CLI exited 0. They now answer as every other tool does:
  `isError: true` over MCP, exit 1 from the CLI, and a text that starts "Tool
  <name> failed:".
- **A crash inside a section of a composite answer makes the answer an error.**
  `rails_get_context`, `rails_diagnose` and `rails_review_changes` build their
  sections from other tools. When one of those raised an exception, the answer
  was ordinary text and the CLI exited 0. It is now an error response on both
  surfaces. The text keeps every section, and the crashed one reads "Tool <name>
  failed: <Class>: <message>". A section that answers an error for another
  reason, such as a refusal or a failed Brakeman run, stays a section of an
  ordinary answer.
- **A stack overflow or a `SecurityError` in a tool is an error response.**
  Either one ended the stdio server and printed a backtrace on the CLI. The
  answer is now an error such as "Tool <name> failed: SystemStackError: stack
  level too deep", and the server keeps running.
- **A failed Brakeman scan is an error result.** `rails_security_scan` answered
  "Brakeman scan failed: ..." as an ordinary answer, an unknown check name
  included. The text is the same, and it now carries `isError` over MCP and
  exits 1 from the CLI. A brakeman run from outside the bundle that started and
  failed is an error too, with the text it had. One that could not start stays
  an ordinary answer.
- **`serve --transport http` starts on rack 2 with rackup 1.x.** It stopped
  with "uninitialized constant Rackup::Handler" on an app that pins rack below
  3 and bundles the rackup gem.
- **The `rails_get_config` app section names the database family.** Its
  Database line showed `mysql2` where every other surface says "MySQL". It now
  reads "MySQL", "PostgreSQL" or "SQLite", and an adapter with no family as
  database.yml writes it. The JSON keeps adapter names as written.
- **`rails_onboard` words one Solid database in the singular.** For one
  framework with one database it said "keeps their tables in databases of
  their own". It now says "Solid Cache keeps its tables in a database of its
  own: cache."
- **`rails_runtime_info` names a Solid Cache store "SolidCache::Store".** The
  cache section's Store line read "Store".
- **`rails_runtime_info` says when a database family has no index usage.** At
  full detail on MySQL, MariaDB and SQLite it printed nothing where PostgreSQL
  lists index usage. It now says "_Index usage is not available for the MySQL
  database family._", or SQLite.
- **`rails_runtime_info` reads pending migrations in every database configured
  here.** It said "all up to date" while another database had pending
  migrations. The line now names the databases it read, as in "**Migrations:**
  all up to date in primary, queue". A database it could not read gets a line
  of its own with the reason, and the databases it did read are still
  reported.
- **A booted MySQL app reads "MySQL".** A connection on mysql2 or Trilogy
  showed its driver name in the generated context and in `rails_runtime_info`.
  It now reads "MySQL" there, as the static tier already said. PostGIS reads
  "PostgreSQL".
- **Migration advice for an undecided database names no database.** When the
  app's database is one of two candidates, `rails_migration_advisor` no longer
  gives PostgreSQL and MySQL advice at once.
- **Migration advice follows the database that holds the table.** Index and
  lock advice took the primary's database family for a table another database
  holds. It now takes the family of the database that holds the table.
- **Every surface names the same databases.** On a default Rails 8 app, where
  the running environment configures only the primary and production configures
  queue, cache and cable, the schema section, the multi-database section, the
  stack overview and the model listing now all name the four databases. The
  migrations section names each one whose migrations directories hold files. A
  database only other environments configure is marked with every one of them,
  "(production only)" or "(staging and production)", and one only a committed
  dump names is marked "(committed dump only)". The mark is on every line that
  names such a database: the `rails_get_schema` Secondary databases line, each
  database `rails_onboard` names, the performance check's "Not checked" line,
  the Database, Migrations and Databases lines of the compact generated files,
  and the headings of the full generated file and of the schema rules file, as
  in "## cache (production only, SQLite, 1 table)".
- **An app whose first database is not named `primary` is read by its own
  names.** Where another database is the one named `primary`, the generated
  files called both of them primary. They now name the first database by its own
  name, as in "## Database Schema: animals (2 tables)". Migration advice for a
  table the database named `primary` holds gave no `--database`, and now carries
  `--database primary`.
- **A `replica` entry is read as Rails reads it.** `replica: "yes"`, or any
  other value Ruby counts as true, marks a replica. The static tier took `true`
  alone.
- **The static tier reads an environment whose whole value is a URL.** A
  `config/database.yml` environment written as one URL string was left out. It
  is now read as that environment's one database.
- **A secondary dump too large to read is named.** It keeps an entry in the
  schema section that gives the reason, and a database whose migrations are
  replayed instead no longer has its existing dump called missing.
- **`rails_onboard` says when a database's dump was not read.** For a secondary
  whose dump is too large to read it said "(0 tables)" and counted the database
  in its summary. It now says "plus the warehouse database (tables not read)",
  and the summary reads "5 tables in 2 databases, the warehouse database not
  read". The unread database is left out of both counts.
- **The performance check covers every database.** Missing indexes and counter
  caches are checked in each database's dump, a finding outside the primary
  names its database, and a database it could not read is listed under "Not
  checked" with the reason.
- **Migration advice counts rows only on the primary.** The row estimate comes
  from the primary database, so a table on another database is no longer given
  the primary's count.
- **A `.rails-ai-context.yml` that holds no settings is reported and
  ignored.** A file that holds a bare string, a list or a number crashed the
  loader with a `NoMethodError`. It now warns on stderr that the file holds no
  `key: value` settings, and reads nothing from it.
- **Of two tools under a built-in's name the server keeps the built-in.** With
  no `skip_tools` entry the warning said it kept the built-in, while MCP could
  serve an app's `BaseTool` subclass under that name. The server now keeps the
  gem's own tool, as the warning says and as the CLI runs.
- **`tool --list` shows the tools the MCP server serves.** A custom tool that
  shares a built-in's name is listed once, and the CLI's single-tool lookup
  picks the tool the server serves while still loading only that tool's class.
- **No answer points at a tool the app turned off.** Every pointer to another
  tool, in `_Next:` hints, fix steps, recovery lines and lists, goes through
  one helper, and a tool `skip_tools` names is left out with its hint. A
  custom tool in a built-in's place is left out the same way, since a hint
  carries the built-in's arguments.
- **The CLI refuses a value a parameter does not take.**
  `rails-ai-context tool schema --format xml` warned on stderr and answered in
  the default format with exit 0, and so did `--limit abc` on a parameter that
  takes an integer. Each now exits 1 and names what the parameter takes: the
  listed values, "an integer", "a string", "an array", or "true or false" for a
  boolean. An empty `--limit=` is refused too. So is `--no-<param>` on a
  parameter that is no boolean, which passed `false` to the tool: `--no-limit`
  answers "**Error:** `--no-limit` is not a valid `limit`. Valid: an integer".
  A `--detail` level a tool does not have still falls back to the default with
  a warning, since every level answers the same question.
- **`tool <name> --help` describes the tool the app serves.** Help read no
  configuration, so `tool config --help` said "Default: app." in an app that
  turned the `app` section off. Inside an app, or with `--app-path`, help now
  reads `.rails-ai-context.yml` without booting. A tool or section `skip_tools`
  turned off is answered as turned off at exit 1, and `tool config --help` says
  "Required: the app section is turned off in this app." when `app` is off.
  Outside an app the output is unchanged. A `skip_tools` set in an initializer
  is not seen without a boot.
- **A call to a skipped tool shows in instrumentation.** Over MCP it left the
  `rails_ai_context.tools.call` payload with no tool name and no error. The
  payload now carries `tool_name` and `error: :tool_skipped`.
- **A model class in a `concerns` directory is listed.** A file in a `concerns`
  directory of a model root holds a model when the class its path names has a
  model superclass. Such a class was missing from the static tier's models, and
  from the booted listing until something loaded it. It is now listed under the
  constant its file declares. A concern module that holds an inner class stays a
  concern, the mixins beside it stay out, and `rails_validate` gives the model's
  file the model checks. On the static tier a class whose superclass is a gem's
  own record base is not listed.
- **`rails_get_context(include:)` lists all twelve keys it takes.** It also
  names a key it does not take, and a key given twice, in any capitalisation,
  runs once.
- **`rails_get_context` says what is not there with a tool turned off.** With
  `rails_get_controllers` in `skip_tools`, an `action` the controller does not
  have is answered "Action 'nope' not found in PostsController. Available:
  create, destroy, ...". With `rails_analyze_feature` in `skip_tools`, a
  `feature` keyword that only model names hold is answered "The model names that
  hold 'comment': Comment."
- **The performance check finds a `has_paper_trail` model's unindexed versions
  table on the static tier.** paper_trail adds `has_many :versions, as: :item`
  when the app boots, so only the booted tier reported
  `add_index :versions, [:item_type, :item_id]`. The static tier now reads the
  macro, and the versions class its options name (`versions: { class_name: ...
  }`), so both tiers give the same finding.
- **A database `rails_query` cannot reach is an error that names it.** A server
  that was down, or a database its server does not hold, came back as an
  ordinary answer headed "Database unavailable" or "Database not found", with no
  database named and advice to try `RAILS_ENV=test`. With or without `database`,
  the answer is now an error that names the database, says what stopped the
  connection and says what to do: start its server or fix its
  `config/database.yml` entry, or run `bin/rails db:create`.
- **A connection lost while a statement runs is answered as one.** On Rails
  7.1 and later the answer is an error that starts "The <name> database
  stopped answering during the query:".
- **`rails_query` refused in production is an error.** With
  `allow_query_in_production` off, the refusal came back as an ordinary answer
  and the CLI exited 0. The text is the same, and it is now an error response
  like the tool's other refusals.
- **A locked SQLite database is answered as locked.** With another connection
  holding the database, `rails_query` answered "Query exceeded 5 second timeout"
  although nothing ran. It now answers "The database is locked by another
  connection, so the query did not run. Run it again when the other connection
  has finished." The query process waits on a lock for 80% of `query_timeout`
  first. The process tells its parent the moment it meets a lock, so the answer
  is the locked one however slow the machine is. A lock met while the connection
  opens, as on the CLI or on a server's first call, gets the same answer.
- **On SQLite a statement sent inside an open transaction reads that
  transaction's rows.** It ran in the query process, which opens the file
  itself, so it answered from committed rows alone. With a transaction open on
  the app's connection the statement now runs on that connection, and the
  answer carries the "ran without a time limit" note.
- **On SQLite a pragma function no longer answers for the wrong connection.**
  `pragma_foreign_keys`, `changes()` and their like answered for the
  connection `rails_query` runs on, which is its own and has values the tool
  set. They are now refused, and the Migration note lists the pragma functions
  that run.
- **On PostgreSQL a wildcard over a partitioned table is filtered in place.**
  `SELECT *` over a partitioned table, or over an inheritance parent, was
  refused with a reason about a CTE or subquery when the table holds a secret
  column. It now runs with that column `[FILTERED]`, also with an expression
  beside the wildcard, as in `SELECT *, id + 1 AS next FROM events`. A whole-row
  read of such a table stays refused when any of its partitions holds a secret
  column.
- **A `rails_query` timeout is an error.** A query that ran past
  `query_timeout` came back as an ordinary answer. With the same text it is
  now an error response, for a query and for `explain: true`: the CLI exits
  non-zero and an MCP client sees `isError`.
- **A guarded read leaves an open transaction as it found it.** On a
  connection already inside a transaction, as in a transactional test,
  PostgreSQL's `SET TRANSACTION READ ONLY` left the caller's transaction
  read-only. PostgreSQL now guards inside a savepoint, and the outer
  transaction stays writable. MySQL and MariaDB cannot make an open
  transaction read-only, so there the statement is not sent: "Query failed:
  MySQL cannot make a transaction that is already open read-only, so the
  statement was not sent. Run it outside the transaction."
- **`rails_query` runs `JOIN ... USING (x, y)` and a row comparison.** The
  column-alias check read `JOIN b USING (x, y)` and `WHERE (a, b) IN (...)` as
  an alias list and refused them.
- **On PostgreSQL a subquery or join that reads no secret column runs.**
  `SELECT (SELECT count(*) FROM users) AS n` was refused when `users` holds a
  secret column, although `count(*)` reads none. It runs now, and so do
  `count(id)`, `max(id)` and `EXISTS (SELECT 1 ...)` in its place. An
  aggregate over a secret column, a whole row and `count(users)` stay refused.
- **On PostgreSQL a quoted mixed-case secret column is filtered in place.**
  `SELECT *` over a table with a secret column such as `"ApiToken"` was refused
  whole, where a lowercase one is filtered.
- **CSV output with no rows is the header row.** `format: "csv"` answered a
  query that returned no rows with the sentence the table format prints.
- **EXPLAIN on MySQL leaves a row with no table out of the scan summary.**
  `explain: true` on a statement that reads no table, such as `SELECT 1`,
  listed a scan of `?`.
- **EXPLAIN on SQLite reads a constant row and an alias for what they are.**
  `explain: true` on `SELECT 1` listed a full table scan of `CONSTANT` with a
  warning, and now shows no scan summary. A table the statement gives another
  name was listed as a table named by its alias, and now reads
  `u (a name the statement gives)`.
- **Only a timeout is reported as a timeout.** `rails_query` read any SQL
  error that mentioned "timeout" as a timeout, so an unknown column named
  `timeout` came back as one. A timeout is now read from the error's class or
  the database's native code, and MariaDB's 1969 counts.
- **MySQL table sizes count base tables only.** The row estimates already did.
- **An `explain: true` failure is an error.** A failing EXPLAIN, or one asked
  of a statement other than SELECT or WITH, came back as an ordinary answer.
  The CLI now exits non-zero and an MCP client sees `isError`. Asked of
  another statement it answered "EXPLAIN only supports SELECT queries." and
  now answers "`explain: true` takes a SELECT or WITH statement and explains
  it.", with "The statement is already an EXPLAIN." in front when it is one.
- **An SQL error no longer ends in a colon.** Rails ends an error's first line
  with a colon where the statement follows, and `rails_query` printed it.
- **`rails_query` runs a string literal that only reads like a refused
  phrase.** The `OR 1=1` check is gone: the caller writes the whole statement,
  so it protected nothing and refused `LIKE '%OR 1=1%'`. On PostgreSQL a
  locking clause is read with literals masked, since its read-only transaction
  refuses a locking read, so `'%ready for update%'` runs there. MySQL's
  read-only transaction allows `FOR SHARE`, so there and on SQLite the raw
  text still decides.

## [5.35.0] - 2026-10-12

### Added

- **Copy-paste prompts.** `docs/PROMPTS.md` holds a prompt for every way
  to set the gem up, change it, upgrade it, fix it and remove it, plus
  prompts for daily work. Paste one into Claude Code, Cursor, GitHub
  Copilot, OpenCode or Codex CLI and it runs the install in its own shell.
  Prompts cover the Gemfile and standalone installs, the three setups, a
  team, a folder of apps, a private setup, a try-out, HTTP, Ruby in Docker
  and MCP clients the gem writes no config for.
- **Every install question has a flag.** `init` and the install generator
  take `--tools claude,cursor` (or `all`), `--mcp`, `--cli`, `--prune`, and `init`
  takes `--defaults` too; the generator also takes `--hook`. With them an AI
  tool or a script runs the install to the end with nobody at the keyboard.
  A flag the install cannot read, such as a tool name it does not know,
  `--cli` with `--mcp-only`, or a flag the generator does not have, stops it
  with exit status 1 before anything is written. Only `--prune` removes
  files: a dropped tool's, the gem's MCP entries on a switch to the CLI
  setup, the generated context files on a switch to the MCP-only setup, and
  legacy files.
  ADR-0007 records the design.
- **`rails-ai-context uninstall`.** It removes each AI tool's context files
  and MCP entries, `.rails-ai-context.yml`, `.ai-context.json`, the
  initializer, the `.gitignore` lines and the pre-commit hook it installed,
  and keeps what you wrote: your lines in a shared `CLAUDE.md`, other
  servers in an MCP config, a hook you changed. It names a
  `mount RailsAiContext::Engine` line instead of editing routes, works in a
  folder of apps, and needs no boot.
- **`rails-ai-context mcp-entry`.** It prints a server entry for an MCP
  client the gem writes no config for (Claude Desktop, Windsurf, Zed, a
  JetBrains IDE), with the Ruby binary, the executable and the app by their
  full paths and the gem environment beside them, so it starts from
  whatever folder the client uses.

### Changed

- **A re-run's default is what the app has.** An empty answer, or
  `--defaults`, on a re-run keeps the recorded AI tools and setup. It used
  to take all five tools and the MCP setup, so running the install again to
  repair a CLI or MCP-only install switched it. A first install's defaults
  are unchanged, and `--mcp` names the MCP setup outright. In a folder of
  apps that recorded different setups, `--defaults` asks for a setup flag
  instead of picking one.
- **Switching to the MCP-only setup offers to remove the generated context
  files.** Nothing refreshes them once the install writes none, so they
  went stale; the question lists them, `--prune` answers yes, and the lines
  you wrote stay.
- **The install summary names each AI tool's next step.** It said the MCP
  config was "auto-detected on project open" with "no manual config
  needed", but every tool holds a project's server back until you approve
  it (Claude Code), turn it on (Cursor), trust the folder (VS Code, Codex
  CLI) or restart (OpenCode). The summary now says which, per tool.

## [5.34.1] - 2026-10-12

### Changed

- **The repository tracks `CLAUDE.md`.** It points at `AGENTS.md`, and the
  gem ships it beside the `AGENTS.md` and `CONTEXT.md` it already shipped.
  The code is v5.34.0's.
- **The glossary defines strong params and notable gems.** `CONTEXT.md` says
  what makes a method strong params and which gems count as notable, and
  ADR-0006 records why a strong params call is read as the method Ruby
  would run.

## [5.34.0] - 2026-10-12

### Security

- **A tracked log's diff hides its credentials.** `rails_review_changes`
  read a `.log` file's diff as source, which filters a Bearer or Basic value
  only at 16 characters, so a short one showed in clear. A log file shown as
  a file, logrotate's dated and `.old` ones and a `.log.bak` included, now
  gets what `rails_read_logs` filters.
- **A Digest or Token Authorization header is filtered with all its
  parameters.** A Digest header in a log kept its `response=` hash, also
  inside an inspected hash whose value escapes its quotes, and a Token
  header kept every parameter after `token=` (and came out as
  `Authorization: [FILTERED]]` when unquoted).
- **An Authorization value after an unquoted name and `=` or `=>` is
  filtered.** A log line from an env dump (`HTTP_AUTHORIZATION=Basic ...`)
  or a debug line (`Authorization => Bearer ...`) kept a short credential in
  clear, in `rails_read_logs` and in a tracked log's diff. A switch's value
  (`skip_authorization = true`) stays, and in a query string only the value
  goes.

### Added

- **A static model answer names the plugin patch modules it did not read.** An
  app plugin that adds to a core model through its own DSL (`patches
  %i[WorkPackage]`, which includes `<Plugin>::Patches::WorkPackagePatch` in
  `to_prepare`) gave a `rails_get_model_details` answer with none of what the
  patches add and no sign anything was left out. A module named
  `*::Patches::<Model>Patch` in the app's, its code roots' or its in-repo
  gems' `lib` is now named in one `[UNAVAILABLE]` line, the way
  `rails_get_controllers` names an included module it did not read.
- **`rails_get_model_details` names each `has_attached_file` attachment
  under Macros.**
- **The controller listing marks `permit!` and names a parent's strong
  params.** The listing marks `permit!` as the per-action view did, and
  strong params a parent controller in the app defines are listed with the
  parent named, unless the controller defines an instance method of that
  name itself.

### Changed

- **Notable gems are the ones the app names, and a Rails framework only when
  the app loads it.** Every lockfile entry counted, so `onboard`, the gems
  tool and the context files listed `activestorage` for an app that leaves
  `active_storage/engine` commented out (it is in the lock because `rails`
  pulls it in) and `jwt` for an app that only has it through oauth2 and
  googleauth. A notable gem now counts when the Gemfile names it, when a
  gemspec or path gem the Gemfile pulls in depends on it, when it is a Rails
  engine or OmniAuth that another gem brings in (gds-sso mounts OmniAuth in
  the app), or, for a framework `rails` pulls in, when
  config/application.rb loads it (`rails/all`, its railtie, or a
  `config.<framework>` line). Rails 6's `sprockets-rails` is one of those
  frameworks; on Rails 7 and later a gem that pulls it in loads it, so it
  counts.
- **Static routes leave out a block from a routing method they cannot read,
  and say so.** A route drawn inside a method the app defines (a helper
  that wraps `scope(path: "api/v1", module: "api/v1")`, versionist's
  `api_version`) was drawn at the top level, so `rails_get_routes` gave a
  two-route controller seven routes it does not have and gave the namespaced
  controller none. Such a block is now counted among the constructs not
  expanded, and a controller with no route says one may be missing behind
  them. Blocks that draw in place are drawn as before: Rails'
  `constraints` and `defaults`, Devise's `devise_scope` and
  `authenticate`, and route_translator's `localized`; Rails' `nested` block
  is drawn under its parent's path.
- **Strong params are the methods that return permitted params.** Any `def
  *_params` was listed, so a method that builds associations counted while
  `article_params_json`, which calls `permit`, did not. A method named
  `*_params` now counts when it calls `permit`, `permit!` or `expect` on
  params (directly, through a local or an ivar, on each item a block walks, or
  on `ActionController::Parameters.new`), or when what it returns comes from
  `super` (`super.merge(...)`), another strong params method (a call runs the
  nearest class's method of that name, so one the controller or a parent class
  defines counts whatever its name, such as `params_slice`; any other named
  `*_params` or `permitted_*`, such as a concern's or Pundit's
  `permitted_attributes(@post)`; and Devise's `devise_parameter_sanitizer`),
  or a call given the whole params
  (`PermittedAttributes::Enterprise.new(params).call`); a `before_action` that
  writes into another one's params is not one. A method of any other name
  counts only when it returns the permitted params themselves, through a
  local, an `if`, a `case` or an explicit `return`, so a helper that permits
  to build a URL, or to read one value, is left out. An action that permits
  inline is left out, a public `*_params` helper is kept, `permit!` on a
  `slice` lists the keys it slices, a computed filter (`settings_attributes:
  UserSettings.keys`) is shown as written, not as a scalar, and a key
  `require` computes is not printed as one.

### Fixed

- **A primary key's function default shows.** `id: :uuid, default: -> {
  "gen_random_uuid()" }` on a `create_table` line gave the `id` row an empty
  Default in `rails_get_schema` and `rails_get_model_details`, booted and
  static, which reads as "no default". The booted tier now reads a column's
  `default_function`, leaving out only a serial column's own sequence as
  the dump does, and schema.rb, structure.sql and the migration replay give
  the key the default its line declares.
- **Two bare `validates_with` lines are both listed.** The second one was
  dropped because the two shared a dedup key with no validator class in it.
- **A `validates_with` class a concern nests is listed once.** The source
  name `DateValidator` never matched the class Ruby resolves,
  `DateValidation::DateValidator`, so reflection listed it again and the
  validation count was one too high.
- **A model whose table the database lacks is not marked verified.**
  `rails_get_model_details` printed `[VERIFIED]` and `**Table:** \`tags\``
  for a model with no `tags` table, and `onboard` and the context files
  named the table too. Each now says `` `tags` not found `` where a live
  listing lacks the table, and the tool guide's examples pass over such a
  model. A database read from its dump, a secondary one included, is not
  taken at its word, since a dump can leave out a view, and nor is the
  primary's listing for a model on a connection of its own.
- **Callbacks on a chain a library defines are listed.** Paperclip's
  `before_file_validate` and `after_post_process` were missing from
  `rails_get_model_details` and `rails_get_callbacks`, booted too, because
  only Active Record's own callback names were read. A call on a chain the
  booted model really has, or one `define_model_callbacks` in the same file
  declares, is now listed.
- **A macro inside `translation_class.class_eval` is not the model's own.**
  It is listed under "Declared on another class", as one in a concern's
  `translation_class.instance_eval` already was; two declared on one line
  are both listed, and a modifier's condition is not listed as one.
- **The static tier keeps a model whose parent comes from a gem.**
  `class Tag < ActsAsTaggableOn::Tag` was "Model 'Tag' not found". A class
  in app/models on a parent the app does not define is now a model when a
  database's dump holds a table it would read, one of the parent's names
  (`ahoy_messages` for `EmailMessage < Ahoy::Message`) or its own, the
  primary's first, and, with no schema to ask or another database's dump
  not on disk, when it declares associations or scopes. Wherever the schema
  can be read, an ActiveHash class that declares `has_many` stays out, and a
  class on a framework class (`ActiveRecord::Relation`) is never one. The
  table comes from the parent as Rails' single table inheritance decides, or
  a line says the parent sets it.
- **A filtered routes answer names the other paths an engine is mounted
  at.** An engine mounted three times showed only its first mount and that
  mount's helpers.
- **Migration replay applies `change_column`'s options.** `null:`,
  `default:`, `limit:`, `precision:` and `scale:` given to `change_column`
  were dropped, so a column relaxed to `null: true` stayed NOT NULL. The
  replay now records the sizes a migration declares as the dump writes
  them: an integer limit picks smallint or bigint on PostgreSQL and MySQL,
  a datetime keeps any precision but the default 6, MySQL sizes a text or
  blob by its limit, and a size the dump leaves out stays out. A type-only
  `change_column` keeps null and default on PostgreSQL and MySQL and resets
  them on SQLite, as each adapter does.
- **Migration replay keeps a partial index's condition.** A Symbol
  `where: :schedule_manually` and the `where:` of a `t.references ...,
  index: { where: ... }` were dropped, so a partial index read as a full one.
  An index's `using:`, `order:`, `opclass:` and the rest are kept too.
- **A gem installed under the app root is not the app's code.** With the
  bundle in vendor/bundle, `onboard` listed a gem's ActiveJob class
  (`Chewy::Strategy::ActiveJob::Worker`) as the app's background job.
- **The engine works in an app with an `AI` or `MCP` acronym.** The app's
  loader and router camelize with the app's inflections: `inflect.acronym
  "AI"` made Zeitwerk expect `RailsAIContext::McpController` and
  `inflect.acronym "MCP"` `RailsAiContext::MCPController`, so
  `bin/rails zeitwerk:check` and any eager load failed once the gem was in
  the Gemfile; the mounted endpoint answered with an error (a 404 on Rails
  7.0 after the first request), and a production boot with eager loading
  failed. The controller is now kept out of the app's loader and routed as
  a class, which `bin/rails routes` shows as an inline handler.
- **`rails ai:context` runs in an app with its own top-level
  `print_result`.** The gem's rake helpers were top-level methods guarded by
  `unless defined?`, so an app's `print_result` in lib/tasks ran instead and
  the task aborted. They now live in a module.
- **A byte-size label does not depend on the app's I18n.** `rails_read_logs`
  threw its whole answer away when an app's I18n backend raised after a failed
  boot (a backend that queries the database), and `rails_runtime_info` and
  `rails_get_test_info` could do the same.
- **The static fallback loads after a Bundler.setup that failed part way.**
  An app that activates a gem before `bundler/setup` (one app's
  `require "sassc-embedded"`) at a version its lock does not pin made
  Bundler raise after it had marked activesupport loaded but before it added
  the load paths, so the standalone CLI and `serve` died with `cannot load
  such file -- active_support/core_ext/string/inflections` instead of
  serving static answers.
- **The controller count is the app's own, the same from rake and from the
  generator.** A gem's controller was listed whenever something had loaded
  it, which flipflop's dashboard does in a generator boot and not in a rake
  one, so the install wrote "Controllers (99)" and `rails ai:context` wrote
  "(97)" and `ai:doctor` called the files stale. A `*_controller.rb` that
  declares only a module was listed as a controller too, and one that names
  another controller (`GoogleController = OAuth2Controller`) is listed as
  its alias, with its actions.
- **A module in app/policies is not a policy.** `onboard` counted
  `module Authorizer`, which nests a helper class, among the Pundit
  policies. A policy is now the class its file is named for.
- **`rails_review_changes` does not count the install's context files as
  code.** `app/models/AGENTS.md` was "1 model" and
  `app/controllers/AGENTS.md` "1 controller".
- **Statements on one line replay in source order on every platform.** Ruby's
  sort is not stable, so with a dozen statements in a migration a one-line
  `change_table(:t) { |t| t.change ... }` could apply its `t.change` before
  the block opened and lose it, and on Windows it did. A route with many
  paths drew them in the same unordered way.
- **Ties keep their order in every list.** Where two entries sort equal, the
  answer depended on the platform's sort: `onboard`'s key flows and
  `rails_get_conventions`' key directories could name different controllers
  and folders, `rails_validate` named a different five Brakeman warnings,
  `rails_search_docs` a different top five, and helpers, tables, queues,
  N+1 risks, security warnings, SQLite table stats, shared examples and a
  session's queries came out shuffled. A one-line `create_table` in a
  schema.rb that also holds a `# Could not dump table` comment gave its
  columns to the wrong table.

## [5.33.0] - 2026-10-11

### Security

- **Redaction filters a secret passed as a flag, set under a dashed header
  name, or sent after an auth scheme.** Every tool that shows the app's
  source returned `mysql --password=...`, `-- --token=...` and
  `redis-server --requirepass=...` with the value in place, since a dash
  before the name hid it; `{ "X-Api-Key" => "..." }`,
  `req["X-Api-Key"] = "..."` and `"x-auth-token": "..."`, since the dashes
  hid the secret word; and `conn.headers["Authorization"] = "Bearer ..."`
  and `{ "Authorization" => "Basic ..." }`, since "Authorization" is no
  secret word. A flag's value is now filtered as any `NAME=value` is, with
  Redis's `requirepass` and `masterauth` among the password names and a
  regex that names the flag (`/--password=.+/`) left as code; a quoted name
  joined by dashes reads as the name it spells with underscores, so
  `"Content-Type"` and `"X-Request-Id"` stay; and the credential after
  `Bearer`, `Basic` or `Token` goes, the scheme kept, when it is 16 or more
  letters and digits, both, read past a UUID's dashes and base64's `+`,
  `/` and `=`, so `Bearer #{token}`, `Bearer YOUR_TOKEN` and
  `Basic realm=...` stay. `rails_read_logs` kept a `Basic` credential after
  `Authorization: `, the whole header when it was quoted, a hash or JSON
  key or `HTTP_AUTHORIZATION`, and a dashed header key's value in a logged
  hash (`{"X-Api-Key"=>"..."}`); each is filtered now. A Stimulus target,
  action, controller, outlet or class is read as a descriptor, so
  `data: { password_visibility_target: "input" }` keeps its value.
- **Redaction filters the password Postgres, mysql and redis-cli read from
  the environment, a camel-cased secret name, and a flag's secret given as
  the next word.** A password word counted only as a part of a name between
  underscores, a secret word only in snake case, and a flag's value only
  after `=`, so `PGPASSWORD: ...` in a compose file, `PGPASSWORD=... psql`
  in a script, `ENV["PGPASSWORD"] = "..."`, `MYSQL_PWD` and
  `REDISCLI_AUTH`, `const accessToken = "..."`, `{"clientSecret": "..."}`,
  `secretAccessKey: "..."` and `redis-server --requirepass ...` in a
  Procfile kept their values, in source and in a log line alike. A long
  password word that ends a name now reads with a name joined on before it
  (`PGPASSWORD`, `dbpassword`, `userPassword`; not `ONEPASSWORD_VAULT`),
  the two client variables as password names, a camel-cased name with
  `Secret` or `Token` among its words as a secret's (`accessToken`,
  `jwtSecretKey`), as `apiKey` already was a key's, and the word after a
  secret-named flag, bare or quoted, as its value when it has a digit. So
  `the --password option`, `--token TOKEN`, `--password $DB_PASSWORD`, a
  `--no-password` switch, a path (`--private-key ~/.ssh/id_ed25519`), a
  file or an id (`--token-file`, `--secret-id`) and BuildKit's
  `--secret id=...,env=...` stay as written, as do a switch's value
  (`showPassword=false`) and a value that is its key's own name
  (`currentPassword: "current_password"`).
- **Redaction reads a long word in time that grows with its length, not its
  square.** A call's receiver was tried from every character of a run of
  letters, digits and dots, so filtering a line holding a 16 KB hex string
  took 1.5 to 2 seconds on Ruby 3.1 and 3.2 and a 64 KB one over 20; on
  Ruby 3.3 and later a 1 MB one took 2.5 seconds, past the one second a
  Rails 8 app gives a regular expression, and the tool answered with that
  error. A name was split at every underscore of a long word holding a
  secret word in many of its parts, and a path check retried from every
  slash. The receiver is now read from where its run starts, a name is taken
  whole, and a path's first segment at once: each of those lines takes a
  fraction of a second.
- **`rails_get_view` filters the secrets in a controller's full listing.**
  `controller:"posts", detail:"full"` printed each template and partial as
  written, `<% api_key = "..." %>` and a `render` call's `token: "..."`
  among them, while the same template read by `path:` and every layout had
  them filtered. Each file in the listing is now filtered as one read by
  path is, a mailer's views (`controller:"user_mailer"`) included.
- **`rails_security_scan` shows a warning's code as the file has it.** At
  `detail:"full"` the code was Brakeman's own line, which writes the value
  of each variable and constant it can follow in place of the name: a token
  assigned to `api_token` on the line above, or to a constant in an
  initializer, sat in the `system(...)` call as a bare literal, with no name
  left for the redaction to know it by. The answer now shows the statement
  the warning names, read from its file and filtered as every other slice of
  the app's source is: a call written across lines whole, up to 12 lines,
  and a template's line fenced as the template it is. A warning in a file
  the tools may not read shows no code.
- **`rails_search_code` in trace mode checks its `path` like every other
  mode.** `match_type: "trace"` joined the path to the root unchecked, so
  `path: "../../elsewhere"` searched outside the app and printed the source
  it found there.
- **A directory linked in from outside the app's git repository is not
  read.** A walk or a pack follows a directory link only into the work tree
  holding the app (into the app root outside a repository); a pack linked
  from anywhere, a home directory included, used to be read.
- **`rails_review_changes` hands git a commit, never the caller's ref.**
  The ref went to `git diff` and `git log` as an argument, and one that
  starts with a dash is read as an option: `ref: "--output=<path>"` made
  the read-only tool write the diff to any path the caller named. A ref now
  has to name a commit, and git sees that commit's SHA. A ref that starts
  with a dash is refused, and one that names no commit says so, where it
  answered "No changes found".
- **`rails_review_changes` filters the secrets in the diffs it shows, and
  shows no line of a sensitive file.** Each file's diff was printed as git
  gave it, so a key, token or password a change added or took out reached
  the caller whole, as no other tool's source did, and so did every line of
  a changed `config/database.yml`, `.env` or key file. A diff's lines now go
  through the same redaction, read as the file they come from, a hunk
  header's line and a removed validation's included, and a file on
  `sensitive_patterns` is listed with its line counts alone.
- **Redaction reads a secret a YAML or JSON file names on another line,
  and a YAML key written as a symbol.** Heroku's app.json gives a
  variable's value under its name (`"STRIPE_SECRET_KEY": { "value": "..." }`),
  render.yaml and a Kubernetes manifest under a sibling (`- key:
  CLIENT_SECRET` over `value: ...`), and config/sidekiq.yml writes its keys
  as symbols (`:password: ...`); every tool that shows a file kept each of
  those values. In a YAML or JSON file read whole, a `value` under a
  mapping a secret's name names is now filtered, a boolean and the next
  entry's value kept, and a symbol key reads as its name.
- **The gems section names a git source without its credentials.** A
  Gemfile's `git: "https://user:token@host/..."` went into the gems answer,
  the `rails://gems` resource and `.ai-context.json` as written. The URL now
  passes through the redaction a source line does, so its userinfo, or a
  token format in its place, reads `[FILTERED]`.
- **The context file names a Procfile's commands with their secrets
  filtered.** Each command went into the DevOps section as written, so
  `redis-server --requirepass ...` or `DB_PASSWORD=... bundle exec sidekiq`
  reached `.ai-context.json`, which `rails ai:context` asks the team to
  commit. A command now passes through the redaction a Procfile line read by
  any tool does.
- **`rails_get_edit_context` names an endless method without its body, and
  looks for `near` in what it shows.** The line above the code quoted the
  enclosing method's line as written, and an endless method's line is its
  whole body: `def headers = { "Authorization" => "Bearer ..." }` printed
  the credential the code under it had filtered. And `near` was looked for
  in the file as written, so a guess at a secret's start brought back the
  window where a wrong guess said "not found". The label is now built from
  the filtered lines, an endless method named alone, and `near` is matched
  against the lines as they are returned.
- **`rails_query` never serialises a whole row.** On PostgreSQL,
  `row_to_json(users.*)`, `to_json(u)`, `u::text`, `array_agg(u)`,
  `json_agg(u)`, `hstore(u)`, `ROW(u.*)`, `format('%s', u)` and a bare
  `SELECT u FROM users u` returned every column, password digests and
  tokens included, since no column name appeared for the checks to catch.
  A query is now planned first with `EXPLAIN (VERBOSE, FORMAT JSON)` in the
  same read-only transaction - planning only, nothing runs - and refused
  when the plan reads a whole row of a table that has a sensitive column,
  or uses a sensitive column other than as a plain output column. A
  whole-row read of a table with no sensitive column still works.
- **A sensitive column cannot leave through an alias, an expression or a
  view.** `SELECT api_token AS c`, `upper(api_token)`,
  `json_build_object('t', api_token)` and `(SELECT api_token FROM users
  LIMIT 1) AS leaked` reached the result under a name the redaction did not
  recognise. One rule now decides what is sensitive - a configured or
  built-in redacted name, an `encrypts` column, or the result heuristic,
  minus `query_allowed_columns` - and a query naming any real sensitive
  column of the schema is refused before it runs, on every adapter, as is
  a column-alias list (`t(a, b, c)`) that would rename a wildcard's
  columns. Rails' own bookkeeping tables are left out of that set, so
  `ar_internal_metadata.key` does not make the word `key` refused, and on
  PostgreSQL a name inside a string literal (`LIKE '%secret%'`, a JSON key)
  is data, allowed only when the query's plan was read and cleared. On PostgreSQL the result is also redacted by where each column
  comes from, so a view that renames `api_token` to `t` returns
  `[FILTERED]`, and a sensitive column passed through a materialized CTE, a
  subquery or a set operation, where its origin cannot be pinned, is
  refused.
- **`rails_query` refuses every spelling of UNION.** The check matched
  only `UNION SELECT` and `UNION ALL SELECT`; MySQL and MariaDB also take
  `UNION DISTINCT SELECT` and a parenthesised `UNION (SELECT ...)`, and
  either one returned another table's rows under the first SELECT's
  column names - a password digest under `posts.user_id` - past the
  redaction that reads names. Any UNION is refused now, on every adapter,
  with that reason, where it was called an "SQL injection pattern".
- **Session- and server-affecting functions no longer run under the
  read-only transaction.** `pg_terminate_backend`, `pg_reload_conf`,
  `pg_stat_reset*`, `pg_advisory_lock*`, `set_config`, `pg_notify`,
  `txid_current`, the replication and WAL-control functions, and MySQL's
  `GET_LOCK` / `RELEASE_LOCK` / `IS_FREE_LOCK` passed `SET TRANSACTION READ
  ONLY` and left their effect - a terminated backend, a held advisory lock -
  on the pooled connection. A name list refuses the known ones on every
  adapter, and on PostgreSQL any VOLATILE function outside a short harmless
  list (`random`, `clock_timestamp`, `gen_random_uuid`, `pg_sleep` and its
  variants) is refused from the plan, closing the family without a list
  that has to grow.
- **The endpoint inside the app refuses outside development and test
  unless the app opts in.** The mounted engine and `auto_mount` answered
  every tool to whoever could reach a production or staging app. Both now
  answer 403 with a JSON-RPC error that names the environment and the
  setting, and log the refusal once per process;
  `config.allow_http_in_production = true` lets them answer, for an
  endpoint behind the app's own authentication. Doctor's "MCP HTTP
  endpoint" check fails `auto_mount` with it on and warns for the engine.
- **No walk follows a symlink out of the app.** `rails_get_stimulus`
  parsed a controller linked in from outside the app and printed its
  targets and values, and so did the view, layout, partial, helper,
  JavaScript, locale, environment-file, seed and concern scans and the
  booted source reads. A file whose real path is outside the app is now
  neither listed nor read, unless it sits in a directory the app links in,
  such as a pack.
- **A log, partial or concern refused on policy is an error result.**
  `rails_read_logs file:`, `rails_get_partial_interface partial:` and
  `rails_get_concern name:` answered "not found" for a file that links out
  of the app, and their lists still offered it. They now answer `Path not
  allowed: <name>` with `isError: true` (exit 1 on the CLI), no list offers
  a refused entry, and `rails_diagnose` returns its diagnosis for a refused
  `file:` as an error result.

### Added

- **`rails-ai-context init` sets up a folder of apps.** Run in a folder that
  is no app but holds apps one or two levels down - the folder an editor or
  agent is often opened at - it asks once and sets up every app: each keeps
  its own `.rails-ai-context.yml` and context files, generated by the install
  that app's server runs, and the folder's MCP configs get one server per
  app, `rails-ai-context-<app folder>`, pointed at it with `--app-path`
  (#429). Paths stay relative so a committed config works on every machine,
  spelled from `${workspaceFolder}` for Cursor and VS Code, which name the
  folder their config sits in. Each app keeps its own install form, decided
  from its own Gemfile.lock, and an in-Gemfile app's entry sets
  `BUNDLE_GEMFILE` to the Gemfile its bundle reads: its own (a linked one by
  the link's name), else the shared one its `config/boot.rb` names, else the
  one `bundle exec` run inside the app would find. A bare
  `rails-ai-context` entry left in the folder is replaced, a re-run drops
  the entry of an app whose folder is gone or that the gem renamed, removal
  and cleanup take every `rails-ai-context-*` entry that runs the gem's
  server (a hand-made one that does not stays, and so does an entry with no
  command, an HTTP one, under either name), `--app-path` naming a folder of
  apps sets that folder up, and `doctor` inside an app finds the folder's
  config one or two levels up, says when one there does not parse, and
  checks each Codex env snapshot in it. `init` warns when an app declares a
  Ruby other than the one the folder runs. See ADR-0005 for what each AI
  tool does with a server's working directory, and why.
- **`RAILS_AI_CONTEXT_SERVER_NAME`** names the server, for one process, in
  place of the default `config.server_name`; a name the app configured wins.
  A workspace entry sets it to put its app first: VS Code names every tool
  after the announced name and keeps 13 characters of it, so every app's
  tools would otherwise start `rails-ai-cont`. An app whose bundle pins an
  older gem ignores the variable and starts.
- **CONFIGURATION.md lists the environment variables the gem reads**, among
  them `RAILS_AI_CONTEXT_BOOT_TIMEOUT`, which appeared only in error
  messages.

### Fixed

- **`rails_security_scan` echoes a long file or check name shortened.** A
  100,000-character `files` entry came back whole in "File(s) not found"
  and in the scope of a clean answer, and a long `checks` entry came back
  whole in brakeman's "Could not find specified check", from the scan in
  this process and the one outside the bundle alike. Each now shows its
  first 80 characters and its length. A check name brakeman does not know
  is answered the same from either scan - "Brakeman scan failed: Could not
  find specified check" - where the scan outside the bundle told the caller
  to add brakeman to the Gemfile - and a `files` path that names nothing is
  answered before the scan, which on a large app takes minutes, not after it.
- **A call sees an edit inside a directory the app links in from its
  repository.** The check each call makes for edits stopped at the link, while
  the readers walk through it, so with `app/javascript/controllers/shared`
  linked to a monorepo's shared controllers, `rails_get_stimulus` answered
  from before an edit there until `cache_ttl` ran out, 60 seconds by
  default, and `rails_search_code` already read the edit. The check now
  follows such a link as the readers do: only into the app's repository,
  never back up over the tree it walks, each linked directory once, so a
  link that leads round in a circle ends. Where a link leads is asked at
  every check, so one whose directory appears later is followed too. The
  fuller check that runs once `cache_ttl` is out follows a linked directory
  whatever its name, where it asked only a name with no extension
  (`billing.v2` was passed over).
- **The pre-commit hook no longer stops a commit for JavaScript the app's
  own toolchain compiles.** `rails_validate` failed a Flow file
  (`Typed.js:3:21: SyntaxError: Unexpected token ':'`), a MobX store's
  decorators (`Invalid or unexpected token`) and any syntax a Babel config
  adds, since node parses none of them. A decorator is now skipped as JSX
  is, naming its line. A file that declares Flow (`// @flow`), or one Babel
  compiles - a `babel.config.*` or `.babelrc*` file, or a `"babel"` key in
  `package.json`, in its folder or one above it up to the top of the
  repository - is skipped with node's error named beside it, since that may
  be the toolchain's syntax or the file's own mistake. Type annotations in a
  `.js` file nothing compiles, and a plain syntax error, still fail.
- **A `doctor` fix typed in a folder inside the app runs there too.** From
  `blog/app/models` the fixes were the ones for the app's root:
  `bin/rails db:prepare` was no file there, and `git rm --cached .env`
  matched nothing. A command now goes to the root first - `cd ../.. &&
  bin/rails db:prepare`, `git -C ../.. rm --cached .env`, `rails-ai-context
  --app-path ../.. init` - and a `.gitignore` to edit, a config to make
  valid and the engine a task runs in are named from where `doctor` was
  typed; the report still names the app's files from its root. The binary
  tells the bundle's copy it hands the run to where it was typed, and
  `rails ai:doctor` reads it from the shell's `PWD`, since Rails' `rails`
  command and rake move up to the root before the task runs.
- **`doctor` gives the edit by hand the install gives for a config the
  install leaves as it is.** For a `.vscode/mcp.json` holding comments it
  said to run the install, which left the file as it was and said to add
  the entry by hand, and `doctor` then said to run the install again. It
  now names the entry to add, as the install writes it (`Add
  {"servers":{...}} to .vscode/mcp.json by hand`), for VS Code's and
  OpenCode's configs, a workspace's included. For a Codex entry kept as an
  inline table or with dotted keys, a stale env snapshot in one included,
  it names the table to write by hand, where an entry the install had to
  rewrite sent the reader back to the install too; and it asks for a JSON
  config that is not UTF-8 to be saved as UTF-8 before the install runs,
  as the install now does too, where it said to add the entry by hand to a
  file JSON still could not read.
- **On Windows the MCP configs start the server through `cmd /c`, and
  `doctor` reads a config for the platform it runs on.** A gem's executables
  on Windows are batch files (`bundle.bat`, `rails-ai-context.bat`), which
  Claude Code, Codex and the other clients that start their server without a
  shell do not run, so no entry the install wrote started there. Each entry
  is now `cmd /c bundle exec rails-ai-context serve` (`cmd /c
  rails-ai-context serve` standalone) on Windows - `cmd.exe` is a program
  every client starts, and it runs the batch file - and stays as it was on
  macOS and Linux. A config may be committed, so `doctor` fails a `cmd /c` entry on
  macOS and Linux, where there is no `cmd`, and on Windows warns about a
  bare entry whose command PATH finds only as a `.bat` or `.cmd`; running
  the install again rewrites either for the machine it runs on. A team on
  both keeps the MCP configs out of git, or runs the install on each machine.
- **The pre-commit hook is written with plain newlines on Windows**, where
  the generator wrote it in text mode, so each line ended in CRLF and the sh
  that Git for Windows runs a hook with read the CR as part of every
  command. The stdio server ends each JSON-RPC frame with a plain newline
  there too, rather than the CRLF a text-mode stdout writes.
- **`doctor` reads PATH on Windows**, where the variable is named `Path`:
  the copy of the environment it reads from before Bundler's changes is a
  plain Hash, which asked for `PATH` found nothing, so every MCP config's
  command read as not on PATH there.
- **`doctor` and `search_code` find ripgrep on Windows**, which has no
  `which` to ask, so ripgrep read as missing there and every search took the
  slower Ruby path. PATH is searched in Ruby now, with Windows' `PATHEXT`
  extensions, and `doctor`'s fix names `winget install
  BurntSushi.ripgrep.MSVC`. ripgrep is told to separate paths with `/`, since
  on Windows it joins the files it finds with backslashes, which neither the
  app root nor the sensitive patterns that keep a file out of the answer
  (`config/database.yml`) would match.
- **A Windows path that starts with a drive is read as absolute.** Every
  check for an absolute path looked for a leading `/`, so on Windows
  `C:/...` passed as relative: the context the app commits could carry a
  path under the developer's home directory, an engine or code root outside
  the app was looked for inside it, and a tool handed `C:/Windows/win.ini`
  did not refuse it as the absolute path it is. A failing tool's `At:` line
  split its frame at the drive letter's colon and so named the file by its
  whole path, and `doctor` named an absolute SQLite path from database.yml
  as though it were relative to the app.
- **A file whose lines end in CRLF, as a Windows checkout's do, is read and
  written in them.** `search_code` ends a line before its CRLF, so `end$`
  finds a line that ends `end` (it matched no line of such a file) and
  `\s$` no longer matches every one. The initializer's `config.ai_tools`
  line was not found or inserted in a CRLF initializer; a context file's
  managed block was written in LF beside CRLF text, leaving a blank line
  under its END marker on every run; and the CRLF pre-commit hook an
  earlier version wrote on Windows, which sh cannot run, read as changed by
  hand, so the install never rewrote it.
- **On Windows the stdio server keeps its stdout across Bundler's re-exec.**
  Windows has no `exec`: Ruby starts the new image as a child that inherits
  the standard handles and no other, so the descriptor the server saved its
  real stdout on was lost, and a server whose app pins another Bundler
  answered its client nothing. An exec inside the boot now puts the real
  stdout back first.
- **On Windows `security_scan` stops a run that does not end**, where
  sending it TERM raised `EINVAL`; the run is stopped with KILL alone there.
  A `search_code` pattern longer than Windows takes on a command line (about
  32,000 characters) is searched in Ruby, where the error answered with the
  whole command line, pattern and all.
- **On Windows an app whose `app/` is a directory link holds source.** The
  check for Ruby files under `app/`, which decides that a tree with no
  `config/` is an app to read from source (an engine's root, a command run
  with `--no-boot`), walked in through a trailing separator. That follows a
  link on macOS and Linux; Windows' `lstat` answers for the link itself, so
  the walk found nothing there and the command said no Rails app was found.
- **"No Rails app found in" names an `--app-path` as it was typed**, as the
  hint under it does, where it named the folder through any symlink on the
  way (`/private/var/...` for `/var/...` on macOS). The warning that an app
  boots against another bundle under `bundle exec` is printed only where
  there is an app to boot.
- **A stdio server whose app hangs while booting answers its client within
  about 21 seconds, from the static tier.** A stdio client waits about 30
  seconds for `initialize` (Claude Code, the MCP Inspector) and `serve` gave
  the boot 60, so an initializer blocked on a service that was down never
  reached the static tier for a real client. `serve` over stdio and
  `rails ai:serve` now give the boot 20 seconds unless
  `RAILS_AI_CONTEXT_BOOT_TIMEOUT` says otherwise; `rails ai:serve`, which
  has no static tier, exits with the boot's error while the client still
  listens. Other commands keep 60.
- **A call sees every edit made before it, with live reload or without.**
  Inside `cache_ttl` the cache was served without asking whether files had
  moved, relying on live reload - which needs the `listen` gem a new Rails 8
  app does not bundle, and even then delivers an edit only after its
  1.5-second debounce. An agent that edited a model and asked about it at
  once was answered from before the edit: a new association missing, a
  syntax error unreported; without live reload an association added to a
  model never appeared until a restart. Every server, the endpoints mounted
  in the app included, now checks the app's files at the start of each tool
  call and resource read and, when they moved, reloads the app's code and
  resets the caches. A call shares only a check that began after it arrived,
  so calls one after another each see an edit made between them. The check
  costs about a millisecond on a small app and about 30 ms at 10,000 files.
  Live reload now only tells clients that files changed.
- **Reading pending migrations writes nothing to the database.** The pending
  list came from `MigrationContext#open`, which creates `schema_migrations`
  and `ar_internal_metadata` in a database that lacks them. Pending is now
  the migration files minus the versions `schema_migrations` holds. A SQLite
  database whose file is not there is reported missing without connecting,
  since connecting created an empty file that `db:prepare` then migrated
  from nothing instead of loading the schema and seeds.
- **`doctor`'s secrets check asks git.** Inside a git repository every
  ignore rule counts: any `.gitignore` up to the repository root,
  `.git/info/exclude` and the global excludes. A tracked secret fails as
  committed, with `git rm --cached` and rotating it as the fix. Outside git,
  the app's `.gitignore` is read as before.
- **`rails_security_scan` runs a brakeman installed outside the app's
  bundle.** It runs the gem's own `bin/brakeman` with the app's Ruby, where
  the scan produced no report while `doctor` passed it. `doctor` runs that
  script's `--version` the same way and warns when it does not answer.
- **`rails_validate` reads ERB trim tags as Rails does.** `<%-` and `-%>`
  were compiled as a unary minus, so every template using them failed, and
  the installed pre-commit hook blocked the commit. An `if` left open and an
  extra `end` still fail.
- **An ERB syntax error names the template line it is on.** Errors were
  reported a line low, two with a `frozen_string_literal` comment. A keyword
  left unpaired was blamed on a line past the template's end; it is now
  reported on its own line, and a bracket left open at the end of the
  template.
- **`rails_validate` says why a path is refused.** `app/models/../models/x.rb`
  and absolute paths were refused as "outside Rails root"; the message now
  names the `..` or the absolute path. A directory is called a directory,
  and only a file other than the input is suggested.
- **`level:"rails"` stops reporting columns that macros declare.**
  `has_secure_password`, its confirmation and challenge, `has_one_attached`,
  `has_many_attached` and `has_rich_text` were each reported as a missing
  column with a migration to add it, in `validates` and in `permit` lists.
- **`level:"rails"` knows route helpers that are not rows of the route
  table.** Helpers in app/helpers, `helper_method` names, `direct` routes
  and Rails' own routes such as `rails_blob_url` are no longer reported as
  missing.
- **An ivar set by an ancestor's or a concern's `before_action` is not
  reported as unset.** The view check now reads the controller, its
  ancestors and the modules they include.
- **No warning asks for a `.turbo_stream.erb` beside a `turbo_stream_from`
  view.** Nothing renders such a template.
- **`rails_review_changes` with a ref diffs from the merge base.** A
  validation the ref added after the branch left it no longer reads as one
  the branch removed, and an edited `validates` line is not reported as
  removed.
- **`rails_review_changes` reviews an app in a subfolder of its repository
  on its own.** Files are named from the app root, with their diffs and the
  right type; another app's files and commits are left out.
- **`rails_review_changes` reads a migration's table however the call is
  written.** `change_table "orders"` and
  `add_column("orders", :coupon_id, :integer)` now get the "Affects tables"
  line and the missing-index warning. The line reads every schema method
  that takes a table, through Rails 8.1: `remove_columns :users, :name`
  names users, as do `rename_index`, the comment, constraint and index
  methods; `drop_table` names each table it drops, `rename_table` the new
  name too, and `create_join_table :users, :roles` the join table it makes,
  roles_users, and both tables. A call on a `change_table` block's table
  (`t.remove_index :number`) or a commented-out line names no table.
- **The pre-commit hook no longer blocks every commit when the app cannot
  boot, and shows why validation failed.** It validates through
  `bundle exec rails-ai-context tool validate`, which checks from source
  when the boot fails, and its stderr is shown. Re-running the generator
  upgrades an unchanged earlier hook.
- **The pre-commit hook checks staged `.js`, `.mjs` and `.cjs` files.** A
  broken Stimulus controller is now blocked.
- **A file saved mid-edit no longer crashes the server.** With web-console
  in the bundle, saving two files that did not compile made the next
  `rails_get_model_details` segfault in about half the runs: Ruby crashed
  compiling them under web-console's raise hook. A file Prism finds a
  syntax error in is no longer required while introspecting, nor when a
  tool looks a class up by name - the receiver or the exception class
  `rails_diagnose` is given, a mixin `rails_get_concern` checks, a model
  `rails_validate` asks about a callback - nor is one whose class body
  names its constant (a subclass of a broken `ApplicationRecord`). The
  answer gives the error, and the log names each file once.
- **`rails_get_controllers` names a controller whose file does not
  compile.** A controller left unloaded by a syntax error in its file, or in
  a file its class body needs (its parent controller), was listed with the
  actions and filters its source read as, with no word that Rails cannot
  load it. Its entry now gives the error, in every listing and in its own
  answer, as `rails_get_model_details` does for a model, and so do the
  `controllers/{name}` and `controllers/{name}/{action}` resources, where
  an action read built its answer from the broken source.
- **A tool call that raises a `SyntaxError` or a `LoadError` answers with an
  error and leaves the server running.** The rescue that turns a tool's
  failure into an error result caught `StandardError` only, so a
  `ScriptError` out of an app file a tool reached went past it and past
  the MCP SDK, and ended a stdio server with every tool in it. It is now
  that call's `Tool ... failed: SyntaxError: ...` answer.
- **Live reload loads no app code on the watching thread.** Listen's
  callback only marks a reload as pending; the next tool call reloads on its
  own thread. `watch` reloads and regenerates on its main thread and keeps
  going past an error from the app's code.
- **A server that cannot reload code says so once the code changed.** Under
  `RAILS_ENV=test`, or production with eager loading, every answer ends with
  a note naming the changed files, since what reflection reads (associations,
  enums) is as of boot, and a JSON answer or resource body carries it under
  `_stale_code`. The server instructions no longer promise that reflection
  follows edits there.
- **A resource read from the static tier says so**, under `_static_tier` in
  its JSON body, as a tool's JSON answer does.
- **A Ruby file saved twice within one second at the same size is named in
  every answer.** Bootsnap's compile cache knows a file by its size and the
  second of its mtime, so the reload such a save sets off got the code of
  the earlier save, and an answer showing the earlier save's associations
  read as current. Bootsnap has no way to drop one entry, so a server that
  reloads now ends every answer with a note naming the file until it is
  saved in another second, and COMPATIBILITY.md lists the limit and
  `DISABLE_BOOTSNAP_COMPILE_CACHE=1`.
- **`rails_query` runs a read-only query that names a write keyword only
  inside a string.** `WHERE title LIKE '%update%'`, `= 'put into box'` and
  the `replace()` string function were refused as writes; a keyword or
  `INTO` is now judged outside string literals, and `SELECT ... INTO`,
  `REPLACE INTO`, `INTO OUTFILE` and writes inside a CTE are still refused.
- **`rails_query` runs `SHOW CREATE TABLE` and `SHOW CREATE VIEW`** on
  MySQL and MariaDB, showing the whole definition, with credentials in it
  redacted.
  `SHOW CREATE USER`, `SHOW CREATE DATABASE` and `SHOW GRANTS` stay refused.
- **Every command a `doctor` fix gives runs where `doctor` was typed.**
  Typed in an app's parent folder with `--app-path blog`, as `init`'s
  folder-of-apps summary suggests, the fixes did nothing or the wrong thing
  there: `bin/rails db:migrate` was no file, `rails-ai-context init` set up
  every app in the folder, `git rm --cached` found no repository, and a
  `.gitignore` line spelled from the parent folder (`blog/.env.local`)
  ignored nothing in blog's own `.gitignore`. The binary's commands now
  carry `--app-path blog`, the app's other commands run after `cd blog &&`,
  git runs as `git -C blog`, and a `.gitignore` line names `blog/.gitignore`
  with the pattern as that file reads it (`.env.local`).
- **The install finds a Codex server however its name is spelled, and never
  declares it twice.** A quoted table (`[mcp_servers."rails-ai-context"]`),
  an inline table or dotted keys went unseen: a second table was appended,
  and Codex refused the whole file ("duplicate key") while re-runs said
  "(unchanged)" and `doctor` passed it. A quoted table is now replaced where
  it stands, and two tables become one. An entry of the gem's in another
  form is left as it is, with what to do by hand. `doctor` fails a server
  declared twice and warns about an entry the install does not rewrite.
- **An MCP config with trailing commas is read as VS Code reads it** (json
  2.9 or later). Every run left `.vscode/mcp.json` as it was, kept asking
  for the entry by hand after it had been added, and `doctor` failed the
  file.
- **`init` in a folder holding one app names the folder's files as the
  folder's.** It printed `backend/.mcp.json` for the folder's `.mcp.json`.
  Each app's `.gitignore` is now named by its app, and an app's legacy-file
  `rm -f` line works when pasted where `init` ran.
- **Removing one of two dropped tools keeps the file the other still
  uses.** Removing OpenCode's files while Codex CLI was dropped too, with its
  files kept, deleted the `AGENTS.md` Codex CLI still reads. It now stays.
- **An MCP config is read the way its client reads it.** Claude Code reads
  `.mcp.json` as plain JSON, so a hand-edited one with a trailing comma or a
  comment loaded no server while the install called it "(unchanged)" and
  `doctor` passed it. Such a file is now reported, by the install and by
  `doctor`, as one Claude Code cannot read; Cursor's `.cursor/mcp.json` is
  held to plain JSON too. VS Code's `.vscode/mcp.json` and OpenCode's
  `opencode.json`, which read JSONC, keep taking comments and trailing
  commas.
- **A Codex config with a byte that is not UTF-8 in a quoted server name no
  longer stops `init`, or drops `doctor`'s MCP and Codex rows.** Codex
  refuses a config that is not UTF-8 at all, so the install says so and
  `doctor` fails the file.
- **A directory the app links in from its own repository is read as the
  app's own.** With `app/javascript/controllers` linked to a monorepo
  package every Stimulus controller was missing; the code, view and
  JavaScript walks now follow such a link as Zeitwerk, the view resolver and
  the bundlers do, and an edit inside one refreshes the cache.
- **A path through a linked-in pack is accepted by every tool that takes a
  path.** `rails_get_edit_context`, `rails_validate` and `rails_search_code`
  refused `packs/billing/app/models/invoice.rb`, which
  `rails_get_model_details` named, and a search of the app never read the
  pack.
- **`rails_get_partial_interface` names a linked-in pack's partial as the
  app spells it**, finds its render sites, and points at a `rails_get_view`
  path that resolves.
- **A link that resolves nowhere is never offered back as the file to try**,
  nor listed as a Stimulus controller or a view.
- **Every tool refuses a path in the same words, and echoes a long one
  shortened.** `Path not allowed: <path>`, with `(sensitive file)` when the
  name is the reason, where some tools said "Access denied" or "outside
  Rails root"; a 100 KB path came back as a 100 KB refusal.
- **The mounted engine keeps its MCP sessions across a code reload.** Every
  edit in development dropped them (404 "Session not found") and left one
  more session-reaper thread running.
- **The mounted engine (`mount RailsAiContext::Engine`) no longer deadlocks
  when clients call it while app code reloads in development.** Since 5.16.1
  it answered on a thread `ActionController::Live` starts, which needs a
  share of the lock Rails reloads code under. Once an edit had a reload
  waiting, no new share was granted, and the reload waited for the request,
  which waited for its Live thread: with six clients calling while a file
  changed every 0.3 seconds, every call hung and `rails server` ignored
  SIGTERM, in every run on Rails 8.1 and in three of four longer runs on
  7.0. The Live thread also kept the database connection a call had used, so
  from Rails 8.0 each call after an edit sat out the reload's ten-second
  wait for it: 10.3 seconds a call, where it now takes 0.4. The engine now
  runs each call on the request's own thread and sends the answer whole; the
  same runs answer every call and stop on SIGTERM. The cost is streaming:
  what a custom tool sends during a call, such as progress or log
  notifications, arrives with its answer, and a request a tool makes of the
  client mid-call (sampling, elicitation, roots) fails at once, saying why,
  where it could only have waited out its timeout. `subscriptions/listen`,
  whose notification stream an answer sent whole cannot keep open, is
  answered as a method the engine does not have. stdio and the standalone
  HTTP server still stream.
- **The engine and `auto_mount` answer the hosts the app's `config.hosts`
  allows.** The MCP SDK answered only loopback names, so
  `allow_http_in_production` could not serve an app by its own name, and
  `myapp.localhost` was refused in development. Rails' host authorization
  judges the Host now; a cross-origin request is still refused.
- **A stdio message over 4 MiB is answered, named on stderr, and ends the
  server with status 1**, where it exited 0 with nothing said.
- **Email addresses in any script are redacted from log lines**
  (`jürgen@example.com`, `anna@münchen.de`).
- **A missing view, an unknown resource URI and an unknown tool are
  answered with what exists**, in `data.available` and, for a tool, the
  nearest names in the message.
- **A generated length test sets a value the validation rejects.** A length
  validation with no maximum was tested with `""`, so
  `length: { minimum: 10 }, allow_blank: true` got the one value it allows
  and the test failed on a valid record. The value is now one past the
  maximum (or the `is:` or range end), else one short of the minimum; `""`
  is used only for a minimum of 1 that does not allow blanks.
- **Generated tests call `FactoryBot.create` where the suite does not
  include FactoryBot's methods.** A bare `create(:article)` works only where
  rails_helper, a support file or test_helper includes
  `FactoryBot::Syntax::Methods`; without it every generated example failed
  with "undefined method `create'".
- **A controller whose base class inherits `ActionController::API` is an
  API controller with the app unbooted too.**
  `Api::V1::PostsController < BaseController < ActionController::API` read
  as an ordinary controller under `--no-boot`.
- **`rails_get_partial_interface` reads `render "comments/form"` as the
  comments form.** `posts/_form` took the comment form's call in
  `posts/show`, and its `comment` local.
- **`rails 'ai:tool[...]'` keeps an argument that contains a bracket.**
  `pattern=params\[:id\]` was dropped, and the answer was "Pattern is
  required".
- **The stack overview counts the databases it does not name.**
  "Databases: 5 (primary, analytics, cache)" read as the whole list; it now
  ends "...2 more".
- **A filtered `rails_get_turbo_map` judges each stream against the whole
  app.** A `controller:` filter called a stream unheard, and warned about
  it, when its subscribers were in another controller's views.
- **`rails_session_context` keeps a conversation's latest 200 queries, each
  long param shortened, and says how many it dropped.** One client could
  grow the server's memory without limit, and an answer echoed a 100 KB
  argument back in full.
- **Source a tool shows has its secrets filtered, as search results did.**
  `rails_search_code` and `rails_get_edit_context` filtered a literal key
  from the lines they showed, while an action's source in
  `rails_get_controllers` (and the methods and params methods it calls), a
  concern's methods, a callback's body, a template in `rails_get_view` and
  `rails_get_partial_interface`, a test file in `rails_get_test_info`, a
  job's guard clauses, a `rails_security_scan` code line and the
  `controllers/{name}/{action}` and `views/{path}` resources showed the same
  line as written.
- **`rails_get_controllers` and the `controllers/{name}/{action}` resource
  find an action a concern or a parent controller gives.** Rails counts
  every public method of an `ApplicationController` concern among each
  controller's actions; the action list takes one only where a route names
  it, so a lookup by name of an unrouted one answered "not found". The
  answer now reads it from the file that defines it and names the parent
  controller (`inherited_from` in the resource). A callback, a predicate, a
  method that takes an argument, or one a private def lower down hides is
  still not an action. Under `--no-boot` the action list also takes a routed
  method of a parent's concern, as the booted list did.
- **An action a concern or a parent controller defines shows its source.**
  `rails_get_controllers(controller:, action:)` read only the controller's
  own file, so an action from an included concern (namespaced ones too) or
  from a base controller answered "Could not extract source code" with an
  absolute path. It now follows Ruby's lookup through the app's modules and
  parent controllers and names the file the source came from, in both
  tiers. The `rails-ai-context://controllers/{name}/{action}` resource,
  described as the action's source and metadata, never carried the source;
  it now has `file`, `lines` and `source`.
- **A Rails 8 controller's concerns no longer list the route helpers Rails
  mixes in.** `Rails::Engine::LazyRouteSet::MountedHelpers` appeared as a
  concern of every controller in the booted `controllers` payload (the
  `rails://controllers` resource and `.ai-context.json`), and not in the
  static tier's.
- **`tool --json` and `JSON=1 rails 'ai:tool[...]'` print the envelope and
  nothing else.** Sidekiq's "connecting to Redis" line, and on the rake task
  an initializer's `puts`, landed on stdout ahead of it. What the app prints
  while it boots or a tool runs now goes to stderr, as under `serve`.
- **An invalid tool argument is reported as one when the app's locale files
  do not load.** With a locale file that did not parse, every invalid
  argument came back as a JSON-RPC internal error with an I18n backtrace on
  stderr, over stdio and HTTP. An exception that still escapes a tool is
  named in one stderr line, its backtrace under `DEBUG`.
- **A preset prints each tool's header above that tool's answer, on
  stdout**, from the binary and the rake task; the headers went to stderr,
  so a redirect of both streams put them out of order.
- **A tool `skip_tools` turned off says so** on the CLI, the rake task and
  the MCP server, which answered "Unknown tool" and "Tool not found".
- **Every command answers `--help` and `-h`**, exit 0, where each failed with
  Thor's "was called with arguments" (`inspect`'s naming `inspect_app`) and
  `tool`/`preset` read the flag as a name. `doctor --no-boot` and
  `serve --transport bogus` are refused in words, the transport before the
  boot. `tool --list` in an app whose boot fails says so in one line. An
  unknown param's suggestion keeps the form it was typed in.
- **An unknown format is refused before any work, with every valid one named,
  `all` included**: `rails 'ai:context_for[bogus]'` printed "Writing bogus
  context file..." and then a raw `ArgumentError`.
- **An unknown `context_mode` or `tool_mode` is refused** from
  `CONTEXT_MODE`, the YAML and the initializer, where it was kept and read
  as the default.
- **The `ai:facts` footer names a command that gives the full JSON**,
  `rails ai:context:json`, since `ai:inspect` prints a text summary, and the
  `ai:inspect` table no longer pairs `.codex/config.toml` with
  `rails ai:context:codex`.
- **`ruby -W` prints no warning from the gem's own files.**
- **`doctor` checks that each MCP config's command can start the server.** A
  config passed when it parsed, so after `bundle remove rails-ai-context`
  every `bundle exec rails-ai-context serve` entry still read as valid, an
  in-Gemfile app whose `.mcp.json` ran the bare binary was told it
  "activates via bundler", and a `path:` copy without the executable passed
  while `bundle exec` could not find it. Each entry is now checked without
  starting it: `bundle exec` needs `bundle` on the PATH the client gives the
  server, a lockfile (the one the entry's `BUNDLE_GEMFILE` names, if set)
  that carries the gem, and a copy that lists its executable; a bare
  `rails-ai-context` must be on that PATH, and in an app whose bundle
  carries the gem it is a warning. The fix names the command to rerun, a
  config that holds no rails-ai-context server says so, and a JSON config
  that does not parse is named in the install's words.
- **`doctor` checks the PATH a Codex env snapshot saved.** Codex starts the
  server with only the env its config sets, and an rbenv or asdf snapshot
  saves `PATH` alone, so checking `GEM_HOME` passed a snapshot whose Ruby
  had been removed. Each snapshot's `PATH` now has to reach the command its
  entry runs, in the app's config and in a folder-of-apps config above it,
  and a failure names the directory that is gone and where to rerun
  `rails-ai-context init`. A saved `GEM_HOME` has to exist too, and so does
  each directory on a saved `GEM_PATH` that the shell's own `GEM_PATH` does
  not name: RubyGems passes over a directory that is not there, and `init`
  saves the shell's `GEM_PATH` again, so a warning about one could never
  clear.
- **A context file is out of date when a context run would rewrite it.**
  `doctor` compared file times, so touching a model raised "CLAUDE.md may be
  stale" and `rails ai:context`, which leaves unchanged files alone, could
  not clear it; it ignored `output_dir`; and after an upgrade it called
  files stamped with the old version up to date. It now runs the context
  generation into a scratch copy, names the files it would write and why
  (the version that wrote them, or the folders changed since), and the fix
  it names clears it. The app's files are not touched.
- **`doctor` reads pending migrations in every database.** Only the primary
  was asked, so a pending migration for a second database passed. Each
  database the environment configures is asked through its own connection,
  as `db:migrate:status` does, without writing to it, the message names the
  database, and the Migrations row counts every database's files.
- **A development database that does not exist fails `doctor`.** It scored
  93 and `--strict` exited 0. A Database row now fails, naming a database
  that does not exist (fix: `bin/rails db:prepare`) or one that does not
  answer, with the error.
- **`doctor` reads the bundle, suite and code the tools read.** It reported
  "Gemfile.lock not found" for an app whose `config/boot.rb` names a shared
  Gemfile above it, and in an engine's `test/dummy` it counted only the
  dummy's models, controllers, views and tests and found no migrations. It
  now finds the lockfile as the tools do, counts the engine's code, suite
  and migrations with the dummy's, and names the engine's root as the place
  to run the db task it suggests.
- **`doctor`'s secrets check is about the files that hold secrets.** Every
  stock app was warned about committing `config/credentials.yml.enc`,
  `config/database.yml`, `config/cable.yml` and `config/storage.yml`. A
  committed key or env file (`config/master.key`,
  `config/credentials/*.key`, `.env*` and the like) still fails; a config
  such as `config/database.yml` warns only when it holds a literal password,
  token or URL with a password, naming the key and line; encrypted
  credentials are not reported.
- **`doctor` agrees with the boot about a pinned dependency.** With
  `prism 1.3.0` locked, the boot warned that the gem needs `>= 1.4` while the
  Prism parser row passed, and the same held for `mcp` and the MCP server
  row. Both rows now warn with the locked and needed versions and name
  `bundle update <gem>` as the fix.
- **`rails_validate` checks a Stimulus controller as the ES module it is.**
  On Node 22, `node -c` exits 0 for any `.js` file that imports when its
  package declares no type, broken or not, so every Stimulus controller
  passed. The source now goes to node on stdin with its module type spelled
  out, decided as Node decides it, and nothing is written next to the app.
  A failure names the line, the column and node's message, where it printed
  the first lines of node's output and cut the message off. Without node, a
  file whose brackets balance is listed as skipped rather than passed, and
  JSX is skipped rather than failed. `.mjs` and `.cjs` files are checked too.
- **`rails_get_callbacks` lists the callbacks turbo-rails' broadcast macros
  declare.** A model with `broadcasts_refreshes`, `broadcasts_to`,
  `broadcasts` or `broadcasts_refreshes_to` read as having none of the commit
  callbacks they add. Each is listed under its event as
  `broadcasts_refreshes (turbo-rails)`, with the method turbo-rails runs at
  `detail:"full"`, and `broadcasts_refreshes` is a macro on
  `rails_get_model_details` too. `detail:"full"` also prints a block or
  lambda callback's declaration, where it printed `[inline_block]` alone.
- **A scope declared in a loop over a literal list is a scope.**
  `KINDS.each { |k| scope k, -> { ... } }` gave no scope statically, and
  booted the scopes read as class methods. Each element is now a scope,
  tagged `[INFERRED]`.
- **`rails_diagnose` calls a `NoMethodError` a nil reference only when the
  receiver is nil.** On any other receiver it is an undefined method, and
  booted, the answer names the receiver's closest method; a private method
  is said to be private.
- **`rails_diagnose` reads an error as a Rails log writes it.**
  `Pundit::AuthorizationNotPerformedError (ProductsController)` came back as
  `Error: Unknown`. Authorization not performed and authorization denied are
  classified, and an error with no rule names the gem or app file that
  defines its class.
- **`rails_diagnose`'s log correlation finds the request.** It searched the
  log's last 15 lines and printed the matching line alone. It now reads the
  log's last megabyte and shows the latest entry: path, action, parameters,
  status, request id, the error and the first frames, all redacted. It says
  so when there is no entry.
- **`rails_dependency_graph` counts only an `as:` declaration as implementing
  a polymorphic interface, and lists foreign-key cycles only.** An
  association and its inverse were listed as a cycle, sixteen of them on an
  app with none; when there are none the answer now says so.
- **`rails_get_concern` lists private methods and `helper_method`, and says
  when an include is conditional.** On a booted app, a conditionally
  included module that is not defined is said never to have been mixed in.
- **`rails_get_env` skips YAML comment lines and reads a block's literal
  default.** A default in a `sensitive_patterns` file is said to be present
  and unread, where a lone site read as having none.
- **`rails_runtime_info` says its pool and cache are the MCP server
  process's own.** It also names the shared store another environment keeps
  the app's cache in.
- **An in-Gemfile install from a copy outside git has its executable.** The
  gemspec listed its files with `git ls-files`, which lists nothing outside a
  checkout, so a `path:` entry pointing at a vendored or unpacked copy left
  the gem without `rails-ai-context` and every MCP config's
  `bundle exec rails-ai-context serve` failed to start. Outside a checkout
  the files on disk are the list.
- **`rails_review_changes` shows what a migration's tables hold now.** Each
  affected table's line was the first line of `rails_get_schema`, which is
  its heading (`products: ## Table: products`); it is now the table's
  current columns, or "not in the schema yet" for one the migration
  creates. The routes line drops the heading marks it carried.
- **A folder of apps keeps its MCP configs true as apps come and go**
  (#429). Folders named outside ASCII all make the name `app`, so the gem
  numbered its own entries (`rails-ai-context-app-2`) and then never
  recognised them: when one app went, the other kept a second server, or
  one naming a folder that was gone. A numbered name of the gem's own is
  now dropped like any other. An app folder that starts with a dash is
  written `./-api`, where `--app-path -api` read as an option and the
  server never started. A folder named in Latin-1 crashed `init` with
  "invalid byte sequence in UTF-8"; JSON and TOML hold UTF-8 alone, so that
  app is now left out of the folder's configs, with a message, and the
  other apps' entries are written. A config holding comments is named for
  them under json 3 too, which refuses comments json 2 passed over, where
  it was blamed on a trailing comma.
- **Commands the binary prints read as a person would type them.** A path
  holding a space or a character a shell reads is single-quoted, letters
  outside ASCII stay as they are (`--app-path 'my apps/шоп'`, where every
  one was backslashed), and a path that starts with a dash is spelled from
  the current directory. The several-apps refusal says `<folder> is no
  Rails app, and holds 2 below it`. The boot-failure hint and the static
  tier's banner name the doctor command as the binary was run, with its
  `--app-path` and under `bundle exec` when it ran so: a workspace's
  server runs with `--app-path`, and a bare `doctor` where its client
  stands finds the folder of apps.
- **The pre-commit hook checks a staged file whatever its name.** git
  quotes a name holding a character outside ASCII, a quote or a backslash
  in the list the hook read, so no `.rb` test matched it and the file went
  unchecked: a broken `db/seeds/brokén.rb` committed. Names are now read
  NUL-separated. validate takes its files comma-separated, so a name
  holding a comma is named and left unchecked rather than passed in two
  halves. With several apps in one hook each app's lines are headed by its
  name, and the second app's question asks to add it. The question and the
  hook say what it checks - that the staged Ruby, ERB and JavaScript files
  parse - where
  they promised hallucinated columns and missing models, which a commit
  never checked.
- **The binary runs an app's own copy of the gem when its bundle has one.**
  In an app whose Gemfile carries rails-ai-context at another version or
  from a `path:` copy, the global binary loaded its own files before the
  boot and the bundle's over them: "already initialized constant" warnings,
  and a command that ran half of each copy (`version` said one release, the
  server announced another). It now runs the command as
  `bundle exec rails-ai-context` would, from where it was typed, and says
  so on stderr: that is the copy the app's MCP configs start. Only a run
  that boots the app does so, since the boot runs the app's bundle anyway:
  `--no-boot` stays on the installed copy, as bundle exec would evaluate
  the app's Gemfile and start whatever copy the app names, code nobody has
  read on a repo just cloned. `init` asks its questions on the installed
  copy and has the app's copy write only the context files, so an
  MCP-only setup, by flag or at the prompt, runs nothing of the app's, and
  the MCP configs it writes are not written again from the bundle's
  environment. A
  bundle not installed yet is left alone too (`bundle check` says so), so
  its failed boot still serves the static tier. The bundle is the one a
  `BUNDLE_GEMFILE` you set names (a dual boot's `Gemfile.next`), and a
  command typed in a subdirectory, or in a folder holding the one app,
  runs from the app root, where a released copy, which does not look for
  the root, finds the app. Hints that name another command (`doctor`,
  `facts`' pointer to `inspect`) name it as typed: no `bundle exec` the
  user did not type, the `--app-path` they did.
- **The binary loads no gem the app pins before the app boots.** Run from a
  subdirectory of an app (#427) or a folder holding one, it asked of every
  directory it passed whether a non-Rails framework lived there, which
  parsed the Gemfile with the prism gem; it read config/boot.rb the same
  way. A Rails 8 app locks prism, json and securerandom, so a version
  other than the newest installed loaded over ours at the boot: dozens of
  "already initialized constant" lines, then a mixed library. The Gemfile
  and config/boot.rb are now read with Ruby's own Ripper before the boot,
  a directory is checked for a framework only once it holds an app, and
  json, strscan and securerandom load when first used.
- **The install summary names a preset that exists:** it suggested
  `rails 'ai:preset[arch]'`, which answers "Unknown preset". It is
  `ai:preset[architecture]`.
- **Commands run from a subdirectory of an app find the app** (#427), the way
  `bin/rails` and Bundler do: the nearest directory above with
  `config/application.rb`, `config/environment.rb` or a `bin/rails` that
  boots an app or an engine. A packwerk pack, `$HOME`, `node_modules`,
  `vendor/bundle` and a gem install are walked past, never stopped at. The
  app is named on stderr, so `serve` keeps stdout clean.
- **Commands run from a folder of apps say which they could read** (#428):
  one app below is used, several are refused with the exact `--app-path`
  command for each, and `tool --list` still lists.
- **`init --app-path` sets up the app it names** (#424). The config, every MCP
  config and the `.gitignore` entries went to the current directory and the
  context files to the named app; from a directory that is no app, it
  refused outright. The commands it prints afterwards name the app the same
  way. Under `bundle exec`, a command that reads an app other than the
  bundle's says it boots against that bundle, and the install form every
  file names - the MCP command, the commands in context files and tool
  hints - is read from the app's own Gemfile.lock, not the bundle's.
- **`tool --list --app-path` lists the app's custom tools** (#426). It never
  booted the named app, so tools from its initializer were missing.
- **A wrong `--app-path` inside an app names the app**, and a relative one
  that misses because the client started inside an app names the folder it
  was written for.
- **The install generator offers the pre-commit hook in a submodule, a
  monorepo app and under `core.hooksPath`** (#425). It looked for a `.git`
  directory in the app root and skipped the step silently otherwise; the
  hooks directory is now git's own answer. A monorepo's hook validates each
  app's staged files from inside that app, from a linked worktree too, and
  installing in a second app adds it to the same hook. A deleted file no
  longer blocks the commit: there is nothing left to validate, and an
  exported `CDPATH` cannot send the hook into another folder of the same
  name. Running the generator again brings a hook an earlier version wrote,
  and nobody changed since, up to date. A `core.hooksPath` outside the
  repository, which every repository using it shares, a repository that does
  not track the app (a dotfiles repository at `$HOME`), and any other hook
  that runs `rails-ai-context` are left alone with a message.
- **The pre-commit hook starts a `path:` copy of the gem from a submodule
  or a linked worktree.** git hands every command a hook runs the
  committing repository's `GIT_DIR` and `GIT_INDEX_FILE`, and the gemspec's
  `git ls-files` read that repository: in an app kept as a submodule the
  gem's file list was the app's, and every commit failed with "can't find
  executable rails-ai-context". The gemspec now asks git about its own
  directory alone.
- **An app with a Gemfile and no lockfile yet is read by what its Gemfile
  names.** It counted as an in-Gemfile install, so a fresh clone that never
  named the gem got `bundle exec` commands that could not start. A Gemfile
  that pulls in others (`eval_gemfile`, `gemspec`) still counts as one.
- **Codex's config keeps the tables around the gem's own.** A server section
  ran on into the next table when no blank line separated them, so updating
  it replaced the user's table too; a comment above the next table now stays
  with it, a section a formatter wrapped over several lines is still read as
  the gem's, values are written as TOML strings rather than Ruby literals, a
  file with Windows line endings keeps them, a byte order mark no longer
  hides the first section, and one that is not ASCII is read whatever the
  locale, by `doctor` too.
- **A JSON config the install cannot write back faithfully is left alone**,
  with the entry to add by hand, said on the terminal: one that does not
  parse (VS Code's and OpenCode's take trailing commas) was replaced by a
  file holding only the gem's server, one with comments lost them, and one
  that is JSON but not an object, or not UTF-8, raised out of the install. A
  byte order mark at the head of a config is kept, where it cost the file
  its contents, and an entry of the user's under the gem's own name - the
  HTTP one SETUP.md describes - is kept in place of the gem's, where it was
  overwritten. `doctor` says to make such a file valid JSON holding an
  object before running the install again, where it called one that parsed
  valid whatever it held.
- **In a C or POSIX locale, a container's default, the binary reads paths
  and files as UTF-8 when they are**, as Rails does once it boots. An app
  folder or a folder of apps whose path holds characters outside ASCII, a
  home directory holding them while the binary looked for the app, and an
  initializer holding them stopped the binary with an encoding error. A
  folder named in another encoding is read byte by byte, as before.
- **A hand-written `app/models/AGENTS.md` or `app/controllers/AGENTS.md`
  keeps its text.** With OpenCode or Codex selected, `rails ai:context`,
  `rails-ai-context context`, the installer and `init` replaced the file
  with the gem's listing without a word. These names are ones teams write
  by hand, so they now follow the root files' rule: a file the gem
  generated whole (it carries `> Auto-generated by rails-ai-context. Do not
  edit manually.`) is rewritten whole, a file holding the markers gets only
  its block replaced, and any other file keeps its text and gets the
  listing between markers above it, with a note that claims the block
  rather than the file. Dropping the AI tool takes out only that block.
- **`tool_mode :cli` reaches every generated file.** The root files followed
  it, but the split rule files and OpenCode's per-directory `AGENTS.md`
  still said "ALWAYS use MCP tools" and "Use `rails_get_model_details` MCP
  tool", the protocol's third rule named `rails_get_conventions`, the "All
  45 tools" list gave MCP names, and the tools rule files called themselves
  MCP tools in their Cursor description and Copilot name. In CLI mode each
  of them names the command now (`rails 'ai:tool[model_details]'
  model=Name`), the trim note included; MCP mode reads as before.
- **A static-tier CLAUDE.md no longer shows an empty Architecture
  heading.** Without a boot there is no conventions section, so the
  heading stood over a blank line before the services and jobs it held
  and read as a section that came up empty; the names now follow it
  directly, and the blank line only separates them from a pattern list.
- **The generated files count every database's tables and migrations.** In
  an app with a second database, CLAUDE.md, AGENTS.md, `.cursorrules`,
  copilot-instructions.md and the overview rule files counted the
  primary's alone ("Migrations: 3 total" with 7 on disk), and
  `.claude/rules/rails-schema.md` listed only the primary's tables, its
  `paths:` missing `db/analytics_schema.rb` and `db/analytics_migrate/**`.
  The Database and Migrations lines now name each other database after the
  primary (`analytics: SQLite - 3 tables`, `analytics: 4 total, 1 pending`,
  pending read from that database's dump as `rails_get_schema` reads it),
  the schema rule lists each database's tables under its own heading and
  triggers on each one's dump and migrations, and full mode's schema and
  migrations sections cover them all. A database whose every table is
  Solid Queue's, Solid Cache's or Solid Cable's, as a Rails 8 app's queue,
  cache and cable are, is named for its framework in one phrase (`queue:
  Solid Queue (13 tables)`); its tables, the framework's own, stay out of
  the schema rule and full mode's dump, and its dump out of the rule's
  `paths:`.
- **Claude Code and Copilot read the tools guide once.** Both load the root
  file and the always-on tools rule file on every request, and both files
  carried the whole guide and the protocol, about 95 lines twice. With root
  files on, `.claude/rules/rails-mcp-tools.md` and
  `.github/instructions/rails-mcp-tools.instructions.md` now hold what the
  root file leaves out, the detail levels and the table of every tool, and
  point to it for the rest; with `generate_root_files` off they still carry
  the whole guide. Cursor's agent-requested rule is unchanged.
- **The models rule files no longer contradict the tools guide.** They said
  "Read model files for business logic/methods" beside the guide's "NEVER
  read reference files - ... model files"; they now say to read a model
  file only when you edit it, the guide's own rule.
- **A small `claude_max_lines` no longer cuts the tools guide.** Below
  about 110 lines the budget was a hard cap that trimmed the file from the
  end, so at 60 the four compact files kept the data and lost the
  anti-hallucination protocol and the whole tool reference to one line and
  the trim note, though the docs said those sections are kept whole. The
  title block and the Commands, Warnings, Rules and Tools sections are now
  never cut: the data sections between them go first, down to none, so
  those sections set the smallest file a budget can give.
- **Full mode keeps the anti-hallucination protocol and the tools guide.**
  `context_mode :full` (`rails ai:context:full`, `CONTEXT_MODE=full`) wrote
  CLAUDE.md, AGENTS.md and copilot-instructions.md without them, so OpenCode
  and Codex, which load AGENTS.md alone, got neither, and `tool_mode` had no
  effect on those files. Each now ends with the compact files' tools guide,
  protocol included while `anti_hallucination_rules` is on; Copilot's gains
  the behavioral rules the other two carry. The dump itself says what the
  compact files already did: column defaults, indexes and foreign keys,
  each model's concerns, scopes, callbacks, enum values and constants, and
  the Stimulus controllers. It lists the app's routes as the count has
  them, each PATCH/PUT pair one entry, and counts the framework's instead of
  listing ~27 Active Storage, Action Mailbox and Turbo routes; a helper with
  no methods no longer ends in a bare colon, and the Overview and Puma
  headings appear only with something under them.
- **A full-mode file names the command that regenerates it in full mode.**
  Its last line said to run `rails ai:context`, which writes compact files
  again unless `config.context_mode` is `:full`. It now says
  `CONTEXT_MODE=full rails ai:context`, which keeps the AI tool selection
  as `rails ai:context:full` does not; a standalone install, whose only
  way into full mode is `context_mode: full` in `.rails-ai-context.yml`,
  keeps `rails-ai-context context`. Copilot's full file shares the line.
- **Every generated file states the route count the same way.** CLAUDE.md
  said "12 app routes across 3 routed controllers (39 total incl.
  framework)" while `.claude/rules/rails-context.md`,
  `.cursor/rules/rails-project.mdc` and
  `.github/instructions/rails-context.instructions.md` said "Routes: 39";
  an app with no routes of its own read "0 app routes" beside "Routes: 27".
  The rule files now print CLAUDE.md's line, from one place
  (`RouteCoverage.summary`), as `rails ai:inspect` does.
- **The tool guide's examples name the app's own model, controller and
  files.** Every app's workflows said `rails_get_context(model:"Post")`,
  `app/models/post.rb`, `PostsController`, `publishable?` and
  `shared/status_badge`, right beside the rule never to name what a tool
  call has not verified, so an app of Authors and Books read them as its
  own. They now use the app's most connected model, its controller, a
  template and a partial it renders and a method its source defines, and
  an obvious placeholder (`YourModel`) where the app has none. The tools
  table's mailers row says `mailer:"X"` like the rest, where it said
  `UserMailer`.
- **The tool guide names tools as `tools/list` does.** It sent the AI to
  `get_schema` and `get_model_details` and called `get_context` the power
  tool, none of which exists, and the `rails_diagnose` example put a
  backtick inside its code span, which cut it in two.
- **The generated files count, list and document the tools the server
  serves.** `config.skip_tools` and `config.custom_tools` reached the server
  and the CLI but not the context files: with two tools skipped and one
  added, CLAUDE.md said 45, listed both skipped tools, and its tools table
  offered `rails 'ai:tool[query]'`, which answers "Unknown tool", while the
  custom tool went unmentioned. Every count, the name list and the tools
  table now read the server's own set, a custom tool getting a row with the
  first sentence of its description, and the installer's and `init`'s
  summaries count the same. No workflow step, rule, protocol line or
  pointer names a skipped tool either: it is left out, or said without the
  tool, so with `rails_get_context` skipped the model workflow starts from
  `rails_get_model_details`, and with `rails_validate` skipped no file asks
  the AI to validate with it.
- **With `config.output_dir` set, the OpenCode per-directory files say why
  they were not written.** They are written only into a directory that
  exists, since OpenCode reads them beside the code, and the run reported
  `app/models not present` for an app that has one; it is the output
  directory that lacks it, and the reason now says `no app/models under
  output_dir`.
- **The split rule files end with a newline.** The fourteen files under
  `.claude/rules/`, `.cursor/rules/`, `.github/instructions/` and
  `app/*/AGENTS.md` stopped at their last character, so an editor or an
  end-of-file fixer rewrote each one and git flagged it. Files written by
  an earlier version are rewritten once.
- **A context file whose markers do not pair up is left as it is.** A lost
  `<!-- END rails-ai-context -->` had a fresh section prepended and the old
  one kept below it, so CLAUDE.md carried the gem's section twice from then
  on. With a marker missing, a second pair pasted in or END before BEGIN,
  nothing says where the gem's section ends, so a run now writes nothing to
  that file and names it `unpaired rails-ai-context marker, left as it is`.
  A regenerated section keeps a double backslash, where it was written as
  one.
- **`rails_query` refuses a `DO $$ ... $$` block as a statement it does not
  run**, not as "multiple statements": a semicolon inside a string or a
  block body is data now, and one between two statements is still caught.
- **`rails_query` says when the row limit held rows back.** A capped result
  gave no sign the query had more; every format now ends with a note naming
  the limit, in CSV after a blank line so a parser still reads clean rows.
- **`rails_query` bounds a MariaDB query with `max_statement_time`.**
  MariaDB ignores MySQL's `MAX_EXECUTION_TIME` hint, so `query_timeout` did
  nothing there and `SELECT SLEEP(8)` ran to the end, holding the
  connection. The statement is now wrapped in MariaDB's own `SET STATEMENT
  max_statement_time = <seconds> FOR ...`, which leaves nothing on the pooled
  connection, and a cut query says "Query exceeded N second timeout".
- **The selection record changes only what moved.** `init`, `rails
  ai:context` and the generator rewrote `.rails-ai-context.yml` through
  `to_yaml`, dropping every comment, and re-indented `config.ai_tools` in
  the initializer. They now edit `ai_tools`, `tool_mode` and
  `context_files` in place, keep comments, and write nothing when no value
  changed.
- **The generated initializer passes a new Rails app's Rubocop**, and its
  comments say what the code does.
- **The installer writes the context files in the mode it was just given.**
  A first install in CLI mode wrote files describing MCP tools via `rails
  ai:serve`.
- **Install and context summaries name files from the app root, or from
  where the command was typed** (`init --app-path ../b` prints
  `../b/.mcp.json`), never as absolute paths. The `rm -f` line for the
  v5.0.0 leftover rule files does the same, so pasting it removes them.
- **`init` asks every question before it boots the app, and writes nothing
  until the app's bundle is set up**; an MCP-only setup boots nothing. With
  an app that pins an older `json`, `init` printed four "already
  initialized constant" warnings; it prints none.
- **`init` and `context` write Codex's environment as the binary was
  started**, not with the `GEM_HOME` and bundle `bin` directory the app's
  boot put into the process.
- **Dropping an AI tool says what was kept and what was deleted** ("Kept
  AGENTS.md - Codex CLI uses it too", "Removed opencode.json
  (rails-ai-context was its only server)"), and a dot-directory the cleanup
  emptied is removed.
- **Switching to CLI mode offers to take the gem out of the MCP configs**,
  and the CLI-mode summary no longer lists `.codex/config.toml`. The
  initializer is named whenever one of its lines moved, in `init` and on
  the first `rails ai:context`, which also records an MCP-only answer where
  it used to ask again on every run.
- **Install summaries say only what applies**: re-runs show the current
  selection, only tools not yet picked are offered, there is no standalone
  pitch inside a bundle, the Codex gitignore hint appears only when it
  applies, an MCP-only install lists no `rails ai:context`, and
  `--defaults` no longer says "No tools selected". The setup answer is
  confirmed in the words the question offered it, and an unchanged file
  reads `(unchanged)` in every line.
- **`rails ai:context:<tool>` writes that tool's MCP config in MCP mode**,
  and the binary's `context` keeps the MCP configs current as `rails
  ai:context` does: after `bundle remove rails-ai-context`, configs that
  started `bundle exec` are rewritten to the binary.
- **The installer run at a mountable engine's root installs into that
  root.** It writes no initializer the host apps would run, no context
  files under `test/dummy`, and no hook calling a task the engine lacks,
  and it reports its MCP config once. The context files and the tools'
  hints there name `bundle exec rails-ai-context`, since `rails ai:serve`
  and `rails 'ai:tool[...]'` exist only in the dummy app. `doctor` reads
  that install, run as `bin/rails app:ai:doctor` or as
  `bundle exec rails-ai-context doctor` at the engine's root (which now
  checks the dummy app `bin/rails` boots instead of refusing), and its fixes
  name the commands that run there (a command of the dummy app's own, in
  `test/dummy`). It names every path from where it was
  typed: at the engine's root, the dummy app's files as `test/dummy/...` and
  the engine's own as `Gemfile.lock` and `app/views`; typed inside
  `test/dummy`, from `../..`.
- **The standalone binary uses a `listen` installed beside it** for
  `watch` and for `serve`'s live reload, behind a `listen` the app's bundle
  locks, and `doctor` checks the same one. Where there is none, a
  standalone install is told `gem install listen`, and `serve` says each
  tool call still checks for changed files.
- **Routes the app's own route files declare are app routes.**
  `devise_for` and the `rails/health` check were hidden as framework
  routes, so `rails_get_routes(controller: "devise/sessions")` answered "No
  routes"; a controller filter now finds its routes. The static tier draws
  no `new` or `edit` route for an API-only app, and the routes heading
  names the actions that skip a filter.
- **Model details name the `devise` modules**, and Mongoid model details
  name the collection and the fields Mongoid adds.
- **Next-step hints name only controllers the app has**, and under
  `tool_mode: :cli` they name the command, not an MCP call.
- **N+1 risks follow a loaded collection into the loops and partials that
  walk it**, instead of matching an association name anywhere in any view,
  and each risk names its view.
- **`rails_get_config` no longer calls a hand-written Authentication
  concern the Rails 8 generator.**
- **The migration advisor warns about what the app's migrations already
  hold**: a pending migration that adds the column, a colliding migration
  name, `create_table` on an existing table, `null: false` with no default
  on a table with rows, and an unknown type ("Did you mean string?").
  Self-references use `to_table:`, and dropping a column lists the code
  that names it.
- **`rails_get_schema` reads pending migrations from the connection**
  (an unmigrated database no longer reads "Pending migrations: none"),
  keeps each model on its own database's table, and marks encrypted, array
  and generated columns. A MySQL boolean default reads `true` or `false` on
  Rails 8.0 and 8.1, and SQLite row counts stop at a cap instead of
  reading every table whole.
- **`rails_get_context` counts the instance variables a `before_action`
  sets.**
- **`rails_validate level:"rails"` keeps its Brakeman findings when an app
  file does not parse**, and `DEBUG=1` no longer floods stderr from
  Brakeman, in validate and security_scan alike.
- **`rails_search_code` shows the first match under a low
  `max_search_results`**; `definition` and `class` searches read a regex,
  and `definition` finds a name anywhere in a method name.
- **`rails_analyze_feature`** lists Sidekiq workers, a service's own public
  methods and the files that call it, finds a model's test anywhere in the
  suite, and writes `after_commit (on: :create)`.
- **`rails_get_test_info`'s RSpec template uses shoulda-matchers only when
  the app bundles it.**
- **`rails_generate_test`** gives an existing test file the cases to add,
  gives a job a job test, signs a controller test in with the app's helper
  behind a login filter (or says it must), invents no params for a
  controller with no strong params, and writes a real system test for
  `type: "system"`.
- **`rails_get_partial_interface` finds Turbo Stream, broadcast and
  jbuilder render sites** and jbuilder locals, lists a partial's render
  sites by the format each one looks up, and lists no helper as a local;
  `rails_get_view` lists those partials. A call names a format the way
  Rails reads one, as `formats:` among the options it renders with: a
  `format:` passed to the partial, or any key inside `locals:`, is a local,
  and so is every key of `render "shared/date", date: d, format: :short`.
- **Render maps and frame sources keep their closing brackets.**
- **`rails_get_turbo_map` wires a stream by the records and names it is
  built from**, says "can't tell" for what it cannot resolve, and says when
  a stream filter matches nothing.
- **`rails_get_stimulus`'s markup** wires actions to the events the app's
  views use, leaves out change callbacks and the controller's own helpers,
  and adds class and outlet attributes.
- **`rails_get_controllers`** says when an action needs a controller and
  which controller a bare name resolved to, answers for
  ApplicationController, counts template formats, and lists the implicit
  `format.turbo_stream` render.
- **A 100 KB argument is answered at once and echoed shortened**, where
  `rails_analyze_feature` took 14 seconds and echoed it whole. v5.32.2
  repeated such an argument whole in 62 answers across 29 tools, among them
  the not-found and invalid-value answers of `rails_search_docs`,
  `rails_get_component_catalog`, `rails_get_concern`,
  `rails_review_changes`, `rails_generate_test`, `rails_get_controllers` and
  `rails_get_context`; each now shows its first 80 characters and its
  length. `rails_migration_advisor`, which wrote the argument into the
  migration twice over, refuses a name longer than 256 characters and
  options longer than 1,024. A `rails_review_changes` ref too long to hand
  git at all (128 KB on Linux, some 32,000 characters on Windows) is an
  unknown ref, where the answer was the error starting git raised.
- **`rails_onboard` counts every database the app declares**, naming the
  framework's own databases in one line; it and
  `rails_get_frontend_stack` count every broadcast, and onboard includes
  STI payment subclasses.
- **`rails_get_conventions`' create skeleton checks permission the app's
  way** and keeps controller namespaces.
- **`rails_get_edit_context`'s not-found answer no longer offers the same
  path back.**
- **The documented engine mount loads where the gem is not.** README,
  GUIDE and SETUP showed a mount that raised `NameError` in production
  with the gem in the development group, and after the gem was removed.
  They now show `mount RailsAiContext::Engine, at: "/mcp" if
  defined?(RailsAiContext::Engine)`.
- **`serve --transport http` stops on SIGTERM or Ctrl-C every time and
  exits 0.** About one stop in five hung once a client had connected:
  Puma's graceful stop ran inside the signal handler and deadlocked. A
  request still running is cut off after 3 seconds, and `bin/rails
  ai:serve_http` no longer prints `bin/rails aborted! SignalException`.
- **`rails server` stops with an MCP client connected to the mounted
  engine.** The engine answers the server-push GET with 405 instead of
  holding a thread per client.
- **Each HTTP client keeps its own session record**, and a
  `rails_session_context` reset clears the caller's alone. The record holds
  the call the client made, not the tools a composite tool called inside
  it, and `mark` refuses an empty mark or one naming no tool.
- **The HTTP error frame is JSON even when the app's `to_json` raises**
  (Rails 7.0-8.0 with json 3).
- **`auto_mount` answers while a migration is pending**; the mounted
  engine, inside routing, still does not, as the docs say.
- **The `http_bind` warning and docs say what a non-loopback bind
  serves.**
- **`rails_read_logs` works on logs with non-ASCII lines.** On Ruby before
  3.4 the redaction patterns raised `RegexpError` on such a line, breaking
  read_logs and `rails_diagnose`'s log section. `search:` now reaches back
  through the last 4 MB of a log and says how many lines it searched, where
  it searched only the last `lines` lines.
- **The view resource labels a template by the language of its source**,
  where every view read was `text/html`.
- **A resource read for a name the app does not have fails with JSON-RPC
  -32602**, naming the URI and the names that exist, where it came back as
  a successful read holding an `error` key.
- **A commented MCP config reads the same under json 3.** json 3 refuses
  the comments json 2 passed over, so with it - what a new Rails 8.1 app
  resolves - a `.vscode/mcp.json` holding a comment was reported on every
  run as a file that does not parse, and doctor flagged it, even when its
  entries were current. Configs are now read with comments allowed on every
  json, so a current one is left alone as unchanged, and one that needs
  new entries is still left as it is, since writing it back would drop the
  comments.

## [5.32.2] - 2026-10-07

### Security

- **`rails_query` runs the text its checks read.** The read-only validator
  strips comments before it looks for blocked keywords, sensitive columns and
  a second statement, but the query that ran was the raw input. The stripper
  did not know string literals, so a `--` or `/*` inside a quoted string hid
  the rest of the line from every check while the database still ran it: a
  column such as `api_key` could be read through an alias, unredacted. Comments
  are now taken out by a scanner that copies quoted strings and identifiers
  whole, and the query that runs is the text it leaves, so the checks and the
  database read the same thing.

### Fixed

- **The row limit holds whatever the query text looks like.** `LIMIT` was
  appended after a trailing `-- note`, where the database read it as part of
  the comment, and the first `LIMIT` anywhere in the text counted as the
  query's own: one in a comment or a string literal left the query unlimited,
  and one in a subquery was rewritten to the cap, which changed the answer.
  Only a `LIMIT` or `FETCH FIRST` that ends the statement is the query's own
  now, the appended one goes on its own line, and the answer is cut to the
  limit after the database returns as well.
- **A `#` no longer ends a PostgreSQL or SQLite query line.** A line starting
  with `#>>`, `#>` or `#-` was dropped from the validated text as a MySQL
  comment. Hash comments are read on MySQL only, where they can start anywhere
  on a line.
- **Dropping an AI tool on a re-run removes only what the gem generated.**
  Answering yes to "Remove their generated files?" deleted the whole rules
  directory and the whole root file, so a rule file written by hand in
  `.claude/rules/`, and a `CLAUDE.md` the gem had never written to, went with
  them. Cleanup now removes the rule files the gem names, the block between
  its markers in a root file, and a split rules file it generated whole. It
  leaves every other file and line, a symlink included, and says so when a
  file kept the user's own content.
- **`search_code` trace names the routes that reach the call.** A controller
  caller's heading listed the controller's first two routes whatever action
  the call was in, so a call inside `create` could read `GET /posts`. The
  heading now lists the routes of the actions the calls sit in, and none when
  the call is in a `before_action` line, a private or class method, or a
  nested class.
- **`rails-ai-context init` records the tool mode where it is read first.**
  It wrote `tool_mode` to `.rails-ai-context.yml` only, and an initializer that
  already set `config.tool_mode` won on read, so choosing CLI mode changed
  nothing in such an app. It now updates the initializer line too, as it does
  for the tool selection. An assignment written in another shape, such as one
  read from `ENV`, is left alone and no second line is added beside it; the
  same now holds for `config.context_files`.
- **`--defaults` on the install generator asks nothing.** The legacy-files
  question still waited for an answer on a terminal.
- **`rails-ai-context init --mcp-only` no longer asks about legacy rule
  files**, matching the generator.
- **`rails_get_gems` filters by every category it prints.** The `category`
  parameter accepted 8 of the 19 categories, so `monitoring`, `admin`,
  `payments` and the rest could not be asked for.
- **A composed answer carries the static tier banner once.** `rails_get_context`
  repeated it for each tool the answer was built from.
- **`rails_ai_context/test_helper` loads the MCP SDK.** A spec for a custom
  tool raised `uninitialized constant MCP` when the helper was the first thing
  the suite required.
- **Descriptions say what the code does.** `rails_dependency_graph` no longer
  claims services and controllers, `rails_get_concern` no longer promises a
  `summary` level that differs from `standard`, `rails ai:context:codex` no
  longer says it writes `.codex/config.toml`, and `init --help` no longer names
  `.mcp.json` as the one MCP config.

- **The docs say what the code does.** They were checked against the code,
  line by line. The install steps
  are listed in full in the guide, MCP config samples show the command the
  installer writes, every tool's parameters match its schema, and counts,
  defaults and error messages are the ones the code has. `rails ai:setup`,
  which was documented and never existed, is gone from the CLI reference.

## [5.32.1] - 2026-10-06

### Fixed

- **A structure.sql app names its PostgreSQL extensions the way the booted app
  does.** The static tier named an extension bare only when it lived in
  `public`. Rails names it bare when it lives in the connection's current
  schema, the first entry of `schema_search_path`, so an app with
  `schema_search_path: "app,public"` saw `app.pg_trgm` without a boot and
  `pg_trgm` with one. The static tier now reads the search path from
  config/database.yml, and on Rails before 8.0 names every extension bare, as
  that connection does.
- **Tables in every schema on the search path show without a boot.** The
  static tier listed only the tables in `public`, while the booted app lists
  every table in a schema on `schema_search_path` by its bare name. Both dump
  formats now read the search path from config/database.yml, or its older
  name `schema_order`, take `"$user"` as the configured username when the dump
  creates that schema, and when two schemas hold the same table name, show the
  one in the earlier schema, as PostgreSQL resolves it. When the search path
  holds more than `public`, the schema answer names it on a `**Search path:**`
  line, and the JSON answer under `search_path`.
- **A table Rails 8.0 dumps twice lists its columns, foreign keys and check
  constraints once.** Before Rails 8.1, schema.rb writes a table and its
  foreign keys once per search path schema holding its name, and the static
  tier listed each of them twice.
- **A structure.sql app lists plpgsql, as the booted app does.** Every
  PostgreSQL database starts with plpgsql, so the booted app lists it, but
  pg_dump leaves it out of the dump. The static tier now adds it, named
  `pg_catalog.plpgsql` on Rails 8 and `plpgsql` before, unless the dump drops it.
- **Extensions are listed in name order, with or without a boot.** The booted
  app listed them in the order the database created them and the static tier
  in the order the dump wrote them, so the same app gave two orders.
- **Enum types are named the way the booted app names them.** The enum list
  holds the types in a schema on the search path, bare in the current schema and
  schema-qualified otherwise, or every type by its bare name before Rails 7.1. A
  column's enum type is bare when the search path finds that type first, and
  qualified otherwise. A schema.rb from before Rails 8.1 already holds these
  names and is read as written; a Rails 8.1 schema.rb qualifies every name, and
  the static tier renames them. How the dump names things follows its
  `ActiveRecord::Schema[8.1]` stamp, the Rails that wrote it, or none for one
  Rails 6.1 or earlier wrote, so a schema.rb not dumped again since a Rails
  upgrade still reads right; how the connection names them follows Gemfile.lock,
  or the stamp when the lock names none. Both tiers list enum types in name
  order, and a table's Enum types section pairs each column with the type the
  search path finds for it, so a column `mood` whose type is `public.mood` shows
  that entry. The booted app reads its search path with SQL on every Rails
  version.
- **A table outside the search path stays out of the table list but can still
  be looked up.** Without a boot, a schema.rb table in another schema was
  listed and counted, while the booted app leaves it out. Both tiers now leave
  it out of the list in both dump formats, and both find it by its
  schema-qualified name: `schema --table audit.events`, and the columns of a
  model whose `table_name` is `audit.events`. A listed table is found by its
  qualified name too, so `app.users` answers as `users` does. The booted app
  reads such a table only when asked for it, so an app with a schema per
  tenant pays nothing for it at boot. On Rails 8.1, whose schema.rb holds only
  the search path schemas by default, the not-found answer for another
  schema's table adds that `config.active_record.dump_schemas = :all`
  includes it.
- **`"$user"` on the search path reads the user from a database URL too.** A
  `DATABASE_URL`, `<NAME>_DATABASE_URL` or the entry's `url:` now supplies the
  username, and a `schema_search_path` in its query, over the entry's own
  keys, as Rails merges a URL over the rest of the entry.

## [5.32.0] - 2026-10-06

### Added

- **`model_details` lists more of what a model declares.** Under Macros:
  `attribute` (with its type and default), `alias_attribute`, `has_rich_text`,
  `strict_loading_by_default`, `implicit_order_column`, `locking_column`,
  `store_full_sti_class`, `attr_readonly` and `query_constraints`, in both
  tiers; a setting assigned inside a method or a nested class is not listed as
  the model's. An STI model names its parent (or a base its subclasses) and its
  type column, honoring `inheritance_column`, and only where the table has that
  column (the static tier reads the schema dump). A model whose base class calls
  `connects_to` gets a Database line with the call as written and the class it
  comes from, in `model_details` and `get_context`; a call under a condition
  says `(only if ...)`, and otherwise the model's columns come from the schema
  of the database it writes to. (#294, #390, #395)
- **`model_details` lists a model's `default_scope`** at the top of Scopes,
  declared as the macro or as `def self.default_scope` in the model's own class
  (not a class or module nested in its file), with `all_queries: true` when
  declared. A base's default scope comes first, in the order Rails stacks them.
  (#295)
- **`model_details` reads common model gems.** An `aasm` machine shows its
  states, initial state, events and transitions, and `has_paper_trail`,
  `friendly_id`, `mount_uploader`, `monetize` (with the attribute it adds),
  `pg_search_scope`, `acts_as_list` and other gem macros get a line each, as
  written. The static tier lists the `belongs_to` that `acts_as_tenant`
  declares. A macro written inside a method body or a nested class is not
  credited to the model, and `aasm.current_state` in a method opens no second
  machine. (#389)
- **`model_details` lists each index a Mongoid document declares**, as written,
  and the fields and indexes its included concerns declare. (#412)
- **In an Apartment app, `model_details` says where a model's table lives**: in
  the shared schema (`excluded_models`) or in each tenant's schema, whatever the
  `Apartment.configure` block calls its parameter. A list built with `+=` or
  `<<` is named as computed. (#415)
- **The schema lists views, materialized views and SQLite virtual tables** in
  both tiers (scenic's schema.rb, structure.sql, the connection), labelled in
  the listings. The table view shows a view's SQL or a virtual table's module,
  with its columns by name alone, and the indexes declared on a materialized
  view. Views and virtual tables are not counted as tables with no model file,
  and a table the dumper could not write is listed with its reason. Known limit:
  booted on Rails 7.x with SQLite older than 3.37, a virtual table's shadow
  tables still list as tables. (#354)
- **`job_pattern` shows more of how a job runs.** A job's page shows its
  `queue_with_priority`, `enqueue_after_transaction_commit`, Solid Queue
  `limits_concurrency` and its enqueue, perform and `after_discard` callbacks;
  `retry_on` keeps its `queue:`, `priority:` and `jitter:`, and a Sidekiq
  worker's `sidekiq_retry_in` and `sidekiq_retries_exhausted` blocks are listed
  under its retries (the worker listing names such a block by its macro only). A
  priority given as a lambda reads as computed. A job that includes
  `ActiveJob::Continuable`, itself or through a base, is marked so, with the
  steps its `perform` runs in order. (#392, #409)
- **`job_pattern` names the queues Solid Queue's workers poll** in
  `config/queue.yml` and flags every job queue no worker polls, in the listing
  and on the job's own page, when the app runs Solid Queue (its config sets
  `active_job.queue_adapter = :solid_queue`, or sets no adapter and the Gemfile
  has `solid_queue`). (#396)
- **delayed_job's `handle_asynchronously` methods are listed** with their
  options, in `job_pattern` and `model_details`, where `job_pattern` used to say
  No jobs found. A method a concern wraps is listed under each model that
  includes the concern, directly or through another concern. (#410)
- **`mailers` lists Action Mailbox and more mailer settings.** The mailboxes,
  the routing rules in the order Rails tries them with the mailbox each sends
  to, and each mailbox's processing callbacks. Each mailer shows its own
  `default`, `layout`, helpers and callbacks, the template formats of each
  action and its preview class; the full listing names the queue `deliver_later`
  uses, the interceptors and observers the config registers, and the mailer
  preview paths. (#386, #393)
- **`env` lists environment variables from more places**: the env Kamal's
  `config/deploy.yml` sets at the top level, for each role
  (`servers.<role>.env`) and for each `env.tags` tag (secret names, never
  values, and clear values, except one holding a URL or a key-like token, or
  under a secret-named variable, which shows as hidden, and one an ERB tag sets,
  which says so; a `config/deploy.<destination>.yml` is named as not read), the
  setting keys in the config gem's `config/settings.yml` and
  `config/settings/<env>.yml` when the bundle has the config gem, each
  `Anyway::Config` class's attributes with the env names they read (values left
  out), the ENV names `Rails.app.creds` and `Rails.app.envs` read on Rails 8.2
  (`require(:stripe_api_key)` is `STRIPE_API_KEY`, nested keys joined by `__`),
  and the ENV names read in `config.ru`, `db/seeds.rb`, `db/seeds/` and the Ruby
  scripts in `bin/`. (#397, #398, #404, #417)
- **`config` lists what runs in front of Rails and what CurrentAttributes
  holds**: the middleware `config.ru` adds (with the `if` it runs under, and the
  `map` it sits inside when that map runs the app itself) and the `map` mounts
  that run their own Rack app, in the static tier too, and each
  CurrentAttributes class's attributes, their defaults and its reset hooks.
  (#398, #399)
- **`env_config` lists the config keys `config/application.rb` sets for every
  environment** (`config.x` included) and, for each `config_for` call (a name,
  or `Rails.root.join` of literal parts), the keys its YAML file gives the
  running environment, or the environment a literal `env:` names. A file on
  `sensitive_patterns`, outside the app, or over `max_file_size` is named with
  that reason and its keys are not read. (#394)
- **`active_support` lists the ActiveSupport::Notifications events the app
  subscribes to** (`subscribe`, `monotonic_subscribe`, and a Subscriber's
  `attach_to`, inside the class with or without `self.`, or called on it
  afterwards) with the file and line of each, in both tiers. An `attach_to`
  lists one `<method>.<namespace>` event per public method the subscriber
  defines in that file, and says so in words when it defines none. (#387)
- **`onboard` lists the app's own tooling**: its custom rake tasks (Rakefile,
  `lib/tasks`, `rakelib`) with their arguments, the description `rake -T` prints
  and the file, one entry for a task defined in several places (the first 15 at
  standard detail, every one at full), its own generators (`bin/rails generate
  service`), the `lib/templates` files that replace a built-in generator's
  template, and the Railties under `lib/` with their initializers. (#385, #400)
- **`onboard` and the gems resource read more Ruby version sources.** A Ruby
  engine other than CRuby is named from `.ruby-version`, `.tool-versions`, the
  Gemfile `ruby` line or the lockfile ("declaring JRuby 9.4.8.0 (Ruby
  3.1.4p0)"), where a `jruby-` `.ruby-version`, or a bare `jruby` one, gave no
  Ruby at all. A version pinned in mise (`mise.toml`, `mise.local.toml`,
  `.mise.toml`, `mise/config.toml`, `.mise/config.toml`, `.config/mise.toml` or
  `.config/mise/config.toml`) is read when no other file names one. (#420, #421)
- **`controllers` and `view` say which layout a controller renders in**
  (declared, inherited, set by an app concern it includes, or found by name),
  and `controllers` lists the `allow_browser`, `protect_from_forgery`,
  `add_flash_types`, `default_form_builder` and `wrap_parameters` settings it,
  its ancestors and their app concerns declare. (#337)
- **`controllers` lists the filters authorization gems add**: cancancan's
  `load_and_authorize_resource`, `load_resource`, `authorize_resource`,
  `check_authorization` and `skip_authorization_check`, and acts_as_tenant's
  `find_tenant_by_subdomain`, in both tiers; one passed `prepend: true` is
  listed first, where cancancan adds it. Each is read only when the lockfile
  resolves that gem and no class on the chain defines a class method of the same
  name. A responders class-level `respond_to :json` shows its formats in both
  tiers, and a subclass shows the formats its ancestors declare, as responders
  copies them. (#406, #407)
- **`view` marks template and partial variants and locales**:
  `show.html+mobile.erb` is the `mobile` variant of `show`, and
  `show.fr.html.erb` its `fr` locale. (#408)
- **`routes` lists the endpoints of a mounted Grape API** under its mount: verb,
  full path with prefix and version, and declared params, with a `route_param`'s
  param and a params block before a namespace given to every endpoint inside it.
  Read from `app/api` and `lib/api` in both tiers; an edit there refreshes the
  MCP server's cached answer. (#411)
- **`service_pattern` reads more service shapes.** It reads `app/interactions`
  and `app/interactors` as well as `app/services` (so does the generated files'
  Services line), lists an interactor organizer's steps in order, and shows an
  Initialize line and an Inputs section for a service whose constructor comes
  from T::Struct `const`/`prop`, Dry::Struct `attribute`, dry-initializer
  `param`/`option` or the attr_extras initializers. Dry::Struct attributes and
  dry-initializer params and options an app superclass declares are included,
  marked with the class they come from. (#402, #403)
- **`conventions` and `analyze_feature` list the models an admin gem exposes**:
  ActiveAdmin (with the params it permits), Administrate, Avo (2 and 3 resource
  naming), Madmin and Trestle. (#405)
- **`conventions` lists `.standard.yml`, `.erb_lint.yml` (or the older
  `.erb-lint.yml`), `sorbet/config` and `Steepfile`** under Notable config
  files, beside `.rubocop.yml`. (#422)
- **The package manager is found at the JS workspace root.** `frontend_stack`
  and `conventions` name it when the lockfile sits in a workspace root above the
  app (never above the git root), and `frontend_stack` says which directory that
  is. (#401)

### Changed

- **A configured frontend directory outside the app root is read for its
  manifests.** A `frontend_paths` entry such as `../web-client`, and the JS
  workspace root above the app, are read for `package.json`, lockfiles and the
  presence of a bundler config only, plus a configured entry's `tsconfig.json`
  and the configs it extends inside that directory. `frontend_stack` reports the
  framework, build tool, package manager and TypeScript settings and names the
  directory instead of calling the app API-only; an entry inside the app root
  gets the same build tool and package manager answer. docs/SECURITY.md lists
  this read under "Frontend roots outside the app". (#377, #401)
- **An app with no lockfile of its own reads the bundle `config/boot.rb` points
  at.** In an engine's `test/dummy`, static `onboard`, `gems`, `env` and the
  Rails version read the Gemfile and lockfile its `BUNDLE_GEMFILE` names when
  they sit inside the app's git repository; outside one, they say that bundle is
  not read and name it. docs/SECURITY.md lists this read, and the engine source
  a booted `test/dummy` reads, under "The bundle config/boot.rb declares" and
  "The engine an app's test/dummy runs in". (#381, #423)
- **The controllers payload carries `rate_limits`**, one entry per `rate_limit`
  call, in place of `rate_limit` and `rate_limit_parsed`. `controllers` prints
  every limit a controller declares, whole when the call spans lines, and in a
  controller's own detail each limit an ancestor declares, named by the class
  that declares it. (#332)
- **A booted filter an outside module defines carries that module as
  `from_concern`.** With `include ActiveStorage::SetBlob`, `set_blob` reads
  `(from ActiveStorage::SetBlob)` and is never labelled as not declared in the
  controller chain; an `on_load` filter beside it still is. (#293)
- **A strong params entry's `nested` list keeps a doubly-wrapped list as an
  inner array.** `params.expect(thing: [items: [[:sku, :qty]]])` carries
  `"items" => [["sku", "qty"]]`, where it was flattened to the single-hash
  `["sku", "qty"]`, and the `controllers` summary prints it as
  `items: [[:sku, :qty]]`. (#333)
- **The views payload no longer carries `conditional_layouts`.** Each controller
  entry carries `layout` and `settings` instead. (#337)
- **The mailboxes payload drops each mailbox's `routing` list** (`{pattern,
  action}`). A mailbox carries `routed_from`, the patterns that send to it, the
  section gains a top-level `routes` list (`{pattern, mailbox, file}`) in the
  order Rails tries them, and a mailbox's `file` is relative to the app root
  (`app/mailboxes/replies_mailbox.rb`), not to `app/mailboxes`. (#386)
- **A job's `callbacks` in the jobs payload holds the declarations as written**
  (`before_perform :log_start`) in place of the bare macro names
  (`before_perform`). (#392)
- **A Mongoid model's payload always carries `collection:`**, the `store_in`
  name or the one Mongoid derives (`admin_shelves`), where it was set only for
  `store_in`. An embedded document carries `embedded_in:` (its parent class)
  in its place, and a subclass of a document (`class Ebook < Book`) is a
  Mongoid model with its root's collection and fields and `parent_model:`,
  where it was read as an ActiveRecord model with an `ebooks` table. (#382)
- **`schema --table` JSON for a name that holds different tables in two
  databases is `{table:, databases: {<name> => table}}`** instead of one table's
  keys at the top level. (#356)
- **Views are counted apart from tables.** Schema entries carry `kind:` (`view`,
  `materialized_view`, `virtual_table`) in JSON, `total_tables` leaves views
  out, and the schema headers read `116 tables and 2 views`. `onboard` counts
  tables only. (#354)
- **`encryption_details` options are the source text.** Each `encrypts` entry
  carries every option as the file writes it (`"true"`, not `true`), a
  `normalizes` entry carries its `with:` lambda and other options as written,
  and `generates_token_for` its `expires_in` as written. (#391)
- **`concern` lists only what an includer gains under Class Methods**:
  `class_methods do`, `module ClassMethods`, and a `def self.x` written in
  `included do`. The module's own `def self.x` and `class << self` methods move
  to a new Module Methods section, and its `def self.included(base)` (or
  `extended`, `prepended`) hook is listed under neither. A `def self.x` or
  `class << self` written inside `class_methods do` belongs to ClassMethods
  alone, so neither section lists it. (#312)
- **The tests payload's `factories` carries `unread: true`** when a test helper
  loads factories from a path built at run time. Its `count` is then the files
  of the paths that were read, and nil when none was; `test_info` and `onboard`
  print no file count in that case. (#373)
- **`search_docs` no longer accepts `source: "api"`**, which never had entries.
  The valid sources are all, guides, stimulus, turbo and hotwire. (#322)
- **The auth payload's `has_secure_password` lists only models with the
  default password.** A named one (`has_secure_password :six_digit_code`) goes
  under a new `secure_password_digests` key, model => attributes. A class
  written across several files keeps its password, and a nested class's
  digest is not credited to the outer model. (#369)
- **`model_details` Structure sections no longer share a line.** Each section
  ends on the line before the next one starts, so a 3-line model reads
  `class definition(1-1) → associations(2-3)` where 5.31.0 printed `(1-2)`.
- **The schema payload's `declared_tables` includes db/schema.rb's
  `create_virtual_table` names and the tables it records as "Could not dump
  table".** The booted `schema` line that compares
  declared and connected tables counts a virtual table as a table and a view
  as neither, as the header above it does, so the two numbers match.

### Fixed

- **Three crashes on older or unusual setups are gone.** After a boot that fails
  inside a Rails 7.0 app's activesupport (Logger not loaded), the static tier
  answers instead of every tool crashing. Booted tools no longer fail with
  "wrong number of arguments" on a Rails 7.0 app whose bundle locks zeitwerk
  2.5; the gem now accepts zeitwerk 2.5. CLI tools no longer crash with
  Encoding::CompatibilityError on a non-ASCII argument under a C or other
  non-UTF-8 locale. (#272, #273, #275)
- **A Sinatra app with `config/environment.rb` and `app/` is not read as a Rails
  app**; both tiers answer "No Rails app found". With no lockfile, a Gemfile
  that names neither rails nor railties decides the same before anything boots,
  so the tree's own `bundler/setup` never runs and never writes a lockfile into
  it. A tree whose `config/environment.rb` loads but defines no Rails
  application, with no lockfile to decide, reports a failed boot and answers
  from the static tier. (#274)
- **An app without Active Record says so.** `schema` says introspection does not
  apply, `onboard` no longer says "on unknown", and `model_details` says there
  is no Active Record model by that name. A sequel-rails app gets "this app uses
  Sequel; ActiveRecord schema introspection does not apply" instead of id-only
  tables replayed from Sequel migrations, and a replay behind an empty schema.rb
  says the dump declares no tables. (#364, #383)
- **Gems are read from `gems.rb` and `eval_gemfile` files.** An app on `gems.rb`
  and `gems.locked` reads its gems, Rails version and Ruby version in `gems`,
  `onboard` and `doctor` as one on `Gemfile` does, and gems declared in a file
  named by `eval_gemfile` are read, so `env`, `gems`, `helper_methods` and the
  app-kind checks see them. (#418, #419)
- **A new Rails 8 app reads right.** `onboard` names the adapter database.yml
  declares when there are no tables yet, where it said "on unknown"; `schema`
  lists the solid_queue, solid_cache and solid_cable tables from their own dump
  files and says the primary database has no tables yet. `onboard --detail full`
  says "Dockerfile: present." and "Deployment: kamal.", names a `Procfile.dev`
  on its own line instead of reporting a Procfile, and no longer prints an empty
  "File Storage & Rich Text" heading. The migrations list names a migration
  `active_storage:install` or `action_text:install` copied by its class, without
  the scope suffix. (#276, #280, #281, #284)
- **`config` reports the Action Cable adapter of the current environment**
  (solid_cable in a default Rails 8 production, not the development block's
  async) and keeps the Database line when the environment lists several
  databases. `observability` reports Rails 8.1's event reporter (`Rails.event`)
  as available, with its subscriber count. (#285, #286)
- **`test_info` reads Rails 8.1 test setups.** It and `onboard` name
  `config/ci.rb` (`rails_ci`), Buildkite, Jenkins and Bitbucket Pipelines as CI,
  and `test_info` lists the steps `bin/ci` runs. It lists `test/test_helpers`
  (where the authentication generator puts `SessionTestHelper`) as test helpers,
  no longer lists `test/helpers` helper tests as helpers, and shows the
  `parallelize`, `fixtures` and `driven_by` calls. (#277, #287)
- **Rails 8 generated authentication reads right.** `controllers` no longer
  drops the authentication filter from every controller: a `skip_before_action`
  inside a class method (`allow_unauthenticated_access`) applies only where a
  controller calls that method, with the options the call passes, also through a
  class method of its base, or of a concern either one includes, that calls it.
  `conventions` builds the controller test's sign-in from the call the app's
  tests make (`sign_in_as`), and signs in the app's own users fixture where the
  tests sign in a variable set elsewhere. (#288, #289)
- **`read_logs` reads the level a formatter writes**, never a word in the
  message, and reads Sidekiq's 6/7, 8 (colored) and JSON formats and
  rails_semantic_logger's one-letter level. It filters by level only when most
  lines carry a severity; otherwise (Rails' default dev and 8.0+ production
  formatter) it shows every line and says it cannot filter by level. It reads a
  rotated log (`file: "development.log.0"`) and lists rotated logs under the
  available files. (#278, #343)
- **Static `routes` draws more of what Rails draws.** Shallow nesting,
  `path_names`, a `new do` block, every path of a multi-path route (Rails 8.1
  refuses that form, so on 8.1 it counts as not expanded), routes inside
  `controller :x do`, `options` routes, and the routes of a method defined in a
  route file, where it is called. A resource whose options are a variable, and a
  call it cannot expand (`load`, `use_doorkeeper`, `ActiveAdmin.routes(self)`,
  also inside a `constraints` or `authenticate` block), count as not expanded
  instead of listing seven actions or vanishing; `direct` and `resolve` are no
  longer counted, and a lambda mount counts as the booted tier counts it. Routes
  an initializer adds with `Rails.application.routes.prepend` or `.append` are
  listed first and last, as Rails draws them, including one registered inside
  `after_initialize`, which Rails runs before it draws the routes; one
  registered inside another `on_load` hook counts as not expanded, since that
  hook may run after the draw. The framework count says it covers only the app's
  route files, and that routes Rails' own engines and gems draw are read only
  with the app booted; `onboard`, the rake summary and the generated context
  files say so beside their route count too. (#283, #325, #326, #328)
- **A route, mount or filter under a condition carries it.** Static `routes`
  marks a route under `if`/`unless`, a `case` branch or an `&&`/`||` guard
  (`case Rails.env`, `Rails.env.development?`, `ENV[...]`) with that condition.
  A mounted app in the `routes`, `engines` and `onboard` lists and the generated
  context files, and a controller filter or skip declared under one
  (`before_action :x if Rails.env.test?`), carry it too, on both tiers; a skip
  under one leaves the filter in the chain, and the generated files no longer
  count such a filter as global. (#327)
- **`routes --detail full` prints each route's constraints and defaults** beside
  its path, as `bin/rails routes` does, on both tiers, and escapes the `|` in a
  merged `PATCH|PUT` or `via:` verb so each route stays one table row. (#279,
  #329)
- **Engine routes are counted.** Run from a mountable engine's root, `routes`
  and `onboard` list and count the engine's own routes instead of 0, including
  an engine whose namespace does not match its path (`PgHero::Engine` in
  `lib/pghero/engine.rb`). `engines` counts a loaded engine's routes the way
  `routes` does, PATCH and PUT as one, and counts its redirects and lambdas
  beside them (`23 routes, 2 redirect or lambda routes`). (#379, #380)
- **Booted from a mountable engine's `test/dummy`, the engine's own code is
  read.** `model_details`, `controllers` and the other class listings include
  the engine's own models and controllers, name their files relative to the app
  root (`../../app/models/...`), and list and render the views and layouts in
  the engine's `app/views`; `test_info`, `analyze_feature` and `generate_test`
  read the engine's test suite. With `--no-boot` the test tools read it too when
  the engine's bundle is inside the app's git repository. When it is not, the
  test framework reads "not read" in `test_info`, `onboard` and the generated
  context, where it said "no tests yet", and a `test_info` model or controller
  search says the engine's suite was not searched. `controllers` with
  `--no-boot` from a `test/dummy` says the engine above it is not read, where it
  listed no controllers and said nothing, and `view` and `partial_interface` say
  the engine's views are read only with the app booted. (#381)
- **`view` lists more templates.** Templates with no handler extension
  (`pwa/service-worker.js`, `pages/about.text`), which Rails renders with its
  raw handler, are listed and shown, each fenced by what renders it. View paths
  `config/application.rb` adds to `config.paths["app/views"]` are read, so a
  template under `app/views/custom` is listed as `posts/show` and an overlay
  such as `enterprise/app/views` is listed at all; `helper_methods` and
  `stimulus` read those paths too. On an API-only app that keeps the two mailer
  layouts `rails new --api` creates, `view` lists them instead of saying
  `app/views` does not exist. (#282, #338, #346)
- **`partial_interface` reads strict locals and implicit renders right.** A
  strict locals comment that ends in `-%>`, has a default with parentheses, or
  is the empty `locals: ()` (now said to accept no locals) is read. `render
  @posts` is credited to the partial Rails renders: under the view's controller
  namespace unless `prefix_partial_path_with_controller_namespace` is off
  (booted, as ActionView::Base holds it; unbooted, as `config.action_view`,
  ActionView::Base or an `on_load(:action_view)` block sets it in
  config/application.rb, the environment file or any initializer), or at the
  path a model's `to_partial_path` returns when it returns a string literal.
  `render @post.comments` goes to the partial of the records the association
  the model declares holds (its `class_name:` when it has one), a chain on a
  receiver that is no model (`current_user.posts`) goes to the partial of the
  records it names, a trailing call on a collection (`@posts.first`,
  `@posts.recent`) keeps that collection's records, and a chain the app's
  models cannot resolve, or a `through:` association that names its
  `source:`, is credited to no partial. The `view` tool's `renders:` list
  reads the call the same way. (#323, #324)
- **`schema` shows more of each column and table**, in both tiers: precision,
  scale, limit, the unsigned flag and collation, the table comment, unique
  constraints, a MySQL text or blob column's size (`size: medium`), index
  options (using, include, order), foreign key actions with the deferrable mode
  and `validate: false`, the enabled extensions, the primary key (a composite
  one as its columns, in `model_details` too, which also names a key the model
  sets with `self.primary_key =`, and the table's beside it when they differ),
  and with `--table` the check constraints (a MySQL one without the parentheses
  MySQL adds), the enum types its columns use with their values, and generated
  columns with their expressions. A `t.virtual` column is typed by its `type:`
  in every static source, migration replays included. (#290, #291, #292, #352)
- **`db/structure.sql` reads like schema.rb.** A structure.sql app gets the
  column types schema.rb gives the same table (hstore, citext, enum with its
  type, jsonb, timestamptz, binary, time, integer with its limit, unsigned),
  plus table and column comments, and its extensions; an index shows its method,
  order, operator class, prefix lengths and INCLUDE list, and a table its unique
  constraints. On SQLite, a table with a multi-line foreign key or a dump with
  no semicolons is read whole, and `sqlite_sequence` is not listed as a table.
  On MySQL, a `FULLTEXT KEY` or `SPATIAL KEY` line is an index with its type,
  not a column. (#348, #349, #350)
- **MySQL column types read as the dumper writes them.** A schema.rb column
  written as `t.column "kind", "enum('a','b')"` is listed with that type instead
  of dropped, and the booted tier names MySQL enum, set and timestamp columns
  the same way. (#351)
- **A schema.rb dumped with more than one schema names a public table by its
  bare name** (`users`, not `public.users`), so `--table users` and the `User`
  model find it; foreign keys, indexes and enum types follow. (#353)
- **The static tier reads the database the app configures.** The adapter comes
  from `DATABASE_URL` or `<NAME>_DATABASE_URL` when set, and from a `url:` in
  database.yml, as Rails merges them, and the replayed schema types its implicit
  primary keys by that adapter. The schema comes from the dump the app
  configures: database.yml's `schema_dump` name and `schema_format = :sql`
  (database.yml on Rails 8.0.3 and later, else
  `config.active_record.schema_format`, which Rails applies after every
  initializer, and only then `ActiveRecord.schema_format`); the doctor, schema
  version, tool guide, onboarding setup command and missing-table messages name
  the same file, a configured dump over `max_schema_file_size` is reported as
  too large, and a change to any `.sql` dump under `db/` refreshes the MCP
  cache. (#355, #357)
- **The MCP cache, live reload and `watch` cover all of `app/`, `test/` and
  `spec/`.** An edit to a mailer preview, a fixture, a factory, a spec or any
  file under `app/` that a tool reads refreshes the cached answer. A bundler's
  output in `app/assets/builds` does not, and a re-recorded VCR cassette does
  not either.
- **A table in a secondary database is found** by `schema --table`,
  `model_details`, `analyze_feature`, `diagnose`, `migration_advisor`, the
  controllers schema hint and the model resource. The table view names every
  database that holds it, and where one name holds different tables in two
  databases it shows each database's columns and models. `migration_advisor`
  passes `--database <name>` so the migration lands in that database's
  migrations_paths. For a database only another environment configures (Rails
  8's queue, cache and cable outside production), the Run line sets that
  `RAILS_ENV` and names its migrations_paths; when no environment configures
  it, no Run line is given. It also leaves out `foreign_key: true` on a reference between
  tables in different databases. A replica or a `database_tasks: false` entry is
  not listed as a database of its own. (#356)
- **Migration replay follows what Rails runs.** It reads migrations in
  subdirectories of `db/migrate` and in the migrations_paths database.yml sets
  (for the primary and for a secondary with no dump yet), and the migrations
  listing, the pending check and `doctor` read the same directories; a migration
  file symlinked from outside the app is not read, and a secondary database's
  line in `schema` names its pending migrations. A `revert` block is undone (a
  nested one runs forward), and `revert SomeMigration` counts as a statement it
  could not follow. One column is kept when both branches of an `if` declare it,
  temporary and `if_not_exists` tables are skipped, `as:` and `execute "CREATE
  TABLE"` tables are read (a heredoc over several lines too), check constraints
  are replayed, `rename_index` is followed, and `Migration[5.0]` tables get
  integer keys. An `execute` whose CREATE TABLE is built at run time counts as
  not replayed. (#360, #361, #362, #363)
- **Static primary keys and table names read as Rails reads them.** A primary
  key written as `id: { type: :string, limit: 36 }` is typed `string, limit:
  36`, and a model whose class, base class or app sets `pluralize_table_names =
  false` reads its singular table with its columns. (#358, #359)
- **`model_details` prints every association option** (`as:`, `counter_cache:`,
  `touch:`, `inverse_of:`, `extend:`, `before_add:`, the foreign key a
  `has_many` or `has_one` declares and the rest) and an extension block's
  methods; `callbacks` lists association callbacks; and `--no-boot` reads
  `required: false` as optional and `query_constraints:` as the foreign key (a
  `has_many` prints the option). (#296)
- **`model_details` reads more model declarations.** A `validate do ... end`
  block is a custom validation with its `on:`/`if:`/`unless:` and first line. An
  enum shows its `default:` and, with a prefix or suffix, the methods Rails
  defines (`kind_lead?`). A prefixed delegate names the methods it defines
  (`owner_name`) and `private: true` is marked. Each store column is listed once
  with its accessors, including the names `prefix:` and `suffix:` give. Columns
  dropped with `self.ignored_columns` are left out and listed on an "Ignored
  columns" line. `encrypts`, `normalizes`, `serialize` and `generates_token_for`
  show every option (`expires_in: 2.days`, or `never`), and a named
  `has_secure_password :recovery_password` keeps its name. A Mongoid document's
  schema hint in `controllers` names its collection and `_id` key instead of an
  empty table, and a field shows its default. An array constant wrapped in
  `Ractor.make_shareable` is listed under Constants. A validation, association,
  scope or enum written in a method nothing calls is not listed. (#302, #305,
  #306, #307, #309, #382, #391, #414)
- **`delegated_type`, `has_secure_token` and `accepts_nested_attributes_for` are
  read.** The static tier lists the polymorphic `belongs_to` that
  `delegated_type` declares, both tiers name its types (booted asks the model's
  `<role>_types` when the source names them through a constant, and the static
  tier names that constant as not read), and `model_details` lists
  `has_secure_token` and `accepts_nested_attributes_for` under Macros. (#365)
- **`callbacks` and `model_details` read callbacks as Rails registers them.** A
  callback the model removes with `skip_callback`, by name or by callback
  object, is not listed (a conditional skip shows as the negated condition). A
  callback object (`after_commit AuditTrail`, `before_validation
  PostNormalizer.new`) prints as the class or expression the model passes. A
  concern's `prepended do` block applies only to a class that prepends it, and
  its `included do` block only to one that includes it. (#303, #304, #310)
- **Models outside `app/models` are found**, in both tiers: in another `app/*`
  directory such as `app/domain`, or under a path `config/application.rb` adds
  to `eager_load_paths` or `autoload_paths`, when its superclass is a model. A
  class there that is not a model is left out even when it does not load, and
  the lib subdirectories `autoload_lib(ignore:)` names are not read. The
  static tier also finds models under a symlinked directory or file in
  `app/models` that points inside the app, a model assigned
  `Class.new(ApplicationRecord)` with what its block declares (the
  `self.table_name` it sets included), and reads a job assigned
  `Class.new(ApplicationJob)`, or a class whose parent is such a base, the
  same way. An assignment counts only when the file's path names it, so an
  error constant such as `PaymentError = Class.new(StandardError)` is never
  listed as a service, serializer or model. The static tier also merges a
  module prepended after the class body (`Note.prepend(EE::Note)`,
  `prepend_mod_with("Note")`). (#344, #347, #413, #416)
- **Booted `model_details` no longer credits every model with a gem's base
  mixins**, such as Kaminari's two modules and `page` and `default_per_page` on
  the app's abstract base, or on a model that subclasses ActiveRecord::Base
  itself, which Kaminari reaches the same way. (#371)
- **Method listings read more of how Ruby defines methods**, in `model_details`,
  `concern`, `service_pattern` and every tool that reads a file's methods. A
  `private` inside `class << self` or a `concerning` block no longer hides the
  public methods and actions after it. `def Widget.x` is a class method,
  `private_class_method` methods are private, a `def self.x` after `private`
  stays public, and a `module_function` method is a module method
  (`self.total(items)`). Methods defined with `alias`, `alias_method`, `attr_*`,
  `define_method`, `class_attribute` and `cattr_*`/`mattr_*` are listed, an
  inline `private attr_reader :x` or `protected attr_writer :y` keeping its
  visibility, and `service_pattern` writes the class-side reader, writer and
  predicate a `class_attribute` defines with `self.`. A method in a scope or
  association extension block, a `concern :Name do` block, or a `Struct.new`,
  `Data.define`, `Class.new` or `Module.new` block is not the enclosing class's;
  one assigned to a constant is that constant's, and a `Module.new` held in a
  local is the enclosing class's, where it is included. In `model_details` the
  methods written with `def` come first, so a long run of delegations no longer
  pushes them past the 25-row cap. (#297, #298, #308, #388)
- **A one-line or endless method is cut at its own line.** `callbacks` and
  `concern --detail full` show `def strip_name; end` or `def wrap_save = yield`
  under `(line N)` instead of running to the end of the class, and `search_code`
  trace cuts such a body the same way. (#301)
- **`search_code` finds more definitions.** Definition and trace modes find
  `private def x`, `def Widget.x`, `ruby2_keywords def x` and other modifier
  forms; trace counts a call inside an endless def body as a call site; class
  mode finds `class Billing::Ledger`, `class ::Top` and a constant assigned
  `Data.define`, `Struct.new`, `Class.new` or `Module.new`. (#300)
- **A compact class name resolves its superclass as Ruby does.** `class
  Api::UsersController < BaseController` gets the top-level `BaseController` as
  its parent and its filters, on both tiers. The static model list, job chains,
  service and component base detection, mailer chains and `generate_test` read a
  compact class the same way, so `class Admin::Thing < Base` is not a model when
  `Base` is a plain class. (#299)
- **`concern` lists a class that prepends the concern** under Included By.
  (#311)
- **`controllers` lists block, lambda and object filters, in the order Rails
  adds them to the chain** (after filters run last-declared first). A block or
  proc filter (`proc {}`, `Proc.new {}`) reads `block (line N)` and a lambda
  (`-> {}`, `lambda {}`) `lambda (line N)`, or `(line N of <file>)` when
  written outside the controller's own file (a concern's class method, an
  ancestor), each with its own `only:`/`except:`, in both tiers; every name a
  `before_action :a, :b` call gives is listed in the order Rails runs them (a
  lambda where it stands, the block last); the static tier reads
  `prepend_after_action`, `prepend_around_action` and `append_around_action`,
  each prepended filter at the front of the chain; `skip_forgery_protection`
  shows as the `verify_authenticity_token` skip it is. An object filter
  (`around_action TimingFilter.new`) reads `TimingFilter (object)` in both
  tiers, where the booted tier printed a memory address. The booted tier leaves
  out a block filter Rails or a gem adds (`allow_browser`, `rate_limit`), even
  when the bundle is installed under the app root. The static tier names a gem
  module the controller or one of its app bases includes
  (`include ActiveStorage::SetBlob`) as an included module not read, where a
  filter it adds would be missing, and leaves out a Rails module whose include
  adds no filter (`ActionController::Live`). `http_basic_authenticate_with` is a
  before filter with its `only:`/`except:`, never its credentials. (#293, #332,
  #335)
- **`controllers` reads strong params and delegated actions.**
  `params.expect(user: [tags: []])` reads as an array of scalars, and the
  summary lists nested keys, arrays and `key: {}` hashes beside the flat
  permits, a hash that names its keys with only those keys. An action defined
  with `def_delegators`, `def_delegator` or `delegate` is counted, so
  `controllers` and `validate` no longer report a route to one as missing.
  (#333, #334)
- **`helper_methods` lists the view helpers declared with `helper_method`** in a
  controller, a controller concern or a lib module the controller includes, each
  with the class or module that declares it. (#336)
- **`test_info` reads fixtures and factories where Rails and factory_bot load
  them.** Fixture files that open with an ERB line or use the `DEFAULTS` alias
  are read, subfolder sets such as `admin/posts` stay apart, `_fixture` and the
  labels its `ignore:` names are dropped, and directories a helper adds to
  `fixture_paths` are read (inside `RSpec.configure do |config|` too, on
  `ActiveSupport::TestCase` by name, and as a path built from `__dir__` or
  `__FILE__`); an RSpec `spec/fixtures` no helper loads gives no sets, and a
  file it cannot parse lists its labels. A fixture file that links out of the
  app or to a sensitive file is not read, here or by `generate_test` and
  `conventions`, and a file over `max_test_file_size` is named as too large. A
  label or value ERB computes (`row_<%= i %>`) is shown as ERB, and such a label
  is never written as a fixture key. Factories are found in `factories.rb`,
  `factories/`, `test/factories.rb`, `spec/factories.rb` and each pack's
  `spec/factories` and `test/factories` (both suites' when both exist). A helper
  that sets or appends to `FactoryBot.definition_file_paths` is followed when it
  then calls `FactoryBot.find_definitions` (added to the defaults
  factory_bot_rails already loaded) or `FactoryBot.reload` (in place of them);
  `config.factory_bot.definition_file_paths` is not read. Fabrication's
  fabricators are listed, `onboard` names Fabrication as the data setup of a
  fabricators-only suite, the generated context lists the fabricators directory,
  and a Cucumber `features/` tree is counted. (#313, #373)
- **`i18n` reads the locale files Rails loads.** `.rb` locales are read for
  their keys (the plural rule and transliteration settings under `i18n.plural`
  and `i18n.transliterate` are not counted as keys), `.yaml` files Rails ignores
  are not counted, files `config.i18n.load_path` adds or replaces (`+=`, `<<`,
  `=`) are listed and counted in both tiers, a sensitive file a `load_path` glob
  reaches is never read, and the Fallbacks section shows on a booted app whose
  `config.i18n.fallbacks` sets only default locales. (#314, #315)
- **Initializers in subdirectories of `config/initializers` are read** for the
  default locale, middleware, tagged logging, OmniAuth providers, component
  preview paths, CORS, Rack::Attack, inflections and the shard selector, and
  `config` lists them by their path, as Rails loads them at any depth. (#316)
- **`env` and `env_config` list what the app reads.** The environment variable
  catalog drops `RAILS_EAGER_LOAD` and `RAILS_EVENT_REPORTER`, which Rails never
  reads, and adds `SECRET_KEY_BASE_DUMMY`, `RAILS_DEVELOPMENT_HOSTS`,
  `RAILS_GROUPS`, `RAILS_CACHE_ID`, `RAILS_APP_VERSION` and
  `SOLID_QUEUE_IN_PUMA`. Credentials that decrypt to nothing are said to hold no
  keys. External services called as `Net::HTTP.get(URI("..."))`,
  `Net::HTTP.start("host")`, `Faraday.get("...")`, `RestClient`, `HTTP`
  (http.rb), `Excon`, `Typhoeus` or `URI.open`, and HTTP clients in `lib/` or
  `config/`, are listed; a loopback, private or unspecified (`0.0.0.0`) IP, a
  file name handed to a client, and a call in a comment or a string are not.
  `env_config` lists keys set with `<<`, `+=`/`||=`/`&&=`, an index write
  (`config.action_dispatch.default_headers["X-Frame-Options"] = "DENY"`), a
  write through an index read (`config.paths["app/views"] << "x"`), a method
  call or a block, and not a call whose value is used (`x =
  config.root.join("tmp")`), a method argument named `config`, or another
  library's config (`OmniAuth.config.test_mode`). (#317, #318, #319, #320)
- **`active_support` lists files that sign with
  `Rails.application.message_verifier`**, `message_verifiers` or
  `ActiveStorage.verifier`, and not a file that only rescues
  `MessageVerifier::InvalidSignature` or names one in a comment or a string.
  (#321)
- **`search_docs` finds the 21 Rails guides the index lacked** (upgrading,
  engines, autoloading, error reporting, generators, core extensions and more).
  A guide newer than the app's Rails links to main and says so, since the app's
  stable branch has no file for it. (#322)
- **`frontend_stack` names the asset pipeline and CSS and build tools.** A
  Propshaft or Sprockets pipeline is named (with Sprockets' `manifest.js` link
  lines), an app with no JavaScript build is said so, and an app is called
  API-only only when `config.api_only` is set. webpack, rollup or bun is named
  as a jsbundling-rails app's build tool, and `conventions` names Rollup and
  reads bun from the text `bun.lock`. `conventions` and `frontend_stack` name
  Tailwind CSS or Bootstrap on a `rails new --css` app. (#339, #340, #341)
- **`validate` checks Ruby syntax with the app's own Ruby grammar** (the running
  Ruby when booted, the declared one with `--no-boot`, or the running Ruby when
  the app declares none), so a file valid on Ruby 3.3 is not failed for a rule
  3.4 added. Ruby 3.1 and 3.2 are checked as 3.3, the oldest grammar prism has.
  An app that declares JRuby or TruffleRuby and no Ruby version is checked with
  the running Ruby's grammar, and a syntax error says so. (#342)
- **`autoload` lists every root Rails autoloads from**: app/models, app/lib,
  app/services and the rest, other engines' app/* directories, a directory an
  initializer adds with `push_dir` (with the namespace it loads under),
  autoload-once paths added through `config.paths`, and directories a loader
  keeps out of eager loading. (#345)
- **`job_pattern` reads more queues and schedules.** Channels show their
  streams, timers and actions without booting, a `periodically` timer with a
  block is listed in both tiers, and the connection says what it is
  `identified_by`. A job's schedule comes from the task that runs it (Solid
  Queue `config/recurring.yml` with its environment, sidekiq-cron,
  sidekiq-scheduler, GoodJob `config.good_job.cron` including `merge!`,
  whenever's `config/schedule.rb`); a job named only in a comment is not
  scheduled, and `--detail full` lists every recurring task, on an app with no
  job classes too. A schedule an ERB tag builds reads as computed. Without
  booting, queues are named as ActiveJob names them, with `queue_name_prefix`,
  `queue_name_delimiter` and `default_queue_name` applied, and a job with no
  `queue_as` is on the default queue in both tiers. A Resque job's `@queue` (or
  `def self.queue` when it sets none) and a Que job's `self.queue =` are read,
  Que::Job subclasses are listed with their `run` signature, and `run` is the
  entry point of a Que job only. (#330, #331, #366, #374)
- **`api` names the serialization layer and OpenAPI specs right.** Blueprinter
  blueprints, Alba resources and RABL templates are named; an Active Job
  argument serializer and a mixin module the serializers include are not counted
  as response serializers. A file is an OpenAPI spec only when its top-level
  `openapi` or `swagger` key holds a version number, found in `public/`, `doc/`,
  `app/` and `config/` as well; a docs site's `_config.yml` and locale files are
  not listed. A spec over the per-file read limit is still listed: the check
  reads only the first 64KB of each candidate. `gems` says rswag-api serves
  specs from its configured `openapi_root`, and names
  `config/initializers/rswag_api.rb` when the app has it. (#367, #368, #375)
- **`onboard` names auth and serialization like the other tools.** An
  "Authentication & Authorization" section covers Rodauth, Action Policy and
  Rails 8 generated authentication; the Devise model is named with its modules,
  those a concern's `included` block adds too; the authentication gem is still
  named when the only auth finding is policy classes. A named
  `has_secure_password :six_digit_code` is listed as a digest, not as login,
  there and in the generated context. The API section names the
  serialization as `api` does and is left out when there is none. `gems` lists
  `action_policy` and `rolify` under auth. (#369)
- **`conventions` names more model patterns**: full-text search, tree structures
  and soft deletes from `pg_search_scope`, `multisearchable`, `has_ancestry`,
  `has_closure_tree` and `include Discard::Model`, multi-tenancy from
  activerecord-multi-tenant, and a `discarded_at` column as soft delete. (#370)
- **`component_catalog` reads more components.** The usage example for a
  `renders_many` slot calls the singular setter (`c.with_item do`), and the
  one for a polymorphic slot calls each setter its `types:` define. A component
  in the layout
  `phlex:install` generates types as Phlex, read from its root even outside
  `app/components` (`app/views/components`), and is named by the constant that
  renders it (`Components::Badge`). (#372, #378)
- **`performance_check` no longer suggests `counter_cache: true`** on a
  `belongs_to` whose count column `counter_culture` already keeps. (#376)
- **Rake tasks are read whole.** Tasks after a brace-form `namespace(:x) { }`
  are not put inside it, `task "a:b"` names and `multitask` are listed, and the
  Rakefile and `rakelib/*.rake` are read; a rake file symlinked out of the app
  is not. (#384)
- **A tool failure's `At:` line names a frame outside the app and every gem by
  its file name and line**, never an absolute path from the answering machine.
  A frame inside an `eval` names the evaluated file the same way.

## [5.31.0] - 2026-10-05

### Changed

- **A committed placeholder is not a secret.** A file whose name ends in
  `.example`, `.sample`, `.template` or `.dist` (`.env.example`) is readable by
  `rails_get_edit_context` and the other file tools, although the default
  `.env.*` pattern matches it, and `doctor` no longer lists it as unread or
  says to gitignore it. A `sensitive_patterns` entry that names the file
  exactly, with no glob characters, still blocks it, and so does a path
  pattern with a `/` (`.ssh/*` keeps `.ssh/id_rsa.template` blocked).
  Redaction treats the four suffixes alike. `rails_search_code` now drops
  sensitive files from ripgrep's output where it used to exclude them by glob,
  so a sensitive file ripgrep cannot open is not reported as an error and does
  not send a no-match search through the Ruby fallback. (#267)
- **`rails_query` on a SQLite file stops at `query_timeout`.** The query runs
  in a child process with its own read-only connection, which is stopped at the
  deadline. sqlite3 2.x's `statement_timeout=` interrupts any statement of more
  than a few thousand steps whatever the value, and the extension holds the GVL
  while a statement runs, so no in-process limit exists. The child takes the
  app's `extensions:` and waits on a locked database as the app would. An
  in-memory database, a platform without `fork`, or a query that needs a
  function, virtual-table module, collation or encryption key only the app's
  own connection has runs in-process; the table and EXPLAIN answers then say it
  ran without a time limit, and CSV output stays plain data. (#256)
- **`rails_get_callbacks` lists callbacks in the order Rails runs them**: base
  classes first, a concern's callbacks where its `include` line stands, then
  the model's own, and a `before_` or `around_` callback with `prepend: true`
  first. `after_commit` and `after_rollback` list last declared first, as
  Rails runs them, unless `run_after_transaction_callbacks_in_order_defined`
  is on (`load_defaults 7.1` or later). The static tier reads that from
  `config/application.rb` and the initializers, the last line that sets it
  winning, and when the config does not tell, `rails_get_callbacks` and
  `rails_get_model_details` say so. A method declared twice under one callback
  type shows the declaration Rails keeps, the later one, which corrects the
  5.30.0 entry that said each declaration is shown. A declaration inside a
  method body counts where the class calls the method, and not at all when
  nothing does, so an uncalled method that redeclares a callback no longer
  hides it. A call counts written bare or as `self.name`, made inside a class
  method it runs, or made from a concern's `included` block. A module joins a
  class chain once, at the first place the chain adds it: the outermost class
  that adds it, at its first include there, which can be a call to a class
  method that includes it. A Concern's `included` block runs there only; a
  plain `self.included` hook runs on every include. A call runs the definition
  Ruby's lookup finds as of the call: a module the class prepends to its
  singleton class, the class's own class methods, then the modules it extends
  and its concerns' class methods, the last added first, then the same for
  each base, then what every model has: class methods an initializer writes in
  `ActiveRecord::Base.class_eval` or a reopened base, the file Rails loads
  later winning (a `validates_locale` that adds its `before_validation` to
  Account, User and Course), then the modules mixed into the base. One an
  initializer writes on `ApplicationRecord` replaces ApplicationRecord's own.
  A class's own class methods are its `def self.`, an `alias_method` in `class
  << self` (it runs what its original name ran at the alias), and those a
  Concern's `included` block or a hook writes on the class (`def self.x` or
  `class << self`, in the block, in `base.class_eval` or in `class << base`),
  each from its line where that code runs. A module counts from the line
  adding it, where that line runs: an `extend`, `singleton_class.include` or
  `singleton_class.prepend` (which counts as prepended) in the class, in a
  hook or in a Concern's `included` block, and an `extend` in a class method a
  call reaches (an `acts_as_x` that extends its methods, whose `self.extended`
  hook then runs); a plain module's nested `ClassMethods` counts only when
  something extends it. A module a hook includes runs its own hooks. Two
  concerns' modules of one name (each concern's `ClassMethods`) stay two: each
  name is the constant it resolves to where it is written, and one that
  resolves to nothing no longer hides the other. A `super` runs the next
  definition, at the `super`. An instance method or a nested class's method of
  the same name never runs. A module a class method includes joins only when a
  call reaches that method, and only calls after it see its methods. A nested
  class's callbacks are its own, and a module nested in the model's file reads
  like any concern: `include` runs its `included` block, `extend` its methods
  and `self.extended` only. A module a plugin's lib loads by a glob `require`
  is read from beside the file naming it, and from its definition rather than
  an empty namespace stub above it, so journalized models list
  `save_journals`. A Mongoid document's own callbacks list in the same run
  order, one in a class method where the document calls it. Neither tier
  evaluates `send`, `define_singleton_method` or a module included in `class
  << self` for this, so the list can miss what they register or show the
  definition they replace. (#253)
- **A lambda or Proc given to `queue_as` reads as what ActiveJob does with
  it.** ActiveJob never calls it; it names the queue after the Proc's text.
  Both tiers now say so, with the source, where the booted tier printed the
  Proc's address and the static tier called it computed. A `queue_as` block is
  the computed case and now shows its source too; a block argument
  (`queue_as(&pick)`) reads as computed in both tiers. The 5.30.0 entry used
  `queue_as -> { ... }` as its example of a computed queue; that was wrong.
  (#271)
- **An MCP stdio session carries nothing but JSON-RPC on stdout for its whole
  life.** Output written during a tool call (a logger built on first use, as
  Sidekiq's is, `puts`, a child process) goes to stderr; only boot was guarded
  before. (#255)
- **The booted `rails_security_scan` parses in its own process.** Brakeman's
  forked parse workers could not return a parse error from an app that loads
  web-console, and the scan failed where the static tier scanned. (#257)

### Fixed

- **A concern's declarations name the module the include resolves to.**
  `rails_get_callbacks` on a WorkPackage model lists `after_save
  :save_journals` from `Acts::Journalized::SaveHooks`, where it said
  `SaveHooks`.
- **A module declared in its outer module's file is read from there.** A
  `Role::AssociationHelper` can live in role.rb, and its `included` hook adds
  `before_save :resolve_cross_account_role` to Enrollment and its subclasses,
  AccountUser and RoleOverride; the static tier called the module unread and
  missed the callback. `rails_get_callbacks`, `rails_get_model_details` and
  the controller filters and actions find it there and read that module, not
  the outer class.
- **`rails_get_callbacks` lists models of one callback count by name**, so a
  model gaining a callback no longer moves the sections around it.
- **A model macro written over `*args` reads each call's own arguments.** The
  list binds to the call's positionals past the method's other parameters,
  less the options hash the body takes off the end (`args.extract_options!`),
  plus literals its leading statements push. A block over the list is read
  once per item, so `validates_locale :locale, :browser_locale, allow_nil:
  true` lists an inclusion validation on each field with its own `if:
  :<field>_changed?`, in place of the macro's own row and one on a computed
  `field`. An options hash, list or parameter the method changes in place
  (`options[:x] = 1`, `options[:x] ||= 1`, `reverse_merge!`, `delete`) is not
  read as the call's value. A declaration it decides, the method name included
  (`before_save name` after `name.strip!`), is held back and listed under "Not
  decided from the source (the method name or a condition)", the heading that
  was "Only under a condition the source does not decide".
- **A `load_defaults` written after `belongs_to_required_by_default = false`
  turns the default back on** in the static tier, as Rails does, so the
  implicit presence of a required `belongs_to` is listed. A literal assignment
  used to win wherever it stood. A value the source cannot evaluate
  (`ENV.fetch(...) == "true"`), app-wide or in the class, makes the presence
  conditional on it, named in the answer. A literal `nil` reads as off, as
  Rails reads it, here and for the commit-order setting. A `belongs_to` with
  `required: nil` is optional, and `required:` decides over `optional:` when
  both are written, as in Rails.
- **`rails_get_callbacks` prints `on:`** for validation callbacks and any
  callback whose type does not already name the event, before `if:` and
  `unless:`. (#252)
- **`rails_performance_check` with `model` and `category` counts only what it
  lists.** (#265)
- **`rails_search_docs` caches a fetched guide whole.** A guide with non-ASCII
  text failed to write in the booted tier and left an empty file that read as a
  cached guide for 24 hours; the write is now binary and atomic, and an empty
  cache file is a miss. (#266)
- **`rails_search_code` trace finds one definition and no sibling of itself**:
  `qa_ping` no longer matches `def qa_ping?`, `qa_ping!` or `qa_ping=`, and
  `def self.qa_ping` is left out of its own sibling list, where a setter now
  appears. Every method-body lookup (concerns, callbacks, actions, conventions)
  ends a name the same way, and ripgrep and the Ruby fallback agree on
  non-ASCII text, where any character outside ASCII is part of the name, as
  Ruby reads it. (#258)
- **`rails_search_code` call sites skip comment lines** with the rule trace
  uses, by file type: `#` in Ruby, `//` and `/*` in JS and TS, `/*` in CSS and
  `//` too in SCSS, Sass and Less, `-#` in Haml, `/` in Slim. A stylesheet
  line that starts with a `#id` selector is not a call site either. A line
  holding a live ERB tag is a call site, and a spaced setter call
  (`obj.qa_ping = 1`) is not a call of `qa_ping`. (#269)
- **Both search backends read the same excludes file.** The Ruby fallback read
  `core.excludesFile` from the repository's own config, which ripgrep does not.
  It now reads what ripgrep 15 reads: `~/.gitconfig`, then the XDG git config,
  then the default ignore file. (#268)
- **A `db/structure.sql` table that `INHERITS` reads its parent's columns
  first, then its own**, with multiple parents, chains, a parent defined later
  in the file, and `ALTER COLUMN ... SET NOT NULL`/`SET DEFAULT`. A parent in
  another schema resolves; one the file does not define is named. An index, key
  or foreign key lands on the table its statement names, schema included. The
  one-line form read its column type as `integer) INHERITS (...`. (#259)
- **A Stimulus controller under `app/javascript/controllers` keeps its
  identifier** when another `controllers` directory holds the same path, and a
  nested `controllers` directory stays in the name (`admin--controllers--x`).
  (#264)
- **`query_allowed_columns` exempts a column from result redaction too**, as
  it does from the pre-query check. Columns declared with `encrypts` stay
  redacted. (#270)

## [5.30.2] - 2026-10-01

### Changed

- **`generate_root_files: false` leaves out `.cursorrules` too, and always
  writes `.ai-context.json`.** `.cursorrules` is the same compact file as
  `CLAUDE.md` at the repo root, so it is a root file and now reports "Not
  applicable (root files disabled)". `.ai-context.json` is data for tools, not
  an instruction file, and is written whatever the key says.
- **`serve --port` has no default of its own.** An explicit `--port` wins, then
  `http_port` from the config, then 6029. The config key never reached `serve`
  before, although `docs/STANDALONE.md` documents it, and the
  `streamable_http` alias ignored `--port`.
- **A PostGIS connection is labelled PostgreSQL everywhere.** The booted schema
  said PostGIS and the static tier PostgreSQL for the same app. The raw adapter
  name stays in `.ai-context.json` as `adapter_source`.
- **The booted schema header lists pending migrations**, as the static tier
  already did.

### Fixed

- **No machine path in an introspector's error.** A model file that could not
  load put the absolute path of the app into `rails_get_model_details`,
  `CLAUDE.md`, the models rules file and `.ai-context.json`, and the controller,
  component, middleware, migration and rake-task errors did the same. Every
  section's errors are now written relative to the app root, the resolved
  `/private/tmp` form included.
- **A declared, unmigrated table names the migration that adds it.** The booted
  answer said the table was missing from the database and stopped there. Rails
  7.2+ refuses to load a migration dated in the future, which also emptied the
  pending list; the list now comes from the applied versions and the files.
- **An unreadable model file still counts as the model file for its table**,
  instead of listing the table under "Tables with no model file".
- **The static tier carries each `belongs_to` foreign key.** Static
  association records had none unless the source spelled one, so
  `rails_get_model_details`, the context files and `.ai-context.json` left it
  out, and `rails_validate` stayed silent on an unindexed key where the booted
  tier warned. A polymorphic key indexed as `[type, id]` counts as indexed.
- **A composite foreign key in `db/structure.sql` is read**, pg_dump and
  mysqldump both, and renders as a column list like the schema.rb one.
- **Minitest tests from `rails_generate_test` can pass.** Absence,
  confirmation, acceptance and exclusion validations asserted on a valid
  fixture; each now sets up an invalid record, or emits `skip` where it cannot.
- **A mount at a computed path prints no path.** `mount X => ENV.fetch(...)`
  printed `` at `[INFERRED]` ``, a bare constant printed its name as the path,
  and a gem engine mounted that way read as "not mounted by the app's routes".
  A path written without its leading slash gets one, as Rails does.
- **Static routes say which engine tables they could not read.** An engine
  whose routes live in its gem (PgHero, LetterOpenerWeb) dropped out of the
  static answer with no note; it is listed under "Mounted engines whose routes
  were not read". A constant the app defines counts as an engine only when it
  subclasses `Rails::Engine`. An engine mounted at several paths is one line
  naming each.
- **Booted filter attribution matches the static tier.** An inherited
  `after_action` lost its "from" credit when the child declared a
  `before_action` of the same name, filters from a controller concern were not
  credited to it, and a concern's `only:`/`except:`/`if:`/`unless:` and its
  `skip_*_action` calls never reached the booted record. A body that
  re-declares a concern's filter owns it, and a concern an ancestor already
  includes stays the ancestor's.
- **An ERB comment is not read for instance variables**, while a Ruby comment
  line inside a multi-line code tag no longer hides the code after it.
- **`rails_get_partial_interface` finds `render(partial: ...)`** with
  parentheses, on one line or several, counts a nested render once, and a
  multi-line snippet stops at the call's end.
- **Jobs on Rails 7.0 to 8.1.** A job with no `queue_as` read as "computed by a
  block", since ActiveJob's default queue is a lambda; it now shows the
  resolved default. The booted tier dropped every `retry_on`/`discard_on`, and
  a job in a code root Zeitwerk does not manage.
- **A mailer outside `app/mailers` is a mailer in the booted tier too**, and
  `rails_get_service_pattern` no longer answers a mailer, concern or mixin by
  name when its listing leaves them out.
- **`app/concerns` reads as `other`** when the app root directory is itself
  named `app`, as in Docker's `/app`.
- **The static default locale reads `Rails.application.config.i18n`** in an
  initializer, where the last assignment wins.
- **A bad value for a required enum fails the call.**
  `migration_advisor --action bogus` said "action is required" and exited 0;
  it says `bogus` is not a valid `action`, names the allowed values and exits 1.
- **`rails_diagnose` never suggests a path it refused**, refuses it with or
  without `--line`, and prints the tier footer once.
- **`rails_validate` names a `belongs_to` whose key column the table lacks**
  instead of calling that column unindexed, and says nothing about a table's
  indexes when its schema calls a helper the reader cannot interpret (such as
  `t.replica_identity_index`), since that helper may add the index.
- **A multi-name `t.references :a, :b, :c` adds every column**, with its index
  and foreign key, in the schema.rb reader and the migration replay. The replay
  also records `foreign_key: true` on a single reference, which it dropped.
- **A declaration inside a block the model may not run is kept but not
  trusted.** `has_details_table do belongs_to :parent end` put a `parent_id`
  key on the model's own table, and `rails_validate` checked it there. Such
  declarations are still listed, and `rails_validate`'s schema, column and
  `:dependent` checks skip them. `with_options`, `included`, `class_methods`,
  `concerning`, `state_machine` and `aasm` blocks run on the model and are
  trusted as before.
- **A foreign key given as a constant or an expression is not read as a column
  name**, and a composite key stays a column list in both tiers instead of the
  text of a Ruby array.
- **Every column type reads as a column in the static schema**, `t.vector`,
  `t.citext`, `t.enum`, the range and PostGIS types included, and so does a
  column whose options sit in braces. They were left out of the table.
- **`attr_reader` and `alias_attribute` names count as attributes** for
  `rails_validate`'s "column not found" check.
- **Filters inherited through a Devise or Doorkeeper controller.** The static
  walk stopped at the gem class, so a controller under `Devise::` or
  `Doorkeeper::` lost every filter its app base declares and was credited with
  a concern that base already includes. It now continues at the base the gem's
  initializer names (`parent_controller`, `base_controller`).
- **In-repo route files are read statically.** A mounted in-repo engine's own
  routes are listed under its mount, and a file that draws, appends or prepends
  to the app's routes adds to the app's table; only an unmounted engine's file
  still counts as not read.
- **A failed boot names missing gems once.** A bundle missing many gems listed
  every name three times; the banner now gives the count and the first few,
  and `doctor` and `DEBUG=1` keep the full list.
- **A test file over `max_test_file_size` is named as too large**, not missing.
- **`rails_runtime_info` says how many rows it left out** of the unused-index
  list and the summary table sizes, which it cut at 10 and 5 with no note.
- **`rails_query` on MySQL** reads a `MAX_EXECUTION_TIME` interruption as the
  timeout, and names `INTO OUTFILE`/`DUMPFILE` as a disk write.
- The defaults in `configuration.rb`'s comments match the values it sets.

## [5.30.1] - 2026-09-28

### Fixed

- **A PostgreSQL partitioned table is one table wherever its partitions can be
  told apart.** The booted schema listed each partition as a table of its own,
  repeating the parent's columns, indexes and keys, and one app went from 98
  tables to 211. The schema.rb and structure.sql readers did the same with the
  partitions Rails and pg_dump write out, and schema.rb's copies of the parent's
  foreign keys and check constraints came with them. A foreign key to a
  partitioned table, which PostgreSQL clones once per partition, is listed once.
  A schema.rb from before Rails 8 does not mark partitions, so the booted schema
  asks the primary database which tables are partitions. Everything else that
  reads such a file, the static tier and a secondary database's dump included,
  still lists them. A table that inherits another through `INHERITS` is not a
  partition and keeps its own entry. (#250)
- **Database stats and `rails_runtime_info` count a partition as part of its
  parent.** Row counts and table sizes, which listed the parent at zero or left
  it out, add each partition's rows and bytes to it, and index usage, which
  listed an index once per partition, names it once. All three break ties by
  name. On PostgreSQL 10 and 11, which lack `pg_partition_root`, they still list
  each partition. (#250)
- **A foreign key over more than one column reads as a column list.**
  `rails_get_schema` and `rails-schema.md` printed a Ruby array literal for its
  columns, `["event_id", "event_day"]`, and now write `(event_id, event_day)` →
  `events.(id, day)`. `rails_validate` warned that such a key had no index even
  when one led with its columns, with a generator command Rails cannot run, and
  now suggests one `add_index` over the columns. A foreign key to a partitioned
  table spans more than one column whenever the partition column is not its key.
- **A PostGIS app gets PostgreSQL's answers.** `activerecord-postgis-adapter`
  reports `PostGIS` for what is a PostgreSQL connection, and matching only
  `postgresql` sent `rails_query` down the unguarded path with no READ ONLY
  transaction and no statement timeout, skipped database stats and
  `rails_runtime_info`'s table sizes and index usage, and dropped
  `rails_migration_advisor`'s Strong Migrations warning for an `add_index`
  without `algorithm: :concurrently`.

## [5.30.0] - 2026-09-28

A pass over the whole tree for code that did not need to exist, with one base
class for the introspectors and one for the serializers, and one reader where
several files each kept a copy. Then four real-app QA passes in every tier,
against thirteen open-source and private Rails apps, and five review rounds
found the wrong answers below. Their fixes grew `lib/` by about 8,500 lines,
most of it reading what the gem used to guess.

### Added

- **`rails_get_engines` and the generated files name the app's own in-repo
  engines, plugins and modules**: an "In-Repo Engines" section with each
  one's path and the models the model scan found under it (unavailable, not
  zero, when the model scan failed), and
  in the compact files one Stack line, `- In-repo engines: 4 (catalog,
  feed_provider, order_management, web)`, capped at five names.

### Changed

- **`.github/copilot-instructions.md` is built the way CLAUDE.md is.** It was
  the one root file off the shared compact renderer. It now carries the same
  sections (Async, Migrations, Commands, Rules), per-model counts, "Key models
  (N total)" with 15 models where it listed 25, and the `Generated by
  rails-ai-context` line; "Conventions" becomes "Rules". Its tool reference is
  the compact list plus the roster of every tool name, where it had a
  Copilot-only table with one described row per tool and a "detail parameter -
  ALWAYS start with summary" section. The file is capped by `claude_max_lines`
  and ends with the trim note when it runs over. Its docs promised a 500-line
  cap that nothing enforced.
- **`claude_max_lines` counts content lines, the `BEGIN`/`END` markers
  included, and must be positive.** Blank lines between sections do not spend
  the budget, so a file that fit before still fits and still ends with the
  full MCP tools guide. A file over the budget keeps its Commands, Warnings,
  Rules and MCP tools sections whole and trims the data sections above them,
  with the trim note at the cut and no heading left without its body; it
  trimmed from the end, so the tool list and the last rules were what went. A
  budget too small for those sections alone still trims from the end. Zero or
  a negative number raises `ArgumentError` when set in Ruby, the way
  `cache_ttl` and `max_tool_response_chars` already do; in
  `.rails-ai-context.yml` it warns and keeps the default of 150.
- **The four compact files print their sections in one order**: Stack, Key
  models, Gems, Architecture, Commands, Warnings, Rules, Tools. AGENTS.md moves
  its MCP tools guide from the middle to the end and its Warnings block above
  Rules, which is where CLAUDE.md already had them.
- **`views.layout_mapping` is gone from `.ai-context.json`.** It globbed the
  layouts a second time to hold the names `views.layouts` already carries.
- **`rails_read_logs` and `rails_runtime_info` print sizes through
  ActiveSupport**: binary units and three significant digits, so read_logs
  says "2.29 MB" where it said "2.4 MB", runtime_info says "1 GB" where it said
  "1.0 GB", and a count under a kilobyte reads "512 Bytes" where it read
  "512 B". Both print in English whatever the app's `I18n.locale` is, and in
  the app's own locale only when it offers no English at all. The two tools
  used to disagree on what a megabyte was.
- **`rails-ai-context tool --list` trims each description at a word boundary
  to at most 79 characters, ellipsis included**, and a cut that lands on
  trailing punctuation drops it before the ellipsis.
- **`tools/list` is sorted by MCP tool name, and `rails-ai-context tool --list`
  prints its short names in that order.** That is the order v5.29.0 happened
  to print; it no longer depends on which tools a process loaded first.
- **A failed section is recorded in one place.** The introspection loop turns
  a failed section into its `{ error: }` entry and prints a warning, so a
  section that used to fail without a warning now shows one, and `doctor`
  names the exception class ("database_stats: StandardError: Database not
  found"). The entry itself is unchanged. Only `credentials` still records its
  own failure, to keep the exception message out of the output.
- **`init` and `version` answer an unexpected error like every other
  command**: `Error: <message>` on stderr and exit 1. One rescue around
  Thor's command invocation replaced eight copies; Thor's own refusals keep
  their wording. With `DEBUG` set, the first 15 backtrace frames follow the
  `Error:` line.
- **The doctor's view-size hint names only `config.max_view_total_size`**, the
  setting its check compares against, and the generated initializer's comment
  for `max_view_file_size` says no check reads it. The option is still
  accepted.
- **The gem requires `thor >= 1.2`.** Thor 1.0 and 1.1 raise `NameError` on
  require under every Ruby this gem supports.
- **The packaged gem leaves out `demo/`**, 525KB of GIFs the README loads from
  GitHub, `gemfiles/`, the CI's own Gemfiles, and `docs/social-preview.html`, a
  one-off screenshot page. The .gem drops from about 1.29MB to about 780KB.
- **The security policy says only the latest 5.x release gets fixes**, in
  place of a version table that stopped at 5.7.x.
- **The release runs the same Ruby and Rails matrix as CI**, from one shared
  workflow whose test legs get read-only repository access. It used to skip
  Ruby 3.2 with Rails 8.0 and 8.1, which CI already ran green.
- **Introspection reads each source once where it used to read it again**:
  auth, Active Storage, turbo views, seeds, conventions, job channels, the
  Gemfile, ActiveRecord and Mongoid models, each migration the schema replays,
  `db/migrate`, and the doctor's view count. Where one walk now answers several
  lists (Active Storage's attachments, validations and variants), a walk that
  fails leaves those lists empty together.
- **With `DEBUG` set, a skipped scan prints `<label> failed: <message>`**, the
  shape every other debug line in the gem already had.

- **A static route count says how many in-repo engine route files it did not
  read**, everywhere a route count is printed: `rails_get_routes`, CLAUDE.md,
  the rule files, `rails_onboard` and the rake summary. An engine draws its
  routes into its own table and the app mounts it at boot, so the static tier
  cannot place those paths.
- **`rails_get_i18n` and the generated files say what the in-repo engines'
  own locale directories hold that they did not read**: the tool and the
  full file count the files, and the compact files' I18n line ends
  `; 29 in-repo engine locale dirs not read`.
- **The component catalog reads every `app/components`**, packs and in-repo
  engines included, and its header counts what it could not place, as in `998
  components (862 ViewComponent, 0 Phlex, 136 of no known base class)` on one
  app, which read 559 from its root tree alone, with a base that other
  components inherit from (another app's two `BaseComponent`s) named on a
  bases line and not counted; the generated files print the same line from the
  same numbers. `component:` takes a name with or without its namespace or
  `Component` suffix, and a short name several components share lists them and
  asks for the full one.
- **`rails_get_active_support` lists validator classes apart from concerns**,
  so its concern total matches `rails_get_concern`, and a concerns directory
  holding only validators says so.
- **A condition prints the line the file holds.** A callback, concern
  callback, validation or controller filter whose condition is a lambda, a
  proc or a method call prints that source on one line where it printed
  `[INFERRED]`, and a symbol prints as a symbol (`if: :published?` and
  `on: :create`, where they read `if: published?` and `on: create`), in a
  list as well (`if: [:a?, :b?]`). A
  callback with `if:` or `unless:` now names the condition in
  `rails_get_model_details` and `rails_get_callbacks`, each declaration its
  own when one method is declared twice, and a filter that runs names its
  own condition in every surface that lists filters, where only a skip's
  printed. The same
  goes for any validation option that is not a literal (a regexp, a
  constant) and for an option nested in another one, as in
  `inclusion: { in: proc { ... } }`.
- **`rails_dependency_graph` draws no node for an association whose
  `class_name` is computed at runtime**, where it drew one named `_INFERRED_`,
  leaves them out of its association count, and names up to ten of them in
  a note that says how many the count leaves out. The same goes for an
  association it cannot name. Its footer says how many edges the page drew
  beside the associations they came from, so the numbers reconcile with the
  diagram.
- **An association whose name is computed is marked `(computed)` wherever it
  prints** (`` `owner_name` (computed) ``, and ``
  `:"#{name.underscore}_search_data"` (computed) ``), where it printed
  `[INFERRED]` (six times in one app's CLAUDE.md). No tool reads it as a
  literal: `rails_dependency_graph` draws no node for it,
  `rails_generate_test` writes no matcher for it, where it wrote a spec that
  did not pass, and the related-model and N+1 checks name no model for it. A
  computed `class_name` or `through:` prints its source too.
- **A `class_name` written with a leading `::` names the class it names**
  (`class_name: "::Token::API"`), in every tool and generated file.
- **The generated files rank "Key models" by association count**, most
  connected first and then by name, through the same function `rails_onboard`
  uses, and the heading says so. A subclass ranks by the associations it adds
  to its parent, so one that only repeats them sinks and one with many of its
  own (such as a `User`) stays: one app's list was `Agent` and 14 of its
  subclasses, with no `User`, `Event` or `Scenario`, and another's was headed
  by `Chat::NullUser`. They listed the first 15 by name, and `rails_onboard`
  broke ties in file order.
- **The controller count beside a route count reads "routed controllers"** in
  CLAUDE.md, AGENTS.md, `rails_onboard` and `rake ai:inspect`, since it counts
  the controllers the routes name, not the controller files.
- **A Stimulus controller is named by its Stimulus identifier**, from its path
  under the `controllers` directory (`users--tools--ajax`), and a lookup takes
  the identifier, the file path with slashes or underscores, or the file name
  (`ajax_controller.js`), a file name several controllers share listing them
  all. Its "Used in" list reads the same files that confirm a name, views
  first. Outside the rails-new `app/javascript/controllers` home the app's own
  loader decides the name, so a name the app registers in its JavaScript
  (`application.register("x", Klass)`, `preregister('x', Klass)`, literal
  strings, the class as the whole argument, a module imported through the
  app's alias table in tsconfig or jsconfig `compilerOptions.paths`, read
  through `extends`, or a literal vite, webpack or rspack `resolve.alias`
  (matched as the bundlers match, an exact key exact), test files not counted)
  is used, and otherwise a derived name is checked against the identifiers the
  app writes in any template or Ruby file under its code roots and `lib`
  (`data-controller`, a target, an action, a `content_controller`-style
  helper, a `data: { controller: }` hash in a component, form object or model)
  and takes the one they use; one nothing confirms carries a note that it is
  inferred. No two controllers share an identifier across code roots: an
  in-repo plugin's `foo_controller.js` beside the app's reads `chat--foo`,
  marked inferred. A controller the app registers from an installed package
  (`reveal` from `@stimulus-components/reveal`) is listed as registered from
  that package, where `rails_get_stimulus` said none while `rails_get_view`
  showed it. One app's 161 read the names its code writes
  (`admin--custom-fields`, not the path's `dynamic--admin--custom-fields`),
  and the few nothing confirms are marked inferred, named by their directory's
  rule when the app shows one (a loader importing the directory by a derived
  path, or confirmed neighbours that all drop its segment), so its 8 read
  `generic-dialog-close`, not `dynamic--generic-dialog-close`. The empty
  answer names the directories searched, and `rails_get_conventions` labels
  the pattern `Stimulus controllers` with no directory after it.
- **The frontend framework is picked by config files and component counts**, a
  tsconfig read with its comments, trailing commas and `extends` (a `tsc
  --init` file read `TypeScript: disabled`), and a second framework the app
  also uses is named. An Angular app that also depends on React read as React,
  and so did a Preact or Solid app that lists `react` for compatibility. Each
  framework reports its own version, and a frontend root counts the components
  its framework writes (one app's `frontend` has 305 `*.component.ts`; it read
  3).
- **`rails_get_test_info` names both frameworks** (`rspec, minitest`) when an
  app runs both.
- **The conventions' Locales line names the locales each file declares** (a
  `validates_timeliness.en.yml` read as a locale named
  `validates_timeliness`), a class named from the root scope (`class ::Foo`
  inside a module) is the top-level constant, and an unread `database.yml`
  default is never shown as another site's default.
- **The generated files' Multi-Database section labels each adapter the way
  every other surface does** (`PostgreSQL`, `MySQL by database.yml default`),
  where it printed the raw adapter name, and prints `unknown` for one it
  cannot read instead of nothing.
- **`rails_get_partial_interface(partial:)` given a bare name that several
  partials share lists them**, where it answered with the first by path, and a
  call to a helper the app defines (in `app/helpers` of any code root, or a
  module those helpers include from any autoload root; a module's class
  methods are not helpers) is not one of a partial's locals: one app's
  `layouts/head` listed `canonical_link_tag` and three more.
- **A context run reads more of the app, for more time where there is more to
  read.** Where a kind of code lives is resolved once per root, each file is
  parsed once per run and answered from its stat after that, a mixin is walked
  once for every model that includes it, and a CLI tool call loads only the
  tool it names; none of it outlives a run, so a directory created while a
  server runs is seen by the next one, and a file's stat stands in for reading
  it only once the file is two seconds older than the read, so a same-size
  edit right after a parse on a coarse Linux clock is read again. The CLI
  picks between a built-in tool and a custom one of the same name as the MCP
  server does: the built-in, unless `skip_tools` names it. On the static tier,
  `context --format all` takes about the same CPU as 5.29.0 on three of the
  apps tested (17.4s against 18.1s, 2.8s against 2.7s, and one more), a sixth
  more on a small app (1.1s against 1.0s), a quarter more on a private API app
  (3.1s against 2.5s; booted 5.4s against 4.7s), where the `Services:` line
  reads all its services, and half again on a large app (9.4s against 6.4s),
  whose 30 in-repo modules are now read for models, Stimulus identifiers,
  concerns, mailers and model bases.
- **The generated files' `Async:` line counts Sidekiq workers** beside jobs and
  mailers, and `rails_get_job_pattern` names the directories it read under
  every listing and also searches `app/sidekiq` for what enqueues a job. The
  `Jobs:` line lists what the job scan found, jobs and workers alike, up to 12
  names and a count of the rest, where it globbed `app/jobs/*.rb`.
- **A worker entry says what a job entry says**: its line count, the
  `retry_on` and `discard_on` it declares and what it calls. Where a base
  class owns `perform` and the worker defines `execute`, as some apps' jobs
  do, `execute` is read instead.
- **A class in a job directory that reaches neither ActiveJob nor Sidekiq but
  defines `perform` is listed as `[unknown base]`**, as a Resque job is, and
  counted under an `unknown` queue rather than the default one, in both tiers.
- **A job's "Enqueued By" list names only the files that enqueue that job, and
  every one of them.** It is read off the call nodes, with one enqueue rule
  shared by the job and service side effects, the controller render map and
  `rails_search_code`'s "Calls internally", so a call in a comment does not
  count and Sidekiq's `perform_in`, `perform_at` and `perform_bulk` and
  ActiveJob's `perform_all_later` do (a private API app listed 3 of the 6
  files that enqueue one of its workers); a call through the app's own
  `enqueue`, `enqueue_in` or `enqueue_at` helper counts, the job named by a
  symbol, a string or the class (`Jobs.enqueue(:process_post)` lists
  `app/models/post.rb`, where jobs enqueued that way had no callers); all of
  `app/` and `lib/` is searched, rake tasks, `bin/` and `script/` programs and
  all of `db/` included, and a list capped at twenty says how many more there
  are; a job named relative to the caller's namespace (`SyncJob` inside
  `module Admin`, in a method or a class-body block such as a callback) is
  credited to the job Ruby resolves it to, a compact `class A::B` nesting only
  itself as Ruby does, not a top-level one of the same short name; and a job
  nothing enqueues says so in one line where the section was left out. A call
  on another job whose name ends the same way (`Admin::SyncJob.perform_async`
  for `SyncJob`) counted, and the job's own file was left out by a substring
  of its name, which dropped any file whose name contained it and kept the
  job's own file under a folder spelled with an acronym; the file is now left
  out by the constant it declares.
- **A job shows the queue and Sidekiq options it inherits from the app's own
  base classes**, its own settings winning key by key, each inherited one
  named once with its base and its value when short. `Mail::*` workers showed
  no queue where `Mail::NotifierBaseWorker` sets `queue: low`, `Fasp::*`
  workers none where their base sets `fasp`, and `PublishingApi*Job`s none
  where theirs sets `publishing_api`.
- **A job queue computed by a block or an expression says so, with its
  source**: `queue_as -> { ... }` read `dynamic` in the booted tier and showed
  no queue without boot.
- **A class is a job base only when its own chain reaches ActiveJob or a
  Sidekiq mixin.** A `Meetings::PDF::Common::Styles::Base`, a PDF style class
  under `app/workers`, was listed as a job base.
- **A mailer kept in `app/services` is a mailer and not also a service**, and
  a service not found is offered the constants the files declare
  (`ActivityPub::...`, where it offered `Activitypub::...`).
- **A module other classes in the app include, extend or prepend is not a
  service object**, unless it has an entry point of its own (a class method
  other than the `included`, `extended` or `prepended` hook,
  `module_function`, `extend self`). An `AssetManager::ServiceHelper` was
  listed as a service, as were 11 mixins in a private API app and 11 in
  another app; the generated `Services:` line follows.
- **`rails_get_service_pattern` and `rails_get_helper_methods` find a service
  or helper by the name the app writes when its path uses a registered
  acronym.** One app's 20 `ActivityPub::...` services, in `activitypub/`,
  answered not found and suggested `Activitypub::...`.
- **The generated files' `Services:` line reads the same scan
  `rails_get_service_pattern` lists from**, so a service in a subdirectory, a
  pack or an engine appears; it globbed `app/services/*.rb`, which gave a
  private API app, whose services are all namespaced, no line at all. It and
  the `Jobs:` line show 12 names and say how many more there are, in every
  tier: the static tier dropped both with the conventions it cannot read.
- **A blank name given to a by-name lookup is answered as blank**, naming what
  the tool looks up ("The concern name is blank"), in the helper, service,
  job, mailer, component and concern tools: `rails_get_helper_methods(helper:
  "")` crashed on a file named `helper.rb`. A string passed on the command
  line or in a direct call where a tool takes a list (`files`, `include`,
  `checks`) is a one-item list, or a list when comma-separated, where it
  failed with `undefined method 'any?'`; over MCP the schema asks for the list
  itself.
- **The generated Commands section and `rails_onboard`'s Getting Started name
  only commands the app has**, from one decision: `bin/dev` where it exists,
  otherwise `bin/rails server`, and `bin/rails db:migrate` where the app has
  `bin/rails` and `db/migrate`, and Getting Started builds the database from
  the app's schema or migrations, never with `db:setup`, which also runs the
  seeds. A private API app was told to run `bin/dev`, which it does not have.
- **The booted schema names a bigint column `bigint`**, as `db/schema.rb`
  does; a private API app's `filesize` column read `integer`. A PostgreSQL
  array column keeps its array flag in both tiers and in schema hints, its
  default read as `[]` where the booted tier printed `{}`, a booted expression
  index reads as a key list, as the dumps give it (`rails_migration_advisor`
  crashed on any table that has one), and schema hints print a structure.sql
  app's primary key as `id` (a composite one as `a, b`), where one app's read
  ``(pk: `["id"]`)``.
- **Static routes read the route files `config.paths["config/routes.rb"]`
  registers**, in order (an assignment, `<<`, `concat`, `Rails.root.join`, a
  literal `Dir[...]` glob, kept inside the app), and name a mounted app built
  by a call (`Flipper::UI.app`). One app read 69 of its 340 app routes, and
  its Rswag, FeedProvider, Flipper UI and Sidekiq mounts were missing. A file
  pulled in by `draw` is read inside the scope its `draw` sits in, and again
  under each scope that draws it: one app's `draw :api` inside `namespace
  :api` put `/articles/search` under the web `articles` controller without
  `/api`, and its v0 routes were dropped. `match ... via:` is one route
  answering each verb it names (`GET|POST`, `ANY` for `via: :all`, a `via:`
  from an enclosing scope too), where static routes dropped it. Routes take
  the controller from `scope(controller:)` or their own `controller:` (one app
  read 297 made-up controllers such as `accounts/:account_id`), routes drawn
  through an app class (`ApiRouteSet::V1.draw(self)`) take the path and name
  prefixes it returns (its 971 `/api/v1` routes), a path under an optional
  scope is written as Rails normalizes it, and a route name another file
  already took is left off, as Rails does; a singular `resource` names its
  show route and a root route takes its `as:` as Rails does, an engine lists
  what it could not expand and every path it is mounted at, a controller
  filter lists engine rows like the app's own, and every route count says how
  many more routes sit in engine tables.
- **The auth section's CORS flag is the api section's decision** (a
  commented-out `cors.rb` is not configured in either), so `.ai-context.json`
  no longer says an app has no CORS beside its `rack-cors.rb`.
- **The locale note counts every in-repo gem, engine or plugin with
  `config/locales`**, those without `app/` too (one app: 46 directories, where
  it said 28).
- **The booted database and connection-pool sections list replicas**
  (`configs_for` with `include_hidden: true`), as the static tier does.
- **`rails_security_scan` and `doctor` read the app's `Gemfile.lock` before
  saying its bundle lacks brakeman.** `doctor` checks every file the tools
  refuse, names each one it finds, fails on one never committed on purpose
  that is not ignored and warns on the rest.
- **`rails_validate` and `rails_generate_test` decide whether a controller has
  an action with one reader**, over its ancestors, included modules,
  `define_method` names and templates at every ancestor's view prefix; the
  route-to-action check calls an action missing only when the app's source
  holds every ancestor and mixin, and otherwise names the unread gem or
  ancestor and says the action is unverified; a namespaced controller is
  checked at all, and a route to a method ending in `?` or `!` finds it
  (`requests#merged?` was flagged).
- **An engine's root, an initializer's source and an autoload directory in the
  context are app-relative, or the gem and version**, the gem's own
  initializers and autoload directories are left out, and a path anywhere
  else is left out rather than written as an absolute path from the
  generating machine.
- **Routes an app draws into an engine (`Shop::Core::Engine.routes.draw`) are
  listed with that engine**, under the path the app mounts it at and named
  through its route proxy (`shop.admin_orders_path`, after the mount's `as:`
  or the engine's `engine_name`), and are not in the app's route count on
  either tier. Booted, the listing is each mounted engine's whole table, read
  under its mount the way `bin/rails routes` prints it; statically, it is what
  the app's route files draw into the engine. Controller actions, route-helper
  validation and generated tests read these routes too.
  `rails_get_routes(controller: "shop/admin/orders")` answers with one app's
  15 such routes, a short name such as `orders` lists them beside the app's
  own matches, and the listing names the 219 it draws into the engine apart,
  PATCH and PUT merged as in the app count.
- **A mounted app is listed once per app and path, with its path** (the
  compact `Mounted:` line names each app once, with its path count, before its
  five-name cap), when the mount sits in a `scope path: nil` or in both
  branches of an `if`: one app's "Mounted Apps (4)" listed `Sidekiq::Web` and
  `Logster::Web` twice each with no path.
- **`rails_get_env` and the context file's `env` section read ENV names from
  one scan**, and a default is redacted by the source rule, so an empty one,
  an address, a URL or a hostname prints as written where it read
  `[FILTERED]`, which includes the ERB in `config/database.yml` and every
  other `config/**/*.yml`, skipping `<%#` comments. Config YAML on
  `sensitive_patterns` is read for the names in its ERB tags only, never a
  value or a default; credentials and keys are still never opened.
  `rails_get_env` gains 19 names on a private API app, 13 on another and 9 on
  a third (its `DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_SOCKET`).
- **A connected app with no tables yet is described as connected**, where the
  schema note said "no DB connection, no schema.rb".
- **`rails_security_scan` reports brakeman's error message**, where it quoted
  the last backtrace frame.
- **A commented-out Gemfile line is not a gem** wherever the Gemfile is read:
  `rails_get_env`'s services, `rails_get_helper_methods` and the Mongoid check
  read it through one AST reader.
- **A loaded engine's model count counts models**, by the rule the models
  section uses, where it counted every `.rb` under the engine's `app/models`:
  Active Storage read 15 and has 3, Solid Queue read 26 and has 11.

### Fixed

- **The static tier lists the filters a controller's concerns declare.** An
  `include` adds its concern's `before_action`s where the line stands, and
  each prints the concern it came from (`_(from Localized via
  ApplicationController)_`), in `rails_get_controllers`,
  `rails_analyze_feature` and the generated "Global before_actions". An
  `AboutController` listed none of `WebAppControllerConcern`'s four filters or
  the `set_locale` its parent's `Localized` wraps every action in, and
  `FollowerAccountsController` had no `set_account`. An included module whose
  file is not in the app is named as not read.
- **An included module is found in any `app/*` directory**, as Rails autoloads
  it, for a model as for a controller: a `Budget::Investment` carries the
  `after_save` its `Budget::Reclassification` declares, a `WorkPackage`, which
  read 0 validations and 17 unread concerns, reads its
  `app/models/work_package/validations.rb`, and a model that includes a helper
  from `app/helpers` no longer reports it as not read.
- **A partial index prints its WHERE clause.** The static tier carries the
  `where:` of a schema.rb index, the WHERE of a structure.sql `CREATE INDEX`
  and the `where:` a replayed migration passes, and `rails_get_schema` and
  `.claude/rules` print it: a `canonical_url` index reads `[unique where
  (published IS TRUE)]` and a `unique_index_categories_on_slug` ends `where
  ((slug)::text <> ''::text)`, where both read as unique over the whole table;
  a column two partial unique indexes cover shows each condition.
- **"Missing FK Indexes" reports a column only when an association or a
  foreign key uses it.** Any `*_id` column whose type matched some table's
  primary key counted, so an app with one string key reported every external
  id: a private API app listed 111, among them `users.stripe_customer_id` and
  integer ids other services assign. A column now counts when an association
  names it (a `belongs_to`, a `has_many` or `has_one` from the other side, or
  a `has_and_belongs_to_many` join table, named the way Rails names it), when
  an `add_foreign_key` names it in schema.rb, structure.sql or the migrations,
  or when `acts_as_tree`, `acts_as_nested_set` or `has_closure_tree` declares
  it as the parent key. The associations are the ones the models section
  lists, so a model's concerns and inherited bases count, and so do models
  that subclass `ActiveRecord::Base`. Against 5.29.0: a private API app lists
  6 where it listed 111, all six real; three other apps 16 where they listed
  20, 15 where 13 and 43 where 36; a fourth 166 where it listed 2, because its
  models subclass `ActiveRecord::Base` and none were read before.
  `rails_performance_check` and the "Performance: N issues detected" line in
  the generated files follow (135 to 30 on a private API app). A
  `has_and_belongs_to_many` record in the models section now carries a
  declared `join_table` and `association_foreign_key` on both tiers, so a
  custom join table is read by name booted as well as static.
- **The gem's own warnings never reach the JSON-RPC stream.** While the stdio
  transport owns stdout, including while live reload starts, a warning goes to
  stderr rather than `Rails.logger`, which an app may have pointed at stdout.
- **CLAUDE.md, AGENTS.md and .cursorrules keep the blank lines between
  sections.** The line cap split every line on newlines, and
  `"".split("\n", -1)` is `[]`, so each blank separator vanished.
- **`rails_validate` no longer pins the whole app's missing foreign-key
  indexes on one file.** At `level: "rails"`, a model file it could not map to
  a model matched every finding of a check that filtered on a key the
  performance introspector never emits, so that check is gone; it never fired
  for a mapped model. The check that reports a model's own missing
  foreign-key index is unchanged.
- **`rails_get_stimulus` lists HAML and Slim views under "Used in views".** It
  only ever globbed ERB.
- **`multi_database.replicas` lists the `replica: true` entries of
  `config/database.yml` when the app is not booted**, where it was always
  empty.
- **A partial is a template.** `views.partials` listed any file or directory
  under `app/views` whose name began with an underscore (an image named
  `_logo.png` was a partial), and `rails_get_partial_interface` offered the
  same names as available partials.
- **A custom middleware reports the class its file is named for.** A helper
  class nested in it or declared beside it could answer `has_call_method` and
  `initializes_app` in its place.
- **An escaped symbol reads as the characters it names.** A symbol written
  `:"first\tname"` was reported as its raw source text, backslash and all:
  column, index and table names, enum names, `attribute` names and types,
  callback, association and scope names, keyword option keys and values,
  `params.require` keys, permitted strong-params keys, `action_name ==` filter
  conditions, CORS origins and resources, model constant arrays, route
  `namespace` and `scope` segments, and rake task names and their arguments.
- **`config/database.yml` is read as YAML in the static tier.** It was scanned
  line by line, and the scan disagreed with the file format on every shape
  that is not the generated one: an entry sharing its adapter through `<<:
  *default` came back with only its name, a database called `replica` (as some
  apps name a read replica) was read as a config key of the one before it, so
  the primary was labelled the replica and the app read as single-database,
  and an env given only a `url:` listed no database at all. The file is now
  parsed by `YAML` with aliases on, after its ERB tags are replaced without
  being run, and the databases come out of the env hash by the same rule Rails
  applies: every value a Hash means one database per key, anything else is a
  single primary. An adapter the file computes in ERB is reported as the
  literal the ERB falls back to, labelled so (`MySQL by database.yml
  default`), or as unknown when there is none; it is never picked from the
  Gemfile when the app bundles more than one adapter gem. Without a committed
  `config/database.yml`, the adapter is read from the schema first, a
  structure.sql dialect and then column types only one database has (`jsonb`,
  arrays, `hstore`; `mediumtext`), then from the app's `database.yml.*`
  example files, then the Gemfile, so an app with no committed file reads
  PostgreSQL where it read `PostgreSQL or SQLite`; `postgis` reads as
  PostgreSQL, and when nothing decides, the reason names only the files the
  app has. With nothing to decide between them, the answer names the
  candidates (`MySQL or SQLite`, and in `rails_get_schema` `MySQL or SQLite,
  database.yml does not say which`). A file that is not valid YAML reports no
  databases instead of a misreading. A boot that fails part way now falls back
  to the file for the database and replica lists, where it reported none. By
  the same rule, an env that mixes plain keys with a nested `secondary:` hash
  is one database, as Rails reads it, so that nested entry is no longer
  reported as a replica.
- **An association reads the options of a `with_options` block around it.**
  The static tier ignored the block, so `rails_get_model_details`,
  `rails_dependency_graph` and `.ai-context.json` named classes the app does
  not have (an `EmailDomainBlock` parent and child read as `Parent` and
  `Child`, `Appeal`'s reviewers as `ApprovedByAccount`), and `rails_validate`
  reported a `has_many` inside `with_options dependent: :destroy` as missing
  `:dependent`; one `Account` model drew 42 such warnings. It follows
  ActiveSupport: a block without a parameter passes its options to the
  associations inside it, a block with one (`do |assoc| assoc.has_many ...
  end`) passes them only to the calls on that parameter, and the association's
  own options still win over the block's.
- **`rails_validate` compares an escaped symbol by its real characters.** A
  `validates`, `permit` or callback symbol written with an escape no longer
  reads as a missing column.
- **`rails_get_gems` names a config file only when the app has one**, and
  finds an initializer with a load-order prefix
  (`config/initializers/3_omniauth.rb`, `009-omniauth.rb`). It printed
  `config/initializers/omniauth.rb`, `config/initializers/redis.rb` and
  `config/storage.yml` whether or not they existed.
- **`rails_get_service_pattern` leaves concerns out.** A module under a
  `concerns` directory at any depth of a services root, or one that extends
  `ActiveSupport::Concern`, was counted and listed as a service object,
  while `rails_get_concern` already listed it as a concern; the generated
  `Services:` line follows.
- **When no services directory is found, the answer names every place the scan
  reads**, in-repo engines, plugins, modules and `extra_app_paths` included;
  it named only `app/services`, packs and engines.
- **`rails_search_code` hides a generated file the same way on both
  backends.** Without ripgrep, the Ruby fallback matched only the exact paths
  the installer writes, so a nested `AGENTS.md`, `CLAUDE.md`, `.cursorrules`,
  `opencode.json` or `.ai-context.json` that ripgrep hid showed up in results.
- **A HAML or Ruby-hash `data-controller` names its controllers.** A view
  written `%div{ "data-controller" => "hello" }` carried no Stimulus
  controller in `rails_get_view` or in the cross-controller composition list,
  while the `data-controller="hello"` spelling did.
- **A view symlinked out of `app/views` stays out of the turbo payload.** The
  frame and stream scans already skipped one; `permanent_elements`,
  `turbo_drive_settings` and the Turbo Native conditionals counted it.

- **A `retry_on` or `discard_on` prints as one entry with its options**, in
  the same words wherever a job or worker is listed, asked for by name, or
  read from `.ai-context.json`, even when it is written across lines. The
  payload's job and worker records carry one `retries` list in place of
  `retry_on` and `discard_on`.
- **`config/sidekiq.yml` is read as YAML**, so a path named in a comment and
  an environment key are no longer listed as queues (one app read `default,
  mailers, config`), and a weighted queue (`[critical, 8]`) is named by its
  queue.
- **A page past the end of a list says only that.** `rails_get_i18n` and
  `rails_get_mailers` asked for such a page said the app had no locale files
  or no mailers, beside the count that proved otherwise.
- **`rails-ai-context tool env_config --environment production` shows that
  environment.** The binary took the flag as `RAILS_ENV` only, so the tool
  named it as current and listed every environment. After the name of a tool
  that declares an `environment` parameter, the flag is now that tool's filter
  and leaves `RAILS_ENV` alone, so a booted app is not booted into an
  environment it has no database for (`--environment prod` exited 1 with "The
  `prod` database is not configured" and now answers "Did you mean
  'production'?"); `RAILS_ENV` stays settable through the variable, or with
  `--environment` before the command name.
- **The route total agrees across surfaces.** `.ai-context.json` and the
  generated files counted one route twice where two controllers answer on the
  same path and action (two API versions), so they read 769 beside
  `rails_get_routes`' 765 plus 3 framework routes.
- **A share short of the whole never prints as 100%.** Translation coverage,
  the doctor readiness score, connection-pool use and the cache hit rate are
  floored, so a locale missing one key reads `99.9%` where it read `100.0%`
  beside the line naming the missing key.
- **An authorization library is named only when the app bundles it.** A bare
  `app/policies` directory reads "policies in app/policies" with the policy
  classes listed, and an `Ability` class without cancancan is named as that
  file, where an app that bundles neither read `Auth: Pundit`.
- **A Brakeman finding from `rails_validate` prints under the file it
  belongs to**, where every finding landed under the last file listed.
- **The ActiveStorage stack line counts models and attachments apart** (`14
  models with 26 attachments` on a private API app, which read `26 models with
  attachments`).
- **`doctor` finds the brakeman `rails_security_scan` runs**, including one
  installed outside the app's bundle, where it said brakeman was missing
  beside a scan that ran.
- **`rails_get_config`'s middleware section splits the app's own classes
  from what it adds to the stack**, the way the generated files do, where it
  listed every gem middleware as custom.
- **The static schema reads the migrations it was missing.** The replay
  follows the files a migration requires under its own `db/`, an in-repo
  engine's included (`require`, `require_relative`, `Dir[...]`, with
  `__dir__`, `File.join`, `File.expand_path` and `Rails.root` read as literal
  paths, never outside a `db/` directory) and replays every `db/migrate` the
  repository owns, its in-repo engines' included. A `create_table` that names
  its table through its class takes the file's name when a class declared
  there agrees (an acronym the app inflects, such as `OAuth`, included), a
  call to a `create_table` wrapper the migrations define is read as one, and
  an index the migration leaves unnamed takes the name Rails gives it. A
  reference (`t.references`, `t.belongs_to`, `add_reference`) gets the index
  Rails gives it and a polymorphic one its type column, a column declared with
  `index:` gets its index, an explicit `type:` gives the reference its type,
  and `rename_column` and `rename_table` rename the indexes Rails named for
  them. A reference's index follows the Rails version its migration names (a
  polymorphic pair's name changed in 6.1; a 4.2 migration adds none unless
  asked), and a column whose name is computed is left out and counted. The
  replay reads `remove_reference`, `remove_index`, `remove_foreign_key` and
  `remove_columns` by Rails' own lookup (a dropped column takes its indexes
  and foreign key), applies `change_table` to the table it names, where a
  column it added could land on the last table the file created, replays a
  migration's private methods where `up` or `change` calls them, reads
  `db/post_migrate`, and replays a helper from an included module when its
  body is one schema statement, counting any other helper call (and a class
  method on the app's own constants, such as a column dropper) in the note. A
  positional `change_column_default :t, :col, value` is read as well as the
  `from:`/`to:` form. `create_join_table` called on the migration object a
  table file is given is replayed; `t.timestamps` and `add_timestamps` keep
  `null:` and `default:`, a `create_table` block's `t.timestamps index: true`
  gives Rails' two indexes, and timestamps allow NULL in a migration older
  than 5.0; a proc default reads as its source, as schema.rb and structure.sql
  give it. `rails_get_schema` prints where the answer came from at every
  detail level, including how many names were read from files and how many
  `create_table` calls stayed unnamed. One app goes from 37 tables and 39
  indexes to 208 and 556, and `rails_get_schema(table: "work_packages")`
  answers where it said the table did not exist.
- **A route target with a leading slash is absolute**, as Rails reads it:
  `controller: "/admin/settings/..."` inside admin namespaces read
  `admin/settings/admin/settings/...`.
- **`app/concerns` is read as a concerns directory**, in the root tree, packs
  and in-repo engines, as Rails autoloads it. An app that keeps its model
  concerns there read 1 concern where it has 28, and `rails_get_model_details`
  called 8 of `Agent`'s concerns unread; `rails_get_concern(type: "other")`
  lists them. `type:` takes every type the listing prints, in either spelling
  (`service`, `LibStatic`), and only types that hold a concern are listed, and
  a type the app lacks is answered with the ones it has, where the CLI dropped
  such a value and listed every concern. A module a concern declares inside
  itself and mixes in (`DryRunnable::Wrapper`) is looked up from the enclosing
  namespace outward, and a mixin in an autoload root the app declares
  (`autoload_lib`, `autoload_paths`) is read like any concern, so a
  `RateLimiter::OnCreateRecord` adds its callbacks to `Post` and `Topic`. A
  macro, callback or mixin inside a method of such a module applies only to
  the classes that call that method, in their own body or through a concern's
  `included do` block, as at runtime: every model that includes the module
  holding `acts_as_watchable` would otherwise show `watchers` and `favorites`.
  The macros are read with the call's literal arguments (a parameter the
  method reassigns or a block shadows keeps its own value), taking the `if`,
  `unless` or `case` branch they decide (a private API app's own macro called
  with `:picture, has_one: true` gives `has_one :picture`, not a `name` pair);
  a declaration only a condition the literals cannot decide holds is not
  listed or counted, and is named with its condition under "Only under a
  condition the source does not decide" (a `WorkPackage` showed a `has_many
  custom_comments` it does not have). A called method the reader cannot read
  costs only itself, named as unread; a literal hash argument binds as
  keywords (`validates_translation :summary, presence: true`) and is read
  through `merge`, `slice`, `except` and `reject`, so translated validations
  read as `presence` and `length` under their condition, an unused `options =
  {}` no longer swallows the next declaration, a parameter reassigned in a
  block keeps its own value, and what a macro method declares inside a block
  it evaluates on another receiver (`translation_class.instance_eval {
  validates ... }`) is named under "Declared on another class" with the
  condition it runs under, and not counted as the model's (a `Proposal` read
  20 validation lines, 10 of them its translation class's). What a mixin hook
  declares (`def self.included(base)` and the like, in `class_eval`, as
  `base.has_many`, `base.scope` or `base.delegate`, or through a helper it
  calls) applies to every includer, each hook only for its own way of mixing
  in (`included` on include, `prepended` on prepend, `extended` on extend). A
  module the app mixes into `ActiveRecord::Base` or `ApplicationRecord` from
  an initializer, `lib`, `lib_static` or a plugin's `init.rb` (a reopened
  class, `send(:include)`, an `on_load` hook, a required file) is every
  model's mixin, read again on each run so `watch` and the MCP server see one
  added later, a model's own `extend` of an app module is read the same way
  (`resolves_root_account` gives `belongs_to :root_account`), a module the
  model's own file declares is not reported unread (a `WorkPackage` gains
  `journals`, `attachments` and `custom_values`), a mixin in a path gem inside
  the repo is read like the app's own code (`gems/broadcast_policy` and
  `gems/workflow`), and one from a gem installed outside the repo is named as
  unread. One rule answers which classes mix in a module, for concerns,
  services and join tables alike, and a subclass inherits what its parent's
  concerns call into (`WorkPackage::InexistentWorkPackage` lacked the
  `journals` its parent has).
- **Index hints follow how an index is used**, their clauses parted by
  semicolons so a clause listing several columns reads as one, each clause
  printed once. A column is `[indexed]` only when it leads an index and
  `[unique]` only when a unique index covers it alone; one that trails another
  key reads `[in index after x]` and one in a composite unique index `[unique
  with <partners>]`, each partner set once. Each column of a composite unique
  index read `[unique]` and every column of a composite index `[indexed]`.
  `rails_performance_check` uses the same rule `rails_validate` does, so a
  foreign key that only trails another column is reported as unindexed and a
  polymorphic pair must lead an index together, and `rails_migration_advisor`
  warns of a duplicate index only when the name `add_index` would generate
  exists.
- **The `structure.sql` reader keeps an expression index key whole** and the
  keys after it, and no longer reads `DESC`, `NULLS LAST` or an operator class
  as a column: `(COALESCE(parent_category_id, '-1'::integer), name)` read as
  four columns with `name` lost. It also reads each column's default, the way
  the `schema.rb` reader reports one (a literal as its value, a cast string as
  the string, json and arrays as Rails dumps them, an expression as `-> {
  "CURRENT_TIMESTAMP" }`, a serial key's `nextval` as none): one app's schema
  had no default hints at all and now has 583.
- **Both search backends return the same lines.** The Ruby fallback matched
  case-insensitively, searched only a list of extensions and read
  `excluded_paths` as path prefixes, so on a private API app one model name
  gave 6653 lines with ripgrep and 50113 without it. It now searches every
  non-hidden, non-binary file, case-sensitively, and reads `excluded_paths` as
  gitignore patterns; `search_extensions` defaults to unset and, when set,
  still narrows the fallback.
- **The Ruby search fallback reads what ripgrep reads, and fast.** It reads
  the ignore files of every directory above the app (the git ones as far as
  the nearest `.git`, a worktree's or submodule's `.git` file included),
  matches ignore patterns case-sensitively, leaves symlinks alone, walks the
  tree once without entering an ignored directory, and decides a binary file
  from its first 64 KiB: 14.5 s to 2.5 s on a private API app and 27.5 s to
  8.6 s on one large app, with the same lines ripgrep returns. A ripgrep match
  in a file that is not UTF-8 is reported as a match, where it came back as
  one fake `error:0: invalid byte sequence` row.
- **`rails_search_code` never answers "No matches" while matches exist.** A
  `limit` smaller than one match and its context lines held only context, so
  the page came back empty; it now starts at the next match and says so.
- **A standalone install lets the app's `Gemfile.lock` win.** An app locking
  an older `json` than the one this gem's dependencies pulled in failed to
  boot and fell back to the static tier. Every gem the binstub activated for
  itself now leaves `$LOAD_PATH` before `Bundler.setup` and comes back behind
  the app's gems but ahead of Ruby's own lib directories, so a gem with a
  default-gem twin (prism, json) never loads half from each; after a boot that
  fails before the app's bundle is set up, the load path goes back to its
  pre-boot order, and after one that fails later, such as an initializer that
  raises, the app's bundle stays in front, so ActiveSupport finishes loading
  and mcp never loads from two versions (every tool and the MCP server
  answered with a load error there). When the app locks one of this gem's
  dependencies at a version outside its requirement, a warning names it. A
  standalone install no longer points at commands it does not have: `doctor`'s
  fixes, the "to regenerate" line of the full-mode context files and the
  `session_context` note name `rails-ai-context context`, `init` and `tool`
  there, and `rails ai:context`, the install generator and `rails ai:tool`
  where the app bundles the gem. `tool --list` honours `--no-boot`, and the
  CLI no longer warns `could not restore gemspec(s): json-schema` on every
  run: it re-registers the gemspecs it activated for itself rather than a
  hand-kept list.
- **The test framework is read from the suite the app has**: Ruby spec and
  test files, their helpers and `spec/factories`, not from whether a `spec/`
  directory exists. With no tests anywhere, the answer says so and names the
  framework the bundle holds (`no tests yet (rspec-rails in the bundle)`),
  where it said the app ran rspec or minitest. Two minitest apps whose `spec/`
  holds only JavaScript tests read as RSpec, and `rails_generate_test` wrote
  them an RSpec spec. `doctor` reads the same answer (`minitest test suite
  found`, or `No test suite found` where it said `No test directory found`),
  and an app that runs both is told to run `bundle exec rspec` where it was
  told `rails test`.
- **Tests are found and written where the app keeps them.**
  `rails_get_test_info(model:)` and `(controller:)` look in the directories
  the app's tests live in, so `test/functional` and `test/unit/app/models`
  tests are found, where the tool said "No test file found" for files its own
  no-argument answer counted, and `rails_generate_test` writes into the
  directory most of the app's model or controller tests share, under the
  file-name suffix most of them use, falling back to the convention when there
  are none, and names the subject's existing test rather than writing a second
  one. A controller's lookup also lists the system, feature, request and
  integration tests named for it or reaching its routes, each labelled by kind
  (an `AboutController` said "No test file found" beside
  `spec/system/about_spec.rb`). A model's tests are looked for only where the
  app keeps model tests: a private API app's `rails_get_test_info(model:
  "User")` answered with a serializer spec sharing the basename, where its
  model spec is `spec/models/user_model_spec.rb`. A generated controller test
  asserts what each action answers, `create`, `update` and `destroy` included,
  `respond_with` read by format and verb as the responder answers and an early
  bare `return` counted as an answer (an API `create` rendering `status:
  :created` or a `head :no_content` destroy no longer gets the scaffold's
  redirect), read from its body and its `respond_to` block for the format the
  test sends, the branch valid params take where a save splits it (a redirect
  as `:redirect` with its target when the test can name it, `head` as its
  status, a JSON or plain render with its media type, a conditional or
  unreadable action only as not a server error, with a comment saying why),
  where it asserted `:success` for a redirecting `verify_email`. A controller
  under a gem's controller (Devise) keeps its routed actions, unverified;
  RSpec controller specs include `Devise::Test::ControllerHelpers` (Devise
  setup in `spec/support` counts), a test of a Devise controller sets
  `devise.mapping` from Devise's route names, a `Post` model gets
  `let(:post_record)` so the `post` request method is not shadowed, a destroy
  test builds its record before reading its id, a redirect target is asserted
  only when it names a route, and `rails_generate_test` looks for an existing
  test where `rails_get_test_info` does. A namespaced model is built from the
  controller's namespace outward (a namespaced `LineItemsController` got a
  skip), an `on:` validation is checked in its context and a conditioned one
  is skipped with its condition named, and a glob segment is passed. It covers
  only the actions the controller has (its own and inherited public actions,
  template-backed ones, and names a `define_method` or a concern may build),
  naming each routed action it leaves out, so a `resources` route no longer
  gets a `show` test for a controller with no `show`. It passes every required
  path segment and builds its record under its route parent (contacts under
  organisations raised `UrlGenerationError`), leaves optional segments out,
  fills a custom segment from the column of the same name on the record or its
  parent (`graph/file/:uid/:id` gets `uid: @csvfile.uid`), and skips with the
  segment named when it cannot fill one; one written among an app's controller
  specs is a `type: :controller` spec. A generated minitest controller test
  uses the test class and data style (factories or fixtures) most of the app's
  controller tests use, each test's superclass read through Prism and followed
  through an app base class in the test tree (`::ActionController::TestCase`
  counts), and a model's fixtures are found under its pluralized class name or
  its `set_fixture_class` mapping (read from the test and spec helpers and
  support files), a namespaced model's under the names Rails gives them
  (`admin_users(:one)`, where it wrote `admin/users(:one)`): a `Node`, whose
  table is `node`, got a TODO beside a `nodes.yml`.
- **`rails_get_test_info` counts the examples a test file runs, and lists
  exactly those** (`it`, `specify`, `scenario`, `test`, `def test_*`,
  one-liners too, never a `describe` or `context` line: a private API app's
  `User` spec read 283 tests and runs 136), `rails_onboard` counts factory
  definitions and the files they sit in ("203 factories in 134 files", a floor
  marked "+" where a name is computed in a loop), and a fixtures directory
  that also holds `file_fixture` files reads "1 YAML fixture set, 485 other
  files" where it read "1 file".
- **`rails_get_test_info` renders each factory file's traits as a list item**
  (`- **users.rb:** admin, with_posts`), where it printed a Ruby array.
- **The declared Ruby version falls back to `.ruby-version` and the `ruby`
  line of `.tool-versions`** when neither the lockfile nor the Gemfile names
  one, and the gems payload says which source answered
  (`declared_ruby_version_source`).
- **The Rails version is read from `railties`** when an app bundles it without
  the `rails` gem.
- **`--no-boot` reads the `config/database.yml` section for `RAILS_ENV` or
  `RACK_ENV`**, where it always read `development`.
- **Code in an in-repo engine, plugin or module is read like `app/`**: models,
  controllers, views, concerns, services, jobs, mailers, helpers and
  serializers under `plugins/*`, `modules/*` and `gems/plugins/*`. A view
  there reaches `rails_get_view`, `rails_get_partial_interface`,
  `rails_get_turbo_map` and the view lookups, and can be read by path (one
  app: 318 to 492 templates). A directory counts when it has its own `app/`
  with a Rails directory in it and a gemspec, a `plugin.rb` or an `engine.rb`
  says Ruby loads it. One app goes from 223 to 359 models and another from 169
  to 274, and `rails_get_schema` stops calling a plugin's table model-less and
  pointing at the Gemfile.
- **A model reads the table prefix its namespace gives it**, from a `def
  self.table_name_prefix` on the namespace or an engine's `isolate_namespace`,
  as Rails' `full_table_name_prefix` does; an explicit `self.table_name =`
  still wins, read as the literal when its only interpolations are
  `table_name_prefix` and `table_name_suffix` (the class's own, else
  `config.active_record`'s), and a derived name takes
  `config.active_record.table_name_prefix` and `_suffix` when nothing nearer
  sets one. A class nested in a concrete model takes that model's singular
  table as a prefix, as Rails' `compute_table_name` does: a `Project::Phase`
  reads `project_phases` where it read `phases`, and its `Principal`, `User`,
  `Group` and four more read `users` where they read `principals`. 51 of one
  app's models (its engine models and their calculators) read `orders` where
  the table is `shop_orders`, and a plugin's `RssPolling::RssFeed` read
  `rss_feeds`, so `rails_get_schema` called their tables model-less.
- **`rails_get_schema` names the gem that owns a table with no model file**,
  one line per gem the lockfile or Gemfile has (good_job, doorkeeper,
  friendly_id, closure_tree, paper_trail, acts-as-taggable-on, pghero, the
  Solid gems, Active Storage, Action Text, Action Mailbox, noticed,
  delayed_job), where it listed the table as model-less. Both lists, and the
  warning for a table with no model file, cover the whole schema at every
  detail level, where they covered only the current page of the standard view
  (a private API app's standard view named only one table), and `format:"json"`
  returns them in `tables_without_model_file` and `gem_owned_tables`. A
  `has_and_belongs_to_many` `join_table:` built from the table name prefix and
  suffix reads as the table it names, so a join table is not called model-less
  either.
- **A migration's literal `execute("DROP TABLE ...")` drops the table from the
  replayed schema**, MySQL's backtick-quoted names included. An app's
  `meeting_contents` and `meeting_content_journals` were listed, and four
  missing-index suggestions came with them.
- **Jobs are read from `app/jobs`, `app/workers` and `app/sidekiq` alike.** An
  app with its workers in the Sidekiq 7 generator directory, or its ActiveJob
  classes in `app/workers`, answered "No jobs found" (one app has 31, another
  103 with its modules). A class is a worker when a Sidekiq mixin is anywhere
  up its chain and a job when its chain reaches ActiveJob, wherever it lives,
  so a Sidekiq job under `app/jobs` shows the queue its `sidekiq_options`
  names rather than the default. An abstract base, one another job inherits
  from and whose name says it is a base (`Jobs::Base`, `ApplicationWorker`),
  is no longer counted as a job, in either tier. A job is named by the
  constant its file declares when that names its own namespace: one app's read
  `Regular::AnonymizeUser` for `Jobs::AnonymizeUser`.
- **A mailer is listed wherever it lives and whatever it declares.** One
  outside `app/mailers` is found by its parent chain anywhere under `app/` (an
  app that keeps `Mailer < ActionMailer::Base` in `app/models` and got "_No
  mailers found._"), a chain is followed through the app's autoload roots to
  `ActionMailer::Base` or a gem mailer, a class under `app/mailers` whose
  chain reaches no mailer is not one (one app listed twelve header builders
  with `Actions: set_headers`), and one with no action of its own is listed
  with the parent it takes its actions from and any class methods it has
  (`MultiNotifications`, a `DeviseMailer` and an `AppDeviseMailer`). A mailer
  a gem defines is not listed as the app's, and an ActionMailer setting such
  as `mailer_name` is not a mailer's interface.
- **A by-name lookup answers the name it was given, or says it has no such
  thing** and suggests the closest, by Ruby's own spell checker over full
  names and last segments, where it offered whatever shared the first three
  characters. `rails_get_mailers(mailer:)`,
  `rails_get_i18n(locale:)` and `rails_get_env_config(environment:)` matched
  substrings and answered with another thing's data under the name asked for:
  `Mailer` got `UserMailer`'s actions, `prod` got production, and `e` got the
  first locale by name. `rails_get_routes(controller:)` answers the
  controller whose trailing segments the name spells, where `users` swept in
  `admin/users/roles`, and its miss message lists at most 20 controllers.
  `rails_get_turbo_map(controller:)` matches whole path segments, so
  `blog_posts/` views no longer count as `posts`, and
  `rails_get_test_info(controller:)` no longer offers a top-level request spec
  as a namespaced controller's test. A short name two namespaces share
  (`ReportMailer` for `Admin::ReportMailer` and `Staff::ReportMailer`) names
  both and asks for the full one.
- **The booted tier leaves out a model a gem defines**, wherever the bundle is
  installed (a private app counted `PaperTrail::Version`, 139 where the static
  tier said 138), its Concerns list is what the model's source includes and
  what a gem macro includes into that model alone, labelled by the macro
  (`devise :a, :b` read statically as Devise's modules), without the modules
  gems put into every model, a booted mailer lists only the actions a mailer
  class defines, conventions claim model concerns only from a concerns file
  that is a module, and `rails_onboard` names Mongoid for a Mongoid app, where
  a Mongoid app read "on unknown".
- **Neither tier lists a mailer's or a controller's action callbacks,
  predicates or bang methods as actions**, nor a controller method that needs
  an argument, which Rails could not dispatch. The booted tier listed what
  `action_methods` returns; a private API app's `BaseController` listed its
  own `before_action` target and a predicate. A controller lists the actions
  it inherits from every app base, whatever the base is called and however its
  name is qualified (`CustomFields::Hierarchy::ItemsBaseController`, written
  inside `Admin::Settings`), in its actions and its filter chain; an inherited
  public method that no route names for the controller is a shared helper and
  not an action (paper_trail's `info_for_paper_trail` read as an action of
  every controller in a private API app), and an unrouted base controller
  lists only the actions its subclasses are routed for, a controller under
  `app/controllers` no route names lists only what it defines itself, a
  controller lists the public actions an included app concern offers (an
  `Admin::ContactTranslationsController` lacked `create`, `update` and
  `destroy`), and the booted tier drops a method that needs an argument and
  settles inherited actions by the routes, as the static tier does; a routed
  action with a template and no method is an action (an
  `Admin::OrderCyclesController` lacked `incoming`, `outgoing` and
  `checkout_options`); and a file under `app/controllers` not named
  `*_controller.rb` is a controller only when it subclasses one, so Grape API
  classes stay out.
- **A Stimulus controller outside `app/javascript/controllers` is found**:
  under `app/webpacker`, `app/frontend`, `frontend`, `client`, component
  sidecars in `app/components`, and the same homes in packs and in-repo
  engines and plugins, named `*_controller` or `*.controller`, in JS or TS.
  Outside the rails-new home a file counts only when it imports from
  `@hotwired/stimulus` or `stimulus`, or extends a class that does (an app
  file reached relatively or through the app's alias table, or an installed
  Stimulus package), so an AngularJS `*.controller.js`, an Angular
  `activity-base.controller.ts` or a React `*_controller.tsx` does not. Three
  apps read 1 of 23, 0 of 73 and 0 of 161.
- **Editing a Stimulus controller outside `app/javascript/controllers`, or a
  job in `app/workers` or `app/sidekiq`, invalidates the cached context**, so
  tools stop answering from stale data.
- **The app's architecture lists `stimulus` and `hotwire` wherever it keeps
  its Stimulus controllers.** Two apps that keep them elsewhere read as having
  none. A React component named `*_controller.tsx` still does not count.
- **`rails_get_stimulus` counts a view as a use only when its markup names the
  controller** in a `data-controller` attribute, a target, an action or a
  `content_controller`-style helper. An i18n key or a word in prose with the
  same text counted.
- **`rails_get_turbo_map` says how many Turbo Stream responses it showed of
  how many**, and points at `detail:"full"` for the rest, where entries
  dropped off after 15 with no sign; one declared in a controller concern is
  named without the `Concerns::` segment the autoload root does not carry.
- **The generated files promise Stimulus auto-registration only where
  stimulus-loading does it**, for controllers in `app/javascript/controllers`;
  anywhere else they say a new controller is registered the way the
  existing ones are.
- **A markup comment is not markup.** A HAML `-#` comment, with the lines
  indented under it, and an ERB `<%# %>` comment are no longer read for
  partials, instance variables, Stimulus identifiers, slots, fields or helper
  calls: a `create_linked_variant.turbo_stream.haml` listed a partial named
  `the`, from `-# Pre-render the form`.
- **A `render` call's partial is read with or without parentheses**, wherever
  its keyword sits: `render(partial: 'x')`, `render 'x'`, `render(template:
  'x')`, `render collection: @items, partial: 'x'`, the `:partial =>` form and
  calls over several lines, in ERB, HAML and Slim; a JavaScript `.render(...)`
  in an inline script and a partial name built at runtime are not read. A
  `partial:` inside `locals:` or a component's constructor is not the call's
  partial, and an escaped quote in an earlier argument no longer hides it; a
  turbo frame id or stream name holding a comma inside a string is read whole,
  and a Stimulus `static values` default holding a brace, a paren or a regex
  literal is read whole, in source order. One app's views gained 51 partial
  references and another's 23.
- **A layout's yields are read in ERB, HAML and Slim**: the unnamed one as
  `(main)`, `yield(:x)`, `(yield :x).presence` and `content_for?(:x)`, read
  only where Ruby runs (ERB tags, HAML code lines and attribute hashes, Slim
  code and attribute values), and a `content_for` that sets content, with a
  block or a value, parenthesised or not, is not a yield. One app's six
  layouts reported none.
- **A Stimulus action descriptor is read with its options, event filters and
  neighbours** (`click->x#open:prevent`, `keydown.enter->`, `resize@window->`,
  several descriptors in one `data-action`), read only from an action value (a
  `data-action` attribute, an `action:` in a data hash, an action-named key or
  Ruby variable such as `confirm_actions:` or `hiddenFieldAction:`), so an
  apostrophe in page text no longer hides the actions after it, and prose, a
  Ruby comment or a Rails route list (`%w[posts#create]`) confirms nothing,
  where one app's `bulk-form` and `modal` uses were missed.
- **`url_for(controller: "x")` is not a Stimulus controller** in view answers.
- **`data-turbo` counts read the HAML and Ruby-hash spellings**
  (`"data-turbo": "false"`, `'data-turbo' => 'false'`), not only
  `data-turbo="false"`.
- **A model whose `inclusion: { in: [...] }` list mixes strings with `nil` no
  longer fails** `rails_get_model_details` and `rails_context` with
  `ArgumentError: comparison of String with nil failed`. One app's `Edition`
  and its 13 STI subclasses failed.
- **A validation or callback inside `with_options` carries the block's
  options**, so a validation scoped `on: :publish` no longer reads as always
  required, and a macro sent to the block's parameter is kept.
- **A scope written `scope :x, lambda { ... }` or with a `do ... end` block
  shows its body** and is marked verified where it was empty and `[INFERRED]`.
  Every scope body prints on one line, folded the way Ruby's lexer reads its
  newlines, a string literal written across lines respelt as the same string
  on one line: statements are separated by `;`, a call split at the dot joins
  back, and a comment inside it is left out. A body carrying a heredoc prints
  as the file wrote it.
- **A Mongoid app counts `embeds_many` and `embeds_one` as associations
  everywhere, and lists only documents as models.** `rails_dependency_graph`
  draws their edges, and one app's `App` read "1 association" beside 5 edges;
  a plain Ruby class under `app/models` (such as `ErrorReport` or `Issue`) is
  not a model.
- **Both tiers list every declared validation the same way, with its
  conditions**: `validates_with`, `validates_date`, `validates_translation`
  and the rest, each with its `if:`, `unless:` and `on:`, and the presence
  validation Rails adds for a required `belongs_to`, marked `_(implicit from
  belongs_to)_` by `optional:`, `required:`, `belongs_to_required_by_default`
  (read from `config/application.rb` and every initializer) and
  `load_defaults`; an `optional:` written as an expression prints it and makes
  the implicit presence conditional on it, and a hand-written presence rule on
  the same name shows in its place. A validator no source line declares is
  listed too: the booted tier adds each reflection validator no line covers,
  marked by what added it (`has_secure_password`, `devise :validatable`, a gem
  module), and the static tier reads `has_secure_password` and `devise
  :validatable` as the validators they add, `has_secure_password`'s by the
  Rails version `Gemfile.lock` names (`length` and `confirmation` before 7.1,
  `confirmation` from 7.1, and an assumption named when the lockfile says
  none), so a private API app's `User` shows its password `confirmation`. A
  validation whose attribute is computed, as in a loop, says so, and a custom
  `validate :method` prints its `on:`, `if:` or `unless:` condition in both
  tiers. A private API app's booted `Document` dropped its `if:` conditions
  and printed its `validates_with` line as `document on`, the static tier left
  `validates_with` out (one app's `User` read 0 validations), and a
  hand-written presence rule on a `belongs_to` name was labelled implicit.
- **An inheritance column set to `nil`, `false` or `:_type_disabled` reads as
  STI off**, where the conventions claimed STI. A validator option set to
  `false` (`presence: false`) is no validation, in both tiers; a class's own
  `belongs_to_required_by_default` beats the app's and passes to its
  subclasses (a `Subscription` showed 7 implicit presence lines); a computed
  enum prints its source marked computed, and a frozen literal one its values;
  and one `after_commit` declared for several events is one callback showing
  its events.
- **`rails_validate` judges only the `has_many` associations the model's file
  declares**, and treats encrypted attributes (`has_encrypted`, `encrypts`,
  `attr_encrypted`) and store keys as attributes with no column of their own,
  so it no longer asks for `dependent:` on paper_trail's `has_many :versions`.
- **`rails_dependency_graph` resolves an association's class from the owner's
  namespace outward, as Rails' `compute_type` does**, a leading `::` meaning
  top level (kept as written in both tiers), and the missing FK index check,
  both habtm join-table readers and the counter-cache check resolve it the
  same way; every tool that derives a model from a name spells it as the app
  does, acronyms included (`analyze_feature` named models that do not exist);
  two associations of one kind to one class each get an arrow labelled by
  name; and a through association that names no association of its model, or
  whose name is computed at run time, draws no node and is named in a note
  saying which: a `Budget` pointed at a top-level `Investment`, `Ballot`,
  `Group` and `Heading`, and a `Shop::Order` at `Payment`, `Shipment` and
  `Adjustment`. It draws a through edge per join model, where an `Account`
  lost its through `Follow`, `Block` and `Mute` edges behind the first one; a
  through association with `source_type:` points at the class `source_type`
  names; and the "pass model:" hint is left out when a model was passed.
- **A block callback a concern declares is kept beside the model's own block
  callback of the same kind**: a `Topic` lost the `after_create do` of
  `RateLimiter::OnCreateRecord`.
- **A static route honours the action its `action:` option names** (`get
  :delete, action: :deletion_dialog` read as `delete`).
- **A component is typed by following its superclass chain through the app's
  own base classes**, so one two or more steps from `ViewComponent::Base` or a
  Phlex base is no longer "unknown", and a sidecar file that reopens its
  parent namespace is named for the class the file is named for. A component
  nested in a module is listed by its full constant (`Admin::RowComponent`,
  where three different classes all read `RowComponent`), which renames most
  of a large app's catalog.
- **A concern that nests its own `ActiveModel::Validator` is a concern**, not
  a validator, and every surface that lists concerns or helpers names each one
  by the constant its file declares, in-repo plugins included
  (`Subscriptions::Group` read `Group`, and `rails_get_helper_methods(helper:
  "ChatIntegration::Helper")` answered not found): `rails_get_active_support`
  read `Featurable` for `Edition::Featurable`, and an inflected namespace
  (`SDG::TagList` in `concerns/sdg/tag_list.rb`) is no longer spelled
  `Sdg::TagList`.
- **A module that extends `ActiveSupport::Concern` is a concern wherever the
  app autoloads it from**, and the default `excluded_concerns` patterns each
  match a whole namespace, so an app module named only like a framework's
  (`ActiveRecordLikeInterface`) is listed, not hidden; listed with its path
  under a type naming its root (`Service Concerns`), in `rails_get_concern`
  and `rails_get_active_support` alike: one app read 82 concerns and has 329,
  another 9 and 26, a private API app none and 2.
- **A concern's includes and methods are its own body's**, not those of
  classes nested in its file: a `LiquidDroppable` read `Includes: Enumerable`
  and its nested `Drop` classes' `to_s`, `each` and `as_json`, and
  `Agents::ImapFolderAgent` was credited with `Scrubbed`. A concern whose
  methods are all private reads `0 public methods (N private)` and lists them,
  where it read `0 methods`.
- **A concern's "Included By" lists the classes whose `include` resolves to
  it** from their own namespace, each once, named by its constant, searching
  every autoload root and naming them when it finds none: an
  `Admin::ExportControllerConcern` listed 9 includers, 7 of them including
  `Settings::ExportControllerConcern`, and another app listed
  `SubscriptionsController` twice.
- **Component previews are read from the directories the config sets**
  (`view_component.previews.paths`, `preview_paths`, `preview_path`) as well
  as the defaults, and a preview links to its component by path or by the one
  component it renders: one app read no component with a preview, and 39 have
  one.
- **A boot error no longer repeats in full under every answer.** The footer
  and each `[UNAVAILABLE]` note keep its first 140 characters, and the whole
  error stays in the startup banner and `doctor`. On one app it was 61% of the
  output.
- **`rails_get_view` does not count a partial under `app/views/layouts` as a
  layout.** One app read 19 layouts where it has 4.
- **An abstract base is not counted as a service, a job or a mailer.** A class
  other classes inherit from and whose name says it is a base
  (`ApplicationService`, `BaseService`, `Jobs::Base`, `ApplicationMailer`)
  leaves `rails_get_service_pattern`, `rails_get_job_pattern`,
  `rails_get_mailers` and the generated files by one rule in both tiers, and
  one sentence above each listing names what it left out; a base answers when
  asked for by name with what it hands down, printed without the comments
  written inside a call and never counting a call inside a method as a
  declaration: a job base its queue, options, retry policy, mixins, throttle
  and callbacks, a mailer base its layout, helpers, defaults, callbacks and
  mixins as the file writes them, and either one the methods it defines and
  the classes that inherit it. One app's generated files listed `BaseService`
  as a service, and two apps' `ApplicationMailer` helpers read as emails.
- **A class file is named by the constant it declares.** A model, job or
  service whose file declares a namespaced constant at a path that does not
  spell it is listed under that constant, where it was dropped or named from
  the path: a plugin's `GithubPlugin::GithubCommit` and six other plugin
  models were missing, and `Jobs::ChatAddTypeField` read
  `Onceoff::AddTypeField`.
- **A bare superclass resolves from the enclosing namespace outward**, as
  Ruby resolves it, so `module Bim::Bcf; class NonExistentComment < Comment`
  inherits `Bim::Bcf::Comment`, and a class that shares a name with a model in
  another namespace is no longer counted as a model.
- **What a job or service hands work to is read from the call nodes**, so
  `.run`, `.perform_now`, any bang method (`GithubBadges.grant!`), a receiver
  written `::Fully::Qualified` and a call split across lines are listed under
  its calls, and a call written in a comment or a string is not.
- **`rails_get_api` reports a CORS initializer whose origins come from a block
  or an expression**, where it said "not detected", and says when the block is
  exactly the request `Origin` header echoed back, which allows any origin. A
  `resource` path that is not a literal prints as its source. A CORS
  initializer with no `allow` block is reported with the middleware it
  inserts, or as a file whose `Rack::Cors` or `allow` block is commented out;
  a file that only has `cors` in its name is not a CORS initializer. An `else`
  branch reads "otherwise" and each `elsif` keeps its own condition, where a
  private API app's second `allow` block read `* if else Rails.env.staging?`.
- **CORS and Rack::Attack are found under the initializer name the app gave
  them** (`rack-attack.rb`, `rack-cors.rb`, `008-rack-cors.rb`), where only
  `cors.rb` and `rack_attack.rb` were read.
- **A notable gem's note names a config file only when the app has it.** It
  points at the file the app does have, or drops the clause naming the path
  and keeps the description; it named `config/initializers/cors.rb`,
  `app/assets/config/manifest.js` and `app/javascript/controllers/` on apps
  without them.
- **`rails_get_api` reads Grape versions under `app/api/v*` and `lib/api/v*`**
  and names the directories each version came from.
- **An ActiveRecord attribute coder in a `serializers/` directory is not
  reported as the app's serialization layer.**
- **GraphQL counts leave out base classes**, judged from the class the file
  is named for rather than from a `base_` file name: a class that declares
  `graphql_name` is concrete, and a base is one others inherit from, or one
  named like a base that subclasses graphql-ruby and adds nothing to the
  schema. The enums, inputs, scalars and connections that subclass
  graphql-ruby directly still count (one app: 176 types, 102 mutations). An
  app with no `queries/` directory is pointed at its query root file rather
  than told "0 queries".
- **Middleware changes are read wherever the app makes them**: through
  `Rails.configuration.middleware`, `Rails.application.middleware` and
  `app.middleware`, the app's own `MyApp::Application.config.middleware` and
  `config.middleware` (an engine's own stack, `MyEngine.config.middleware`, is
  left alone), with `insert`, `insert_before`, `insert_after`, `unshift`,
  `swap`, `move_before`, `move_after` and `delete`, in `config/application.rb`
  and `config/environments/*.rb` as well as the initializers. A class the app
  owns is listed with its file, under the name its file declares, wherever the
  app autoloads it from (`lib/middleware`, `app/lib/middlewares`) or wherever
  its config or initializers declare it with a `call` method (a
  `TelemetryLoggingMiddleware`, an `App::Cors`); `config.exceptions_app` is
  named apart from the stack; one it does not own is listed under "Stack
  changes from the app's config" as inserted, moved, swapped in or removed,
  each with the file that does it. One app read no custom middleware and 1
  insertion; it has 16 classes and 27 stack changes (19 inserted, 2 swapped
  in, 1 moved, 5 removed).
- **The autoload roots include the ones `config/application.rb` adds**
  (`autoload_paths`, `eager_load_paths`, `autoload_lib`, `config.paths.add`),
  when they are written as literal paths inside the app, so a class there is
  found as the app's own. An app can keep middleware in `lib_static`.

### Removed

- **Internal helpers nothing in the gem called**: `DetailLevel.at_least?`,
  `SchemaHint#verified?`, `#column_names` and `#association_names`,
  `Fingerprinter.watched_files`, `Payload.mailer_file`,
  `Payload.rails_engines` and `Payload.databases`, `SafePath::REFUSALS`,
  `ViewFile::Result` (a view lookup returns `SafePath::Resolution`, which has
  the same fields), `Introspectors::ListenerRegistration.register`,
  `Listeners::MongoidFieldsListener` (the generic macro listener reads
  Mongoid's macros), and `StackOverviewHelper#database_adapter_label`. None
  was documented.

### Security

- **Secret files a Figaro, direnv or config-gem app keeps are refused like the
  rest.** `config/application.yml`, `.envrc`, `config/settings.local.yml`,
  `config/settings/*.local.yml`, `config/secrets*.yml`,
  `config/secrets*.yml.enc`, `*.p8` and `*.env` (a compose `env_file:` such as
  `docker/secrets.env`) join the sensitive-file list, and `rails_search_code`
  refuses one given as its `path` (a file path is now taken, as ripgrep takes
  it), so `rails_get_edit_context` and `rails_search_code` no longer return
  the values in them. On a private API app both returned JWT signing secrets
  from `config/application.yml`.
- **The Ruby search fallback skips what ripgrep skips**: sensitive files, and
  whatever `.ignore` and `.rgignore` files ignore, and inside a git repository
  whatever the root and nested `.gitignore` files, `.git/info/exclude` and the
  global excludes file ignore, with ripgrep's precedence: any `.rgignore` over
  any `.ignore` over any `.gitignore`, then `.git/info/exclude`, then the
  global excludes file, the deepest file deciding only within one type, and a
  directory they ignore never entered. Without ripgrep on the PATH the
  fallback returned lines from gitignored secret files; it now returns
  ripgrep's rows, context lines and line cap, matching each line without its
  newline.
- **Every line `rails_search_code` and `rails_get_edit_context` return passes
  through redaction, and redaction filters secrets, never code.** A string
  literal of eight or more characters under a secret-named key (Ruby, YAML,
  JSON written `"key":"value"`, or a setter on any receiver such as
  `config.secret_key_base = '...'`; a ternary's `? "key" : "value"` is not
  read as a key and its value), four or more under a password-type key
  (`password`, `passwd`, `pass`, `pin`, `passphrase`), letters-only and
  digits-only ones included, and the unquoted value of a secret-named
  `NAME=value` in any file (shell, Dockerfile, compose, env or code; inside a
  string or URL only the value is replaced, and a setter symbol, a regex
  lookbehind or an interpolation is left alone), a value in an example file
  (`*.example`, `*.sample`, `*.template`, and YAML ones like `*.yml.example`)
  unless it is plainly a placeholder, a cipher key name (`cbc_key`,
  `hmac_key`) counted as secret-named, a credential-looking value under any
  other `*_KEY` name (a 16+ character run mixing letters and digits, or a
  known token format, never a cache, i18n or storage key), a literal assigned
  through `ENV["NAME"] =`, `||=` or another op-assign or held by an instance
  variable or constant, a literal passed through a call or block that names a
  secret (`ENV.fetch` default, `let(:api_key) { }`, `default:` under a secret
  option), a PGP private key block, Anthropic and OpenAI keys, unless it is
  plainly not a credential (a message, URL, path, placeholder, version, date,
  header, env or parameter name, or a translation), and a value in a known
  credential format (AWS keys, JWTs, vendor tokens) read `[FILTERED]` in any
  file; a PEM private key is filtered whole, across lines too and with armor
  headers before its body, with the line count kept, while a BEGIN marker named
  in a regex or string with no key body after it is code. `rails_search_code`
  shows a match that falls only inside a filtered value as the context row a
  wrong guess would show, so a pattern cannot confirm a secret's prefix. Log
  lines read `NAME=value` with the source pattern and decide each name and value
  pair once; they also filter a connection URL's password and a PEM body on the
  lines after its marker. Both tools redact the whole file before they cut a
  window or a row, so a window or a context line inside a key still hides it.
  Code is returned as written: a call that passes a token along (`issue(token:
  TokenService.run(user: @user).result)`) or reads one (`password:
  params[:password]`) is never rewritten. A `password_confirmation` literal is
  filtered like the password, in logs and config too, and log redaction keeps
  the quotes and the variable name around `[FILTERED]`.

## [5.29.0] - 2026-09-23

Twenty-three QA reports against v5.27.0, each one a wrong answer a reader
could act on, plus what eight review rounds found in the fixes themselves.

### Added

- **Model payloads carry method counts and the model's own methods
  uncapped.** `instance_method_count`, `class_method_count` and
  `source_instance_methods` sit beside the capped `instance_methods` and
  `class_methods` lists, on both tiers, so a reader can tell a cut list from
  a whole one.
- **The schema payload carries `declared_tables`**, what `db/schema.rb`
  declares, on both tiers: nil for an app whose tables come from
  `structure.sql` or the migrations.

### Changed

- **"Mounted Engines" is "Mounted Apps" everywhere it is printed**: the
  `engines`, `routes` and `onboard` tools, the generated context files, and
  the MCP `rails://engines` resource name. The stack overview line reads
  `Mounted:` rather than `Engines:`. Half of what the list holds are plain
  Rack apps. The payload key stays `mounted_engines`.
- **A mount whose path the source does not spell out carries `path: nil`**
  rather than the string `"unknown"`, and is printed without a path.
- **`routes` reads a blank `controller` as no filter**, and a name that
  normalizes to nothing (`_controller`) as matching nothing, where the empty
  string used to match every route key.

### Fixed

- **A Sidekiq worker answers to its own name, and the bracket carries the
  limit that governs it.** `job:"Billing::Invoices::CreateWorker"` answered
  "No jobs found" for a worker the same tool had just listed, because the
  single-job lookup read the ActiveJob list only. It reads both lists now, and
  a name in neither is a not-found that names what exists. The listing prints
  its "workers the introspector did not see" caveat whenever it prints
  workers, rather than only when `config/sidekiq.yml` happens to exist, and a
  `sidekiq_throttle` prints under the worker it throttles - 438 of 522 workers
  on one app declared one and none of them showed it.
- **onboard's async section reads the workers out of the hash it already
  had.** The section counted jobs, mailers and channels, so an app whose
  background work is 522 Sidekiq workers read as "4 mailers." and the section
  disappeared entirely when workers were the only async code. The "not
  covered" line no longer prints next to a worker list it contradicts.
- **What an ActiveInteraction declares is read in one place.** A filter
  declared inside another filter's block (`string :title` inside `hash
  :order_params do`) is a key of that hash, not an input of the class:
  `service_pattern` showed four inputs where `.filters` has two, and
  `generate_test` passed the other two to `.run`, which drops them silently. A
  subclass of the app's own base interaction is an interaction too, with its
  parent's filters first, so `generate_test` stops emitting `.call`, which
  `ActiveInteraction::Base` does not define. `GenericMacroListener` records
  each call's own offset and its enclosing call's, which is what both tools
  pair filters by.
- **generate_test names the constant the file declares.** A path camelizes
  through Ruby's inflector, which has not read the app's
  `config/initializers/inflections.rb` on the static tier, so
  `ai_reports/build.rb` gave `AiReports::Build` where the app defines
  `AIReports::Build` - a constant nothing defines, in a spec that dies on
  load.
- **service_pattern looks for callers where the app keeps code.** The scan
  named six `app/` directories, so a caller in `app/tools` or under `lib/` was
  invisible. It reads every `app/` and `lib/` tree, plus whatever else a
  booted app autoloads from, and says when the twenty-entry cap or its own
  file ceiling left the list partial.
- **schema tells a missing migration from a typo.** Booted, a table declared
  in `db/schema.rb` and absent from the connected database answered "Did you
  mean 'comments'?". The payload carries the declared tables beside the live
  ones, so the answer names the migration that has not run, and the listing
  header says the two counts disagree instead of pairing a live table count
  with the file's version stamp.
- **A validator under app/models/concerns is not a concern.** The type came
  from the directory alone, so 37 `ActiveModel::Validator` subclasses on one
  app were listed as model concerns used by nothing. They are listed as
  validators - following the app's own validator base class, not one level of
  compare - and looked up by the `validates_with`, or the validation option,
  that wires them, in a model or in a concern's `included` block. The keys
  `validates` reads for itself (`on:`, `if:` and the like) name no
  validator.
- **dependency_graph counts both header numbers over the same models.** The
  model count was app-wide and the association count covered the fifty nodes
  that survived the cap. Both are app-wide now, and the truncation note says
  how many of the associations the cut graph draws.
- **get_context reads the views Rails would resolve.** It handed `GetView`
  the last segment of the controller path, so `Api::V1::Admin::OrdersController`
  picked up `app/views/orders`, a directory of templates a background service
  renders. The answer names the directory its views came from, and a
  flat-directory fallback is labelled as one.
- **analyze_feature finds a test by its path.** A spec whose feature word is a
  directory (`spec/services/billing/invoices/create_spec.rb`) was dropped,
  while the gap checker beside it already matched on the path. The suite's
  own words stay out of the match - the `spec/` root, the type directory it
  files a test under (`models/`, `requests/`), and the `_spec` suffix - so
  `--feature models` is not every model spec.
- **routes answers an exact controller key with its own routes.** A substring
  filter returned a nested sibling's routes too (`api/v1/admin/orders` swept
  in `api/v1/admin/orders/ai_data`), and `get_context` inherited it. A short
  name still matches every controller that carries it.
- **A template at the root of app/views is listed.** Its filename became a
  directory group that matched nothing, so the header counted a file the body
  never printed, and the controller-miss hint suggested a directory that does
  not exist.
- **A word in a quoted string is not an instance variable.** `view` reported
  a chat handle inside a Ruby string literal as a template's ivar; the reader
  strips string literals and keeps interpolation, in ERB tags and in the
  Ruby template handlers (Jbuilder, Builder, `.ruby`), and `get_view`'s
  hydrator reads through the same method. Whichever quote opens first owns
  the literal, so an apostrophe inside `"Don't"` does not swallow the ivar
  beside it.
- **env_config tells a re-assignment from a tuple.** Two unconditional
  assignments of one key rendered as `:file, :test`, which reads exactly like
  `:mem_cache_store, { pool_size: 5 }`. The winner is named, with what it
  overrode.
- **env keeps one default per call site.** One label for every site said a
  variable was optional while one of its reads was `ENV.fetch` with no
  default, which raises `KeyError`. A fetch whose fallback is an expression
  says its default is computed at runtime rather than claiming it has none,
  and an `ENV["X"]` read says it is nil when unset, apart from the fetch
  that raises.
- **A Rack app attached with `match ... to:` is found.** `mount` is that call
  with a name derived, and the exact-path form is what an app writes when an
  unanchored mount would swallow a sibling path. It reaches `engines` and
  `routes`, which names the mounted apps it counts instead of calling them
  engine mounts, and the booted tier lists every Rack endpoint rather than
  `Rails::Engine` subclasses alone. A mount inside a `namespace` or `scope`
  carries that prefix; one whose enclosing scope, or its `path:`, is an expression is listed
  with no path rather than an unprefixed one, and every list prints it
  without one. `engines` follows every file `config/routes.rb` draws,
  through the walk the static `routes` answer uses, so on the static tier
  the two name one set of mounted apps; booted, `routes` reads the live
  route table. On the static tier a `match ... to: SomeApp`
  is counted once, as the mount it is, rather than also as a construct the
  walk could not expand, and so are `get "/status" => StatusApp` and
  `mount ActionCable.server => "/cable"`, which the walk did not see at all.
- **config calls a zero-byte initializer empty** rather than "all commented
  out".
- **Smaller corrections in the same pass.** `validate_semantics` asks the
  loaded model class before calling a callback method missing, and on the
  static tier makes no claim once the payload's method list was cut at its
  cap, so an inherited method past the cap is no longer reported as missing.
  `get_controllers` points
  `rails_get_view` at the controller's full path rather than its last segment,
  which is the directory Rails resolves.
- **diagnose stops reading a display cap as a model's whole interface.** A
  method past the thirtieth was reported as not existing, in the same answer
  whose Method Trace printed its definition. Booted, diagnose asks the loaded
  model class, which knows a concern's methods and a gem's as well as the
  model's own. Statically, the model's own methods travel uncapped beside the
  capped display list, and where a concern or a parent could define the
  method the answer declines rather than guesses. `model_details` says how
  many of the model's methods it is showing.
- **A CamelCase controller name resolves everywhere.** The needle was
  downcased without being underscored, so "GiftCards" never equalled the
  route key's own "gift_cards": `Payload.find_controller` missed it, and every
  tool that resolves a controller through it missed it too. One normalization
  now serves the payload, the routes tool and the MCP resource, and the
  resource answers a name that resolves to nothing with an error naming what
  exists rather than a zero-route success document.
- **security_scan runs the brakeman the machine has.** The app's bundle
  narrows the load path, so a machine with brakeman installed was told to add
  it to the Gemfile while the other tier scanned the same app. When the
  in-process require fails and the gem is installed, the scan runs it as its
  own process outside the bundle - reading the report from a file of its own,
  since a gem manager's binstub can print to stdout first - and renders the
  result the same way, with a line saying which brakeman answered and from
  where. When the outside run writes no report, the answer carries the last
  line brakeman printed about why. With no brakeman anywhere, the message
  says that instead of guessing, and the availability answer is keyed by
  tier rather than decided once per process.
- **An exact search with a space keeps its context lines on ripgrep 13.**
  The literal was escaped with Ruby's `\ `, which ripgrep 13 (Ubuntu 22.04,
  Debian 12) rejects, so the search fell back to the Ruby scan and dropped
  context lines and files with no listed extension. The space goes through
  unescaped now, which both engines read the same way.

## [5.28.0] - 2026-09-22

Thirty-six changes an architecture survey of v5.27.0 asked for, nine of them
defects where a user got a wrong answer, plus what three review rounds found in
the fixes themselves.

### Added

- **Services, helpers, jobs and concerns are found wherever the app keeps
  them.** The four tools globbed `app/<kind>` off the app root, so a packwerk
  app whose services live under `packs/billing/app/services` was told it had no
  services directory and may not use the pattern. Directory discovery reads
  `PathResolver.dirs_for`, which already resolved packs, engines and
  `extra_app_paths` for the payload side. `ConcernPaths.resolve` and
  `ActiveSupportIntrospector` read the same resolver, so a concern's listing,
  its lookup and its "Used By" line now agree on one app. Counts move on any
  app with packs or engines. Each walk names the directory a file came from, so
  two files of the same basename under different roots no longer collide, and a
  tool that finds nothing names all three directory patterns it searched
  instead of the conventional one alone.
- **`RailsAiContext.debug_fail`.** About 258 rescue bodies in `lib/`
  hand-rolled the same three lines: rescue the error, write a `DEBUG`-gated
  warning to stderr, return a fallback. They call one method now, with every
  message string and every fallback value unchanged. `exe/rails-ai-context`
  shims it beside `log_warn`, because the standalone install path loads seven
  files by hand and a converted rescue inside `install_mode.rb` would otherwise
  raise `NoMethodError` after the removed-tool cleanup had already deleted
  files.
- **`PackageJson`.** GemLock's twin for the node side: `package.json` parsed
  once per root, `dependencies` merged with `devDependencies`, capped by
  `configuration.max_file_size` rather than by a constant no caller can reach,
  and empty for anything it cannot read. A scope named after the package
  counts, so an app reaching tailwind through `@tailwindcss/vite` keeps its
  answer.

### Removed

- **`config.job_processor`, gone from `.ai-context.json` and from
  `get_config`.** `ConfigIntrospector` parsed `config/sidekiq.yml` a second
  time to publish it, and nothing read it: no renderer, no spec, no template.
  The two readers disagreed, so a `:queues:` block written with weights,
  `- [critical, 2]`, lost `critical` on the config side and kept it on the jobs
  side, and one sidekiq.yml shipped two queue lists in one payload. The same
  concurrency and queues stay under `jobs.sidekiq_config`, which
  `get_job_pattern` already consumes, and `config.queue_adapter` still names
  the adapter. Both sections sit in the standard and full presets, so no preset
  loses the fact.
- **`action_bindings` and `outlet_controllers`, gone from every Stimulus
  controller entry.** Filling `action_bindings` read every ERB, HAML and Slim
  file under `app/views` and `app/components` on every generation, and
  `outlet_controllers` restated the outlets list one line above it. Nothing in
  `lib/` read either key: `get_stimulus` renders outlets, and the compact
  serializer touches the section through `controllers` and `total_controllers`.
  Both keys leave the artifact, and one full pass over the view and component
  trees leaves every generation.
- **`Serializers::SectionGuard`, `DetailLevel::SCHEMA_ENUM` and
  `Install::Program.select_tool_mode`.** SectionGuard was 15 lines forwarding
  to `Tools::SectionFetch.usable?`; both callers sat in `SchemaAdapter`, which
  is not a serializer, and `RouteCoverage` already called SectionFetch
  directly. SCHEMA_ENUM went with its last reference when
  `DetailLevel.schema(description)` replaced the same four-line input-schema
  hash in 21 tools; every published schema is byte-identical, and
  `rails_onboard` keeps its own literal because its levels are quick, standard
  and full. `select_tool_mode` was a shim for `select_setup(surface).tool_mode`
  with no caller left in `lib/`, and it cannot express the MCP-config-only
  mode. `ModelIntrospector#sti_bases` and
  `ControllerIntrospector#extract_permit_details` go with them; only their own
  recursion and their own specs were calling them.

### Changed

- **`.github/instructions/rails-context.instructions.md` prints every gem
  category.** `.first(6)` on the grouped Hash returned the first six pairs, so
  the seventh category onward was dropped with nothing saying so, while
  `.cursor/rules/rails-project.mdc` rendered the same grouping uncapped. One
  payload, two gem lists.
- **`.cursor/rules/rails-project.mdc` bolds `Global before_actions:`** like the
  Claude and Copilot files. The three serializers each hand-wrote the same
  ten-step overview and had drifted; `StackOverviewHelper#overview_lines`
  states the body once and each renderer keeps only its frontmatter, title and
  MCP hint.
- **Puma settings are read inside blocks.** The hand-rolled recursion stopped
  at the top level, so a `workers` line guarded by an environment conditional,
  which is what the generated `puma.rb` ships, was invisible and the answer
  read as no workers configured. `MethodCallListener` sees a receiverless call
  at any depth. The cost of the widening is that nesting no longer hides a
  setting, so a name set twice reports the last one wherever it sits. Also
  `threads ENV.fetch("RAILS_MIN_THREADS") { 5 }, ENV.fetch("RAILS_MAX_THREADS")
  { 5 }` reports 5 and 5 where it reported nothing, and the digit match is
  anchored away from word characters, so `ENV.fetch("PORT_2", 3000)` no longer
  reads as 2.
- **`get_conventions`' frontend stack string reads parsed dependencies.**
  `detect_frontend_stack` matched bare substrings against the raw file, with no
  quotes at all, so `vite-plugin-ruby` on its own reported Vite. The markers
  carry alternates where an exact name would have lost an answer the substring
  caught: svelte or `@sveltejs/kit`, `@hotwired/turbo` or
  `@hotwired/turbo-rails`.
- **`api_introspector`'s codegen list reads parsed dependencies.** It searched
  the file for the quoted tool name, so `openapi-typescript`, `orval` or
  `@graphql-codegen/cli` named anywhere in `package.json`, an `overrides` block
  included, counted as a client generator the app runs.
- **`rails_generate_test` resolves a controller by the rule
  `rails_get_controllers` uses.** It camelized the string and looked the result
  up, so with `Admin::GiftCardsController` as the only gift-card controller,
  `rails_get_controllers(controller: "gift_cards")` resolved and
  `rails_generate_test(controller: "gift_cards")` answered "not found".
  `Payload.find_controller` answers for both, with the camelize kept as the
  fallback for a payload carrying no controllers at all.

### Fixed

Nine defects the survey confirmed against v5.27.0, and the defects three review
rounds found in the work that fixed them.

- **`onboard(detail: "quick")` no longer prints a guessed domain noun.** Eleven
  ordered regexes read model, job and service names and stated the result as
  plain fact with no confidence marker, so one model named `Message` made an
  app "a messaging app". Quick mode now states what it measured: versions,
  table, model and job counts, the frontend and the test framework.
- **`api_namespaces` invented a namespace and missed one.** The two tiers
  derived the list their own way. The booted regex kept a trailing slash on
  `/api/users`, matched unanchored so `namespace :admin { namespace :api }`
  reported `/api/v1` for an app that serves `/admin/api/v1`, and dropped a
  route sitting at exactly `/api`. The static spelling got the segment boundary
  wrong, so `/apidocs` reported `/api`. Both tiers read one anchored form.
- **Turbo drive settings were double-counted for layouts.** `app/views/layouts`
  was walked again after `app/views/**/*` had already reached it. The permanent
  element pass threw its duplicate away through `uniq`; the drive settings did
  not, so one attribute in a layout and one in a view printed as 3.
- **The asset pipeline reported the wrong bundler and CSS framework.** Three
  readers asked whether a package was present by searching the raw file for its
  quoted name, so an app pinning CVE fixes in an `overrides` block was told
  esbuild is its bundler and postcss its CSS framework, while the one reader
  that parsed the file called the same app vite. Both answers landed in one
  payload.
- **`analyze_feature`'s Jobs, Mailers and Channels sections came from a glob.**
  Each job's queue was read off its own `queue_as`, so a job inheriting the
  queue from `ApplicationJob` was reported on a queue it does not use. The
  three sections read the payload now, which carries what the booted tier
  resolved, mailer actions and channel stream methods included. A section whose
  payload entry is not there, because the `:jobs` introspector is off, is left
  out rather than rendered from a directory walk.
- **`performance_check` attributed queries to methods that are not actions.** A
  `def` inside a nested class became a call site, and a one-line
  `private def set_post` leaked its body into the action above it.
  `ActionResolver` answers what an action is here, as it does everywhere else.
  A second collision went with it: each body was found by searching the whole
  file for the first `def <name>`, so a nested class defining the same name
  earlier handed back its body and the real action was never scanned. The body
  is cut from the lines the owner-filtered walk recorded, and `get_controllers`
  and `get_context` share the seam. An empty owner filter falls back to the
  line scan rather than answering nothing, and `def self.index` no longer
  stands in for `def index`.
- **A model whose only rule is `validate :method` printed its bullets under the
  wrong heading.** `## Validations` was emitted only when the reflected list
  had entries, and the custom bullets come from a second list that is disjoint
  from it on both tiers, so they landed under Associations.
- **Two ERB readers missed `<%== ... %>` and read a commented ivar as used.**
  `check_instance_variable_usage` and `extract_local_variable_references` each
  carried their own copy of the tag regex, byte for byte the same and neither
  matching `ErbSource::TAG`. Both read `<%[=\-]?`, one optional character, so
  `<%== title %>` parsed as a body of "= title" and the local never reached a
  partial's expected locals. The comment skip was a second answer too:
  `get_partial_interface` re-implemented it and `validate_semantics` never had
  one, so `<%# @ghost %>` was reported as an ivar used in the view and not set
  in the controller. Both readers ask `ErbSource` now.
- **`rails_get_controllers` refused a name the VFS resource accepts.** VFS
  resolved five ways, the tool two, so `controller: "gift_cards"` failed
  against `Admin::GiftCardsController` while the resource answered off the same
  payload. Both read `Payload.find_controller`, so a route key, an unambiguous
  basename and the singularize and classify spellings now resolve in the tool
  too.
- **Two files behind one name no longer hide each other.** Once services,
  helpers and concerns were read from packs and engines, a name could have more
  than one file behind it. The ambiguous-service list printed
  `app/services/<path>` for files that live under a pack, so two candidates
  printed as two identical lines naming a file that exists in neither, and the
  suggestion that followed handed back the name it had just refused. Paths
  print from the app root, and a narrowing suggestion is offered only when some
  candidate's relative path is unique. `rails_get_helper_methods` rendered the
  first match as the whole module and listed the others under "Also defined
  in" even when they declare different modules, so a file declaring
  `Reports::DashboardHelper` was named under an `Admin::DashboardHelper`
  heading; matches are split by the module each file declares.
  `rails_get_concern` broke on the first directory that resolved, so an app
  with both `app/models/concerns/trackable.rb` and
  `app/controllers/concerns/trackable.rb` saw only the controller one. Every
  "available" list is deduplicated where it is built.

## [5.27.0] - 2026-09-22

### Added

- **MCP-only install (`--mcp-only`, `config.context_files`).** Some apps keep
  their own `CLAUDE.md`, `AGENTS.md`, rules files and Copilot instructions and
  want the server and nothing else. There was no supported way to ask for it:
  every install entry point ended by generating context files. The install
  menu now has a third answer, `rails generate rails_ai_context:install
  --mcp-only` and `rails-ai-context init --mcp-only` take it non-interactively,
  and the choice is recorded in the initializer and the YAML like the tool
  mode. With it off, `ai:context` writes nothing and exits 0, `ai:watch` writes
  nothing, `ai:doctor` raises no context-file warning, and the `.ai-context.json`
  line is left out of `.gitignore` because nothing writes that file. A command
  that names a file still writes it: `ai:context:claude` and
  `context --format claude` both work.
- **Sidekiq workers in `job_pattern`.** A class that includes `Sidekiq::Job` is
  not an ActiveJob descendant and does not live in `app/jobs`, so both job
  passes missed it and no tool in either tier could describe the biggest code
  area of an app that runs its background work that way. Workers are read from
  `app/workers` in both tiers, with each one's `sidekiq_options` and `perform`
  signature. The conventions directory structure counts every directory the app
  keeps under `app/` rather than a fixed list.
- **ActiveInteraction services.** `service_pattern` lists a service's declared
  filters with their types and defaults, names `ActiveInteraction::Base` as the
  dominant pattern when it is, and `generate_test` writes `.run` with those
  filters rather than a `.call` the base class does not define.
- **Notable gems that shape an app.** `active_interaction`, `paper_trail`,
  `rack-cors`, `figaro`, `webauthn`, `stripe`, `plaid`, `braintree`,
  `lockbox`, `blind_index`, `neighbor`, `pgvector`, `interactor`,
  `trailblazer-operation` and the Sidekiq add-ons (`sidekiq-pro`,
  `sidekiq-scheduler`, `sidekiq-cron`, `sidekiq-unique-jobs`,
  `sidekiq-throttled`).

### Changed

- **`config.ai_tools = []` writes no context files.** It used to write every
  tool's files, which is the opposite of what the value says and of what
  `ContextFileSerializer` has always done with `format: []`. Only an unset
  selection means "all". The install flow never produced an empty list, so this
  reaches hand-edited configs only.
- **The inherited filter list is emitted root first.** Rails runs the root's
  callbacks first, and the static tier printed the nearest parent's first, so a
  chain read as authentication running before the current user is loaded.
- **A filter no ancestor's body declares names no class.** `sentry_around_action`
  and `set_paper_trail_whodunnit` arrive through a gem's
  `on_load :action_controller` block; crediting them to the nearest app
  controller sent an agent to a file that never mentions them. They now carry
  `provenance` instead of `from`.
- **Model callbacks print the macro Rails has.** `after_commit_on_create` is a
  key this gem synthesizes to order the events of one `after_commit on: [...]`;
  copying it got a `NoMethodError`. Every renderer prints
  `after_commit (on: :create)`.
- **`sanitize_options` keeps Array, numeric, boolean, nil and Symbol option
  values.** They were stringified, so `in: %w[draft sent]` reached
  `generate_test` as one String and `in_array` got a quoted list. A consumer
  reading `validations[].options`, `.ai-context.json` included, sees the
  change: `dependent: :destroy` is the Symbol `:destroy` rather than
  `"destroy"`, and `allow_nil: false` is `false` rather than the truthy String
  `"false"`.
- **Only a handler extension counts as a template.** A JPEG or a seed file under
  `app/views` was counted as a template and had ivar names read out of its
  bytes.

### Fixed

Defects found by a tenth QA round of v5.26.0 against a private Rails 8.0.5.1
API-only app (issues #184 to #222), each rebuilt on a minimal fixture before
filing.

- **One dangling reflection cost the whole model.** A `has_many :through` naming
  an association the model does not declare loads fine and only raises when
  something touches it, so `class_name` ended in `nil.klass` and the per-model
  rescue replaced the model - its callbacks, its table heading, its graph node -
  with a single error line. The rescue is per association now, and the
  reflection is marked `[UNAVAILABLE: through :x is not an association]`.
- **The MCP transport lost its stdout across a Bundler re-exec.** `exec` closed
  the saved descriptor, so the new image saved fd 1, by then pointing at stderr,
  and wrote every JSON-RPC response there. A client launched from outside the
  app got no answer to `initialize`.
- **`dependency_graph` drew nodes no app defines.** A `through` hop was the
  association name camelized (`PrimaryBuyer`, `InvoicePdfAttachment`), the
  static target ignored `source:`, and a derived name knew none of the app's
  acronyms. It also cut the graph at 50 models without saying so.
- **`service_pattern` named a service after a word in a comment.** The regex ran
  over raw source, never matched `module`, and its basename fallback dropped
  every namespace. The lookup matched by basename before exact path, so only
  the alphabetically first `create.rb` could be looked up, and "Called By" was a
  substring search that listed a non-caller and dropped the real one.
- **Static route helper names did not exist.** Hyphens were kept
  (`api_v1_gift-cards_redeem_path` is a subtraction in Ruby), a dotted path was
  used in the name where Rails uses none, and a name that cannot be one was
  kept anyway. A booted redirect route appeared in no row and no count.
- **`get_context` for one action listed every strong-params method in the
  controller**, so `create_params`' permit list read as the fields `deactivate`
  accepts.
- **Controller Schema Hints reported services, serializers and plain constants
  as missing models.** Only names that resolve to a model are kept now, and the
  rest are dropped without a line.
- **`env` read only `.rb` files**, so ENV names in `config/*.yml`, ERB views and
  rake tasks were missing with nothing saying a file type was skipped. Category
  matching was unanchored (`PORT` inside `PORTAL`), and a `nil` default printed
  as `[FILTERED]`.
- **`env_config` reported the first assignment in a file**, so it printed the
  branch that is not running and disagreed with `config` on the same app.
- **`gems` reported a Minitest suite in a `test/` directory that is not there**,
  from a lockfile entry every Rails app resolves through activesupport, and
  pointed at a `config/sidekiq.yml` without checking that it exists.
- **`generate_test` wrote specs that cannot run.** Shoulda matchers were emitted
  into apps that do not bundle the gem, a namespaced controller produced
  `create(:api/v1/admin/order)`, the example sent GET whatever the route's verb,
  and a controller with no file was answered with "no routes found".
- **`performance_check` suggested indexes and counters the app cannot use.**
  Every unindexed `*_id` column was a missing foreign key index whatever its
  type, and a counter the app maintains itself was offered a `counter_cache`
  that double-counts every create.
- **`query` answered an unknown column with "Database not found" and exit 0.**
  Postgres words a missing column, table and database the same way.
- **`view` counted images and text files as templates**, read ivars out of
  binary data, and read the CSS rule `@page` as an ivar.
- **`partial_interface` could not resolve a `.text.erb` partial** by the Rails
  name its own "Available" list had just printed, and cut a local's method calls
  at ten with no marker.
- **`api` merged every CORS allow block and environment branch into one origin
  list**, so the line read as the API allowing `*` on every resource.
- **`active_support` listed validator classes as "plain module" concerns.**
- **`validate` flagged an `acceptance:` virtual attribute as a missing column**
  and suggested a migration for a column nobody needs.
- **`search_code --match-type trace` reported no internal calls** for a body
  whose calls take no parentheses, counted a comment mentioning the method as a
  call site, and tagged `app/services/models/...` as a Model.
- **Static answers missed an app's inflections.** A route group found no
  controller for `api/v1/ai_matches`, and a service file with no `class` line
  was named by its camelized basename.
- **The `controllers/{name}` resource refused a short name** the `routes/{name}`
  resource accepts, and the controller answer pointed at a model that does not
  exist.
- **`ai:watch` rewrote every tool's files** whatever the configuration asked
  for.

## [5.26.0] - 2026-09-11

### Added

- **`docs/RELEASING.md`.** Every release rediscovered the same list by reading
  the release workflow: the changelog heading the notes are extracted from, the
  two files carrying the version, and the end-to-end run the gate wants against
  the exact commit before a tag will publish. Its first step picks the version
  from the Changed section, which nothing downstream checks. `CONTRIBUTING.md`
  points at it.

### Fixed

Defects found by a ninth QA round of v5.25.0 against a large open-source app
(issues #160 to #181), the sibling defects behind them, and what nine review
rounds and repeated from-scratch verification found in the fixes themselves.
Most of the entries below are older than the twenty-two reports; the reports
are where the looking started. One entry is a consumer-visible key rename and
is under Changed.

- **`excluded_association_names` was ignored everywhere except the booted
  ActiveRecord path.** The key had one call site, inside the reflection-only
  association extractor, so a `--no-boot` answer and every Mongoid answer
  listed the associations the config asked to hide, with nothing saying the
  key had been skipped. One predicate now reads the key for all three
  builders, comparing the name as text because the listener names an
  association with a Symbol and reflection with a String.
- **The static model builder dropped every attribute macro it parsed.**
  `static_model_details` assembled its hash by hand and passed the listener's
  raw records straight through, so `encrypts`, `normalizes`, `serialize`,
  `store`, attachments and delegations vanished from `get_env`, `get_schema`,
  `onboard` and `get_model_details` with no marker, and the `enums` key
  carried records where consumers destructure an attribute-to-values Hash. It
  merges the same two mappers the booted builder merges, builds enums in the
  booted shape with String keys on both levels, and derives
  `custom_validates`. The encryption and normalizes renderers read keys the
  builder never emitted and printed `- **** ...`; they read `field` and
  `transformation` now, and a transformation the parser could not resolve is
  marked rather than named. Options are spelled as `key: value` pairs, so the
  line reads the same on every Ruby, and a plain `encrypts` with no options
  prints the attribute alone.
- **A callback declared as an anonymous block was listed as a callback named
  `do`, and the two tools that list one did not agree.** The word the
  declaration line is composed from was reused wherever the tools print a comma
  list of callback target names, so `after_create do ... end` read as a method
  called `do` in the callbacks listing, in the model details and in the feature
  analysis. A block is listed by the payload's own `[inline_block]` marker now,
  the same marker in all three. The concern declaration lines still read
  `after_create do`, because that is what the file says, and `generate_test`
  names one "runs its inline block" rather than writing the marker into an
  example name.
- **One commit event's two spellings were printed apart, with the second below
  `after_rollback`.** `after_create_commit :x` and `after_commit :y, on:
  :create` run at the same point, and the gem keeps each declaration as the
  file wrote it, but the synthesized key was missing from the execution order
  so it sorted to the end. A `Status` model printed the second half of three
  events after the rollback callbacks.
- **Callbacks were named after the wrong thing, and `around` callbacks
  disappeared.** The concern section re-parsed the file with a line regex
  whose colon was optional, so `after_create do` printed as `after_create :do`
  and `around_create Some::CallbackObject` as `around_create :Some`. The
  listener kept only symbol arguments, so a callback whose target is a class
  object was dropped in both tiers. Callbacks now print the declared macro, a
  lambda reports as a block, and `after_touch`, `after_initialize` and
  `after_find` join the execution order. Both tiers read the declarations off
  the model's own source, so the booted answer keys `after_create_commit` the
  way the static one does and keeps a `before_save do ... end`: Rails' event
  chains carry the framework's own registrations and hold no block callbacks,
  so they are not read.
- **`rails_get_concern` listed only thirteen callback macros.** Its parser
  named the macros it knew, so `after_commit`, `after_rollback`,
  `after_touch`, `after_initialize`, `after_find` and the `*_commit` family
  were filed under the concern's Macros section and dropped from its Callbacks
  section. It walks the source with the same listener the model and callback
  tools use, and renders each declaration through the one helper they share.
- **The static tier answered `0 assoc` for a model whose associations all live
  in concerns.** It walked the model file alone, so one `Account` model
  reported no associations where 68 are declared across the 21 concerns it
  includes, and nothing marked the gap. Both tiers now walk the included
  concern files with the same listeners and merge what they declare, tagged
  with the concern that declared it, following a concern that includes another
  and deduping on the model's own declaration. A concern whose file cannot be
  found is named under Concerns as not read, and `find_file` prefers the
  owner's concerns directory and walks the enclosing namespaces outward so a
  namespace-relative `include` resolves the way Ruby resolves it. The "From
  Concerns" section of `rails_get_callbacks` attributes each callback to the
  concern that declared it, with the options it was written with, and at
  `detail: "full"` the body is printed once, in the ordered list, read from
  the concern file. On the booted tier an unread concern is marked for the
  keys it costs (scopes, callbacks and macros), since reflection already
  answered the rest. A concern shared by many models is walked once per run.
- **An STI child that declared nothing answered "0 assoc, 0 val" in the static
  tier.** The static model walk followed the superclass chain for the table
  but not for the macros, so a child class inherited its base's table and none
  of its associations, validations, scopes, callbacks or macros, and the
  schema heading named it with zero counts beside its base. It now merges each
  STI base's declarations the way it merges a concern's, the nearer
  declaration winning over the further one.
- **An STI child's booted answer dropped every declaration its base made.**
  The static tier merged an STI base's scopes, callbacks and attribute macros
  into the child while the booted tier read the child's own file alone, so a
  child that declared nothing answered no scopes and no callbacks under
  `[VERIFIED]` while the static tier named them, and the running child carries
  both. Reflection inherits associations, validations and enums only, so the
  booted tier walks the base chain the way it walks the concerns and
  overwrites those three from reflection afterwards. The base source is read
  through the run's cache, so a base with many children is walked once.
- **One unreadable STI base wiped out its children's whole entries.** The
  booted walk read the base file with no size check and no rescue, so an
  oversize or unreadable base collapsed the child to a single error line,
  losing its table name, associations, validations, enums, callbacks, scopes
  and methods. A base the walk cannot read now costs that base's own
  declarations, and its name goes into the unread list.
- **An STI base whose file could not be read was reported as an unread
  concern.** Both tiers put it in the list the concern walk fills, and that
  list is only printed inside the Concerns section, so a child with no
  concerns said nothing about the base at all and a child with one called the
  base a concern. An unreadable base comes back under its own key now and is
  named under the table line.
- **An association written `dependent: nil` was lifted onto the record as an
  empty string.** The static tier kept the key on presence alone, so
  `generate_test` wrote `it { is_expected.to have_many(:replies).dependent(:)
  }` into the file the tool tells you to paste, and that line does not parse;
  the model details printed a blank `dependent:` for the same row. One app
  declares it nineteen times. A nil value is dropped now, the way the booted
  tier already dropped it, and `optional: false` and `polymorphic: false` keep
  their keys.
- **A model whose own file could not be read lost its whole entry.** The
  constants walk parsed the model file a second time with no size check, so an
  unreadable or oversize file raised past the source walk and the entry became
  one error line. Both reads ask the same question about what the introspector
  will open, and a file declined once is not opened again.
- **A booted model was read out of whichever file Ruby happened to record the
  constant in.** Letting a gem's model keep the gem's own path also believed a
  location that is neither the app nor a gem: where Zeitwerk sets the constant
  rather than letting the file define it, Ruby records Zeitwerk's own
  `cref.rb`, and the walk read that. This repository's own dummy model
  answered no callbacks, no scopes and no enums, reported Zeitwerk's internal
  module as an unread concern, and wrote a path into a gem as the model's
  file. A location inside the app is the model's own file; one outside it is
  believed only when the app has no file of its own, which is what a gem's
  model looks like.
- **A model or controller the walk could not read was written into the
  generated files as an entry with nothing in it.** The Claude rules said "0
  assocs, 0 validations", the Cursor and Copilot rules said "(0 actions)", the
  four root files printed a bare name, and the markdown format dropped the
  entry under a heading that still counted it, while the tool answering the
  same question already said the file could not be read. Every listing names
  the entry with its reason now, the count still includes it because the app
  has it, and the wording lives once so the generated files and the tool
  listings give the same answer.
- **An unreadable model file took its STI children down with it, in silence.**
  The file was dropped from the walk, so its children lost the only route they
  had to `ApplicationRecord`, and an app whose models all descend from one
  such base answered that it had no models at all. The file stays in the walk
  with the reason it could not be read, the children resolve their base and
  its table again, and the listing prints the entry with an `[UNAVAILABLE]`
  marker.
- **A static model entry said [STATIC] while the records inside it said
  [VERIFIED].** Associations, validations, scopes and methods carried the
  source listener's own mark, so `get_model_details` printed a scope as
  verified directly under a static header and every association row written
  into `.ai-context.json` carried the same contradiction to whatever reads
  that file. Every record in a static entry carries the
  entry's mark now. A scope whose body the parser could not resolve keeps its
  lower [INFERRED]. A hydrated Schema Hints block follows the same rule: it
  headed a static model [VERIFIED] because it keyed the tag on whether a
  schema table was found, so on one static run `controllers` and
  `model_details` headed the same model differently.
- **`dependency_graph --show-sti` was a silent no-op without a booted app.**
  The static model walk resolves the inheritance chain to share an STI base's
  table and macros, and never reported it, so the flag added a section booted
  and changed nothing static. Static model entries carry the same `sti` hash
  the booted tier reports.
- **A second `validates` on the same attribute and kind was dropped.**
  `rails_get_model_details` collapsed validations on kind and attribute alone,
  so a model that validates one attribute twice under different conditions
  lost the second rule; one `Account` model lost its local-username length
  limit and its `uri` exclusion. The options are part of the key now, and only
  a byte-identical repeat is collapsed.
- **`rails_get_model_details` printed `validates` as the kind of a
  validation.** A rule written `validates :followers_url, absence: true` names
  its kind in the option, and the reader saw the macro name instead;
  `validates :uri, absence: true, exclusion: { in: [''] }` lost its absence
  rule into the exclusion row. The kind list was a closed allow-list with no
  `absence` in it. Rails treats every key that is not `if`, `unless`, `on`,
  `allow_nil`, `allow_blank`, `strict` or `message` as naming a validator, so
  the walk does too, which also gives an app's own validator its real name.
- **Rails' anonymous join class for a `has_and_belongs_to_many` was reported
  as one of the app's models.** Rails names it through a singleton `name=`, so
  it answered `HABTM_Tags` while living at `Account::HABTM_Tags`, and the
  booted walk kept it: an invented `app/models/habtm_tags.rb`, a `belongs_to`
  to a class named nowhere, and a `[VERIFIED]` block for a model that does not
  exist. Two owners of the same association name also collapsed onto one
  entry. A class whose name is not the constant it lives at is no longer a
  model, so one app's model count drops from 117 to 114.
- **A gem's model was written into `.ai-context.json` with an app path that
  does not exist.** Doorkeeper's three models were recorded at
  `app/models/doorkeeper/access_grant.rb` and friends, the invented path the
  containment check exists to prevent. The gem's own path is carried now, with
  the install prefix dropped, so the entry reads
  `doorkeeper-5.8.2/app/models/doorkeeper/access_grant.rb`; a class Ruby knows
  no source for carries no file at all.
- **A gem-owned model's file could not be told from an app file.** It was
  written as a gem-relative path into a field every other model fills
  app-relative, and resolved against the app root it names a file that is not
  there. A gem path in that field carries a `gem:` prefix now.
- **A model file the app cannot load was answered as no such model, with its
  table listed as orphaned.** Zeitwerk never loads a file with a syntax error,
  so reflection never saw the class and the booted walk dropped it. The name
  is kept now, with the load error and with the table the static walk reads
  off the same file.
- **The static tier derived every table from the file name alone.** An
  explicit `self.table_name =`, a `table_name_prefix` declared by the
  enclosing module and an STI child's parent table were all ignored, so an
  `Admin::ActionLog` answered `action_logs` and rendered no columns, and
  `admin_action_logs` had no model in the schema listing. `TableName` reads
  those declarations out of source and the model walk composes them in Rails'
  own order. The readers that turned a model name into a table go through the
  same module now, so `rails_get_schema(table: "Admin::ActionLog")` finds the
  table and `rails_migration_advisor` stops rejecting `admin/action_logs` as
  an invalid name.
- **`remove_column` advice could name an STI child's file.** The
  `ignored_columns` step took the first model recorded against the table, and
  every class in an STI family records the same one, so `AdminUser` could win
  over `User`. The conventional name wins when it is one of the owners.
- **A model nested inside a module body lost its explicit `self.table_name` in
  the performance check.** The declaration was looked up under the bare class
  name while the file writes a qualified one, so the N+1 and counter-cache
  checks read the wrong table or skipped the model. The declared constant is
  resolved first, the way the model walk names a file.
- **A model written inside a `module` body was named by its bare class name in
  the performance report.** The counter_cache and eager-load sections printed
  `ActionLog` for a model the app calls `Admin::ActionLog`, so filtering
  `performance_check` by the real constant answered "no issues" for a row the
  same report had just listed. Every row carries the qualified declared name,
  and the places that need a bare word (the `belongs_to` symbol in the
  suggestion, the sibling model lookup and the controller scan) demodulize it.
- **The counter-cache suggestion named a class a namespaced app cannot
  resolve.** The row's model key carried the qualified constant while the
  suggestion guessed a bare name off the association, so the two halves of one
  row disagreed. It names the model the introspector already resolved, and
  falls back to the guess only when nothing in the app answered.
- **An n+1 row named the wrong model when two models shared one short name.**
  The lookup keyed models on the name without its namespace, one entry per
  key, so an app with both `Billing::Invoice` and `Legacy::Invoice` kept only
  the one written last and pinned every bare `Invoice` row to it. The key is
  still the bare word, since that is what a controller writes, but the lookup
  holds every model of that name and the controller file's own lexical scopes
  choose among them, outermost last. A name no scope resolves is left out
  rather than guessed.
- **A counter_cache suggestion named a model that does not exist.** The row
  derived the far side of a `has_many` from the association name, so `has_many
  :remarks, class_name: "Comment"` sent the reader to a `Remark`, and a `Poll`
  named `Vote` and `Voter` for `PollVote`. It reads the association's own
  `class_name` now, drops the row when no model in the app answers it, skips a
  `has_many ... through:` because there is no `belongs_to` on the far side to
  carry the counter, and names a polymorphic inverse by the association's
  `:as` option.
- **Two n+1 findings on one association printed as one line twice.** The
  controller and the action appeared only at full detail, so the default
  listing showed identical rows and the section count did not reconcile with
  what a reader could see. Every row carries its call site now.
- **"Orphaned tables" named tables that have a model.** On one app the warning
  listed seven tables of which one was real: four belong to Doorkeeper and
  PgHero, whose models live in the gem, and two are `has_and_belongs_to_many`
  join tables Rails builds no model for by design. Join tables are recognised
  from the association records and left out, and the line claims only what it
  can prove, that no model file in this app declares the table.
- **Routing concerns dropped their routes, and `with_options` and `module:`
  named controllers that do not exist.** A `concern :x do ... end` body was
  stored nowhere, so the controllers declared only inside it had no static
  routes and no marker either. The body is kept now and re-walked at each
  `concerns:` site with the scope as it stands there, the way Rails re-runs it
  on the mapper. `with_options` is an OptionMerger, not a routing method, so
  it became a frame of default options that every call inside merges under its
  own - which is what stops six account routes being filed under a controller
  named `@:username`, and stops `with_options only: [:index]` expanding a
  resource into all eight RESTful rows. Those defaults reach a `namespace` or
  `scope` inside the block too, where a `module:` or `as:` from them replaces
  the block's own name, as `defaults.merge!(options)` does in the mapper.
  `module:` on a resource moves the controller and never the path, so
  `admin/distributions` is `admin/announcements/distributions` and
  `admin/terms_of_service/distributions` again. `as:` and `param:` on a
  resource are read too, so the new rows carry the helper name and the member
  segment the app actually has (`/users/:account_username`, not
  `/users/:account_id`). On one app the static total falls, 658 routes to 657
  and 22 undisclosed dynamic constructs to 21, as real rows replace the
  fabricated ones.
- **A collection route helper was named after the resource pluralized.**
  `resources :following` named the index route `followings` and `resources
  :photos, as: :image` named it `images`, neither of which any app defines.
  Rails builds the collection name from the `as:` value, or the resource name,
  exactly as written, and appends `_index` when that name is already singular.
  The static walker does the same now, so `resources :following` reports
  `following_index`. A collection block under a singular `resource` stays
  singular.
- **`controllers` with `detail:"full"` crashed on an app whose controller had
  two strong-params methods under a parent other than
  `ApplicationController`.** The grouping fingerprint sorted the hashes the
  introspector records for each params method, which raised `ArgumentError:
  comparison of Hash with Hash failed`. `SectionFacts` now holds one reader
  for those method names and one for rescue handlers, and the four sites that
  rendered them call it. A `rescue_from` reads as `ActiveRecord::RecordInvalid
  -> not_found` instead of a hash dump, in the listing and the
  single-controller answer.
- **A controller that inherits its actions listed none in the static tier.** A
  subclass with an empty body, or one defining only private helpers, reported
  no actions at all, so `action:` answered "not found" for an action its
  parent defines and the routes reach. Both tiers now fill an empty action
  list from the nearest app ancestor the listing already holds, walked by the
  parent name each entry carries. The walk stops at the app base, so a base
  class's shared helpers still do not read as actions. A parent spelled
  relatively inside a `module` body (`class ProfileController <
  BaseController` under `module Settings`) is resolved from the enclosing
  namespace outward, the way Ruby resolves it.
- **A controller with no public actions had no actions line at all in the full
  listing or the single-controller answer.** A reader could not tell a class
  that defines no action of its own from one the walk did not look at. Both
  say `(no public actions)` now, the phrase the standard listing already used.
  A controller the walk could not read keeps its one "could not be read" line
  and does not gain a second.
- **A bare parent class bound to a top-level class before the enclosing
  namespace.** A controller written as `module Settings; class
  ProfileController < BaseController` was keyed to a top-level
  `BaseController` when one existed, where Ruby resolves
  `Settings::BaseController`, so the inherited actions and the whole inherited
  filter chain came from the wrong ancestor. The lookup tries the enclosing
  namespaces innermost first and falls back to the bare name last, the order
  concern lookup already used. A parent already spelled with a namespace is
  still taken as written.
- **A controller with no public actions rendered as a name and a trailing
  dash.** The listing and `analyze_feature` now say `(no public actions)`; on
  one app that covers six base controllers.
- **A controller file the walk could not read was listed as a controller with
  no actions.** The listings rendered an entry carrying an error as `(no
  public actions)`, and the summary listing as `0 actions`, while asking for
  that one controller answered that it could not be read. Every listing states
  the error now, from the one phrase the serializers share.
- **A compressed controller group was headed by a namespace no controller is
  in.** `rails_get_controllers(detail: "full")` built the heading from the
  first segment of the first member's name, so five top-level controllers were
  filed under `CustomCssController::*` and `OAuth::UserinfoController` under
  `Api::*`; 38 of one app's 309 controllers appeared only inside such a
  heading and their real constant was nowhere in the answer. The heading now
  names the longest namespace every member shares, or just the count when they
  share none, and the group lists every member by its full constant.
- **`excluded_filters` was honoured only where reflection ran.** The key was
  read in one place, inside the reflection branch, so a `--no-boot` run and
  any booted controller reflection did not load kept listing the names an app
  had asked to hide. The source parser applies it too. A filter the controller
  explicitly skips is still shown as a struck-through `~~name~~ _(skipped)_`
  line, which is a fact about the class rather than a filter that runs.
- **A skipped filter was listed as one the action runs.** The static walk
  folded `skip_before_action` into a plain `before` kind, so `tool controllers
  detail=full` printed "before authenticate_user!" for a controller whose file
  skips it, while the booted tier struck the same filter through. The record
  now carries the skip, one renderer draws the listing for the tool and the
  generated markdown, and an ancestor's own skip no longer reaches a child as
  an inherited filter - one app's Api::V1 controllers listed
  `require_functional!` that way. A skip that names `only:` or `except:`
  covers those actions only, so an action the skip does not name still lists
  the filter it runs. A skip naming actions also keeps the filter in every
  answer that covers the whole controller, saying where it is lost (`skipped
  on: index`, `skipped except: show`), where it used to strike the filter
  through as if it never ran.
- **A per-action filter chain dropped a filter whose only evidence was a skip
  constrained to other actions.** The whole-controller answer kept it and
  named the actions it loses, so one tool contradicted itself on one tier: an
  `Auth::RegistrationsController` said `check_self_destruct! (skipped on:
  edit, update)` for the class and said nothing at all for `new`. A skip whose
  `only:`/`except:` leaves the queried action alone now reads as evidence the
  filter runs there, with no skipped tail on the row. A real `if:`/`unless:`
  on the same name, on the class or on an ancestor, still wins.
- **A skip of an inherited filter inverted the per-action answer.** The booted
  payload read a `skip_before_action :authenticate!, only: [ :index ]` as a
  constraint on the filter itself, so `authenticate!` was named on the one
  action where it does not run and dropped from the two where it does. A skip
  now only takes filters out, and the class's own body reaches the payload:
  the skips it declares, and which of the reflected names it declares itself.
- **A class that skips a filter still handed it to its children.** The class's
  own skips joined the dropped set after its own filters had been collected,
  so the skip applied to classes above it and not to itself or its children.
  In a booted run its own list is the whole chain, so it contributed the very
  filter it took out. Every class's skips now apply to its own list first,
  minus whatever the same body re-declares after the skip.
- **The static filter chain vanished when the parent was spelled relatively.**
  `class ReportsController < BaseController` inside `module Admin` carries the
  parent as written, and the chain walk looked that up verbatim and stopped on
  the first hop, so a controller lost every inherited filter. A bare parent
  name now resolves against the enclosing namespace, the way inherited actions
  already do.
- **The routes listing named filters the controller skips.** The
  per-controller hint read the payload directly instead of the filter chain,
  so it printed a skipped filter next to a detail view calling the same filter
  skipped, and it cut the list at three with nothing said. It now reads the
  chain and says how many it did not show.
- **A filter was attributed to a class that only inherits it.** In a booted
  run every ancestor carries every inherited name, so `from:` named the
  nearest class holding the filter rather than the one that declared it. It
  now names the first ancestor whose own body declared it.
  `ApplicationController` is not in the listing, so a filter it declares still
  cannot be attributed to it; docs/COMPATIBILITY.md states that.
- **`rails_get_controllers` gave two answers to one question about the same
  controller.** `skip_before_action :require_functional!, unless:
  :limited_federation_mode?` was read as an unconditional skip, so the
  single-controller answer struck the filter through while the grouped listing
  said it runs. A skip carrying `if:` or `unless:` takes the filter out on
  some requests and leaves it on others, so it no longer removes the filter
  from the chain: the filter keeps its place and the line names the condition,
  the way an active filter's `only:`/`except:` tail is rendered, with a lambda
  spelled `[INFERRED]`. The condition is carried down from the ancestor that
  declared the skip. The listings, the routes hint, `rails_analyze_feature`
  and the generated context files resolve their filter line through the same
  reader the single-controller answer uses. The controller walk was also
  missing `skip_around_action` from its macro list, so a conditional skip on
  an around filter had no record at all.
- **The full controller listing grouped unrelated controllers by the parent's
  source spelling.** The static walk stores a superclass as written, so two
  namespaces that each define a `BaseController` looked identical to the group
  key while the rendered chain resolved it. On one app,
  `Admin::DashboardController` and seven `Settings::Exports` controllers
  shared one group headed by a constant the app does not define, and the seven
  were given a filter chain that is not theirs. The key and the `Inherits:`
  line resolve the parent the way the chain walk does. A skip's constraints
  also join the group fingerprint, so a conditional skip no longer matches an
  outright one.
- **The full controller listing copied the whole introspection payload once
  per controller.** Resolving a parent reached for the shared cache inside the
  loop, and every read of that cache deep-copies the entire context under a
  mutex. On an app with 309 controllers the `--detail full` listing made 608
  copies and spent 8.2 of its 8.6 seconds in them. The listing reads the
  payload once and passes it down. Rendered output is unchanged and the run
  takes 4.3 seconds.
- **`rails_get_schema` and `rails_get_routes` copied the whole payload once
  per row.** Every read of the shared cache deep-copies the introspection
  payload under a mutex, and both listings read it inside their loop, over
  tables and over controller headings. One app's 116 tables cost 350 copies
  and 7.5 of an 8.1 second run; its 657 static routes cost 297 copies and 6.0
  of 6.4 seconds. Both read the payload once and pass it down now, and the
  runs take 5.5 and 4.3 seconds with the rendered output unchanged.
- **The same copy-per-row shape was in `rails_get_callbacks` and a
  `rails_search_code` trace.** The full callback listing resolved the model
  file through the shared cache once per callback of every model, 152 copies
  on one app, and a trace read it once per controller file among the call
  sites, 70 for `current_user`. Each reads once for the whole listing now, and
  a single-controller `rails_get_controllers` request went from five reads to
  one.
- **The single-controller answer named a different parent than the listing did
  for the same controller.** It printed the superclass as the source spells it
  while the listing resolved it, so `Settings::Exports::BookmarksController`
  was headed `Parent: BaseController` above a filter chain attributed to
  `Settings::BaseController`. Both read the parent through one resolver now. A
  parent nothing in the payload resolves, a framework or gem base, keeps the
  spelling the source uses.
- **A conditional skip could invent a filter for an action the real
  declaration never covers.** A name the chain walk had seen and then excluded
  for that action was reported as one that runs, with no ancestor named. The
  walk hands back every name the chain declares, its own included, and only a
  skip of a name nothing in the payload declares is still reported, which is
  the concern case it exists for.
- **A filter the class declares itself was reported last, and only when the
  body also carried a skip.** The reported chain was rebuilt whenever the body
  skipped anything, which put every own filter behind every inherited one, so
  a `prepend_before_action` came out at the end and the routes hint's first
  three cut it. The chain keeps its run order whether or not a skip is
  present.
- **Static `get_api` named serializers by camelizing the file path, so an app
  acronym came out miscased.** `ActivityPub::AcceptFollowSerializer` was
  reported as `Activitypub::AcceptFollowSerializer` and
  `REST::AccountSerializer` as `Rest::AccountSerializer`; 137 of one app's 144
  names were wrong. `camelize` reads the global inflector, and the static tier
  never loads the app's `acronym` registrations. The list now comes from
  `SourceScan.classes`, which reads the class each file declares, so it needs
  no inflector, covers packs and in-repo engines, and stops walking
  `app/serializers/concerns` (that app goes from 144 names to 143).
  `MarkdownSerializer#api` writes this list into the generated context file,
  so the wrong names were committed into apps' context, not only printed. The
  jbuilder count in the same method now goes through `PathResolver.view_dirs`
  and sees pack and engine templates. A file under `app/serializers` that
  declares no class (a module, or a file that does not parse) is still listed,
  under its path name.
- **Two serializer files resolving to one constant were listed twice.** The
  listing deduped nothing, so a pack and an app file declaring the same class
  both appeared.
- **Generated migrations were stamped with the gem's Rails version, not the
  app's.** `rails_migration_advisor` read `Rails.version` from its own
  process, so a standalone `--no-boot` run had no such constant and every
  migration came out as `ActiveRecord::Migration[7.1]`, while a run inside a
  bundle reported whichever Rails the gem had loaded. An app on 8.1.3.1 got
  7.1, and that bracket is not cosmetic: it selects a migration compatibility
  mode. The version now comes from the app's context, the same hash the tool
  already reads for the database adapter, so both tiers stamp the app's own
  major.minor. When neither the context nor a loaded Rails names a version,
  the tool stamps its supported floor and says so in a Note line above the
  code. That note states only what the tool observed, not a cause it never
  checked.
- **`migration_advisor` printed an empty "Affected Models" section for any
  model whose table is not the camelized form of its class.** The section
  camelized the table back into a model name, so `Admin::ActionLog`
  (`admin_action_logs`) and every `self.table_name` model came back with a
  bare heading while `get_schema` named the model for the same table in the
  same run. The models for a table are now looked up from the table each model
  records, associations are matched against those names, and the heading is
  left out when no model uses the table. `remove_column`'s `ignored_columns`
  step names the model's own file for the same reason.
- **`generate_test` and `get_test_info` wrote test data the app does not
  have.** A Devise app with no factory_bot got `let(:user) { create(:user) }`,
  a Devise app with no fixtures got `@user = users(:one)`, and the "follow
  this pattern for new tests" template handed out `create(:model_name)`
  regardless. All three now go through the same factory and fixture lookups
  the rest of the generator uses, and emit a TODO naming what is missing when
  there is nothing to build. Request specs also skip the `sign_in` block when
  the controller, or one of its parents, calls `doorkeeper_authorize!`,
  because `sign_in` cannot authenticate a token endpoint. The minitest
  generator asks the same question, so a token-authorized controller gets the
  bearer-token TODO there too instead of a fixture `sign_in`.
- **A generated request spec raised `UnknownAttributeError` before it could
  fail a validation.** `generate_test` built its placeholder record out of the
  controller's permitted params, so on an `Api::V1::AccountsController` eight
  of the nine keys handed to `Account.create!` were not columns. The record is
  built from the permitted names that are columns, a TODO names the ones left
  out, and the request params still carry every permitted name.
- **`rails_generate_test` rendered an empty `describe "associations" do end`
  in the static tier.** The rspec branch matched the macro against
  `"belongs_to"` and its siblings while the static walk reported it as a
  Symbol, so every row was dropped; the minitest branch interpolates, which is
  why the minitest fixture never saw it. The same mismatch silenced the
  validation matchers, the `fk:` and `[optional]` markers and the
  implicit-presence label in `rails_get_model_details`, and the eager-loading
  candidates in the performance check. Both listeners spell the macro and the
  validation kind the way the booted tier does, and a static association
  record carries `through`, `dependent`, `class_name`, `foreign_key`,
  `polymorphic` and `optional` where every renderer already looks for them.
- **`generate_test` wrote an empty `describe "associations"` block for a model
  whose associations are all `has_and_belongs_to_many`.** The rspec branch
  matched `belongs_to`, `has_many` and `has_one` only, so a habtm row was
  dropped from a mixed model and a habtm-only model got a block that reads
  "nothing to test here". The block opens on the rows it rendered, and habtm
  gets `have_and_belong_to_many`.
- **A generated test named the fixture file's shared-attribute anchor.**
  `users(:DEFAULTS)` names an anchor, not a record, and ActiveRecord drops
  both it and Rails' own `_fixture` key, so the call raises "No fixture
  named". The filter ran only when the cached context missed the table, so an
  app whose context carried `fixture_names`, which is every real app, still
  got the anchor written into a generated test and listed as a fixture by
  `get_test_info`. The rule is one predicate now, and the introspector, the
  cached lookup and the disk read all ask it.
- **The generated minitest scaffolding named test data the app does not own.**
  `get_test_info`'s template emitted `sign_in users(:one)` whenever it saw a
  `sign_in` anywhere in the app's tests, and a fixture call in an app with no
  fixtures at all. The users fixture now comes from the app's own fixture
  files, an app with no users fixture gets a TODO instead of a name, and an
  app with no fixtures gets `ModelName.new`.
- **`get_test_info` counted only the spec directories a hardcoded list
  named.** One app reported 675 of its 1090 spec files and 6 of its 22 spec
  directories; `spec/lib`, `spec/workers`, `spec/serializers` and nine others
  had no row at all. Categories are now read from whatever the app keeps under
  `spec/` and `test/`: one row per top-level directory holding test files, a
  row for files loose at the root, joined locations when a category lives
  under both, sorted by count. One "Test Files" section states each category
  once, with its count and the directories it lives in, and support Ruby that
  sits beside the specs is not counted. The walk runs once per introspection,
  and a directory it cannot read costs the categories rather than the whole
  test section. The separate "Test Counts by Category" section is gone: its
  numbers are the counts in that one section.
- **`search_code --exact-match` treated the pattern as a regex, so `def
  reblog?` also matched `def reblog`.** The pattern is now escaped and matched
  literally. Boundaries are added only on the side whose pattern edge is a
  word character, which also fixes `--exact-match` on `@user`, `match_type:
  "definition"` and `"class"` on predicate and bang names, trace mode listing
  `presave!` as a call site of `save!`, and method source lookup for `[]`,
  `foo=` and `<=>`. Against one app, `def reblog?` now reports the 3 lines
  ripgrep finds instead of 6.
- **`format: "json"` on `rails_get_schema` returned markdown.** The parameter
  is declared, schema-validated and accepted without a warning, but only a
  single table and `detail:"full"` ever produced JSON; every listing returned
  the same bytes as `format:"markdown"`, on the CLI and over MCP. All three
  detail levels return the paginated tables as JSON now. A JSON body also
  stopped carrying the markdown static-tier banner, which made it unparseable:
  the tier note rides inside the document under `_static_tier`, and the
  response cap drops whole elements instead of slicing the text.
- **A JSON request for a page past the end of the schema got prose back.** The
  empty-page return sat above the format guard on all three detail levels, so
  a caller parsing the answer got a sentence. An empty page is an empty tables
  object now.
- **`search_code` counted emitted lines as matches and printed the 200 cap as
  if it were the total.** The header now counts only match lines, so it no
  longer moves with `context_lines`, and it says `first 200 lines scanned`
  when the cap was reached instead of passing the cap off as a total. The page
  size is sized in matches, the pagination hint and the per-file group
  headings carry the same two facts, and trace mode marks a caller list that
  stopped at the cap. Against one app, `def reblog?` with `--context-lines 5`
  reports 3 matches rather than 30, and `def call` reports its 103 matches
  once the context lines no longer fill the cap. At the default two lines of
  context the same search reaches the cap at 40 and says so, which is the
  floor the cap can honestly claim rather than a total.
- **A ripgrep run that failed, or that recovered from an unreadable file,
  answered wrong.** The exit status of the `rg` run was discarded, so a run
  that failed outright looked the same as a run that matched nothing, and a
  run that hit one unreadable file (rg exits 2 and still prints every match it
  found) threw the matches away and reran the search in Ruby without context
  rows. A failed run that left no output, which is what an rg too old for
  `--field-match-separator` produces, now falls through to the Ruby backend; a
  recovered run keeps its matches and the answer says some files could not be
  read. A cut row list is marked `200+` as a floor, a trace prints one
  truncation note, and a page that lands wholly inside one match's context
  answers as an empty page instead of printing rows under "showing 0".
- **The search header blamed unreadable files for any recovered error.** A
  regexp timeout is not a file it could not read. It says the search hit an
  error and may have skipped files.
- **An MCP call with a parameter the tool does not take answered with an
  `ArgumentError` and the gem's install path.** The key reached the tool as an
  unknown keyword, so the response carried the exception, a backtrace frame
  and an absolute path under the machine's `GEM_HOME`, where the CLI refuses
  the same mistake by naming the params the tool takes. The MCP path refuses
  it the same way now, both sides read the unknown keys off one derivation,
  and any frame a real failure names is spelled the way every other path this
  gem reports is.
- **A path refused on policy exited 0 everywhere except `validate`.** A
  traversal, a path outside the app or a sensitive file was refused in the
  text and reported as a successful call by `get_view`, `get_edit_context`,
  `get_concern`, `get_partial_interface`, `search_code` and `read_logs`, so a
  script could not tell a refusal from an answer. A policy refusal is an error
  result on every tool that takes a path now, `isError` over MCP and exit 1
  from the CLI, and a path that is simply not there stays an ordinary answer.
  `read_logs` reduced the name it was given to a basename, so it reported a
  refused path as a log file that is not there; it says which it did.
- **Static `get_i18n` reported the locale files as the app's available
  locales.** Rails builds `available_locales` from `config/locales` only while
  the app leaves the setting alone; once it assigns
  `config.i18n.available_locales`, that list is the answer. One app ships
  files for 106 locales and enables 97, so nine disabled locales were listed
  as available, seven got their own coverage row, and asking for one of them
  by name answered with a full locale report. The static answer now reads the
  assignment from `config/application.rb`, the environment file and the
  initializers, takes the last one Rails would apply, and falls back to the
  files for an app that never sets it or whose value is computed, saying so in
  the field name. Fallbacks left the static answer with it: `I18n.fallbacks`
  belongs to whichever process asks, and no app booted in this one. The
  generated context files carry the same qualifier, so CLAUDE.md and AGENTS.md
  no longer state the file list as the enabled one.
- **One i18n config walk was read in two orders.** The default locale kept the
  first assignment it found while the available locales kept the last, over
  the same files, so an initializer that overrode `config/application.rb`
  changed one section of the report and not the other. Rails hands
  `config.i18n` to I18n once, after every initializer has run, so both keep
  the last assignment. The walk also read every `config/environments` file; it
  reads the running environment's, and the others only when that one is
  absent.
- **The static tier reported a default locale and a locale list Rails does not
  use.** The walk kept the last assignment it found and treated
  `config.i18n.x` and a bare `I18n.x` as the same statement. Rails buffers
  `config.i18n` and applies it to I18n after every initializer has run, so an
  app that sets `config.i18n.default_locale` in `application.rb` and
  `I18n.default_locale` in an initializer was reported with the initializer's
  value. The buffered spelling wins now, and last-wins applies within a
  spelling.
- **With the running environment's file missing, the default locale was
  whichever environment sorted last.** Every `config/environments/*.rb` is
  read as a fallback, and last-wins over a sorted glob let `test.rb` beat
  `production.rb`. Those files are alternatives rather than a sequence, so
  they answer only when they agree.
- **`excluded_concerns` in `.rails-ai-context.yml` did nothing, and a mistyped
  key did nothing quietly.** The key was missing from the YAML allowlist, so a
  standalone user who set it kept the framework defaults and the concern
  stayed in `concern`, `active_support` and `model_details`. It is a YAML key
  now: strings are compiled to patterns once at load, and an invalid one warns
  against the file that named it instead of raising inside an introspector. A
  key the gem does not know warns on stderr naming the file, the key and the
  nearest known key, and the rest of the file still applies. A YAML list
  replaces the framework defaults rather than adding to them, which the
  Filtering table now says. The config loader and the installer's record also
  disagreed on what YAML classes to permit, so one hand-added `generated_at:`
  line voided every key in the file; both read one constant.
- **An unknown config key was answered with an unrelated one.** A three-letter
  key in `.rails-ai-context.yml` matched the first known key starting with it,
  so `max` was told to mean `max_file_size` and `out` to mean `output_dir`.
  The suggestion now also asks that the typed name cover at least half the key
  it matches, so a truncation like `output_di` still points at `output_dir`
  and a short prefix says nothing.
- **Four doc pages described a config precedence the gem stopped having in
  5.25.0.** `docs/STANDALONE.md`, `TROUBLESHOOTING.md`, `FAQ.md` and
  `GUIDE.md` all said the initializer outranks `.rails-ai-context.yml` and
  that the file is skipped whenever one runs, while `docs/CONFIGURATION.md`
  described the merge. The standalone page now says what is true there, that
  the YAML file is the only config source because the gem is not loaded while
  `config/initializers` runs, and the other three point at the page that
  states the merge; a spec pins each page against the loader. An app that
  calls `RailsAiContext.configure` without bundling the gem used to get a
  `NoMethodError` and a pointer to `doctor`, which died the same way; both
  boot-failure surfaces now name the cause and the two ways out, and `doctor`
  warns on an initializer with no guard at all, not only on the bare
  `defined?` form. The `rails ai:*` tasks relay the same hint; it lives on the
  boot result every surface already holds.
- **Doctor answered every introspector failure with the same stimulus
  sentence.** The fix line on the introspector health check was one fixed
  string with nothing interpolated, so an app whose database was unreachable
  was told to look for `app/javascript/controllers/`. The check now quotes the
  first line of each failing introspector's own error, up to three of them
  plus a count of the rest, and keeps the message line to introspector names.
  A raised error's text no longer gets truncated into that name list.
- **One broken app file could kill the whole doctor report.** The health check
  and `Doctor#run` rescued `StandardError` only, so a `LoadError` or
  `SyntaxError` raised while running an introspector or any other check ended
  the command with a backtrace and no diagnosis. Both now also catch
  `ScriptError`, the way `Introspector#call` already did: a broken file costs
  one check, not the report.
- **`doctor` printed two different view counts in one report.** `Views` counts
  every file under `app/views` and `View aggregation size` counts only the
  erb, haml and slim templates, and both said "view file". Each line says what
  it counted.
- **`rails 'ai:preset[bogus]'` printed the preset list and exited 0.** The
  rake task resolved and ran a preset in one branch, so a name no preset
  carries fell through to the same listing a bare invocation prints, and a
  script could not tell a typo from a successful run. An unknown name now goes
  to stderr as `Unknown preset: <what you typed>` with the list of valid ones
  beside it, and the task exits 1. A resolved preset whose run answers false
  exits 1 too, matching `rails-ai-context preset`. Bare `rails ai:preset`
  still lists on stdout and exits 0.
- **`rails-ai-context preset` with no name wrote its listing to stderr.**
  Redirecting it to a file left the file empty, while every other listing path
  in the gem uses stdout. A listing the user asked for now goes to stdout;
  stderr keeps the error framing and the listing that follows a rejected name.
- **A preset whose every tool raised exited 0.** `rails ai:preset` and
  `rails-ai-context preset` reported success on an empty run. A preset that
  produced no output now fails, and the outcome-to-exit-code rule lives in one
  place instead of once per surface.
- **A global option typed before the command name ran nothing and exited 0.**
  Thor read the leading switch as "no command given" and fell back to `help`,
  so `rails-ai-context --app-path /srv/app doctor` printed usage and exited 0
  having checked nothing, and a job wrapping it went green. The binary now
  moves every switch it declares behind the command name before dispatch.
  `--help`, `--version` and an unknown leading switch keep their own answers.
- **`watch --no-boot` died with an uninitialized-constant backtrace.**
  docs/CLI.md listed `watch` among the commands that take the flag, but the
  watcher defaulted to `Rails.application`, which the static tier does not
  have. It takes the same app object every other command uses there.
- **`watch` announced it was watching before it started.** The banner printed
  before the listener was wired up, so a run that then failed on a missing
  `listen` gem had already said it was watching. It prints after the listener
  is running.
- **`serve` announced a live-reload watcher that never started.** The banner
  and the watched directory list printed before the listener, so an app
  without the `listen` gem read both lines and then "Live reload unavailable".
  The watcher itself was fixed for this; this second copy, the one `serve`
  uses, was not. The banner prints after the listener is running.
- **An app that exits during boot answered nothing at all.** The binary set
  `RAILS_ENV` only when `--environment` was passed, so the documented default
  never reached apps that read the variable in `config/boot.rb`. Some apps
  abort there, and an abort during boot was the one failure mode the static
  tier did not cover, so the run ended with exit 1 and an empty stdout. The
  binary fills in `development` when nothing else set it, and an initializer's
  `exit` degrades to the static tier like every other boot failure. The rake
  tasks, which boot inside the app's own process, still stop with it.
- **The environment default lost an ambient `RACK_ENV`.** Filling in
  `development` whenever `RAILS_ENV` was unset skipped the second term of the
  chain Rails itself reads, so an app invoked with only `RACK_ENV` set booted
  in the wrong environment, and an empty `RAILS_ENV` was kept where Rails
  treats it as unset. The chain is `RAILS_ENV`, then `RACK_ENV`, then
  `development`, with an empty value read as no value.
- **A refusal on policy exited 0 in the SQL tool and 1 everywhere else.** A
  blocked SQL statement came back as ordinary text, so a script could not tell
  "no, that writes" from a result. It is an error result now. A file or a path
  that is simply not there is still an ordinary answer and still exits 0.
- **`search_code` said it could not find an absolute path instead of refusing
  it.** `--path /etc` was joined onto the app root, so it looked merely
  absent: the tool answered "Path not found" with the app's own top-level
  directories listed back, and exited 0. Nothing escaped the root, but the
  reason was wrong and it was the one refusal shape the other six path-taking
  tools already exit 1 on. It refuses an absolute path or a traversal before
  resolving, with the same message they use.
- **Three tools accepted no arguments and exited 0.** `context`,
  `generate_test` and `session_context` ask for "at least one of" several
  parameters, so the runner's required-parameter check never fired and their
  own guard answered with plain text. They exit 1 now, like the nine tools
  whose required parameter the schema names.
- **`context --format bogus` introspected the whole app before refusing.** The
  format is checked as soon as the command starts.
- **A value-taking flag given no value refused in broken English.** `--limit`
  with nothing after it said "takes a integer value". The article follows the
  type name now, for every type the schema can carry.
- **A tool failure's file and line could hide a real fault.** Resolving the
  app root to relativize the frame swallowed every error, so a bug in the
  resolver read as a missing app. Only a missing app or a missing root is
  absorbed now.
- **A fault resolving the app root escaped the tool safety net.** Turning a
  tool failure into an error result needs the app's root to shorten the
  backtrace frame, and that resolution ran inside the rescue that answers the
  failure, so anything it raised other than a missing constant left the net
  and reached the client as a bare internal error, which the module's own
  contract says must never happen. The frame comes back unshortened now and
  the client still gets the error result.
- **The frame in a failure answer named the machine it ran on when the root
  could not be resolved.** The backstop that keeps that fault inside the
  safety net handed the frame back untouched, so a failure carried an absolute
  install path where a healthy answer carries a gem-relative one. It strips
  the same prefix the no-app branch beside it already strips.
- **The release gate ran a smaller suite than CI.** The `search_code` count
  examples skip without ripgrep, and only the CI workflow installed it, so the
  workflow that publishes ran fewer examples than the one that guards a pull
  request. The release matrix installs it too, and a spec holds the two
  workflows to the same command.
- **Two documentation lines did not match what the code writes.** The `gem:`
  marker paragraph named the gem's install directory as the base its paths are
  relative to, where the path is relative to the directory gems are unpacked
  under and leads with the gem's own directory name. A filter example escaped
  backticks inside a code span, which markdown does not honour, so the span
  closed early; it is fenced the way the example three lines above it already
  was.
- **`docs/CLI.md` documented `tool models`, which is not a tool.** The command
  is `tool model_details`. The page also gained the `facts`, `preset` and
  `tree` sections it was missing, it now says which path refusals exit 1 and
  which absences exit 0, and it names `--app-path` and `--environment`, which
  were documented only in `--help` and decide which app and which database
  configuration get read.
- **A `path:` install printed a git error on every bundler command.** The
  gemspec built its file list with `git ls-files` and left git's stderr
  attached to the caller, so a vendored or `path:` Gemfile entry re-evaluating
  it made the host app print "fatal: not a git repository". The command runs
  with its stderr discarded. The packaged gem carries the same file list as
  before.
- **The trace's route hint never rendered, for any app.** The controller name
  it looked the routes up by was read from a capture group that
  `String#match?` does not set, so it was always nil. A trace over a
  controller call site names the routes that reach it again.
- **`ai:inspect` and the generated context files stated the route count
  differently.** The rake summary printed the raw total where `CLAUDE.md`
  prints the app share and names the rest as framework, so the same number
  read as two answers. Both surfaces use the same phrase now, off the same
  route population.
- **An `--app-path` that does not exist dumped nine frames.** `doctor`,
  `inspect` and `watch` let the `chdir` error escape. The directory is checked
  before the move, and those three print the one-line refusal the other
  commands already printed.
- **An initializer calling `abort` ended the run with no line from this gem.**
  On the rake path the exit still passes through with the app's own message and
  its status, and one stderr line now names this gem as the caller: `App called
  exit(N) during boot.` The binary prints no such line: there the exit is a boot
  failure like any other and the failure summary above the answer says so.
- **A value-taking flag with no value crashed inside the tool.** `tool schema
  --table` became the Boolean `true` and reached the tool as a type it never
  accepts, raising a `NoMethodError` that named an internal frame. It is
  refused by name now, read from the tool's own schema.
- **A bare word where a flag belongs was dropped without a word.** `tool
  schema posts`, a mistype of `--table posts`, returned the full schema
  listing as though nothing had been asked. It is refused, naming the flag it
  was probably meant for.
- **`--limit abc` became 0 and answered a different question.** A value an
  integer parameter cannot hold is warned about on stderr and the tool's own
  default applies, the way an out-of-enum value already behaved.
- **A missing required parameter printed an error and exited 0.** The wording
  is unchanged, but the call is marked failed so a script can act on it. A
  tool that answers with a listing when it has nothing to work on is giving
  guidance, not failing, and still exits 0.
- **A context file an app had nothing to put in was skipped without a word.**
  An app with no models, controllers or schema dump got 11 of the 20 files and
  nothing named the other 9, so a deliberate omission and a failed run looked
  the same. Every unwritten file now comes back with the reason it does not
  apply, on all four surfaces that print a generate result: the CLI and the
  watcher word it `Not applicable: <file> (no models)`, the rake task and the
  installer `➖  <file> (no models)`, off one table. Root files
  switched off with `generate_root_files = false`, and the OpenCode
  `AGENTS.md` files whose directory does not exist, are reported the same way
  instead of vanishing.
- **docs/GUIDE.md counted 29 generated files and listed 18.** The real maximum
  is 20. The per-tool tables were missing `.claude/rules/rails-components.md`
  and `.cursorrules`, and two section headers undercounted by one.
- **Dockerfile `ENV` written across continuation lines was read as nothing.**
  The scan matched one line at a time, so an instruction written as a bare
  `ENV \` followed by indented `KEY=value` lines declared no variables, and
  `ENV A=1 B=2` kept only the first name with the rest swallowed into its
  value. `env --detail full` now joins continuations into whole instructions
  and gives each assignment its own row. Against one app the Dockerfile
  section names all 13 `ENV` variables where it named none before.
- **The gems payload said the app had no Ruby version.** The lockfile reader
  required exactly three spaces before the `ruby` line of the `RUBY VERSION`
  section and current Bundler writes two, so `rails://gems` and
  `.ai-context.json` both carried `"ruby_version": null` on an app whose
  lockfile names one. The reader accepts any indent now, and falls back to a
  plain version literal in the Gemfile when the lockfile has no such section.
  A Gemfile requirement naming a range is left unanswered rather than reported
  as a version.
- **Onboard called the Ruby version declared when nothing declared it.** With
  no `RUBY VERSION` in the lockfile and no `ruby` line in the Gemfile, the
  version reported is the interpreter running the CLI. The static tier's stack
  sentence names no Ruby at all in that case.
- **The static tier stated the interpreter running the tool as the app's Ruby
  version.** An app that declares none, in its lockfile or its Gemfile, got a
  header reading `Rails [UNAVAILABLE: app not booted] | Ruby 3.4.9`: one
  sentence refusing one version and stating the other with confidence. Nine
  serializers, `.ai-context.json` and the `ai:inspect` summary all carried it.
  It answers `[UNAVAILABLE: app declares none]` now, the way the Rails version
  beside it already refuses, and `onboard`'s quick depth says the same as its
  standard depth rather than interpolating the value raw.
- **An app that declares a Ruby version and has no lockfile was reported as
  declaring none.** The reader skipped the Gemfile's `ruby` line whenever
  `Gemfile.lock` was absent, so adding an empty lockfile made the same line
  appear. Which gems resolved and which Ruby the app declares are two facts
  and the second does not wait on the first. The sentence that prints it was
  keyed on the gems section rather than on the value, which refuses for a
  second reason, and it reads the value now.
- **The onboarding brief dropped an app's whole Sidekiq layer without saying
  so.** On an app that runs its background work through workers in
  `app/workers`, the async section counted the mailers and said nothing else,
  so a reader was told an app with 118 workers has almost no async work. The
  section states the same limit the job listing states.
- **An app with no `Gemfile.lock` was reported as a failed introspection.**
  The gems tool answered "Gem introspection failed: No Gemfile.lock found"
  where the schema tool answers the same absence with an `[UNAVAILABLE: ...]`
  marker. A missing lockfile reads as unavailable in both. A lockfile that
  could not be read, or one with no `specs:` section, is still reported as a
  failure.
- **A dependency line was read as the app's Ruby version.** `ruby (>= 2.0)`,
  six spaces into the lockfile's dependency list, answered `(>=`. The
  version-shape guard the Gemfile path already had now covers the lockfile
  line too.
- **One run reported two different Ruby versions with nothing to separate
  them.** `.ai-context.json` named the interpreter that ran while the
  `rails://gems` resource named the lockfile's `RUBY VERSION`. The context's
  `ruby_version` falls back to the app's declared Ruby in the static tier, the
  way `rails_version` already does, and the gems section reports it as
  `declared_ruby_version`.
- **A `Gemfile.lock` that is not a lockfile read as an app with no gems.** No
  gem entries answered as an empty bundle, so every gem-dependent answer said
  the app does not use the gem. A file with no `specs:` section is unknown
  rather than empty, and the reason rides with it; an empty Gemfile still
  locks to a file with a `specs:` section, so no gems stays a real answer
  there.
- **A concern listing emptied by `excluded_concerns` blamed the app.** An app
  whose only concerns were hidden by the setting got the same sentence as an
  app with none. The listing now counts what it skipped and says how many
  concerns the setting hid.
- **A concern listing shortened by `excluded_concerns` said nothing about
  it.** The count was stated only when the exclusions emptied the listing, so
  a shorter answer had no reason beside it.
- **The concern listing called one exclusion two things.** It said "excluded
  by" in one line and "hidden by" seven lines above, for the same key. Both
  say "hidden by" now, the word the configuration docs use.
- **The view heading left layouts out of its numbers.** `232 templates, 117
  partials` never added up to the 359 files under `app/views`, because the 10
  files in `app/views/layouts` were counted nowhere and no section named them.
  An unfiltered listing carries a layout count and points at
  `controller:"layouts"`. The generated context file joined the layout records
  instead of their names and printed a Ruby hash into a file the app commits;
  it names the files now.
- **The views listing read off disk did not answer its own layouts pointer.**
  An app whose payload carries no view templates section printed the line that
  says layouts are listed by `controller:"layouts"`, and then answered that
  instruction with an empty listing. That path lists the layouts now, while a
  `path:` argument still wins over it and an app with no `app/views` still
  gets its API-only note first.
- **The views listing read off disk counted neither partials nor layouts.**
  The fallback listing, used when the payload carries no views section, headed
  itself with a number that did not reconcile with the files under `app/views`
  the way the payload listing's does.
- **Generated context files never said they were produced without booting.** A
  static run writes different numbers (111 models against 114 on one app, 657
  routes against 723) and nothing in CLAUDE.md, AGENTS.md, the rules files or
  `.ai-context.json` let a reader tell which they had. The context records the
  tier it was answered in, every generated file with a header carries one
  `[STATIC]` line under it, and the JSON carries a `tier` key. A booted run
  adds nothing, so an unmarked file is a booted one.
- **Only the overview file said it was generated without booting.** The
  `[STATIC]` notice reached each serializer's overview render alone, so
  `.claude/rules/rails-models.md` said 111 models and
  `.cursor/rules/rails-controllers.mdc` said 309 controllers where a booted
  run says 114 and 321, with nothing in either file naming the tier. Every
  generated file whose numbers come from the app now carries the notice under
  its heading. The MCP tool references list the gem's own tools in either
  tier, so they carry none.
- **The Copilot full-mode header carried two blank lines under the version
  block.** One now, the way the Claude, OpenCode and markdown headers already
  did.
- **The static notice merged into the version line in three of the rules
  files.** Markdown renders two lines with no blank between them as one
  paragraph, so the notice read as part of the generator credit. It goes
  through the same helper the other renders use and keeps its own blank lines.

- **A table prefix the model declares itself was ignored.** `full_table_name_prefix`
  reads the innermost namespace that declares one and falls back to the class,
  so `class Article < ApplicationRecord; def self.table_name_prefix = "blog_"`
  is `blog_articles` at runtime. The walk read the namespaces and stopped, so
  the static answer said `articles` where the booted one said `blog_articles`.
  The namespace still wins where both declare one, which is the order Rails
  resolves them in.
- **The same typo exited 1 from the binary and 3 from the rake task.**
  docs/CLI.md states one rule - a usage error exits 1 - and the binary has
  always kept it. `rails 'ai:tool[schema]' bogus=1` exited 3, and anything else
  that raised out of the task exited 2, both undocumented and unpinned. One
  status now, on both surfaces, with a spec on each.
- **An unreadable file under `app/models` was answered as a model with a
  table.** `app/models` holds POROs too - a form object, a service, a generated
  data class - and a file the walk cannot read might be one, so a derived
  `table_name` claimed more than the tier knows. The entry still names the file
  and why it is empty, and carries a table only where another model's
  inheritance says it is a base.
- **`onboard` wrote `[UNAVAILABLE: app not booted]` mid-sentence.** The Ruby
  half of the sentence had learned to drop its clause rather than print the
  marker; the Rails half was still interpolated raw, so an app whose lockfile
  names no rails wrote the marker into a file it commits. Both halves read
  through one rule now.
- **`polymorphic: false` was in the static answer and absent from the booted
  one.** One model read two ways carried two different key sets into
  `.ai-context.json`. The booted side reads the key the way it already reads
  `optional`.
- **A file declaring only a module was named by camelizing its path.** That is
  wrong for a module in exactly the way it is wrong for a class - an app
  inflection only changes case - so `app/serializers/activitypub/actor.rb` was
  listed under a constant the app does not have. The resolver tries the modules
  the file declares before falling back to the path.
- **A compressed controller group with no namespace was headed by a count.**
  Two such groups in one document carried the same heading and neither named
  anything; the heading names a member now.
- **Three documented claims the code does not keep.** `tree` prints commands
  and not their options, the `rails_search_code` parameter table omitted
  `limit` while the paragraph under it used the name, and the changelog said
  four surfaces print `Not applicable:` where two print the emoji form.

- **Five tools took a path from the caller and answered a refusal with exit 0.**
  `rails_get_test_info` said "the name was refused, it leaves the app root or
  names a sensitive file" and exited 0 as though it had looked; `rails_security_scan`
  filtered brakeman's warnings by an unvalidated path, so `files: ["/etc/passwd"]`
  printed "No security warnings found in /etc/passwd", an answer about a file it
  never opened; `rails_review_changes`, `rails_generate_test` and `rails_diagnose`
  took one the same way. All five refuse now, in the wording the other tools
  already use, through one helper on the base class. The contract's spec no
  longer trusts a hand-typed list either: it asks the tool registry which tools
  declare a path-shaped parameter and fails when one of them is not covered.
- **A model inherited nothing from an abstract base.** Rails runs what a
  superclass declares in every child, abstract or not; only the table stops at
  an abstract base, because a child of one has its own. The walk that merges
  declarations followed the table chain, so a per-connection base like
  `Analytics::Record` gave its children nothing, and the app's own
  `ApplicationRecord` was not walked at all. The booted tier listed the base's
  concerns off the ancestor chain while the static tier listed none, which is
  two answers to one question. Both tiers now walk every class the model
  inherits from, up to `ActiveRecord::Base`. On one app that is 111 of 111
  models naming `Remotable`, which `ApplicationRecord` includes, against 51
  before; the model count, the tables, the callbacks and the scopes are
  unchanged.
- **`excluded_models` removed a class from the walk, not just from the list.**
  The key hides an entry; it does not stop the class being the superclass its
  children inherit a table and declarations from. It is applied where the
  listing is built now, the way `excluded_concerns` is, and so is the app's own
  base. An unreadable base is a gap for its children either way, so they name it
  under `bases_unread` rather than losing its declarations silently.
- **A macro or a callback declared by both a base and its child was reported
  twice.** Associations, scopes and enums were deduped on merge and these two
  were not, so `encrypts :secret` on both sides answered `["secret", "secret"]`.
  Rails keeps one entry for a symbol callback declared twice and two validators
  for a validation declared twice, so the answer now says one and two. One
  source line read twice is a third case: a concern the model and one of its
  bases both include was walked once per class, and `included do` runs once, so
  its validation is reported once.
- **A concrete model named like a base was dropped from the static listing.**
  The rule was the name, and the fact is in the source: `abstract_class?` reads
  `primary_abstract_class` as well as the assignment, which is the form a
  generated `ApplicationRecord` uses, so the name rule is gone and a real model
  called `SecApplicationRecord` is listed again.
- **A filter a controller declares itself was reported as inherited.** The
  chain moved any filter whose name an ancestor also declares into `inherited`,
  which is right for the booted tier - its list carries names it only inherits -
  and wrong for the static one, whose list is the class's own body. Reaching
  `ApplicationController` made it visible on every controller in every app: a
  controller declaring `before_action :authenticate` beside a base that
  declares it too answered `own: []`. A record the body declared stays in
  `own`; only a record with no declaration of its own moves.
- **Two filters that share a name and differ in kind were one filter.** The
  chain keyed entries by name alone, so a base's `after_action :audit` vanished
  when a child declared `before_action :audit`, and the child's own
  declaration was credited to the base. Rails runs both; the chain keys on the
  kind and the name now.
- **`rails_diagnose` refused the whole diagnosis for a path it was only asked
  to quote.** `error:` is the question and `file:` points at code to show, so a
  refused path costs that section and not the answer. The refusal is still said
  out loud, inside the section it belongs to.
- **`rails_get_test_info` answered an absolute name at exit 0.** A model name is
  never a path, and the name was interpolated into `spec/models/<name>_spec.rb`,
  which cannot escape the root but answered "No test file found for
  /etc/passwd" where every other tool refuses.
- **`rails_security_scan` refused the leading slash it has always accepted.**
  `/app/models/user.rb` means "from the Rails root" there and the filter strips
  it; the new guard read it as absolute. It normalizes before guarding now.
- **The booted model listing invented a second model from a camelized path.**
  `app/models/activitypub/activity.rb` was offered as `Activitypub::Activity`,
  which constantizes to nothing, so an app that inflects a namespace got an
  extra entry saying its own file would not load. The listing names a file by
  what it declares, and reads it only where the camelized name is not already
  loaded.
- **`ApplicationController`'s filters reached the generated files and no tool.**
  The listing leaves that class out - it would sit in every row - and the chain
  walk looks each ancestor up in the listing, so the walk ended on the first
  hop for most of an app's controllers. One run said "Global before_actions:
  authenticate_user!, set_locale" in CLAUDE.md, off a regex read of the file,
  and rendered no Filters section at all for a controller that runs both. The
  walk reads that file too now, by the one name Rails fixes, and the overview
  line reads it through the same reader, so the two cannot disagree about one
  file. A parent the listing does not hold and the app has no file for still
  ends the walk.
- **A concern an STI base includes was credited but not named.** The child's
  record carries what the base's concerns declared, tagged `from_concern`, but
  its Concerns section was built from the child's own includes, so a child that
  includes nothing itself listed no concerns while its Callbacks section named
  one. The booted tier lists them, off the ancestor chain, so the two tiers
  answered differently too.
- **An inherited enum overwrote the model's own.** The merge appends the base's
  or the concern's declarations after the model's, and the Hash the consumers
  read is built by iterating that list, so the later entry won - always the
  inherited one. A `Car < Vehicle` that redeclares `status` reported Vehicle's
  mapping, and the values Car runs with appeared nowhere. Associations and
  scopes were already deduped first-wins; enums are now too, which is the rule
  Rails itself follows.
- **One unreadable concern file cost the whole models section.** The concern
  walk guarded a file it could not find and a file too big, and nothing else,
  so a file that stats but does not read raised out of the walk and the only
  rescue above it was the section's. Every model in a `--no-boot` answer came
  back as `error`, carrying the absolute machine path. A directory in place of
  the file does the same as root, where a permission bit does nothing. The
  walk reads through a guard now and the concern lands in the unread list, and
  the static tier answers `{ error: }` for one model and keeps the rest, which
  is what the booted tier already did.
- **A pack or engine model kept Zeitwerk's `cref.rb` as its file.** The
  fallback that keeps a model off the autoload registration site knew
  `app/models` alone, so the same model one directory over answered
  `file: "gem:zeitwerk-2.8.3/lib/zeitwerk/cref.rb"`, no callbacks, no methods,
  and `Zeitwerk::RealModName` as a concern it could not read. It walks every
  model directory now: packs, in-repo engines and the configured extra paths.
- **A concern hidden by `excluded_concerns` took its declarations with it,
  silently.** Both tiers merge what an included concern declares, and the key
  that hides the name also stops the walk reading the file, so the model lost
  that concern's associations, scopes, callbacks and macros with nothing on
  the record saying so. Model output says how many concerns went, in the
  wording the concern listing already uses, and counts only a concern the walk
  would have read. The count and not the names: naming them would undo the
  hiding.
- **The boot exit notice read as the run stopping, on the path where it does
  not.** An app whose `config/environment.rb` calls `abort` printed "App
  exited during boot", then "Serving static analysis", then a full answer at
  exit 0. The notice belongs to the caller that lets the exit stand, which is
  the rake tasks; the binary turns the exit into a boot failure and prints
  that, so it asks for no notice. Both surfaces spell the fact the same way:
  "App called exit(N) during boot."

### Changed

- **What the callback list covers is now stated.** `rails_get_callbacks` said
  "execution order" without saying that the list is what the model file and
  its concerns declare, so a callback a gem registers on `include` read as
  absent rather than out of scope. The description, the rendered headings,
  docs/TOOLS.md and docs/GUIDE.md now say "grouped by type, in Rails event
  order", and docs/COMPATIBILITY.md names the limit: order within a type is
  declaration order, order across types is Rails' event order.
- **The `rails://gems` payload renames `ruby_version` to
  `declared_ruby_version`.** A client reading the old key off that resource
  gets nothing back. The two keys were the same word for two different facts,
  the interpreter that is running and the version the lockfile declares, and
  the context's own `ruby_version` is the first of those.

## [5.25.0] - 2026-09-03

### Added

- **`sprockets-rails`, `sprockets`, `sorcery` and `clearance` join the notable
  gem table**, so `rails_get_gems` lists them and the `rails_get_config` assets
  and auth lines name them from the lockfile rather than from a loaded
  constant.

### Fixed

Defects found by a second survey round over the whole surface, and the
duplicated mechanisms behind them.

- **`max_view_total_size` and `max_view_file_size` said they capped view
  reads.** Only `doctor` reads either one, as the threshold for its view-size
  warning; the config comments and the docs rows now say that.
- **`excluded_concerns` hid a concern from a model's list but not from the
  catalogue.** `rails_get_concern` and the `rails_get_active_support` concern
  registry still listed and counted a concern the key names; all three now
  apply the same predicate.
- **An in-Gemfile app's `.rails-ai-context.yml` was inert.** The generated
  initializer holds a `configure` block, and the YAML was skipped whenever one
  had run, so a booted command took the defaults while `--no-boot` read the
  file and the two disagreed (45 tools against 43 with `skip_tools` set).
  Precedence is a merge: the file is applied once, before
  `config/initializers`, so an initializer may assign a key or edit it in
  place and both survive; a later call from the standalone binary or the
  CLI's boot path is a no-op. A block wins the keys it assigns wherever it
  lives, so one in `config/application.rb` or an environment file, which runs
  before the load, keeps them too.
- **The static tier named the app after its directory.** `onboard` and every
  generated context file were headed "social" for an app that declares `module
  Social`. The name now comes from the module enclosing `class Application <
  Rails::Application` in `config/application.rb`, and falls back to the
  directory only when that file names nothing.
- **The static tier counted every class under `app/models` as a model.**
  Namespace modules, form objects, filters and plain service classes were
  listed and rendered as models of a table (one app answered 195 models
  against 117 booted). A static model is now a class whose superclass chain
  reaches `ApplicationRecord`, a namespaced `*ApplicationRecord` or
  `ActiveRecord::Base`, STI subclasses included.
- **An unreadable `.rails-ai-context.yml` aborted the boot.** A directory or a
  file the process cannot read at that path raised out of the engine
  initializer; it now warns and keeps the defaults, the way broken YAML does.
- **A model under a per-connection abstract base was missing from the static
  list.** The multi-database shape - `class AnimalsRecord < ApplicationRecord;
  self.abstract_class = true` in its own file, then `class Dog <
  AnimalsRecord` - dropped every model on that connection from the static
  list, the count and the schema listing. An abstract base is still walked so
  chains resolve through it; it is left out of the result, as before.
- **`rails_get_api` stated a filesystem finding for a section nobody had
  read.** In the static tier the whole section but the mode was declared
  unavailable, and nothing read that declaration, so an app with
  `app/controllers/api/v1/` was told "not detected (no app/controllers/api/v*
  directories)". Every detection in that section is a file read, so the
  static tier now answers all of them, and a key a section does name as
  unanswered renders as `[UNAVAILABLE: ...]` rather than as a negative
  finding.
- **An existing `.ai-context.json` holding anything but a JSON object
  aborted the whole generation run.** The skip check reads it as a file to
  replace.
- **`rails_get_schema`'s table heading named every model on the table**, so
  an STI table with thirty subclasses filled the cheap summary with one
  heading. It names five and counts the rest, the way the file's other lists
  do.
- **`rails_get_test_info` blamed the app root for a name it refused as
  sensitive.** The refusal names what the check covers: the name leaves the
  app root or names a sensitive file.
- **`rails_onboard`'s Getting Started block told the reader to `cd` into the
  app's class name underscored**, which is not the directory the clone lands
  in. It names the app directory.
- **`init` refused a tree with app source but no `config/environment.rb`
  after it had already written the config files**, leaving it half set up
  with no `CLAUDE.md`. Every command that can serve the static tier now
  reads such a tree, the way `--no-boot` already did.
- **A tree with app source but no `config/environment.rb` printed a boot
  failure before falling back to static analysis.** No boot can succeed
  without that file, so the static tier now takes over at once and its banner
  names the missing file; `doctor` refuses the same tree with that reason.
  The banner calls that tree static mode rather than a boot failure, since
  no boot ran.
- **`rails_runtime_info` and `rails_query` told a tree with no
  `config/environment.rb` to fix a boot failure or drop `--no-boot`**, neither
  of which had happened. Such a tree now reads "This tree has no
  `config/environment.rb`; add one (or run from the app root) for runtime
  data."
- **A source path was contained without a separator and against an
  unresolved root.** The frontend framework introspector's own containment
  check let `/app-old` pass for `/app`. The pre-v5.8.1 bug, still in one
  place.
- **`rails_get_env` printed Dockerfile `ENV` and `ARG` values verbatim at
  detail full.** Every default now leaves through the redaction gate, and a
  surrounding quote pair is stripped, so `ENV FOO="bar"` prints `bar`.
- **`rails_read_logs` matched the `search` term before redacting**, so a
  hidden value could be probed a character at a time. The search runs on the
  redacted text now.
- **The middleware introspector fabricated an empty stack in the static
  tier.** It declares an alternate source and answers only its file facts,
  rather than reporting an app with no middleware.
- **`rails_get_config` and `rails-ai-context facts` read gem keys no
  introspector emits**, so the Auth line and the Key Dependencies section
  never rendered at all.
- **Jobs and mailers carry `file:`.** `rails_get_job_pattern` reads the
  carried file instead of camelizing a basename, and its listing comes from
  the payload, so a job in a pack lists.
- **The auth introspector keyed Devise models by basename**, so
  `app/models/admin/user.rb` overwrote `User`.
- **An out-of-order migration merge was reported as none pending** by the
  migrations section while the schema section counted it. Both derive from
  one applied set now, and an unknown applied set answers no pending key
  rather than "everything" or "nothing".
- **Substring lockfile scans reported `bugsnag-capistrano` as Bugsnag** and
  `database_cleaner-redis` as database_cleaner. One lockfile reader with
  exact names answers every gem question, across the GEM, GIT and PATH
  sections.
- **The hydrators warned about a model they had just resolved in another
  spelling**, and emitted one hint block twice.
- **The channel and mailer eager loads had no per-constant recovery**, so a
  single unloadable file emptied the list.
- **`YAML.safe_load` refused the `&default` anchors** every stock webpacker
  or shakapacker config carries, so the source path fell back to the
  convention.
- **VFS: `controllers/admin/posts` fell into the action handler** and
  `routes/PostsController` returned zero routes.
- **`Payload.section` accepted a refused (`unavailable`) section**, so a
  static-tier context file rendered a bare heading.
- **Every generated file counts the same controller set.**
  `config.excluded_controllers` is honoured everywhere, not only by
  `rails_get_controllers`.
- **The doctor counted models and controllers under `app/` only.** Packs and
  engines count, and the freshness check reads the one watch scope.
- **The watcher stopped noticing `config/routes.rb` and `db/schema.rb`.** The
  fingerprint, the watcher and the doctor share one scope covering `config`
  and `db` whole, and the fingerprint mark is taken before the read it
  protects.
- **The diagnose tool's git probe ran outside a repository** and leaked its
  stderr into the response.
- **`rails_get_stimulus` re-read every controller file** to recompute a
  lifecycle the payload already carried.
- **MCP config removal wrote non-atomically**, the dead `AstCache.invalidate`
  is gone, and the doctor checks that `.codex/config.toml` is gitignored.
- **Composing tools decided whether a sub-tool answered by scraping its prose
  for "not found".** A real answer whose body mentioned those words was
  dropped. Responses carry an empty marker in MCP `meta` now.
- **`rails_get_test_info` guarded a caller-supplied name with its own
  containment.** It reads through the shared guard.
- **The asset pipeline introspector's literal `none` was rendered as if it
  named a pipeline**, so every generated context file carried
  `- Assets: none`. The line shows only the parts that name something, and
  disappears when there are none.
- **`rails_get_view`'s ivar list counted an `@` inside an email address and a
  `@@class_variable`.** Neither is an instance variable.
- **A controller ivar compared, not assigned, was reported as set.** `return
  unless @post == current_user` no longer names `@post`; `||=`, `+=`, `<<=` and
  `>>=` still count.
- **`rails_get_context` resolved an action name case-sensitively** while
  `rails_get_controllers` did not, so `action: "Show"` skipped the ivar
  cross-check.
- **The ivar cross-check ran with no view templates section**, reporting every
  controller ivar as unused in the view. It is skipped instead.
- **`rails_get_turbo_map` printed a Turbo Stream response as a Ruby hash.**
  It renders `PostsController#create`, the way the file's other sections name
  a controller action.
- **A second `context` run rewrote the generated files** for their timestamp
  alone, so a repo that commits the context files saw a diff from a run that
  found nothing new. One rule now covers them all: a file that differs only
  in its `generated_at` key, or in the full-mode header's `> Generated:`
  line, is skipped.
- **The schema listing named one model per table.** A table an STI child or a
  namespaced second model shares listed whichever came first in the payload,
  which could be the emptier one. Every model on the table is listed now,
  the one carrying the most detail first.
- **Every static-tier context file carried `Rails [UNAVAILABLE: app not
  booted]` mid-sentence.** The version comes from the lockfile, and the
  marker is left for a tree whose lockfile does not carry rails.
- **`rails-ai-context preset " FULL "` exited 1 with the listing.** A preset
  name is matched whatever its case or padding.
- **A `--no-boot` run that found no app printed the doctor hint**, which asks
  for a boot error that never happened. `doctor` and `init` also accept a
  tree that has app source but no `config/environment.rb`, and the refusal
  names that file instead of telling the user to go to the app root they are
  standing in.

### Changed

- **`RailsAiContext.generate_context(format: nil)` means the recorded AI-tool
  selection**, and all of them when nothing is recorded. It was `:all`.
- **Static-tier migration names are the class-style name** (`CreatePosts`),
  matching what the booted tier reports.
- **Names in the turbo, auth, attachments and multi-database sections carry
  their namespace** (`Admin::User`, not `User`), and packs and in-repo
  engines count everywhere the app's source is walked.
- **The `.env.example` reader judges a value by its shape and length only.** A
  default in Ruby source or a Dockerfile is condemned by a secret-shaped name
  as well.
- **Turbo wiring lives in the introspector payload with file and line** -
  frames, model broadcasts, explicit broadcasts and stream subscriptions -
  and `rails_get_turbo_map` renders it. A `turbo_frame_tag dom_id(@post,
  :edit)` frame renders as that call, and a symbol `turbo_stream_from :posts`
  now pairs with its broadcast. A subscription argument that carries its own
  commas renders whole: `turbo_stream_from [current_user, :notifications]` and
  `dom_id(@post, :x)` keep every character they were written with.
- **The public-methods lists come from the parser.** `rails_get_concern`,
  `rails_get_helper_methods`, `rails_get_model_details` and
  `rails_get_controllers` read `private def` and `class_methods do`
  correctly.
- **The standalone binary boots through `CLI::EntryBoot`**, and presets run
  through `Presets.run` in both the binary and the rake task.
- **`rails_get_controllers` and the controller-action resource decide which
  filters apply through one module, `ActionFilters`.** Every inherited filter
  carries the `(from Parent)` annotation, after_action and
  except-constrained ones included; a filter constrained with `except:` shows
  that constraint; `skip_after_action` and `skip_around_action` count as
  skips, and a skipped filter is struck through in the whole-controller view
  as well as the per-action one.
- **A config value longer than 40 characters is filtered on every path.** The
  Ruby-source and Dockerfile readers capped at 30 before; `.env.example` was
  already 40.
- **`schema[:pending_migrations]`, reachable through the `rails://schema`
  resource, is a list of `{ version:, name: }` entries** rather than version
  strings.
- **`rails-ai-context://routes/{controller}` prefers an exact route-key
  match**, so `routes/posts` no longer also returns `admin/posts`.
- **`unavailable_sections`, where a section carries it, is a list of
  section keys**, not a reason string. The middleware section's static
  answer is the one that still emits it.
- **The models resource template advertises
  `rails-ai-context://models/{name}`**, and every scheme resolves through the
  VFS rather than an exact-match legacy reader. `rails://models/{name}` is
  still accepted.
- **`controllers[:controllers]` can carry `{ error: "unreadable" }` entries**
  for a file over the size cap or otherwise unreadable, and the listing and
  the count include them.

### Removed

- **`SourceLine`, the hand-rolled Ruby lexer.** Every source read goes through
  Prism.
- **`Fingerprinter.reset_gem_lib_fingerprint!` and `AstCache.invalidate`** -
  no callers.
- **Support for the mcp gem below 0.13.** The gemspec floor is `>= 0.13`, the
  first release whose tool responses carry `meta`.
- **`Presets.names` and `Presets.fetch`** - the listing and the run read
  `DEFINITIONS` directly.
- **`SchemaHintBuilder.build_many`** - no callers.
- **`Fingerprinter.changed?`** - no callers; `stale?` answers the question.
- **The public constant `ChangeWatch::WATCH_DIRS`.**
- **`RailsAiContext.configured_via_block?`** - no callers once the config file
  applies once per configuration and a block wins its keys by name.

## [5.24.0] - 2026-08-17

### Fixed

Defects found by a QA round against five large open-source Rails apps. Every
one of them exits 0.

- **The commands that read the app degrade the way `tool` does.** `context`,
  `inspect`, `facts`, `preset`, `watch` and `init` called a bare boot guard,
  so on a repo you have just cloned - the case an agent most needs a
  `CLAUDE.md` for, and the case least likely to boot - every tool answered
  and the command that writes the files exited 1 having written nothing.
  `init` was worse: it writes its config files first, so a boot failure left
  the app half set up and called that a failure. They allow the static tier
  now and each takes `--no-boot`; `doctor` still fails, because diagnosing
  the boot is its job. Writing under `--no-boot` then exposed its own bug -
  the context writer asked `Rails.application` for the output directory,
  which raises `NameError` on the path where Rails is never loaded at all.
- **`tool --list` reads the app's config when the app cannot boot.** Boot is
  what normally loads `.rails-ai-context.yml`, so the listing fell back to the
  gem's defaults: on one app it advertised 45 tools while the MCP server
  offered 43 and the CLI itself answered `Unknown tool 'query'` for one it had
  just listed.
- **`search_extensions` is documented as the fallback's list, which is what it
  is.** Making ripgrep honour it did make the two backends agree, and it cost
  the reach that makes the tool useful: on one app `gem 'devise'` went from 5
  results to none, because a Gemfile carries no listed extension - and the
  same for a Rakefile, a `.md`, a `.sql`. The docs, the attr comment and the
  line the install generator writes now say plainly that the list is the Ruby
  fallback's and that ripgrep searches every file.
- **A table the replay cannot name is not reported.** One app has a migration
  that calls `create_table table_name do |t|` with a local computed at run
  time; the replay kept the entry under a nil key, and the first serializer
  to sort the table names took the whole context run down. Reachable only
  once `context` could enter the static tier at all.
- **Coverage says nothing when there is nothing to measure against.** With a
  `default_locale` the app configures but ships no file for, every locale
  scored zero and all of them were named as untranslated.
- **A mixin in a nested concerns directory is not a model.** The skip only saw
  the top-level `concerns/` that Rails autoloads, so one app's
  `app/models/queries/operators/concerns` contributed four mixins to a model
  count of 978 where the app has 974. A nested `concerns/` is an ordinary
  namespace, though, so the directory name alone does not decide it: a file
  there that declares a class is a model like any other.
- **`docs/COMPATIBILITY.md` describes the static tier the gem actually has.**
  It said 6 introspectors answer without a booted app and "the other 34 have
  no static path", naming eight examples - all of which answer. The real
  split is 23 files-only, 9 alternate-source and 8 runtime-only: 32 of 40.
  A guard spec derives all three lists from `INTROSPECTOR_MAP`.

- **A controller is named by the constant its source declares.** Zeitwerk
  resolves a path through the app's own inflector, which the static tier never
  loads, so camelizing the path invented `Activitypub::` for the 12
  controllers an app declares as `ActivityPub::` and `Oauth::` for the 4 it
  declares as `OAuth::` - names that appear nowhere in an app that registers
  those acronyms, and a `NameError` for anyone who uses one. The path stays
  the answer where the source does not carry the whole name
  (`application_cable/channel.rb`) and where the declared name does not name
  that file, since Prism recovers a syntax error into a partial tree.
- **An interceptor is told from a mailer by its framework hook.**
  `app/mailers` is also where ActionMailer interceptors live, and every `.rb`
  under it counted: An `Interceptors::DefaultHeaders` arrived as a mailer with
  `delivering_email` - a hook the framework calls - listed as an email an
  agent could send, 2 of its 11 entries. What an interceptor has and a mailer
  does not is one of `delivering_email`, `previewing_email` or
  `delivered_email`; requiring a class instead would have dropped one app's 20
  `Emails::*` modules, which hold every notification it sends.
- **Migration replay reads what a migration does, not what it undoes.** A `def
  down` says how to reverse the change, so replaying it alongside `up`
  cancelled the migration out. On a migrations-only app the ordinary
  up-creates/down-drops pair erased two tables the app really has (35 to 37),
  and the reverse pair would have invented one it dropped. The same now holds
  for the block spellings, `reversible { |dir| dir.down { ... } }` and
  `revert`, and for the `t.timestamps` inside them - those were found by a
  separate walk over the whole file, so a down body's timestamps landed on the
  last table created on the way up.
- **i18n coverage groups the locales below its own rounding floor instead of
  listing them.** A language-name lookup table under `config/locales`
  contributes a top-level key per language, and Rails does load each as an
  available locale. Scoring them produced a row each saying every key was
  missing: on one app, 138 of 186 coverage rows described a translation effort
  nobody had started. Those 138 are now summarised in one line, with a shared
  key count stated once. The rows still exist - asking for one by name answers
  with its numbers, so a translation genuinely started below the floor is not
  written off as untranslated. The available list still matches a booted
  Rails, and a locale's keys are read from its own file and any shared file
  together, so one that lives outside the naming convention is scored.
- **A recorded tool selection no longer switches off `.ai-context.json`.**
  The install generator always records one, and every later `rails
  ai:context` passed that list to the serializer. The machine artifact is
  not an AI tool and no install menu offers it, so it silently stopped being
  written on the one install path the docs describe - while the generator
  went on adding it to `.gitignore`.
- **`skip_tools` accepts the symbol spelling its neighbours use.** Every
  other key in the generated initializer takes symbols, and `%i[]` here
  skipped nothing at all: both readers compare against a tool name, which is
  a String.

- **A controller carries the file it was read from.** Reading the name from
  the source fixed the name and broke every path derived from it:
  `ActivityPub::CollectionsController`.underscore is `activity_pub/...` and
  the file is under `activitypub/`, so `rails_get_context` answered "Could
  not extract source code" for a file that exists and asked the routes for a
  controller key Rails does not use. Both tiers emit `file:` - the booted one
  asks Ruby where the class was defined - and the consumers read it through
  `Payload`.
- **The locale files are indexed once, not once per locale.** Asking every
  file about every locale is O(locales x files): on one app, 187 over 108, it
  took the i18n answer from 4.6 seconds to four and a half minutes. Each entry
  also records the locales it serves, so asking for one by name finds its
  files even when the filename spells the gem rather than the locale.

- **Every consumer that turns a controller name back into a path reads the
  file it was read from.** Carrying `file:` fixed six of them and left five
  answering a confident negative, which is the answer an agent acts on without
  checking. On one app's 18 inflected controllers: `rails_test_info` reported
  16 specs that exist as missing, `rails_get_routes` reported 4 routes that
  exist as absent, `rails_get_view` 2 views, and `rails_generate_test` wrote a
  spec whose body was `skip "no routes found"` for a controller with a route.
  `rails_analyze_feature` listed them as untested.
  `Payload.controller_route_key` is the one derivation now, and a spec drives
  all five tools with an inflected name.
- **The install path's files require their own stdlib.** `init` loads six
  files before Rails and before the entry file, on purpose - so the entry
  file's `require "set"` never runs for them. `legacy_cleanup`'s `[...].to_set`
  raised `NoMethodError` on Ruby 3.1, where `Set` is not autoloaded, and 3.2+
  hid it: only the CI matrix ever saw it.
- **`rails_runtime_info` reports cache numbers, not the cache object.** The
  MemoryStore branch passed `cache.inspect` straight through, so the answer
  carried `#<ActiveSupport::Cache::MemoryStore entries=0, size=0, options={...}>`
  - the shape this gem has shipped as a defect before. Entries and size are
  now facts, and a store that answers `#stats` gets its hash rendered as pairs
  rather than a Ruby literal.
- **A model's table comes from its file, not from its name.** Naming a model
  by the constant its source declares made `underscore` stop being the way
  back: `OAuthClientConfig` underscores to `o_auth_client_config`, and the
  file is `oauth_client_config.rb`. `rails_model_details` reported the table
  as `o_auth_client_configs`, which no app has, so the columns section
  vanished and the schema hint pointed at nothing - on one app that hit
  `OAuthClientConfig`, `OAuthRequest`, `AuthenticationProvider::OAuth` and
  `OAuth2`, on another `OAuthClient` and `OAuthClientToken`. The file's own
  name already carries the inflection, because Zeitwerk resolved the constant
  from it. `rails_generate_test`, `rails_get_callbacks`, `rails_test_info` and
  the five `rails_validate` checks that key models by path read it too.
- **An abstract base class is not a model in the static tier either.** A
  booted Rails rejects `abstract_class?`, and a namespaced base class is one:
  `Ci::ApplicationRecord`, `PackageMetadata::ApplicationRecord` and
  `SecApplicationRecord` were counted, so the same app answered 895 models
  without a boot and 888 with one. Another app: 974 against 971.
- **A model carries its file too, and is named by the constant its source
  declares.** `rails_model_details` rebuilt `app/models/<underscored>.rb` from
  the name in four places, so for a model in a pack or an engine the custom
  validations, the source-defined methods, the method signatures and the class
  structure all went quietly missing from an answer that otherwise looked
  complete. The static tier also camelized the path into the name, so an app
  registering an inflection got a constant it does not have - and one the
  booted tier, which reads the real class, would never agree with.
- **`rails_validate_semantics` checks the views under an inflected directory.**
  A view directory names the route key, so camelizing `app/views/oauth/` back
  gave a constant the app never declares and the undefined-ivar check stopped
  running for that whole tree without saying so.
- **A test-gap claim is not made from a scan that stopped early.**
  `rails_analyze_feature` scans the first 500 files per glob; on an app with
  1,672 specs the scan never reached the ones covering the feature and every
  controller in it was reported as having no test. The Tests section disclosed
  the cap, the gaps section asserted through it.
- **"Global before_actions" in the generated files means global.** The scan
  matched `skip_before_action` too, and ignored `only:` / `except:` / `if:`.
  One app's `CLAUDE.md` listed five, of which three were false - including
  `verify_authenticity_token`, which that controller skips.

### Added

- **`--no-boot` on `context`, `inspect`, `facts`, `preset`, `watch` and
  `init`.** The static tier was reachable from `tool` and `serve` only.
- **`--no-boot` reads a repo that has source but no `config/`.** An engine
  keeps its dummy app under `spec/dummy`, so the guard against describing an
  empty directory has to measure source, not boot files.

### Changed

- **The generated initializer has one indent from top to bottom.** The AI
  Tools section was written at the configure body's indent and every section
  after it flush, so the file an app commits changed indent two lines in and
  stayed there.

## [5.23.0] - 2026-08-16

### Fixed

- **`AstCache.parse_string` caches, as its name always said.** Keyed by
  content digest, sharing the store and its eviction; oversize sources
  bypass instead of raising. A controller was parsed up to ten times per
  static run because every extractor received the text and re-parsed it.
- **`rails_validate` says which checks it skipped.** When the AST parse
  fails, the three rules with no regex twin used to vanish silently and a
  partially-checked file read as clean; the response now names them. The
  tool also gains its first spec file.
- **A downstream app exception is the app's again.** The middleware's
  rescue used to convert any error from the app behind it - non-MCP
  requests included - into an MCP error frame. `McpEdge.rack_call` now owns
  the whole Rack-shaped request (path match, session scope, dispatch,
  containment) for the middleware and the standalone server, and the
  pass-through branch runs outside the rescue.

### Changed

- **The cache fingerprint watches what the resolvers read.** Packs,
  engines, `extra_app_paths`, every concern home, the `Gemfile`,
  `config/locales` and `config/environments` now feed the fingerprint, so
  an edit there cannot serve a stale answer that looks fresh.
- **One change-detection loop.** `ChangeWatch` owns the watch list, the
  Listen wiring, the fingerprint gate and the code reload; `Watcher` and
  `LiveReload` keep only their reactions (regenerate files; refresh caches
  and notify clients) and their own missing-`listen` policy.
- **The initializer guard and the `tool_mode` line each have one home.**
  `Install::InitializerFile` holds the guard patterns the generator writes
  and the doctor diagnoses; `SelectionRecord.write_tool_mode` replaces the
  rake task's hand-rolled three-branch rewriter, and only rewrites an
  uncommented line, so the generated commented-out default stays a comment.
- **Split-rule targets derive from the `Install::AiTool` table.** The
  rules serializers read `rules_dir` (and the AGENTS.md pair) from the
  table doctor and cleanup already read, so a moved path changes every
  surface at once.
- **The stack helper writes through `SafeFile.atomic_write`** instead of a
  private copy of it, and its app-tree scans take a root, so they are
  covered by specs for the first time.
- **Every serializer is proven against a context real introspectors
  produced** (`IntrospectedFixture`), so no serializer can read a shape
  production does not make - the class of defect that kept the engines and
  turbo sections dead while hand-built fixtures stayed green.

## [5.22.0] - 2026-08-16

### Fixed

- **A class nested inside a controller, mailer, model or helper file no
  longer contributes its methods to the host's interface.** "Which public
  methods are this class's own" had five transcriptions with five filter
  sets; they now share `ActionResolver`, which filters listener output by the
  owner field the listener always emitted, walks app-owned ancestors, and
  falls back to reflection with the #136 base subtraction. Mailers had kept
  the pre-#136 reflection answer, so a public helper on a non-abstract
  `ApplicationMailer` arrived as a deliverable action; they subtract now, and
  static mailer actions apply the same underscore rule as controllers. (#149)

- **Every generated context file states each fact through one renderer.**
  `SectionFacts` owns the models line, the database line, the associations
  list (eight copies, three of them in tools) and the warnings section -
  which now renders in AGENTS.md and .github/copilot-instructions.md too, so
  a half-failed run cannot look clean in two of four files. AGENTS.md stops
  shadowing the shared architecture and footer renderers with poorer copies,
  and its controller list goes through the shared renderer with named
  actions as a depth choice rather than a fork. `Payload` is the reading
  side of the introspection hash: list readers whose key pairs a spec pins
  against the producing introspector's real output, so the next renamed key
  fails a test instead of silently emptying a section. (#151)
- **API-only apps are told "does not apply", not "not found".**
  `rails_get_helper_methods` and `rails_get_frontend_stack` now consult the
  api-only note like the other eleven call sites. The two hand-rolled
  paginations (`rails_get_schema`, `rails_get_stimulus`) go through the
  shared `paginate`, one offset/limit behavior across all fourteen paginated
  surfaces. (#152)
- **The interactive install is one program with three voices.** The
  generator, the standalone binary and the rake task each held a full copy
  of the prompts, the removed-tool cleanup, the gitignore append and the
  MCP-config write - about 470 lines that had already drifted: two labels
  for one mode, a menu with file lists in two entries and bare names in the
  third, a byte-identical gitignore block three times. `Install::Program`
  now owns the steps and the wording; each entry supplies its say/ask
  surface and keeps only its closing instructions. The rake menu shows each
  tool's files, and every entry uses one mode label.
- **Configuration loads the same way on every entry point.** The engine now
  runs `auto_load!` at boot, so `.rails-ai-context.yml` works on the rake
  tasks, the middleware and the engine controller the way the docs always
  said - initializer first, the loader steps aside when a configure block
  ran. `Configuration#ai_tools` answers from `SelectionRecord` when nothing
  set it, so `rails ai:context` stops re-asking a question the record
  already answers, and the recorded `tool_mode` reaches in-app surfaces
  through the record's new reader. A bad YAML value now warns and keeps the
  default the way bad syntax always did, instead of dying raw out of the
  CLI. (#147, #148)
- **The three static schema sources follow one set of conventions, and every
  schema question can be asked of any of them.** `SchemaReader.for(root)`
  chooses schema.rb, structure.sql or migration replay behind one
  question-level seam, so introspectors asking "does this table carry this
  column" now get answers on structure.sql and migrations-only apps instead
  of nothing. The migration replay is repaired: a replayed `create_table`
  seeds its implicit `id`, `change_column_null` applies in both directions
  (the listener now captures the positional boolean), and `t.references` is
  typed per adapter instead of hardcoded bigint. The conventions live in
  `SchemaConventions`, shared by all three sources the way #140's
  foreign-key fix pioneered; the SQL parser and the replay engine moved to
  `StructureSqlReader` and `MigrationReplay`, and the schema introspector
  halves in size, keeping only presentation. (#150)
- **Every surface answers "which concerns count" and "how many routes" the
  same way.** Five renderers carried five concern filter sets:
  `rails_get_callbacks` hid every namespaced concern unless it started with
  "App", `rails_analyze_feature` hid all of them, and two ignored the
  `excluded_concerns` config. `ConcernMembership` now decides the payload
  sense once, at the introspector seam, for both tiers - the static
  controller answer goes through `MixinsListener`, so `prepend` counts and a
  singleton-class `include` does not, exactly as booted. Route populations
  (app vs framework split, PUT/PATCH dedup) moved beside the coverage suffix
  into `RouteCoverage`, replacing four hand-kept computations, one of them a
  wholesale copy. CLAUDE.md's per-model concern list now names the concerns
  the app defines, namespaced ones included.
- **Mounted engines render again in `rails_onboard` and the context files.**
  `EngineIntrospector` emits `:mounted_engines`; the tool read `:engines` then
  `:mounted`, and the stack line read `:mounted`, so both fell back to "none"
  forever. Both now read the introspector's keys and the element's real
  `engine:`/`path:` shape, and the spec fixtures use that shape instead of one
  production never produced. (#144)
- **The Hotwire stack line and `rails_onboard`'s Real-Time and Frontend
  sections read turbo keys that exist.** `turbo[:frames]`, `[:streams]` and
  `[:broadcasts]` were never emitted (`:turbo_frames`, `:turbo_streams` and
  `:model_broadcasts` are), so the line was dead everywhere and Real-Time
  always fell through to its view-scan fallback. (#145)
- **`rails_get_context` no longer offers a Related Services section it could
  never fill.** The `:services` key it read has no introspector behind it; the
  dead branch is gone. (#146)
- **`rails ai:context` stops re-prompting a YAML-configured app on every
  run.** The rake path now loads `.rails-ai-context.yml` the way the
  standalone binary always did; the initializer still wins when its configure
  block ran. (#147)
- **The standalone binary's `--format` help names opencode and codex.** A
  guard spec pins the help text to `Install::AiTool`, which the Thor class
  body cannot ask at definition time. (#153)
- **`rails ai:serve` and `rails ai:serve_http` boot under the same timeout
  and rescue as the binary.** A hanging initializer used to hang the task
  forever where `rails-ai-context serve` gives up at 60s; both tasks now boot
  through `BootManager.guard`, and `RAILS_AI_CONTEXT_BOOT_TIMEOUT` is parsed
  in one place. (#154)
- **doctor's tool list and `rails_search_code`'s exclusion list derive from
  `Install::AiTool`.** Both were hand-typed restatements sitting below the
  ownership spec's detection floor; the search exclusions now also cover the
  generated `app/models/AGENTS.md` pair they previously missed. (#155)
- **An e2e example asserts `call` and `static_call` answer the same keys.**
  The declaration contract was already enforced (ADR-0002); the shape contract
  was not, so a key added to the booted tier could silently vanish from the
  static one. (#156)

## [5.21.3] - 2026-08-12

### Fixed

- **Foreign keys name the column that was declared, not one invented from the
  target table.** `add_foreign_key "accounts", "accounts", column:
  "moved_to_account_id"` was reported as `account_id`, a column the table does
  not have, and two such keys on one table collided into the same invented
  name. The schema listener dropped `column:`/`primary_key:` entirely, so the
  convention was the only answer; it is now the fallback for the case Rails
  omits the option in. The migration-replay path invented `statuse_id` from
  `statuses` for the same reason. (#140)
- **A service's constructor is read from the service, not from the first
  nested class in the file.** `rails_get_service_pattern` matched the first
  `def initialize(` anywhere in the source, so a nested error class or query
  builder supplied the signature for a service that defines no constructor,
  and an agent reading it wrote `PostStatusService.new(message, accounts)` for
  a class whose real interface is `.new.call(...)`. The constructor now comes
  from the AST walk that already resolves the interface owner, and a
  parenthesis-less `def initialize` is no longer missed. (#141)
- **Autoloader root_dirs are gem-relative, like initializer sources.** #139
  fixed the sources and left `autoload.autoloaders[].root_dirs`, where every
  engine's paths land, still absolute in `.ai-context.json`. Both introspectors
  now share one `PortablePath`, which also collapses a gem the Gemfile takes
  from `path:` or `git:`. A guard spec walks the whole generated context for
  paths from the generating machine. (#142)
- **A model's `*_url` and `*_path` columns are not reported as missing route
  helpers.** `rails_validate` read every receiverless call ending in `_url` as
  a route helper, and an attribute reader has no `def` for the local-method
  escape to find, so `shared_inbox_url` on an `accounts` table warned as a
  broken route. The check now consults the model's own column list. (#143)

## [5.21.2] - 2026-08-12

### Fixed

- **The static tier no longer drops a model's concerns.** Nothing in the
  listener stack collected `include`/`prepend`, so `rails_get_model_details`
  answered `--no-boot` with no Concerns section at all - not even an
  `[UNAVAILABLE]` marker - for a model that includes one. A new
  `MixinsListener` reads them from the source, filtered to the mixins
  reflection would report so both tiers answer the same question. (#137)
- **Cookie settings that Rails computes per request are named, not
  inspected.** Rails 8 defaults `same_site` to a lambda, which reached
  `.ai-context.json` as `#<Proc:0x...>` - an address that answers nothing and
  moves on every boot, so the file was rewritten on every run even when the app
  had not changed. Callables now render `[UNAVAILABLE: computed at request
  time]`, nested ones included. (#138)
- **Initializer sources are gem-relative instead of absolute machine paths.**
  Every one of them was written into `.ai-context.json` as
  `/Users/<name>/.rvm/gems/ruby-3.4.9/gems/railties-8.0.5.1/...`, which is
  wrong on every other machine, wrong again after a Ruby upgrade, and carries
  the generating developer's home directory into the app's repository. (#139)

## [5.21.1] - 2026-08-12

### Fixed

- **A controller mounted on a gem's base class no longer reports the app's
  helpers as actions.** 5.21.0 left reflection as the answer for a controller
  with an ancestor whose source the app does not own, and `action_methods`
  subtracts inherited methods only as far as the nearest abstract ancestor,
  which is `ActionController::Base`. A gem controller mounted on the app's own
  base class, which is what Doorkeeper's `base_controller` setting produces,
  therefore arrived carrying every public method that base and its concerns
  define: a controller serving 4 routes was reported with 16 entries, 13 of
  them helpers such as `set_locale` and `with_read_replica`. The base
  controller's own `action_methods` is exactly that set, so it is subtracted.
  (#136)

## [5.21.0] - 2026-08-12

### Fixed

- **`get_env` no longer offers a name the app never reads.** An app that builds
  its variable names by interpolation, the normal shape when it carries several
  Redis connections, had `#{prefix}URL` reported as a variable name and
  `defaults[:port]` reported as that variable's default. The scan reads the
  parser now instead of matching whatever sat between two quotes, so a name
  that does not exist until runtime is not offered to someone writing a
  `.env.example`, and a default is printed only when it is a value. Comments
  drop out for free, including one trailing a line that also reads `ENV`.
  (#129)

- **`get_controllers` no longer lists `set_locale` as an action.** A controller
  whose own file defines no public method fell back to `action_methods`, which
  subtracts inherited methods only as far as the nearest abstract ancestor:
  everything `ApplicationController` and its concerns define publicly came back
  as an action, so a two-route controller reported 19 of them. The actions of a
  thin subclass now come from the source of the ancestor that defines them.
  Reflection is left for the case that has no source to read, an ancestor this
  app does not own the file for, which is what a controller inheriting from a
  gem or an engine looks like. (#130)

- **`get_service_pattern` reports the service's entry point, not a nested
  class's.** Nesting a query builder inside the service that uses it is a
  normal way to organise a large one, and the line scan could not see it: it
  named `QueryBuilder#build` as the entry point of a 312-line service, and a
  `private` inside a nested class hid the real `call` that followed the nested
  class's `end`, reporting the service as having no entry point at all. The
  methods now come from the AST, scoped to the class the file is named for.
  (#131)

- **`get_test_info` counts tests, not files.** "Test Counts by Category"
  globbed every `.rb` under a category directory, so four mailer specs sitting
  beside four mailer previews counted as eight tests. Anything a project keeps
  next to its specs inflated the number. (#132)

- **`get_concern` finds every concern the app has.** It searched two hardcoded
  directories while `get_active_support` searched five, so one run answered 80
  concerns and 81 concerns for the same app, and the mailer concern only the
  second one found could not be reached by name through the first. Both now
  read one seam, which discovers `app/*/concerns` the way Rails autoloads it,
  so an app that keeps `app/serializers/concerns` is covered too. Concerns are
  grouped and filterable by the directory that owns them. (#133)

- **Namespaced Pundit policies keep their namespace.** Policy names came from
  the basename, so `app/policies/admin/collection_policy.rb` and
  `app/policies/collection_policy.rb` both read as `CollectionPolicy`. One name
  was listed twice and the other class appeared nowhere in the generated
  context or in `CLAUDE.md`, including the one that defines `destroy?`. (#135)

- **Re-running a release no longer fails on the MCP Registry.** The registry
  answers a repeat version with a 400, and the publish step had no guard, so
  re-running a release that had already succeeded turned the workflow red with
  nothing wrong. It now checks for the version first, the way the RubyGems step
  already did.

### Changed

- **`config.concern_paths` replaces concern discovery instead of adding to
  it.** Left unset, which is now the default, every `app/*/concerns` directory
  is discovered. Setting it means those directories and no others, so it can
  narrow as well as reach outside `app/`.

## [5.20.3] - 2026-08-11

### Fixed

- **`serve --transport http` no longer answers "Session not found" to about half
  of all requests.** Rackup hands Puma the host app's `config/puma.rb`, and a
  real app sets `workers` there, so the transport ran as a cluster - but MCP
  sessions live in one process's memory, and a forked worker cannot answer a
  request whose `initialize` a sibling handled. Puma is now pinned to single
  mode. Both options are load-bearing: refusing the config file still leaves
  `WEB_CONCURRENCY` able to start a cluster on its own, and pinning the worker
  count still lets the file's `pidfile` and `preload_app!` through - the pidfile
  being one this server would otherwise write over the app's own. (#123)

- **A gem's background job is no longer counted as the app's.** `extract_jobs`
  filtered `ActiveJob::Base.descendants` with a list of framework name
  prefixes, which no list can keep up with: on an app with 118 Sidekiq workers
  and no ActiveJob of its own, the generated `CLAUDE.md` read `Async: 1 job`
  and that job was an indexing worker belonging to a gem. Ownership is now
  decided by where the class is defined. A class with no source location is
  kept, because understating what the app runs is the worse mistake. (#120)

- **`get_job_pattern` now names the queues `config/sidekiq.yml` declares.**
  `extract_sidekiq_config` already read them; holding the result back left the
  answer describing `app/jobs/` and nothing else, on an app whose sidekiq.yml
  is the one piece of evidence in reach that async work happens elsewhere. It
  reaches the job listing as well as the empty-directory message - a count of
  what `app/jobs/` holds is still a claim about the app's async work, and on an
  app running most of it through Sidekiq that count is the small half. (#120)

- **The context no longer carries `static_parse` as a database name.**
  `SchemaIntrospector` writes that placeholder when it reads a dump instead of
  the connection, and laundering it at each rendering surface left the ones
  nobody thought of - `.ai-context.json` and `rails://schema` - naming a
  database that does not exist beside a `multi_database` section in the same
  file naming the real one. It is now resolved once, where the context is
  assembled, so nothing downstream has to remember. The raw observation stays
  under `adapter_source`. (#128)

- **The static tier follows `draw` into `config/routes/*.rb`.** An app that
  splits its routing table that way kept most of it in files the parser never
  opened: `--no-boot` answered 94 routes on a 723-route app. Rails resolves
  `draw(:admin)` by literal path, so following it is a plain file read; the
  resolved path is confirmed inside `config/routes/` with `realpath` first, so
  a symlink there cannot reach the rest of the disk. (#127)

- **Every surface that prints a route count says how much of the table it
  could not expand.** `RouteIntrospector` recorded `dynamic_routes` for
  constructs it refused to fabricate (`devise_for`, a `draw` whose target is
  computed or too large to parse) and nothing read it, so `rails_get_routes`,
  `rails_onboard`, `CLAUDE.md`, the Cursor and Copilot rule files, the markdown
  context and the rake summary all quoted a partial count as the whole routing
  table. `RouteCoverage` is the one answer they now share, shaped as a suffix
  so no call site needs a conditional of its own - nine each having to remember
  is what produced this. A `draw` whose routes are in the list does not count,
  whether this pass read the file or an earlier branch did; one stopped by the
  depth cap, or naming a file too large to parse, does. A drawn file that
  cannot be parsed costs its own routes rather than the whole section. (#127)

- **The static tier counts an update route once.** Rails registers PATCH and
  PUT separately for one action and every surface that lists routes merges
  them, but the static total did not - so the generated files said "8 total"
  where `rails_get_routes`, which merges for itself, said 7 on the same
  `resources :posts`. (#127)

### Changed

- `actionmailer` and `puma` are development dependencies now. Without
  ActionMailer loaded, `ActionMailer::Base` is undefined and every assertion
  about mailer actions passed over an empty array; the Puma single-mode pin is
  only testable against Puma's own option semantics. Neither affects the
  gem's runtime dependencies. (#123, #126)

## [5.20.2] - 2026-08-11

### Fixed

- **A long-lived process no longer answers about the app as it was at boot.**
  The MCP server and `watch` invalidated their own caches on a file change but
  never reloaded Rails, and `Zeitwerk#eager_load_dir` does not re-scan a
  directory it has already loaded - so a model written after the server started
  stayed invisible for the life of the process, and the server told callers it
  did not exist. Routes were unaffected because `RouteIntrospector` already
  asked `routes_reloader.execute_if_updated`. Both change handlers now run
  Rails' own reloader first, gated on `config.enable_reloading` (the flag that
  decides whether Rails unloads anything - `eager_load` does not), and every
  tool call and every resource read now runs inside the executor so a reload
  cannot unload constants while one is reading them. A failing reload leaves
  the process alive, and a tool failure is not reported to the host app's
  error reporter - it is handled here and returned as an isError result.

- **A `validates_with` validator no longer replaces the whole model answer.**
  `ActiveModel::Validator` has no `#attributes` - only `EachValidator` does -
  so one of them anywhere on a model turned `rails_get_model_details`,
  `rails_get_callbacks` and `rails://models/X` into a single
  "Error inspecting X" line. (#121)
- **Static-tier callbacks are reported.** The two tiers handed back different
  types for one key: a Hash keyed by callback type when booted, a flat Array
  from the listener otherwise. Every consumer filters on `is_a?(Hash)`, so
  `--no-boot` answered "No models with callbacks found" for an app full of
  them, and `--model X --no-boot` raised `TypeError` on a Hash lookup against
  an Array. (#122)
- **`get_mailers` reports the actions Rails calls actions.** It listed
  `instance_methods(false)`, which includes ActiveSupport's generated
  `_run_*_callbacks` and any public helper, so an abstract `ApplicationMailer`
  was reported as having deliverable actions. It now asks
  `action_methods`. (#126)
- **One answer to which database the app runs on.** Four surfaces each carried
  their own substitute for the internal `static_parse` marker and disagreed:
  the generated `CLAUDE.md`, `rails_get_schema`, `rails_onboard` and
  `rails ai:inspect` could name three different databases for one app, and
  `onboard`'s gem loop let the last match win where the serializer's let the
  first. They now share `RailsAiContext::SchemaAdapter`, which resolves from
  the app's own database configuration first, then the `structure.sql` dialect
  already parsed, then the Gemfile - order-independent. (#125)
- **Generated context files no longer print `Database: static_parse`.** That is
  the internal marker for "read from db/schema.rb, not the connection";
  `onboard` already substituted the live adapter and the serializers did
  not. (#125)
- **`get_job_pattern` says what it checked.** "This app may not use background
  jobs" was a claim about the whole app drawn from one directory, and apps
  keeping Sidekiq workers in `app/workers/` were told they have none. (#120)
- **`validate`'s empty-files message advises a syntax the CLI accepts.** It
  recommended `files:["..."]`, which the CLI reads as a literal filename. (#124)
- **`validate --files a.rb b.rb` validates every file.** Array parameters
  consumed only the first token, so the rest were dropped silently and the
  summary read "1/1 files passed" for a set containing a broken file. (#124)

### Added

- **The static tier reads `config.api_only`.** Without a booted app the view
  tools fell back to "no Stimulus controllers found" on an API-only app, where a
  booted run says "Not applicable". Both were true, but only one of them stops
  an agent adding a view layer to an app that has none by design.

## [5.20.1] - 2026-08-11

### Fixed

- **`config.custom_tools` no longer takes the MCP server down.** Naming a
  `BaseTool` subclass resolved its constant, which autoloaded the class and
  enrolled it in the same registry the built-in list is read from, so it was
  offered to the SDK twice and rejected as a duplicate name. The server exited
  1 with an empty stdout while the CLI kept working. Tools are now merged by
  name; two different classes claiming one name keep the built-in and warn.
- **`--flag value` no longer inverts boolean parameters.** A boolean flag
  consumed no value, so `--app-only false` set `app_only` to true and dropped
  the `false` without a warning. Affected every boolean on every tool, and
  `--param value` is the form the CLI docs teach.
- **The static tier stops answering questions it cannot answer.** `mailers`
  reported "no mailers found" for an app with mailers, `engines` reported no
  engines loaded, `i18n` reported one locale while listing two locale files,
  and the Action Cable channels, deprecators, on_load hooks, cache store and
  credentials sections vanished with no marker. Mailers, channels and locales
  are read from source through `static_call`; the rest report
  `[UNAVAILABLE]`. Locale files using YAML anchors are read correctly, and an
  `I18n.default_locale` set in an initializer is honoured.
- **`app_only:false` lists the routes it counts.** It announced the unfiltered
  total above a body containing only app routes, and never showed a framework
  route. App routes are now listed first, so they cannot paginate out of sight.
  `app_only:true` says how many routes it hid and how to see them.
- **One app, one route count.** Generated context files counted raw routes
  while the tools merged each resource's `PATCH`/`PUT` pair, so `CLAUDE.md` and
  `rails_get_routes` quoted different numbers for the same app. The totals are
  merged at the source, and the serializers read
  `config.excluded_route_prefixes` instead of a hardcoded copy.
- **`rails_get_gems` past the last page** no longer opens with "No notable gems
  found" above its own "No items at offset N" note.
- The MCP startup banner reads the list off the built server, so it cannot
  announce a different set of tools than the server answers with.

## [5.20.0] - 2026-08-11

### Security

- **Initializer config values are redacted where they are read, not where
  they are rendered.** The config-assignment listener served raw source
  slices, so a `config.secret_key = "..."` in `devise.rb` reached
  `rails_get_context` and the generated context files in plaintext. Values
  assigned to secret-named settings are now filtered at emission, which
  covers every current and future reader of that listener.
- **Redaction and shortening are one operation.** They were separate calls
  in the caller's hands, and getting the order wrong let a long credential
  be cut apart before the pattern that would have caught it ever ran. The
  module exposes `redact_and_shorten`, so the order is not a caller's to get
  wrong.
- **The secret vocabulary widens, and nesting no longer hides a value.**
  `pepper`, `salt`, `master_key`, `signing_key`, `encryption_key`,
  `deterministic_key` and `encryption.primary_key` now read as secret names,
  and a value under a secret-named setting is filtered however deeply it
  nests. `config.secret = { primary: [ "..." ] }` emitted the credential in
  full.

### Changed

- **The prism floor rises from 0.28 to 1.4.** The old range was a claim
  nothing tested. A CI leg now pins prism at exactly 1.4.0 on Ruby 3.2, where
  prism is a real gem rather than stdlib, with a trimmed gemfile so a dev
  dependency cannot resolve it upward and turn the floor into a test of
  whatever version won. A scheduled allowed-to-fail leg runs the suite
  against prism's main branch, so a removal there surfaces here rather than
  in your bundle. 0.28 was measured green in the one configuration that could
  be checked locally; the raise is a tightening to a version CI proves, not a
  fix for a known break.
- **Redaction markers converge on `[FILTERED]`.** One module now owns the
  patterns and the vocabulary. `[EMAIL]` stays as the one semantic marker.
  Marker presence and this vocabulary are contract going forward; see the
  output contract in `docs/SECURITY.md`.

  | Was | Now |
  |-----|-----|
  | `[REDACTED]` | `[FILTERED]` |
  | `[redacted]` | `[FILTERED]` |
  | `[ENV VAR REDACTED]` | `[FILTERED]` |
  | `[dotenv] Set [ENV VARS REDACTED]` | `[dotenv] Set [FILTERED]` |
  | `[EMAIL]` | `[EMAIL]` (unchanged) |

- **`rails_get_schema` says "failed:" where it used to say "not available:"**
  when the introspector raised. It was the only one of the sixteen tools
  carrying that preamble whose failed-case wording differed; it now shares
  the phrasing the other fifteen use. The not-available and unavailable
  answers are unchanged.
- **An invalid `detail` answers at the default level and says it did.**
  Eleven tools each answered `Unknown detail level: x` and nothing else;
  `detail` is normalized once now, before any tool runs, so junk and omission
  both land on the default. You still get told: the response carries a note
  naming the value that was discarded and the levels that exist, so a typo is
  visible without eleven copies of the check. Tools that spell their own
  levels (`rails_onboard`: quick/standard/full) are untouched.
- **Listener registration is derived from the listener.** Defining an `on_*`
  handler is now its registration, validated against the events the running
  prism dispatches, so a typo'd handler raises instead of never firing. The
  hand-typed event allowlist that shipped the 5.19.1 fabricated-routes bug is
  gone, along with the hydrator's private copy of it.
- **MCP view resources resolve through the current app root** rather than
  `Rails.root`, so `rails-ai-context://views/...` works in the static tier.
- **One error frame for the MCP edge.** The middleware and the engine
  controller each built their own JSON-RPC internal-error body; both now read
  it from one place, so a failure looks the same whichever transport served
  it. Transport construction moves behind one factory; memoization stays with
  each caller, which holds a different scope (per instance, per class, per
  process).
- **A setting's name decides whether it is redacted, not its value's type.**
  `config.secret_key = 12345` was filtered in one emitted field and left plain
  in the other, because one path saw an Integer and the other saw the source
  text. One decision drives both now.

### Added

- **Twenty-seven sections now answer with the app not booted.** Gems, i18n,
  views, view templates, tests, jobs, turbo, stimulus, assets, devops, seeds,
  middleware, engines, components, performance, credentials, env and the rest
  read files the static tier already had on disk; they refused only because
  nothing had said they could answer. Each introspector now declares its
  static tier (files-only, alternate-source, or runtime-only), an undeclared
  one fails the suite, and every files-only declaration is proven against a
  fixture app with nothing booted. Runtime-only sections - config, api,
  conventions, autoload, security, observability, database stats, connection
  pool, initializers - still refuse honestly.

### Fixed

- **Re-running install through a different entry keeps your AI-tool
  selection.** The Rails generator read it from the initializer, the
  standalone CLI read it from `.rails-ai-context.yml`, and the rake task
  kept a third copy of the logic. Switching between them silently dropped
  the previous choice and re-prompted from scratch. All three read and write
  the same record now, initializer first on read because that is the file you
  hand-edit. Recording the selection also reaches both files together, so an
  entry can no longer leave a stale initializer that outranks the YAML it
  just wrote. An initializer with a `configure` block but no selection line
  now gets one from any entry, not just the rake task.
- **The generated guide advertised a CLI command that does not exist.** Its
  row for `rails_get_env_config` printed `ai:tool[environments]`, which the
  CLI cannot resolve; the CLI name is now derived from the tool name rather
  than typed beside it.
- **One MCP client's session record no longer shows up in another's.**
  `rails_session_context` kept one process-global list of calls, which is
  right over stdio but wrong over HTTP, where a single process serves every
  client. The record is now bucketed by `Mcp-Session-Id` in the Rack
  middleware, the engine controller and `rails-ai-context serve --transport
  http` alike. A caller's snapshot of the record also stopped changing
  under it: `session_queries` returned live entries that later calls kept
  mutating.
- **`.env.example` placeholders are shown, not filtered.** A
  `<your-secret-here>` came back as `[FILTERED]`, hiding the one thing an
  example file exists to show. A credential's shape and a placeholder's are
  told apart now.
- **The HTTP session record evicts the least recently used client, and is
  bounded.** It dropped the oldest-created session, which is usually the
  busiest one still in use, and it grew for as long as the process lived.
- **Tools no longer report themselves as failing on mcp 0.8.** The note
  naming a discarded `detail` value read `meta` off the response, which the
  0.8 SDK has no reader for, so building the note raised and the tool
  answered `Tool ... failed:`.

## [5.19.1] - 2026-08-10

### Fixed

- **Static-tier routes no longer inherit a closed `namespace` block.**
  `SourceIntrospector` registered its listeners for every Prism event except
  `:on_call_node_leave`, so the two listeners that pop a scope stack never
  received it. With `--no-boot`, every route declared after a
  `namespace :admin do ... end` block was reported under that namespace, so an
  app with `/comments` and `/health` served `/admin/comments` and
  `/admin/health` tagged `[VERIFIED]`. The same cause put a gem declared after
  a `group :development do ... end` block into that group in
  `rails_get_gems`' group listing. Booted mode was never affected.
- **`rails_get_i18n` coverage is measured against the default locale's keys.**
  It compared raw key counts, so a locale defining five keys against a
  one-key default reported `500.0%`. Coverage is now the share of the default
  locale's keys the other locale also defines, and each locale reports how
  many keys are missing and how many it adds beyond the default.
- **`rails_get_autoload` reports each path once.** Rails lists a path once per
  railtie that contributed it, so an app using `config.autoload_lib` showed
  `lib` twice under a count of two.
- **Counts of one read as singular.** Tools, generated context files, `doctor`,
  `facts`, the rake tasks and the standalone CLI wrote `1 keys`,
  `1 associations`, `1 pending migration(s)` and the like. A locale file with
  one key now reads `1 key`, a model with one association reads
  `1 association`, and `facts` reads `1 index, 1 FK`. Counts render through
  one shared helper, replacing the four spellings that had grown up across the
  render code: raw interpolation, a `== 1 ?` ternary, an `#{"s" unless n == 1}`
  suffix, and the `(s)` hedge. A handful of sites keep raw interpolation on
  purpose: ratios (`1/1 files passed`), diff stats, and byte or row counts
  whose branch only runs past a limit.
- **A locale file with a symbol root key counts toward coverage.** Both `en:`
  and `:en:` load as valid YAML, but only the string form had its root
  stripped, so a symbol-rooted locale compared its `es.`-prefixed paths
  against nothing and scored 0%.

## [5.19.0] - 2026-08-09

### Added

#### 6 new tools surfacing previously unserved introspection (45 tools total)

An audit found five introspectors whose data never reached the tool
surface (three only served context files; `:autoload` and
`:active_support` were unreachable entirely), plus one nervous-system
gap nothing introspected. All six are now first-class tools, registered
automatically in both MCP and CLI:

- **`rails_get_i18n`** - default/available locales, backend, locale files with
  key counts, per-locale coverage vs the default locale, and fallbacks
  (data: `:i18n` introspector, previously serializer-only).
- **`rails_get_mailers`** - every ActionMailer class with its delivery actions
  and delivery method (data: `:jobs` introspector's mailer extraction,
  previously serializer-only). Filter with `mailer:"UserMailer"`.
- **`rails_get_engines`** - engines mounted in `config/routes.rb` with
  known-engine descriptions, plus loaded engine classes with route/model
  counts (data: `:engines` introspector, previously resource-only).
- **`rails_get_autoload`** - Zeitwerk vs Classic mode, autoloaders with
  collapsed/ignored dirs, autoload/eager-load paths, and custom inflections
  (data: `:autoload` introspector, previously unreachable).
- **`rails_get_active_support`** - concerns registry, deprecators,
  MessageVerifier/MessageEncryptor usage, tagged logging, subscribed
  `on_load` hooks, and cache store (data: `:active_support` introspector,
  previously unreachable).
- **`rails_get_env_config`** - per-environment configuration from
  `config/environments/*.rb`: notable toggles (`force_ssl`, `eager_load`,
  caching, log level, queue adapter, mailer delivery) and every config key
  each environment sets. Backed by the new **EnvConfigIntrospector**
  (40 introspectors total, wired into `PRESETS[:full]`; file-based, so it
  also works in the static tier). Config keys and values are read with
  `ConfigAssignmentListener`, so a multi-line value, an assignment nested in
  a conditional, and the `Rails.application.config.x = y` form all read
  correctly. The key list pages with `offset`/`limit`.

### Fixed

- **Engine-mounted MCP returns JSON-RPC errors instead of Rails 500s.**
  `McpController#handle` had no rescue around `handle_request` - a
  transport-level exception escaped into a generic Rails HTML 500, breaking
  the client's JSON-RPC loop. It now answers 500 with a JSON-RPC `-32603`
  body, mirroring `RailsAiContext::Middleware`.
- **Standalone HTTP transport survives transport exceptions.** The Rack
  lambda behind `rails-ai-context serve --transport http` let a
  `handle_request` exception propagate to rackup (dropped connection). It
  now returns the same JSON-RPC `-32603` body.
- **MCP resources honor `max_tool_response_chars` without breaking the JSON
  contract.** Static resource, model, and VFS routes payloads were emitted
  unbounded (a huge schema or routes table rode a single JSON-RPC frame).
  They now fit the cap by dropping whole elements from the data rather than
  slicing the serialized string, so a capped payload still parses as the
  `application/json` it is labeled. What was dropped is reported under a
  `_truncated` key, which also counts any over-long string value that had to
  be cut. New `RailsAiContext::JsonBudget` owns the reduction.
- **A committed SSE stream is no longer overwritten by the error handler.**
  `McpController#handle`'s rescue set a status, headers, and a JSON body on
  responses that were already on the wire - closing a stream commits it, so
  every streaming failure reached the rescue committed. Assigning a body
  there swapped the stream out from under the thread draining it, turning a
  truncated SSE response into a garbled one. Committed failures now re-raise
  to `ActionController::Live`, which logs them with a backtrace and closes
  the connection; uncommitted failures still get the JSON-RPC `-32603` body.
- **`server.json` tool count** said 38 while the gem served 39; now tracks
  the real count (45). A broken link to an internal checklist in
  `docs/INTROSPECTORS.md` replaced with a plain reference.

## [5.18.0] - 2026-08-09

### Added

- **Three new Prism listeners.** `ConfigAssignmentListener` reads
  `config.key = value` and `config.key.subkey = value` in initializers, matching
  the root anywhere in the chain so `Rails.application.config.assets.paths`
  resolves too. `ComponentStructureListener` reads ViewComponent and Phlex
  structure: `renders_one`/`renders_many`, slot methods, constant tables,
  `case @ivar` variant branching, and `CONST[@ivar]` indexing.
  `ClassDefinitionListener` reads class definitions with their superclass.
- **`docs/INTROSPECTORS.md` documents the listener catalogue**, how to add a
  listener, and when regex is the right tool instead of the AST.

### Changed

- **Auth, component, channel, controller, inflection and initializer reading
  moved from regex to the AST.** Devise and Doorkeeper settings, devise-jwt
  detection, ViewComponent and Phlex structure, Action Cable `identified_by` /
  `stream_from` / `stream_for` / `periodically`, `rate_limit` options, custom
  inflections, CORS origins, RSpec helper `include`s, `DatabaseCleaner.strategy`
  and model class detection are all read structurally now. Formatting that used
  to defeat the patterns (multi-line arguments, adjacent string literals,
  `%i[]` and `%w[]` forms) is read correctly.
- **A filter's `if:` condition reports the action it names.** A lambda has no
  literal value, so `if: -> { action_name == "create" }` used to surface as
  `[INFERRED]`; it now reads `action_name == "create"`. Same key, same type.
- **`rate_limit_parsed[:within]` no longer keeps a trailing comma.**
  `within: 1.minute, only: :create` returned `"1.minute,"` and now returns
  `"1.minute"`.
- **Initializer `setup_calls` sees more.** The old pattern only matched a line
  beginning with `config.`, so `Rails.application.config.x = y` and multi-line
  chains were missed.
- **Every remaining regex over Ruby source carries a note** saying why regex is
  right there: non-Ruby files, mixed-extension globs, vocabulary matching, or
  scope the listeners cannot see.

### Fixed

- **Dead namespace-tracking loop removed from `RakeTaskIntrospector`**, which
  walked every line of every `.rake` file and discarded the result.

## [5.17.0] - 2026-08-09

### Added

- **`config.query_allowed_columns`** exempts a column name from the built-in
  sensitive list used by `rails_query`. The rejection message told you to
  subtract from `query_redacted_columns`, which could never work: that list is
  unioned with a frozen suffix list, so an app with its own
  `oauth_applications.secret` had no way to query it.

### Fixed

- **Documented security behaviour now matches the code.** The ReDoS timeout on
  user-supplied regexes needs `Regexp.timeout`, which Ruby 3.1 does not have,
  so `SECURITY.md` no longer promises it unconditionally on a version the gem
  still supports. Layer 4 was documented as post-execution redaction; it has
  rejected the query outright since 5.8.1, which is what the doc now says.
- **`config.introspectors = %i[source]` no longer appears to be supported.**
  `SourceIntrospector` was listed in the introspector table but is
  infrastructure, not a registered introspector, so configuring it raised
  `ConfigurationError`.
- **Corrected documented defaults**, which had drifted: `sensitive_patterns` is
  27 patterns not 8, `excluded_middleware` 25 not 24, `excluded_filters` 5 not
  3, and the listener count is 21. `extra_app_paths` and
  `instrumentation_include_arguments` were undocumented.
- **Secondary database dumps report their own generated columns.** Parsing
  `db/queue_schema.rb` read generated columns from the primary `db/schema.rb`
  instead of the dump being parsed.
- **Polymorphic foreign keys no longer always report a missing index.** The
  compound check compared one joined string against two column names, so it
  could never match an existing index.
- **A column is no longer treated as indexed because a wider column name is.**
  Index matching compared substrings, so an index on `user_id` counted as
  covering `id`.

### Changed

- **schema.rb is read through one AST-backed reader.** `SchemaIntrospector`,
  `PerformanceIntrospector` and `ConventionIntrospector` each parsed the dump
  line by line with their own `create_table` regex; they now share
  `SchemaReader`, built on the existing `SchemaDslListener`, as do the static
  tier's table parse and the check-constraint, enum and generated-column
  reads that each walked the dump separately.
- **The static schema tier reports four things differently.** Where no live
  connection is available and `db/schema.rb` is parsed instead: a `t.references`
  or `t.belongs_to` column is reported by its foreign key name (`author_id`,
  not `author`), which is what the live tier has always reported; a column
  default written as a proc reports its source rather than being omitted; a
  default split across lines is picked up; and an expression index declared at
  the top level is flagged `expression: true`, as an in-table one already was.
- **`rails_validate`'s Rails-aware rules moved to `ValidateSemantics`.** The
  tool entry point kept syntax validation and orchestration; the 15 lint rules
  now live in their own class. Behaviour is unchanged.
- **`detail` has a type.** `DetailLevel` defines the three levels, their
  ordering and normalization. An unrecognised value now reads as `standard`
  rather than silently selecting whichever branch happened to be last.
- **Soft-delete detection prefers the schema.** A `deleted_at` column in the
  dump now drives the `soft_delete` convention, instead of matching the word
  anywhere in model source. Apps dumping `structure.sql` keep the old source
  match, and the `acts_as_paranoid` / `discard` macro check is unchanged.

## [5.16.2] - 2026-07-17

### Fixed

- **Standalone static tier works when installed via `gem install`.**
  `tool <name> --no-boot`, `tool <name> --help`, and `tool --list` outside
  an app all died with `cannot load such file -- active_support/...`. The
  RubyGems binstub eagerly activates the whole dependency tree, so the
  exe's framework-path strip left every rails-family spec still flagged as
  activated and `Gem.try_activate` refused to re-add the stripped paths.
  The exe now stashes the stripped specs and splices their load paths back
  at every app-less require site (Bundler-pinned paths still win after a
  boot). Verified through the real binstub in an empty directory, in an
  app whose Gemfile does not include the gem, and on the boot-failed
  static fallback.
- **Engine-mounted MCP survives mcp SDK 0.24.** The SDK's SSE writer now
  calls `stream.flush` after every event, and
  `ActionController::Live::Buffer` defines no `flush` - every SSE-mode
  `tools/call` through `mount RailsAiContext::Engine` 500'd on all
  supported Rails versions (the payload still arrived, then the request
  died). The controller now hands the transport a flush-capable stream.
  Verified with live curl sessions on booted Rails 7.1 and 8.1 apps.
- **Engine-mounted GET streams actually stay open.** The transport
  registers the server-push stream and returns; Live then closed the
  response as soon as the action returned, so the SSE channel died
  instantly, `notifications/tools/list_changed` could never be delivered,
  and (once held open) clients would have waited up to 30s for response
  headers. The action now commits headers immediately with an SSE comment
  and holds the thread until the transport or the client closes the
  stream. SETUP.md documents the one-thread-per-connected-client cost.
- **Helpers keep their namespaces.** `app/helpers/admin/dashboard_helper.rb`
  was reported as `DashboardHelper`, and looking it up by its real constant
  name `Admin::DashboardHelper` failed. Module names now derive from the
  path under `app/helpers` (`app/helpers/concerns` stays its own root,
  matching the railties autoload glob), and exact path matches win before
  basename fallbacks so a top-level helper is not shadowed by a namespaced
  one.
- **`rails_validate` checks qualified render targets in Ruby files.**
  `render partial: "posts/missing"` in a controller or service passed
  `level:"rails"` silently (the partial check only ran for ERB). Bare
  `render "posts/show"` keeps template semantics in Ruby files, so the
  controller template-render idiom is not false-flagged. Tool descriptions
  now state exactly which column references are checked
  (validates/permit/callbacks).
- **`rails_review_changes` describes untracked files.** New files rendered
  as empty headings (a fresh app right after `rails new` plus install
  showed 20 of them); they now read `_new file, N lines_`, and only the
  HEAD flow makes that claim (a committed-then-reverted file against an
  older ref reads `_no diff available_`).
- **Views resource resolves extension-less paths.** Reading
  `rails-ai-context://views/posts/index` now serves
  `posts/index.html.erb`; a same-named directory no longer defeats the
  lookup, and sensitive-file candidates are rejected so the
  not-found/not-allowed message split cannot act as an existence oracle
  for secrets placed under `app/views`.
- **Resource templates accept both URI schemes.** `rails://` and
  `rails-ai-context://` now both resolve for the controllers, views, and
  routes templates, and contents echo the URI the client requested.
- **`preset` output no longer scrambles under pipes** in either CLI:
  all framing (banner, separators, "Running:" labels) goes to stderr and
  stdout carries pure tool output.
- **Context files stop leaking internal tokens.** Architecture sections
  showed raw keys (`concerns_models`, `pwa`, `solid_queue`) next to
  humanized labels; every token the convention introspector emits now has
  a label. Stale doc counts corrected across README and docs (39 tools,
  25 doctor checks).

## [5.16.1] - 2026-07-12

### Fixed

- **Engine-mounted MCP works on Rails 7.0-7.2** (caught by the release e2e
  matrix minutes after 5.16.0 shipped; 8.x was unaffected). The MCP
  transport answers SSE-mode requests with a Rack 3 streaming body (a
  Proc); Rails 7.x's response buffer fed that Proc through Rack::ETag,
  which 500'd every `tools/call` through
  `mount RailsAiContext::Engine, at: "/mcp"`. `McpController` now includes
  `ActionController::Live` and pumps callable bodies through the live
  stream (enumerable bodies are joined to a plain string), verified with
  real curl MCP sessions against booted Rails 7.0, 7.1, 7.2, and 8.0 apps.

## [5.16.0] - 2026-07-12

### Fixed

- **HTTP engine mount works again.** `mount RailsAiContext::Engine, at: "/mcp"`
  500'd with `uninitialized constant McpController`: the engine is not
  namespace-isolated, so its route needed the fully-qualified
  `rails_ai_context/mcp#handle` controller path. Verified with a real curl
  MCP session (initialize + session-id + tools/call) against a booted app.
- **`config.custom_tools` is usable as documented.** Referencing an
  `app/mcp_tools/` class constant in the initializer aborted boot with
  `NameError` (app/ constants are not autoloadable while initializers run),
  and a class-name string crashed every CLI tool invocation with
  `undefined method 'tool_name' for an instance of String`. Entries may now
  be classes or class-name strings; strings resolve lazily after boot, and
  invalid entries are warn-skipped everywhere (server, CLI runner,
  TestHelper) instead of taking down unrelated tools. Docs and the
  initializer template now show the string form.
- **Mailers are no longer invisible in development.** `extract_mailers` read
  `ActionMailer::Base.descendants` without the eager-load fallback that
  channels already had, so every dev-mode run reported zero mailers
  (`ai:inspect`, context files, onboard).
- **TestHelper is self-sufficient.** `require "rails_ai_context/test_helper"`
  alone raised `uninitialized constant RailsAiContext::Tools` - the common
  case, since a `group: :development` install is never Bundler-required in
  the test environment. The helper now requires the gem core itself; docs
  explain custom-tool name lookup in the test environment.
- **`claude_max_lines` counts physical lines.** Dual MCP/CLI tool examples
  embed newlines inside single entries, so a default-capped CLAUDE.md could
  ship 161 real lines with no trim marker. The cap (and the trim) now apply
  to physical lines of the managed block.
- **turbo_map no longer flags correct wiring.** `broadcast_append_to post`
  against `turbo_stream_from @post` warned "no matching turbo_stream_from";
  stream matching now strips the ivar sigil before comparing.
- **frontend_stack's Turbo wiring line can actually render.** It read
  `turbo[:broadcasts]`/`[:frames]` - keys the introspector never emits
  (`model_broadcasts`/`turbo_frames`) - so the line was dead code for every
  app; callback-style `broadcast_*_to` calls are now also detected.
- **generate_test emits runnable tests for arg-taking scopes.** A scope like
  `scope :by_status, ->(s) { ... }` produced `Post.by_status` (ArgumentError
  at runtime); scope lambdas' required params are now captured through the
  AST layer and such scopes get an `assert_respond_to` test with a
  fill-in-the-args call site. Verified by running the generated file for real.
- **job_pattern keeps `wait:` in retry configuration.** One ordered regex
  dropped whichever of `wait:`/`attempts:` came first in `retry_on`; the two
  options are now scanned independently.
- **get_env skips comment lines.** `# ENV["WEB_CONCURRENCY"]` in the stock
  puma.rb comment was reported as a real environment variable.
- **diagnose omits an empty "Next Steps" section** instead of rendering a
  bare header when no file/method context was parsed.
- **analyze_feature lists jbuilder templates and record renders**
  (`render @post` / `render post`), matching what get_view reports.
- **service_pattern surfaces mailer dependencies** (`PostMailer.published_email`
  style calls) and recognizes `perform_now`.
- **README observability example reads `event.payload[:duration]`** - the
  bridge emits a zero-width event, so `event.duration` is always ~0ms.
- Singular/plural agreement in tool output ("1 result", "1 site",
  "1 broadcast", "1 line", "1 table", "1 controller", "1 migration file").
- edit_context's footer no longer suggests pasting the line-numbered block
  verbatim as an Edit old_string.
- **A syntax-broken model or controller file no longer kills the process in
  the runtime tier.** Eager loading aborts at the first bad file with a
  `SyntaxError` - a `ScriptError`, which sailed past every bare `rescue` and
  took down the MCP server mid-session and every model-touching rake task.
  Introspection now rescues `ScriptError` at the dispatch level, eager
  loading falls back to per-constant loading, and `discover_models`
  tolerates unloadable classes - one broken file costs exactly that file,
  matching the static tier's contract.
- **Standalone CLI no longer mixes framework versions.** The RubyGems
  binstub activates the newest installed railties before the app's
  Gemfile.lock pins its own, leaving newer framework paths in $LOAD_PATH:
  every generated fact reported the wrong Rails version (e.g. 8.1.3 for an
  8.0.5 app) with "already initialized constant" warnings polluting all
  output. The exe now strips Rails-family gem paths at startup; the app's
  bundle is the only framework source.
- **`--app-path` and `--environment` work after the tool name** (`tool
  schema --table notes --app-path /x`), matching the `--json`/`--no-boot`
  passthrough handling. Previously they were silently discarded and the
  command ran against the wrong directory.
- **structure.sql parsing: single-line CREATE TABLE statements** (the shape
  sqlite's `.schema` emits) no longer lose every column but the first;
  bodies are split on top-level commas before per-line parsing.
- **structure.sql parsing: foreign keys land on the right table.** The
  `ALTER TABLE ... FOREIGN KEY` regex could span statement boundaries and
  attribute a FK to whichever table had the first `ADD CONSTRAINT`.
- **structure.sql parsing: NOT NULL columns are no longer reported as
  nullable** (nullability was simply not extracted).
- **Runtime-only tools refuse in the static tier.** After a mid-boot
  failure, `runtime_info` and `query` ran against the half-initialized app
  and returned live, unmarked data contradicting the static-tier banner in
  the same response; both now answer `[UNAVAILABLE: static tier]` with the
  boot-failure reason. This also removes a raw NameError leak in
  runtime_info's Cache section and query's wrong `--skip-active-record`
  blame under `--no-boot`.
- **The static-tier banner carries the literal `[STATIC]` tag** that README
  and COMPATIBILITY.md promise.
- **doctor's "Secrets in .gitignore" check understands globs.** Rails 8.1
  generates `/config/*.key`; the substring check false-failed every default
  8.1 app and docked its readiness score.
- **model_details carries confidence tags**: `[VERIFIED]` on the runtime
  model header, per-scope `[VERIFIED]`/`[INFERRED]` from the AST layer
  (README promised tags this tool never rendered).
- **Route stats agree across generated context files.** CLAUDE.md counted
  all routes over app controllers while copilot-instructions counted all
  routes over all controllers ("35 across 1" vs "35 across 18"); every
  serializer now reports app routes across app controllers with the
  framework-inclusive total alongside.
- **get_routes counts engine mounts.** Verbless rack mounts (propshaft's
  `/assets`) vanished from both the app list and the excluded-framework
  count; the header now reports them explicitly.
- **Mongoid apps are detected from the Gemfile too** (previously only
  Gemfile.lock or config/mongoid.yml), so a fresh checkout without a
  lockfile gets honest Mongoid treatment instead of ActiveRecord answers.
- **`extra_app_paths` accepts entries ending in `/app`** (`custom/app`
  previously globbed `custom/app/app/models` and silently missed).
- **analyze_feature no longer invents model names** ("user, payment, order")
  on apps with zero models.
- **A missing schema is "unavailable", not "failed".** A greenfield app's
  `context` output framed the absent db/schema.rb as "introspection failed";
  absent data sources now use the `[UNAVAILABLE]` vocabulary.
- **conventions: `create!` flows are no longer attributed the save-and-branch
  skeleton**, zero-signal test files are no longer credited as pattern
  sources, and empty custom-directory descriptions drop the dangling dash.
- **get_config names the environment its values reflect** (cache store,
  queue adapter, and Action Cable differ per environment).
- **get_env skips ERB-only false positives from comments.**
- docs: TROUBLESHOOTING covers RubyGems' "Resolving dependencies..." stdout
  pollution of the MCP stdio stream and its fixes; a new doctor check ("MCP
  stdio hygiene") detects the condition by re-running gem activation the way
  an MCP client's binstub launch does.
- **Static schema answers include the implicit id primary key**, typed per
  the adapter in config/database.yml (bigint everywhere, integer on SQLite);
  composite-primary-key tables (`primary_key: [...]`) are left to their
  explicitly dumped columns instead of gaining a phantom id.
- **Static schema answers name their source dialect and migration state**:
  structure.sql parses report "Dialect", "Schema version" (from the
  schema_migrations insert tail), and the exact pending migration files;
  schema.rb parses report version plus files newer than it. Secondary
  database dumps compare against their own db/<name>_migrate directories.
- **A Mongoid app's context files no longer carry a blank "- Database:"
  line.** Its schema section is marked unavailable, and the stack lines
  rendered it anyway as `- Database:  -  tables`; a section marked
  unavailable is now left out.
- **doctor's "Secrets in .gitignore" check reads .gitignore the way git
  does**, checked against `git check-ignore`: a directory entry (`config/`)
  covers the files under it, a `!` negation counts (a re-included secret now
  fails the check), a dir-only entry such as `!*/` applies only to
  directories, and on a case-insensitive filesystem a differently cased
  entry counts, as core.ignorecase does.
- **get_turbo_map no longer counts comments or method definitions as
  broadcasts.** A broadcast name in a comment, a trailing one included, is
  not a call, and a comment inside a multi-line call no longer changes the
  stream or target read from it. A definition named after a broadcast
  method is not a call either: on any receiver (`def self.`, `def User.`,
  `def self::`), after `private` or `private_class_method`, or several on
  one line.
- **job_pattern no longer reads retry options from comments.**
  `retry_on X # attempts: 3 was flaky` reported `attempts: 3` as real retry
  config.
- **One invalid UTF-8 byte in a source file no longer breaks a scan.**
  `SafeFile.read` scrubs invalid bytes; before, the first regex over such a
  file raised, which could make `get_turbo_map` fail outright.

### Changed

- Standalone `doctor` writes its report to stdout (previously stderr), so
  `doctor > report.txt` captures it; update scripts that redirected `2>`.
- Custom tools resolved through the CLI are now validated as `MCP::Tool`
  subclasses, matching what the MCP server has always enforced; duck-typed
  tool classes that only ever worked via `rails-ai-context tool` are
  warn-skipped with the reason.

## [5.15.0] - 2026-07-11

### Added

- Static tier: `serve` and `tool` fall back to source-file analysis when the
  app cannot boot, instead of exiting. Routes (new `config/routes.rb` Prism
  walker), models, controllers, schema, and migrations answer statically;
  other sections report `[UNAVAILABLE]` with the reason; every response
  carries a tier banner.
- CLI flags: `--no-boot` (serve/tool), `--app-path` (all app-reading
  commands), and `--environment` (all commands).
- `[STATIC]` and `[UNAVAILABLE: <reason>]` confidence tags.
- structure.sql parsing is dialect-aware: MySQL (backticks, inline
  KEY/CONSTRAINT definitions, ENGINE trailers) and SQLite (quoted
  identifiers, IF NOT EXISTS) now parse; output gains a `dialect` key.
- Shape-aware discovery: models and controllers are found in packwerk
  `packs/`, in-repo `engines/`, and configured `extra_app_paths`.
- Multi-database schema dumps (`db/*_schema.rb`, `db/*_structure.sql`)
  reported under `secondary_databases`.
- Mongoid detection: honest `[UNAVAILABLE]` schema signal and basic static
  model extraction (fields, embeds, store_in) for Mongoid apps.
- API-only apps get explicit "not applicable" answers from view/frontend
  tools instead of empty listings.
- **Loud Rails 9 warning in the standalone CLI.** In-Gemfile installs already
  fail Bundler resolution against Rails 9 (`railties < 9.0`); the standalone
  CLI has no such check, so it used to boot silently against an untested
  Rails version. It now prints a stderr warning naming the installed Rails
  version and pointing at checking for a newer gem release.
- **`docs/COMPATIBILITY.md`** publishes the supported-version matrix, the CI
  version grid, the RUNTIME/STATIC tier contract with the confidence-tag
  vocabulary, and a shape-by-introspector matrix that cites the spec or QA
  run proving every cell.

### Changed

- Boot failure in `tool`/`serve` no longer exits 1; it degrades to the
  static tier with a stderr notice. `doctor` keeps requiring a bootable app.
- CI runs Rails 8.x on Ruby 3.2 again. The exclusion assumed Rails 8
  required Ruby 3.3+; both railties 8.0.5 and 8.1.3 declare
  `required_ruby_version >= 3.2.0`.

### Fixed

- `config.auto_mount = true` set in a user initializer now takes effect
  (the middleware initializer ran before user initializers loaded).
- `prism` and `concurrent-ruby` are now capped below their next majors
  (`< 2.0`, `< 3.0`) instead of an open-ended floor.
- A syntax error in one model file now costs exactly that model - the rest
  of the models section, and every other section, still answers normally
  (verified end-to-end in the static tier).

## [5.14.0] - 2026-07-11

### Added

- **New `rails_get_api` tool (CLI: `api`)** exposing the API-layer introspection that was previously invisible on demand: API-only mode, serialization strategy (Jbuilder templates, serializer classes), GraphQL, versioning, rate limiting, OpenAPI specs, CORS, and pagination. On API-only apps the API layer was the least-served layer while six view tools returned nothing; this closes that gap. Tool count is now 39.
- **`doctor --strict`** exits 1 when any check fails, giving CI a real gate. Default behavior is unchanged: doctor is a readiness report and exits 0.
- **`rails_generate_test` scaffolds tests that pass out of the box.** Generated controller tests use the app's real routes, fixtures, and strong params; destroy tests create a fresh record instead of deleting a fixture row other fixtures hold foreign keys on; create/update params mutate values for columns backed by a unique index (a fixture's own value would collide). Verified by running the generated tests for real on scaffold HTML and API-only JSON controllers.

#### Boot resilience

- **Friendly boot-failure diagnostics.** Every CLI command (`tool`, `doctor`, `serve`, `context`, etc.) now boots the host app through `BootManager`, which catches `StandardError` and `ScriptError` alike. When the app can't boot -- a missing ENV var, an unreachable database or Redis, a syntax error in an initializer -- the CLI prints a one-line cause plus common-cause hints and exits 1, instead of a raw Thor backtrace. Boot is bounded by a 60-second timeout so a hanging initializer fails loudly rather than wedging the process; the timeout is configurable via `RAILS_AI_CONTEXT_BOOT_TIMEOUT`. A timed-out boot gets a dedicated message naming the configured limit and how to raise it, instead of the stdlib's `Timeout::Error: execution expired`. Set `DEBUG=1` for the full backtrace. `doctor` on an app that fails to boot appends one line noting it needs a bootable app to run its checks.
- **stdout quarantine on every stdio launch path.** The stdio MCP transport carries JSON-RPC on stdout, so anything the host app prints while booting (initializer `puts`, deprecation warnings) used to corrupt the handshake and leave the client reporting a dead server. `OutputGuard` now redirects `$stdout` to `$stderr` for the duration of boot on every stdio launch path -- the `rails-ai-context serve` binary, the `rails ai:serve` rake task, and standalone mode. It also reopens file descriptor 1 onto `$stderr`'s target for that duration, so writes through the `STDOUT` constant (which bypass the `$stdout` global) and subprocess output inherited on fd 1 are caught too; only a descriptor duplicated before boot starts stays out of reach.
- **Unexpected tool errors return in-band MCP error results instead of protocol errors.** Every registered tool's `call` is now wrapped so an unhandled exception produces an `isError: true` tool response (error class, origin line, and a recovery hint) rather than escaping to the MCP SDK, which turned it into a JSON-RPC -32603 protocol error that most AI clients silently swallow. Exceptions that still escape at the SDK level get a stderr backtrace via a new `exception_reporter`.
- **Aggregate tools flag partial context.** `rails_get_context` and `rails_onboard` append a "Partial context" note listing which introspectors failed when any did, so an AI client can tell missing data from empty data. The note is appended after the truncation decision, so it survives response truncation instead of being cut off with the rest of the body.
- **Generated MCP configs launch the quarantined CLI command.** All 5 generated config formats (Claude Code, Cursor, VS Code, OpenCode, and Codex CLI) now point at `bundle exec rails-ai-context serve` instead of `bundle exec rails ai:serve`, so new installs get stdout quarantine from before `Bundler.require` runs. `rails ai:serve` still works and now quarantines its own boot output too.

### Fixed

- Introspector fault isolation no longer crashes when `Rails.logger` is nil (early-boot rake tasks, engine dummy apps). The failure-logging call that the rescue exists to protect now falls back to `$stderr` via `RailsAiContext.log_warn` instead of raising `NoMethodError` on a nil logger.
- `BaseTool.abstract!` now works when called on a subclass. It read `registry_mutex` and `descendants` off `self`, but those are ivars set on `BaseTool` itself -- a subclass has no ivar storage of its own to read them from, so the call raised `NoMethodError` on the nil mutex. It now reaches back to `BaseTool` explicitly.
- Custom tools that subclass `RailsAiContext::Tools::BaseTool` must accept a `server_context:` keyword (or `**kwargs`) in `self.call` -- the MCP dispatch now always passes it.
- **The install generator no longer crashes on non-interactive stdin.** Thor's `ask` returns `nil` on EOF (piping fewer answers than prompts, or `< /dev/null`), and the very next `.strip` call raised `NoMethodError`. Every prompt now goes through `ask_safe`, which treats EOF the same as an empty answer -- each prompt's existing default-handling logic takes it from there. A new `--defaults` flag skips every prompt outright for CI/scripted installs.
- **`rails-ai-context --version` and `-v` work**, not just the `version` subcommand -- Thor only recognized the bare subcommand by default.
- **Presets share one definition.** The rake task (`rails 'ai:preset[name]'`) and the CLI (`rails-ai-context preset name`) used to define their own, different tool lists under the same preset name. Both now read from `RailsAiContext::Presets::DEFINITIONS`, the single source of truth. The `migration` preset's old tool list called `migration_advisor` with an invalid `action` and `validate` with no files -- both require a caller-supplied target and only emitted errors on a healthy app; it now runs `get_schema`, `runtime_info`, and `performance_check` with zero arguments, matching what `architecture` and `debugging` already did correctly.
- **`rails_performance_check` no longer claims "Your app looks good!" when a category or model filter is hiding issues elsewhere.** A zero count under a filter now says so explicitly and points back at the unfiltered call, instead of implying the whole app is clean.
- **`rails_get_view`'s render map now detects the Rails 7+ bare local-variable render form** (`render article`, as the default scaffold generates), not just `render "partial"` and `render @article`. The scan excludes keyword-argument hashes (`render json:`, `render partial:`, ...) so it doesn't misread those as local-variable renders.
- **`rails_get_view` accepts a full repo-relative path** (e.g. `app/views/layouts/mailer.html.erb`) in addition to the documented app/views-relative form -- previously a genuinely-existing file read as "not found" solely because of which convention the caller used.
- **`rails_analyze_feature` no longer substring-matches unrelated identifiers.** `feature:"post"` used to pull in ActionMailbox's `postmark` ingress route because `"postmark".include?("post")` is true. Matching is now word-boundary aware (with basic singular/plural handling), so `post` still matches `posts`, `post_comments`, and `PostsController`, but not `postmark`.
- Empty-result "not found" responses no longer end with a dangling `Available:` line when there's nothing to list (`rails_get_concern`, and any other tool built on the shared `not_found_response` helper).
- `rails_get_partial_interface`'s "not found" suggestion list no longer lists the same partial twice when it exists under two extensions (e.g. `_article.html.erb` and `_article.json.jbuilder` both display as `articles/article`).
- A non-numeric `RAILS_AI_CONTEXT_BOOT_TIMEOUT` value now falls back to the default with a stderr warning instead of raising a raw `ArgumentError` that surfaced as a Thor backtrace on `doctor`, `inspect_app`, and `watch`.
- **`rails_get_conventions`'s create-action and read-only-page skeletons now reflect what's actually detected**, instead of a hardcoded `current_user`-based template labeled with real controller names regardless of whether any auth pattern existed. They're built from the union of flow parts actually matched, and only reference `current_user` when a permission or auth check was really found.
- **`rails_analyze_feature`'s test counts are accurate again.** `discover_tests` counted the bare words `it`/`test`/`should` anywhere in a file's text, including comments and prose. It now counts line-anchored `test`/`it`/`specify` declarations and `def test_*` methods, matching how `rails_get_test_info` already counted correctly.
- **CLI and rake tool failures exit non-zero.** `rails-ai-context tool NAME` and `rails 'ai:tool[NAME]'` used to exit 0 even when the tool itself reported failure (`isError: true`); both now exit 1 in that case, and `--json` output gains an `error` key so scripts can check it without parsing text. An unrecognized `rails-ai-context` subcommand also exits 1 instead of Thor's default 0. The "unknown tool" error message points at whichever `--list` invocation actually works for the caller (CLI vs rake) instead of always suggesting the CLI-only flag, and a blank tool-name query no longer produces an arbitrary "Did you mean" suggestion.
- Routine MCP protocol errors (unknown tool, invalid params) now log as a single quiet line instead of a 10-line backtrace; only genuinely unhandled exceptions still get the full backtrace.
- **Install generator output is honest about install mode and idempotency.** Generating context files for multiple selected AI-tool formats no longer reports the shared `AGENTS.md` trio as both written and unchanged in the same run. `.rails-ai-context.yml` writes report Created/Updated/unchanged consistently across the generator, standalone `init`, and the `ai:context` rake task. `.codex/config.toml` (which embeds a machine's Ruby PATH/GEM_HOME) is now flagged as local and added to `.gitignore` instead of told to commit it. Generated context files reference the `rails-ai-context` CLI binary instead of rake tasks on standalone installs, detected via a Gemfile.lock scan for the gem's own spec line.
- Seven tool-output and doctor accuracy fixes from live QA: `rails_get_gems` points the Solid Queue config hint at `config/queue.yml`/`config/recurring.yml` (checked at runtime) instead of `config/solid_queue.yml`, which Rails 8's generator never writes; `doctor`'s gitignore check distinguishes a missing `.gitignore` file from a missing entry; `rails_get_model_details` no longer renders a bare "Key instance methods" heading when every candidate method was filtered out as an association accessor; `rails_onboard`'s route total shares dedup logic and prefix config with `rails_get_routes` instead of disagreeing with it; CLI `tool --list` truncates descriptions with an ellipsis instead of mid-word; `tool --list` falls back to loading the gem standalone when there's no app to boot; and `doctor`'s introspector-health message computes the tool count it compares against dynamically instead of hardcoding it.
- **Tools stay truthful on API-only apps.** `rails_get_frontend_stack` reports "No frontend stack detected" instead of a lone "TypeScript: disabled" line implying a JS frontend exists. `rails_get_turbo_map` reports that Turbo isn't installed when `turbo-rails` isn't in `Gemfile.lock`, instead of an empty broadcast/subscription report. `rails_get_context`'s instance-variable cross-check recognizes ivars rendered via `render json: @foo`/`render xml: @foo` (which have no view template to cross-reference), and swaps "used in view" language for "used in response" on API-only apps; the generated CLAUDE.md/AGENTS.md workflow guide swaps its view-editing walkthrough for a JSON-endpoint walkthrough on the same apps. `app/models/concerns` and `app/controllers/concerns` are only reported as in-use patterns when they contain a real Ruby file, not just the `.keep` placeholder a fresh `rails new` leaves behind. `rails_get_conventions`'s create-action skeleton now emits `render json:` (and `render json: @record.errors`) instead of an HTML redirect when the app's create actions render JSON directly, not just via a scaffold's `respond_to` JSON branch.
- **MySQL/Trilogy adapter parity.** Rails 8's default MySQL adapter reports `adapter_name` as "Trilogy", not "Mysql2", so every `/mysql/`-only regex dispatch silently fell through to unsafe or degraded fallbacks -- `rails_query`'s read-only transaction and statement timeout, `rails_runtime_info`'s table sizes, and the database-stats introspector now all match `/mysql|trilogy/i`. `rails_query`'s `SHOW`/`DESCRIBE`/`EXPLAIN` are exempted from row-limit appending (invalid syntax after those statements) and from column-name-based redaction (MySQL's `DESCRIBE` returns a literal "Key" column that isn't secret data); `EXPLAIN` on MySQL forces `FORMAT=TRADITIONAL` so parsing doesn't depend on the server's default explain format.
- **Pending-migrations detection works again.** All three call sites (`rails_runtime_info`, `doctor`, the migration introspector) guarded on `respond_to?(:pending_migrations)`, which is never true on any currently supported Rails version, and fell back to an `ActiveRecord::Migrator.new` signature that raises on Rails 7.0+ -- it always reported zero pending migrations. A shared `MigrationStatus` helper now walks `migration_context.open.pending_migrations`, the same path Rails uses for its own "migrations are pending" error page; the file-based fallback also reads the schema version from `db/structure.sql`'s trailing `schema_migrations` insert, so `:sql`-format apps get correct results instead of always reporting zero.
- `migration_advisor`'s locking advice is now adapter-aware instead of always suggesting Postgres-only `algorithm: :concurrently` and two-step foreign key validation on every adapter.
- The generated tool-usage guide names `db/structure.sql` instead of `db/schema.rb` in its "don't read this file" guidance on apps configured with `schema_format = :sql`.
- Fixed the remaining "N indexes"/"N files" pluralization misses: `rails_get_schema`'s summary view now says "1 column, 1 index" and `rails_get_conventions`'s directory structure says "1 file", matching the singular/plural handling already applied to table, issue, and test counts.
- The CLI `preset` command's banner now uses a plain hyphen instead of an em dash, matching the rake task's output, and its per-tool "Running:" headers print to stdout (the same stream as the tool's own output) instead of stderr, so `2>&1` captures stay in order.
- The install generator no longer emits raw terminal escape sequences (cursor hide/show, line clears) when stdin or stdout isn't a real terminal (`rails generate rails_ai_context:install < /dev/null`, captured CI logs). Thor's line editor now falls back to its plain, escape-free reader outside a genuine interactive TTY session.
- **The generated initializer no longer crashes `bin/rails test` on path:/git: Gemfile installs scoped to `group :development`.** Bundler evaluates a path:/git: gemspec in-process during dependency resolution in every environment, so `require_relative "lib/rails_ai_context/version"` defines a VERSION-only stub `RailsAiContext` module even in environments where `Bundler.require` correctly skips the gem. The initializer's `if defined?(RailsAiContext)` guard was satisfied by that stub and called `.configure` on it anyway, raising `NoMethodError`. The guard now also checks `RailsAiContext.respond_to?(:configure)`; re-running the install generator upgrades an existing initializer's bare guard in place, and `doctor` warns when one is still on the old guard.
- **`DEBUGGER__::TrapInterceptor` no longer shows up as a model concern.** The `debug` gem, default in Rails 7.0+ Gemfiles, prepends this module onto `Kernel`, so it appeared in every model's ancestors. It's now excluded the same way other framework-internal modules are.
- **The `rails-ai-context://routes/{controller}` MCP resource returns real routes.** It filtered a flat `:routes` list that the route introspector never emits (routes are grouped under `:by_controller`), so every read returned an empty array. It now reads the real shape, merges the controller name back into each entry, and dedupes PUT/PATCH update pairs into one `PATCH|PUT` entry so the resource reports the same counts as the routes tool.
- MCP resource contents use the spec field name `mimeType` instead of snake_case `mime_type`.
- **Rails-internal routes are excluded correctly.** The route introspector guarded on `route.respond_to?(:internal?)`, but `ActionDispatch::Journey::Route` exposes the flag as a plain `internal` attribute, so the guard never matched and Rails' info/mailers/welcome routes leaked into route listings as "framework routes". The tool and the MCP resource now agree on route counts, and the routes header notes how many framework routes were excluded.
- **`.mcp.json` content is stable across entry points.** The standalone `init` wrote `rails-ai-context serve` while the in-Gemfile generator and `ai:context` rake task wrote `bundle exec rails-ai-context serve`, so alternating commands rewrote the file on every run. All writers now derive the command from the detected install mode.
- **`rails_validate` failures exit non-zero.** A failed validation ("0/1 files passed", real Prism diagnostics) is now an MCP error result, so the CLI exits 1 and CI can gate on it; passing validations still exit 0. `rails_query`'s genuine SQL execution errors (unknown column, syntax error) get the same treatment, while policy guardrail messages ("Blocked: contains UPDATE") remain informational at exit 0.
- `rails-ai-context preset bogus` exits 1 with the available-presets list instead of exiting 0.
- **`rails_get_conventions` renders the status symbol actually detected in the app's controllers** (`:unprocessable_content` on Rails 7.1+ scaffolds) instead of hardcoding `:unprocessable_entity` in a skeleton labeled "Detected in".
- `rails_get_frontend_stack` reads the introspector's real output keys, so the Framework and Testing lines (React/Vue/Jest and friends) render again; they had been silently dropped for every app.
- `rails_search_code` marks match lines with a `>` prefix and indents context lines, so matches are distinguishable in captured output; a legend line explains the markers.
- `rails_diagnose` classifies an undefined method on a model by checking the model's real associations and columns, reporting "no association or column named X" instead of the generic nil-reference guidance.
- `rails_review_changes` no longer leaks git's raw "fatal: not a git repository" stderr line above its own friendly message when run outside a repository.
- The config tool lists every file in `config/initializers/`, not just the gem's own initializer.
- CLI copy is install-mode aware everywhere: `tool --list`, per-tool help, unknown-tool errors, and the generated git pre-commit hook show only invocation forms that exist in the current install (standalone installs have no rake tasks). The `tree` command shows the binary name as its root and `inspect` under its public name.
- Assorted output honesty from the final QA sweep: onboard only recommends `bin/dev` when the app has one, names the real queue adapter instead of mentioning Sidekiq on non-Sidekiq apps, labels implicit `belongs_to` validations as such, and pluralizes counts correctly; the view tool omits its "Directories with views:" enumeration when there are none; the standalone `facts` command matches the rake task's singular/plural forms and prints `_none_` instead of a bare Associations header; `rails_get_partial_interface` no longer lists ERB block parameters (`|form|`, `|error|`) as partial locals.

## [5.13.0] - 2026-07-10

### Added

- **Ruby 3.1 and Rails 7.0 are now supported.** `required_ruby_version` drops to `>= 3.1.0` and the `railties` floor to `>= 7.0`, widening the test matrix to Ruby 3.1-4.0 x Rails 7.0-8.1. Rails 7.0 is exercised on Ruby 3.1, its only supported pairing (7.0 predates official Ruby 3.2+ support). Reaching parity required:
  - A vendored `Data.define` backport (`lib/rails_ai_context/polyfill/data.rb`) for the value objects `Doctor::Check`, `SchemaHint`, and `HydrationResult`. `Data` is a Ruby 3.2+ class; the shim is inert on 3.2+ (guarded on `Data.respond_to?(:define)`) and activates only on 3.1, preserving keyword construction, the `super`-forwarding custom initialize, frozen instances, and value equality.
  - `rails_search_code` no longer passes the Ruby 3.2+ `timeout:` keyword to `Regexp.new` on Ruby 3.1, where it raised `TypeError: no implicit conversion of Hash into String` and broke every search. The per-pattern ReDoS timeout is applied only when the runtime supports it (`Regexp.respond_to?(:timeout)`); 3.1 builds the pattern without it.
  - Every version-sensitive Rails call in the 39 introspectors was already `respond_to?`/`defined?`-guarded or rescue-wrapped, so no introspector changed to run on Rails 7.0.
  - The dev/test Gemfile pins `sqlite3 ~> 1.4` on Rails 7.0 (whose adapter predates the sqlite3 2.x line) and always loads `logger` (concurrent-ruby 1.3.5 dropped the implicit `require "logger"` that Rails < 7.1 relies on at boot).

## [5.12.1] - 2026-07-10

### Fixed

- `rails_query` no longer fails on MySQL with `Transaction characteristics can't be changed while a transaction is in progress`. `execute_mysql` issued `SET TRANSACTION READ ONLY` inside `conn.transaction`, but Rails materializes the lazy `BEGIN` before the first in-block statement, so MySQL (error 1568) rejected the SET on every call -- a 100% failure rate for plain queries and `explain: true`. The SET now runs before the transaction opens; without `GLOBAL`/`SESSION` scope it applies only to the next transaction, which the query transaction immediately consumes, so the read-only guard still holds and nothing leaks onto the pooled connection. PostgreSQL (where `SET TRANSACTION` applies to the current transaction) and SQLite are unaffected. (#89)
- The static `schema.rb` parser now recognizes the PostgreSQL `timestamptz` and `tsvector` column types. `t.timestamptz` and `t.tsvector` columns were dropped from the parsed schema because the DSL listener's column-type set omitted them, so schema-backed tools under-reported columns on Postgres apps using `timestamp with time zone` or full-text search vectors. (#88)

## [5.12.0] - 2026-06-29

### Fixed

Live-usage audit of the full MCP surface (all 38 tools over stdio + HTTP, the CLI tool runner, and the 9 resources / 5 resource templates) against a real Rails 8 app surfaced 15 correctness and edge-case defects, now fixed:

- **`rails_get_schema` (and every schema-backed tool) now reads the live database.** The schema introspector treated `ActiveRecord::Base.connected?` as "is a DB reachable", but that is `false` on a freshly booted server before any query runs, so it silently fell back to static `schema.rb` parsing -- which omits the implicit `id` primary key and reports schema.rb-approximate types. It now probes the connection (`SELECT 1`) and uses live column metadata, falling back to static parsing only when the database is genuinely unreachable. `rails_get_model_details`, `rails_get_context`, `rails_get_controllers` schema hints, and `rails_analyze_feature` all benefit.
- **`rails_get_view`** resolves a logical `controller/action` path (e.g. `posts/index`) to its template instead of reporting "View not found" for a file it then lists in the same hint.
- **`rails_diagnose`** classifies Ruby 3.4+ `undefined method 'x' for an instance of Y` errors (and other bare, class-prefix-less messages) by inferring the exception class from the message signature.
- **`rails_get_turbo_map`** now reports `.turbo_stream.erb` response templates and their stream actions. Apps using the common scaffold-style Turbo Stream pattern no longer show "No Turbo Streams or Frames detected".
- **`rails_get_partial_interface`** detects implicit object/collection render sites (`render @post`, `render post`, `render @posts`), not just explicit `render "posts/post"` calls.
- **`rails_get_controllers`** and **`rails_analyze_feature`** no longer list an inherited `before_action` twice (once as inherited, once from the reflection-derived full chain).
- **`rails_runtime_info`** "Table Sizes" lists real application tables instead of SQLite internal objects (`sqlite_schema`, `sqlite_autoindex_*`, `sqlite_sequence`) and index b-trees that were crowding out the app tables.
- **`rails_get_gems`** strips the platform suffix from versions (`sqlite3 2.9.5`, not `sqlite3 2.9.5-x86_64-linux-musl`) on multi-platform lockfiles.
- **`rails_get_test_info`** falls back to `Gemfile.lock` to report the test framework (minitest/rspec) when no `test/` or `spec/` directory exists yet, instead of "unknown".
- **`rails_get_frontend_stack`** no longer renders a literal `[]` for empty state-management data.
- **`rails_onboard`** reports the app route count instead of pairing the framework-inclusive total with the app-controller count ("14 app routes across 3 controllers", not "46 routes across 3 controllers").
- **MCP resources** return a proper `-32602 Resource not found: <uri>` for unknown URIs and blocked paths instead of a generic "Internal error" with the URI stripped (on `mcp >= 0.20`; older mcp keeps prior behavior). Path traversal and sensitive-file access remain blocked.
- **CLI `--json`** flag is honored in any position (`tool NAME args --json`), not only before the tool name.
- **CLI presets** (`architecture`, `debugging`, `migration`) now chain tools that produce useful output with zero arguments, instead of calling tools whose required arguments were never supplied.
- **Standalone/zero-config CLI on Ruby 3.4+** no longer crashes with `Gem::LoadError: already activated psych 5.4.0, but your Gemfile requires psych 5.3.1` (or the equivalent for `date`). The standalone executable pre-activates Ruby 3.4's newer default-gem versions before the app's `Bundler.setup` runs; it now clears those pre-activated specs first so Bundler activates the versions the app resolves. No-op under `bundle exec` (in-Gemfile mode is unaffected).

## [5.11.2] - 2026-06-16

### Fixed

- CLI tool runner now reads tool input schemas via `MCP::Tool::InputSchema#to_h` instead of the `#schema` accessor that `mcp` 0.20.0 removed. `rails-ai-context tool ...` and `rails 'ai:tool[NAME]'` no longer raise `undefined method 'schema'` when the bundle resolves `mcp` to 0.20.0+. `to_h` exposes the same `properties` and `required` the runner reads across the supported `mcp` range (`>= 0.8, < 2.0`), so no version pin is needed. (#85)

## [5.11.1] - 2026-05-24

### Fixed

- E2E MCP HTTP protocol spec sends `initialize` once per session instead of per-test, fixing compatibility with newer `mcp` gem versions that reject duplicate initialization.

## [5.11.0] - 2026-05-24

### Changed

#### Prism AST migration: all introspectors now use structural code extraction

Every introspector that scans `.rb` files has been migrated from regex-based pattern matching to Prism AST-based structural extraction. This is a zero-regression internal refactor -- all introspector outputs are verified identical via side-by-side comparison, 2257 unit tests, 119 E2E tests, and live validation against a production-scale Rails 8.1 app (39/39 introspectors, 41/41 tool invocations, 0 failures).

**What changed internally:**

- **`SourceIntrospector.walk(path, listener_map)`** -- new generic API that accepts any combination of listener classes or Proc factories, enabling ad-hoc AST extraction without modifying the core dispatcher. Supports both `Class` values (instantiated via `.new`) and `-> { Instance }` lambdas for configurable listeners.
- **11 new listener classes** for patterns beyond the original 7 model-level listeners:
  - `GenericMacroListener` -- configurable no-receiver call detector (handles most Rails DSL patterns including `self.method` calls)
  - `ChainedCallListener` -- method calls with receivers (`.variant()`, `.includes()`, `.create()`)
  - `VariantCallListener` -- ActiveStorage variant detection
  - `MailboxRoutingListener` -- ActionMailbox routing + lifecycle callbacks
  - `MiddlewareConfigListener` -- `config.middleware.use/insert_before/insert_after/unshift`
  - `EnvAccessListener` -- `ENV["KEY"]` / `ENV.fetch("KEY")` with block-default detection
  - `MountListener` -- `mount Engine, at: "/path"` (both keyword and hash-rocket syntax)
  - `RakeTaskDslListener` -- `namespace`/`desc`/`task` with deps and args (handles string + symbol deps)
  - `GemfileDslListener` -- `gem`/`group`/`source` with group-scope tracking
  - `SchemaDslListener` -- `create_table`/`t.type`/`t.index`/`add_foreign_key`/`create_enum`/`check_constraint`
  - `MigrationDslListener` -- `create_table`/`add_column`/`add_index`/`rename_column`/`add_reference` and 6 more actions
- **28 introspectors converted**: ActiveStorage, ActionText, ActionMailbox, Middleware, ActiveSupport, Auth, Security, Controller (all 9 regex blocks including strong params, filters, rescue_from, rate_limit, respond_to, turbo_stream), Convention, Turbo, MultiDatabase, Performance, Job, Model, Component, View, Api, AssetPipeline, DevOps, Env, Gem, RakeTask, Engine, Seeds, Test, Schema, Config.
- **181 regex patterns intentionally remain** in categories where Prism cannot help: non-Ruby files (JS/TS/ERB/Haml -- 78), keyword/content matching (22), config assignments (15), runtime SQL/YAML (25), and complex partial patterns (41).

**What didn't change:**

- All introspector output formats are identical. No consumer-facing API changes.
- All 38 MCP tools work exactly as before.
- Runtime reflection paths (ActiveRecord, Rails config, I18n, etc.) are untouched.
- Non-Ruby file scanning (YAML, JSON, ERB, JS, Procfile, Dockerfile, Gemfile.lock) is untouched.

**Why this matters:**

- Regex scanning matches patterns in comments, strings, and dead code. AST extraction only matches actual code structure -- fewer false positives.
- Multi-line declarations that broke regex (e.g., `devise` with 9 modules across 3 lines, `before_action` with complex `only:`/`except:` constraints) are now parsed correctly by Prism.
- The `AstCache` provides thread-safe LRU caching of parse results, so repeated walks of the same file are free.
- New listeners are composable -- introspectors mix and match listeners via `SourceIntrospector.walk(path, { key: Listener })` without coupling.

#### Tests

- 2257 unit examples (up from 2154), 0 failures
- 119 E2E examples, 0 failures
- 47 edge-case tests for controller, auth, and security AST conversions
- 10 listener edge-case tests (block-syntax ENV defaults, string rake deps, insert-with-index middleware, hash-rocket mounts, complex gem lines)
- Side-by-side regression comparison: all 39 introspector outputs verified identical between old regex and new AST code

### Fixed

- Avoid false-positive route helper warnings when `rails_validate` sees locally defined Ruby methods ending in `_path` or `_url` (#83, thanks @curi).
- Preserve newline-separated staged file names in the generated pre-commit validation hook (#83).

## [5.10.0] - 2026-04-20

### Added

#### 8 new introspectors closing framework coverage gaps

An audit of the Rails framework surface identified 9 areas where introspection was missing or partial. This release ships the 8 introspectors needed to close them (the 9th - the query interface - was already covered by `:conventions` via `load_async` / `.async_*` scanning). All are wired into `PRESETS[:full]`. The gem now exposes **39 introspectors** (up from 31).

- **`InitializerIntrospector` (`:initializers`).** Enumerates `Rails.application.initializers` - every initializer's name, owner, declared `before:` / `after:` ordering edges, and the `source_location` of its block. Also summarizes each `config/initializers/*.rb` file (initializer count + the top `config.*` setters it touches) so AI can jump straight to user-owned boot code.
- **`AutoloadIntrospector` (`:autoload`).** Zeitwerk presence, both `Rails.autoloaders.main` and `.once` with their collapsed dirs + ignored paths + root dirs, raw `autoload_paths` / `autoload_once_paths` / `eager_load_paths`, the resolved `eager_load` boolean, plus custom inflection rules extracted from `config/initializers/*.rb` (`inflect.acronym` / `.plural` / `.singular` / `.irregular` / `.uncountable` / `.human`). Paths are root-relative.
- **`ConnectionPoolIntrospector` (`:connection_pool`).** Per-database adapter config: `pool`, `checkout_timeout`, `idle_timeout`, `reaping_frequency`, `prepared_statements`, `advisory_locks`, replica flag, role, connection-handler pool counts per role (`:writing` / `:reading`), and automatic shard selector detection (Rails 7.1+ `ActiveRecord::Middleware::ShardSelector`). Complements `:database_stats` (which only returns row counts).
- **`ActiveSupportIntrospector` (`:active_support`).** Covers ActiveSupport runtime surface other introspectors leave untouched: Concerns in `app/**/concerns/` (with `ActiveSupport::Concern` / `included do` / `class_methods do` flags), `Rails.application.deprecators` registry keys, MessageEncryptor + MessageVerifier usage scan across `lib/` + `app/`, TaggedLogging configuration (`config.log_tags` + initializer-based `ActiveSupport::TaggedLogging.new`), active on-load hooks, and cache-store options.
- **`CredentialsIntrospector` (`:credentials`).** Default `config/credentials.yml.enc` + every per-env `config/credentials/<env>.yml.enc`, master-key source resolution (`env:RAILS_MASTER_KEY` / `file:config/master.key` / `missing`), `config.require_master_key` flag, arbitrary encrypted configs (`config/<name>.yml.enc` pairs), and top-level credential **key names only** - decrypted hash is inspected for `.keys` and nothing more. A regression spec asserts no known credential value appears in the output.
- **`SecurityIntrospector` (`:security`).** Framework-level security controls `auth_introspector` doesn't cover: `config.force_ssl`, SSL options (HSTS `expires` / `subdomains` / `preload`, `redirect`, `secure_cookies`), `config.hosts` + `host_authorization` options, `ContentSecurityPolicy` directives (including `report_only`), `PermissionsPolicy` directives, CSRF config (`protect_from_forgery` declaration, `per_form_csrf_tokens`, `forgery_protection_origin_check`), cookie session options (`:key`, `:secure`, `:httponly`, `:same_site`, `:domain`, `:path`, `:expire_after`), and Rails 7.2+ `allow_browser` calls per controller.
- **`ObservabilityIntrospector` (`:observability`).** `ActiveSupport::LogSubscriber.log_subscribers` catalog (class + namespace), full `ActiveSupport::Notifications` subscriber registry walked via `@string_subscribers` / `@other_subscribers` / legacy `@subscribers` (handles Rails 7.0/7.1/8.x variants - grouped by pattern with subscriber count + sample class name), `ActionDispatch::ServerTiming` middleware detection + `config.server_timing` flag, Rails 8.1 `event_reporter` availability, log level + tags + `colorize_logging`, and a static catalog of 60+ canonical Rails event names across 10 subsystems (`action_controller`, `action_view`, `active_record`, `active_job`, `action_mailer`, `action_mailbox`, `action_cable`, `active_support`, `active_storage`, `railties`).
- **`EnvIntrospector` (`:env`).** Curated catalog of 30+ Rails-related ENV vars (core, server, bundler, assets, boot, secrets, database, cache, deploy, platform, observability, testing) partitioned into `set` / `unset`. Safe vars (`RAILS_ENV`, `RAILS_MAX_THREADS`, `PORT`, etc.) return their value. Sensitive vars (`SECRET_KEY_BASE`, `RAILS_MASTER_KEY`, `DATABASE_URL`, `REDIS_URL`, `KAMAL_REGISTRY_PASSWORD`, etc.) return `redacted: true` only - the value never leaves the process. Also scans `config/`/`app/`/`lib/` for app-specific `ENV["X"]` / `ENV.fetch("X")` references beyond the catalog.

#### Why these specifically

Each covers an area the audit flagged as uncovered. Partially covered areas (initializer filenames, Zeitwerk presence, CurrentAttributes, Solid Trifecta, the `credentials_configured` boolean, CORS/CSP/force_ssl, N+1 anti-patterns, puma/procfile) are preserved - the new introspectors complement rather than replace existing ones.

#### Preset wiring

All 8 are in `PRESETS[:full]`. None are in `PRESETS[:standard]` - they're framework-runtime data most valuable in `full` mode where full context outranks boot speed. `config.introspectors.size` for `:full` is now `39` (from `31`). The configuration spec was updated accordingly.

### Changed

#### Tests

Every new introspector ships with a unit spec under `spec/lib/rails_ai_context/introspectors/*_introspector_spec.rb`, plus an orchestrator-level assertion in `spec/lib/rails_ai_context/introspector_spec.rb` that all 8 keys land in the context hash, plus a real-Rails-app e2e spec at `spec/e2e/nervous_system_introspectors_spec.rb` (8 examples, run via `E2E=1`). Specs assert shape guarantees, error absence, category-specific invariants, and the `CredentialsIntrospector` / `EnvIntrospector` specs include explicit sentinel-value leak assertions (a secret is injected, then the output hash is searched for the sentinel string). The full non-e2e suite runs **2154 examples, 0 failures**.

### Fixed

#### post-review hardening

Three parallel code reviews (security/data-leak, Rails-version correctness, project invariant compliance) surfaced the following issues, all addressed in this release:

- **`ObservabilityIntrospector#detect_event_reporter` crashed on Rails 8.1.** The original code called `reporter.tagged` without a block to read "registered tags". `ActiveSupport::EventReporter#tagged` delegates unconditionally to `TagStack#with_tags(&block)` which `yield`s - a blockless call raises `LocalJumpError`. The outer `rescue` caught it and returned `{ available: false }`, which silently misreported Rails 8.1 apps as lacking the event reporter and dropped the `subscriber_count` too. The `entry[:tags]` line was removed; `tagged` is stack-scoped context, not an introspectable keyspace. `subscriber_count` is still reported.
- **`ObservabilityIntrospector#extract_subscribers_from_notifier` had dead code.** A "legacy `@subscribers` (array)" fallback claimed to support Rails 7.0, but Rails 7.0 already used `@string_subscribers` + `@other_subscribers`. The flat `@subscribers` ivar hasn't existed since Rails ≤ 5.x, so the branch was unreachable across the entire 7.1 / 7.2 / 8.0 CI matrix. Removed. Also: the `subscriber_raw_pattern` helper now unwraps `ActiveSupport::Notifications::Fanout::Subscribers::Matcher` one level deep so Regexp-pattern subscribers surface as `"pattern.source"` instead of `"#<…::Matcher:0x…>"`.
- **`CredentialsIntrospector` leaked paths via `e.message`.** Both the top-level `rescue` and `inspect_default_credentials`'s rescue returned `{ error: e.message }` in the output hash. OS-level errors (`Errno::EACCES`, `Errno::ENOENT`) and OpenSSL decryption failures include absolute paths with the OS username in their message - credentials-adjacent data that shouldn't leave the process. Both rescues now return `{ error: "…failed", exception_class: e.class.name }`; `e.message` stays in the `ENV["DEBUG"]`-gated stderr log where it's fine. New regression specs inject a `Errno::EACCES` with a path containing `/Users/alice/secret/master.key` and assert neither `"/Users/alice"` nor `"alice/secret"` appears anywhere in the output.
- **`EnvIntrospector` classified `BUNDLE_PATH` and `BUNDLE_GEMFILE` as safe-to-return.** Both are absolute filesystem paths that usually contain the OS username (e.g. `/Users/alice/.bundle`). Flipped to `safe: false` so only presence is reported, matching the treatment of other path-containing vars (`DATABASE_URL`, `REDIS_URL`, etc.).
- **`ActiveSupportIntrospector` + `EnvIntrospector` had non-deterministic directory walks.** Both called `Dir.glob(...).first(2000)` to cap traversal on large monorepos, but `Dir.glob` ordering is filesystem-dependent, so the selected 2000-file slice could differ run-to-run. Both now call `Dir.glob(...).sort.first(2000)`, matching the `.sort` already used by the other new introspectors.
- **Spec-coverage gaps on ivar-derived paths.** The reviewers flagged that three silently-failing paths had no assertions: initializer `:source` capture (via `@block.source_location`), connection_pool `:pool_config` shape, and the `@other_subscribers` Regexp-pattern branch in the Fanout walk. All three now have targeted assertions - a silent drift if any of these ivars is renamed upstream will now fail CI.

## [5.9.1] - 2026-04-20

### Fixed

#### `GetConcern` missed plural concern names (#78)

Thanks to [@johan--](https://github.com/johan--) for the report and fix.

`rails_get_concern`'s includer search built its include-pattern regex via `String#classify`, which singularizes its input. Concerns with intentionally plural module names - `WorksheetImports`, `PaperTrailEvents`, `SoftDeletables`, etc. - got demodulized to `WorksheetImport` and the `include WorksheetImports` line in the model never matched. The tool reported no includers even when the concern was in use.

Switched to `String#camelize`, which normalizes case (so lowercase input like `plan_limitable` → `PlanLimitable` still works) **without** singularizing. This also restores consistency with the three other `.camelize` calls already used in `get_concern.rb` for the same "file basename / module name → class name" conversion. Covered by a new spec in `get_concern_spec.rb` that exercises the plural-name case end-to-end.

#### internal invariant compliance

- **`validate.rb` now routes all Prism parses through `AstCache`.** The Ruby syntax validator was calling `Prism.parse_file` directly and the ERB + semantic-visitor paths `Prism.parse` on string input, bypassing the cache entirely for the first and violating the "all Prism parses must flow through `RailsAiContext::AstCache`" invariant for all three. Now uses `AstCache.parse(path)` for on-disk sources (picking up the existing size-cap + content-hash caching) and `AstCache.parse_string(source)` for synthetic strings. Note: `AstCache.parse` enforces a 5 MB `MAX_PARSE_SIZE` cap; Ruby files above that size fall through the existing `rescue` to the `ruby -c` subprocess validator, which returns errors but not Prism warnings - a graceful degradation that affects only pathologically large source files.
- **`Listeners::BaseListener` uses `Confidence::INFERRED` constant.** Replaced three hardcoded `"[INFERRED]"` literals in `extract_first_symbol`, `extract_key`, and `extract_value` with `RailsAiContext::Confidence::INFERRED`. Value is identical; constant reference prevents drift if the marker string is ever versioned.
- **Diagnostic `$stderr.puts` in `rescue` blocks now `ENV["DEBUG"]`-gated.** 12 previously-unconditional stderr writes across `tools/diagnose.rb` (5), `tools/review_changes.rb` (4), and `serializers/stack_overview_helper.rb` (3) were logging under normal operation whenever an optional context-enrichment step failed. These were never visible to most users but polluted stderr in MCP/CLI logs. Now silent unless `DEBUG=1`, matching the convention used everywhere else in the gem.

### Added

- **Prism-discipline regression spec** (`spec/lib/rails_ai_context/ast_cache_discipline_spec.rb`). Scans every `lib/**/*.rb` file (excluding `ast_cache.rb`) for direct `Prism.parse` / `Prism.parse_file` / `Prism.parse_string` calls and fails if any are found. Prevents re-introduction of the bypass that `validate.rb` had.

## [5.9.0] - 2026-04-16

### Security

#### Round 3

Pre-release audit of **every** `Dir.glob` call site across the 38 tools. The file-read hardening (realpath, containment and sensitive-file checks) was enforced on caller-supplied paths, but glob-sourced paths were reading file content without the same hardening. A symlink pre-planted inside `app/services/`, `app/jobs/`, `app/helpers/`, `app/models/`, `app/controllers/`, `app/views/`, or `app/` (pointing at `config/master.key`) would have leaked secret contents through tool output.

- **`BaseTool.safe_glob_realpath` + `BaseTool.safe_glob`** added as shared helpers. Every glob-sourced file read now passes through this filter: realpath + separator-aware containment + `sensitive_file?` recheck on the realpath. Broken symlinks, sibling-directory bypasses, and sensitive-pattern matches return `nil` and are skipped.

- **`get_service_pattern`, `get_job_pattern`, `get_helper_methods`** - glob+read on `app/services/`, `app/jobs/`, `app/helpers/` plus nested `find_callers` / `find_enqueuers` / `find_view_references` / `detect_framework_helpers`. All hardened.

- **`analyze_feature`** - 10 glob sites across `discover_services`, `discover_jobs`, `discover_views`, `discover_tests`, `discover_test_gaps`, `discover_channels`, `discover_mailers`, `discover_env_dependencies`. All hardened.

- **`get_conventions`** - glob+read on controllers (convention detection), services (listing), locales, controllers (UI-language detection), tests (pattern detection). All hardened.

- **`get_turbo_map`** - glob+read on models, controllers/services/jobs/channels, and two view scans. All hardened.

- **`get_env`** - glob+read on `app/config/lib` for ENV scans, `app/` for HTTP-client detection, and `app/config/lib` for prefix-matched ENV vars. All hardened. Removed redundant pre-realpath `sensitive_file?` now that `safe_glob` checks post-realpath.

- **`get_test_info`** - glob+read on `test/**/*_test.rb` for Devise detection, `test/fixtures` and `spec/fixtures` for fixture parsing. Hardened.

- **`generate_test`** - glob+read on `spec/**/*_spec.rb` or `test/**/*_test.rb` for pattern detection. Hardened.

- **`get_stimulus`** - glob+read on `app/views/**/*.{erb,html.erb}` for `data-controller` usage. Hardened.

- **`onboard`** - glob of `app/services/` for service name extraction (basename only). Hardened for consistency even though no content is read.

- **`search_code`** (ruby-fallback path) - the pre-realpath `sensitive_file?` check did not catch a symlink `app/models/innocent.rb → config/master.key` because the relative path looked safe. Now goes through `safe_glob` which rechecks on the realpath.

- **`job_introspector.rb:205`** - bare `rescue` (catching `Exception`, including `Interrupt`/`SystemExit`) replaced with project-standard `rescue => e` + DEBUG logging guard.

- **14 new regression specs** covering every newly-hardened tool with a symlink-to-master.key PoC + 5 edge cases for the `safe_glob_realpath` helper (sibling bypass, broken symlinks, sensitive realpath, separator awareness, in-tree passthrough).

#### Round 2

Eleven additional vulnerabilities and defense-in-depth gaps found by multi-round adversarial code review. All discovered post-v5.8.1 - **users on 5.8.x should upgrade**.

- **MySQL executable-comment bypass of `BLOCKED_FUNCTIONS`.** `strip_sql_comments` stripped `/*! ... */` (MySQL version-conditional comments) along with regular block comments. MySQL *executes* content inside `/*! ... */`, so `SELECT /*!50000 LOAD_FILE('/etc/passwd') */ AS x` passed all validation. **Fix:** unwraps executable comments (preserves inner content for checker visibility) before the block-comment strip. Belt-and-suspenders: also runs `BLOCKED_FUNCTIONS` against the raw SQL before any stripping.

- **`execute_explain` bypassed READ ONLY transaction and statement timeout.** The EXPLAIN path called `conn.select_all(explain_sql)` directly instead of routing through `execute_postgresql`/`execute_mysql`/`execute_sqlite`. PostgreSQL `EXPLAIN (FORMAT JSON, ANALYZE)` actually executes the query plan - an attacker could hold a DB connection indefinitely and bypass the read-only guard. **Fix:** routes through adapter-specific safety wrappers.

- **`read_logs` C1 sibling-directory bypass.** Bare `real.start_with?(File.realpath(root))` matched `/var/app/myapp_evil` against `/var/app/myapp`. **Fix:** separator-aware containment (`real == base || real.start_with?(base + File::SEPARATOR)`).

- **`read_logs` TOCTOU window.** Resolved the realpath for the containment check, then opened the original `path` for reading. Symlink swap between check and open leaked arbitrary files. **Fix:** returns and reads from the realpath.

- **`read_logs` missing post-realpath sensitive recheck.** A symlink `log/credentials.log -> ../config/master.key` resolves to a path still under Rails.root, passing containment. Without `sensitive_file?` on the realpath, `tail_file` read the secret. **Fix:** added post-realpath `sensitive_file?` recheck.

- **VFS `resolve_view` existence-oracle side channel.** `File.exist?` ran before `sensitive_file?`, so two distinct error messages ("View not found" vs "sensitive file") revealed whether `.env` / `master.key` existed inside `app/views/`. **Fix:** early `sensitive_file?` check before any filesystem stat.

- **`get_partial_interface` existence-oracle side channel.** `candidates.find { |c| File.exist?(c) }` stat'd candidates before any sensitive check on the caller-supplied `partial` string. Same oracle as the VFS fix. **Fix:** early `sensitive_file?` check in `call`.

- **`get_view` `list_layouts` missing all security rules.** Iterated `Dir.glob` results with no realpath containment, no sensitive recheck, and no size gate. A symlink `layouts/leak.key -> ../../config/master.key` leaked secrets in the `full` detail branch. **Fix:** full 5-rule file-reading pattern per file.

- **`get_view` `read_view_content` missing all security rules.** Called `SafeFile.read` after a bare `File.exist?` with no containment, no sensitive recheck, and no size cap. **Fix:** full 5-rule file-reading pattern with `max_file_size` gate.

- **`get_concern` `show_concern` path traversal.** `name.underscore` does not sanitize `../`, so `name: "../../config/initializers/devise"` read arbitrary `.rb` files under Rails.root. The proposed fix in the IDOR variant would have been a security downgrade. **Fix:** early traversal/null-byte/absolute-path rejection, early `sensitive_file?`, per-candidate realpath + separator containment, post-realpath sensitive recheck.

- **`get_concern` `list_concerns` symlink escape.** `Dir.glob` results passed to `SafeFile.read` with no realpath containment or sensitive recheck. **Fix:** per-file 5-rule pattern.

### Fixed

#### Cursor chat agent didn't detect rules

Real user report during release QA: the Cursor IDE's chat agent didn't pick up rules written only as `.cursor/rules/*.mdc`, even when the rule declared `alwaysApply: true`. Cursor has **two** rule systems and the chat-agent composition path still consults the legacy `.cursorrules` file in many current builds.

`CursorRulesSerializer` now writes **both**: `.cursor/rules/*.mdc` (newer format with frontmatter / glob scoping / agent-requested triggers) AND a plain-text `.cursorrules` at the project root (legacy fallback, parsed verbatim by every Cursor build). Newer clients read the mdc files; older / chat-mode clients read `.cursorrules`. No behavior change for users who already relied on the mdc format.

The `.cursorrules` content goes through the **same** `CompactSerializerHelper#render_compact_rules` pipeline as `CLAUDE.md`, so both files convey identical project context - header, stack overview, key models, gems, architecture, commands, rules, and the MCP tool guide. Drift between the two files is no longer possible short of a manual divergence (regression spec enforces parity).

`.cursorrules` is **wrapped in `<!-- BEGIN/END rails-ai-context -->` markers** via the new `SectionMarkerWriter` module - same convention as `CLAUDE.md`, `AGENTS.md`, and `.github/copilot-instructions.md`. Pre-existing user content above or below the marker block survives every `rails ai:context` regeneration. Three regression specs cover the three branches: no-file → write markers; existing-without-markers → prepend gem block; existing-with-markers → replace only the gem block.

`FORMAT_PATHS[:cursor]` in the install generator now includes `.cursorrules` so re-install cleanup covers both files when a user removes Cursor from their selection. Regression specs added in `cursor_rules_serializer_spec.rb` and `in_gemfile_install_spec.rb` (e2e) verify both files are produced and the legacy file is plain text without frontmatter.

#### Round 3 follow-ups (post-quad-agent review)

- **`safe_glob_realpath` rescue widened.** Previously rescued only `Errno::ENOENT` and `Errno::EACCES`. Circular symlink chains (think `node_modules/@scope/*` cycles or developer-crafted loops) raise `Errno::ELOOP`; path components exceeding `NAME_MAX` raise `Errno::ENAMETOOLONG`. Both now rescued - return `nil` to skip the entry - preserving the invariant that every introspector wraps errors.

- **Install generator `CONFIG_SECTIONS` gained 3 sections.** Several user-facing config options existed in `Configuration::YAML_KEYS` but had no commented-out template line in the generated `config/initializers/rails_ai_context.rb`. Added "Database Query Tool" (`query_timeout`, `query_row_limit`, `query_redacted_columns`, `allow_query_in_production`), "Log Reading" (`log_lines`), and "Hydration" (`hydration_enabled`, `hydration_max_hints`) sections so in-Gemfile installs surface every supported knob.

### Added

- **`preset` command** - composite multi-tool workflows from CLI and rake. `rails ai:preset[architecture]` runs `analyze_feature` + `dependency_graph` + `performance_check` in one call. Also: `debugging` (logs + review + validate) and `migration` (schema + migration_advisor + validate). Available via both `rails-ai-context preset architecture` and `rails 'ai:preset[architecture]'`.

- **`facts` command** - concise schema facts summary. `rails ai:facts` / `rails-ai-context facts` prints tables with column/index/FK counts, model associations, key dependencies, and architecture patterns. Single command replaces 3+ MCP tool calls for quick context loading.

- **Validation pre-commit hook** - optional during `rails generate rails_ai_context:install`. Prompts to install a `.git/hooks/pre-commit` hook that runs `rails ai:tool[validate]` on staged `.rb` and `.erb` files. Catches hallucinated columns and schema drift before commit. Respects existing hooks and `--no-verify`.

#### E2E harness (`spec/e2e/`)

Real `rails new` → install → exercise → teardown against a fresh Rails application in a tmpdir. Covers the three install paths (in-Gemfile, standalone, zero-config), every CLI tool, the install generator, all 5 AI-client config files, and the MCP JSON-RPC protocol over both stdio and HTTP transports. Excluded from the default `rspec` run - opt-in via `E2E=1` or the new rake tasks.

- **`spec/e2e/in_gemfile_install_spec.rb`** - Path A (Gemfile entry + `rails generate rails_ai_context:install`). Verifies generator idempotency, per-AI-client config file validity, every built-in tool callable via both `bin/rails ai:tool[name]` and `bundle exec rails-ai-context tool name`, plus the `version`/`doctor`/`inspect` subcommands.

- **`spec/e2e/standalone_install_spec.rb`** - Path B (`gem install rails-ai-context` into an isolated GEM_HOME, no Gemfile entry, then `rails-ai-context init`). Verifies the Bundler-stripped `$LOAD_PATH` restoration logic actually works on a real app.

- **`spec/e2e/zero_config_install_spec.rb`** - Path C (gem install, no init, no generator). Verifies the CLI works from pure defaults against any Rails app without any project-side setup.

- **`spec/e2e/mcp_stdio_protocol_spec.rb`** - spawns `rails-ai-context serve` as a subprocess and walks the full JSON-RPC 2.0 handshake: `initialize` → `notifications/initialized` → `tools/list` → `tools/call`. Verifies every registered built-in tool is advertised in `tools/list` with a rails_-prefixed name, description, and inputSchema.

- **`spec/e2e/mcp_http_protocol_spec.rb`** - spawns `rails-ai-context serve --transport http` on a random free port and sends `Net::HTTP` POST requests with JSON-RPC payloads. Verifies the HTTP transport returns the same tool registry and tool-call responses as stdio. Handles the Streamable HTTP requirements: `Accept: application/json, text/event-stream` header + `Mcp-Session-Id` round-trip from initialize.

- **`spec/e2e/empty_app_spec.rb`** - every built-in tool must handle a Rails app with no scaffolds, no models, no custom routes. Catches "tool crashes when introspecting an empty greenfield app" - the moment a developer is most likely to install rails-ai-context.

- **`spec/e2e/tool_edge_cases_spec.rb`** - malformed CLI inputs: unknown tool name, unknown parameter, missing required parameter, oversized string (10 KB), invalid enum value, fuzzy-match recovery, nonexistent target. Each case must produce structured user-facing errors, never an unhandled exception or signal.

- **`spec/e2e/concurrent_mcp_spec.rb`** - two parallel `rails-ai-context serve` subprocesses against the same Rails app. Verifies independent initialize responses, identical tool registries, and that simultaneous `tools/call` invocations don't cross-talk (response id matches request id per client).

- **`spec/e2e/postgres_install_spec.rb`** - Postgres adapter coverage for the `rails_query` tool's adapter-specific code paths: `SET TRANSACTION READ ONLY`, `BLOCKED_FUNCTIONS` regex against `pg_read_file`, `dblink`, `COPY ... PROGRAM`, and DDL rejection. Skipped locally unless `TEST_POSTGRES=1`; runs unconditionally in CI which spins up a Postgres 16 service container.

- **`spec/e2e/massive_app_spec.rb`** - 1500-model stress test. Programmatically generates a single migration with 1500 `create_table` statements and 1500 corresponding `ApplicationRecord` subclass files (rails-g-scaffold × 1500 would take 30+ min; direct file writes take seconds). Runs representative tools (`schema`, `model_details`, `routes`, `context`, `onboard`, `analyze_feature`, `get_turbo_map`, `get_env`) against the massive fixture and asserts: no signal, exit < 2, stdout non-empty, response size < 2 MB (tools must truncate - uncapped output overwhelms AI client context). Also verifies `rails_get_schema --table thing_0750s` finds a table in the middle of the range, proving schema introspection walks beyond the first page.

Rake tasks: `bundle exec rake e2e` (full), `rake e2e:in_gemfile`, `rake e2e:standalone`, `rake e2e:zero_config`, `rake e2e:mcp`.

CI: `.github/workflows/e2e.yml` runs on push to main + workflow_dispatch (separate from `ci.yml` so the 30-min job doesn't fail-stop the per-commit matrix). Matrix covers Ruby 3.3 + 3.4 across Rails 7.1, 7.2, 8.0, 8.1, and includes a Postgres 16 service container so the SQL-query and adapter-specific code paths are exercised on every push.

### Changed

- All documentation examples, tool descriptions, code comments, and test fixtures now use generic Rails terminology (`PostsController`, `publishable?`, `posts/index.html.erb`) instead of app-specific references. Affects README, GUIDE, CLI, RECIPES docs, tool_guide_helper serializer, 6 MCP tool description strings, CHANGELOG, demo scripts, and 3 spec files.

## [5.8.1] - 2026-04-15

### Security

Four exploitable vulnerabilities across `rails_query`, the VFS URI dispatcher, and the instrumentation bridge, plus six defense-in-depth hardening issues. All discovered by security and deep code-review passes conducted during v5.8.1 pre-release verification. None were known at the v5.8.0 release - **users should upgrade immediately**.

- **SQL column-aliasing redaction bypass (exploitable).** Post-execution redaction in `rails_query` operated on `result.columns` (the DB-returned column names), which the caller controls via aliases and expressions. `SELECT password_digest AS x FROM users` returned raw bcrypt hashes. Same for `SELECT substring(password_digest, 1, 60) FROM users` (column named `substring`), `SELECT md5(session_data) FROM sessions`, `SELECT CASE WHEN id > 0 THEN password_digest END FROM users`, and subqueries that re-project the sensitive column. **Fix:** moved enforcement to pre-execution in `validate_sql`. Any query that textually references a column name in `config.query_redacted_columns` OR the hard-coded `SENSITIVE_COLUMN_SUFFIXES` list (password_digest, encrypted_password, password_hash, reset_password_token, api_key, refresh_token, otp_secret, session_data, secret_key, private_key, etc.) is now rejected. Users with a legitimately non-sensitive column matching one of these names can subtract from `config.query_redacted_columns` in an initializer. **8 bypass scenarios covered by new specs.**

- **Arbitrary filesystem read via database functions (exploitable).** `rails_query` did not block PostgreSQL's `pg_read_file`, `pg_read_binary_file`, `pg_ls_dir`, `pg_stat_file`, `lo_import`/`lo_export`, `dblink`, MySQL's `LOAD_FILE`, `SELECT ... INTO OUTFILE/DUMPFILE`, or SQLite's `load_extension`. These are SELECT-callable (so they pass the `BLOCKED_KEYWORDS` scanner and `SET TRANSACTION READ ONLY`) but give the caller a filesystem and shared-library-load primitive - completely bypassing the gem's `sensitive_patterns` allowlist by pivoting through the database process. PoC: `SELECT pg_read_file('/etc/passwd')`, `SELECT pg_read_file('config/master.key')`. **Fix:** added a `BLOCKED_FUNCTIONS` regex and `BLOCKED_OUTPUT` pattern that reject any query referencing these built-ins. **10 function-specific specs added.**

- **`sensitive_patterns` default list expanded.** The v5.8.0 default list covered `.env`, `.env.*`, `config/master.key`, `config/credentials*.yml.enc`, `*.pem`, `*.key` but missed common secret locations. v5.8.1 adds `config/database.yml`, `config/secrets.yml`, `config/cable.yml`, `config/storage.yml`, `config/mongoid.yml`, `config/redis.yml`, `*.p12`, `*.pfx`, `*.jks`, `*.keystore`, `**/id_rsa`, `**/id_ed25519`, `**/id_ecdsa`, `**/id_dsa`, `.ssh/*`, `.aws/credentials`, `.aws/config`, `.netrc`, `.pgpass`, `.my.cnf`.

- **`get_edit_context` now re-checks `sensitive_file?` after realpath resolution.** The initial check ran on the caller-supplied string; a symlink inside `app/models/` pointing at `config/master.key` previously passed the basename check and fell through to `File.read`. The post-realpath check blocks this.

- **`validate` now enforces `sensitive_file?`.** The validate tool had no sensitive-file check at all. Even though its output is limited to error messages (not raw content), it still leaked file existence/size and ran readers on secret files. Now denied with an `access denied (sensitive file)` error.

- **`BaseTool.sensitive_file?` has direct spec coverage for the first time.** The security boundary behind every file-accepting tool had zero direct tests in v5.8.0 - 36 new specs added covering the Rails secret locations, the v5.8.1 expanded pattern list, private keys and certificates, case-insensitivity, basename-only matching, and custom pattern configurations.

- **VFS `resolve_view` sibling-directory path traversal (exploitable).** The `rails-ai-context://views/{path}` URI resolver used bare `String#start_with?` on the realpath without a `File::SEPARATOR` suffix check. `/app/views_spec/secret.erb` matched `/app/views` as a prefix, so a symlink inside `app/views/` pointing at a sibling directory escaped containment and returned arbitrary file content. **Fix:** changed the containment check to `real == base || real.start_with?(base + File::SEPARATOR)`. Also added a `sensitive_file?` realpath check mirroring the v5.8.1 `get_edit_context` fix, so `.env`/`.key` symlinks inside `app/views/` are rejected. **2 new regression specs covering both PoCs.**

- **Instrumentation bridge leaks raw tool arguments to ActiveSupport::Notifications subscribers (exploitable).** `Instrumentation.callback` forwarded the MCP SDK's full data hash to `ActiveSupport::Notifications.instrument`. The SDK's `add_instrumentation_data(tool_name:, tool_arguments:)` includes raw tool inputs - so every Rails observability subscriber (Datadog, Scout, New Relic, custom loggers) received `rails_query`'s raw SQL, `rails_get_env`'s env var names, and `rails_read_logs`'s search patterns unredacted. The response-side redaction each of those tools carefully implements did nothing for the request side. **Fix:** introduced `Instrumentation::SAFE_KEYS` (`method`, `tool_name`, `duration`, `error`, `resource_uri`, `prompt_name`) - only those fields are forwarded. Users who need arguments in observability can set `config.instrumentation_include_arguments = true` in an initializer (taking on the redaction obligation). **3 new regression specs.**

- **Instrumentation subscriber failures could crash tool calls (exploitable).** The MCP SDK's `instrument_call` invokes our callback from an `ensure` block. Any exception raised inside the callback (e.g. a custom subscriber bug, a Datadog client losing connection) would propagate out of `ensure` and overwrite the tool's actual return value - effectively failing every tool call whenever any subscriber was broken. **Fix:** wrapped the `Notifications.instrument` call in a `rescue => e` block. Subscriber failures now log to stderr under `DEBUG=1` instead of corrupting tool responses. **1 new regression spec.**

- **`analyze_feature` caps per-directory file scans at 500 files.** `discover_services`, `discover_jobs`, and `discover_views` previously ran unbounded `Dir.glob` + `SafeFile.read` on every match, which on large monorepos could read thousands of files per call. Matches the existing cap used by `discover_tests`. Tool output notes when the cap was hit so the AI agent knows to narrow its feature keyword.

### Added

#### Configuration

- **`config.instrumentation_include_arguments`** (default `false`) - controls whether raw tool arguments are forwarded to `ActiveSupport::Notifications` subscribers. See the Security section above for the opt-in risk.

### Changed

#### Performance - Hot-Path Optimization

- **`cached_context` TTL short-circuit.** The hot path of every tool call ran `Fingerprinter.changed?` on every hit, which walks every `*.{rb,rake,js,ts,erb,haml,slim,yml}` file in `WATCHED_DIRS` plus (for path:-installed users) every file in the gem's own lib/ tree - doing an `mtime` stat per file. Measured at ~12ms per call in dev-mode path installs, ~0.5ms in production. Since LiveReload fires `reset_all_caches!` on actual file-change events, stale-cache risk during a short TTL window is already covered. **Fix:** skip the fingerprint check entirely when within the TTL window. When TTL expires, re-fingerprint; if unchanged, bump the timestamp and reuse the cached context (avoiding a 31-introspector re-run).

- **Fingerprinter gem-lib scan memoized.** For users who install the gem via `path:` (common for gem contributors, monorepos, the standalone dev workflow), the fingerprinter was walking 123 gem-lib files on every tool call. Memoized at class level with a `reset_gem_lib_fingerprint!` hook that `BaseTool.reset_cache!` and LiveReload invoke.

- **Measured result:** `cached_context` hot-path benchmark dropped from **11.77ms to 0.199ms** per call - a **~59x speedup** on dev-mode path installs. In-Gemfile / production users see a smaller but still meaningful improvement (0.77ms → 0.199ms).

#### CI release matrix synced to PR matrix

- `.github/workflows/release.yml` test matrix was still on the old Ruby `3.2/3.3/3.4` × Rails `7.1/7.2/8.0` grid even though `ci.yml` was expanded to cover Ruby 4.0 and Rails 8.1 in v5.8.0. Now synced - release-time testing matches PR-time testing across all 12 combos, including the #69 reporter's environment (Ruby 4.0.2 + Rails 8.1.3).

#### Test coverage

- **2004 examples, 0 failures** (was 1928 in v5.8.0, +76 new regression tests across the security + hardening + empty-schema + VFS + instrumentation + review-pass fixes).

### Fixed

#### schema.rb empty-file wrinkle

- `SchemaIntrospector#static_schema_parse` returned `{ error: "No db/schema.rb, db/structure.sql, or migrations found" }` when `db/schema.rb` existed but contained zero `create_table` calls (common on freshly-created Rails apps between `db:create` and the first migration). Now returns `{ total_tables: 0, tables: {}, note: "Schema file exists but is empty - no migrations have been run yet..." }`.

#### Pre-release review pass (rounds 2 and 3)

Five additional issues found during multi-round cold-eyes security and correctness review after the initial hardening pass.

- **`search_code` sibling-directory path traversal.** `rails_search_code`'s `path` parameter used `real_search.start_with?(real_root)` without a `File::SEPARATOR` suffix - the same bypass class as the original VFS C1 bug. A Rails root of `/app/myapp` would accept a search path whose realpath is `/app/myapp_evil`. **Fix:** changed to `real_search == real_root || real_search.start_with?(real_root + File::SEPARATOR)`. Spec added.

- **Instrumentation callback: `data[:method]` extraction outside `begin/rescue`.** Two lines before the `begin` block (`method = data[:method]` and `event_name = ...`) were not covered by the rescue. A non-Hash `data` argument from the MCP SDK would raise `NoMethodError` which would propagate into the SDK's `ensure` context and overwrite the tool's return value. **Fix:** moved `begin` to wrap the full lambda body after the early-exit guard.

- **`get_partial_interface` TOCTOU gap (residual from initial hardening).** `resolve_partial_path` performed the `File.realpath` security check internally but returned the original glob `found` path to the caller. The caller then called `File.size(found)` and `safe_read(found)` - creating a sub-millisecond race window where a symlink swap could read from a path that bypassed the check. **Fix:** `resolve_partial_path` now returns `real_found`. All file operations in the caller use the pre-checked realpath.

- **`validate` tool passed pre-realpath path to validators.** `validate_ruby`, `validate_erb`, `validate_javascript`, and `check_rails_semantics` all received `full_path` (pre-realpath) after the security check resolved `real`. **Fix:** all four now receive `Pathname.new(real)`.

- **`rails_query` `LOAD DATA INFILE` not explicitly blocked.** Added `LOAD\s+DATA` to `BLOCKED_FUNCTIONS`. Belt-and-suspenders: `ALLOWED_PREFIX` already blocks it at statement level, but the explicit entry makes intent self-documenting. Two specs added (`LOAD DATA INFILE` and `LOAD DATA LOCAL INFILE`).

## [5.8.0] - 2026-04-14

### Added

#### Modern Rails Coverage Pass

Five targeted gaps in modern Rails introspection, identified by an audit of the introspectors against current Rails 7/8 patterns. Net result: the gem now surfaces what AI agents need to know about Rails 8 built-in auth, Solid Errors, async query usage, strong_migrations safety, and Action Cable channel detail.

- **Rails 8 built-in auth depth.** `auth_introspector#detect_authentication` previously detected `bin/rails generate authentication` only as a boolean. Now returns a hash with the Authentication concern path, the Sessions/Passwords controller paths, and a per-controller list of `allow_unauthenticated_access` filters with their `only:`/`except:` scope. Each declaration in a file yields its own entry (a controller with both `only:` and `except:` is captured fully, not collapsed to the first match), and trailing line comments are stripped from the captured scope. AI agents can answer "which controllers are public?" in one tool call.
- **Solid Errors gem detection.** Added `solid_errors` (Rails 8 database-backed error tracking, by @fractaledmind) to `gem_introspector.rb`'s `NOTABLE_GEMS` map under the `:monitoring` category. Was the only Solid-* gem missing from the list (`solid_queue`, `solid_cache`, `solid_cable` were already covered). `solid_health` is NOT a real published gem - Rails 8 ships a built-in `/up` healthcheck endpoint with no gem needed.
- **Async query pattern detection.** `convention_introspector#detect_patterns` now adds `async_queries` to the patterns array when it finds `load_async` or any of the `async_count`/`async_sum`/`async_minimum`/`async_maximum`/`async_average`/`async_pluck`/`async_ids`/`async_exists`/`async_find_by`/`async_find`/`async_first`/`async_last`/`async_take` calls in `app/controllers`, `app/services`, `app/jobs`, or `app/models`. Comment-only references (e.g. `# TODO: bring back load_async`) are skipped to avoid false positives. AI agents can recognize the perf optimization is in use without re-scanning.
- **Strong Migrations integration.** `migration_advisor` now emits a `## Strong Migrations Warnings` section when the `strong_migrations` gem is in `Gemfile.lock`. Catalog covers the most common breaking-change patterns: `remove_column` (needs `safety_assured` + `ignored_columns` first), `rename_column` (unsafe under load, two-step pattern), `change_column` type change (table rewrite), `add_index` without `algorithm: :concurrently` (Postgres write lock), `add_foreign_key` without `validate: false` (lock validation), and `add_column` with `null: false` but no default (table rewrite). Each warning includes the safer pattern. Fires only when the gem is detected - zero noise for projects that don't use it.
- **Action Cable channel detail.** `job_introspector#extract_channels` was returning `{ name, stream_methods }` only. Enriched to also extract `identified_by` attributes, `stream_from`/`stream_for` targets, `periodically` timers with their full intervals (including lambdas like `every: -> { current_user.interval }`), RPC action methods (excluding subscribed/unsubscribed/stream_*), and the source file path. **`get_job_pattern` now renders an "Action Cable Channels" section with all of these fields**, so AI agents calling the tool actually see the data instead of just the channel name. Also added `eager_load_channels!` to `JobIntrospector` so the channel set is populated in development mode (where `config.eager_load = false` and `ActionCable::Channel::Base.descendants` is otherwise empty until a client subscribes).

#### Framework Association Noise Filter

- **`excluded_association_names` config option** - filters framework-generated associations (ActiveStorage, ActionText, ActionMailbox, Noticed) from model introspection output. 7 association names excluded by default. Configurable via initializer (`config.excluded_association_names += %w[...]`) or YAML. Closes #57.

### Changed

#### CI matrix expanded to cover Ruby 4.0 + Rails 8.1

- Added Ruby `4.0` and Rails `8.1` to the GitHub Actions test matrix. Net jobs: 12 (was 8). Excludes the unsupported combinations: Ruby 3.2 × Rails 8.x (Rails 8 needs 3.3+) and Ruby 4.0 × Rails 7.x (Rails 7 has no Ruby 4 support). Verified locally that the full spec suite passes on Ruby 4.0.2 + Rails 8.1.3 (the environment in #69) - 1925 examples, 0 failures, rubocop clean across all 282 source files.

### Fixed

#### Standalone Install Path Crashed Inside Bundler-Backed Rails Apps

- **`rails-ai-context` installed via `gem install` (standalone path) crashed on every tool call** when run inside a Rails app that has its own `Gemfile`. Root cause: `boot_rails!` in `exe/rails-ai-context` calls `require config/environment.rb` which runs `Bundler.setup`, which strips `Gem.loaded_specs` to only the app's Gemfile-resolved gems. The MCP SDK reads `Gem.loaded_specs["json-schema"].full_gem_path` at tool-call time (`mcp/tool/schema.rb:45`) - but `json-schema` is a transitive dep of `mcp`, not in the app's Gemfile, so the lookup nils and crashes with `NoMethodError: undefined method 'full_gem_path' for nil`.
- **Fix:** added `restore_standalone_gem_specs` to `exe/rails-ai-context` which re-registers `mcp`, `json-schema`, and a couple of their transitive deps in `Gem.loaded_specs` after `Bundler.setup` runs. No-op in in-Gemfile mode (the specs are already registered). This was a pre-existing bug that was discovered during v5.8.0 pre-release E2E verification - affected v5.4.0 onward.

#### MCP Tool Responses Rejected by Strict Clients (#69)

- **Removed default `output_schema` from all 38 tools.** Since v5.4.0, `BaseTool.inherited` automatically assigned a `DEFAULT_OUTPUT_SCHEMA` to every tool. The schema described the response wire envelope (`{content: [...]}`) rather than app-level structured data, and tools never returned matching `structured_content`. Per MCP spec, when a tool declares `outputSchema`, it MUST return `structuredContent` matching it. Strict MCP clients (e.g. Copilot CLI) reject responses that don't, with `MCP error -32600: Tool ... has an output schema but did not return structured content`. Lenient clients (Claude Code, Cursor) silently ignored the missing field, which is why the bug went unnoticed since v5.4.0.
- **Why this happened.** The MCP Ruby SDK does not enforce `output_schema` server-side (no `validate_result` call in `MCP::Server`), so the test suite passed end-to-end. Validation happens client-side, and only strict clients caught it. Reported by @pardeyke.
- **What changed.** Deleted `DEFAULT_OUTPUT_SCHEMA` constant and the `inherited` hook line that set it (`lib/rails_ai_context/tools/base_tool.rb`). Tools now ship with no `outputSchema` by default - matching what they actually return (text-only). Individual tools can still declare their own `output_schema` via the MCP::Tool DSL, provided they also return matching `structured_content`.
- **Regression spec added.** `spec/lib/rails_ai_context/tools_spec.rb` now asserts (a) no tool advertises a default `outputSchema`, and (b) any tool that *does* declare one must also have `structured_content:` in its source - preventing the v5.4.0 misuse from sneaking back in.
- **Future enhancement.** Per-tool structured output (returning parseable JSON alongside the Markdown text via `structured_content:`) is a future feature for tools where it adds value (`get_schema`, `get_routes`, etc.). Out of scope for this patch.

## [5.7.1] - 2026-04-09

### Changed

#### SLOP Cleanup

Internal code quality improvements - no API changes, no new features.

- **Extract `safe_read`, `max_file_size`, `sensitive_file?` to BaseTool** - removed 16 duplicate one-liner methods across 8 tool files (get_env, get_job_pattern, get_service_pattern, get_turbo_map, get_partial_interface, get_view, get_edit_context, get_model_details, search_code)
- **Extract `FullSerializerBehavior` module** - deduplicated identical `footer` and `architecture_summary` methods from FullClaudeSerializer and FullOpencodeSerializer
- **Derive `tools_name_list` from `TOOL_ROWS`** - replaced hardcoded 38-tool name array with derivation from single source of truth in ToolGuideHelper
- **Fix `notable_gems_list` bypass** - copilot_instructions_serializer and markdown_serializer now use the triple-fallback helper instead of raw hash access
- **Narrow bare `rescue` to `rescue StandardError`** - 4 sites in get_config and i18n_introspector no longer catch `SignalException`/`NoMemoryError`
- **Delete dead `SENSITIVE_PATTERNS = nil` constant** - vestigial from get_edit_context

## [5.7.0] - 2026-04-09

### Changed

#### Quickstart - Two commands. Problem gone.

```bash
gem "rails-ai-context", group: :development
rails generate rails_ai_context:install
```

### Fixed

#### Bug Fixes from Codebase Audit

7 bug fixes discovered via automated codebase audit (bug-finder, code-reviewer, doc-consistency-checker agents).

- **AnalyzeFeature service/mailer method extraction** (HIGH) - `\A` (start-of-string) anchor in `scan` regex replaced with `^` (start-of-line). Services and mailers now correctly list all methods instead of always returning empty arrays.

- **SearchCode exact_match + definition double-escaping** (HIGH) - Word boundaries (`\b`) were applied before `Regexp.escape`, producing unmatchable regex when combining `exact_match: true` with `match_type: "definition"` or `"class"`. Boundaries now applied per-match_type after escaping.

- **MigrationAdvisor empty string column bypass** (MEDIUM) - Empty string `""` column names bypassed the "column required" validation (Ruby truthiness). Now normalized via `.presence` so empty strings become `nil` and are caught.

- **GetConcern class method block tracking** - Regex no longer matches `def self.method` as a `class_methods do` block entry, preventing instance methods after `def self.` from being incorrectly skipped.

- **AstCache eviction comment accuracy** - Comment corrected from "evicts oldest entries" to "arbitrary selection" since `Concurrent::Map` has no ordering guarantee.

- **SECURITY.md supported versions** - Added missing 5.6.x row to supported versions table.

- **CONFIGURATION.md preset count** - Fixed stale `:standard` preset count from 13 to 17.

## [5.6.0] - 2026-04-09

### Added

#### Auto-Registration, TestHelper & Bug Fixes

Developer experience improvements inspired by action_mcp patterns, plus 5 security/correctness bug fixes.

- **Auto-registration via `inherited` hook** - Tools are now auto-discovered from `BaseTool` subclasses. No manual list to maintain - drop a file in `tools/` and it's registered. `Server.builtin_tools` is the new public API. Thread-safe via `@registry_mutex` with deadlock-free design (const_get runs outside mutex to avoid recursive locking from inherited). `Server::TOOLS` preserved as deprecated `const_missing` shim for backwards compatibility.

- **`abstract!` pattern** - `BaseTool.abstract!` excludes a class from the registry. `BaseTool` itself is abstract. Subclasses are concrete by default.

- **TestHelper module** (`lib/rails_ai_context/test_helper.rb`) - Reusable test helper for custom_tools users. Methods: `execute_tool` (by name, short name, or class), `execute_tool_with_error`, `assert_tool_findable`, `assert_tool_response_includes`, `assert_tool_response_excludes`, `extract_response_text`. Works with both RSpec and Minitest. Supports fuzzy name resolution (`schema` → `rails_get_schema`).

### Fixed

- **SQL comment stripping validation bypass** (HIGH) - `#` comment stripping now restricted to line-start only, preventing validation bypass via hash characters in string literals. PostgreSQL JSONB operators (`#>>`) preserved.

- **SHARED_CACHE read outside mutex** (MEDIUM) - `redact_results` now uses `cached_context` for thread-safe access to encrypted column data.

- **McpController double-checked locking** (MEDIUM) - Removed unsynchronized read outside mutex, fixing unsafe pattern on non-GVL Rubies (JRuby/TruffleRuby).

- **PG EXPLAIN parser bare rescue** (LOW) - Changed from `rescue` to `rescue JSON::ParserError`, preventing silent swallowing of bugs in `extract_pg_nodes`.

- **GetConcern `class_methods` block closing** (LOW) - Indent-based tracking to detect the closing `end`, so `def self.` methods after the block are no longer lost.

- **Query spec graceful degradation** - Replaced permanently-pending spec (sqlite3 2.x removed `set_progress_handler`) with a spec that verifies queries execute correctly without it.

## [5.5.0] - 2026-04-08

### Added

#### Universal MCP Auto-Discovery & Per-Tool Context Optimization (#51-#56)

Every AI tool now gets its own MCP config file - auto-detected on project open. No manual setup needed for any supported tool.

- **McpConfigGenerator** (`lib/rails_ai_context/mcp_config_generator.rb`) - Shared infrastructure for per-tool MCP config generation. Writes `.mcp.json` (Claude Code), `.cursor/mcp.json` (Cursor), `.vscode/mcp.json` (GitHub Copilot), `opencode.json` (OpenCode), `.codex/config.toml` (Codex CLI). Merge-safe - only manages the `rails-ai-context` entry, preserves other servers. Supports standalone mode and CLI skip.

- **Codex CLI support** (#51) - 5th supported AI tool. Reuses `AGENTS.md` (shared with OpenCode) and `OpencodeRulesSerializer` for directory-level split rules. Config via `.codex/config.toml` (TOML format) with `[mcp_servers.rails-ai-context.env]` subsection that snapshots Ruby environment variables at install time - required because Codex CLI `env_clear()`s the process before spawning MCP servers. Works with all Ruby version managers (rbenv, rvm, asdf, mise, chruby, system). Added to all 3 install paths (generator, CLI, rake), doctor checks, and search exclusions.

- **Cursor improvements** (#52) - `.cursor/mcp.json` auto-generated for MCP auto-discovery. MCP tools rule changed from `alwaysApply: true` to `alwaysApply: false` with descriptive text for agent-requested (Type 3) loading.

- **OpenCode improvements** (#53) - `opencode.json` auto-generated for MCP auto-discovery.

- **Claude Code improvements** (#54) - `paths:` YAML frontmatter added to `.claude/rules/` schema, models, and components rules for conditional loading. Context and mcp-tools rules remain unconditional.

- **Copilot improvements** (#55) - `.vscode/mcp.json` auto-generated for MCP auto-discovery. `name:` and `description:` YAML frontmatter added to all `.github/instructions/` files. Updated `excludeAgent` spec to validate `code-review`, `coding-agent`, and `workspace` per GitHub Copilot docs.

- **All 3 install paths updated** - Install generator, standalone CLI (`rails-ai-context init`), and rake task (`rails ai:setup`) all delegate to McpConfigGenerator. Codex added as option "5" in interactive tool selection.

- **Doctor expanded** - `check_mcp_json` now validates per-tool MCP configs based on configured `ai_tools` (JSON parse validation + TOML existence check).

- **Search exclusions** - `.codex/`, `.vscode/mcp.json`, `opencode.json` added to `search_code` tool exclusions.

## [5.4.0] - 2026-04-08

### Added

#### Phase 3: Dynamic VFS & Live Resource Architecture (Ground Truth Engine Blueprint #39)

Live Virtual File System replaces static resource handling. Every MCP resource is introspected fresh on every request - zero stale data.

- **VFS URI Dispatcher** (`lib/rails_ai_context/vfs.rb`) - Pattern-matched routing for `rails-ai-context://` URIs. Resolves models, controllers, controller actions, views, and routes. Each call introspects fresh. Path traversal protection for view reads.

- **4 new MCP Resource Templates:**
  - `rails-ai-context://controllers/{name}` - controller details with actions, filters, strong params
  - `rails-ai-context://controllers/{name}/{action}` - action source code and applicable filters
  - `rails-ai-context://views/{path}` - view template content (path traversal protected)
  - `rails-ai-context://routes/{controller}` - live route map filtered by controller name

- **MCP Controller** (`app/controllers/rails_ai_context/mcp_controller.rb`) - Native Rails controller for Streamable HTTP transport. Alternative to Rack middleware - integrates with Rails routing, authentication, and middleware stack. Mount via `mount RailsAiContext::Engine, at: "/mcp"`.

- **output_schema on all 38 tools** - Default `MCP::Tool::OutputSchema` set via `BaseTool.inherited` hook. Every tool now declares its output format in the MCP protocol. Individual tools can override with custom schemas.

- **Instrumentation** (`lib/rails_ai_context/instrumentation.rb`) - Bridges MCP gem instrumentation to `ActiveSupport::Notifications`. Events: `rails_ai_context.tools.call`, `rails_ai_context.resources.read`, etc. Subscribe with standard Rails notification patterns.

- **Server instructions** - MCP server now includes `instructions:` field describing the ground truth engine capabilities.

- **Enhanced LiveReload** - Full cache sweep on file changes via `reset_all_caches!` (includes AST, tool, and fingerprint caches).

- **82 new specs** covering VFS resolution (models, controllers, actions, views, routes), instrumentation callback, McpController (thread safety, delegation, subclass isolation), resource templates (5 total), output_schema on all 38 tools, and server configuration.

## [5.3.0] - 2026-04-07

### Added

#### Phase 2: Cross-Tool Semantic Hydration (Ground Truth Engine Blueprint #38)

Controller and view tools now automatically inject schema hints for referenced models, eliminating the need for follow-up tool calls.

- **SchemaHint** (`lib/rails_ai_context/schema_hint.rb`) - Immutable `Data.define` value object carrying model ground truth: table, columns, associations, validations, primary key, and `[VERIFIED]`/`[INFERRED]` confidence tag.

- **HydrationResult** - Wraps hints + warnings for downstream formatting.

- **SchemaHintBuilder** (`lib/rails_ai_context/hydrators/schema_hint_builder.rb`) - Resolves model names to `SchemaHint` objects from cached introspection context. Case-insensitive lookup, batch builder with configurable cap.

- **HydrationFormatter** (`lib/rails_ai_context/hydrators/hydration_formatter.rb`) - Renders `SchemaHint` objects as compact Markdown `## Schema Hints` sections with columns (capped at 10), associations, and validations.

- **ControllerHydrator** (`lib/rails_ai_context/hydrators/controller_hydrator.rb`) - Parses controller source via Prism AST to detect model references (constant receivers, `params.require` keys, ivar writes), then builds schema hints.

- **ViewHydrator** (`lib/rails_ai_context/hydrators/view_hydrator.rb`) - Maps instance variable names to models by convention (`@post` → `Post`, `@posts` → `Post`). Filters framework ivars (page, query, flash, etc.).

- **ModelReferenceListener** (`lib/rails_ai_context/introspectors/listeners/model_reference_listener.rb`) - Prism Dispatcher listener for controller-specific model detection. Not registered in `LISTENER_MAP` - used standalone by `ControllerHydrator`.

- **Tool integrations:**
  - `GetControllers` - schema hints injected into both action source and controller overview
  - `GetContext` - hydrates combined controller+view ivars in action context mode
  - `GetView` - hydrates instance variables from view templates in standard detail

- **Configuration:** `hydration_enabled` (default: true), `hydration_max_hints` (default: 5). Both YAML-configurable.

- **65 new specs** covering SchemaHint, HydrationResult, SchemaHintBuilder, HydrationFormatter, ModelReferenceListener, ControllerHydrator, ViewHydrator, tool-level hydration integration (GetControllers, GetView), and configuration (defaults, YAML loading, max_hints propagation).

## [5.2.0] - 2026-04-07

### Added

#### Phase 1: Prism AST Foundation (Ground Truth Engine Blueprint #36)

System-wide AST migration replacing all regex-based Ruby source parsing with Prism AST visitors. This is the foundation layer for the Ground Truth Engine transformation (#37).

- **AstCache** (`lib/rails_ai_context/ast_cache.rb`) - Thread-safe Prism parse cache backed by `Concurrent::Map`. Keyed by path + SHA256 content hash + mtime. Invalidates automatically on file change. Shared by all AST-based introspectors.

- **VERIFIED/INFERRED confidence contract** - `Confidence.for_node(node)` determines whether an AST node's arguments are all static literals (`[VERIFIED]`) or contain dynamic expressions (`[INFERRED]`). Called from listeners via `BaseListener#confidence_for(node)`. Every source-level introspection result now carries a confidence tag.

- **7 Prism Listener classes** (`lib/rails_ai_context/introspectors/listeners/`):
  - `AssociationsListener` - `belongs_to`, `has_many`, `has_one`, `has_and_belongs_to_many`
  - `ValidationsListener` - `validates`, `validates_*_of`, custom `validate :method`
  - `ScopesListener` - `scope :name, -> { ... }`
  - `EnumsListener` - Rails 7+ and legacy enum syntax with prefix/suffix options
  - `CallbacksListener` - all AR callback types including `after_commit` with `on:` resolution
  - `MacrosListener` - `encrypts`, `normalizes`, `delegate`, `has_secure_password`, `serialize`, `store`, `has_one_attached`, `has_many_attached`, `has_rich_text`, `generates_token_for`, `attribute` API
  - `MethodsListener` - `def`/`def self.` with visibility tracking, parameter extraction, `class << self` support

- **SourceIntrospector** (`lib/rails_ai_context/introspectors/source_introspector.rb`) - Single-pass Prism Dispatcher that walks the AST once and feeds events to all 7 listeners simultaneously. Available as `SourceIntrospector.call(path)` for file-based introspection or `SourceIntrospector.from_source(string)` for in-memory parsing.

- **73 new specs** covering AstCache, SourceIntrospector integration, and all 7 listener classes with edge cases (multi-line associations, legacy enums, visibility tracking, parameter extraction).

#### Why

Regex-based Ruby source parsing was the #3 critical finding in the architecture audit: it breaks on heredocs, multi-line DSL calls, `class << self` blocks, and metaprogrammed constructs. Prism AST provides 100% syntax-level accuracy. The single-pass Dispatcher pattern means parsing a 500-line model file runs all 7 listeners in one tree walk - no repeated I/O or re-parsing. The confidence tagging gives AI agents explicit signal about what data is ground truth vs. what requires runtime verification.

### Changed

- **ModelIntrospector** rewritten to use AST-based source parsing via `SourceIntrospector` instead of regex. Reflection-based extraction (associations via AR, validations via AR, enums via AR) preserved where it provides runtime accuracy. All `source.scan(...)`, `source.each_line`, and `line.match?(...)` patterns in model introspection eliminated.

- **Install generator** now wraps `config/initializers/rails_ai_context.rb` in `if defined?(RailsAiContext)` so apps with the gem in `group :development` only don't crash in test/production. Re-install upgrades existing unguarded initializers and preserves indentation. All README and GUIDE initializer examples updated to the guarded form (#35).

#### Dependencies

- Added `prism >= 0.28` (stdlib in Ruby 3.3+, gem for 3.2)
- Added `concurrent-ruby >= 1.2` (thread-safe AST cache; already transitive via Rails)

## [5.1.0] - 2026-04-06

### Fixed

Accuracy fixes across 8 introspectors, eliminating false positives and capturing previously-missed signals. No public API changes; all 38 MCP tools retain their contracts.

- **ApiIntrospector** - pagination detection (`detect_pagination`) was substring-matching Gemfile.lock content, producing false positives on gems that merely contain the strategy name: `happypagy`, `kaminari-i18n`, transitive `pagy` dependencies. Now uses anchored lockfile regex (`^    pagy \(`) that only matches direct top-level dependencies. Same fix applied to `kaminari`, `will_paginate`, and `graphql-pro` detection.
- **DevOpsIntrospector** - health-check detection (`detect_health_check`) used an unanchored word regex (`\b(?:health|up|ping|status)\b`) that matched comments, controller names, and any line containing those words. Tightened to match only quoted route strings (`"/up"`, `"/healthz"`, `"/liveness"`, etc.) or the `rails_health_check` symbol. Also newly detects `/readiness`, `/alive`, and `/healthz` routes.
- **PerformanceIntrospector** - schema parsing (`parse_indexed_columns`) tracked table context with a boolean-ish `current_table` variable but never cleared it on `end` lines, so `add_index` statements after a `create_table` block matched both the inner block branch AND the outer branch, producing duplicate index entries. This polluted `missing_fk_indexes` analysis. Fixed via explicit `inside_create_table` state flag with block boundary detection. Also added `m` (multiline) flag to specific-association preload regex so `.includes(...)` calls spanning multiple lines are matched.
- **I18nIntrospector** - `count_keys_for_locale` only read `config/locales/{locale}.yml`, missing nested locale files that are the Rails convention for gem-added translations: `config/locales/devise.en.yml`, `config/locales/en/users.yml`, `config/locales/admin/en.yml`. New `find_locale_paths` method globs all YAML under `config/locales/**/*` and selects files whose basename equals the locale, ends with `.{locale}`, or lives under a `{locale}/` subfolder. In typical Rails apps this captures 2-10x more translation keys than the previous single-file read, making `translation_coverage` percentages meaningful.
- **JobIntrospector** - when a job class declared `queue_as ->(job) { ... }`, `job.queue_name` returned a Proc that was then called with no arguments, crashing or returning stale values. Now returns `"dynamic"` when queue is a Proc, matching the job's actual runtime behavior (queue is resolved per-invocation).
- **ModelIntrospector** - source-parsed class methods in `extract_source_class_methods` emitted a spurious `"self"` entry because `def self.foo` matched both the `def self.(\w+)` branch AND the generic `def (\w+)` branch inside `class << self` tracking. Restructured as `if/elsif` so each `def` line matches exactly one pattern. Also anchored `class << self` detection with `\b` to avoid partial-word matches.
- **RouteIntrospector** - `call` method could raise if `Rails.application.routes` was not yet loaded or a sub-method failed mid-extraction. Added a top-level rescue that returns `{ error: msg }`, matching the error contract used by every other introspector.
- **SeedsIntrospector** - `has_ordering` regex (`load.*order|require.*order|seeds.*\d+`) matched unrelated code like `require 'order'` or `seeds 001` in comments. Tightened to match actual ordering patterns: `Dir[...*.rb].sort`, `load "seeds/NN_foo.rb"`, `require_relative "seeds/NN_foo"`.

#### Why

Introspector output feeds every MCP tool response, every context file, and every rule file this gem generates. Silent inaccuracies (false-positive pagination detection, missed locale files, phantom duplicate indexes) compound: AI assistants make decisions based on this data, and incorrect data produces incorrect code suggestions. These fixes tighten the accuracy floor without changing any public interface.

### Changed

#### Performance

- **ConventionIntrospector** - `gem_present?` was reading `Gemfile.lock` from disk 15 times per introspection pass (once per notable gem check). Memoized into a single read: **-93% I/O** (15 reads → 1 read). ~60% faster on typical apps.
- **ComponentIntrospector** - `build_summary` called `extract_components` again after `call` already computed it, doubling the filesystem walk and component parsing work. Now passes the result through: **-50% work**. ~50% faster.
- **GemIntrospector** - `categorize_gems(specs)` internally called `detect_notable_gems(specs)` after `call` had already called it, duplicating gem-list iteration and category lookup. Now accepts the notable-gem result directly: **-50% work**.
- **ActiveStorageIntrospector** - `uses_direct_uploads?` globbed `**/*` across `app/views` + `app/javascript`, reading every binary, image, font, and asset in those trees. Scoped to 9 relevant extensions (`erb,haml,slim,js,ts,jsx,tsx,mjs,rb`), avoiding wasteful I/O on irrelevant files.
- **Total**: ~14% cumulative speedup across all 12 modified introspectors on a medium-sized Rails app (23.66ms → 20.33ms).

## [5.0.0] - 2026-04-05

### Removed

#### BREAKING

This release removes the Design & Styling surface and the Accessibility rule surface. When AI assistants consumed pre-digested design/styling context (color palettes, Tailwind class strings, canonical HTML/ERB snippets), they produced poor UI/UX output by blindly copying class strings instead of understanding visual hierarchy. The accessibility surface was asymmetric (Claude-only static rule file, no live MCP tool) and provided generic best-practice rules that didn't earn their keep.

**Design system:**
- **Removed `rails_get_design_system` MCP tool** - tool count is now **38** (was 39). Tool class `RailsAiContext::Tools::GetDesignSystem` deleted.
- **Removed `:design_tokens` introspector** - class `RailsAiContext::Introspectors::DesignTokensIntrospector` deleted.
- **Removed `ui_patterns`, `canonical_examples`, `shared_partials` keys** from `ViewTemplateIntrospector` output. The introspector now returns only `templates` and `partials`.
- **Removed `DesignSystemHelper` serializer module** - module `RailsAiContext::Serializers::DesignSystemHelper` deleted. Consumers no longer receive UI Patterns sections in rule files or compact output.
- **Removed `"design"` option** from the `include:` parameter of `rails_get_context`. Valid options are now: `schema`, `models`, `routes`, `gems`, `conventions`.

**Accessibility:**
- **Removed `:accessibility` introspector** - class `RailsAiContext::Introspectors::AccessibilityIntrospector` deleted. `ctx[:accessibility]` no longer populated.
- **Removed `discover_accessibility` cross-cut** from `rails_analyze_feature`. The tool no longer emits a `## Accessibility` section with per-feature a11y findings.
- **Removed Accessibility line** from root-file Stack Overview (no more "Accessibility: Good/OK/Needs work" label).

**Preset counts:** `:full` is now **31** (was 33); `:standard` is now **17** (was 19). Both lost `:design_tokens` and `:accessibility`.

**Legacy rule files no longer generated:**
- `.claude/rules/rails-ui-patterns.md`
- `.cursor/rules/rails-ui-patterns.mdc`
- `.github/instructions/rails-ui-patterns.instructions.md`
- `.claude/rules/rails-accessibility.md`

#### Migration notes

- **Legacy files are NOT auto-deleted.** On first run after upgrade (via `rake ai:context`, `rails-ai-context context`, install generator, or watcher), the gem detects stale `rails-ui-patterns.*` and `rails-accessibility.md` files and prompts interactively in TTY sessions, or warns (non-destructive) in non-TTY sessions. Answer `y` to remove, or delete the files manually.
- **If you depended on `rails_get_design_system`**, replace with `rails_get_component_catalog` (component-based) or read view files directly with `rails_read_file` / `rails_search_code`.
- **If you depended on `include: "design"`** in `rails_get_context`, remove that option.
- **If you depended on `ctx[:accessibility]`** (custom tools / serializers), that key is gone. Use standard a11y linters (axe-core, lighthouse) in your test suite instead.
- **The "Build or modify a view" workflow** in tool guides now starts with `rails_get_component_catalog` instead of `rails_get_design_system`.

#### Why

AI assistants that consume pre-digested summaries produce worse output than AI that reads actual source files. For design systems, class-string copying defeats the mental model required for cohesive visual hierarchy. For accessibility, generic rules ("add alt text") are universal knowledge that AI already has - the static counts didn't add actionable context, and the asymmetric distribution (Claude-only rule file, no live tool) was incoherent with the gem's charter. The gem's charter is ground truth for Rails structure (schema, associations, routes, controllers) - design-system and accessibility summaries were adjacent to that charter and actively counterproductive or inert.

## [4.7.0] - 2026-04-05

### Added
- **Anti-Hallucination Protocol** - 6-rule verification section embedded in every generated context file (CLAUDE.md, AGENTS.md, .claude/rules/, .cursor/rules/, .github/instructions/, copilot-instructions.md). Targets specific AI failure modes: statistical priors overriding observed facts, pattern completion beating verification, inheritance blindness, empty-output-as-permission, stale-context-lies. Rules force AI to verify column/association/route/method/gem names before writing, mark assumptions with `[ASSUMPTION]` prefix, check inheritance chains, and re-query after writes. Enabled by default via new `config.anti_hallucination_rules` option (boolean, default: `true`). Set `false` to skip.

### Changed
- **Repositioning: ground truth, not token savings** - the gem's mission is now explicit about what it actually does: stop AI from guessing your Rails app. Token savings are a side-effect, not the product. Updated README headline, "What stops being wrong" section (replaces "Measured token savings"), gemspec summary/description, server.json MCP registry description, docs/GUIDE.md intro, and the tools guide embedded in every generated CLAUDE.md/AGENTS.md/.cursor/rules. The core pitch: AI queries your running app for real schema, real associations, real filters - and writes correct code on the first try instead of iterating through corrections.

## [4.6.0] - 2026-04-04

### Added
- **Integration test suite** - 3 purpose-built Rails 8 apps exercising every gem feature end-to-end:
  - `full_app` - full-featured app (38 gems, 14 models, 15 controllers, 26 views, 5 jobs, 3 mailers, multi-database, ViewComponent, Stimulus, STI, polymorphic, AASM, PaperTrail, FriendlyId, encrypted attributes, CurrentAttributes, Flipper feature flags, Sentry monitoring, Pundit auth, Ransack search, Dry-rb, acts_as_tenant, Docker, Kamal, GitHub Actions CI, RSpec + FactoryBot)
  - `api_app` - API-only app (Products/Orders/OrderItems, namespaced API v1 routes, CLI tool_mode)
  - `minimal_app` - bare minimum app (single model, graceful degradation testing)
- **Master test runner** (`test_apps/run_all_tests.sh`) - validates Doctor, context generation, all 33 introspectors, all 39 MCP tools, Rake tasks, MCP server startup, and app-specific pattern detection across all 3 apps (222 tests)
- All 3 test apps achieve **100/100 AI Readiness Score**

### Fixed
- **Standalone CLI `full_gem_path` crash** - `Gem.loaded_specs.delete_if { |_, spec| !spec.default_gem? }` in the exe file cleared gem specs needed by MCP SDK at runtime (`json-schema` gem's `full_gem_path` returned nil). Added `!ENV["BUNDLE_BIN_PATH"]` guard so cleanup only runs in true standalone mode, not under `bundle exec`. This bug affected ALL `rails-ai-context tool` commands in standalone mode.

### Changed
- Test count: 1621 RSpec examples (down from 1658: duplicate and orphaned specs merged or removed) + 222 integration tests across 3 apps

#### Refactored

- **SLOP audit: ~640 lines removed** - cut superfluous abstractions, dead code, and duplicated patterns
- **CompactSerializerHelper** - extracted shared logic from ClaudeSerializer and OpencodeSerializer, eliminating ~75% duplication
- **StackOverviewHelper consolidation** - moved `project_root`, `detect_service_files`, `detect_job_files`, `detect_before_actions`, `scope_names`, `notable_gems_list`, `arch_labels_hash`, `pattern_labels_hash`, `write_rule_files` into shared module, replacing 30+ duplicate copies across 6 serializers
- **Atomic file writes** - `write_rule_files` uses temp file + rename for crash-safe context file generation
- **ConventionDetector → ConventionIntrospector** - renamed for naming consistency with all 33 other introspectors
- **MarkdownEscape inlined** - single-use module inlined into MarkdownSerializer as private method
- **RulesSerializer deleted** - dead code never called by ContextFileSerializer
- **BaseTool cleanup** - removed dead `auto_compress`, `app_size`, `session_queried?` methods
- **IntrospectionError deleted** - exception class never raised anywhere
- **mobile_paths config removed** - config option never read by any introspector, tool, or serializer
- **server_version** - changed from attr_accessor to method delegating to `VERSION` constant
- **Configuration constants** - extracted `DEFAULT_EXCLUDED_FILTERS`, `DEFAULT_EXCLUDED_MIDDLEWARE`, `DEFAULT_EXCLUDED_CONCERNS` as frozen constants
- **Detail spec consolidation** - merged 5 detail spec files into their base spec counterparts
- **Orphaned spec cleanup** - removed `gem_introspector_spec.rb` duplicate (canonical spec already exists under introspectors/)

## [4.5.2] - 2026-04-04

### Added
- **Strong params permit list extraction** - Controller introspector now parses `params.require(:x).permit(...)` calls, returning structured hashes with `requires`, `permits`, `nested`, `arrays`, and `unrestricted` fields. Handles multi-line chains, hash rocket syntax, and `params.permit!` detection
- **N+1 risk levels** - PerformanceCheck now classifies N+1 risks as `[HIGH]` (no preloading), `[MEDIUM]` (partial preloading), or `[low]` (already preloaded). Detects loop patterns in controller actions, recognizes `.includes`/`.eager_load`/`.preload`, and reports per-action context
- **DependencyGraph polymorphic/through/cycles/STI** - `show_cycles` param detects circular dependencies via DFS. `show_sti` param groups STI hierarchies. Polymorphic associations resolve concrete types. Through associations render as two-hop edges. Mermaid: dashed arrows for polymorphic, double arrows for through, dotted for STI
- **Query EXPLAIN support** - New `explain` boolean param wraps SELECT in adapter-specific EXPLAIN (PostgreSQL JSON ANALYZE, MySQL EXPLAIN, SQLite EXPLAIN QUERY PLAN). Parses scan types, indexes, and warnings. Skips row limits for metadata output
- **GetConfig Rails API integration** - Assets detection now uses FrontendFrameworkIntrospector data instead of regex-parsing package.json. Action Cable uses Rails config API with YAML fallback. New Active Storage service and Action Mailer delivery method detection
- **Standardized pagination** - `BaseTool.paginate(items, offset:, limit:, default_limit:)` returns `{ items:, hint:, total:, offset:, limit: }`. Adopted across 7 tools: GetControllers, GetModelDetails, GetRoutes, SearchCode, GetGems, GetHelperMethods, GetComponentCatalog. New `offset`/`limit` params added to GetGems, GetHelperMethods, GetComponentCatalog, SearchCode
- `RailsAiContext::SafeFile` module - safe file reading with configurable size limits, encoding handling, and error suppression
- `RailsAiContext::MarkdownEscape` module - escapes markdown special characters in dynamic content interpolated into headings and prose
- **Provider API key redaction** - ReadLogs now redacts Stripe, SendGrid, Slack, GitHub, GitLab, and npm token patterns

### Fixed
- **Middleware crash protection** - MCP HTTP middleware now rescues exceptions and returns a proper JSON-RPC 2.0 error (`-32603 Internal error`) instead of crashing the Rails request pipeline
- **File read size limits** - Replaced 150+ unguarded `File.read` calls across all introspectors and tools with `SafeFile.read` to prevent OOM on oversized files
- **Cache race condition** - `BaseTool.cached_context` now returns a `deep_dup` of the shared cache, preventing concurrent MCP requests from mutating shared data structures
- **Silent failure warnings** - Introspector failures now propagate as `_warnings` to serializer output; AI clients see a `## Warnings` section listing which sections were unavailable and why
- **Markdown escaping** - Dynamic content in generated markdown is now escaped to prevent formatting corruption from special characters
- **GetConcern nil crash** - Added nil guard for `SafeFile.read` return value
- **GenerateTest type coercion** - Fixed `max + 1` crash when `maximum:` validation stored as string
- **Standalone Bundler conflict** - Resolved gem activation conflict in standalone mode
- **CLI error messages** - Clean error messages for all CLI error paths
- **Rake/init parity** - `rake ai:context` and `init` command now match generator output

### Changed
- Test count: 1658 examples

## [4.4.0] - 2026-04-03

### Added
- **33 introspector enhancements** - every introspector upgraded with new detection capabilities:
  - **SchemaIntrospector**: expression indexes, column comments in static parse, `change_column_default`/`change_column_null` in migration replay
  - **ModelIntrospector**: STI hierarchy detection (parent/children/type column), `attribute` API, enum `_prefix:`/`_suffix:`, `after_commit on:` parsing, inline `private def` exclusion
  - **RouteIntrospector**: route parameter extraction, root route detection, RESTful action flag
  - **JobIntrospector**: SolidQueue recurring job config, Sidekiq config (concurrency/queues), job callbacks (`before_perform`, `around_enqueue`, etc.)
  - **GemIntrospector**: path/git gems from Gemfile, gem group extraction (dev/test/prod)
  - **ConventionDetector**: multi-tenant (Apartment/ActsAsTenant), feature flags (Flipper/LaunchDarkly), error monitoring (Sentry/Bugsnag/Honeybadger), event-driven (Kafka/RabbitMQ/SNS), Zeitwerk detection, STI with type column verification
  - **ControllerIntrospector**: `rate_limit` parsed into structured data (to/within/only), inline `private def` exclusion
  - **StimulusIntrospector**: lifecycle hooks (connect/disconnect/initialize), outlet controller type mapping, action bindings from views (`data-action` parsing)
  - **ViewIntrospector**: `yield`/`content_for` extraction from layouts, conditional layout detection with only/except
  - **TurboIntrospector**: stream action semantics (append/update/remove counts), frame `src` URL extraction
  - **I18nIntrospector**: locale fallback chain detection, locale coverage % per locale
  - **ConfigIntrospector**: cache store options, error monitoring gem detection, job processor config (Sidekiq queues/concurrency)
  - **ActiveStorageIntrospector**: attachment validations (content_type/size), variant definitions
  - **ActionTextIntrospector**: Trix editor customization detection (toolbar/attachment/events)
  - **AuthIntrospector**: OmniAuth provider detection, Devise settings (timeout/lockout/password_length)
  - **ApiIntrospector**: GraphQL resolvers/subscriptions/dataloaders, API pagination strategy detection
  - **TestIntrospector**: shared examples/contexts detection, database cleaner strategy
  - **RakeTaskIntrospector**: task dependencies (`=> :prerequisite`), task arguments (`[:arg1, :arg2]`)
  - **AssetPipelineIntrospector**: Bun bundler, Foundation CSS, PostCSS standalone detection
  - **DevOpsIntrospector**: Fly.io/Render/Railway deployment detection, `docker-compose.yaml` support
  - **ActionMailboxIntrospector**: mailbox callback detection (before/after/around_processing)
  - **MigrationIntrospector**: `change_column_default`, `change_column_null`, `add_check_constraint` action detection
  - **SeedsIntrospector**: CSV loader detection, seed ordering detection
  - **MiddlewareIntrospector**: middleware added via initializers (`config.middleware.use/insert_before`)
  - **EngineIntrospector**: route count + model count inside discovered engines
  - **MultiDatabaseIntrospector**: shard names/keys/count from `connects_to`, improved YAML parsing for nested multi-db configs
  - **ComponentIntrospector**: `**kwargs` splat prop detection
  - **AccessibilityIntrospector**: heading hierarchy (h1-h6), skip link detection, `aria-live` regions, form input analysis (required/types)
  - **PerformanceIntrospector**: polymorphic association compound index detection (`[type, id]`)
  - **FrontendFrameworkIntrospector**: API client detection (Axios/Apollo/SWR/etc.), component library detection (MUI/Radix/shadcn/etc.)
  - **DatabaseStatsIntrospector**: MySQL + SQLite support (was PostgreSQL-only), PostgreSQL dead row counts
  - **ViewTemplateIntrospector**: slot reference detection
  - **DesignTokenIntrospector**: Tailwind arbitrary value extraction

### Fixed
- **Security: SQLite SQL injection** - `database_stats_introspector` used string interpolation for table names in COUNT queries; now uses `conn.quote_table_name`
- **Security: query column redaction bypass** - `SELECT password AS pwd` bypassed redaction; now also matches columns ending in `password`, `secret`, `token`, `key`, `digest`, `hash`
- **Security: log redaction gaps** - added AWS access key (`AKIA...`), JWT token (`eyJ...`), and SSH/TLS private key header patterns
- **Security: HTTP bind wildcard** - non-loopback warning now catches `0.0.0.0` and `::` (was only checking 3 specific addresses)
- **Thread safety: `app_size()` race condition** - `SHARED_CACHE[:context]` read without mutex; now wrapped in `SHARED_CACHE[:mutex].synchronize`
- **Crash: nil callback filter** - `model_introspector` `cb.filter.to_s` crashed on nil filters; added `cb.filter.nil?` guard
- **Crash: fingerprinter TOCTOU** - `File.mtime` after `File.exist?` could raise `Errno::ENOENT` if file deleted between calls; added rescue
- **Crash: tool_runner bounds** - `args[i+1]` access without bounds check; added `i + 1 < args.size` guard
- **Bug: server logs wrong tool list** - logged all 39 `TOOLS` instead of filtered `active_tools` after `skip_tools`; now shows correct count and names
- **Bug: STI false positive** - convention detector flagged `Admin < User` as STI even without `type` column; now verifies parent's table has `type` column via schema.rb
- **Bug: resources bare raise** - `raise "Unknown resource"` changed to `raise RailsAiContext::Error`
- **Config validation** - `http_port` (1-65535), `cache_ttl` (> 0), `max_tool_response_chars` (> 0), `query_row_limit` (1-1000) now validated on assignment

### Changed
- Test count: 1529 (unchanged - all new features tested via integration test against sample app)

## [4.3.3] - 2026-04-02

### Fixed
- **100 bare rescue statements across 46 files** - all replaced with `rescue => e` + conditional debug logging (`$stderr.puts ... if ENV["DEBUG"]`); errors are now visible instead of silently swallowed
- **database_stats introspector orphaned** - `DatabaseStatsIntrospector` was unreachable (not in any preset); added to `:full` preset (32 → 33 introspectors)
- **CHANGELOG date errors** - v4.0.0 corrected from 2026-03-26 to 2026-03-27, v4.2.0 from 2026-03-26 to 2026-03-30 (verified against git commit timestamps)
- **CHANGELOG missing v3.0.1 entry** - added (RubyGems republish, no code changes)
- **CHANGELOG date separator inconsistency** - normalized all version entries to use consistent date separators
- **Documentation preset counts** - CLAUDE.md, README, GUIDE all corrected: `:full` 32→33, `:standard` 14→19 (turbo, auth, accessibility, performance, i18n were added in v4.3.1 but docs not updated)
- **GUIDE.md standard preset table** - added 5 missing introspectors (turbo, auth, accessibility, performance, i18n) to match `configuration.rb`

### Changed
- Full preset: 32 → 33 introspectors (added :database_stats)

## [4.3.2] - 2026-04-02

### Fixed
- **review_changes undefined variable** - `changed_tests` (NameError at runtime) replaced with correct `test_files` variable in `detect_warnings`
- **N+1 introspector O(n*m*k) view scan** - `detect_n_plus_one` now pre-loads all view file contents once via `preload_view_contents` instead of re-globbing per model+association pair
- **atomic write collision** - temp filenames now include `SecureRandom.hex(4)` suffix to prevent concurrent process collisions on the same file
- **bare rescue; end across 7 serializers + 2 tools** - all 16 occurrences replaced with `rescue => e` + stderr logging so errors are visible instead of silently swallowed

### Changed
- Test count: 1176 → 1529 (+353 new tests)
- 26 new spec files covering previously untested tools, serializer helpers, introspectors, and infrastructure (server, engine, resources, watcher)

## [4.3.1] - 2026-04-02

### Fixed
- **performance_check false positives** - now parses `t.index` inside `create_table` blocks (was only parsing `add_index` outside blocks, missing inline indexes)
- **review_changes overflow** - capped at 20 files with 30 diff lines each; remaining files listed without diff to prevent 200K+ char responses
- **get_context ivar cross-check** - now follows `render :other_template` references (create rendering :new on failure no longer shows false positives)
- **generate_test setup block** - always generates `setup do` with factory/fixture/inline fallback; minitest tests no longer reference undefined instance variables
- **session_context auto-tracking** - `text_response()` now auto-records every tool call; `session_context(action:"status")` shows what was queried without manual `mark:` calls
- **search_code AI file exclusion** - excludes CLAUDE.md, AGENTS.md, .claude/, .cursor/, .cursorrules, .github/copilot-instructions.md, .ai-context.json from results
- **diagnose output truncation** - per-section size limits (3K chars each) + total output cap (20K) prevent overflow
- **diagnose NameError classification** - `NameError: uninitialized constant` now correctly classified as `:name_error`, not `:nil_reference`
- **diagnose specific inference** - identifies nil receivers, missing `authenticate_user!`, and `set_*` before_actions from code context
- **onboard purpose inference** - quick mode now infers app purpose from models, jobs, services, gems (e.g., "news aggregation app with RSS, YouTube, Reddit ingestion")
- **onboard adapter resolution** - resolves `static_parse` adapter name from config or gems instead of showing internal implementation detail
- **security_scan transparency** - "no warnings" response now lists which check categories were run (e.g., "SQL injection, XSS, mass assignment")
- **read_logs filename filter** - `available_log_files` now rejects filenames with non-standard characters
- **Phlex view support** - get_view detects Phlex views (.rb), extracts component renders and helper calls
- **Component introspector Phlex** - discovers Phlex components alongside ViewComponent
- **Schema introspector array columns** - detects PostgreSQL `array: true` columns from schema.rb
- **search_code regex injection** - `definition` and `class` match types now escape user input with `Regexp.escape` (previously raw interpolation could crash with metacharacters like `(`, `[`, `{`)
- **sensitive file bypass on macOS** - all 3 `sensitive_file?` implementations now use `FNM_CASEFOLD` flag; `.ENV`, `Master.Key`, `.PEM` variants no longer bypass the block on case-insensitive filesystems
- **doctor silent exception swallowing** - `rescue nil` replaced with `rescue StandardError` + stderr logging; broken health checks are now reported instead of silently skipped
- **context file race condition** - `write_plain` and `write_with_markers` now use atomic write (temp file + rename) to prevent partial writes from concurrent generators
- **performance_introspector O(n*m) scan** - `detect_model_all_in_controllers` now builds a single combined regex instead of scanning each controller once per model
- **HTTP transport non-loopback warning** - MCP server now logs a warning when `http_bind` is set to a non-loopback address (no authentication on the HTTP transport)

### Added
- **`rails_runtime_info`** - live runtime state: DB connection pool, table sizes (PG/MySQL/SQLite), pending migrations, cache stats (Redis hit rate + memory), Sidekiq queue depth, job adapter detection
- **`rails_session_context`** - session-aware context tracking with auto-recording; `action:"status"` shows what tools were called, `action:"summary"` for compressed recap, `action:"reset"` to clear
- **`auto_compress` helper** - BaseTool method that auto-downgrades detail when response approaches 85% of max chars
- **`not_found_response` dedup** - no longer suggests the exact same string the user typed
- **get_frontend_stack Hotwire** - reports Stimulus controllers, Turbo config, importmap pins for Hotwire/importmap apps (not just React/Vue)
- **get_component_catalog guidance** - returns actionable message for partial-based apps: "Use get_partial_interface or get_view"
- **get_context feature enrichment** - `feature:` mode now also searches controllers and services by name when analyze_feature misses them
- **Fingerprinter gem development** - includes gem lib/ directory mtime when using path gem (local dev cache invalidation)

### Changed
- Tool count: 37 → 39
- Test count: 1052 → 1170
- Standard preset now includes turbo, auth, accessibility, performance, i18n (was 14 introspectors, now 19)

## [4.3.0] - 2026-04-01

### Added
- **`rails_onboard`** - narrative app walkthrough (quick/standard/full)
- **`rails_generate_test`** - test scaffolding matching project patterns
- **`rails_diagnose`** - one-call error diagnosis with classification + context + git + logs
- **`rails_review_changes`** - PR/commit review with per-file context + warnings
- **Improved AI instructions** - workflow sequencing, detail guidance, anti-patterns, get_context as power tool

### Changed
- Tool count: 33 → 37
- Test count: 1016 → 1052

## [4.2.3] - 2026-04-01

### Fixed
- **Unicode output** - `rails_get_context` ivar cross-check now renders actual Unicode symbols (✓✗⚠) instead of literal `\u2713` escape sequences
- **Scope name rendering** - all 6 serializers (claude, cursor, copilot, opencode, claude_rules, copilot_instructions) now extract scope names from hash-style scope data instead of dumping raw `{:name=>"active", :body=>"..."}` into output
- **Scope exclusion** - `ModelIntrospector#extract_public_class_methods` now correctly extracts scope names from hash-style scope data so scopes are properly excluded from the class methods listing
- **Pending migrations check** - `Doctor#check_pending_migrations` now uses `MigrationContext#pending_migrations` on Rails 7.1+ instead of the deprecated `ActiveRecord::Migrator.new` API (silently returned nil on modern Rails)
- **SQLite query timeout** - `rails_query` now uses `set_progress_handler` for real statement timeout enforcement on SQLite instead of `busy_timeout` (which only controls lock-wait, not query execution time)
- **ripgrep caching** - `SearchCode.ripgrep_available?` now caches `false` results, avoiding repeated `which rg` system calls on every search when ripgrep is not installed
- **Controller action extraction** - `SearchCode#extract_controller_actions_from_matches` now correctly captures RESTful action names instead of always appending `nil` (was using `match?` which doesn't set `$1`, plus overly broad `[a-z_]+` regex)

### Changed
- Test count: 1003 → 1016

## [4.2.2] - 2026-04-01

### Fixed
- **Vite config detection** - framework plugin detection now checks `.mts`, `.mjs`, `.cts`, `.cjs` extensions in addition to `.ts` and `.js`
- **Component catalog ERB** - no-props no-slots components now generate inline `<%= render Foo.new %>` instead of misleading `do...end` block
- **Custom tools validation** - invalid entries in `config.custom_tools` are now filtered with a clear warning instead of crashing the MCP server with a cryptic `NoMethodError`

### Changed
- Test count: 998 → 1003

## [4.2.1] - 2026-03-31

### Fixed
- **Security: SQL comment stripping** - `rails_query` now strips MySQL-style `#` comments in addition to `--` and `/* */`
- **Security: Regex injection** - PerformanceIntrospector now uses `Regexp.escape` on all interpolated model/association names to prevent regex injection
- **Security: SearchDocs error memoization** - transient index load failures (JSON parse errors, missing file) are no longer cached permanently; subsequent calls retry instead of returning stale errors
- **Security: ReadLogs file parameter** - null byte sanitization + `File.basename` enforcement prevents path traversal via directory separators in file names
- **Security: ReadLogs redaction** - added `cookie`, `session_id`, and `_session` patterns to sensitive data redaction
- **Security: SearchDocs fetch size** - 2MB cap on fetched documentation content prevents memory exhaustion from oversized HTTP responses
- **Security: MigrationAdvisor input validation** - table and column names now validated as safe identifiers; special characters rejected with clear error messages
- **Cache: Fingerprinter watched paths** - added `app/components` to WATCHED_DIRS, `package.json` and `tsconfig.json` to WATCHED_FILES; component catalog and frontend stack tools now invalidate on relevant file changes
- **Schema: static parse skipped tables** - `parse_schema_rb` no longer leaves `current_table` pointing at a skipped table (`schema_migrations`, `ar_internal_metadata`), preventing potential nil access on subsequent column lines
- **Query: CSV newline escaping** - CSV format output now properly quotes cell values containing newlines and carriage returns
- **DependencyGraph: Mermaid node IDs** - model names starting with digits now get an `M` prefix to produce valid Mermaid syntax

### Changed
- Test count: 983 → 998

## [4.2.0] - 2026-03-30

### Added
- New `rails_search_docs` tool: bundled topic index with weighted keyword search, on-demand GitHub fetch for Rails documentation
- New `rails_query` tool: safe read-only SQL queries with defense-in-depth (regex pre-filter + SET TRANSACTION READ ONLY + configurable timeout + row limit + column redaction)
- New `rails_read_logs` tool: reverse file tail with level filtering (debug/info/warn/error/fatal) and sensitive data redaction
- New config options: `query_timeout` (default timeout for SQL queries), `query_row_limit` (max rows returned), `query_redacted_columns` (columns to mask in query results), `allow_query_in_production` (safety gate, default false), `log_lines` (default number of log lines to read)

### Changed
- Tool count: 30 → 33
- Test count: 893 → 983

## [4.1.0] - 2026-03-29

### Added
- New `rails_get_frontend_stack` tool: detects React/Vue/Svelte/Angular, Inertia/react-rails mounting, state management, TypeScript config, monorepo layout, package manager
- New `FrontendFrameworkIntrospector`: parses package.json (JSON.parse with BOM-safe reading), config/vite.json, config/shakapacker.yml, tsconfig.json
- Frontend framework detection covers patterns 3 (hybrid SPA), 4 (API+SPA), and 7 (Turbo Native)
- API introspector: OpenAPI/Swagger spec detection, CORS config parsing, API codegen tool detection (openapi-typescript, graphql-codegen, orval)
- Auth introspector: JWT strategy (devise-jwt, Doorkeeper config), HTTP token auth detection
- Turbo introspector: Turbo Native detection (turbo_native_app?, native navigation patterns, native conditionals in views)
- Gem introspector: 6 new notable gems (devise-jwt, rswag-api, rswag-ui, grape-swagger, apipie-rails, hotwire-native-rails)
- Optional config: `frontend_paths`, `mobile_paths` (auto-detected if nil, user override for edge cases)
- Install generator: re-install now updates `ai_tools` and `tool_mode` selections, adds missing config sections without removing existing settings
- Install generator: prompts to remove generated files when AI tools are deselected (per-tool chooser)
- `rails ai:context:cursor` (and other format tasks) now auto-adds the format to `config.ai_tools`
- CLI tool_runner: warns on invalid enum values instead of silent fallback

### Fixed
- `analyze_feature` crash on nil/empty input - now returns helpful prompt
- `analyze_feature` with nonexistent feature - returns clean "no match" instead of scaffolded empty sections
- `migration_advisor` crash on empty/invalid action - now validates with "Did you mean?" suggestions
- `migration_advisor` generates broken SQL with empty table/column - now validates required params
- `migration_advisor` doesn't normalize table names - "Post" now auto-resolves to "posts"
- `migration_advisor` no duplicate column/index detection - now warns on existing columns, indexes, and FKs
- `migration_advisor` no nonexistent column detection - now warns on remove/rename/change_type/add_index for missing columns
- `edit_context` "File not found" with no hint - now suggests full path with "Did you mean?"
- `performance_check` model filter fails for multi-word models - "UserProfile" now resolves to "user_profiles"
- `performance_check` unknown model silently ignored - now returns "not found" with suggestions
- `turbo_map` stream filter misses dynamic broadcasts - multi-line call handling + snippet fallback + fuzzy prefix matching
- `turbo_map` controller filter misses job broadcasts - now includes broadcasts matching filtered subscriptions' streams
- `security_scan` wrong check name examples - added CHECK_ALIASES mapping (CheckXSS → CheckCrossSiteScripting, sql → CheckSQL, etc.)
- `search_code` unknown match_type silently ignored - now returns error with valid values
- `validate` unknown level silently ignored - now returns error with valid values
- `get_view` no "Did you mean?" on wrong controller - now uses `find_closest_match`
- `get_context` plural model name ("Posts") produces mixed output - now normalizes via singularize/classify, fails fast when not found
- `component_catalog` specific component returns generic "no components" - now acknowledges the input
- `stimulus` doesn't strip `_controller` suffix - now auto-strips for lookup
- `controller_introspector_spec` rate_limit test crashes on Rails 7.1 - split into source-parsing test (no class loading)

### Changed
- Full preset: 31 → 32 introspectors (added :frontend_frameworks)
- Tool count: 29 → 30
- Test count: 817 → 893
- Install generator always writes `config.ai_tools` and `config.tool_mode` uncommented for re-install detection

## [4.0.0] - 2026-03-27

### Added

- 4 new MCP tools: `rails_get_component_catalog`, `rails_performance_check`, `rails_dependency_graph`, `rails_migration_advisor`
- 3 new introspectors: ComponentIntrospector (ViewComponent/Phlex), AccessibilityIntrospector (ARIA/a11y), PerformanceIntrospector (N+1/indexes)
- ViewComponent/Phlex component catalog: props, slots, previews, sidecar assets, usage examples
- Accessibility scanning: ARIA attributes, semantic HTML, screen reader text, alt text, landmark roles, accessibility score
- Performance analysis: N+1 query risks, missing counter_cache, missing FK indexes, Model.all anti-patterns, eager load candidates
- Dependency graph generation in Mermaid or text format
- Migration code generation with reversibility warnings and affected model detection
- Component and accessibility split rules for Claude, Cursor, Copilot, and OpenCode
- Stimulus cross-controller composition detection
- Stimulus import graph and complexity metrics
- Turbo 8 morph meta and permanent element detection
- Turbo Drive configuration scanning (data-turbo-*, preload)
- Form builder detection (form_with, simple_form, formtastic)
- Semantic HTML element counting
- DaisyUI theme and component detection
- Font loading strategy detection (@font-face, Google Fonts, system fonts)
- CSS @layer and PostCSS plugin detection
- Convention fingerprint with SolidQueue/SolidCache/SolidCable awareness
- Dynamic directory detection in app/
- Controller rate_limit and rescue_from extraction
- Model encryption, normalizes, and generates_token_for details
- Schema check constraints, enum types, and generated columns
- Factory trait extraction and test count by category
- Expanded NOTABLE_GEMS list (30+ new gems including dry-rb, Solid stack)
- Job retry_on/discard_on and perform argument extraction

### Changed

- Standard preset: 13 → 14 introspectors (added :components)
- Full preset: 28 → 31 introspectors (added :components, :accessibility, :performance)
- Tool count: 25 → 29
- Test count: 681 → 806 examples
- Combustion test app expanded with Stimulus controllers, ViewComponents, accessible views, factories

## [3.1.0] - 2026-03-26

### Fixed

- **Consistent input normalization across all tools** - AI agents and humans can now use any casing or format and tools resolve correctly:
  - `model=user_profile` (snake_case) now resolves to `UserProfile` via `.underscore` comparison in `get_model_details`.
  - `table=Post` (model name) now resolves to `posts` table via `.underscore.pluralize` normalization in `get_schema`.
  - `controller=PostsController` now works in `get_view` and `get_routes` - both strip `Controller`/`_controller` suffix consistently, matching `get_controllers` behavior.
  - `controller=posts_controller` no longer leaves a trailing underscore in route matching.
  - `stimulus=PostStatus` (PascalCase) now resolves to `post_status` via `.underscore` conversion in `get_stimulus`.
  - `partial=_status_badge` (underscore-prefixed, no directory) now searches recursively across all view directories in `get_partial_interface`.
  - `model=posts` (plural) now tries `.singularize` for test file lookup in `get_test_info`.
- **Smarter fuzzy matching** - `BaseTool.find_closest_match` now prefers shortest substring match (so `Post` suggests `posts`, not `post_comments`) and supports underscore/classify variant matching.
- **File path suggestions in validate** - `files=["post.rb"]` now suggests `app/models/post.rb` when the file isn't found at the given path.
- **Empty parameter validation** - `edit_context` now returns friendly messages for empty `file` or `near` parameters instead of hard errors.

## [3.0.1] - 2026-03-26

### Changed
- Patch for RubyGems publish - no code changes from v3.0.0.

## [3.0.0] - 2026-03-26

### Removed

- **Windsurf support dropped** - removed `WindsurfSerializer`, `WindsurfRulesSerializer`, `.windsurfrules` generation, and `.windsurf/rules/` split rules. v2.0.5 is the last version with Windsurf support. If you need Windsurf context files, pin `gem "rails-ai-context", "~> 2.0"` in your Gemfile.

### Added

- **CLI tool support** - all 25 MCP tools can now be run from the terminal: `rails 'ai:tool[schema]' table=users detail=full`. Also via Thor CLI: `rails-ai-context tool schema --table users`. `rails ai:tool` lists all tools. `--help` shows per-tool help auto-generated from input_schema. `--json` / `JSON=1` for JSON envelope. Tool name resolution: `schema` → `get_schema` → `rails_get_schema`.
- **`tool_mode` config** - `:mcp` (default, MCP primary + CLI fallback) or `:cli` (CLI only, no MCP server needed). Selected during install and first `rails ai:context` run.
- **ToolRunner** - `lib/rails_ai_context/cli/tool_runner.rb` handles CLI tool execution: arg parsing, type coercion from input_schema, required param validation, enum checking, fuzzy tool name suggestions on typos.
- **ToolGuideHelper** - shared serializer module renders tool reference sections with MCP or CLI syntax based on `tool_mode`, with MANDATORY enforcement + CLI escape hatch. 3-column tool table (MCP | CLI | description).
- **Copilot `excludeAgent`** - MCP tools instruction file uses `excludeAgent: "code-review"` (code review can't invoke MCP tools, saves 4K char budget).
- **`.mcp.json` auto-create** - `rails ai:context` automatically creates `.mcp.json` when `tool_mode` is `:mcp` and the file doesn't exist. Existing apps upgrading to v3.0.0 get it without re-running the install generator.
- **Full config initializer** - generated initializer documents every configuration option organized by section (AI Tools, Introspection, Models & Filtering, MCP Server, File Size Limits, Extensibility, Security, Search).
- **Cursor MDC compliance spec** - 26 tests validating MDC format: frontmatter fields, rule types, glob syntax, line limits.
- **Copilot compliance spec** - 25 tests validating instruction format: applyTo, excludeAgent, file naming, content quality.

### Changed

- Serializer count reduced from 6 to 5 (Claude, Cursor, Copilot, OpenCode, JSON).
- Install generator renumbered (4 AI tool options instead of 5) + MCP opt-in step.
- Cursor glob-based rules no longer combine `globs` + `description` (pure Type 2 auto-attach per Cursor best practices).
- MCP tool instructions use MANDATORY enforcement with CLI escape hatch - AI agents use tools when available, fall back to CLI or file reading when not.
- All CLI examples use zsh-safe quoting: `rails 'ai:tool[X]'` (brackets are glob patterns in zsh).
- README rewritten with real-world workflow examples, categorized tool table, MCP vs CLI showcase.

## [2.0.5] - 2026-03-25

### Changed

- **Task-based MCP tool instructions** - all 6 serializers (Claude, Cursor, Copilot, Windsurf, OpenCode) rewritten from tool-first to task-first: "What are you trying to do?" → exact tool call. 7 task categories: understand a feature, trace a method, add a field, fix a controller, build a view, write tests, find code. Every AI agent now understands which tool to use for any task.
- **Concern detail:"full" bug fix** - `\b` after `?`/`!` prevented 13 of 15 method bodies from being extracted. All methods now show source code.

## [2.0.4] - 2026-03-25

### Added

- **Orphaned table detection** - `get_schema` standard mode flags tables with no ActiveRecord model: "⚠ Orphaned tables: content_calendars, post_comments"
- **Concern method source code** - `get_concern(name:"X", detail:"full")` shows method bodies inline, same pattern as callbacks tool.
- **analyze_feature: inherited filters** - shows `authenticate_user! (from ApplicationController)` in controller section.
- **analyze_feature: code-ready route helpers** - `post_path(@record)`, `posts_path` inline with routes.
- **analyze_feature: service test gaps** - checks services for missing test files, not just models/controllers/jobs.
- **All 6 serializers updated** - Claude, Cursor, Copilot, Windsurf, OpenCode all document trace mode, concern source, orphaned tables, inherited filters.

## [2.0.3] - 2026-03-25

### Added

- **Trace mode 100%** - `match_type:"trace"` now shows 7 sections: definition with class/module context, source code, internal calls, sibling methods (same file), app callers with route chain hints, and test coverage (separated from app code). Zero follow-up calls needed.
- **README rewrite** - neuro marketing techniques: loss aversion hook, measured token savings table, trace output inline, architecture diagram. 456→261 lines.

## [2.0.2] - 2026-03-25

### Added

- **`match_type:"trace"` in search_code** - full method picture in one call: definition + source code + all callers grouped by type (Controller/Model/View/Job/Service/Test) + internal calls. One call replaces 3-4 separate searches.
- **`match_type:"call"`** - find call sites only, excluding definitions.
- **Smart result limiting** - <10 shows all, 10-100 shows half, >100 caps at 100. Pagination via `offset:` param.
- **`exclude_tests:true`** - skip test/spec/features directories in search results.
- **`group_by_file:true`** - group search results by file with match counts.
- **Inline cross-references** - schema shows model name + association count per table, routes show controller filters inline, views use pipe-separated metadata.
- **Test template generation** - `get_test_info(detail:"standard")` includes a copy-paste test template matching the app's patterns (Minitest/RSpec, Devise sign_in, fixtures).
- **Interactive AI tool selection** - install generator and `rails ai:context` prompt users to select which AI tools they use (Claude, Cursor, Copilot, Windsurf, OpenCode). Selection saved to `config.ai_tools`.
- **Brakeman in validate** - `rails_validate(level:"rails")` now runs Brakeman security checks inline alongside syntax and semantic checks.

### Fixed

- **Documentation audit** - fixed max_tool_response_chars reference (120K→200K), added missing search_code params to GUIDE, added config.ai_tools to config reference.

## [2.0.1] - 2026-03-25

### Fixed

- **MCP-first mandatory workflow in all serializers** - all 6 serializer outputs (Claude, Cursor, Copilot, Windsurf, OpenCode) now use "MANDATORY, Use Before Read" language with structured workflow, anti-patterns table, and "Do NOT Bypass" rules. AI agents are explicitly instructed to never read reference files directly.
- **27 type-safety bugs in serializers** - fixed `.keys` called on Array values (same pattern as #14) across `design_system_helper.rb`, `get_design_system.rb`, `markdown_serializer.rb`, and `stack_overview_helper.rb`.
- **Strong params JSONB check** - no longer skips the entire check when JSONB columns exist. Plain-word params allowed (could be JSON keys), `_id` params still validated.
- **Strong params test skip on Ruby < 3.3** - test now skips gracefully when Prism is unavailable, matching the tool's own degradation.
- **Issue #14** - `multi_db[:databases].keys` crash on Array fixed.
- **Search code NON_CODE_GLOBS** - excludes lock files, docs, CI configs, generated context from all searches.

## [2.0.0] - 2026-03-24

### Added

- **9 new MCP tools (16→25)** - `rails_get_concern` (concern methods + includers), `rails_get_callbacks` (execution order + source), `rails_get_helper_methods` (app + framework helpers + view refs), `rails_get_service_pattern` (interface, deps, side effects), `rails_get_job_pattern` (queue, retries, guards, broadcasts), `rails_get_env` (env vars, credentials keys, external services), `rails_get_partial_interface` (locals contract + usage), `rails_get_turbo_map` (stream/frame wiring + mismatch warnings), `rails_get_context` (composite cross-layer tool).
- **Phase 1 improvements** - scope definitions include lambda body, controller actions show instance variables + private methods called inline, Stimulus shows HTML data-attributes + reverse view lookup.
- **3 new validation rules** - instance variable consistency (view uses @foo but controller never sets it), Turbo Stream channel matching (broadcast without subscriber), respond_to template existence.
- **`rails_security_scan` tool** - Brakeman static security analysis via MCP. Detects SQL injection, XSS, mass assignment, and more. Optional dependency - returns install instructions if Brakeman isn't present. Supports file filtering, confidence levels (high/medium/weak), specific check selection, and three detail levels (summary/standard/full).
- **`config.skip_tools`** - users can now exclude specific built-in tools: `config.skip_tools = %w[rails_security_scan]`. Defaults to empty (every built-in tool active).
- **Schema index hints** - `get_schema` standard detail now shows `[indexed]`/`[unique]` on columns, saving a round-trip to full detail.
- **Enum backing types** - `get_model_details` now shows integer vs string backing: `status: pending(0), active(1) [integer]`.
- **Search context lines default 2** - `search_code` now returns 2 lines of context by default (was 0). Eliminates follow-up calls for context.
- **`match_type` parameter for search** - `search_code` supports `match_type:"definition"` (only `def` lines) and `match_type:"class"` (only `class`/`module` lines).
- **Controller respond_to formats** - `get_controllers` surfaces `respond_to` formats (html, json) already collected by introspector.
- **Config database/auth/assets detection** - `get_config` now shows database adapter, auth framework (Devise/Rodauth/etc), and assets stack (Tailwind/esbuild/etc).
- **Frontend stack detection** - `get_conventions` detects frontend dependencies from package.json (Tailwind, React, TypeScript, Turbo, etc).
- **Validate fix suggestions** - semantic warnings now include actionable fix hints (migration commands, `dependent:` options, index commands).
- **Prism fallback indicator** - `validate` reports when Prism is unavailable so agents know semantic checks may be skipped.
- **Factory attributes/traits** - `get_test_info` full detail parses factory files to show attributes and traits, not just names.
- **Partial render locals** - `get_view` standard detail shows what locals each partial receives based on render call scanning.
- **Edit context header** - `get_edit_context` shows enclosing class/method name in response header.
- **Gem config location hints** - `get_gems` shows config file paths for 17 common gems (Devise, Sidekiq, Pundit, etc).
- **Stimulus lifecycle detection** - `get_stimulus` detects connect/disconnect/initialize lifecycle methods.
- **Route params inline** - `get_routes` standard detail shows required params: `[id]`, `[user_id, id]`.
- **Feature test coverage gaps** - `analyze_feature` reports which models/controllers/jobs lack test files.
- **Model macros surfaced** - `get_model_details` now shows `has_secure_password`, `encrypts`, `normalizes`, `generates_token_for`, `serialize`, `store`, `broadcasts`, attachments - all previously collected but hidden.
- **Model delegations and constants** - `get_model_details` shows `delegate :x, to: :y` and constants like `STATUSES = %w[pending completed]`.
- **Association FK column hints** - `get_model_details` shows `(fk: user_id)` on belongs_to associations.
- **Schema model references** - `get_schema` full detail shows which ActiveRecord models reference each table.
- **Schema column comments** - `get_schema` full detail shows database column comments when present.
- **Action Cable adapter detection** - `get_config` detects Action Cable adapter from cable.yml.
- **Gem version display** - `get_gems` shows version numbers from Gemfile.lock.
- **Package manager detection** - `get_conventions` detects npm/yarn/pnpm/bun from lock files.
- **Exact match search** - `search_code` supports `exact_match:true` for whole-word matching with `\b` boundaries.
- **Scaled defaults for big apps** - increased `max_tool_response_chars` (120K→200K), `max_search_results` (100→200), `max_validate_files` (20→50), `cache_ttl` (30→60s), `max_file_size` (2MB→5MB), `max_test_file_size` (500KB→1MB), `max_view_total_size` (5MB→10MB), `max_view_file_size` (500KB→1MB). Schema standard pagination 15→25, full 5→10. Methods shown per model 15→25. Routes standard 100→150.
- **AI-optimal tool ordering** - schema standard sorts tables by column count (complex first), model listing sorts by association count (central models first). Stops AI from missing important tables/models buried alphabetically.
- **Cross-reference navigation hints** - schema single-table suggests `rails_get_model_details`, model detail suggests `rails_get_controllers` + `rails_get_schema` + `rails_analyze_feature`, controller detail suggests `rails_get_routes` + `rails_get_view`. Reduces AI round-trips.
- **Schema adapter in summary** - `get_schema` summary shows database adapter (postgresql/mysql/sqlite3) so AI knows query syntax immediately.
- **App size detection** - `BaseTool.app_size` returns `:small`/`:medium`/`:large` based on model/table count for auto-tuning.
- **Doctor checks for Prism and Brakeman** - `rails ai:doctor` now reports availability of Prism parser and Brakeman security scanner.

### Fixed

- **JS fallback validator false-positives** - escaped backslashes before string-closing quotes (`"path\\"`) no longer cause false bracket mismatch errors. Replaced `prev_char` check with proper `escaped` toggle flag.

## [1.3.1] - 2026-03-23

### Fixed

- **Documentation audit** - updated tool count from 14 to 15 across README, GUIDE, CONTRIBUTING, server.json. Added `rails_get_design_system` documentation section to GUIDE.md. Updated SECURITY.md supported versions. Fixed spec count in CLAUDE.md. Added `rails_get_design_system` to README tool table. Updated `rails_analyze_feature` description to reflect full-stack discovery (services, jobs, views, Stimulus, tests, related models, env deps).
- **analyze_feature crash on complex models** - added type guards (`is_a?(Hash)`, `is_a?(Array)`) to all data access points preventing `no implicit conversion of Symbol into Integer` errors on models with many associations or complex data.

## [1.3.0] - 2026-03-23

### Added

- **Full-stack `analyze_feature` tool** - now discovers services, jobs with queue/retry config, views with partial/Stimulus refs, Stimulus controllers with targets/values/actions, test files with counts, related models via associations, concern tracing, callback chains, channels, mailers, and environment variable dependencies. One call returns the complete feature picture.
- **Modal pattern extraction** - detects overlay (`fixed inset-0 bg-black/50`) and modal card patterns
- **List item pattern extraction** - detects repeating card/item patterns from views
- **Shared partials with descriptions** - scans `app/views/shared/` and infers purpose (flash, navbar, status badge, loading, modal, etc.)
- **"When to use what" decision guide** - explicit rules: primary button for CTAs, danger for destructive, when to use shared partials
- **Bootstrap component extraction** - detects `btn-primary`, `card`, `modal`, `form-control`, `badge`, `alert`, `nav` patterns from Bootstrap apps
- **Tailwind `@apply` directive parsing** - extracts named component classes from CSS `@apply` rules
- **DaisyUI/Flowbite/Headless UI detection** - reports Tailwind plugin libraries from package.json
- **Animation/transition inventory** - extracts `transition-*`, `duration-*`, `animate-*`, `ease-*` patterns
- **Smarter JSONB strong params check** - only skips params matching JSON column names, validates the rest
- **Route-action fix suggestions** - suggests "add `def action; end`" when route exists but action is missing

### Fixed

- **`self` filtered from class methods** - no longer appears in model class method lists
- **Rules serializer methods cap raised to 20** - uses introspector's pre-filtered methods directly instead of redundant re-filtering
- **oklch token noise filtered** - complex color values (oklch, calc, var) hidden from summary, only shown in `detail:"full"`

## [1.2.1] - 2026-03-23

### Fixed

- **New models now discovered via filesystem fallback** - when `ActiveRecord::Base.descendants` misses a newly created model, the introspector scans `app/models/*.rb` and constantizes them. Fixes model invisibility until MCP restart.
- **Devise meta-methods no longer fill class/instance method caps** - filtered 40+ Devise-generated methods (authentication_keys=, email_regexp=, password_required?, etc.). Source-defined methods now prioritized over reflection-discovered ones.
- **Controller `unless:`/`if:` conditions now extracted** - filters like `before_action :authenticate_user!, unless: :devise_controller?` now show the condition. Previously silently dropped.
- **Empty string defaults shown as `""`** - schema tool now renders `""` instead of a blank cell for empty string defaults. AI can distinguish "no default" from "empty string default".
- **Implicit belongs_to validations labeled** - `presence on user` from `belongs_to :user` now shows `_(implicit from belongs_to)_` and filters phantom `(message: required)` options.
- **Array columns shown as `type[]`** in generated rules - `string` columns with `array: true` now render as `string[]` in schema rules.
- **External ID columns no longer hidden** - columns like `stripe_checkout_id` and `stripe_payment_id` are now shown in schema rules. Only conventional Rails FK columns (matching a table name) are filtered.
- **Column defaults shown in generated rules** - columns with non-nil defaults now show `(=value)` inline.
- **`analyze_feature` matches models by table name and underscore form** - `feature:"share"` now finds `PostShare` (via `post_shares` table and `post_share` underscore form), not just exact model name substring.

## [1.2.0] - 2026-03-23

### Added

- **Design system extraction** - ViewTemplateIntrospector now extracts canonical page examples (real HTML/ERB snippets from actual views), full color palette with semantic roles (primary/danger/success/warning), typography scale (sizes, weights, heading styles), layout patterns (containers, grids, spacing scale), responsive breakpoint usage, interactive state patterns (hover/focus/active/disabled), dark mode detection, and icon system identification.
- **New MCP tool: `rails_get_design_system`** - dedicated tool (15th) returns the app's design system: color palette, component patterns with real HTML examples, typography, layout conventions, responsive breakpoints. Supports `detail` parameter (summary/standard/full). Total MCP tools: 15.
- **DesignSystemHelper serializer module** - replaces flat component listings with actionable design guidance across all output formats (Claude, Cursor, Windsurf, Copilot, OpenCode). Shows components with semantic roles, canonical page examples in split rules, and explicit design rules.
- **DesignTokenIntrospector semantic categorization** - tokens now grouped into colors/typography/spacing/sizing/borders/shadows. Enhanced Tailwind v3 parsing for fontSize, spacing, borderRadius, and screens.

### Changed

- **"UI Patterns" section renamed to "Design System"** - richer content with color palette, typography, components, spacing conventions, interactive states, and design rules.
- **Design tokens consumed for the first time** - `context[:design_tokens]` data was previously extracted but never rendered. Now merged into design system output in all serializers and the new MCP tool.

## [1.1.1] - 2026-03-23

### Added

- **Full-preset stack overview in all serializers** - compact mode now surfaces summary lines for auth, Hotwire/Turbo, API, I18n, ActiveStorage, ActionText, assets, engines, and multi-database in generated context files (CLAUDE.md, AGENTS.md, .windsurfrules, and all split rules). Previously this data was only available via MCP tools.
- **`rails_analyze_feature` in all tool reference sections** - the 14th tool (added in v1.0.0) was missing from serializer output. Now listed in all generated files across Claude, Cursor, Windsurf, Copilot, and OpenCode formats.

### Fixed

- **Tool count corrected from 13 to 14** across all serializers to reflect `rails_analyze_feature` added in v1.0.0.

## [1.1.0] - 2026-03-23

### Changed

- **Default preset changed to `:full`** - all 28 introspectors now run by default, giving AI assistants richer context out of the box. Introspectors that don't find relevant data return empty hashes with zero overhead. Use `config.preset = :standard` for the previous 13-core default.

## [1.0.0] - 2026-03-23

### Added

- **New composite tool: `rails_analyze_feature`** - one call returns schema + models + controllers + routes for a feature area (e.g., `rails_analyze_feature(feature:"authentication")`). Total MCP tools: 14.
- **Custom tool registration API** - `config.custom_tools << MyCompany::PolicyCheckTool` lets teams extend the MCP server with their own tools.
- **Structured error responses with fuzzy suggestions** - `not_found_response` helper in BaseTool with "Did you mean?" fuzzy matching (substring + prefix) and `recovery_action` hints. Applied to schema, models, controllers, and stimulus lookups. AI agents self-correct on first retry.
- **Cache keys on paginated responses** - every paginated response includes `cache_key` from fingerprint so agents detect stale data between page fetches. Applied to schema, models, controllers, and stimulus pagination.

### Changed

- **LLM-optimized tool descriptions (all 14 tools)** - every description now follows "what it does / Use when: / key params" format so AI agents pick the right tool on first try.

## [0.15.10] - 2026-03-23

### Changed

- **Gemspec description rewritten** - repositioned from feature list to value proposition: mental model, semantic validation, cross-file error detection.

## [0.15.9] - 2026-03-23

### Added

- **Deep diagnostic checks in `rails ai:doctor`** - upgraded from 13 shallow file-existence checks to 20 deep checks: pending migrations, context file freshness, .mcp.json validation, introspector health (dry-runs each one), preset coverage (detects features not in preset), .env/.master.key gitignore check, auto_mount production warning, schema/view size vs limits.

## [0.15.8] - 2026-03-23

### Added

- **Semantic validation (`level:"rails"`)** - `rails_validate` now supports `level:"rails"` for deep semantic checks beyond syntax: partial existence, route helper validity, column references vs schema, strong params vs schema columns, callback method existence, route-action consistency, `has_many` dependent options, missing FK indexes, and Stimulus controller file existence.

## [0.15.7] - 2026-03-22

### Changed

#### Improved

- **Hybrid filter extraction** - controller filters now use reflection for complete names (handles inheritance + skips), with source parsing from the inheritance chain for only/except constraints.
- **Callback source fallback** - when reflection returns nothing (e.g. CI), falls back to parsing callback declarations from model source files.
- **ERB validation accuracy** - in-process compilation with `<%=` → `<%` pre-processing and yield wrapper eliminates false positives from block-form helpers.
- **Schema static parser** - now extracts `null: false`, `default:`, `array: true` from schema.rb columns, and parses `add_foreign_key` declarations.
- **Array column display** - schema tool shows PostgreSQL array types as `string[]`, `integer[]`, etc.
- **Concern test lookup** - `rails_get_test_info(model:"PlanLimitable")` searches concern test paths.
- **Controller flexible matching** - underscore-based normalization handles CamelCase, snake_case, and slash notation consistently.

## [0.15.6] - 2026-03-22

### Added

- **7 new configurable options** - `excluded_controllers`, `excluded_route_prefixes`, `excluded_concerns`, `excluded_filters`, `excluded_middleware`, `search_extensions`, `concern_paths` for stack-specific customization.
- **Configurable file size limits** - `max_file_size`, `max_test_file_size`, `max_schema_file_size`, `max_view_total_size`, `max_view_file_size`, `max_search_results`, `max_validate_files` all exposed via `Configuration`.
- **Class methods in model detail** - `rails_get_model_details` now shows class methods section.
- **Custom validate methods** - `validate :method_name` calls extracted from source and shown in model detail.

### Fixed

- **Schema defaults always visible** - Null and Default columns always shown (NOT NULL marked bold). Previous token-saving logic accidentally hid critical migration data.
- **Optional associations** - `belongs_to` with `optional: true` now shows `[optional]` flag.
- **Concern methods inline** - shows public methods from concern source files (e.g. `Publishable - publishable?, publish!`).
- **MCP tool error messages** - all tools now show available values on error/not-found for AI self-correction.

## [0.15.5] - 2026-03-22

### Fixed

- **ERB validation** - now catches missing `<% end %>` by compiling ERB to Ruby then syntax-checking the result (was only checking ERB tag syntax).
- **Controller namespace format** - accepts both `Bonus::CrisesController` and `bonus/crises` (cross-tool consistency).
- **Layouts discoverable** - `controller:"layouts"` now works in view tool.
- **Validate error detail** - Ruby shows up to 5 error lines, JS shows 3 (was truncated to 1).
- **Invalid/empty regex** - early validation with clear error messages instead of silent fail.
- **Route count accuracy** - shows filtered count when `app_only:true`, not unfiltered total.
- **Namespace test lookup** - supports `bonus/crises` format and flat test directories.
- **Empty inputs** - `near:""` in edit_context and `pattern:""` in search return helpful errors.

## [0.15.4] - 2026-03-22

### Fixed

- **View subfolder paths** - listings now show full relative paths (`admin/comments/index.html.erb`) instead of just basenames.
- **Controller flexible matching** - `"posts"`, `"PostsController"`, `"postscontroller"` all resolve (matches other tools' forgiving lookup).
- **View path traversal** - explicit `..` and absolute path rejection before any filesystem operation.
- **Schema case-insensitive** - table lookup now case-insensitive (matches models/routes/etc.).
- **limit:0 silent empty** - uses default instead of returning empty results.
- **offset past end** - shows "Use `offset:0` to start over" instead of empty response.
- **Search ordering** - deterministic results via `--sort=path` on ripgrep.
- **Generated context prepended** - `<!-- BEGIN rails-ai-context -->` section now placed at top of existing files (AI reads top-to-bottom, may truncate at token limits).

### Added

- **Pagination on models, controllers, stimulus** - `limit`/`offset` params (default 50) with "end of results" hints. Prevents token bombs on large apps.

## [0.15.3] - 2026-03-22

### Fixed

- **Schema `add_index` column parsing** - option keys (e.g. `unique`, `name`) were being picked up as column names (PR #12).
- **Windsurf test command** - extracted `TestCommandDetection` shared module; Windsurf now shows specific test command instead of generic "Run tests after changes".

### Changed

- **Documentation** - updated all docs (README, CLAUDE.md, GUIDE.md, SECURITY.md, CHANGELOG, server.json, install generator) to match v0.15.x codebase. Fixed spec counts, file counts, preset counts, config options, and supported versions.

## [0.15.2] - 2026-03-22

### Fixed

- **Test command detection** - Serializers now use detected test framework (minitest → `rails test`, rspec → `bundle exec rspec`) instead of hardcoding `bundle exec rspec`. Default is `rails test` (the Rails default). Contributed by @curi (PR #13).

## [0.15.1] - 2026-03-22

### Fixed

- **Copilot serializer** - Show all model associations (not capped at 3), use human-readable architecture/pattern labels.
- **OpenCode rules serializer** - Filter framework controllers (Devise) from AGENTS.md output, show all associations, match `before_action` with `!`/`?` suffixes.

## [0.15.0] - 2026-03-22

### Security

- **Sensitive file blocking** - `search_code` and `get_edit_context` now block access to `.env*`, `*.key`, `*.pem`, `config/master.key`, `config/credentials.yml.enc`. Configurable via `config.sensitive_patterns`.
- **Credentials key names redacted** - Replaced `credentials_keys` (exposed names like `stripe_secret_key`) with `credentials_configured` boolean. No more information disclosure via JSON output or MCP resources.
- **View content size cap** - `collect_all_view_content` capped at 5MB total / 500KB per file to prevent memory exhaustion.
- **Schema file size limits** - 10MB limit on `schema.rb`/`structure.sql` parsing. Cached `schema.rb` reads to avoid re-reading per table.

### Added

- **Token optimization (~1,500-2,700 tokens/session saved)**:
  - Filter framework filters (`verify_authenticity_token`, etc.) from controller output
  - Filter framework/gem concerns (`Devise::*`, `Turbo::*`, `*::Generated*`) from models
  - Combine duplicate PUT/PATCH routes into single `PATCH|PUT` entry
  - Only show Nullable/Default columns when they have meaningful values
  - Drop gem version numbers from default output
  - Single HTML naming hint for Stimulus (not per-controller)
  - Only show non-default middleware and initializers in config
  - Group sibling controllers/routes with identical structure
  - Compress repeated Tailwind classes in view full output
  - Strip inline SVGs from view content
  - Separate active vs lifecycle-only Stimulus controllers

### Fixed

- **Controller staleness** - Source-file parsing for actions/filters instead of Ruby reflection. Filesystem discovery for new controllers not yet loaded as classes.
- **Schema `t.index` format** - Parse indexes inside `create_table` blocks (not just `add_index` outside).
- **Stimulus nested values** - Brace-depth counting for single-line `{ active: { type: String, default: "overview" } }`.
- **Stimulus phantom `type:Number`** - Exclude `type`/`default` as value names (JS keywords, not Stimulus values).
- **Search context_lines** - Use `--field-context-separator=:` for ripgrep `-C` output compatibility.
- **Schema defaults** - Supplement live DB nil defaults with values from `schema.rb`.
- **Config missing data** - Added `queue_adapter` and `mailer` settings to config introspector and tool.
- **View garbled fields** - Only extract from `@variable.field` patterns (not arbitrary method chains).
- **View shared partials** - `controller:"shared"` now finds partials in `app/views/shared/`.
- **View full detail** - Lists available controllers when no controller specified.
- **Edit context hint** - "Also found" only shown for matches outside the context window.
- **Model file structure** - Compressed to single-line format.
- **Strong params body** - Action detail now shows the actual `permit(...)` call.
- **AR-generated methods** - Filter `build_*`, `*_ids=`, etc. from model instance methods.

## [0.14.0] - 2026-03-20

### Fixed

- **Schema 0 indexes** - Fixed composite index parsing in schema.rb (regex didn't match array syntax) and structure.sql (`.first` only took first column). Both single and composite indexes now extracted correctly.
- **Stale routes after editing routes.rb** - Route introspector now calls `routes_reloader.execute_if_updated` to force Rails to reload routes before extraction.
- **Config "not available"** - Added `:config` to `:standard` preset. Was `:full` only, so default users never saw config data.
- **Stimulus values lost name** - Fixed parsing for both simple (`name: Type`) and complex (`name: { type: Type, default: val }`) formats. Now shows `max: Number (default: 3)`.
- **Model concerns noise** - Filtered out internal Rails modules (ActiveRecord::, ActiveModel::, Kernel, JSON::, etc.) from concerns list.

### Added

- **Route helpers in standard detail** - `rails_get_routes(detail: "standard")` now includes route helper names alongside paths.
- **`app_only` filter for routes** - `rails_get_routes(app_only: true)` (default) hides internal Rails routes (Active Storage, Action Mailbox, Conductor).
- **Search context lines** - `rails_search_code(context_lines: 2)` adds surrounding lines to matches (passes `-C` to ripgrep).
- **Stimulus dash/underscore normalization** - Both `weekly-chart` and `weekly_chart` work for controller lookup. Output shows HTML `data-controller` attribute.
- **Model public method signatures** - `rails_get_model_details(model: "Post")` shows method names with params from source, stopping at private boundary.

## [0.13.1] - 2026-03-20

### Changed

- **View summary** - now shows partials used by each view.
- **Model details** - shows method signatures (name + parameters) instead of just method names.
- Removed unused demo files; fixed GUIDE.md preset tables.

## [0.13.0] - 2026-03-20

### Added

- **`rails_validate` MCP tool** - batch syntax validation for Ruby, ERB, and JavaScript files. Replaces separate `ruby -c`, ERB check, and `node -c` calls. Returns pass/fail for each file with error details. Uses `Open3.capture2e` (no shell execution). Falls back to brace-matching when Node.js is unavailable.
- **Model constants extraction** - introspects `STATUSES = %w[...]` style constants and includes them in model context.
- **Global before_actions in controller rules** - OpenCode AGENTS.md now shows ApplicationController before_actions.
- **Service objects and jobs listed** - OpenCode controller AGENTS.md now lists service objects and background jobs.
- **Validate spec** - 8 tests covering happy path, syntax errors, path traversal, MAX_FILES, unsupported types.

### Security

- **Validate tool uses Open3 array form** - no shell execution for `ruby -c`, ERB compilation, or `node -c`. Fixed critical shell quoting bug in ERB validation that caused it to always fail.
- **File size limit** on JavaScript fallback validation (2MB).
- **`which node` check uses array form** - `system("which", "node")` instead of shell string.

### Fixed

- ERB validation was broken due to shell quoting bug (backticks + nested quotes). Replaced with `Open3.capture2e("ruby", "-e", script, ARGV[0])`.
- Rubocop offenses in validate.rb (18 spacing issues auto-corrected).

## [0.12.0] - 2026-03-20

### Added

- **Design Token Introspector** - auto-detects CSS framework and extracts tokens from Tailwind v3/v4, Bootstrap/Sass, plain CSS custom properties, Webpacker-era stylesheets, and ViewComponent sidecar CSS. Tested across 8 CSS setups. Added to standard preset.
- **`rails_get_edit_context` MCP tool** - purpose-built for surgical edits. Returns code around a match point with line numbers. Replaces the Read + Edit workflow with a single call.
- **Line numbers in action source** - `rails_get_controllers(action: "index")` now returns start/end line numbers for targeted editing.
- **Model file structure** - `rails_get_model_details(model: "Post")` now returns line ranges for each section (associations, validations, scopes, etc.).

### Changed

- **MCP instructions updated** - "Use MCP for reference files (schema, routes, tests). Read directly if you'll edit." Prevents unnecessary double-reads.
- **UI pattern extractor rewritten** - semantic labels (primary/secondary/danger), deduplication, 12+ component types, color scheme + radius + form layout extraction, framework-agnostic.
- **Schema rules include column types** - `status:string, intake:jsonb` instead of just names. Also shows foreign keys, indexes, and enum values.
- **View standard detail enhanced** - shows partial fields, helper methods, and shared partials.

### Security

- **File.realpath symlink protection** on all file-reading tools (get_view, get_edit_context, get_test_info, search_code).
- **File size limits** - 2MB on controllers/models/views, 500KB on test files.
- **Ripgrep flag injection prevention** - `--` separator before user pattern.
- **Nil guards** on all component rendering across 10 serializers.
- **Non-greedy regex** - ReDoS prevention in card/input/label pattern matching.
- **UTF-8 encoding safety** - all File.read calls handle binary/non-UTF-8 files gracefully.

### Fixed

- Off-by-one in model structure section line ranges.
- Stimulus sort crash on nil controller name.
- Secondary button picking up disabled states (`cursor-not-allowed`).
- Progress bars misclassified as badges.
- Input detection picking up alert divs instead of actual inputs.

## [0.11.0] - 2026-03-20

### Added

- **UI pattern extraction** - scans all views for repeated CSS class patterns. Detects buttons, cards, inputs, labels, badges, links, headings, flashes, alerts. Added to ALL serializers (root files + split rules for Claude, Cursor, Windsurf, Copilot, OpenCode).
- **View partial structure** - `rails_get_view(detail: "standard")` shows model fields and helper methods used by each partial.
- **Schema column names** - `.claude/rules/rails-schema.md` shows key column names with types, foreign keys, indexes, and enum values. Keeps polymorphic `_type`, STI `type`, and soft-delete `deleted_at` columns.

## [0.10.2] - 2026-03-20

### Security

- **ReDoS protection** - added regex timeout and converted greedy quantifiers to non-greedy across all pattern matching.
- **File size limits** - added size caps on parsed files to prevent memory exhaustion from oversized inputs.

## [0.10.1] - 2026-03-19

### Changed

- Patch release for RubyGems republish (no code changes).

## [0.10.0] - 2026-03-19

### Added

- **`rails_get_view` MCP tool** - get view template contents, partials, Stimulus references. Filter by controller or specific path. Supports summary/standard/full detail levels. Eliminates reading 490+ lines of view files per task. ([#7](https://github.com/crisnahine/rails-ai-context/issues/7))
- **`rails_get_stimulus` MCP tool** - get Stimulus controller details (targets, values, actions, outlets, classes). Filter by controller name. Wraps existing StimulusIntrospector. ([#8](https://github.com/crisnahine/rails-ai-context/issues/8))
- **`rails_get_controllers` `action` parameter** - returns actual action source code + applicable filters instead of the entire controller file. Saves ~1,400 tokens per call. ([#9](https://github.com/crisnahine/rails-ai-context/issues/9))
- **`rails_get_test_info` enhanced** - now supports `detail` levels (summary/standard/full), `model` and `controller` params to find existing tests, fixture/factory names, test helper setup. ([#10](https://github.com/crisnahine/rails-ai-context/issues/10))
- **ViewTemplateIntrospector** - new introspector that reads view file contents and extracts partial references and Stimulus data attributes.
- **Stimulus and view_templates in standard preset** - both introspectors now in `:standard` preset (11 introspectors, was 10).

## [0.9.0] - 2026-03-19

### Added

- **`config.generate_root_files` option** - when set to `false`, skips generating root-level context files (CLAUDE.md, AGENTS.md, .windsurfrules, copilot-instructions.md, .ai-context.json) while still generating all split rules (.claude/rules/, .cursor/rules/, .windsurf/rules/, .github/instructions/). Defaults to `true`.
- **Section markers on root files** - generated content in CLAUDE.md, AGENTS.md, .windsurfrules, and copilot-instructions.md is now wrapped in `<!-- BEGIN rails-ai-context -->` / `<!-- END rails-ai-context -->` markers. User content outside the markers is preserved on re-generation. Existing files without markers get the marked section appended.
- **App overview split rules** - new `rails-context.md` in `.claude/rules/` and `rails-context.instructions.md` in `.github/instructions/` provide a compact app overview (stack, models, routes, gems, architecture) so context is available even when root files are disabled.

### Changed

- **Removed `.cursorrules` root file** - Cursor officially deprecated `.cursorrules` in favor of `.cursor/rules/`. The `:cursor` format now generates only `.cursor/rules/*.mdc` split rules. The `rails-project.mdc` split rule (with `alwaysApply: true`) already provides the project overview.
- **License changed from AGPL-3.0 to MIT** - removes the copyleft blocker for SaaS and commercial projects.

## [0.8.5] - 2026-03-19

### Fixed

- **Thread-safe shared tool cache** - `BaseTool.cached_context` now uses a Mutex-protected shared cache across all 9 tool subclasses. Previously, each subclass cached independently (up to 9 redundant introspections after invalidation) and had no synchronization for multi-threaded servers like Puma. ([#2](https://github.com/crisnahine/rails-ai-context/issues/2))
- **SearchCode ripgrep total result cap** - `rg --max-count N` limits matches per file, not total. A search with `max_results: 5` against a large codebase could return hundreds of results. Now capped with `.first(max_results)` after parsing, matching the Ruby fallback behavior. ([#3](https://github.com/crisnahine/rails-ai-context/issues/3))
- **JobIntrospector Proc queue fallback** - when a Proc-based `queue_name` raises during introspection, the queue now falls back to `"default"` instead of producing garbage like `"#<Proc:0x00007f...>"`. ([#4](https://github.com/crisnahine/rails-ai-context/issues/4))
- **CLI `version` command crash** - `rails-ai-context version` crashed with `LoadError` due to wrong `require_relative` path (`../rails_ai_context/version` instead of `../lib/rails_ai_context/version`). ([#5](https://github.com/crisnahine/rails-ai-context/issues/5))

### Changed

#### Documentation

- **Standalone CLI documented** - the `rails-ai-context` executable (serve, context, inspect, watch, doctor, version) is now documented in README, GUIDE, and CLAUDE.md.

## [0.8.4] - 2026-03-19

### Added

- **`structure.sql` support** - the schema introspector now parses `db/structure.sql` when no `db/schema.rb` exists and no database connection is available. Extracts tables, columns (with SQL type normalization), indexes, and foreign keys from PostgreSQL dump format. Prefers `schema.rb` when both exist.
- **Fingerprinter watches `db/structure.sql`** - file changes to `structure.sql` now trigger cache invalidation and live reload.

## [0.8.3] - 2026-03-19

### Changed

- **License published to RubyGems** - v0.8.2 changed the license from MIT to AGPL-3.0 but the gem was not republished. This release ensures the AGPL-3.0 license is reflected on RubyGems.

## [0.8.2] - 2026-03-19

### Changed

- **License** - changed from MIT to AGPL-3.0 to protect against unauthorized clones and ensure derivative works remain open source.
- **CI: auto-publish to MCP Registry** - the release workflow now automatically publishes to the MCP Registry via `mcp-publisher` with GitHub OIDC auth. No manual `mcp-publisher login` + `publish` needed.

## [0.8.1] - 2026-03-19

### Added

- **OpenCode support** - generates `AGENTS.md` (native OpenCode context file) plus per-directory `app/models/AGENTS.md` and `app/controllers/AGENTS.md` that OpenCode auto-loads when reading files in those directories. Falls back to `CLAUDE.md` when no `AGENTS.md` exists. New command: `rails ai:context:opencode`.

### Fixed

- **Live reload LoadError in HTTP mode** - when `live_reload = true` and the `listen` gem was missing, the `start_http` method's rescue block (for rackup fallback) swallowed the live reload error, producing a confusing rack error instead of the correct "listen gem required" message. The rescue is now scoped to the rackup require only.
- **Dangling @live_reload reference** - `@live_reload` was assigned before `start` was called. If `start` raised LoadError, the instance variable pointed to a non-functional object. Now only assigned after successful start.

## [0.8.0] - 2026-03-19

### Added

- **MCP Live Reload** - when running `rails ai:serve`, file changes automatically invalidate tool caches and send MCP notifications (`notifications/resources/list_changed`) to connected AI clients. The AI's context stays fresh without manual re-querying. Requires the `listen` gem (enabled by default when available). Configurable via `config.live_reload` (`:auto`, `true`, `false`) and `config.live_reload_debounce` (default: 1.5s).
- **Live reload doctor check** - `rails ai:doctor` now warns when the `listen` gem is not installed.

## [0.7.1] - 2026-03-19

### Added

- **Full MCP tool reference in all context files** - every generated file (CLAUDE.md, .cursorrules, .windsurfrules, copilot-instructions.md) now includes complete tool documentation with parameters, detail levels, pagination examples, and usage workflow. Dedicated `rails-mcp-tools` split rule files added for Claude, Cursor, Windsurf, and Copilot.
- **MCP Registry listing** - published to the [official MCP Registry](https://registry.modelcontextprotocol.io) as `io.github.crisnahine/rails-ai-context` via mcpb package type.

### Fixed

- **Schema version parsing** - versions with underscores (e.g. `2024_01_15_123456`) were truncated to the first digit group. Now captures the full version string.
- **Documentation** - updated README (detail levels, pagination, generated file tree, config options), SECURITY.md (supported versions), CONTRIBUTING.md (project structure), gemspec (post-install message), demo_script.sh (all 17 generated files).

## [0.7.0] - 2026-03-19

### Added

- **Detail levels on MCP tools** - `detail:"summary"`, `detail:"standard"` (default), `detail:"full"` on `rails_get_schema`, `rails_get_routes`, `rails_get_model_details`, `rails_get_controllers`. AI calls summary first, then drills down. Based on Anthropic's recommended MCP pattern.
- **Pagination** - `limit` and `offset` parameters on schema and routes tools for apps with hundreds of tables/routes.
- **Response size safety net** - Configurable hard cap (`max_tool_response_chars`, default 120K) on tool responses. Truncated responses include hints to use filters.
- **Compact CLAUDE.md** - New `:compact` context mode (default) generates ≤150 lines per Claude Code's official recommendation. Contains stack overview, key models, and MCP tool usage guide.
- **Full mode preserved** - `config.context_mode = :full` retains the existing full-dump behavior. Also available via `rails ai:context:full` or `CONTEXT_MODE=full`.
- **`.claude/rules/` generation** - Generates quick-reference files in `.claude/rules/` for schema and models. Auto-loaded by Claude Code alongside CLAUDE.md.
- **Cursor MDC rules** - Generates `.cursor/rules/*.mdc` files with YAML frontmatter (globs, alwaysApply). Project overview is always-on; model/controller rules auto-attach when working in matching directories. Legacy `.cursorrules` kept for backward compatibility.
- **Windsurf 6K compliance** - `.windsurfrules` is now hard-capped at 5,800 characters (within Windsurf's 6,000 char limit). Generates `.windsurf/rules/*.md` for the new rules format.
- **Copilot path-specific instructions** - Generates `.github/instructions/*.instructions.md` with `applyTo` frontmatter for model and controller contexts. Main `copilot-instructions.md` respects compact mode (≤500 lines).
- **`rails ai:context:full` task** - Dedicated rake task for full context dump.
- **Configurable limits** - `claude_max_lines` (default: 150), `max_tool_response_chars` (default: 120K).

### Changed

- Default `context_mode` is now `:compact` (was implicitly `:full`). Existing behavior available via `config.context_mode = :full`.
- Tools default to `detail:"standard"` which returns bounded results, not unlimited.
- All tools return pagination hints when results are truncated.
- `.windsurfrules` now uses dedicated `WindsurfSerializer` instead of sharing `RulesSerializer` with Cursor.

## [0.6.0] - 2026-03-18

### Added

- **Migrations introspector** - Discovers migration files, pending migrations, recent history, schema version, and migration statistics. Works without DB connection.
- **Seeds introspector** - Analyzes db/seeds.rb structure, discovers seed files in db/seeds/, detects which models are seeded, and identifies patterns (Faker, environment conditionals, find_or_create_by).
- **Middleware introspector** - Discovers custom Rack middleware in app/middleware/, detects patterns (auth, rate limiting, tenant isolation, logging), and categorizes the full middleware stack.
- **Engine introspector** - Discovers mounted Rails engines from routes.rb with paths and descriptions for 23+ known engines (Sidekiq::Web, Flipper::UI, PgHero, ActiveAdmin, etc.).
- **Multi-database introspector** - Discovers multiple databases, replicas, sharding config, and model-specific `connects_to` declarations. Works with database.yml parsing fallback.
- **2 new MCP resources** - `rails://migrations`, `rails://engines`
- **Migrations added to :standard preset** - AI tools now see migration context by default
- **Doctor check** - New `check_migrations` diagnostic
- **Fingerprinter** - Now watches `db/migrate/`, `app/middleware/`, and `config/database.yml`

### Changed

- Default `:standard` preset expanded from 8 to 9 introspectors (added `:migrations`)
- Default `:full` preset expanded from 21 to 26 introspectors
- Doctor checks expanded from 11 to 12
- Static MCP resources expanded from 7 to 9

## [0.5.2] - 2026-03-18

### Fixed

- **MCP tool nil crash** - All 9 MCP tools now handle missing introspector data gracefully instead of crashing with `NoMethodError` when the introspector is not in the active preset (e.g. `rails_get_config` with `:standard` preset)
- **Zeitwerk dependency** - Changed from open-ended `>= 2.6` to pessimistic `~> 2.6` per RubyGems best practices
- **Documentation** - Updated CONTRIBUTING.md, CHANGELOG.md, and CLAUDE.md to reflect Zeitwerk autoloading, introspector presets, and `.mcp.json` auto-discovery changes

## [0.5.1] - 2026-03-18

### Fixed

- Documentation updates and animated demo GIF added to README.
- Zeitwerk autoloading fixes for edge cases.

## [0.5.0] - 2026-03-18

### Added

- **Introspector presets** - `:standard` (8 core introspectors, fast) and `:full` (all 21, thorough) via `config.preset = :standard`
- **`.mcp.json` auto-discovery** - Install generator creates `.mcp.json` so Claude Code and Cursor auto-detect the MCP server with zero manual config
- **Zeitwerk autoloading** - Replaced 47 `require_relative` calls with Zeitwerk for faster boot and conventional file loading
- **Automated release workflow** - GitHub Actions publishes to RubyGems via trusted publishing when a version tag is pushed
- **Version consistency check** - Release workflow verifies git tag matches `version.rb` before publishing
- **Auto GitHub Release** - Release notes extracted from CHANGELOG.md automatically
- **Dependabot** - Weekly automated dependency and GitHub Actions updates
- **README demo GIF** - Animated terminal recording showing install, doctor, and context generation
- **SECURITY.md** - Security policy with supported versions and reporting process
- **CODE_OF_CONDUCT.md** - Contributor Covenant v2.1
- **GitHub repo topics** - Added discoverability keywords (rails, mcp, ai, etc.)

### Changed

- Default introspectors reduced from 21 to 8 (`:standard` preset) for faster boot; use `config.preset = :full` for all 21
- New files auto-loaded by Zeitwerk - no manual `require_relative` needed when adding introspectors or tools

## [0.4.0] - 2026-03-18

### Added

- **14 new introspectors** - Controllers, Views, Turbo/Hotwire, I18n, Config, Active Storage, Action Text, Auth, API, Tests, Rake Tasks, Asset Pipeline, DevOps, Action Mailbox
- **3 new MCP tools** - `rails_get_controllers`, `rails_get_config`, `rails_get_test_info`
- **3 new MCP resources** - `rails://controllers`, `rails://config`, `rails://tests`
- **Model introspector enhancements** - Extracts `has_secure_password`, `encrypts`, `normalizes`, `delegate`, `serialize`, `store`, `generates_token_for`, `has_one_attached`, `has_many_attached`, `has_rich_text`, `broadcasts_to` via source parsing
- **Stimulus introspector enhancements** - Extracts `outlets` and `classes` from controllers
- **Gem introspector enhancements** - 30+ new notable gems: monitoring (Sentry, Datadog, New Relic, Skylight), admin (ActiveAdmin, Administrate, Avo), pagination (Pagy, Kaminari), search (Ransack, pg_search, Searchkick), forms (SimpleForm), utilities (Faraday, Flipper, Bullet, Rack::Attack), and more
- **Convention detector enhancements** - Detects concerns, validators, policies, serializers, notifiers, Phlex, PWA, encrypted attributes, normalizations
- **Markdown serializer sections** - All 14 new introspector sections rendered in generated context files
- **Doctor enhancements** - 4 new checks: controllers, views, i18n, tests (11 total)
- **Fingerprinter expansion** - Watches `app/controllers`, `app/views`, `app/jobs`, `app/mailers`, `app/channels`, `app/javascript/controllers`, `config/initializers`, `lib/tasks`; glob now covers `.rb`, `.rake`, `.js`, `.ts`, `.erb`, `.haml`, `.slim`, `.yml`

### Fixed

- **YAML parsing** - `YAML.load_file` calls now pass `permitted_classes: [Symbol], aliases: true` for Psych 4 (Ruby 3.1+) compatibility
- **Rake task parser** - Fixed `@last_desc` instance variable leaking between files; fixed namespace tracking with indent-based stack
- **Vite detection** - Changed `File.exist?("vite.config")` to `Dir.glob("vite.config.*")` to match `.js`/`.ts`/`.mjs` extensions
- **Health check regex** - Added word boundaries to avoid false positives on substrings (e.g. "groups" matching "up")
- **Multi-attribute macros** - `normalizes :email, :name` now captures all attributes, not just the first
- **Stimulus action regex** - Requires `method(args) {` pattern to avoid matching control flow keywords
- **Controller respond_to** - Simplified format extraction to avoid nested `end` keyword issues
- **GetRoutes nil guard** - Added `|| {}` fallback for `by_controller` to prevent crash on partial introspection data
- **GetSchema nil guard** - Added `|| {}` fallback for `schema[:tables]` to prevent crash on partial schema data
- **View layout discovery** - Added `File.file?` filter to exclude directories from layout listing
- **Fingerprinter glob** - Changed from `**/*.rb` to multi-extension glob to detect changes in `.rake`, `.js`, `.ts`, `.erb` files

### Changed

- Default introspectors expanded from 7 to 21
- MCP tools expanded from 6 to 9
- Static MCP resources expanded from 4 to 7
- Doctor checks expanded from 7 to 11
- Test suite expanded from 149 to 247 examples with exact value assertions

## [0.3.0] - 2026-03-18

### Added

- **Cache invalidation** - TTL + file fingerprinting for MCP tool cache (replaces permanent `||=` cache)
- **MCP Resources** - Static resources (`rails://schema`, `rails://routes`, `rails://conventions`, `rails://gems`) and resource template (`rails://models/{name}`)
- **Per-assistant serializers** - Claude gets behavioral rules, Cursor/Windsurf get compact rules, Copilot gets task-oriented GFM
- **Stimulus introspector** - Extracts Stimulus controller targets, values, and actions from JS/TS files
- **Database stats introspector** - Opt-in PostgreSQL approximate row counts via `pg_stat_user_tables`
- **Auto-mount HTTP middleware** - Rack middleware for MCP endpoint when `config.auto_mount = true`
- **Diff-aware regeneration** - Context file generation skips unchanged files
- **`rails ai:doctor`** - Diagnostic command with AI readiness score (0-100)
- **`rails ai:watch`** - File watcher that auto-regenerates context files on change (requires `listen` gem)

### Fixed

- **Shell injection in SearchCode** - Replaced backtick execution with `Open3.capture2` array form; added file_type validation, max_results cap, and path traversal protection
- **Scope extraction** - Fixed broken `model.methods.grep(/^_scope_/)` by parsing source files for `scope :name` declarations
- **Route introspector** - Fixed `route.internal?` compatibility with Rails 8.1

### Changed

- `generate_context` now returns `{ written: [], skipped: [] }` instead of flat array
- Default introspectors now include `:stimulus`

## [0.2.0] - 2026-03-18

### Added

- Named rake tasks (`ai:context:claude`, `ai:context:cursor`, etc.) that work without quoting in zsh
- AI assistant summary table printed after `ai:context` and `ai:inspect`
- `ENV["FORMAT"]` fallback for `ai:context_for` task
- Format validation in `ContextFileSerializer` - unknown formats now raise `ArgumentError` with valid options

### Fixed

- `rails ai:context_for[claude]` failing in zsh due to bracket glob interpretation
- Double introspection in `ai:context` and `ai:context_for` tasks (removed unused `RailsAiContext.introspect` calls)

## [0.1.0] - 2026-03-18

### Added

- Initial release
- Schema introspection (live DB + static schema.rb fallback)
- Model introspection (associations, validations, scopes, enums, callbacks, concerns)
- Route introspection (HTTP verbs, paths, controller actions, API namespaces)
- Job introspection (ActiveJob, mailers, Action Cable channels)
- Gem analysis (40+ notable gems mapped to categories with explanations)
- Convention detection (architecture style, design patterns, directory structure)
- 6 MCP tools: `rails_get_schema`, `rails_get_routes`, `rails_get_model_details`, `rails_get_gems`, `rails_search_code`, `rails_get_conventions`
- Context file generation: CLAUDE.md, .cursorrules, .windsurfrules, .github/copilot-instructions.md, JSON
- Rails Engine with Railtie auto-setup
- Install generator (`rails generate rails_ai_context:install`)
- Rake tasks: `ai:context`, `ai:serve`, `ai:serve_http`, `ai:inspect`
- CLI executable: `rails-ai-context serve|context|inspect`
- Stdio + Streamable HTTP transport support via official mcp SDK
- CI matrix: Ruby 3.2/3.3/3.4 × Rails 7.1/7.2/8.0
