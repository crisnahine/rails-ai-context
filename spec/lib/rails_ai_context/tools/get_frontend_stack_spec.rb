# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::GetFrontendStack do
  before { described_class.reset_cache! }

  # Mirrors the shape FrontendFrameworkIntrospector actually emits:
  # frameworks: is a hash of framework symbol => version requirement,
  # testing: and state_management: are arrays, mounting_strategy: a symbol,
  # and each frontend root carries component_dirs: as subdirectory => count.
  let(:frontend_data) do
    {
      frameworks: { react: "^19.0.0" },
      mounting_strategy: :inertia,
      build_tool: "vite",
      state_management: %w[Zustand],
      package_manager: "yarn",
      typescript: {
        enabled: true,
        strict: true,
        path_aliases: {
          "@components" => "src/components",
          "@utils" => "src/utils",
          "@hooks" => "src/hooks"
        }
      },
      testing: %w[Vitest React-Testing-Library],
      frontend_roots: [
        { path: "app/frontend", component_count: 32, component_dirs: { "components" => 30, "." => 2 } },
        { path: "app/frontend/admin", component_count: 15, component_dirs: { "components" => 15 } }
      ],
      monorepo: {
        detected: true,
        tool: "yarn workspaces",
        workspaces: %w[packages/ui packages/shared]
      }
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({ frontend_frameworks: frontend_data })
  end

  it "counts the explicit broadcasts beside the model macros" do
    allow(described_class).to receive(:cached_context).and_return({
      frontend_frameworks: {}, gems: { notable_gems: [ { name: "turbo-rails" } ] },
      turbo: { model_broadcasts: [ { model: "Product" } ], explicit_broadcasts: Array.new(3) { { method: "broadcast_prepend_to" } },
               turbo_frames: [ { id: "a" }, { id: "b" } ] }
    })

    expect(described_class.call(detail: "standard").content.first[:text]).to include("- **Turbo wiring:** 4 broadcasts, 2 frames")
  end

  it "names the second framework instead of dropping it" do
    frontend_data[:frameworks] = { angular: "^22.0.7", react: "^19.2.6" }
    text = described_class.call(detail: "standard").content.first[:text]

    expect(text).to include("**Framework:** Angular 22.0.7 (also React 19.2.6)")
  end

  # npm ranges: `||` joins alternatives and a space joins comparators; rails_onboard prints them as written.
  it "keeps a version range as written instead of running its numbers together" do
    frontend_data[:frameworks] = { react: "^18.2.0 || ^19.0.0", vue: ">=3 <4" }
    text = described_class.call(detail: "standard").content.first[:text]

    expect(text).to include("**Framework:** React ^18.2.0 || ^19.0.0 (also Vue >=3 <4)")
  end

  describe ".call" do
    context "with detail:summary" do
      it "returns a one-liner with framework, tools, and component count" do
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("React 19.0.0")
        expect(text).to include("Inertia")
        expect(text).to include("Vite")
        expect(text).to include("TypeScript")
        expect(text).to include("Zustand")
        expect(text).to include("(47 components)")
      end
    end

    context "with detail:standard" do
      it "includes framework and version" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Framework:** React 19.0.0")
      end

      it "includes mounting strategy" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Mounting strategy:** Inertia")
      end

      it "includes build tool" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Build tool:** Vite")
      end

      it "includes state management" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**State management:** Zustand")
      end

      it "includes package manager" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Package manager:** yarn")
      end

      it "includes TypeScript with strict mode" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**TypeScript:** enabled (strict)")
      end

      it "includes testing frameworks" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Testing:** Vitest, React-Testing-Library")
      end

      it "includes frontend roots with component counts" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("Frontend Roots")
        expect(text).to include("`app/frontend` - 32 components")
        expect(text).to include("`app/frontend/admin` - 15 components")
      end

      it "shows non-strict when typescript strict is false" do
        frontend_data[:typescript][:strict] = false
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**TypeScript:** enabled (non-strict)")
      end
    end

    context "with detail:full" do
      it "includes everything from standard" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("**Framework:** React 19.0.0")
        expect(text).to include("**Build tool:** Vite")
        expect(text).to include("**State management:** Zustand")
        expect(text).to include("Frontend Roots")
      end

      it "includes TypeScript path aliases" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("TypeScript Path Aliases")
        expect(text).to include("`@components` -> `src/components`")
        expect(text).to include("`@utils` -> `src/utils`")
        expect(text).to include("`@hooks` -> `src/hooks`")
      end

      it "includes monorepo info" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("Monorepo")
        expect(text).to include("**Tool:** yarn workspaces")
        expect(text).to include("**Workspaces:** packages/ui, packages/shared")
      end

      it "includes component directory breakdown" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("Component Directories")
        expect(text).to include("`app/frontend/components` - 30 components")
        expect(text).to include("`app/frontend` - 2 components")
        expect(text).to include("`app/frontend/admin/components` - 15 components")
      end

      it "lists the component directories the real introspector finds" do
        Dir.mktmpdir do |tmp|
          root = File.realpath(tmp)
          FileUtils.mkdir_p(File.join(root, "app/frontend/components/shared"))
          File.write(File.join(root, "package.json"), '{ "dependencies": { "react": "^19.0.0", "vite": "^5.0.0" } }')
          2.times { |i| File.write(File.join(root, "app/frontend/components/shared/c#{i}.jsx"), "") }
          data = RailsAiContext::Introspectors::FrontendFrameworkIntrospector.new(RailsAiContext::StaticApp.new(root)).call
          allow(described_class).to receive(:cached_context).and_return({ frontend_frameworks: data })

          text = described_class.call(detail: "full").content.first[:text]

          expect(text).to include("## Component Directories")
          expect(text).to include("- `app/frontend/components` - 2 components")
        end
      end
    end

    context "with detail:summary for a Hotwire app" do
      let(:hotwire_data) do
        {
          frontend_roots: [],
          frameworks: {},
          mounting_strategy: nil,
          state_management: [],
          testing: [],
          package_manager: nil,
          typescript: { enabled: false },
          monorepo: { detected: false, tool: nil, workspaces: [] },
          build_tool: nil
        }
      end

      let(:gems_data) do
        {
          notable_gems: [
            { name: "turbo-rails", version: "2.0.0" },
            { name: "stimulus-rails", version: "1.3.0" },
            { name: "importmap-rails", version: "2.0.0" },
            { name: "tailwindcss-rails", version: "3.0.0" }
          ]
        }
      end

      let(:stimulus_data) do
        {
          controllers: Array.new(15) { |i| { name: "controller_#{i}" } }
        }
      end

      # The notable gems come from the app's Gemfile.lock, so the app holds one naming them.
      around do |example|
        Dir.mktmpdir("hotwire") do |dir|
          File.write(File.join(dir, "Gemfile.lock"),
                     "GEM\n  specs:\n#{gems_data[:notable_gems].map { |g| "    #{g[:name]} (#{g[:version]})\n" }.join}")
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: hotwire_data,
          gems: gems_data,
          stimulus: stimulus_data
        })
      end

      it "returns a Hotwire one-liner with framework, asset delivery, controllers, and CSS" do
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("Hotwire (Turbo + Stimulus)")
        expect(text).to include("importmap-rails")
        expect(text).to include("15 Stimulus controllers")
        expect(text).to include("Tailwind CSS")
      end

      it "counts the controllers the Stimulus introspector lists, the same in the summary and the standard view" do
        root = File.expand_path("../../../fixtures/static_app", __dir__)
        stimulus = RailsAiContext::Introspectors::StimulusIntrospector.new(RailsAiContext::StaticApp.new(root)).call
        allow(described_class).to receive(:cached_context).and_return({ frontend_frameworks: hotwire_data, gems: gems_data, stimulus: stimulus })

        expect(described_class.call(detail: "summary").content.first[:text]).to include("3 Stimulus controllers")
        expect(described_class.call(detail: "standard").content.first[:text]).to include("- **Stimulus controllers:** 3 (")
      end
    end

    context "when frontend_frameworks data is missing" do
      it "returns a helpful message about enabling the introspector" do
        allow(described_class).to receive(:cached_context).and_return({})
        result = described_class.call
        text = result.content.first[:text]

        expect(text).to include("No frontend framework data available")
        expect(text).to include(":frontend_frameworks")
        expect(text).to include("config.introspectors")
      end
    end

    context "when frontend_frameworks has an error" do
      it "reports the error instead of asking to enable an introspector that ran" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: { error: "something went wrong" }
        })
        result = described_class.call
        text = result.content.first[:text]

        expect(text).to include("Frontend framework introspection failed: something went wrong")
        expect(text).not_to include("config.introspectors")
      end
    end

    context "when frontend_frameworks is unavailable (static tier)" do
      it "reports [UNAVAILABLE] instead of a fabricated empty answer" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: { unavailable: "requires a booted Rails app (RuntimeError: boom)" }
        })
        result = described_class.call
        text = result.content.first[:text]

        expect(text).to include("UNAVAILABLE")
        expect(text).to include("requires a booted Rails app (RuntimeError: boom)")
        expect(text).not_to include("No frontend framework data available")
      end
    end

    context "with unknown detail level" do
      it "reads an invalid detail level as the default, and says so" do
        text = described_class.call(detail: "verbose").content.first[:text]

        expect(text).to start_with(described_class.call(detail: "standard").content.first[:text])
        expect(text).to include("verbose")
        expect(text).to include("not a valid `detail`")
      end
    end

    context "with minimal data" do
      it "handles missing optional fields gracefully" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: { frameworks: { vue: "3.4.0" } }
        })
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("**Framework:** Vue 3.4.0")
        expect(text).not_to include("Monorepo")
        expect(text).not_to include("Path Aliases")
        expect(text).not_to include("Component Directories")
        expect(text).not_to include("Build Plugins")
      end

      it "does not render a Monorepo section for the always-present undetected monorepo hash" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: {
            frameworks: { vue: "3.4.0" },
            monorepo: { detected: false, tool: nil, workspaces: [] }
          }
        })
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).not_to include("Monorepo")
      end

      it "returns a summary without component count when no roots" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: { frameworks: { vue: "3.4.0" }, build_tool: "vite" }
        })
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("Vue 3.4.0")
        expect(text).to include("Vite")
        expect(text).not_to include("components")
      end
    end

    context "on an app that is not API-only and has no frontend evidence at all" do
      let(:empty_frontend_data) do
        {
          frontend_roots: [],
          frameworks: {},
          mounting_strategy: nil,
          build_tool: nil,
          state_management: [],
          package_manager: nil,
          typescript: { enabled: false },
          testing: []
        }
      end

      before do
        allow(described_class).to receive(:cached_context).and_return({ frontend_frameworks: empty_frontend_data })
      end

      it "says no frontend stack was detected instead of just 'TypeScript: disabled'" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("No frontend stack detected")
        expect(text).not_to include("**TypeScript:** disabled")
      end

      it "does not deny an asset pipeline when the gems could not be read" do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: empty_frontend_data, gems: { unavailable: "No Gemfile.lock found" }
        })
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("Asset pipeline not known: No Gemfile.lock found.")
        expect(text).not_to include("no asset pipeline")
      end

      it "still says so at detail:full" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("No frontend stack detected")
      end
    end

    context "on an HTML app with an asset pipeline and no JavaScript build" do
      let(:no_js_data) do
        { frontend_roots: [], frameworks: {}, mounting_strategy: nil, build_tool: nil, state_management: [],
          package_manager: nil, typescript: { enabled: false }, testing: [] }
      end

      around do |example|
        Dir.mktmpdir("asset-pipeline") do |dir|
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
      end

      it "names Propshaft and says there is no JavaScript build, without calling the app API-only" do
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data, gems: { notable_gems: [ { name: "propshaft" } ] }, stimulus: {}
        )

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- **Asset pipeline:** Propshaft, serving app/assets")
        expect(text).to include("- **JavaScript build:** none (no app/javascript, no package.json)")
        expect(text).not_to include("API-only")
        expect(described_class.call(detail: "summary").content.first[:text]).to eq("Propshaft (no JavaScript build)")
      end

      it "names Sprockets and the manifest.js links on an importmap app" do
        FileUtils.mkdir_p(File.join(@root, "app/assets/config"))
        File.write(File.join(@root, "app/assets/config/manifest.js"),
                   "//= link_tree ../images\n//= link_directory ../stylesheets .css\n//= link_tree ../../javascript .js\n")
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data, stimulus: {},
          gems: { notable_gems: [ { name: "sprockets-rails" }, { name: "importmap-rails" }, { name: "turbo-rails" } ] }
        )

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- **Asset pipeline:** Sprockets, serving app/assets")
        expect(text).to include("- **Sprockets manifest:** `link_tree ../images`, `link_directory ../stylesheets .css`, `link_tree ../../javascript .js`")
      end
      it "names Tailwind CSS from tailwindcss-rails at every detail level" do
        File.write(File.join(@root, "Gemfile.lock"), "GEM\n  specs:\n    propshaft (1.1.0)\n    tailwindcss-rails (4.4.0)\n")
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data, stimulus: {},
          gems: { notable_gems: [ { name: "propshaft" }, { name: "turbo-rails" }, { name: "tailwindcss-rails" } ] }
        )

        %w[standard full].each do |detail|
          expect(described_class.call(detail: detail).content.first[:text]).to include("- **CSS framework:** Tailwind CSS")
        end
        expect(described_class.call(detail: "summary").content.first[:text]).to include("Tailwind CSS")
      end

      it "names Bootstrap from a cssbundling package.json, in the summary of a JavaScript framework app too" do
        File.write(File.join(@root, "Gemfile.lock"), "GEM\n  specs:\n    cssbundling-rails (1.4.3)\n")
        File.write(File.join(@root, "package.json"), JSON.generate("dependencies" => { "bootstrap" => "^5.3.8" }))
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data.merge(frameworks: { react: "^19.0.0" }), stimulus: {}, gems: { notable_gems: [] }
        )

        expect(described_class.call(detail: "standard").content.first[:text]).to include("- **CSS framework:** Bootstrap")
        expect(described_class.call(detail: "summary").content.first[:text]).to eq("React 19.0.0 + Bootstrap")
      end

      it "names the directory outside the app a workspace lockfile was found in" do
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data.merge(package_manager: "yarn", package_manager_dir: ".."), stimulus: {}, gems: { notable_gems: [] }
        )

        expect(described_class.call(detail: "standard").content.first[:text]).to include("- **Package manager:** yarn (lockfile in `..`)")
      end

      it "names a frontend_paths entry outside the app root whose manifests were read" do
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data.merge(frameworks: { react: "^19.0.0" }, outside_frontend_roots: [ "../web-client" ]),
          stimulus: {}, gems: { notable_gems: [] }
        )

        text = described_class.call(detail: "standard").content.first[:text]
        expect(text).to include("- **Framework:** React 19.0.0")
        expect(text).to include("- **Outside the app root (manifests only):** `../web-client`")
        expect(text).not_to include("not read")
        expect(described_class.call(detail: "summary").content.first[:text]).to eq("React 19.0.0")
      end

      it "reads a manifest.js with bytes that are not UTF-8" do
        FileUtils.mkdir_p(File.join(@root, "app/assets/config"))
        File.binwrite(File.join(@root, "app/assets/config/manifest.js"), "//= link_tree ../images\n\xFF\xFE\n".b)
        allow(described_class).to receive(:cached_context).and_return(
          frontend_frameworks: no_js_data, stimulus: {}, gems: { notable_gems: [ { name: "sprockets-rails" } ] }
        )

        expect(described_class.call(detail: "standard").content.first[:text]).to include("`link_tree ../images`")
      end
    end

    context "on a Hotwire app with TypeScript disabled and no frontend_roots" do
      let(:hotwire_only_data) do
        {
          frontend_roots: [],
          frameworks: {},
          mounting_strategy: nil,
          build_tool: nil,
          state_management: [],
          package_manager: nil,
          typescript: { enabled: false },
          testing: []
        }
      end

      let(:gems_data) do
        { notable_gems: [ { name: "turbo-rails", version: "2.0.0" } ] }
      end

      before do
        allow(described_class).to receive(:cached_context).and_return({
          frontend_frameworks: hotwire_only_data,
          gems: gems_data,
          stimulus: {}
        })
      end

      it "shows the Hotwire stack instead of the no-frontend message" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("Hotwire Stack")
        expect(text).not_to include("No frontend stack detected")
      end
    end

    context "when an API-only app has no frontend at all" do
      it "answers not applicable instead of not detected" do
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          frontend_frameworks: {},
          stimulus: {},
          gems: {}
        )

        text = described_class.call(detail: "summary").content.first[:text]
        expect(text).to include("Not applicable")
        expect(text).to include("API-only")
      end
    end
  end
end
