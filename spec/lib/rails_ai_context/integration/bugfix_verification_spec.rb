# frozen_string_literal: true

require "spec_helper"
require "open3"

# Tests that verify the bugfixes exercise real code paths.
# Bug 1 tests run everywhere. Bug 2 ripgrep tests run against
# the local codebase to prove --max-count is per-file, not total.
# Bug 3 (a Proc queue_name) is covered in job_introspector_spec.rb.
RSpec.describe "Bugfix verification" do
  # Bug 1: BaseTool.cached_context was thread-unsafe and each tool subclass
  # cached independently (class instance vars go on the subclass).
  # Fix: SHARED_CACHE constant with Mutex, shared across all subclasses.
  describe "Bug 1: Thread-safe shared cache across all tool subclasses" do
    before { RailsAiContext::Tools::BaseTool.reset_cache! }
    after  { RailsAiContext::Tools::BaseTool.reset_cache! }

    it "shares a single SHARED_CACHE across all tool subclasses" do
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE

      # Every built-in tool should resolve the same SHARED_CACHE constant
      RailsAiContext::Server.builtin_tools.each do |tool_class|
        expect(tool_class::SHARED_CACHE).to be(cache),
          "#{tool_class.name} has a different SHARED_CACHE object - cache is not shared!"
      end
    end

    it "protects concurrent access with a Mutex" do
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
      expect(cache[:mutex]).to be_a(Mutex)
    end

    it "survives concurrent reset_cache! calls without errors" do
      threads = 20.times.map do
        Thread.new do
          50.times { RailsAiContext::Tools::BaseTool.reset_cache! }
        end
      end

      expect { threads.each(&:join) }.not_to raise_error
    end

    it "reset_all_caches! clears the shared cache once (not per-tool)" do
      cache = RailsAiContext::Tools::BaseTool::SHARED_CACHE
      cache[:context] = { test: true }
      cache[:timestamp] = 123.0
      cache[:fingerprint] = "abc123"

      RailsAiContext::Tools::BaseTool.reset_all_caches!

      expect(cache[:context]).to be_nil
      expect(cache[:timestamp]).to be_nil
      expect(cache[:fingerprint]).to be_nil
    end
  end

  # Bug 2: SearchCode used `rg --max-count N` which limits matches PER FILE,
  # not total. A search across many files could return hundreds of results
  # when the user asked for 5. The Ruby fallback correctly capped total results.
  # Fix: Added .first(max_results) after parse_rg_output.
  describe "Bug 2: ripgrep --max-count is per-file - results must be capped" do
    before do
      skip "ripgrep not installed" unless RailsAiContext::Executable.on_path?("rg")
    end

    let(:search_root) { File.expand_path("../../../..", __dir__) }

    it "demonstrates --max-count returns more than N total results across files" do
      output, _status = Open3.capture2(
        "rg", "--no-heading", "--line-number", "--max-count", "3",
        "def ", File.join(search_root, "lib/"),
        err: File::NULL
      )

      raw_line_count = output.lines.count { |l| l.match?(/^.+?:\d+:/) }
      expect(raw_line_count).to be > 3,
        "Expected ripgrep --max-count 3 to return >3 total results across files, " \
        "got #{raw_line_count}. This proves --max-count is per-file, not total."
    end

    it "caps SearchCode's ripgrep rows to max_results across files" do
      rows, = RailsAiContext::Tools::SearchCode.send(
        :search_with_ripgrep, "def ", File.join(search_root, "lib"), nil, 3, search_root
      )

      expect(rows.size).to eq(3)
    end
  end
end
