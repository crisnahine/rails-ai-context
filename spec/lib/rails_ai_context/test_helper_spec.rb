# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe RailsAiContext::TestHelper do
  include described_class

  describe "#execute_tool" do
    it "executes a tool by full MCP name" do
      response = execute_tool("rails_get_schema", detail: "summary")
      expect(response).to be_a(MCP::Tool::Response)
    end

    it "executes a tool by short name" do
      response = execute_tool("schema", detail: "summary")
      expect(response).to be_a(MCP::Tool::Response)
    end

    it "executes a tool by class" do
      response = execute_tool(RailsAiContext::Tools::GetSchema, detail: "summary")
      expect(response).to be_a(MCP::Tool::Response)
    end

    it "raises ArgumentError for unknown tool name" do
      expect { execute_tool("nonexistent_tool") }.to raise_error(ArgumentError, /not found/)
    end

    it "raises with the tool's error text when the tool returns an error" do
      broken = Class.new(MCP::Tool) do
        tool_name "rails_broken"
        def self.call(**) = MCP::Tool::Response.new([ { type: "text", text: "boom: undefined method" } ], error: true)
      end

      expect { execute_tool(broken) }.to raise_error(/rails_broken.*boom: undefined method/m)
    end
  end

  # docs/CUSTOM_TOOLS.md: a custom tool replaces a built-in when skip_tools lists the built-in.
  describe "the tool a name finds" do
    let(:replacement) do
      Class.new(MCP::Tool) do
        tool_name "rails_security_scan"
        def self.call(**) = MCP::Tool::Response.new([ { type: "text", text: "the app's own scan" } ])
      end
    end

    it "runs the custom tool the server serves in place of a skipped built-in" do
      allow(RailsAiContext.configuration).to receive_messages(custom_tools: [ replacement ], skip_tools: %w[rails_security_scan])

      expect(extract_response_text(execute_tool("security_scan"))).to eq("the app's own scan")
      expect(RailsAiContext::Server.served_tool("rails_security_scan")).to be(replacement)
    end

    it "finds no built-in that skip_tools turns off" do
      allow(RailsAiContext.configuration).to receive(:skip_tools).and_return(%w[rails_security_scan])

      expect { assert_tool_findable("rails_security_scan") }.to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end
  end

  describe "#execute_tool_with_error" do
    it "returns the response even for error cases" do
      response = execute_tool_with_error("rails_query", sql: "DROP TABLE users")
      expect(response).to be_a(MCP::Tool::Response)
      expect(response.error?).to be(true)
    end

    it "raises when the call succeeds" do
      expect { execute_tool_with_error("rails_get_schema", detail: "summary") }
        .to raise_error(/rails_get_schema.*error/)
    end
  end

  describe "#assert_tool_findable" do
    it "passes for a registered tool" do
      assert_tool_findable("rails_get_schema")
    end

    it "passes for a tool class" do
      assert_tool_findable(RailsAiContext::Tools::GetSchema)
    end

    it "fails for a tool class the server does not serve" do
      unlisted = Class.new(MCP::Tool) { tool_name "rails_unlisted_widgets" }

      expect { assert_tool_findable(unlisted) }.to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end

    it "passes for a custom tool class the app lists" do
      listed = Class.new(MCP::Tool) { tool_name "rails_listed_widgets" }
      allow(RailsAiContext.configuration).to receive(:custom_tools).and_return([ listed ])

      assert_tool_findable(listed)
    end

    it "passes with short name resolution" do
      assert_tool_findable("schema")
    end

    it "fails for an unregistered tool" do
      expect { assert_tool_findable("nonexistent_tool") }.to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end
  end

  describe "#assert_tool_response_includes" do
    it "passes when text is present in response" do
      response = execute_tool("rails_get_conventions")
      assert_tool_response_includes(response, "Convention")
    end
  end

  describe "#assert_tool_response_excludes" do
    it "passes when text is absent from response" do
      response = execute_tool("rails_get_schema", detail: "summary")
      assert_tool_response_excludes(response, "XYZZY_NONEXISTENT_TABLE")
    end
  end

  describe "#extract_response_text" do
    it "extracts text content from a response" do
      response = execute_tool("rails_get_conventions")
      text = extract_response_text(response)
      expect(text).to be_a(String)
      expect(text).not_to be_empty
    end
  end

  # The helper is often the only file a test suite requires from this gem,
  # and a custom tool's class body names MCP::Tool before anything runs.
  it "loads the MCP SDK on its own" do
    lib = File.expand_path("../../../lib", __dir__)
    # An argument list, not a shell string: cmd.exe reads no POSIX quoting,
    # and a path with a space in it is one argument either way.
    out, = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", 'require "rails_ai_context/test_helper"; print defined?(MCP::Tool).inspect')

    expect(out).to eq('"constant"')
  end

  # Minitest::Spec defines expect too, so a describe/it test must still reach Minitest's assert.
  it "asserts through Minitest in a Minitest spec" do
    lib = File.expand_path("../../../lib", __dir__)
    script = <<~RUBY
      require "minitest/autorun"
      require "rails_ai_context/test_helper"
      describe "tool" do
        include RailsAiContext::TestHelper
        let(:response) { MCP::Tool::Response.new([ { type: "text", text: "users" } ]) }
        it("passes") { assert_tool_response_includes(response, "users") }
        it("fails") { assert_tool_response_includes(response, "posts") }
      end
    RUBY
    out, = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", script)

    expect(out).to include("2 runs, 2 assertions, 1 failures, 0 errors")
    expect(out).to include('Expected tool response to include "posts"')
  end
end
