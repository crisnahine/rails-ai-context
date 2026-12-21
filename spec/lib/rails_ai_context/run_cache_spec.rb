# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::RunCache do
  it "answers a key once within a run" do
    calls = 0
    answers = described_class.around do
      Array.new(3) { described_class.fetch(:k) { calls += 1 } }
    end

    expect(answers).to eq([ 1, 1, 1 ])
    expect(calls).to eq(1)
  end

  it "asks every time outside a run, and forgets a run's answers when it ends" do
    calls = 0
    described_class.around { described_class.fetch(:k) { calls += 1 } }
    2.times { described_class.fetch(:k) { calls += 1 } }

    expect(calls).to eq(3)
    expect(described_class.active?).to be(false)
  end

  it "keeps a nil or false answer" do
    calls = 0
    described_class.around do
      2.times { described_class.fetch(:none) { calls += 1; nil } }
    end

    expect(calls).to eq(1)
  end

  it "shares the outer run's answers with a nested one, and ends with the outer one" do
    described_class.around do
      described_class.fetch(:k) { :outer }
      described_class.around { expect(described_class.fetch(:k) { :inner }).to eq(:outer) }
      expect(described_class.active?).to be(true)
    end

    expect(described_class.active?).to be(false)
  end

  it "ends the run when the block raises, and keeps no answer the block did not give" do
    expect { described_class.around { described_class.fetch(:k) { raise "boom" } } }.to raise_error("boom")
    expect(described_class.active?).to be(false)

    described_class.around do
      expect { described_class.fetch(:k) { raise "again" } }.to raise_error("again")
      expect(described_class.fetch(:k) { :then }).to eq(:then)
    end
  end

  # Two MCP requests on two threads each have their own run.
  it "keeps one thread's run from another" do
    seen = nil
    described_class.around do
      described_class.fetch(:k) { :mine }
      Thread.new { seen = [ described_class.active?, described_class.fetch(:k) { :theirs } ] }.join
    end

    expect(seen).to eq([ false, :theirs ])
  end

  it "opens a run against a static app with the app's inflections, and ends both" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "config", "initializers"))
      File.write(File.join(dir, "config", "initializers", "inflections.rb"),
                 "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.irregular \"hero\", \"heroes\" }\n")
      inside = described_class.around_app(RailsAiContext::StaticApp.new(dir)) { [ described_class.active?, "hero".pluralize ] }

      expect(inside).to eq([ true, "heroes" ])
      expect([ described_class.active?, "hero".pluralize ]).to eq([ false, "heros" ])
    end
  end

  it "keeps a kept value for the run, and hands it to the keeper a server sets past the run" do
    keeper = described_class.keeper
    calls = 0
    described_class.keeper = nil
    expect(described_class.around { Array.new(2) { described_class.kept(:k) { calls += 1 } } }).to eq([ 1, 1 ])
    expect(described_class.kept(:k) { calls += 1 }).to eq(2)

    kept = {}
    described_class.keeper = ->(key, &read) { kept.fetch(key) { kept[key] = read.call } }
    expect(Array.new(2) { described_class.around { described_class.kept(:k) { calls += 1 } } }).to eq([ 3, 3 ])
  ensure
    described_class.keeper = keeper
  end

  # A section that reads a value another section's run already cached reads the same partial answer.
  describe "a collector failure inside a cached block" do
    let(:failure) { { collector: "shared read", error: "boom" } }

    def shared_read
      described_class.fetch(:shared) { RailsAiContext.debug_fail(RuntimeError.new("boom"), [], label: "shared read") }
    end

    it "is recorded for each section that reads the value" do
      first, second = described_class.around do
        [ RailsAiContext.collecting_failures { shared_read }, RailsAiContext.collecting_failures { shared_read } ]
      end

      expect(first).to eq([ [], [ failure ] ])
      expect(second).to eq([ [], [ failure ] ])
    end

    it "is recorded for a section that reads a value first read outside any section" do
      _, failures = described_class.around do
        shared_read
        RailsAiContext.collecting_failures { shared_read }
      end

      expect(failures).to eq([ failure ])
    end

    it "is recorded for each section that reads a value kept per object" do
      object = Object.new
      read = -> { described_class.fetch_for(:per_object, object, :k) { RailsAiContext.debug_fail(RuntimeError.new("boom"), [], label: "shared read") } }
      results = described_class.around { Array.new(2) { RailsAiContext.collecting_failures { read.call } } }

      expect(results).to eq([ [ [], [ failure ] ], [ [], [ failure ] ] ])
    end

    it "is recorded again on every later run that reads a value the keeper kept" do
      keeper = described_class.keeper
      kept = {}
      reads = 0
      described_class.keeper = ->(key, &read) { kept.fetch(key) { kept[key] = read.call } }
      runs = Array.new(2) do
        described_class.around do
          RailsAiContext.collecting_failures do
            described_class.kept(:k) { reads += 1; RailsAiContext.debug_fail(RuntimeError.new("boom"), :value, label: "shared read") }
          end
        end
      end

      expect(reads).to eq(1)
      expect(runs).to eq([ [ :value, [ failure ] ], [ :value, [ failure ] ] ])
    ensure
      described_class.keeper = keeper
    end

    it "still reaches the section when the block raises after recording it" do
      _, failures = RailsAiContext.collecting_failures do
        described_class.around do
          described_class.fetch(:raising) do
            RailsAiContext.debug_fail(RuntimeError.new("boom"), [], label: "shared read")
            raise ArgumentError, "later"
          end
        rescue ArgumentError
          nil
        end
      end

      expect(failures).to eq([ failure ])
    end
  end
end
