# frozen_string_literal: true

require "spec_helper"

# Adding a tool should touch one file. These pin the places that used to
# carry their own copy of the inventory: the generated guide, the docs page,
# and the count phrases scattered through docs.
RSpec.describe "Tool inventory drift" do
  let(:repo_root) { File.expand_path("../../..", __dir__) }
  let(:registered) { RailsAiContext::Tools::BaseTool.registered_tools }
  let(:names) { registered.map(&:tool_name).sort }

  it "gives every tool a guide row" do
    missing = registered.reject(&:guide_row).map(&:tool_name)

    expect(missing).to be_empty,
      "Tools with no guide_row (the generated guide would not list them): #{missing.join(', ')}"
  end

  it "orders guide rows without ties or gaps" do
    orders = registered.filter_map { |t| t.guide_row&.order }

    expect(orders.uniq.size).to eq(orders.size), "duplicate guide_row order values"
    expect(orders.sort).to eq((1..orders.size).to_a)
  end

  # Asks the CLI itself: two tools sharing a short name (rails_foo and
  # rails_get_foo) both pass a name check, but `tool foo` runs only one.
  it "names a CLI command the CLI resolves to that same tool" do
    unresolvable = registered.filter_map { |tool|
      cli_name = RailsAiContext::CLI::ToolRunner.short_name(tool.tool_name)
      resolved = begin
        RailsAiContext::CLI::ToolRunner.new(cli_name, []).tool_class
      rescue RailsAiContext::CLI::ToolRunner::ToolNotFoundError
        nil
      end
      "#{tool.tool_name} (tool #{cli_name} runs #{resolved&.tool_name || 'nothing'})" unless resolved.equal?(tool)
    }

    expect(unresolvable).to be_empty
  end

  it "documents exactly the registered tools on the docs page" do
    page = File.read(File.join(repo_root, "docs", "TOOLS.md"))
    documented = page.scan(/^### `(rails_\w+)`/).flatten.sort

    expect(documented - names).to be_empty, "Documented but not registered: #{(documented - names).join(', ')}"
    expect(names - documented).to be_empty, "Registered but not documented: #{(names - documented).join(', ')}"
  end

  # A second parameter table drifts from the first, so the guide links to the docs page instead.
  it "keeps tool parameters on the docs page alone" do
    guide = File.read(File.join(repo_root, "docs", "GUIDE.md"))
    documented = File.read(File.join(repo_root, "docs", "TOOLS.md")).scan(/^### `(rails_\w+)`/).flatten
    entries = guide.split(/^(?=### )/).filter_map { |section| [ $1, section ] if section =~ /\A### (rails_\w+)\s*$/ }
    unlinked = entries.reject { |name, section| documented.include?(name) && section.include?("](TOOLS.md##{name})") }.map(&:first)

    expect(guide).not_to match(/^\| Param \| Type \|/), "GUIDE.md holds a parameter table; link to TOOLS.md instead"
    expect(entries).not_to be_empty
    expect(unlinked).to be_empty, "GUIDE.md entries with no link to their TOOLS.md section: #{unlinked.join(', ')}"
  end

  # "the 24 tools below" counts a deliberate subset, so only totals are
  # checked: a bare number in front of "tools" that is not scoped by a
  # nearby "below" or "other".
  TOTAL_PHRASE = /(?<!other )\b(\d+)\s+(?:MCP\s+)?tools\b(?!\s+below)/

  # Asks git what the repo ships rather than naming directories to skip:
  # working copies carry gitignored scratch under docs/ (skill-generated
  # plans and specs), and a glob would make this spec pass or fail on which
  # machine ran it. A list of exceptions would need extending every time a
  # new kind of scratch appears; "tracked" needs extending never.
  def shipped_docs
    Dir.chdir(repo_root) do
      # `docs` and not `docs/**/*.md`: git's `**` does not match at depth
      # zero, so the latter silently skips docs/TOOLS.md and every other
      # top-level page - the ones most likely to state a tool count.
      `git ls-files -z -- docs README.md`
        .split("\x0")
        .select { |relative| relative.end_with?(".md") }
        .map { |relative| File.join(repo_root, relative) }
        .select { |path| File.exist?(path) }
    end
  end

  # A pathspec that matches nothing would make the scan below pass without
  # reading a line, which is how it went wrong once already.
  it "actually has docs to scan" do
    expect(shipped_docs.size).to be >= 20
    expect(shipped_docs).to include(File.join(repo_root, "docs", "TOOLS.md"))
  end

  it "quotes the registry's count wherever docs state the total" do
    count = names.size
    offenders = shipped_docs
      .flat_map { |f|
        File.readlines(f).each_with_index.flat_map { |line, i|
          line.scan(TOTAL_PHRASE).flatten.reject { |n| n.to_i == count }.map {
            "#{f.sub("#{repo_root}/", '')}:#{i + 1}: #{line.strip}"
          }
        }
      }

    expect(offenders).to be_empty,
      "Doc lines stating a tool total other than #{count}:\n#{offenders.join("\n")}"
  end

  it "states the listener count on the architecture page as the listener files hold it" do
    listeners = Dir.glob(File.join(repo_root, "lib/rails_ai_context/introspectors/listeners/*_listener.rb"))
      .reject { |path| File.basename(path) == "base_listener.rb" }
    stated = File.read(File.join(repo_root, "docs", "ARCHITECTURE.md")).scan(/(\d+) [Ll]isteners/).flatten.map(&:to_i)

    expect(stated).to eq([ listeners.size ])
  end

  # The page names each count in its own words: the diagram's labels, the
  # cache sequence and the section intros. Every "N modules" must be one of
  # those, so a new phrasing cannot slip past unchecked.
  it "states the introspector and serializer counts on the architecture page as the code holds them" do
    page = File.read(File.join(repo_root, "docs", "ARCHITECTURE.md"))
    introspectors = RailsAiContext::Introspector::INTROSPECTOR_MAP.size
    serializers = Dir.glob(File.join(repo_root, "lib/rails_ai_context/serializers/*.rb")).size
    stated_introspectors = page.scan(/(\d+) introspectors\b|Introspectors\\n(\d+) modules|introspect \((\d+) modules\)|^(\d+) modules that extract/).flatten.compact
    stated_serializers = page.scan(/Serializers\\n(\d+) modules|^(\d+) modules that format/).flatten.compact

    expect(stated_introspectors.map(&:to_i)).to eq([ introspectors ] * 4)
    expect(stated_serializers.map(&:to_i)).to eq([ serializers ] * 2)
    expect(page.scan(/\d+ modules/).size).to eq(5), "a module count on the page this example does not check"
  end
end
