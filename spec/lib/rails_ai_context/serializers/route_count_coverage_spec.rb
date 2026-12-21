# frozen_string_literal: true

require "spec_helper"

# Every surface that prints a route count, in one place. The static tier
# recorded what it could not expand and nothing read it, so `CLAUDE.md`, the
# rule files, `rails_onboard` and the rake summary all quoted 94 routes on a
# 723-route app as if that were all of them.
#
# The examples below name the surfaces known today; the drift guard at the
# bottom is what catches the next one.
RSpec.describe "route counts across every surface" do
  let(:routes) do
    {
      total_routes: 94,
      dynamic_routes: 23,
      by_controller: { "posts" => [ { verb: "GET", path: "/posts", action: "index", name: "posts" } ] },
      api_namespaces: [],
      confidence: RailsAiContext::Confidence::STATIC
    }
  end

  let(:context) do
    {
      app_name: "TestApp", rails_version: "8.0", ruby_version: "3.4",
      schema: { adapter: "postgresql", total_tables: 1, tables: { "posts" => { columns: [ { name: "id" } ] } } },
      models: { "Post" => { table_name: "posts", associations: [], validations: [] } },
      routes: routes,
      gems: {}, conventions: {}
    }
  end

  # Serializers that return their whole document from #call.
  {
    "MarkdownSerializer" => RailsAiContext::Serializers::MarkdownSerializer,
    "RootFile" => RailsAiContext::Serializers::RootFile
  }.each do |name, klass|
    it "#{name} says how much of the table is missing" do
      expect(klass.new(context).call).to include("23 dynamic constructs not expanded")
    end
  end

  # Serializers that write a directory of files. OpencodeRulesSerializer is not
  # here: it writes per-directory AGENTS.md files and prints no route count.
  {
    "ClaudeRulesSerializer" => RailsAiContext::Serializers::ClaudeRulesSerializer,
    "CursorRulesSerializer" => RailsAiContext::Serializers::CursorRulesSerializer,
    "CopilotInstructionsSerializer" => RailsAiContext::Serializers::CopilotInstructionsSerializer
  }.each do |name, klass|
    it "#{name} says how much of the table is missing" do
      Dir.mktmpdir do |dir|
      allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)
        # Read back the paths the serializer reports rather than globbing:
        # these write into .claude/, .cursor/ and .github/, and a plain glob
        # skips a hidden directory.
        written = klass.new(context).call(dir)[:written]
        expect(written).not_to be_empty
        expect(written.map { |f| File.read(f) }.join("\n"))
          .to include("23 dynamic constructs not expanded")
      end
    end
  end

  it "rails_get_routes says how much of the table is missing" do
    allow(RailsAiContext::Tools::GetRoutes).to receive(:cached_context).and_return(context)
    expect(RailsAiContext::Tools::GetRoutes.call.content.first[:text])
      .to include("23 dynamic constructs not expanded")
  end

  it "rails_onboard says how much of the table is missing" do
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(context)
    expect(RailsAiContext::Tools::Onboard.call.content.first[:text])
      .to include("23 dynamic constructs not expanded")
  end

  # The controller count beside a route count comes from the routing table,
  # which names controllers the controller listing never scans; unlabelled,
  # the two numbers read as a contradiction.
  it "labels the controllers a route count is spread across as routed ones" do
    expect(RailsAiContext::Serializers::RootFile.new(context).call)
      .to include("across 1 routed controller")
  end

  it "rails_onboard labels its controller count the same way" do
    allow(RailsAiContext::Tools::Onboard).to receive(:cached_context).and_return(context)
    expect(RailsAiContext::Tools::Onboard.call.content.first[:text])
      .to include("across 1 routed controller")
  end

  # CLAUDE.md said "12 app routes across 3 routed controllers (39 total)"
  # while the rule files loaded beside it said "Routes: 39".
  it "states the count in every file the same way" do
    allow(RailsAiContext.configuration).to receive(:generate_root_files).and_return(false)
    Dir.mktmpdir do |dir|
      root_line = RailsAiContext::Serializers::RootFile.new(context).call[/^- Routes: .*$/]
      rule_lines = [
        RailsAiContext::Serializers::ClaudeRulesSerializer,
        RailsAiContext::Serializers::CursorRulesSerializer,
        RailsAiContext::Serializers::CopilotInstructionsSerializer
      ].flat_map { |klass| klass.new(context).call(dir)[:written].map { |f| File.read(f)[/^- Routes: .*$/] } }.compact

      expect(root_line).to start_with("- Routes: 1 app route across 1 routed controller (94 total incl. framework")
      expect(rule_lines.size).to eq(3)
      expect(rule_lines.uniq).to eq([ root_line ])
    end
  end

  # A count that is the whole table must not grow a caveat.
  it "stays quiet when nothing was left unexpanded" do
    whole = context.merge(routes: routes.except(:dynamic_routes))
    expect(RailsAiContext::Serializers::MarkdownSerializer.new(whole).call)
      .not_to include("not expanded")
  end

  # The examples above are a list, and a list does not grow on its own. This is
  # what catches the tenth surface: onboard.rb computed its total from
  # by_controller rather than :total_routes, so grepping for the obvious key
  # missed it, and it shipped a whole-table claim with no caveat.
  describe "drift guard" do
    # A file whose count is a subset the caller asked for, where a whole-table
    # caveat would not be true of the number beside it - the same reason
    # get_routes gates on `controller.nil?`. Empty today: vfs.rb and
    # analyze_feature.rb filter, but neither renders a count the pattern
    # matches, and a stale entry would excuse a whole-table count added later.
    FILTERED_ANSWERS = [].freeze

    it "every file that renders a route count goes through the seam" do
      # The seam's own file appends suffix inside summary, so it is exempt and
      # cannot be what keeps the pattern honest.
      seam = "lib/rails_ai_context/route_coverage.rb"
      # Any spelling of the count: the table total, the seam's app count, or the
      # quoted noun whichever helper pluralizes it.
      renders_a_count = Dir.glob("lib/**/*.{rb,rake}").select do |path|
        File.read(path).match?(/\[:total_routes\]|\bapp_route_count\(|["']app routes?["']/)
      end
      expect(renders_a_count - [ seam ]).not_to be_empty, "the guard's own pattern matched no file but the seam"
      expect(FILTERED_ANSWERS - renders_a_count).to be_empty,
        "these are listed in FILTERED_ANSWERS but render no route count: #{(FILTERED_ANSWERS - renders_a_count).join(', ')}"

      # Naming the module is not enough: a file can take its population from
      # RouteCoverage.app_controllers and still drop the caveat.
      missing = (renders_a_count - FILTERED_ANSWERS - [ seam ]).reject do |path|
        File.read(path).include?("RouteCoverage.suffix(")
      end

      expect(missing).to be_empty,
        "these print a route count without saying when it is partial: #{missing.join(', ')}. " \
        "Add RailsAiContext::RouteCoverage.suffix(routes), or list the file in FILTERED_ANSWERS " \
        "if the count is deliberately a subset."
    end
  end
end
