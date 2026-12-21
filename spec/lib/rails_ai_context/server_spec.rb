# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Server do
  let(:app) { Rails.application }
  let(:server) { described_class.new(app, transport: :stdio) }

  describe "#initialize" do
    it "stores the app reference" do
      expect(server.app).to eq(app)
    end

    it "stores the transport type" do
      expect(server.transport_type).to eq(:stdio)
    end

    it "defaults to stdio transport" do
      s = described_class.new(app)
      expect(s.transport_type).to eq(:stdio)
    end

    it "accepts http transport" do
      s = described_class.new(app, transport: :http)
      expect(s.transport_type).to eq(:http)
    end
  end

  describe ".builtin_tools" do
    it "returns an array of tool classes" do
      expect(described_class.builtin_tools).to be_an(Array)
      expect(described_class.builtin_tools).not_to be_empty
    end

    it "contains only MCP::Tool subclasses" do
      described_class.builtin_tools.each do |tool|
        expect(tool).to be < MCP::Tool
      end
    end

    it "includes core tools like GetSchema and GetRoutes" do
      expect(described_class.builtin_tools).to include(RailsAiContext::Tools::GetSchema)
      expect(described_class.builtin_tools).to include(RailsAiContext::Tools::GetRoutes)
    end
  end

  describe "a custom_tools entry that does not resolve" do
    around do |example|
      saved = RailsAiContext.configuration.custom_tools
      RailsAiContext.configuration.custom_tools = [ "NoSuchApp::Tool" ]
      example.run
    ensure
      RailsAiContext.configuration.custom_tools = saved
    end

    def warnings
      printed = StringIO.new
      saved, $stderr = $stderr, printed
      yield
      printed.string.scan("Skipping custom_tool").size
    ensure
      $stderr = saved
    end

    it "is warned about once in a tool call, however many pointers and sections the answer builds" do
      expect(warnings { RailsAiContext::Tools::GetContext.call(model: "Post") }).to eq(1)
    end

    it "is warned about once by the server, and by no call it then answers" do
      server = nil
      expect(warnings { server = described_class.new(Rails.application).build }).to eq(1)

      call = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_get_context", arguments: { model: "Post" } } }
      expect(warnings { server.handle(call) }).to eq(0)
    end

    it "is warned about once by a CLI run" do
      expect(warnings { RailsAiContext::CLI::ToolRunner.new("context", { model: "Post" }).run }).to eq(1)
    end

    it "is resolved again in the same run once custom_tools changes" do
      custom = Class.new(MCP::Tool) { tool_name "my_app_tool" }

      RailsAiContext::RunCache.around do
        expect(described_class.resolve_custom_tools).to eq([])
        RailsAiContext.configuration.custom_tools = [ custom ]
        expect(described_class.resolve_custom_tools).to eq([ custom ])
      end
    end
  end

  # One tool by name, by the rule tools/list follows, loading no other class.
  describe ".served_tool" do
    let(:config) { RailsAiContext::Configuration.new }
    let(:custom) { double("MyApp::SchemaTool", tool_name: "rails_get_schema") }

    it "answers the built-in, and nil for a name nothing serves" do
      expect(described_class.served_tool("rails_get_schema", config)).to eq(RailsAiContext::Tools::GetSchema)
      expect(described_class.served_tool("rails_not_a_tool", config)).to be_nil
    end

    it "keeps the built-in over a custom tool of the same name, as tools/list does" do
      allow(described_class).to receive(:resolve_custom_tools).and_return([ custom ])

      expect(described_class.served_tool("rails_get_schema", config)).to eq(RailsAiContext::Tools::GetSchema)
    end

    # An initializer's `<<` reaches the list without the writer, so the symbol stays one.
    it "reads a symbol pushed onto skip_tools as the tool's name" do
      config.skip_tools << :rails_get_schema << :rails_get_gems

      expect(described_class.served_tool("rails_get_schema", config)).to be_nil
      expect(described_class.skipped?("rails_get_schema", config)).to be(true)
      expect(described_class.skipped_tools(config)).to include("rails_get_schema", "rails_get_gems")
      expect(RailsAiContext::Tools::GetConfig.sections_on(config).map(&:name)).not_to include("gems")
    end

    it "lets a custom tool replace rails_get_config named by a symbol pushed onto skip_tools" do
      config.skip_tools << :rails_get_config
      allow(described_class).to receive(:resolve_custom_tools).and_return([ double("MyApp::ConfigTool", tool_name: "rails_get_config") ])

      expect(described_class.skipped?("rails_get_config", config)).to be(true)
    end

    it "answers nil for a skipped built-in, and the custom tool that takes its name" do
      config.skip_tools = %w[rails_get_schema]
      expect(described_class.served_tool("rails_get_schema", config)).to be_nil

      allow(described_class).to receive(:resolve_custom_tools).and_return([ custom ])
      expect(described_class.served_tool("rails_get_schema", config)).to eq(custom)
    end

    context "with a BaseTool subclass the app defines outside Tools and leaves out of custom_tools" do
      let!(:app_tool) do
        Class.new(RailsAiContext::Tools::BaseTool) do
          tool_name "rails_get_deploy_status"
          description "The deploy the app runs"

          def self.call(server_context: nil)
            text_response("deployed")
          end
        end
      end

      after { app_tool.abstract! }

      it "answers it, as tools/list does" do
        expect(described_class.exposed_tools(config)).to include(app_tool)
        expect(described_class.served_tool("rails_get_deploy_status", config)).to eq(app_tool)
      end

      it "answers nil once skip_tools lists it" do
        config.skip_tools = %w[rails_get_deploy_status]

        expect(described_class.exposed_tools(config)).not_to include(app_tool)
        expect(described_class.served_tool("rails_get_deploy_status", config)).to be_nil
      end

      it "runs from the CLI by its full, medium and short name" do
        %w[rails_get_deploy_status get_deploy_status deploy_status].each do |typed|
          expect(RailsAiContext::CLI::ToolRunner.new(typed, []).run).to eq("deployed")
        end
      end
    end

    # The registry lists tools by name, and two of one name sort either way round.
    context "with a BaseTool subclass the app gives a built-in's name, and no skip_tools" do
      let!(:app_tool) do
        Class.new(RailsAiContext::Tools::BaseTool) do
          tool_name "rails_get_schema"
          description "The app's own schema tool"
        end
      end

      after { app_tool.abstract! }

      it "serves the built-in, as the warning says and as the CLI runs" do
        expect(described_class.exposed_tools(config)).to include(RailsAiContext::Tools::GetSchema)
        expect(described_class.exposed_tools(config)).not_to include(app_tool)
        expect(described_class.served_tool("rails_get_schema", config)).to eq(RailsAiContext::Tools::GetSchema)
      end
    end

    it "agrees with exposed_tools on every built-in" do
      config.skip_tools = %w[rails_query rails_get_view]
      exposed = described_class.exposed_tools(config)

      described_class.builtin_tools.each do |tool|
        expect(described_class.served_tool(tool.tool_name, config)).to eq(exposed.find { |t| t.tool_name == tool.tool_name })
      end
    end
  end

  describe ".announced_name" do
    it "is config.server_name by default" do
      expect(described_class.announced_name).to eq(RailsAiContext.configuration.server_name)
    end

    # A workspace's entries name each server after its app this way, and an
    # app pinned to an older gem ignores the variable instead of failing.
    it "is RAILS_AI_CONTEXT_SERVER_NAME when the process sets it" do
      stub_const("ENV", ENV.to_h.merge("RAILS_AI_CONTEXT_SERVER_NAME" => "shop-rails-ai-context"))

      expect(described_class.announced_name).to eq("shop-rails-ai-context")
      expect(server.build.name).to eq("shop-rails-ai-context")
    end

    it "leaves a name the app configured itself" do
      stub_const("ENV", ENV.to_h.merge("RAILS_AI_CONTEXT_SERVER_NAME" => "shop-rails-ai-context"))
      allow(RailsAiContext.configuration).to receive(:server_name).and_return("billing-ctx")

      expect(described_class.announced_name).to eq("billing-ctx")
    end

    it "ignores a blank RAILS_AI_CONTEXT_SERVER_NAME" do
      stub_const("ENV", ENV.to_h.merge("RAILS_AI_CONTEXT_SERVER_NAME" => " "))

      expect(described_class.announced_name).to eq(RailsAiContext.configuration.server_name)
    end
  end

  # "Answers follow edits" was false for an app that does not reload code:
  # an edited association went unseen until a restart.
  describe ".instructions" do
    it "says answers follow edits where the app reloads its code" do
      allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(true)

      expect(described_class.instructions).to end_with("Answers follow edits to the app's files.")
    end

    it "says what does not follow an edit where it cannot" do
      allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(false)

      expect(described_class.instructions).to end_with(
        "Answers follow edits to the app's files, except what reflection reads, such as associations: " \
        "RAILS_ENV=test does not reload code, so that stays as of boot, and every answer says when app code changed since."
      )
    end

    # Every path an answer gives is relative to this root, which the walk from the start folder found.
    it "names the app it serves and how to reach another" do
      expect(described_class.instructions).to include("Serving the Rails app at #{Rails.root}; file paths in answers are relative to it. " \
                                                      "For another app, run `rails-ai-context --app-path <dir> tool <name>`.")
    end

    it "is what a client is handed" do
      allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(false)

      expect(server.build.instructions).to eq(described_class.instructions)
    end
  end

  describe "#build" do
    it "returns an MCP::Server instance" do
      mcp_server = server.build
      expect(mcp_server).to be_a(MCP::Server)
    end

    it "passes instrumentation callback in configuration" do
      mcp_server = server.build
      expect(mcp_server.configuration.instrumentation_callback).to be_a(Proc)
    end

    it "sets instructions on the server" do
      mcp_server = server.build
      expect(mcp_server.instructions).to include("Ground truth engine")
    end

    describe "exception_reporter" do
      let(:reporter) { server.build.configuration.exception_reporter }

      it "logs routine request errors (e.g. unknown tool) as a single quiet line" do
        error = MCP::Server::RequestHandlerError.new(
          "Tool not found: bogus", {}, error_type: :invalid_params
        )
        expect($stderr).to receive(:puts).once.with(
          "[rails-ai-context] request error (invalid_params): Tool not found: bogus"
        )
        reporter.call(error, {})
      end

      def raised(error)
        raise error
      rescue => e
        e
      end

      def with_debug(value)
        previous = ENV["DEBUG"]
        value.nil? ? ENV.delete("DEBUG") : ENV["DEBUG"] = value
        yield
      ensure
        previous.nil? ? ENV.delete("DEBUG") : ENV["DEBUG"] = previous
      end

      # A stack trace on every bad call buried the one line that said what
      # failed; DEBUG is where every other backtrace this gem prints lives.
      it "names a genuine internal error in one line, pointing at DEBUG for the backtrace" do
        expect($stderr).to receive(:puts).once.with(
          "[rails-ai-context] unhandled exception: RuntimeError: boom (DEBUG=1 prints the backtrace)"
        )
        with_debug(nil) { reporter.call(raised(RuntimeError.new("boom\nsecond line")), {}) }
      end

      it "logs genuine internal errors with the backtrace under DEBUG" do
        expect($stderr).to receive(:puts).with(/unhandled exception: RuntimeError: boom/)
        expect($stderr).to receive(:puts).with(/^    /).at_least(:once)
        with_debug("1") { reporter.call(raised(RuntimeError.new("boom")), {}) }
      end

      it "logs a RequestHandlerError whose error_type is :internal_error as an internal error" do
        error = raised(MCP::Server::RequestHandlerError.new(
          "Internal error handling tools/call request", {}, error_type: :internal_error
        ))
        expect($stderr).to receive(:puts).once.with(/unhandled exception: MCP::Server::RequestHandlerError/)
        with_debug(nil) { reporter.call(error, {}) }
      end
    end

    it "registers 5 resource templates" do
      mcp_server = server.build
      templates = mcp_server.instance_variable_get(:@resource_templates)
      expect(templates.size).to eq(5)
    end

    it "uses configured server name" do
      RailsAiContext.configuration.server_name = "test-server"
      mcp_server = server.build
      expect(mcp_server.name).to eq("test-server")
    ensure
      RailsAiContext.configuration.server_name = "rails-ai-context"
    end

    context "with custom_tools" do
      let(:valid_tool) do
        Class.new(MCP::Tool) do
          tool_name "custom_valid_tool"
          description "A valid custom tool"
          def call
            MCP::Tool::Response.new([ { type: "text", text: "ok" } ])
          end
        end
      end

      it "includes valid custom tools" do
        RailsAiContext.configuration.custom_tools = [ valid_tool ]
        mcp_server = server.build
        expect(mcp_server.tools.values).to include(valid_tool)
      ensure
        RailsAiContext.configuration.custom_tools = []
      end

      it "checks the app's files once before each call, for a plain MCP::Tool and for a built-in" do
        plain = Class.new(MCP::Tool) do
          tool_name "custom_context_reader"
          description "Reads the shared context"
          def self.call(server_context: nil)
            MCP::Tool::Response.new([ { type: "text", text: "ok" } ])
          end
        end
        RailsAiContext.configuration.custom_tools = [ plain ]
        mcp_server = server.build
        allow(RailsAiContext::Tools::BaseTool).to receive(:refresh_if_files_changed!)
        call = ->(name) { mcp_server.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: {} } }) }

        expect(call.call("custom_context_reader").dig(:result, :content, 0, :text)).to eq("ok")
        expect(RailsAiContext::Tools::BaseTool).to have_received(:refresh_if_files_changed!).once

        call.call("rails_get_schema")
        expect(RailsAiContext::Tools::BaseTool).to have_received(:refresh_if_files_changed!).twice
      ensure
        RailsAiContext.configuration.custom_tools = []
      end

      it "rejects invalid custom tools with a warning" do
        RailsAiContext.configuration.custom_tools = [ "not_a_tool", 42, String ]
        expect($stderr).to receive(:puts).exactly(3).times
        server.build
      ensure
        RailsAiContext.configuration.custom_tools = []
      end

      # A BaseTool subclass enters the `inherited` registry that active_tools
      # reads, so naming one in custom_tools offered it to MCP::Server twice
      # and the SDK rejected the duplicate name - taking the whole server down
      # for any app that configured a custom tool.
      context "when the custom tool is a BaseTool subclass" do
        let(:registered_tool) do
          Class.new(RailsAiContext::Tools::BaseTool) do
            tool_name "rails_custom_registered_probe"
            description "A custom tool that also lives in the registry"

            def self.call(server_context: nil, **_params)
              text_response("ok")
            end
          end
        end

        after { registered_tool.abstract! }

        it "offers it to the MCP server exactly once" do
          RailsAiContext.configuration.custom_tools = [ registered_tool ]
          mcp_server = server.build
          matching = mcp_server.tools.values.select { |t| t.tool_name == "rails_custom_registered_probe" }
          expect(matching.size).to eq(1)
        ensure
          RailsAiContext.configuration.custom_tools = []
        end
      end
    end

    context "with skip_tools" do
      it "excludes tools matching skip_tools names" do
        schema_tool_name = RailsAiContext::Tools::GetSchema.tool_name
        RailsAiContext.configuration.skip_tools = [ schema_tool_name ]
        mcp_server = server.build
        expect(mcp_server.tools.values).not_to include(RailsAiContext::Tools::GetSchema)
      ensure
        RailsAiContext.configuration.skip_tools = []
      end

      it "excludes tools named with symbols" do
        RailsAiContext.configuration.skip_tools = [ RailsAiContext::Tools::GetSchema.tool_name.to_sym ]
        mcp_server = server.build
        expect(mcp_server.tools.values).not_to include(RailsAiContext::Tools::GetSchema)
      ensure
        RailsAiContext.configuration.skip_tools = []
      end

      it "includes all tools when skip_tools is empty" do
        RailsAiContext.configuration.skip_tools = []
        mcp_server = server.build
        described_class.builtin_tools.each do |tool|
          expect(mcp_server.tools.values).to include(tool)
        end
      end

      # The SDK answered "Tool not found", a protocol error most clients
      # never show the model, for a tool the gem has and the app turned off.
      it "answers a call naming a skipped tool with why it is off, as a tool error" do
        RailsAiContext.configuration.skip_tools = [ "rails_get_schema" ]
        response = server.build.handle(
          { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_get_schema", arguments: {} } }
        )

        expect(response[:result][:isError]).to be true
        expect(response[:result][:content].first[:text]).to start_with("rails_get_schema is turned off in this app: skip_tools lists it")
      ensure
        RailsAiContext.configuration.skip_tools = []
      end

      it "names the skipped tool and why the call failed to an instrumentation subscriber" do
        RailsAiContext.configuration.skip_tools = [ "rails_get_schema" ]
        payloads = []
        subscriber = ActiveSupport::Notifications.subscribe("rails_ai_context.tools.call") { |*, payload| payloads << payload }

        server.build.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_get_schema", arguments: {} } })

        expect(payloads).to contain_exactly(include(tool_name: "rails_get_schema", error: :tool_skipped))
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
        RailsAiContext.configuration.skip_tools = []
      end
    end

    it "answers rails_onboard at summary with the overview, and the retired quick with the valid levels" do
      call = ->(detail) { server.build.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_onboard", arguments: { detail: detail } } }) }

      summary = call.call("summary")[:result]
      expect(summary[:isError]).to be_falsey
      expect(summary[:content].first[:text]).not_to include("## ")

      # A newer SDK refuses the value as an error result, an older one as a JSON-RPC error.
      quick = call.call("quick")
      expect(quick.dig(:result, :isError)).to be(true) if quick[:result]
      expect(quick.dig(:result, :content, 0, :text) || quick.dig(:error, :data)).to match(/summary\W+standard\W+full/)
    end

    it "refuses a retired name whose arguments are no object as it refuses a served tool's" do
      mcp_server = server.build
      call = ->(name, arguments) { mcp_server.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: arguments } }) }

      [ [ 1 ], "x" ].each do |arguments|
        retired = nil
        expect { retired = call.call("rails_get_gems", arguments) }.not_to output(/unhandled exception/).to_stderr
        expect(retired).to eq(call.call("rails_get_config", arguments))
      end
    end

    [ SystemStackError, SecurityError ].each do |error|
      it "answers a #{error} in a tool as a tool error, and the next call as usual" do
        mcp_server = server.build
        call = -> { mcp_server.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_get_schema", arguments: {} } }) }
        allow(RailsAiContext::Tools::GetSchema).to receive(:cached_context).and_raise(error, "stack level too deep")

        failed = call.call[:result]
        expect(failed[:isError]).to be(true)
        expect(failed[:content].first[:text]).to start_with("Tool rails_get_schema failed: #{error}: stack level too deep")

        allow(RailsAiContext::Tools::GetSchema).to receive(:cached_context).and_call_original
        expect(call.call[:result][:isError]).to be_falsey
      end
    end

    # The gem loads its files lazily, and a LoadError gets past every
    # StandardError rescue up to the binary, which exits.
    describe "a tool call that cannot load one of the gem's files" do
      let(:mcp_server) { server.build }
      let(:call) { -> { mcp_server.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "rails_get_schema", arguments: {} } }) } }

      before do
        allow(RailsAiContext::Tools::BaseTool).to receive(:refresh_if_files_changed!)
          .and_raise(LoadError, "cannot load such file -- /gems/rails-ai-context-1.0.0/lib/rails_ai_context/x")
      end

      it "answers with the LoadError as a tool error, and the next call as usual" do
        failed = nil
        expect { failed = call.call[:result] }.to output.to_stderr
        expect(failed[:isError]).to be(true)
        expect(failed[:content].first[:text]).to eq("cannot load such file -- /gems/rails-ai-context-1.0.0/lib/rails_ai_context/x")

        allow(RailsAiContext::Tools::BaseTool).to receive(:refresh_if_files_changed!).and_call_original
        expect(call.call[:result][:isError]).to be_falsey
      end

      it "says to reconnect when this copy's files are gone" do
        allow(RailsAiContext).to receive(:files_gone?).and_return(true)
        allow(RailsAiContext).to receive(:stdio_open).and_return(true)

        text = nil
        expect { text = call.call.dig(:result, :content, 0, :text) }.to output(/are gone/).to_stderr
        expect(text).to eq("rails-ai-context #{RailsAiContext::VERSION}'s files at #{File.dirname(RailsAiContext::LIB_DIR)} " \
                           "are gone: a gem cleanup or uninstall removed them while this server ran. " \
                           "Reconnect the server (in Claude Code: /mcp, then Reconnect) or restart the AI client.")
      end

      # The client shows the error's message, and the log carries it once.
      it "answers a resource read the same way, logged once" do
        allow(RailsAiContext::Resources).to receive(:handle_read).and_raise(LoadError, "cannot load such file -- x")
        allow(RailsAiContext).to receive(:files_gone?).and_return(true)
        read = -> { mcp_server.handle({ jsonrpc: "2.0", id: 2, method: "resources/read", params: { uri: "rails://schema" } }) }

        reply = nil
        expect { reply = read.call }.to output(/\A\[rails-ai-context\] [^\n]*are gone[^\n]*\n\z/).to_stderr
        if RailsAiContext::Resources.send(:handler_error_data?)
          expect(reply[:error]).to include(code: -32603, message: RailsAiContext.files_gone_message)
        end
      end

      # A reconnect only opens another session on the same process.
      it "says to restart the process serving it over HTTP" do
        allow(RailsAiContext).to receive(:files_gone?).and_return(true)
        allow(RailsAiContext).to receive(:stdio_open).and_return(false)

        text = nil
        expect { text = call.call.dig(:result, :content, 0, :text) }.to output(/are gone/).to_stderr
        expect(text).to end_with("while this server ran. Restart the process serving it (`rails-ai-context serve --transport http`, " \
                                 "or the Rails server where the app mounts it), then reconnect the client.")
      end

      it "takes the files as gone only once this copy's lib folder is" do
        expect(RailsAiContext.files_gone?).to be(false)

        stub_const("RailsAiContext::LIB_DIR", File.join(Dir.tmpdir, "rails-ai-context-removed", "lib"))
        expect(RailsAiContext.files_gone?).to be(true)
      end
    end

    # The SDK named only the guess.
    it "answers a name no tool has with the nearest tools, or with every tool" do
      call = ->(name) { server.build.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: {} } }) }

      near = call.call("rails_get_schemaa")[:error]
      expect(near[:code]).to eq(-32602)
      expect(near[:message]).to start_with("Tool not found: rails_get_schemaa. Did you mean rails_get_schema")
      expect(near[:data][:available]).to include("rails_get_schema", "rails_get_view")

      retired = call.call("rails_get_gemz")[:error]
      expect(retired[:message]).to start_with("Tool not found: rails_get_gemz. Did you mean rails_get_gems")
      expect(retired[:data][:available]).not_to include("rails_get_gems")

      far = call.call("zzz_no_such_tool")[:error]
      expect(far[:message]).to start_with("Tool not found: zzz_no_such_tool. The tools are: rails_analyze_feature,")
    end
  end

  describe "#start" do
    it "raises ConfigurationError for unknown transport" do
      s = described_class.new(app, transport: :unknown)
      expect { s.start }.to raise_error(RailsAiContext::ConfigurationError, /Unknown transport/)
    end
  end

  # MCP sessions live in the transport's own memory, so a forked Puma worker
  # cannot answer a request whose `initialize` a sibling handled. Rackup hands
  # Puma the host app's config/puma.rb unless told not to, and a real app sets
  # `workers` there - which turned roughly half of all requests on a valid
  # session into "Session not found".
  describe "single-mode HTTP transport" do
    let(:s) { described_class.new(app, transport: :http) }
    let(:config) { RailsAiContext.configuration }

    def options_for(handler)
      s.send(:rack_handler_options, handler, config)
    end

    # Resolved the way start_http does, not through `require "rackup"`: Rails
    # 7.0 caps rack below 3, where rackup is not a separate gem and that
    # require raises. The production path already falls back to Rack::Handler,
    # and puma registers itself with whichever of the two is present.
    def resolved_handler
      s.send(:default_rack_handler)
    end

    before { allow($stderr).to receive(:puts) }

    it "resolves Puma as the handler" do
      expect(s.send(:puma_handler?, resolved_handler)).to be true
    end

    # rackup 1.x is the release line for rack 2: it loads and defines only its
    # version, and the handlers stay in Rack::Handler.
    it "reads Rack::Handler when rackup loads without a handler of its own" do
      hide_const("Rackup::Handler")
      stub_const("Rack::Handler", double(default: :rack_two_handler))
      allow(s).to receive(:require).with("rackup").and_return(true)
      allow(s).to receive(:require).with("rack/handler").and_return(true)

      expect(resolved_handler).to eq(:rack_two_handler)
    end

    it "reads Rack::Handler when there is no rackup gem" do
      hide_const("Rackup::Handler")
      stub_const("Rack::Handler", double(default: :rack_two_handler))
      allow(s).to receive(:require).with("rackup").and_raise(LoadError)
      allow(s).to receive(:require).with("rack/handler").and_return(true)

      expect(resolved_handler).to eq(:rack_two_handler)
    end

    it "reads Rackup::Handler when rackup defines it" do
      stub_const("Rackup::Handler", double(default: :rackup_handler))
      allow(s).to receive(:require).with("rackup").and_return(true)

      expect(resolved_handler).to eq(:rackup_handler)
    end

    it "pins Puma to one process" do
      expect(options_for(resolved_handler)).to eq(
        Host: config.http_bind, Port: config.http_port, workers: 0, config_files: [ "-" ],
        force_shutdown_after: described_class::SHUTDOWN_TIMEOUT
      )
    end

    # A stand-in rather than a real second handler: webrick and falcon are not
    # in this bundle, and what is under test is only "not Puma".
    it "leaves a non-Puma handler's options alone" do
      expect(options_for(Module.new)).to eq(Host: config.http_bind, Port: config.http_port)
    end

    it "says that it dropped the app's puma config" do
      options_for(resolved_handler)
      expect($stderr).to have_received(:puts).with(/single mode/)
    end

    describe "stopping" do
      let(:handler) { double("handler") }
      let(:transport) { instance_double(MCP::Server::Transports::StreamableHTTPTransport, close: nil) }

      before do
        allow(s).to receive_messages(default_rack_handler: handler, rack_handler_options: {}, tool_banner: "")
        allow(s).to receive(:maybe_start_live_reload)
        allow(MCP::Server::Transports::StreamableHTTPTransport).to receive(:new).and_return(transport)
      end

      # Puma finishes a graceful stop on SIGTERM and then raises it, which
      # rake reported as "bin/rails aborted! SignalException: SIGTERM".
      it "returns quietly when a stop signal ends the server" do
        allow(handler).to receive(:run).and_raise(SignalException, "TERM")

        expect { s.send(:start_http, instance_double(MCP::Server)) }.not_to raise_error
      end

      # ABRT because every platform has it and it is no stop signal: Ruby on
      # Windows knows no HUP, USR1 or QUIT, and raises ArgumentError for one.
      it "lets any other signal through" do
        allow(handler).to receive(:run).and_raise(SignalException, "ABRT")

        expect { s.send(:start_http, instance_double(MCP::Server)) }.to raise_error(SignalException)
      end

      it "closes the transport, so a connected client sees the server go" do
        allow(handler).to receive(:run)

        s.send(:start_http, instance_double(MCP::Server))

        expect(transport).to have_received(:close)
      end
    end

    # Puma ran a SIGTERM stop inside the signal handler, where Ruby can
    # deadlock it against the server thread closing Puma's wake-up pipe: the
    # server printed "Gracefully stopping" and hung until SIGKILL.
    describe "a stop signal" do
      let(:launcher_class) do
        Class.new do
          attr_reader :events, :stops

          def initialize
            @stops = 0
            @booted = []
            @events = Object.new.tap do |events|
              booted = @booted
              events.define_singleton_method(:after_booted) { |&block| booted << block }
            end
          end

          def stop = @stops += 1
          def boot! = @booted.each(&:call)

          private

          def setup_signals = Signal.trap("TERM") { :pumas_own_stop }
        end
      end

      around do |example|
        saved = %w[TERM INT].to_h { |name| [ name, Signal.trap(name, "DEFAULT") ] }
        example.run
      ensure
        saved.each { |name, handler| Signal.trap(name, handler || "DEFAULT") }
      end

      let(:exits) { [] }

      before do
        allow(s).to receive(:sleep)
        allow(s).to receive(:exit!) { |status| exits << status }
      end

      def wait_for
        deadline = Time.now + 5
        sleep 0.01 until yield || Time.now > deadline
      end

      it "only queues the stop, and a thread asks Puma for it once Puma has booted" do
        launcher = launcher_class.new
        s.send(:stop_outside_signal_handler, launcher)
        launcher.send(:setup_signals)
        handler = Signal.trap("TERM", "DEFAULT")

        handler.call
        sleep 0.05
        expect(launcher.stops).to eq(0)

        launcher.boot!
        wait_for { launcher.stops == 1 }
        expect(launcher.stops).to eq(1)
      end

      it "ends the process when the stop never finishes" do
        launcher = launcher_class.new
        s.send(:stop_outside_signal_handler, launcher)
        launcher.send(:setup_signals)
        launcher.boot!

        Signal.trap("INT", "DEFAULT").call
        wait_for { exits.any? }

        expect(launcher.stops).to eq(1)
        expect(exits).to eq([ 1 ])
      end

      def stop_through_puma
        require "puma/configuration"
        require "puma/launcher"
        others = %w[USR1 USR2 HUP INFO PWR].select { |name| Signal.list.key?(name) }
        saved = others.to_h { |name| [ name, Signal.trap(name, "DEFAULT") ] }
        env = ENV.to_h
        log_writer = ::Puma::LogWriter.strings
        # Built as Puma's Rack handler builds it, log writer included; it sets RACK_ENV.
        launcher = ::Puma::Launcher.new(::Puma::Configuration.new({ config_files: [ "-" ] }, {}), log_writer: log_writer)
        stops = 0
        launcher.define_singleton_method(:stop) { stops += 1 }

        s.send(:stop_outside_signal_handler, launcher)
        # Puma passes jruby_sigterm, false off JRuby, where it takes one.
        launcher.send(:setup_signals, *Array.new(::Puma::Launcher.instance_method(:setup_signals).arity, false))
        Signal.trap("TERM", "DEFAULT").call
        events = launcher.events
        events.public_send(events.respond_to?(:fire_after_booted!) ? :fire_after_booted! : :fire_on_booted!)
        wait_for { stops == 1 }
        [ stops, log_writer.stdout.string ]
      ensure
        ENV.replace(env) if env
        saved&.each { |name, handler| Signal.trap(name, handler || "DEFAULT") }
      end

      # The stand-in above cannot follow Puma's signature: 8.1.4 gave
      # setup_signals an argument, and the override's arity killed the server.
      it "takes over the stop handlers of Puma's own launcher" do
        expect(stop_through_puma.first).to eq(1)
      end

      it "takes over the stop handlers where Puma's restart signal is unsupported, as on Windows" do
        allow(Signal).to receive(:trap).and_call_original
        allow(Signal).to receive(:trap).with("SIGUSR2").and_raise(ArgumentError, "unsupported signal 'SIGUSR2'")

        stops, log = stop_through_puma

        expect(stops).to eq(1)
        expect(log).to include("SIGUSR2 not implemented")
      end
    end

    it "passes the options to the handler it resolved" do
      handler = double("handler")
      allow(s).to receive(:default_rack_handler).and_return(handler)
      allow(s).to receive(:rack_handler_options).and_return(Port: 6041)
      allow(MCP::Server::Transports::StreamableHTTPTransport).to receive(:new)
      allow(s).to receive(:maybe_start_live_reload)
      allow(s).to receive(:tool_banner).and_return("")
      allow(handler).to receive(:run)

      s.send(:start_http, instance_double(MCP::Server))
      expect(handler).to have_received(:run).with(anything, Port: 6041)
    end

    # The two options close two independent routes to a cluster, and Puma's own
    # resolution is the only thing that can show it: refusing the config file
    # still leaves WEB_CONCURRENCY, and pinning `workers` still lets the file's
    # pidfile and preload_app! through.
    describe "against Puma's own config resolution" do
      def resolved(options, env: {})
        require "puma/configuration"
        original = ENV.to_h
        env.each { |k, v| ENV[k] = v }
        conf = ::Puma::Configuration.new(options.dup, {})
        conf.clamp
        conf.options
      ensure
        ENV.replace(original)
      end

      around do |example|
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config", "puma.rb"), <<~RUBY)
            workers ENV.fetch("WEB_CONCURRENCY") { 2 }.to_i
            preload_app!
            pidfile "tmp/pids/server.pid"
          RUBY
          Dir.chdir(dir) { example.run }
        end
      end

      it "would run a cluster on the app's config without the pin" do
        expect(resolved({ Host: "127.0.0.1", Port: 6041 })[:workers]).to eq(2)
      end

      it "runs one process despite the app's config" do
        expect(resolved(options_for(resolved_handler))[:workers]).to eq(0)
      end

      it "runs one process despite WEB_CONCURRENCY" do
        options = options_for(resolved_handler)
        expect(resolved(options, env: { "WEB_CONCURRENCY" => "4" })[:workers]).to eq(0)
      end

      it "does not take over the app's pidfile" do
        expect(resolved(options_for(resolved_handler))[:pidfile]).to be_nil
      end

      # Puma's own default waits for requests in flight forever, so one that
      # never finished kept a stopped server running until SIGKILL.
      it "bounds how long a stop waits for requests in flight" do
        expect(resolved(options_for(resolved_handler))[:force_shutdown_after]).to eq(described_class::SHUTDOWN_TIMEOUT)
      end
    end
  end

  # The server's own Host check refuses a client addressing the machine by IP,
  # on every SDK, and serves a client sending `Host: localhost`, so the warning
  # names both.
  describe "the warning for a bind beyond loopback" do
    let(:s) { described_class.new(app, transport: :http) }

    it "says who the server refuses and who it serves, on every SDK" do
      warning = s.send(:bind_warning, "0.0.0.0")

      expect(warning).to include("0.0.0.0", "The server answers only requests whose Host header is 127.0.0.1, ::1 or localhost",
                                 %(403 "Invalid Host header"), "Host: localhost", "no authentication")
      expect(warning).not_to include("Every tool answers whoever reaches it")
    end

    it "warns at start for a bind the Host check does not count as loopback, and only then" do
      allow(s).to receive_messages(default_rack_handler: double("handler", run: nil), rack_handler_options: {}, tool_banner: "")
      allow(s).to receive(:maybe_start_live_reload)
      allow(MCP::Server::Transports::StreamableHTTPTransport).to receive(:new)
        .and_return(instance_double(MCP::Server::Transports::StreamableHTTPTransport, close: nil))
      config = RailsAiContext.configuration
      before = config.http_bind

      config.http_bind = "::1"
      expect { s.send(:start_http, instance_double(MCP::Server)) }.not_to output(/WARNING/).to_stderr
      config.http_bind = "0.0.0.0"
      expect { s.send(:start_http, instance_double(MCP::Server)) }.to output(/WARNING: MCP HTTP transport binding to 0\.0\.0\.0/).to_stderr
    ensure
      config.http_bind = before
    end
  end

  describe "#build_rack_app" do
    let(:s) { described_class.new(app, transport: :http) }
    let(:mcp_path) { RailsAiContext.configuration.http_path }

    def call_rack_app(transport, path_info)
      rack_app = s.send(:build_rack_app, transport)
      rack_app.call(
        "PATH_INFO" => path_info,
        "REQUEST_METHOD" => "POST",
        "HTTP_HOST" => host,
        "rack.input" => StringIO.new("")
      )
    end

    let(:host) { "localhost:6029" }

    # The SDK's own check arrived in mcp 0.23, and the gemspec allows older ones.
    context "when the Host or Origin is not the loopback server's" do
      let(:transport) { instance_double("Transport", handle_request: [ 200, {}, [ "{}" ] ]) }

      it "refuses a Host that is not a loopback name" do
        status, _headers, body = s.send(:build_rack_app, transport).call(
          "PATH_INFO" => mcp_path, "REQUEST_METHOD" => "POST", "HTTP_HOST" => "rebound.example:6029", "rack.input" => StringIO.new("")
        )
        expect([ status, body.join ]).to match([ 403, /Invalid Host header/ ])
        expect(transport).not_to have_received(:handle_request)
      end

      it "refuses an Origin from another site" do
        status, _headers, body = s.send(:build_rack_app, transport).call(
          "PATH_INFO" => mcp_path, "REQUEST_METHOD" => "POST", "HTTP_HOST" => "127.0.0.1:6029",
          "HTTP_ORIGIN" => "http://rebound.example", "rack.input" => StringIO.new("")
        )
        expect([ status, body.join ]).to match([ 403, /Invalid Origin header/ ])
      end

      it "answers a loopback Host, a bracketed IPv6 one included" do
        %w[localhost:6029 127.0.0.1 [::1]:6029].each do |name|
          status, = s.send(:build_rack_app, transport).call("PATH_INFO" => mcp_path, "REQUEST_METHOD" => "POST", "HTTP_HOST" => name,
                                                             "rack.input" => StringIO.new(""))
          expect(status).to eq(200), name
        end
      end
    end

    it "404s requests outside the MCP path" do
      transport = instance_double("Transport")
      status, _headers, body = call_rack_app(transport, "/other")
      expect(status).to eq(404)
      expect(body.join).to include("Not found")
    end

    it "delegates MCP-path requests to the transport" do
      transport = instance_double("Transport")
      allow(transport).to receive(:handle_request).and_return([ 200, { "Content-Type" => "application/json" }, [ "{}" ] ])

      status, _headers, _body = call_rack_app(transport, mcp_path)
      expect(status).to eq(200)
      expect(transport).to have_received(:handle_request)
    end

    context "when the transport raises" do
      let(:transport) { instance_double("Transport") }

      before do
        allow(transport).to receive(:handle_request).and_raise(RuntimeError, "transport exploded")
        allow(RailsAiContext).to receive(:log_warn)
      end

      # The frame's contents are McpEdge's, pinned once in mcp_edge_spec.
      # What this app owes is answering in that shape rather than letting the
      # exception kill the request at the rackup level.
      it "answers with the shared error frame instead of raising" do
        status, headers, body = call_rack_app(transport, mcp_path)

        # Compared against the frame builder rather than the response builder:
        # the latter logs, and an expected value should not do work.
        expect([ status, headers, body.join ]).to eq([
          500,
          { "Content-Type" => "application/json" },
          RailsAiContext::McpEdge.internal_error_frame(RuntimeError.new("transport exploded"))
        ])
      end

      it "logs the failure" do
        call_rack_app(transport, mcp_path)
        expect(RailsAiContext).to have_received(:log_warn).with(a_string_matching("transport exploded"))
      end
    end
  end
  # The banner rebuilt the list from the BaseTool registry, so a custom tool
  # that is a plain MCP::Tool never appeared in it - the server announced one
  # set on stderr and answered with another.
  describe "#tool_banner" do
    let(:plain_custom_tool) do
      Class.new(MCP::Tool) do
        tool_name "custom_banner_probe"
        description "A custom tool outside the BaseTool registry"
      end
    end

    it "counts every tool the server actually serves" do
      RailsAiContext.configuration.custom_tools = [ plain_custom_tool ]
      mcp_server = server.build
      banner = server.send(:tool_banner, mcp_server)

      expect(banner).to include("custom_banner_probe")
      expect(banner).to include("Tools (#{mcp_server.tools.size})")
    ensure
      RailsAiContext.configuration.custom_tools = []
    end
  end

  # The stdio transport writes JSON-RPC to the real stdout, and an app logger pointed
  # at STDOUT would put the gem's own warnings in that stream.
  describe "warnings while the stdio transport is open" do
    it "go to stderr, not the app logger" do
      logger = instance_double(Logger, warn: nil)
      allow(Rails).to receive(:logger).and_return(logger)
      allow(described_class::StdioChannelTransport).to receive(:new).and_wrap_original do |original, *args|
        original.call(*args).tap do |transport|
          allow(transport).to receive(:open) { RailsAiContext.log_warn("[rails-ai-context] section failed") }
        end
      end
      allow(server).to receive(:maybe_start_live_reload)

      expect { server.send(:start_stdio, server.build) }
        .to output(/section failed/).to_stderr
      expect(logger).not_to have_received(:warn)
    end

    # The live-reload thread starts before the transport does, and a warning
    # from that window is still the gem's own.
    it "go to stderr from the live-reload start too" do
      logger = instance_double(Logger, warn: nil)
      allow(Rails).to receive(:logger).and_return(logger)
      allow(described_class::StdioChannelTransport).to receive(:new).and_wrap_original do |original, *args|
        original.call(*args).tap { |transport| allow(transport).to receive(:open) }
      end
      allow(server).to receive(:maybe_start_live_reload) do
        RailsAiContext.log_warn("[rails-ai-context] Live reload unavailable")
      end

      expect { server.send(:start_stdio, server.build) }
        .to output(/Live reload unavailable/).to_stderr
      expect(logger).not_to have_received(:warn)
    end

    it "go back to the app logger once the transport has closed" do
      logger = instance_double(Logger, warn: nil)
      allow(Rails).to receive(:logger).and_return(logger)
      allow(described_class::StdioChannelTransport).to receive(:new).and_wrap_original do |original, *args|
        original.call(*args).tap { |transport| allow(transport).to receive(:open) }
      end
      allow(server).to receive(:maybe_start_live_reload)
      allow($stderr).to receive(:puts)

      server.send(:start_stdio, server.build)
      RailsAiContext.log_warn("after")

      expect(logger).to have_received(:warn).with("after")
    end
  end

  # Sidekiq builds Logger.new($stdout) on first use, which is during a tool
  # call, long after the boot quarantine has ended.
  describe "a real stdio session" do
    it "carries nothing but JSON-RPC on stdout while a tool writes to stdout or the server notifies" do
      require "open3"

      Dir.mktmpdir do |dir|
        script = File.join(dir, "serve.rb")
        File.write(script, <<~RUBY)
          $LOAD_PATH.unshift(#{File.expand_path("../../../lib", __dir__).inspect})
          require "rails_ai_context"
          require "logger"
          require "mcp"

          class NoisyTool < MCP::Tool
            tool_name "noisy"
            description "writes to stdout"
            input_schema(properties: {})

            def self.call(server_context: nil, **)
              STDOUT.puts "constant noise"
              STDOUT.flush
              $stdout.puts "global noise"
              Logger.new($stdout).info("logger noise")
              system("echo child noise")
              $mcp.notify_resources_list_changed
              $stderr.puts "channel=\#{$mcp.transport.instance_variable_get(:@channel).external_encoding}"
              MCP::Tool::Response.new([ { type: "text", text: "done" } ])
            end
          end

          RailsAiContext::Server.prepend(Module.new { def build = ($mcp = super) })
          RailsAiContext.configuration.custom_tools = [ NoisyTool ]
          stderr_encoding = $stderr.external_encoding.inspect
          RailsAiContext::Server.new(RailsAiContext::StaticApp.new(#{dir.inspect}), transport: :stdio).start
          $stderr.puts "stderr before=\#{stderr_encoding} after=\#{$stderr.external_encoding.inspect}"
        RUBY

        requests = [
          { jsonrpc: "2.0", id: 1, method: "initialize",
            params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "spec", version: "1" } } },
          { jsonrpc: "2.0", method: "notifications/initialized" },
          { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "noisy", arguments: {} } }
        ].map { |r| "#{JSON.generate(r)}\n" }.join

        out, err, status = Open3.capture3(RbConfig.ruby, script, stdin_data: requests, chdir: dir)

        expect(status).to be_success, err
        lines = out.lines
        messages = lines.map { |l| JSON.parse(l) }
        expect(messages.map { |m| m["id"] || m["method"] }).to eq([ 1, "notifications/resources/list_changed", 2 ]), out
        expect(lines.last).to include("done")
        expect(err).to include("constant noise", "global noise", "logger noise", "child noise", "channel=UTF-8")
        before, after = err.match(/stderr before=(\S+) after=(\S+)/).captures
        expect(after).to eq(before)
      end
    end

    # The SDK ended the connection on a frame past its 4 MiB limit and
    # reported it only through MCP.configuration's reporter, which nothing
    # set: no answer, nothing on stderr, exit 0.
    it "answers a frame past the size limit with a JSON-RPC error, names it on stderr and ends in failure" do
      require "open3"

      Dir.mktmpdir do |dir|
        script = File.join(dir, "serve.rb")
        File.write(script, <<~RUBY)
          $LOAD_PATH.unshift(#{File.expand_path("../../../lib", __dir__).inspect})
          require "rails_ai_context"
          require "mcp"

          begin
            RailsAiContext::Server.new(RailsAiContext::StaticApp.new(#{dir.inspect}), transport: :stdio).start
          rescue RailsAiContext::Error => e
            $stderr.puts "Error: \#{e.message}"
            exit 1
          end
        RUBY
        initialize = JSON.generate(jsonrpc: "2.0", id: 1, method: "initialize",
                                   params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "spec", version: "1" } })
        frame = "#{initialize}\n#{"x" * (5 * 1024 * 1024)}\n"

        out, err, status = Open3.capture3(RbConfig.ruby, script, stdin_data: frame, chdir: dir)

        messages = out.lines.map { |line| JSON.parse(line) }
        expect(messages.first["id"]).to eq(1)
        # An SDK with no frame limit (mcp 0.13 has none) reads the frame whole
        # and answers it as JSON it cannot parse: answered too, nothing silent.
        unless defined?(MCP::Server::Transports::StdioTransport::MAX_LINE_BYTES)
          expect(messages.last).to include("id" => nil, "error" => a_hash_including("code" => -32700))
          next
        end
        expect(messages.last).to include("id" => nil, "error" => a_hash_including("code" => -32600, "message" => /exceeds 4194304 bytes/))
        expect(err).to include("[rails-ai-context] unhandled exception: MCP::Server::RequestHandlerError: stdio frame exceeds 4194304 bytes")
        expect(err).to include("Error: MCP stdio connection closed: stdio frame exceeds 4194304 bytes")
        expect(status.exitstatus).to eq(1)
      end
    end
  end
end
