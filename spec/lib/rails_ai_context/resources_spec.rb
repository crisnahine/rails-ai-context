# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Resources do
  describe "STATIC_RESOURCES" do
    it "is a frozen hash" do
      expect(described_class::STATIC_RESOURCES).to be_frozen
      expect(described_class::STATIC_RESOURCES).to be_a(Hash)
    end

    it "contains known resource URIs" do
      uris = described_class::STATIC_RESOURCES.keys
      expect(uris).to include("rails://schema")
      expect(uris).to include("rails://routes")
      expect(uris).to include("rails://conventions")
      expect(uris).to include("rails://gems")
      expect(uris).to include("rails://controllers")
    end

    # Views hold ERB, HAML, jbuilder and more, and a template carries a type
    # only when every resource it matches shares it.
    it "gives the view template no single type" do
      expect(described_class::VIEW_TEMPLATE.to_h).not_to have_key(:mimeType)
    end

    it "defines name, description, mime_type, and key for each resource" do
      described_class::STATIC_RESOURCES.each do |uri, meta|
        expect(meta).to have_key(:name), "#{uri} missing :name"
        expect(meta).to have_key(:description), "#{uri} missing :description"
        expect(meta).to have_key(:mime_type), "#{uri} missing :mime_type"
        expect(meta).to have_key(:key), "#{uri} missing :key"
        expect(meta[:mime_type]).to eq("application/json")
      end
    end
  end

  describe "MODEL_TEMPLATE" do
    it "is an MCP::ResourceTemplate" do
      expect(described_class::MODEL_TEMPLATE).to be_a(MCP::ResourceTemplate)
    end

    it "is frozen" do
      expect(described_class::MODEL_TEMPLATE).to be_frozen
    end

    it "has a URI template for models" do
      expect(described_class::MODEL_TEMPLATE.uri_template).to eq("rails-ai-context://models/{name}")
    end
  end

  describe ".static_resources" do
    it "returns an array of MCP::Resource objects" do
      resources = described_class.static_resources
      expect(resources).to be_an(Array)
      resources.each do |resource|
        expect(resource).to be_a(MCP::Resource)
      end
    end

    it "returns one resource per STATIC_RESOURCES entry" do
      expect(described_class.static_resources.size).to eq(described_class::STATIC_RESOURCES.size)
    end
  end

  describe "CONTROLLER_TEMPLATE" do
    it "is a frozen MCP::ResourceTemplate" do
      expect(described_class::CONTROLLER_TEMPLATE).to be_a(MCP::ResourceTemplate)
      expect(described_class::CONTROLLER_TEMPLATE).to be_frozen
    end

    it "has a URI template for controllers" do
      expect(described_class::CONTROLLER_TEMPLATE.uri_template).to eq("rails-ai-context://controllers/{name}")
    end
  end

  describe "CONTROLLER_ACTION_TEMPLATE" do
    it "has a URI template for controller actions" do
      expect(described_class::CONTROLLER_ACTION_TEMPLATE.uri_template).to eq("rails-ai-context://controllers/{name}/{action}")
    end
  end

  describe "VIEW_TEMPLATE" do
    it "has a URI template for views" do
      expect(described_class::VIEW_TEMPLATE.uri_template).to eq("rails-ai-context://views/{path}")
    end
  end

  describe "ROUTES_TEMPLATE" do
    it "has a URI template for routes with controller variable" do
      expect(described_class::ROUTES_TEMPLATE.uri_template).to eq("rails-ai-context://routes/{controller}")
    end
  end

  describe ".resource_templates" do
    it "returns 5 templates" do
      templates = described_class.resource_templates
      expect(templates.size).to eq(5)
      expect(templates).to include(described_class::MODEL_TEMPLATE)
      expect(templates).to include(described_class::CONTROLLER_TEMPLATE)
      expect(templates).to include(described_class::VIEW_TEMPLATE)
      expect(templates).to include(described_class::ROUTES_TEMPLATE)
    end
  end

  describe ".register" do
    let(:mock_server) do
      instance_double("MCP::Server").tap do |s|
        allow(s).to receive(:resources=)
        allow(s).to receive(:resources_read_handler)
      end
    end

    it "sets resources on the server" do
      described_class.register(mock_server)
      expect(mock_server).to have_received(:resources=).with(an_instance_of(Array))
    end

    it "registers a resources_read_handler" do
      described_class.register(mock_server)
      expect(mock_server).to have_received(:resources_read_handler)
    end
  end

  describe "handle_read (via register)" do
    let(:fake_context) do
      {
        schema: { tables: [ "users" ] },
        routes: { total: 10 },
        models: { "User" => { columns: [ "id", "name" ] } }
      }
    end

    before do
      allow(RailsAiContext).to receive(:introspect).and_return(fake_context)
    end

    # We test handle_read indirectly by capturing the block passed to resources_read_handler
    let(:read_handler) do
      captured_block = nil
      mock_server = instance_double("MCP::Server")
      allow(mock_server).to receive(:resources=)
      allow(mock_server).to receive(:resources_read_handler) { |&block| captured_block = block }
      described_class.register(mock_server)
      captured_block
    end

    # The gem loads its files lazily, and a LoadError gets past the SDK's rescue to the binary, which exits.
    it "answers a read that cannot load one of the gem's files with an error that keeps the server up" do
      allow(described_class).to receive(:handle_read).and_raise(LoadError, "cannot load such file -- x")
      allow(RailsAiContext).to receive(:files_gone?).and_return(true)

      error = nil
      expect { read_handler.call(uri: "rails://schema") }.to raise_error(MCP::Server::RequestHandlerError) { |raised| error = raised }
        .and output(/are gone/).to_stderr
      expect(error.message).to eq(RailsAiContext.files_gone_message)
    end

    it "returns JSON content for a static resource URI" do
      result = read_handler.call(uri: "rails://schema")
      expect(result).to be_an(Array)
      expect(result.first[:uri]).to eq("rails://schema")
      expect(result.first[:mimeType]).to eq("application/json")
      parsed = JSON.parse(result.first[:text])
      expect(parsed).to eq({ "tables" => [ "users" ] })
    end

    it "reads the shared context the tools read, introspecting once for many reads" do
      expect(RailsAiContext).to receive(:introspect).once.and_return(fake_context)
      read_handler.call(uri: "rails://schema")
      read_handler.call(uri: "rails://routes")
      read_handler.call(uri: "rails-ai-context://models/User")
      RailsAiContext::Tools::BaseTool.cached_context
    end

    it "returns model data for a model URI" do
      result = read_handler.call(uri: "rails://models/User")
      expect(result).to be_an(Array)
      expect(result.first[:uri]).to eq("rails://models/User")
      parsed = JSON.parse(result.first[:text])
      expect(parsed["columns"]).to eq([ "id", "name" ])
    end

    it "resolves a lower-case model name under the legacy scheme" do
      result = read_handler.call(uri: "rails://models/user")
      expect(result.first[:uri]).to eq("rails://models/user")
      parsed = JSON.parse(result.first[:text])
      expect(parsed["columns"]).to eq([ "id", "name" ])
    end

    # It succeeded with an `{"error": ...}` body, which a client cannot tell
    # from data. The read fails with the reason and the names there are.
    it "fails the read for an unknown model with the reason and the models there are" do
      expect { read_handler.call(uri: "rails://models/NonExistent") }
        .to raise_error(MCP::Server::RequestHandlerError, "Model 'NonExistent' not found") { |error|
          expect(error.error_code).to eq(-32602)
          expect(error.error_data).to eq(uri: "rails://models/NonExistent", available: [ "User" ])
        }
    end

    # "Resource not found" named only the guess; the read now names what a
    # client can read instead, as a model or view read does.
    it "fails the read for a completely unknown URI with the resources and templates there are" do
      # An SDK whose handler errors carry data (mcp 0.13 included) gets the
      # list; only one without falls back to the plain error.
      if MCP::Server::RequestHandlerError.instance_method(:initialize).parameters.any? { |_, name| name == :error_data }
        expect { read_handler.call(uri: "rails://unknown_resource") }
          .to raise_error(MCP::Server::RequestHandlerError, "Resource not found: rails://unknown_resource") { |error|
            expect(error.error_code).to eq(-32602)
            expect(error.error_data[:uri]).to eq("rails://unknown_resource")
            expect(error.error_data[:available]).to include("rails://schema", "rails-ai-context://models/{name}")
          }
      else
        expect { read_handler.call(uri: "rails://unknown_resource") }
          .to raise_error(RailsAiContext::Error, /Resource not found/)
      end
    end

    # The URI came back whole, in the message and again in the data.
    it "echoes a 100 KB URI shortened when the read fails" do
      skip "needs the SDK's ResourceNotFoundError" unless defined?(MCP::Server::ResourceNotFoundError)

      uri = "rails-ai-context://views/../#{"a" * 100_000}"
      shortened = "#{uri[0, 80]}... (#{uri.length} characters)"
      expect { read_handler.call(uri: uri) }
        .to raise_error(MCP::Server::ResourceNotFoundError, "Resource not found: #{shortened}") { |error|
          expect(error.error_data).to eq(uri: shortened)
        }
      expect { read_handler.call(uri: "rails://models/#{"a" * 100_000}") }
        .to raise_error(MCP::Server::RequestHandlerError, "Model '#{"a" * 80}... (100000 characters)' not found")
    end

    it "delegates rails-ai-context:// URIs to VFS" do
      vfs_result = [ { uri: "rails-ai-context://models/User", mimeType: "application/json", text: '{"ok":true}' } ]
      allow(RailsAiContext::VFS).to receive(:resolve).and_return(vfs_result)

      result = read_handler.call(uri: "rails-ai-context://models/User")
      expect(result).to eq(vfs_result)
      expect(RailsAiContext::VFS).to have_received(:resolve).with("rails-ai-context://models/User")
    end

    # The :standard preset leaves out :engines, and the read answered `{}`,
    # which an agent takes for an app with no mounted engines.
    it "fails the read of a static resource whose introspector is off, naming the remedy" do
      skip "needs handler errors that carry data" unless described_class.send(:handler_error_data?)

      expect { read_handler.call(uri: "rails://engines") }
        .to raise_error(MCP::Server::RequestHandlerError, "Mounted Apps not available. Add :engines to introspectors.") { |error|
          expect(error.error_code).to eq(-32602)
          expect(error.error_data[:available]).to include("rails://schema")
          expect(error.error_data[:available]).not_to include("rails://engines")
        }
    end

    it "truncates payloads beyond max_tool_response_chars" do
      # Below the compact size of the fixture, so the reducer runs rather than
      # the payload simply fitting once its indentation is dropped.
      allow(RailsAiContext.configuration).to receive(:max_tool_response_chars).and_return(10)

      result = read_handler.call(uri: "rails://schema")
      text = result.first[:text]
      expect(text.length).to be <= 150
      expect(text).to include("truncated")
      # A cap this low leaves room for the marker and nothing else, but the
      # body still has to parse under the application/json label it carries.
      expect(result.first[:mimeType]).to eq("application/json")
      expect { JSON.parse(text) }.not_to raise_error
    end

    it "keeps a truncated model payload parseable" do
      allow(RailsAiContext.configuration).to receive(:max_tool_response_chars).and_return(10)

      result = read_handler.call(uri: "rails://models/User")
      expect(result.first[:mimeType]).to eq("application/json")
      expect { JSON.parse(result.first[:text]) }.not_to raise_error
    end

    it "leaves payloads under the cap untouched" do
      allow(RailsAiContext.configuration).to receive(:max_tool_response_chars).and_return(200_000)

      result = read_handler.call(uri: "rails://schema")
      expect(result.first[:mimeType]).to eq("application/json")
      expect(result.first[:text]).not_to include("truncated")
      expect(JSON.parse(result.first[:text])).to eq({ "tables" => [ "users" ] })
    end
  end
end
