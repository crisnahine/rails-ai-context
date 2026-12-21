# Glossary

Terms this project uses in a narrower sense than everyday English. One entry per term that has caused a naming collision or an ambiguous read.

## Environment

Overloaded. Always qualify it; never use "environment" bare in a tool name, an introspector name, or a config key.

**Process environment** - the environment variables a running app sees, plus the places they are declared (`ENV[]` call sites, `.env.example`, Dockerfile, credentials keys). Served by `rails_get_config(section:"env")`: `EnvIntrospector` reads the variables and the `ENV[]` call sites, and the tool reads the other places itself.

**Environment config** - what `config/environments/*.rb` declares per environment: the assigned `config.*` keys and the values of the notable toggles. Served by `rails_get_config(section:"env_config")`, read by `EnvConfigIntrospector`.

**Environment** (unqualified, as data) - a single named Rails environment: development, production, staging. This is the only sense in which the bare word is allowed, and only as a value, never as a name. The `:environments` payload key means "the list of these", which is why it kept its name when the introspector was renamed.

## AI tool

The assistant a user points at their app: claude, cursor, copilot, opencode, codex. What the gem generates for one is its **context files**: the root file it reads (`CLAUDE.md` for Claude Code, `AGENTS.md` for Cursor, OpenCode and Codex, `.github/copilot-instructions.md` for Copilot) and its rules (`.claude/rules/`, `.cursor/rules/`, `.github/instructions/`, and `app/models/AGENTS.md` and `app/controllers/AGENTS.md` for OpenCode and Codex).

Avoid "format" for either sense - claude is not a file format, and the word collides with real formatting elsewhere in the code. The public config key `ai_tools` already uses the canonical term.

`Install::AiTool` is the one table of what each means: name, context files, the root files it reads (`reads`), MCP config shape, legacy leftovers, and the files an earlier release wrote a block into and this one no longer writes (`retired_paths`: `.cursorrules`). `Install::SelectionRecord` owns which ones the user picked - written to YAML always, and to the initializer line when the caller asks for it and the line is in a shape it can rewrite (an ordinary `ai:context` run refreshes the YAML only), read initializer-first because that is the file a user hand-edits.

**Load plan** - which root files the chosen AI tools get and what each holds, so the root content is written once into a file every chosen tool reads. `AGENTS.md` carries it when Cursor, OpenCode or Codex is chosen, and `CLAUDE.md` then holds only `@AGENTS.md`, an import Claude Code expands at launch; without those three, `CLAUDE.md` carries it. Copilot keeps an identical copy in `.github/copilot-instructions.md`, the only file most of its surfaces read. `Serializers::LoadPlan` decides from each tool's `reads`, and a rules file leaves out what a root file its tool reads already says.

**Rule scope** - when an AI tool loads a rules file: every session, or when the agent touches a file one of its paths matches. Each rules file declares one, and `Serializers::RuleScope` writes it as that tool's frontmatter: `paths:` for Claude Code, `alwaysApply` with `globs:` or a description for Cursor, `applyTo` for Copilot. OpenCode needs none, since it loads a nested `AGENTS.md` by its folder.

