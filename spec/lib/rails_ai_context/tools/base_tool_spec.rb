# frozen_string_literal: true

require "spec_helper"
require "open3"
require "tmpdir"

RSpec.describe RailsAiContext::Tools::BaseTool do
  describe ".cached_context" do
    let(:cache) { described_class::SHARED_CACHE }

    before do
      described_class.reset_cache!
      cache[:context] = { models: { "User" => { table_name: "users" } } }
      cache[:timestamp] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    after { described_class.reset_cache! }

    it "copies the context once per tool call, however many helpers read it" do
      first, second = RailsAiContext::RunCache.around { [ described_class.cached_context, described_class.cached_context ] }

      expect(first).to equal(second)
      expect(first).not_to equal(cache[:context])
      expect(RailsAiContext::RunCache.around { described_class.cached_context }).not_to equal(first)
    end

    it "copies it on every read outside a tool call" do
      expect(described_class.cached_context).not_to equal(described_class.cached_context)
    end

    it "rereads the app's Active Record settings when a stale fingerprint rebuilds the context in a tool call" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        application = File.join(root, "config", "application.rb")
        File.write(application, "module App\n  class Application < Rails::Application\n  end\nend\n")
        settings = -> { RailsAiContext::Introspectors::ActiveRecordSettings.for(root)[:schema_format] }
        expect(RailsAiContext::RunCache.around { settings.call }).to be_nil

        File.write(application, "module App\n  class Application < Rails::Application\n    config.active_record.schema_format = :sql\n  end\nend\n")
        cache[:timestamp] -= RailsAiContext.configuration.cache_ttl + 1
        allow(RailsAiContext::Fingerprinter).to receive_messages(stale?: true, mark: "mark")
        allow(RailsAiContext).to receive(:introspect) { { schema_format: settings.call } }

        expect(RailsAiContext::RunCache.around { described_class.cached_context[:schema_format] }).to eq(:sql)
      end
    end
  end

  # The kept index a server holds across calls for a reader below the tools: one value per fingerprint, never a wait.
  describe ".kept_beside_context" do
    let(:cache) { described_class::SHARED_CACHE }
    let(:reads) { [] }

    before do
      described_class.reset_cache!
      cache[:fingerprint] = "mark-1"
    end

    after { described_class.reset_cache! }

    def kept
      described_class.kept_beside_context(:index) { reads << :read; { "Shop" => [ +"app/models/shop.rb" ] } }
    end

    it "reads once per fingerprint, and hands every call the one frozen value" do
      first = kept
      second = kept

      expect(reads.size).to eq(1)
      expect(second).to equal(first)
      expect([ first.frozen?, first["Shop"].frozen?, first["Shop"].first.frozen? ]).to eq([ true, true, true ])

      cache[:fingerprint] = "mark-2"
      expect(kept).not_to equal(first)
      expect(reads.size).to eq(2)
    end

    it "reads anew and keeps nothing with no context held or the cache busy" do
      cache.delete(:fingerprint)
      2.times { kept }
      expect(reads.size).to eq(2)

      cache[:fingerprint] = "mark-1"
      release = Queue.new
      holder = Thread.new { cache[:mutex].synchronize { release.pop } }
      sleep 0.01 until cache[:mutex].locked?
      2.times { kept }
      release << :done
      holder.join
      expect([ reads.size, cache[:kept] ]).to eq([ 4, nil ])
    end

    it "keeps what the context's own build read, under the fingerprint the build took" do
      cache.delete(:fingerprint)
      allow(RailsAiContext::Fingerprinter).to receive(:mark).and_return("mark-2")
      allow(RailsAiContext).to receive(:introspect) { RailsAiContext::RunCache.kept(:index) { reads << :read; [] }; {} }

      RailsAiContext::RunCache.around { described_class.cached_context }
      RailsAiContext::RunCache.around { RailsAiContext::RunCache.kept(:index) { reads << :read; [] } }

      expect(reads.size).to eq(1)
      expect(cache[:kept][:index][:mark]).to eq("mark-2")
    end

    it "keeps nothing from a build that failed" do
      allow(RailsAiContext).to receive(:introspect) { kept; raise "boom" }

      expect { RailsAiContext::RunCache.around { described_class.cached_context } }.to raise_error("boom")
      expect([ cache[:kept], cache.key?(:building) ]).to eq([ nil, false ])
    end

    it "is what RunCache.kept keeps across runs on a server" do
      2.times { RailsAiContext::RunCache.around { RailsAiContext::RunCache.kept(:index) { reads << :read; [] } } }

      expect(reads.size).to eq(1)
    end

    it "hands a later run the collector failures the kept read recorded" do
      runs = Array.new(2) do
        RailsAiContext::RunCache.around do
          RailsAiContext.collecting_failures do
            RailsAiContext::RunCache.kept(:index) { reads << :read; RailsAiContext.debug_fail(RuntimeError.new("boom"), [], label: "index read") }
          end
        end
      end

      expect(reads.size).to eq(1)
      expect(runs.map(&:last)).to eq([ [ { collector: "index read", error: "boom" } ] ] * 2)
    end
  end

  describe ".abstract?" do
    it "is abstract (excluded from registry)" do
      expect(described_class).to be_abstract
    end
  end

  # A first-three-characters prefix scan answered
  # `Api::V1::Admin::UserController` with `Api::V1::AddressesController`,
  # because both start with "api". Ruby's own spell checker knows what a typo
  # looks like.
  describe ".find_closest_matches" do
    def suggest(input, available)
      described_class.find_closest_matches(input, available)
    end

    it "suggests the nearest name, not one sharing three characters" do
      available = %w[Api::V1::AddressesController Api::V1::Admin::UsersController]

      expect(suggest("Api::V1::Admin::UserController", available).first)
        .to eq("Api::V1::Admin::UsersController")
    end

    it "suggests a name with a letter missing" do
      expect(suggest("Lsting", %w[Listing Payment User])).to eq(%w[Listing])
    end

    it "suggests over the last segment when the namespace is wrong" do
      expect(suggest("Billing::Invoice", %w[Admin::Invoice User]).first).to eq("Admin::Invoice")
    end

    it "suggests the app's own locale for a one-letter query" do
      expect(suggest("e", %w[en])).to eq(%w[en])
      expect(suggest("e", %w[en de fr])).to eq(%w[en])
    end

    it "still suggests the whole name an abbreviation stands for" do
      expect(suggest("prod", %w[development production staging])).to eq(%w[production])
      expect(suggest("en-GB", %w[en fr])).to eq(%w[en])
    end

    it "suggests nothing for a name nothing resembles" do
      expect(suggest("zzqqxx", %w[Listing Payment])).to eq([])
    end

    it "suggests the name spelled nearest and the names a namespace holds together, a few at most" do
      expect(suggest("Users", %w[User Users::Profile Order])).to eq(%w[User Users::Profile])

      held = (1..40).map { |n| "Reports::Report#{n}" }
      expect(suggest("Reports", held).size).to eq(5)
    end

    it "answers the exact match rather than a suggestion" do
      expect(suggest("Listing", %w[Listing ListingItem])).to eq(%w[Listing])
    end
  end

  describe ".registered_tools" do
    # The registry is the one list of tools: tool_inventory_drift_spec.rb pins
    # docs/TOOLS.md and every stated total to it, so no count is written here.
    # A fresh Ruby, so no earlier example has loaded a tool the registry must load itself.
    it "returns every concrete tool class under Tools" do
      lib = File.expand_path("../../../../lib", __dir__)
      script = 'require "rails_ai_context"; puts RailsAiContext::Tools::BaseTool.registered_tools.map(&:name)'
      out, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script)
      concrete = RailsAiContext::Tools.constants
        .map { |name| RailsAiContext::Tools.const_get(name) }
        .select { |const| const.is_a?(Class) && const < described_class && !const.abstract? }

      expect(status).to be_success, out
      expect(out.lines.map(&:chomp)).to match_array(concrete.map(&:name))
    end

    # Registration order is reversed here so the sort has something to undo.
    it "lists the tools in tool_name order whatever order they registered in" do
      registered = described_class.registered_tools
      allow(described_class).to receive(:descendants).and_return(registered.reverse)

      names = described_class.registered_tools.map(&:tool_name)

      expect(names).to eq(registered.map(&:tool_name).sort)
    end

    it "sorts past a tool that has no name yet" do
      registered = described_class.registered_tools
      nameless = double("tool", tool_name: nil, abstract?: false)
      allow(described_class).to receive(:descendants).and_return(registered + [ nameless ])

      expect(described_class.registered_tools.first).to be(nameless)
    end

    it "excludes BaseTool itself" do
      expect(described_class.registered_tools).not_to include(described_class)
    end

    it "returns only MCP::Tool subclasses" do
      described_class.registered_tools.each do |tool|
        expect(tool).to be < MCP::Tool
      end
    end

    it "includes core tools" do
      tools = described_class.registered_tools
      expect(tools).to include(RailsAiContext::Tools::GetSchema)
      expect(tools).to include(RailsAiContext::Tools::GetRoutes)
      expect(tools).to include(RailsAiContext::Tools::Query)
    end

    it "does not include abstract tools" do
      described_class.registered_tools.each do |tool|
        expect(tool).not_to be_abstract
      end
    end
  end

  describe ".descendants" do
    before { described_class.registered_tools }

    it "tracks all subclasses" do
      expect(described_class.descendants).to be_an(Array)
      expect(described_class.descendants).to match_array(described_class.registered_tools)
    end
  end

  describe "Server.builtin_tools integration" do
    it "returns the same tools as registered_tools" do
      expect(RailsAiContext::Server.builtin_tools).to eq(described_class.registered_tools)
    end
  end

  describe "const_missing backwards compatibility" do
    before { RailsAiContext::Server.instance_variable_set(:@tools_deprecation_warned, nil) }

    it "Server::TOOLS still works" do
      tools = nil
      expect { tools = RailsAiContext::Server::TOOLS }.to output(/DEPRECATION/).to_stderr
      expect(tools).to be_an(Array)
      expect(tools).to eq(described_class.registered_tools)
    end

    it "prints the Server::TOOLS deprecation notice without DEBUG, once" do
      previous = ENV.delete("DEBUG")
      expect { RailsAiContext::Server::TOOLS }.to output(/Server::TOOLS is deprecated, use Server.builtin_tools/).to_stderr
      expect { RailsAiContext::Server::TOOLS }.not_to output.to_stderr
    ensure
      ENV["DEBUG"] = previous if previous
    end
  end

  # Under tool_mode :cli no MCP server is set up, and the hints still named
  # MCP calls an agent there cannot make.
  describe "a tool call named in an answer" do
    let(:text) do
      "_Next: `rails_get_schema(table:\"posts\")` | `rails_search_code(pattern:\"publish?\", match_type:\"trace\")`_\n" \
        "_Use `detail:\"summary\"` for less, or `rails_not_a_tool(x:\"y\")`._"
    end

    around do |example|
      saved = RailsAiContext.configuration.tool_mode
      example.run
    ensure
      RailsAiContext.configuration.tool_mode = saved
    end

    it "is written as the command under tool_mode :cli" do
      RailsAiContext.configuration.tool_mode = :cli
      allow(RailsAiContext::InstallMode).to receive(:standalone?).and_return(true)

      answer = RailsAiContext::Tools::GetSchema.text_response(text).content.first[:text]

      expect(answer).to include("`rails-ai-context tool schema table=posts`")
      expect(answer).to include(%(`rails-ai-context tool search_code pattern="publish?" match_type=trace`))
      expect(answer).to include("`detail=summary`")
      expect(answer).to include("`rails_not_a_tool(x:\"y\")`")
    end

    it "names the rake task when the app's bundle carries the gem" do
      RailsAiContext.configuration.tool_mode = :cli
      allow(RailsAiContext::InstallMode).to receive(:standalone?).and_return(false)

      answer = RailsAiContext::Tools::GetSchema.text_response(text).content.first[:text]

      expect(answer).to include("`rails 'ai:tool[schema]' table=posts`")
    end

    it "stays an MCP call under tool_mode :mcp" do
      RailsAiContext.configuration.tool_mode = :mcp

      expect(RailsAiContext::Tools::GetSchema.text_response(text).content.first[:text]).to eq(text)
    end
  end

  # get_model_details pointed at rails_get_schema and rails_analyze_feature
  # in an app whose skip_tools turned both off.
  describe "a _Next hint in an app that turns tools off" do
    around do |example|
      saved = RailsAiContext.configuration.skip_tools
      RailsAiContext.configuration.skip_tools = %w[rails_get_schema rails_get_view rails_analyze_feature]
      example.run
    ensure
      RailsAiContext.configuration.skip_tools = saved
    end

    it "points at a served tool and leaves out one skip_tools turned off" do
      expect(described_class.pointer("rails_get_routes", %(controller:"posts"), "for routes"))
        .to eq(%(`rails_get_routes(controller:"posts")` for routes))
      expect(described_class.pointer("rails_get_routes")).to eq("`rails_get_routes()`")
      expect(described_class.pointer("rails_get_schema", %(table:"posts"), "for columns")).to be_nil
    end

    it "keeps only the served pointers in a hint, on one line or several" do
      schema = described_class.pointer("rails_get_schema", %(table:"posts"), "for columns")
      routes = described_class.pointer("rails_get_routes", %(controller:"posts"), "for routes")
      search = described_class.pointer("rails_search_code", %(pattern:"Post"), "for uses.")

      expect(described_class.next_hint(schema, routes, search))
        .to eq(%(_Next: `rails_get_routes(controller:"posts")` for routes | `rails_search_code(pattern:"Post")` for uses._))
      expect(described_class.next_hint(routes, search, lines: true))
        .to eq(%(_Next: `rails_get_routes(controller:"posts")` for routes\n | `rails_search_code(pattern:"Post")` for uses._))
    end

    it "has no hint when no pointer is served" do
      expect(described_class.next_hint(described_class.pointer("rails_get_view", %(path:"x"), "for content"))).to be_nil
    end

    it "leaves a model's hints naming only what is served" do
      text = RailsAiContext::Tools::GetModelDetails.call(model: "Post").content.first[:text]

      expect(text[/^_Next: .*/]).to eq("_Next: `rails_get_controllers(controller:\"PostsController\")` for actions_")
    end
  end

  # A 100 KB name came back whole in "not found", a 100,321-character reply,
  # after seconds of spell-checking it against every candidate.
  describe "a name no app has, 100 KB long" do
    let(:huge) { "a" * 100_000 }

    it "is echoed shortened, with its length" do
      text = described_class.not_found_response("Model", huge, %w[User Post]).content.first[:text]

      expect(text).to start_with("Model '#{"a" * 80}... (100000 characters)' not found.")
      expect(text.length).to be < 300
    end

    it "is not spell-checked or inflected against the candidates" do
      expect(DidYouMean::SpellChecker).not_to receive(:new)

      expect(described_class.find_closest_matches(huge, %w[User Post])).to eq([])
      expect(RailsAiContext::Payload.fuzzy_find_key(%w[User Post], huge)).to be_nil
    end

    # Each of these answered a 100 KB argument with itself, one of them six
    # times over.
    it "is echoed shortened by every answer that names what matched nothing" do
      tools = RailsAiContext::Tools
      calls = {
        "routes controller" => -> { tools::GetRoutes.call(controller: huge) },
        "edit_context file" => -> { tools::GetEditContext.call(file: huge, near: "x") },
        "edit_context near" => -> { tools::GetEditContext.call(file: "app/models/post.rb", near: huge) },
        "turbo_map stream" => -> { tools::GetTurboMap.call(stream: huge) },
        "test_info model" => -> { tools::GetTestInfo.call(model: huge) },
        "search_code pattern" => -> { tools::SearchCode.call(pattern: huge) },
        "search_code path" => -> { tools::SearchCode.call(pattern: "x", path: huge) },
        "view controller" => -> { tools::GetView.call(controller: huge) },
        "view path" => -> { tools::GetView.call(path: huge) },
        "session_context mark" => -> { tools::SessionContext.call(mark: huge) },
        "search_docs query" => -> { tools::SearchDocs.call(query: huge) },
        "search_docs source" => -> { tools::SearchDocs.call(query: "routing", source: huge) },
        "component_catalog component" => -> { tools::GetComponentCatalog.call(component: huge) },
        "concern type" => -> { tools::GetConcern.call(type: huge) },
        "review_changes ref" => -> { tools::ReviewChanges.call(ref: huge) },
        "generate_test file" => -> { tools::GenerateTest.call(file: huge) },
        "controllers action" => -> { tools::GetControllers.call(controller: "PostsController", action: huge) },
        "context action" => -> { tools::GetContext.call(controller: "PostsController", action: huge) },
        "migration_advisor column" => -> { tools::MigrationAdvisor.call(action: "add_column", table: "posts", column: huge, type: "string") },
        "migration_advisor table" => -> { tools::MigrationAdvisor.call(action: "add_column", table: huge, column: "rating", type: "string") },
        "migration_advisor type" => -> { tools::MigrationAdvisor.call(action: "add_column", table: "posts", column: "rating", type: huge) },
        "migration_advisor action" => -> { tools::MigrationAdvisor.call(action: huge, table: "posts") },
        "mailers mailer" => -> { tools::GetMailers.call(mailer: huge) },
        "search_code match_type" => -> { tools::SearchCode.call(pattern: "x", match_type: huge) },
        "validate level" => -> { tools::Validate.call(files: [ "app/models/post.rb" ], level: huge) }
      }

      replies = calls.transform_values { |call| call.call.content.first[:text] }

      expect(replies.select { |_, text| text.include?("a" * 1_000) }.keys).to eq([])
      expect(replies.reject { |_, text| text.include?("#{"a" * 80}... (100000 characters)") }.keys).to eq([])
    end
  end

  describe "a constant the app's own files do not hold" do
    def gem_answer(type, name)
      response = described_class.gem_lookup_response(type, name, described_class.runtime_constant_path(name))
      response&.content&.first&.dig(:text)
    end

    it "names the gem that defines it, its version and its file in the gem" do
      with_fake_gem({ "lib/fake_gem/record.rb" => "module FakeGemSpace\n  class Record\n  end\nend\n" }, constants: %w[FakeGemSpace]) do
        expect(gem_answer("Model", "FakeGemSpace::Record")).to eq(
          "Model 'FakeGemSpace::Record' is not in the app: the fake_gem gem (1.0) defines it, " \
          "in `fake_gem-1.0/lib/fake_gem/record.rb`. What it holds is not listed here."
        )
      end
    end

    it "answers nothing for the app's own class, a name that is no constant path, or one too long" do
      expect(described_class.runtime_constant_path("Post")).to end_with("app/models/post.rb")
      expect(gem_answer("Model", "Post")).to be_nil
      %w[post Post:: ::Post::comment Post.destroy_all].each do |name|
        expect(described_class.runtime_constant_path(name)).to be_nil
      end
      expect(described_class.runtime_constant_path("A#{"b" * 300}")).to be_nil
      expect(described_class.gem_lookup_response("Model", "Nope", nil)).to be_nil
    end

    it "names the file a registered autoload would load, and loads nothing" do
      body = "$rac_gem_autoload_ran = true\nraise 'loaded'\n"
      with_fake_gem({ "lib/fake_lazy/thing.rb" => body, "lib/fake_lazy_top.rb" => body }, load: false) do |dir|
        stub_const("FakeLazy", Module.new)
        FakeLazy.autoload(:Thing, File.join(dir, "lib/fake_lazy/thing.rb"))
        Object.autoload(:FakeLazyTop, File.join(dir, "lib/fake_lazy_top.rb"))

        expect(gem_answer("Concern", "FakeLazy::Thing")).to include("in `fake_gem-1.0/lib/fake_lazy/thing.rb`")
        expect(gem_answer("Model", "FakeLazyTop")).to include("in `fake_gem-1.0/lib/fake_lazy_top.rb`")
        expect(described_class.runtime_constant_path("FakeLazyTop::Child")).to be_nil
        expect(described_class.runtime_constant_path("FakeLazy::Thing::Child")).to be_nil
        expect(described_class.static_gem_note("FakeLazy::Thing::Child")).to eq("_The name is registered to autoload but not loaded yet, so what defines it was not read._")
        expect(described_class.static_gem_note("FakeLazy::Nothing")).to be_nil
        expect($rac_gem_autoload_ran).to be_nil
        expect(FakeLazy.autoload?(:Thing)).to eq(File.join(dir, "lib/fake_lazy/thing.rb"))
      ensure
        Object.send(:remove_const, :FakeLazyTop) if Object.autoload?(:FakeLazyTop)
      end
    end

    it "answers nothing for a gem kept in the app's repository" do
      Dir.mktmpdir do |root|
        dir = File.join(root, "gems", "inhouse")
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, "inhouse_record.rb"), "class InhouseRecord\nend\n")
        load File.join(dir, "inhouse_record.rb")
        spec = double("inhouse spec", full_gem_path: dir, name: "inhouse", version: Gem::Version.new("0.1"),
                      full_name: "inhouse-0.1", default_gem?: false, source: Bundler::Source::Path.new("path" => "gems/inhouse"))
        allow(Gem).to receive(:loaded_specs).and_return(Gem.loaded_specs.merge("inhouse" => spec))
        allow(RailsAiContext).to receive(:default_app).and_return(Struct.new(:root).new(Pathname.new(root)))

        expect(described_class.runtime_constant_path("InhouseRecord")).to eq(File.join(dir, "inhouse_record.rb"))
        expect(gem_answer("Model", "InhouseRecord")).to be_nil
      ensure
        Object.send(:remove_const, :InhouseRecord) if Object.const_defined?(:InhouseRecord, false)
      end
    end

    it "answers nothing on the static tier, where a gem may still define it" do
      expect(described_class.static_gem_note).to be_nil
      with_fake_gem({ "lib/fake_gem_static.rb" => "class FakeGemStatic\nend\n" }, constants: %w[FakeGemStatic]) do
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)

        expect(described_class.runtime_constant_path("FakeGemStatic")).to be_nil
        expect(described_class.static_gem_note).to eq(
          "_Only the app's own files are read here; a gem may define it, which is read only with the app booted._"
        )
      end
    end
  end

  describe ".empty_response and .empty?" do
    it "marks an answer that found nothing without changing what the reader sees" do
      response = described_class.empty_response("No views found for posts.")
      expect(described_class.empty?(response)).to be true
      expect(response.content.first[:text]).to eq("No views found for posts.")
    end

    it "treats a not-found response as empty" do
      response = described_class.not_found_response("Model", "Nope", %w[Post])
      expect(described_class.empty?(response)).to be true
    end

    # The old test was a substring search on the prose, so a real answer
    # whose body mentioned "not found" was dropped by every composing tool.
    it "does not treat a real answer that mentions not found as empty" do
      response = described_class.text_response("## PostsController\n- rescue_from ActiveRecord::RecordNotFound")
      expect(described_class.empty?(response)).to be false
    end

    # The mark rides in _meta, so nothing about the rendered answer changes.
    it "renders the text it was given, byte for byte" do
      response = described_class.empty_response("x")
      expect(described_class.response_text(response)).to eq("x")
      expect(response.to_h[:content]).to eq([ { type: "text", text: "x" } ])
    end
  end

  describe ".paginate" do
    it "keeps the plain hint when the caller names no unit" do
      hint = described_class.paginate((1..10).to_a, offset: 0, limit: 3)[:hint]

      expect(hint).to eq("_Showing 1-3 of 10. Use offset:3 for next page._\n_cache_key: #{described_class.cache_key}_")
    end

    it "names the unit and marks a total that was cut short" do
      hint = described_class.paginate((1..10).to_a, offset: 0, limit: 3, noun: "line", truncated: true)[:hint]

      expect(hint).to eq("_Showing 1-3 of 10+ lines. Use offset:3 for next page._\n_cache_key: #{described_class.cache_key}_")
    end

    it "gives the cache_key on every page of a list longer than one page, the last included" do
      key = "_cache_key: #{described_class.cache_key}_"

      expect(described_class.paginate((1..10).to_a, offset: 0, limit: 3)[:hint]).to include(key)
      expect(described_class.paginate((1..10).to_a, offset: 9, limit: 3)[:hint]).to eq(key)
      expect(described_class.paginate((1..10).to_a, offset: 20, limit: 3)[:hint]).to include(key)
      expect(described_class.paginate((1..3).to_a, offset: 0, limit: 5)[:hint]).to eq("")
    end

    context "with no context built" do
      around do |example|
        held = described_class::SHARED_CACHE.delete(:fingerprint)
        example.run
      ensure
        described_class::SHARED_CACHE[:fingerprint] = held if held
      end

      it "keys a page by the app's files as the context would be" do
        digest = RailsAiContext::Fingerprinter.compute(described_class.rails_app)

        expect(described_class.cache_key).to eq(digest)
        expect(described_class.paginate((1..10).to_a, offset: 0, limit: 3)[:hint]).to include("_cache_key: #{digest}_")
      end

      it "leaves the key out when the app's files cannot be fingerprinted" do
        allow(RailsAiContext::Fingerprinter).to receive(:compute).and_raise(Errno::EACCES)

        expect(described_class.paginate((1..10).to_a, offset: 0, limit: 3)[:hint]).to eq("_Showing 1-3 of 10. Use offset:3 for next page._")
      end
    end
  end

  describe ".leading_boundary and .trailing_boundary" do
    it "adds a boundary only where the pattern edge is a word character" do
      expect(described_class.leading_boundary("user")).to eq("\\b")
      expect(described_class.leading_boundary("@user")).to eq("")
      expect(described_class.trailing_boundary("user")).to eq("\\b")
      expect(described_class.trailing_boundary("reblog?")).to eq("")
    end
  end

  describe ".extract_method_source_from_string" do
    let(:source) do
      <<~RB
        class Store
          def [](key)
            @data[key]
          end

          def name=(value)
            @name = value
          end

          def save!
            true
          end
        end
      RB
    end

    it "finds a method whose name ends in a non-word character" do
      expect(described_class.extract_method_source_from_string(source, "[]")[:start_line]).to eq(2)
      expect(described_class.extract_method_source_from_string(source, "name=")[:start_line]).to eq(6)
      expect(described_class.extract_method_source_from_string(source, "save!")[:start_line]).to eq(10)
    end

    it "answers the file's own class before a nested class that defines the name first" do
      source = <<~RB
        class Order
          class Line
            def normalize
              :line
            end
          end

          def normalize
            :order
          end

          module ClassMethods
            def build
              new
            end
          end
        end
      RB

      expect(described_class.extract_method_source_from_string(source, "normalize")[:start_line]).to eq(8)
      expect(described_class.extract_method_source_from_string(source, "build")[:start_line]).to eq(13)
    end

    it "does not answer a ?, ! or = method for the plain name declared after it" do
      source = <<~RB
        class Post
          def touch?
            true
          end

          def touch!
            nil
          end

          def touch=(value)
            nil
          end

          def touch
            update(at: 1)
          end
        end
      RB

      expect(described_class.extract_method_source_from_string(source, "touch")[:start_line]).to eq(14)
    end

    it "cuts a one-line or endless method at its own line" do
      source = <<~RB
        class User < ApplicationRecord
          before_validation :strip_name
          around_save :wrap_save
          private
          def strip_name; end
          def wrap_save = yield
          def self.build = new
          def other; end
        end
      RB

      expect(described_class.extract_method_source_from_string(source, "strip_name"))
        .to eq(code: "  def strip_name; end", start_line: 5, end_line: 5)
      expect(described_class.extract_method_source_from_string(source, "wrap_save"))
        .to eq(code: "  def wrap_save = yield", start_line: 6, end_line: 6)
      expect(described_class.extract_method_source_from_string(source, "self.build"))
        .to eq(code: "  def self.build = new", start_line: 7, end_line: 7)
    end
  end

  # The stub stands in for Rails 7.0's activesupport, left on the load path by a failed boot.
  describe "loading on an activesupport that does not require logger itself" do
    it "loads the tool classes, and any later full require of activesupport" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "active_support.rb"), <<~RUBY)
          Logger::Severity
          load File.join(Gem.loaded_specs["activesupport"].full_gem_path, "lib", "active_support.rb")
        RUBY
        lib = File.expand_path("../../../../lib", __dir__)
        script = 'require "rails_ai_context"; require "active_support"; RailsAiContext::Tools::BaseTool; print "loaded"'

        out, err, status = Open3.capture3(RbConfig.ruby, "-I", dir, "-I", lib, "-e", script)

        expect([ out, status.success? ]).to eq([ "loaded", true ]), err
      end
    end
  end

  # Every path a tool refuses is refused in the same words, and a 100 KB
  # path came back whole in them.
  describe "a refused path, 100 KB long" do
    let(:huge) { "../#{"a" * 100_000}" }
    let(:shortened) { "../#{"a" * 77}... (100003 characters)" }

    it "is refused as Path not allowed, echoed shortened, by every tool that takes a path" do
      tools = RailsAiContext::Tools
      calls = {
        "view path" => -> { tools::GetView.call(path: huge) },
        "edit_context file" => -> { tools::GetEditContext.call(file: huge, near: "x") },
        "search_code path" => -> { tools::SearchCode.call(pattern: "x", path: huge) },
        "search_code trace path" => -> { tools::SearchCode.call(pattern: "x", match_type: "trace", path: huge) },
        "partial_interface partial" => -> { tools::GetPartialInterface.call(partial: huge) },
        "concern name" => -> { tools::GetConcern.call(name: huge) },
        "read_logs file" => -> { tools::ReadLogs.call(file: huge) },
        "generate_test file" => -> { tools::GenerateTest.call(file: huge) }
      }

      replies = calls.transform_values(&:call)

      expect(replies.reject { |_, reply| reply.error? }.keys).to eq([])
      expect(replies.reject { |_, reply| reply.content.first[:text].start_with?("Path not allowed: #{shortened}") }.keys).to eq([])
    end

    it "is refused on its own line by validate, and by the view resource" do
      text = RailsAiContext::Tools::Validate.call(files: [ huge ]).content.first[:text]
      expect(text).to start_with("\u2717 #{shortened} - Path not allowed (it contains '..'")

      expect { RailsAiContext::VFS.resolve("rails-ai-context://views/#{huge}") }
        .to raise_error(RailsAiContext::Error, "Path not allowed: #{shortened}")
    end
  end

  # rails_validate asks the loaded model whether a callback's method exists,
  # and safe_constantizing a model whose concern does not compile required
  # that concern: Ruby raised a SyntaxError inside the server.
  describe ".live_method_defined? for a model whose file needs one that does not compile" do
    let(:concern) { Rails.root.join("app", "models", "zz_broken_signable.rb") }
    let(:model) { Rails.root.join("app", "models", "zz_signed_gadget.rb") }

    around do |example|
      File.write(concern, "module ZzBrokenSignable\n  def sign(\nend\n")
      File.write(model, "class ZzSignedGadget < ApplicationRecord\n  include ZzBrokenSignable\n  before_save :sign\nend\n")
      Object.autoload(:ZzBrokenSignable, concern.to_s)
      Object.autoload(:ZzSignedGadget, model.to_s)
      example.run
    ensure
      %i[ZzBrokenSignable ZzSignedGadget].each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) }
      FileUtils.rm_f([ concern, model ])
    end

    before { allow(RailsAiContext).to receive(:log_warn) }

    it "requires neither, and has no class to ask" do
      raised = []
      trace = TracePoint.new(:raise) { |tp| raised << tp.raised_exception if tp.raised_exception.is_a?(SyntaxError) }
      answer = trace.enable { described_class.send(:live_method_defined?, "ZzSignedGadget", "sign") }

      expect(raised).to be_empty
      expect(answer).to be_nil
      expect(Object.autoload?(:ZzSignedGadget)).to eq(model.to_s)
    end
  end
end
