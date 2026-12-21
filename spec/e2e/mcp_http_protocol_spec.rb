# frozen_string_literal: true

require_relative "e2e_helper"

# MCP HTTP protocol round-trip test. Starts the gem's standalone HTTP
# server (`rails-ai-context serve --transport http`) in the test app on a
# free local port and sends JSON-RPC POST requests to /mcp over HTTP. The
# endpoint mounted inside a running Rails app is engine_mount_spec.rb's job.
#
# This verifies the HTTP transport path - distinct from stdio. Many
# deployed MCP clients (especially team/shared contexts) use HTTP rather
# than spawning one stdio server per consumer.
RSpec.describe "E2E: MCP HTTP protocol", type: :e2e do
  before(:all) do
    @builder = E2E.shared_app(install_path: :in_gemfile)
    @http = E2E::HttpServerHarness.new(@builder).start!
    @init_response = @http.jsonrpc("initialize", {
      protocolVersion: "2024-11-05",
      capabilities: {},
      clientInfo: { name: "e2e-harness", version: "0.0.0" }
    })
  end

  after(:all) do
    @http&.stop!
  end

  it "initialize returns server capabilities over HTTP" do
    expect(@init_response["result"]).to be_a(Hash)
    expect(@init_response["result"]["capabilities"]).to have_key("tools")
  end

  it "tools/list returns the full tool registry over HTTP" do
    response = @http.jsonrpc("tools/list")
    tools = response.dig("result", "tools")
    expect(tools).to be_a(Array)
    expect(tools.size).to eq(RailsAiContext::Server.builtin_tools.size)
  end

  it "tools/call works over HTTP for rails_get_schema" do
    response = @http.jsonrpc("tools/call", { name: "rails_get_schema", arguments: {} })
    content = response.dig("result", "content")
    expect(content).to be_a(Array)
    expect(content.first["text"]).to match(/posts|Post/)
  end

  # The same sweep the stdio spec does, over the other transport. A tool
  # that answers on stdio and not here would ship unnoticed, and this is
  # the transport shared/team deployments actually use.
  it "answers every registered tool over HTTP" do
    failures = []

    RailsAiContext::Server.builtin_tools.each do |tool_class|
      name = tool_class.tool_name
      response = @http.jsonrpc("tools/call", { name: name, arguments: {} })

      if response["error"]
        failures << "#{name}: JSON-RPC error #{response['error'].inspect}"
        next
      end

      content = response.dig("result", "content")
      text = content.is_a?(Array) ? content.first&.dig("text") : nil

      if text.nil? || text.strip.empty?
        failures << "#{name}: no text content (#{response.inspect[0, 160]})"
        next
      end

      failures << "#{name}: #{text.lines.first.strip}" if text.start_with?("Tool #{name} failed:")
    end

    expect(failures).to be_empty,
      "#{failures.size} of #{RailsAiContext::Server.builtin_tools.size} tools failed over HTTP:\n#{failures.join("\n")}"
  end
end