**Context budget** (the docs' byte budget) - how much a context file may hold: 12,000 bytes and `claude_max_lines` non-blank lines for the compact root file, 24,000 bytes in full mode, 8,000 for a rule file and 12,000 for a tools rule that stands in for the root file, and 240 characters for a list line, which names what fits and counts the rest. It is low on purpose: these files share the agent's context with the user's own instructions, and the tools answer in full. `Serializers::Budget` holds every number. A root file over it loses data sections from the bottom, never its header, rules or tools guide.

## Path

Two senses, one per module, and neither is bare "path" in a name.

**Where code lives** - `PathResolver` answers which directories a kind of app code can occupy for a given root: conventional layout, packwerk packs, in-repo engines, configured extras.

**How a path is written down** - `PortablePath` rewrites one so it means the same thing on another machine, because what it touches ends up in `.ai-context.json` and the app commits that file. App paths go app-relative, gem paths keep the gem and version and drop the install prefix. Where a reader would otherwise resolve the result against the app root, `relativize_marked` prefixes a gem path with `gem:`. "Relativize" always means this.

## Safe path

A caller-supplied path resolved once, through `SafePath`, before anything reads it. Its refusal order is the contract, not an implementation detail: traversal, sensitive name, realpath, containment (the directory asked about, or a **linked-in** directory on the way to it), sensitive realpath, file, size. A caller that reorders those checks, or repeats one of them itself, gets a different answer on a symlink or a dotfile than every other tool does, which is the divergence the module exists to end. `BaseTool.safe_glob` is the globbed-path form: realpath, containment and the sensitive-realpath check on each path a pattern yields, with the size cap left to the read that follows.

Not the same as a path that merely looks harmless, and not a caller's own containment check - "the tool guards this parameter" means it hands the parameter to `SafePath` and renders whatever refusal comes back.

## Carried path

A path the payload already holds because the gem's own walk found it - a controller's or a model's `file:`. A controller's is re-read with `SafeFile.read(File.join(root, relative))`, which checks that it is a regular file under the size cap and nothing else; a model's goes through `PortablePath.resolve` first, since it can be a `gem:` path. The reason is the walk: it already decided the file is the app's (see **Linked out**), keeping the spelling the app uses when the realpath falls outside the root, and a model's file can be a gem's, which `SafePath` refuses as outside the root - the source would come back nil and a section silently empty.

Not an exception to the **safe path** rule, the other side of it: a caller-supplied path is untrusted and goes through `SafePath`; a carried path was produced by this gem and only needs the cap.

## Linked out

A file the app spells inside its root, or inside the engine its test/dummy runs in, that a symlink takes somewhere neither of those holds nor a **linked-in** directory does: the file is a link, or sits under one. `PathResolver.linked_out?` answers it. A walk that reads what it finds drops such a file before listing it (`FileWalk`, `SourceScan`, `ViewFile.glob` and the introspectors' own globs), and so does a read of the file Ruby says a loaded class came from, so a **carried path** is never one. A link that resolves nowhere is not linked out, since nothing can be read through it, and a walk drops it as no file.

Not the **safe path** check, which refuses a path a caller supplied: this one decides which of the files the gem found itself are the app's. Booted, a class Rails loaded through such a link is still described by reflection; only its file goes unread.

## Linked-in directory

A directory link inside the app that leads somewhere in the git work tree holding the app (`SafePath.link_bound`): a monorepo package linked into `packs/` or `app/javascript/controllers`. Its files are the app's, named the way the app spells them (`packs/billing/app/models/invoice.rb`), because Zeitwerk, the view resolver and the bundlers follow it; a file under it that links further out, past the app and the directory, is **linked out**. Outside any repository the bound is the app root, so nothing outside it is linked in. `SafePath.linked_in` finds the directory on a path's spelling, and `PathResolver.enter_link?` decides whether a walk enters one: never one back up over the directory being walked. The walks that stand for Rails' own globs - initializers, locales, migrations, seeds, rake tasks, test files - enter no linked directory, as those globs do not.

## Source scan

The one walk over a kind of app source, across every directory `PathResolver` resolves for it: conventional layout, packs, in-repo engines. `SourceScan.paths` stats only, `each` reads the source on top of it, and `classes` names each file by its declared constant. An introspector that globs `app/<kind>` itself is the mistake this entry exists to name: it misses every pack and engine, and it names files by their path rather than by what they declare.

Distinct from the **eager load** of the booted tier (`EagerLoad`), which makes constants exist rather than reading files, and from a **targeted walk** - one named file handed to `SourceIntrospector` with the listeners that file needs.

## Watched files

What a running server checks before each call, so an edit drops the cached context: the files the snapshot stats and the fingerprint hashes. They are `Fingerprinter::WATCHED_DIRS` walked for `WATCHED_EXTNAMES`, plus what each introspector declares as **READS**: globs from the app root for the files it opens outside those walks. A file glob is matched as a file; a tree glob (`public/**/*{.json,.yaml}`) is walked like a watched dir, for its own extensions only. An introspector that opens a file no declaration covers answers from before the edit until a restart, which is the mistake this entry exists to name.

Distinct from **excluded paths**: `excluded_paths` decides what a walk leaves out, and `ExcludedPaths.matcher` is its one reading (gitignore rules from the root, as search reads them).

## Declared constant

What a source file calls its own class, as opposed to the **path name** - the constant its path camelizes to. The two differ wherever the app registers an inflection, because Zeitwerk resolves a path through the app's own inflector, and the static tier holds only the literal rules `AppInflections` reads from the app's initializers, never a rule the app computes or loads from elsewhere: `app/controllers/activitypub/` is `ActivityPub` in an app that registers that acronym, and `Oauth` is a constant nothing defines. `DeclaredConstant` reads the class the source declares, and since an inflection only ever changes case, the declaration that names a file is the one equal to the path name ignoring case. Anything else - a second class in the file, a nested error class, a tree Prism recovered from a syntax error - is not this file's class, and there the path name stays the answer: it is the only thing carrying the namespace when the source does not.

Distinct from the **Static tier** sense of "declared": that one is about declaring a tier's capability up front rather than detecting it at runtime. This one is about a constant's spelling.

The other half of the same problem is the reverse trip. Once a name is the declared one, no consumer can rebuild the path from it - and a pack or an in-repo engine breaks that derivation too, inflection or not. So controllers and models carry `file:` from whichever tier found them, and consumers read it through `Payload` (`controller_file`, `controller_route_key`, `controller_for_route_key`, `model_file`). The rule: a tool that needs a path for a name reads it, never underscores it.

A third question is which constant a name written somewhere means: `include Publishable` inside `module Admin`, `mount UI`, `< BaseController`. Ruby's answer is one rule, and `DeclaredConstant.lookup` is the only place it lives: a name written from the root (`::Priced`) is the top level's alone; any other name is tried in each scope of Module.nesting outward, then in the innermost scope's ancestors as they stand at that line, then at the top level. `ConcernPaths.ancestors` is the one list of a scope's ancestors, built the way Ruby's include and prepend build it: what the scope prepends, itself, what it includes (each module bringing its own ancestors, a module the list holds already skipped), then its superclass's, with only the mixin lines above the reference counting. A path (`Billing::Base`) finds its head that way and reads the rest inside it and its ancestors, so a scope that holds `Billing` without `Base` ends the search, as Ruby raises NameError there. Each caller says only what "the app has this constant" means for it (a file the app keeps, a module the walked file declares above the line, a job it lists), never its own candidate order.

## Table name

The table a model reads. Rails builds it as `table_name_prefix` + the demodulized class name, pluralized unless `pluralize_table_names` is off, + `table_name_suffix`, unless the class assigns one itself or is an STI child, which reads its parent's. The static tier answers the same order from source: an explicit `self.table_name =`, else the table of the model it inherits from, else the prefix and suffix the enclosing modules declare around the file's own basename. That basename is pluralized unless the class, then its superclass chain, then the app sets `pluralize_table_names = false`. A class on a parent the app does not define (`Tag < ActsAsTaggableOn::Tag`) reads the parent's table, which the static tier takes from the dumps: the one table the primary's schema holds among the parent's names and the class's own, else the one another database's dump holds. The app-wide affixes and pluralize setting come from `ActiveRecordSettings`, which reads config/application.rb, the environment file, the initializers and `on_load(:active_record)` blocks. Never the underscored constant as an answer - that turns `Admin::ActionLog` into `admin/action_logs` and `OAuthClientConfig` into `o_auth_client_configs`, neither of which is a table; a gem parent's underscored name is only a candidate the schema must hold.

`TableName` reads the five declarations of one class body (`table_name`, `table_name_prefix`, `table_name_suffix`, `pluralize_table_names` and `primary_key`), and `TableName.for_class` walks them once over every class and module the static tier read: the STI parent, the class's own setting, the prefix and suffix from the innermost enclosing scope that answers (a model class by its class attribute, a module by what it declares or `isolate_namespace` gives it) else the class's own, and each class attribute from the class, then its superclass chain, then the app. Its answer is the table and the key, or, where the source computes a setting the table depends on (`self.table_name = ENV.fetch(...)`, a computed prefix), no table and `set_by` naming that setting: no reader can name that table, so none guesses one. A reader that starts from a model name asks `Payload.model_table` (or `TableName.of_model` over a models hash), which answers what the model tier recorded and the convention only for a name no model carries; no consumer derives a table of its own. A module prefix declared outside the model directories is still invisible, an engine's in `lib/**/engine.rb` aside, so the answer stays [STATIC].

## Model record

What the models section holds for one model, on either tier. `ModelRecord.build` makes it from two halves: the walked source (`ModelRecord::Facts`, what `ClassDeclarations` read through the class's bases and concerns, plus the macro keys read off it), which answers every key both tiers read off the source, and a tier adapter for the keys whose source differs - `ModelRecord::Reflection` when the app booted, `ModelRecord::StaticCandidates` when it did not, as the declared tier picks (ADR 0002). Both adapters are the same struct of `TIER_KEYS`, so a key added to the record reaches both tiers. A key one tier cannot answer is nil in its adapter, and `build` drops nil values, so that tier's record leaves the key out; a reader treats a missing key as unknown. The static adapter also caps each record's confidence at the tier's.

## Static tier

The mode where the app did not boot, or `--no-boot` was passed. What an introspector answers here is what it declared, never what a runtime check happened to detect. Every introspector in `INTROSPECTOR_MAP` extends `StaticTier` and names one of three kinds:

**files-only** - `call` runs unchanged against the static app handle (`StaticApp`), because it only ever read files. Most of the map.

**alternate-source** - `static_call` answers from a different source than `call` does: `db/schema.rb` instead of the connection, `config/routes.rb` instead of the route set.

**runtime-only** - needs `app.config`, `app.routes` or a live database, and refuses honestly.

An undeclared introspector fails the suite, and every files-only declaration is proven against `spec/fixtures/static_app` with nothing booted. Declaring files-only while defining `static_call` (or the reverse) is also a spec failure.

The tier also caps what the records inside an answer may claim: no record can claim more than the tier carrying it, so an association or a scope the AST resolved with certainty reads `[STATIC]` inside a static entry rather than the `[VERIFIED]` the walk would give it on its own. One that the parser could not resolve keeps its lower `[INFERRED]`. A booted entry carries no tier mark, so its records keep theirs.

## Unbooted settings

An app's settings as its boot would apply them, read from its files without running any: what the static tier serves with, what a listing or a count says before anything boots, and what an install reads back as the recorded selection. The boot's order decides: `config/application.rb` and the environment's file, then `.rails-ai-context.yml`, then the initializers in path order. A setting that keeps a file or a tool back (`sensitive_patterns`, `excluded_paths`, `skip_tools`) is the union of the YAML and everything the code adds, whichever runs first, booted or not; every other setting is the last literal written, the YAML's value when no code writes one. What the reader cannot follow (a computed value, a write under a condition or in a block that runs later) is a refusal, per file, line and key: one on a setting that keeps something back stops the static tier, and any other leaves the YAML or the default answering that key. `UnbootedSettings` is the one reader; the selection half of it needs nothing but Ruby, because an install asks it before the app's bundle is set up.

## Concern

Three senses inside the gem, and the payload one is wider than either everyday Rails reading.

**Concern (as payload)** - a module in a class's ancestor chain, minus framework noise. Not only `ActiveSupport::Concern`, and not only files under a concerns directory: anything reached by `include` or `prepend` counts, which is why `extend` and a singleton-class `include` do not. This is what `:concerns` holds in model and controller data and what a "Concerns" section renders. The booted tier reads `ancestors`, so it also sees what the superclass and other concerns pulled in; the static tier's list is the class's own file alone. The macros are a separate question: `ConcernMacros` walks the concern files on both tiers and merges what they declare into the same payload keys, tagged `from_concern:`, so a model whose associations all live in concerns does not answer "0 assoc". `ConcernMembership` decides membership for both tiers; renderers trust the payload rather than re-filtering.

**Concerns directory** - `app/*/concerns` as a place, glob-derived the way Rails autoloads it, never a hardcoded list. `ConcernPaths` is the one answer to "where does this app keep its concerns" for every surface that lists or counts them.

**Mixin** - the static detection feeding the payload: any `include`, `prepend` or `extend` with a constant argument, as `MixinsListener` reports it. Named mixin because it captures more than concerns; its `ancestor` flag marks the subset that becomes one. An `include` in a Concern's `class_methods` block body lands on the class's singleton side, as one in `class << self` does, so it is no ancestor.

## Class declarations

What a class declares once Ruby has run its chain: each superclass's body before the class's, a concern's `included` block where the `include` stands and only the first time the chain adds that concern, and a macro inside a class method at each call of that method, with that call's arguments. `ClassDeclarations` is the one walk behind it. Models, controller filters and settings, jobs, column macros, rendered records and the Devise modules ask it for the keys they read, and it answers each key in run order, naming the base that declared an entry in `declared_in` and saying what it could not read and why. It also lists each receiver-less call in a class body that no reader expanded: a gem macro it only lists, a `class_eval` string, or a call that is neither read, defined by the app nor plain Ruby (`private`, `require`). A negative answer names those calls rather than claim the class has none.

**Run order is not chain order.** The declarations come in the order the class runs them. Where a declaration puts its callback in a chain is that chain's rule, applied by its reader: `prepend: true` and `prepend_*` go to the head, ActiveModel prepends an `after_*` it defines, and a bare `set_callback` appends. `ActionFilters`, the model's callbacks and a job's callback chains place them so.

**A concern a parent already included runs nothing again; a plain module's hook runs at every include.** Including an `ActiveSupport::Concern` again in a subclass adds no `included` block run, so what it declared stays the parent's, and a skip the chain made between the two still holds. A plain module's `def self.included(base)` runs each time a class includes it, so what it declares on `base` is declared again in the subclass. The walk follows the chain through a gem controller whose parent the app's initializers name, so this holds there too.

## Action

The callable interface of a class as this gem reports it: the class's own public instance methods - a class nested in the same file is a separate owner, not part of the interface - minus framework-shaped `_` names, read source-first, with reflection minus the app-owned base as the honest fallback. `ActionResolver` is the one answer; controller and mailer are configurations of it, and a channel's "stream methods" are a narrower selection of the same reading.

## Mounted app

A Rack app the routing table attaches at a path, engine or not. `mount App =>
"/path"` is `match("/path", to: App, via: :all, anchor: false)` with a name
derived, so both spellings build the same endpoint and both are this. The
payload key is `mounted_engines` for the sections that predate the widening;
in the booted routes section it holds every controller-less, non-dynamic
endpoint the route set carries, which is what the count beside it has always
counted. The engines section, and the static routes section, hold the mounts
parsed from the route files.

Distinct from a **Rails engine**, which is a `Rails::Engine` subclass whether
or not anything mounts it, and which `rails_get_config(section:"engines")`
lists separately under its loaded classes. The record key is `engine:` for the
same reason the section key is `mounted_engines:` - it predates the widening,
and what it holds is the mounted app's constant, engine or not.

## Interaction filter

What an ActiveInteraction service declares as its interface, and not the
**filter chain** above, which is controllers. `Interaction` is the one answer
for both tools that read it (`rails_get_service_pattern`,
`rails_generate_test`), because a static answer that differs from the booted
one is the divergence the module exists to end.

**A nested filter is not an input.** `string :title` inside `hash
:order_params do ... end` is a key of that hash: it never reaches `.filters`,
and handing it to `.run` as a keyword argument is dropped without a word. So
nesting is kept on the record rather than flattened, and only the top level is
an input.

**The chain is the class's, not the file's.** An interaction is often a
subclass of the app's own base interaction rather than of
`ActiveInteraction::Base`, and its filters are then the parent's first and its
own after, which is the order `.filters` answers in. Following that chain needs
the parent's source, which only the caller can find, so it arrives as
`lookup` - a callable from a constant name to that class's source, and nil to
stop at the one file.

## Filter chain

Which filters a controller runs, and which of them a given action runs. `ActionFilters` is the one answer, and every controller surface reads its filter line from there, so no two answers can disagree about what a class inherits or skips. `for_controller` answers about the class; `for` answers about one of its actions. Both return `own`, `inherited` and `skipped`.

**A skip is not the absence of a filter.** `skipped` holds unconditional skips only, and those are the ones a surface strikes through. Everything else keeps its place in the chain and carries the reason on the record, because a filter a class skips on some requests is still a filter that runs on the others: `if:`/`unless:` become `skipped_if`/`skipped_unless`, and `only:`/`except:` become `skipped_on`/`skipped_except` in the whole-controller answer.

**Ask about one action and the answer is absolute again.** On that action the filter either runs or is struck through, so a constraint that does not cover the action leaves no tail at all. That cuts both ways, and the second direction is the one that is easy to get wrong: a skip whose constraint leaves this action alone is the only evidence the chain runs that filter here at all, when the class that declared it is not in the payload. Such a record is marked as evidence, never as a skip, and a real condition on the same name always outranks it.

**Order is the chain order, and a class's own body wins.** After filters run in reverse of it, as Rails does. The chain keeps the order reflection or the source gives it, so a `prepend_before_action` does not fall behind everything the class inherits. One call's callbacks come in argument order with the block last, as Rails adds them. A filter the body declares survives an ancestor's skip of the same name, because Rails re-adds it. Attribution names the ancestor whose body declared the filter, not the nearest one that merely carries it inherited.

**A macro inside a method runs when the method is called.** A `skip_before_action` in a concern's `class_methods` (the Rails 8 `allow_unauthenticated_access`) declares nothing until a controller calls the method; at that call it declares what the method body does, with the call's options, wherever on the chain the method is defined. `ControllerFilters` reads it so for both tiers.

**A block filter is named by its line.** `before_action { ... }` and `after_action -> { ... }` are callbacks of their own, listed as `block (line N)` and `lambda (line N)` (a lambda says so, as `Proc#lambda?` does, so it reads apart from a block on its line), N being the line the block opens on in the controller's own file; a block in any other file (a concern's class method, an ancestor's body) is `block (line N of app/controllers/concerns/cache_concern.rb)`, as two blocks on one line number in two files are two callbacks. The booted tier lists only a block the app wrote; a framework's or a gem's (`allow_browser`) is left out, as the static tier cannot see it. `skip_forgery_protection` is the `skip_before_action :verify_authenticity_token` Rails defines it as.

**What it cannot see is stated rather than guessed.** The walk reads `ApplicationController`'s file by the one name Rails fixes, so its filters are in the chain; a parent the listing does not hold and the app has no file for - a gem-owned base other than Devise's or Doorkeeper's (there the walk resumes at the parent the initializer names), or one an inflection renames - still ends the walk. `docs/COMPATIBILITY.md` says both halves.

## Strong params

A controller method that returns permitted params: it calls `permit`, `permit!` or `expect` on params, or returns what `super`, another strong params method, or a call handed the whole params gives back. What it returns makes one, never its name: a `*_params` method that builds associations is not one. A controller has its own and each superclass's that no nearer class redefines.

**A call reaches the method Ruby would run.** That is the nearest class in the controller's chain that defines the name, so a parent's helper counts whatever it is called (a `params_slice`, say), a child that redefines it decides for every class above it, and a class method or a nested class's method of that name redefines nothing. A name none of the controller's classes defines, a concern's, a gem's or Pundit's, is taken at its `*_params` or `permitted_*` name. ADR-0006 records why.

**An action and a strong params method can be one method.** An action that permits inline is an action, not strong params. A public `*_params` method that permits is strong params, and since Rails can dispatch to it, the **Action** reading lists it too.

## Notable gem

A gem the context calls out because it shapes how the app is built, counted only when the app itself runs it: the Gemfile names it (or a gemspec or path gem it pulls in does), it hooks into Rails on its own whichever gem brings it (a railtie or an engine, and OmniAuth), or it is a Rails framework the app loads. A gem that sits in the lockfile only because another gem needs it is not one.

## Payload

The introspection context hash, in the sense consumers read it. `Payload` is the reading side: a section guard and pinned list readers whose key pairs a spec checks against the producing introspector's own output, so a renamed key fails a test where it would otherwise empty a section everywhere without a word. Facts rendered from it live once (`SectionFacts`); membership judgments are applied at the introspector seam, and readers trust the payload and do not filter it again. The seam fills one section a preset leaves out: where the `multi_database` introspector did not run or failed, the context carries the app databases list under `multi_database`, so a database's adapter, its mark and the first database's own name do not depend on the preset. A list that cannot be read is a warning, as a failed section is.

## Source slice

App source text the payload holds as text: a view line, a broadcast's call, a scope body, a callback's block, a retry macro. It is filtered by `Redaction.source_slice` where an introspector records it, so every tool, resource and written file shows the same filtered text and none filters it again. A tool that reads a file itself (a view, a method body, a search row, a diff) redacts what it read; that is a read, not a source slice.

## Standalone

Two senses on different axes. Qualify it; the bare word does not say which.

**Standalone install** - how the gem got installed: `gem install rails-ai-context`, driven through its own binary, never in the host app's Gemfile, so the `rails ai:*` rake tasks do not exist. `InstallMode.standalone?` is the decider, and the `standalone:` flag on `McpConfigGenerator` means this - it picks whether the written MCP command is the bare binary or a bundled invocation. `docs/STANDALONE.md` documents this sense only.

**Standalone server** - how MCP is served: the entry point that is its own process, `rails ai:serve_http` starting `Server` with `transport: :http`, serving MCP and nothing else. The middleware and the engine controller answer the same requests from inside the app's web server; the standalone server does not need one running. It says nothing about the install - an in-Gemfile app starts it from a rake task. ADR-0003 and `McpEdge` use this sense.

## Plugin

Two senses. Qualify it; the bare word does not say which.

**Claude Code plugin** - `plugins/rails-ai-context` in this repository: the folder Claude Code installs to start the gem's MCP server and, at session start, give a Rails app the six rules. It writes nothing into the app and runs the gem installed for the `ruby` on `PATH`. ADR-0011 records why. Where it cannot serve, its server still connects and gives the reason as its instructions, with no tools (a **refusal by handshake**, `CLI::Refusal`), since a server that fails to start is skipped in every folder for 15 minutes. In a **workspace** its server is the **router** (`WorkspaceServer`): one process that lists each tool once and hands each call to the serve of the app it names, started at that app's first call, and lists that app's own tools once it has said them (ADR-0012). Where an app's bundled copy serves, the plugin's process stays in front of it as a **proxy**, so a copy that stops still leaves a connected server. Both run their servers as a **child server** (`ChildServer`).

**In-repo plugin** - a directory in the app (`plugins/*`, `gems/plugins/*`) that carries its own `app/` tree, read by `PathResolver` as one more code root beside packs and engines.

## App root

The directory a command reads as the app, decided once by `CLI::AppRoot` before anything reads the working directory, and then made the process's working directory. `--app-path` names it outright and is never walked. Otherwise it is the nearest directory at or above the working directory that passes the strict test, as `bin/rails` and Bundler find theirs: `config/application.rb`, `config/environment.rb`, or a `bin/rails` that boots an app or an engine. A working directory that passes only the loose test (source alone, any `app/**/*.rb`: a packwerk pack, an engine kept as code) is the root itself when no app holds it. The walk up never stops at a pack, `$HOME`, `node_modules`, `vendor/bundle` or a gem install.

**Session target** - what a session started in a folder serves, `AppRoot.target`'s one answer for the plugin's server, its hook, `doctor` and `ClaudeCodeSettings`: one app, the apps of a **workspace**, or none with the reason. A root that passes the strict test by its `bin/rails` alone, with no app source, is the app that `bin/rails` names as `APP_PATH` when that lies below it (a monorepo's root), else its `test/dummy` or `spec/dummy` app (an engine whose Rails 4.2 or 5.0 `bin/rails` names none), and otherwise none: an engine whose code is all in `lib/` and has no dummy app serves nothing.

Not the same as `Rails.root`, which only a booted app has, and not the **workspace** below, which is no app at all.

## Workspace

A folder an editor or agent is opened at that is no app and has no app above it, but holds apps one or two levels down (`config/application.rb` only, so an engine or a pack is not one). `init` sets one up as a whole: the AI tools are chosen once, each app gets its own `.rails-ai-context.yml` and context files, since its server reads them from its own root, and the workspace's MCP configs get one server per app, since a client reads them from the folder it opened and from nowhere below. The **Claude Code plugin** serves a workspace itself, with no entries: one server, every tool taking an `app` argument (ADR-0012). Every other command needs a single app, so it uses the only one or refuses with one `--app-path` command per app.

**App name** - the value of that `app` argument: the app's server name without its `rails-ai-context-` prefix (`shop`, or `admin-web` where two apps share a folder name), so two apps never share one.

**Server name** - the key an entry has in a config. An app's own config calls its server `rails-ai-context`; a workspace's calls each one `rails-ai-context-<app folder>` (`Install::Workspace.server_names`), with the whole path where two apps share a folder name, and a hash where the name would be too long for the tools. `McpConfigGenerator::OWN_SERVER_NAME` matches every form, and `own_entry?` claims the ones that run the gem's server, so removal never leaves one behind and never takes an entry somebody else named that way. Not the **announced name**, which the running server gives the tool (`config.server_name`, or, in place of its default, `RAILS_AI_CONTEXT_SERVER_NAME` for one process): a workspace server announces its app first, because VS Code names tools after that and keeps 13 characters of it.

**Workspace entry** - the server entry itself: `--app-path` relative to the workspace, because the file may be committed; spelled from the tool's own name for its config's folder (`${workspaceFolder}`) where it has one, bare where the tool starts servers in the folder it was launched in. For an in-Gemfile app it adds `BUNDLE_GEMFILE` naming the Gemfile the app's bundle reads (its own, else the shared one its `config/boot.rb` names, else the one `bundle exec` run inside the app would find), because `bundle exec` started in the workspace would never find it. ADR-0005 records the per-tool facts this rests on.

## Setup

What an install writes, one of three. Qualify it; "mode" alone names only one of its two parts.

**MCP setup** - the MCP config for each AI tool plus its context files. The default.

**CLI setup** - the context files and no MCP config (`tool_mode: cli`). The AI tool runs the tools as shell commands, and the context files tell it how.

**MCP-only setup** - the MCP config and no context files (`context_files: false`). For a user who keeps their own `CLAUDE.md` and `AGENTS.md`.

`tool_mode` is one axis (mcp or cli) and `context_files` the other, so the MCP-only setup is the mcp tool mode without context files, not a third tool mode. `Install::Program::Setup` holds the pair.

**Managed block** - the part of a file the user also writes in (`CLAUDE.md`, `AGENTS.md`, `.github/copilot-instructions.md`) that the gem owns: from its BEGIN marker to its END marker. A file with one BEGIN before one END has one; a file with neither has none; any other layout is unpaired, and every writer and remover leaves it as it is and names it, since nothing says where the block ends. `ManagedBlock` holds the rule.

**Install order** - every install entry (`init`, `init` in a workspace, the generator, the first `rails ai:context`) runs the same steps in one order, `Install::Program.run`: every question first, then the removals the answers asked for, the record of the answers, the MCP configs, `.gitignore`, and the context files. An entry adds only what is its own (booting the app, writing the initializer, the pre-commit hook, whose question is asked with the others) at its place in that order, and its closing words.

**Config verdict** - what an install does with one MCP config: write it, merge into it, keep it as it is, or refuse it with the reason and the edit by hand that lets the next run write it (`McpConfigGenerator#verdict`). The install carries it out and `doctor` reports it, so the two never disagree about a file.

## Unattended install

An install with every question answered on the command line, the way an AI tool runs it from an **install prompt** or a script runs it in CI. A flag answers its question (`--tools`, `--mcp`, `--cli` or `--mcp-only`, `--prune`, `--hook`), `--defaults` answers the rest with their defaults, and a flag the install cannot read stops it before anything is asked or written. A default is what the app has: the recorded tools and **setup** on a re-run, all five tools and the MCP setup on a first install. A default never removes a file; only `--prune` does. ADR-0007 records why.

## Install prompt

A message a user pastes into their AI tool so the AI tool installs, changes, removes or starts using the gem in their app. `docs/PROMPTS.md` holds them. Each names its commands outright and runs an **unattended install**, since an AI tool's shell has no one at the keyboard to answer a question.

## Database family

What a database is by its adapter's name, as far as running a statement on it goes: PostgreSQL (PostGIS too), MySQL (Trilogy and MariaDB too) or SQLite. Each family knows how its database opens a read-only transaction, bounds a statement in time, explains a plan and reports table sizes; anything else is no family, and a tool that needs one refuses or says the answer is not available, naming the adapter. `DatabaseFamily` is the one answer, from a connection, a database.yml adapter or a dump's dialect. ADR-0008 records why a family is claimed by name.

Not "engine", which this glossary keeps for Rails engines and **mounted apps**, and not "adapter", which is ActiveRecord's class for one driver.

## App database

A database the app has in any environment: one database.yml configures for the running environment, one only another environment configures (Rails 8's queue, cache and cable outside production, and a replica or a database with `database_tasks` off too), or one only a committed dump names. `AppDatabases` lists them once per run, the primary first, and each knows the environments that configure it, its **database family**, its dump and its migrations. The primary is the database `ActiveRecord::Base` is connected to on the booted tier, and the running environment's first entry on the static tier. Every surface that asks "which databases" reads this list, so the schema section, the models and the migrations cannot disagree about one app.

A tool that needs a connection reaches an app database configured here and nothing else: asked for one that only production configures, it says so. A SQLite database whose file is not there is never connected to, since connecting would create the file: the answer names it and says it does not exist yet. A SQLite database other than the primary that lives in memory is refused by name too: it exists only inside the process that created it, and a new connection would open an empty one. Not the **environment** (one named Rails environment), and not a shard, which is one database's copy under another name.

## Secret column

A column whose values `rails_query` never returns, and whose name a statement may not mention: one the app lists in `query_redacted_columns`, an `encrypts` column, a built-in secret name, a name the result heuristic flags, or a name `Redaction`'s secret words cover, unless the app allows it by name in `query_allowed_columns`. An `encrypts` column is secret whatever that list holds: a statement that names it is refused, and its values come back filtered. A generated column whose expression reads a secret column is a secret column. On MySQL, MariaDB and SQLite, where no result column is traced to its table column, the rule also refuses a view whose definition names a secret column, and a `*` inside a subquery of a statement that names a table holding one. On PostgreSQL a materialized view is held to that view rule, and on SQLite a virtual table that holds a secret column is refused whole. `SecretColumns` decides for every check in the tool, from a read of the schema of the database the statement runs on and of every other schema or database the statement reaches. Only the primary falls back to the cached context's schema when its tables cannot be read. A database whose columns cannot be read at all is not queried. `docs/SECURITY.md` is the full statement of the rule.

Not redaction itself: `Redaction` scrubs secret values out of text (logs, config, source). The two share the vocabulary, so a word added to one is secret in both.

## SQL gate

What decides whether `rails_query` runs a statement: the checks on its text, and on PostgreSQL the checks on its plan. It reads the statement once, with comments taken out, and answers either the text to run or a refusal with the reason, so nothing reaches the database that the gate did not read. On PostgreSQL a statement whose plan cannot be read does not run. `SqlGate`. The read-only transaction behind it is a second guard, and the gate's checks run before it on every database family (ADR-0008). A name the gate refuses belongs to one family and is refused there alone. The gate also tells which session settings a statement reads by name, for the settings note, which says the value shown is the one `rails_query` sets.

## SQL scan

How SQL text is read for its quoting, the way one **database family** reads it: where each string, quoted name and comment starts and ends, and which parts stand outside all of them and outside every parenthesis. MySQL reads a backslash as an escape in every string, PostgreSQL only in an `E'...'` string and also quotes with dollar tags, and SQLite quotes a name in brackets. `SqlScan`. The **SQL gate**, the structure.sql reader and the migration replay all read SQL text through it, so a `rails_query` statement, a dump and a replayed `execute` split and quote alike. Not a parser: it knows quotes, comments and brackets, not a statement's grammar.

## Dumped column

A column as schema.rb writes it for one **database family** and Rails version: its type name, the sizes the dumper keeps, and its default as the dump spells it. `DumpedColumn`. Three sources declare a column, and all three answer through it: a structure.sql column definition, a column a replayed migration declares, and a column the live connection reads. A source says what it saw (a type as SQL spells it, or as a migration or the connection names it; a default as sent, as a statement writes it, or as the database keeps it) and gets the same column back, so the static and booted tiers cannot disagree on one. Not the table around it: indexes, keys and INHERITS stay with each source.

## Served tool

A tool the server answers for under the app's configuration: the built-ins `skip_tools` leaves, then each custom tool whose name no tool before it claims. An app's own class that inherits the gem's base tool counts with the built-ins once it is loaded, whether or not `custom_tools` lists it. Every surface reads the one set: `tools/list`, the CLI's list and lookup, the tool guide, the context files, `rails_get_context`'s includes and every tool name an answer prints. A tool outside it is never offered, run or pointed at. An answer or a guide step names or runs a tool only when the app serves the gem's own tool under that name: a custom tool in a built-in's place is listed, and nothing gives it the built-in's arguments. A custom tool named `rails_get_config` takes the built-in's place when `skip_tools` lists that name, and the **config sections** go with the built-in.

## Config section

One part of the app's configuration that `rails_get_config` answers by `section`: `app` (the default: database, auth, assets, cache, queue, Action Cable, initializers, middleware), `gems`, `frontend`, `api`, `engines`, `conventions`, `autoload`, `active_support`, `env` (the **process environment**), `env_config` (the **environment config**) and `i18n`. Ten of them were tools of their own; their names still reach their section from the CLI and the MCP server, and `skip_tools` lists them to turn a section off. With `app` off, a call has to name its `section`. ADR-0010.

## Collector

One method inside an introspector that reads one part of its section, such as the Turbo frames or the stream subscriptions. A collector that rescues its own error through `debug_fail` keeps the rest of the section answered, and its failure is a warning in `_warnings` that names it, so the part reads as missing, not as none. A section that raises as a whole is a failed section; one with a failed collector is partial. ADR-0015.
