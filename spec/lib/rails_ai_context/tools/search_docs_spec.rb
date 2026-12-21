# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::SearchDocs do
  before do
    described_class.instance_variable_set(:@docs_index, nil)
  end

  let(:mock_index) do
    {
      "topics" => [
        {
          "id" => "active_record_basics",
          "title" => "Active Record Basics",
          "summary" => "Learn how Active Record maps database tables to Ruby classes.",
          "source" => "rails",
          "keywords" => %w[orm database model migration]
        },
        {
          "id" => "active_record_validations",
          "title" => "Active Record Validations",
          "summary" => "Ensure data integrity with built-in and custom validations.",
          "source" => "rails",
          "keywords" => %w[validates presence uniqueness format]
        },
        {
          "id" => "active_record_callbacks",
          "title" => "Active Record Callbacks",
          "summary" => "Hook into the object lifecycle with before_save, after_create, and more.",
          "source" => "rails",
          "keywords" => %w[callbacks before_save after_create lifecycle hooks]
        },
        {
          "id" => "turbo_handbook_streams",
          "title" => "Turbo Streams",
          "summary" => "Deliver page changes over WebSocket or in response to form submissions.",
          "source" => "turbo",
          "keywords" => %w[turbo streams websocket broadcast hotwire],
          "path" => "_source/handbook/05_streams.md"
        },
        {
          "id" => "stimulus_handbook_introduction",
          "title" => "Stimulus Handbook",
          "summary" => "A modest JavaScript framework for the HTML you already have.",
          "source" => "stimulus",
          "keywords" => %w[stimulus controllers targets values actions javascript],
          "path" => "docs/handbook/01_introduction.md"
        },
        {
          "id" => "action_cable_overview",
          "title" => "Action Cable Overview",
          "summary" => "Integrate WebSockets with the rest of your Rails application.",
          "source" => "rails",
          "keywords" => %w[websocket cable channels subscriptions realtime]
        },
        {
          "id" => "routing",
          "title" => "Rails Routing from the Outside In",
          "summary" => "Understand how URLs map to controller actions using the Rails router.",
          "source" => "rails",
          "keywords" => %w[routes resources namespace scope constraints]
        }
      ]
    }
  end

  let(:mock_index_json) { JSON.generate(mock_index) }

  before do
    allow(File).to receive(:exist?).and_call_original
    allow(File).to receive(:exist?).with(described_class::INDEX_PATH).and_return(true)
    allow(File).to receive(:file?).and_call_original
    allow(File).to receive(:file?).with(described_class::INDEX_PATH).and_return(true)
    allow(RailsAiContext::SafeFile).to receive(:read).and_call_original
    allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return(mock_index_json)

    # Stand in for the app's Gemfile.lock so Rails version detection has one.
    gemfile_lock_path = Rails.root.join("Gemfile.lock").to_s
    allow(File).to receive(:exist?).with(gemfile_lock_path).and_return(true)
    allow(File).to receive(:file?).with(gemfile_lock_path).and_return(true)
    allow(File).to receive(:stat).and_call_original
    allow(File).to receive(:stat).with(gemfile_lock_path).and_return(File.stat(__FILE__))
    allow(RailsAiContext::SafeFile).to receive(:read)
      .with(gemfile_lock_path, max_size: anything)
      .and_return("GEM\n  remote: https://rubygems.org/\n  specs:\n    railties (8.0.1)\n")
  end

  describe ".call" do
    it "returns results for 'active record'" do
      result = described_class.call(query: "active record")
      text = result.content.first[:text]

      expect(text).to include("Rails Documentation Search: \"active record\"")
      expect(text).to include("Active Record Basics")
      expect(text).to include("Active Record Validations")
      expect(text).to include("Active Record Callbacks")
      expect(result).to be_a(MCP::Tool::Response)
    end

    it "returns results for 'turbo streams'" do
      result = described_class.call(query: "turbo streams")
      text = result.content.first[:text]

      expect(text).to include("Turbo Streams")
      expect(text).to include("Deliver page changes over WebSocket")
      # Turbo URLs use main branch (no version branches), not the Rails branch
      expect(text).to include("hotwired/turbo-site/main")
    end

    it "filters by source: stimulus" do
      result = described_class.call(query: "javascript", source: "stimulus")
      text = result.content.first[:text]

      expect(text).to include("Stimulus Handbook")
      expect(text).not_to include("Active Record")
      expect(text).not_to include("Turbo Streams")
    end

    it "respects limit parameter" do
      result = described_class.call(query: "active record", limit: 1)
      text = result.content.first[:text]

      expect(text).to include("Found 1 result")
      # Should only show the highest-scored result
      expect(text).to include("Active Record")
    end

    it "returns 'no results' for nonsense query" do
      result = described_class.call(query: "zzz_xylophone_quantum_99")
      text = result.content.first[:text]

      expect(text).to include("No documentation found for 'zzz_xylophone_quantum_99'")
      expect(text).to include("Try broader terms")
    end

    it "returns error for empty query" do
      result = described_class.call(query: "")
      text = result.content.first[:text]

      expect(text).to include("Query is required")
    end

    it "returns error for whitespace-only query" do
      result = described_class.call(query: "   ")
      text = result.content.first[:text]

      expect(text).to include("Query is required")
    end

    it "returns error for invalid source" do
      result = described_class.call(query: "active record", source: "wikipedia")
      text = result.content.first[:text]

      expect(text).to include("Invalid source: 'wikipedia'")
      expect(text).to include("Valid values:")
      expect(text).to include("guides")
    end

    it "accepts every source its schema offers, and offers every source it accepts" do
      offered = described_class.input_schema.to_h.dig(:properties, :source, :enum)

      expect(offered).to eq(described_class::VALID_SOURCES)
      offered.each do |source|
        text = described_class.call(query: "active record", source: source).content.first[:text]
        expect(text).not_to include("Invalid source"), source
      end
    end

    it "handles missing index file gracefully" do
      described_class.instance_variable_set(:@docs_index, nil)
      allow(File).to receive(:exist?).with(described_class::INDEX_PATH).and_return(false)

      result = described_class.call(query: "active record")
      text = result.content.first[:text]

      expect(text).to include("Documentation index not found")
      expect(text).to include("reinstall rails-ai-context")
    end

    # Reinstalling cannot help a process that still points at the removed folder.
    it "says to reconnect when a cleanup removed this copy's files under it" do
      described_class.instance_variable_set(:@docs_index, nil)
      allow(File).to receive(:exist?).with(described_class::INDEX_PATH).and_return(false)
      allow(RailsAiContext).to receive(:files_gone?).and_return(true)
      allow(RailsAiContext).to receive(:stdio_open).and_return(true)

      result = described_class.call(query: "active record")
      text = result.content.first[:text]

      expect(text).to include("rails-ai-context #{RailsAiContext::VERSION}'s files at", "are gone", "/mcp, then Reconnect")
      expect(text).not_to include("reinstall")
      expect(result.error?).to be(true)
    end

    it "handles malformed JSON index gracefully" do
      described_class.instance_variable_set(:@docs_index, nil)
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return("not valid json{{{")

      result = described_class.call(query: "active record")
      text = result.content.first[:text]

      expect(text).to include("Failed to parse documentation index")
    end

    context "with fetch: true" do
      let(:root) { Pathname.new(Dir.mktmpdir) }
      let(:cache_file) { root.join("tmp", "rails-ai-context", "docs", "active_record_basics_8-0-stable.md") }
      let(:body) { (+"# Active Record Basics\n\nFull guide content here \u2014 caf\u00e9...").force_encoding(Encoding::BINARY) }
      let(:http) { instance_double(Net::HTTP) }

      before do
        allow(described_class).to receive(:rails_app).and_return(double(root: root))
        allow(described_class).to receive(:detect_rails_branch).and_return("8-0-stable")

        response = instance_double(Net::HTTPSuccess, body: body, code: "200")
        allow(response).to receive(:is_a?).with(Net::HTTPSuccess).and_return(true)
        allow(Net::HTTP).to receive(:new).and_return(http)
        allow(http).to receive(:use_ssl=)
        allow(http).to receive(:open_timeout=)
        allow(http).to receive(:read_timeout=)
        allow(http).to receive(:request).and_return(response)
      end

      after { FileUtils.rm_rf(root) }

      it "fetches and returns full content" do
        result = described_class.call(query: "active record basics", fetch: true)
        text = result.content.first[:text]

        expect(text).to include("(fetched)")
        expect(text).to include("Active Record Basics")
        expect(text).to include("Full guide content here")
      end

      # Rails sets default_internal to UTF-8, which makes a text-mode write
      # transcode the binary body.
      it "caches a non-ASCII body whole when the default internal encoding is UTF-8" do
        previous = Encoding.default_internal
        silence_warnings { Encoding.default_internal = Encoding::UTF_8 }
        text = described_class.call(query: "active record basics", fetch: true).content.first[:text]

        expect(text).not_to include("fetch failed")
        expect(text).to include("caf\u00e9")
        expect(File.binread(cache_file)).to eq(body)
      ensure
        silence_warnings { Encoding.default_internal = previous }
      end

      it "fetches again over an empty cache file" do
        FileUtils.mkdir_p(cache_file.dirname)
        File.write(cache_file, "")

        text = described_class.call(query: "active record basics", fetch: true).content.first[:text]

        expect(text).to include("Full guide content here")
        expect(File.size(cache_file)).to eq(body.bytesize)
      end

      it "returns the fetched doc when the stale cache file is read-only, and leaves the file" do
        FileUtils.mkdir_p(cache_file.dirname)
        File.write(cache_file, "old")
        File.utime(Time.now - 90_000, Time.now - 90_000, cache_file)
        File.chmod(0o444, cache_file)

        text = described_class.call(query: "active record basics", fetch: true).content.first[:text]

        expect(text).to include("Full guide content here")
        expect(text).not_to include("fetch failed")
        expect(File.read(cache_file)).to eq("old")
      end

      it "returns the fetched doc when tmp is a symlink out of the app, and names no path outside it" do
        outside = Dir.mktmpdir
        File.symlink(outside, root.join("tmp"))

        text = described_class.call(query: "active record basics", fetch: true).content.first[:text]

        expect(text).to include("Full guide content here")
        expect(text).not_to include("fetch failed")
        expect(text).not_to include(outside)
        expect(text).not_to include(File.realpath(outside))
        expect(text).not_to include(root.to_s)
      ensure
        FileUtils.rm_rf(outside) if outside
      end

      it "makes no folder at the target when tmp is a symlink out of the app" do
        outside = Dir.mktmpdir
        File.symlink(outside, root.join("tmp"))

        described_class.call(query: "active record basics", fetch: true)

        expect(Dir.children(outside)).to be_empty
      ensure
        FileUtils.rm_rf(outside) if outside
      end
    end

    context "with fetch: true and network failure" do
      let(:root) { Pathname.new(Dir.mktmpdir) }

      after { FileUtils.rm_rf(root) }

      before do
        allow(described_class).to receive(:rails_app).and_return(double(root: root))
        allow(Net::HTTP).to receive(:new).and_raise(SocketError.new("getaddrinfo: Name or service not known"))
      end

      it "degrades to summary with error message" do
        result = described_class.call(query: "active record basics", fetch: true)
        text = result.content.first[:text]

        expect(text).to include("Active Record Basics")
        expect(text).to include("fetch failed")
        expect(text).to include("Name or service not known")
      end
    end

    # The mock index has only three Active Record topics, so these two need
    # more matches than either bound to see it.
    def stub_widget_guides(count)
      topics = (1..count).map do |i|
        { "id" => format("guide_%02d", i), "title" => format("Guide %02d", i), "summary" => "", "source" => "rails", "keywords" => %w[widgets] }
      end
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return(JSON.generate("topics" => topics))
    end

    it "defaults negative limit to 5" do
      stub_widget_guides(24)
      text = described_class.call(query: "widgets", limit: -3).content.first[:text]

      expect(text).to include("Found 5 results")
      expect(text.scan(/^## \d+\. Guide/).size).to eq(5)
    end

    it "caps limit at 20" do
      stub_widget_guides(24)
      text = described_class.call(query: "widgets", limit: 100).content.first[:text]

      expect(text).to include("Found 20 results")
      expect(text.scan(/^## \d+\. Guide/).size).to eq(20)
    end

    it "resolves {branch} in URLs with detected Rails version" do
      result = described_class.call(query: "routing")
      text = result.content.first[:text]

      expect(text).to include("8-0-stable")
      expect(text).not_to include("{branch}")
    end

    it "scores title matches higher than keyword matches" do
      # The keyword-only topic comes first, so it wins every tie.
      topics = [
        { "id" => "hooks", "title" => "Model Hooks", "summary" => "", "source" => "rails", "keywords" => %w[callbacks] },
        { "id" => "callbacks", "title" => "Callbacks Guide", "summary" => "", "source" => "rails", "keywords" => [] }
      ]
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return(JSON.generate("topics" => topics))

      text = described_class.call(query: "callbacks", limit: 1).content.first[:text]

      expect(text).to include("Callbacks Guide")
      expect(text).not_to include("Model Hooks")
    end

    it "keeps index order among topics with the same score" do
      topics = (1..24).map do |i|
        { "id" => format("guide_%02d", i), "title" => format("Guide %02d", i), "summary" => i.even? ? "About widgets." : "",
          "source" => "rails", "keywords" => %w[widgets] }
      end
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return(JSON.generate("topics" => topics))

      text = described_class.call(query: "widgets", limit: 20).content.first[:text]
      evens = (2..24).step(2).map { |i| format("Guide %02d", i) }
      odds = (1..23).step(2).map { |i| format("Guide %02d", i) }
      expect(text.scan(/Guide \d\d/).uniq).to eq((evens + odds).first(20))
    end

    it "links every topic in the bundled index to a page of its own" do
      topics = JSON.parse(File.read(described_class::INDEX_PATH))
      urls = topics.map { |topic| described_class.send(:url_for, topic, "main") }

      expect(urls).to all(be_a(String))
      expect(urls.tally.select { |_, n| n > 1 }.keys).to eq([])
      expect(urls.grep(/hotwire-native-site/).size).to eq(topics.count { |t| t["source"] == "hotwire_native" })
    end

    it "retries after transient index load failure" do
      # First call: simulate a parse error
      described_class.instance_variable_set(:@docs_index, nil)
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return("invalid json{{{")

      result1 = described_class.call(query: "active record")
      expect(result1.content.first[:text]).to include("Failed to parse")

      # Second call: fix the index - should retry since error wasn't memoized
      allow(RailsAiContext::SafeFile).to receive(:read).with(described_class::INDEX_PATH).and_return(mock_index_json)

      result2 = described_class.call(query: "active record")
      expect(result2.content.first[:text]).to include("Active Record Basics")
    end
  end
end

RSpec.describe RailsAiContext::Tools::SearchDocs, "against the bundled index" do
  before { described_class.instance_variable_set(:@docs_index, nil) }

  def top_title(query, **opts)
    described_class.call(query: query, limit: 1, **opts).content.first[:text][/^## 1\. (.+) \[/, 1]
  end

  it "finds the current guides by their subject" do
    expect(top_title("upgrading")).to eq("Upgrading Ruby on Rails")
    expect(top_title("engines")).to eq("Getting Started with Engines")
    expect(top_title("autoloading zeitwerk")).to eq("Autoloading and Reloading Constants")
    expect(top_title("error reporting")).to eq("Error Reporting in Rails Applications")
    expect(top_title("generators")).to eq("Rails Generators & Templates")
    expect(top_title("core extensions")).to eq("Active Support Core Extensions")
  end

  it "links a guide newer than the app's Rails to main and says so" do
    allow(described_class).to receive(:detect_rails_branch).and_return("7-0-stable")
    text = described_class.call(query: "wishlists", limit: 1).content.first[:text]

    expect(text).to include("rails/rails/main/guides/source/wishlists.md")
    expect(text).to include("added in Rails 8.1, newer than this app's 7.0")
    expect(text).not_to include("7-0-stable")
  end

  it "keeps the app's stable branch for a guide its Rails already has" do
    allow(described_class).to receive(:detect_rails_branch).and_return("8-1-stable")
    text = described_class.call(query: "wishlists", limit: 1).content.first[:text]

    expect(text).to include("rails/rails/8-1-stable/guides/source/wishlists.md")
    expect(text).not_to include("newer than")
  end

  it "does not offer an api source the index has no entries for" do
    text = described_class.call(query: "has_many", source: "api").content.first[:text]

    expect(text).to include("Invalid source: 'api'")
    expect(described_class.input_schema.to_h.dig(:properties, :source, :enum)).not_to include("api")
  end
end
