# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::SafeCall do
  # A tool built the way every registered tool is, so what the wrapper does
  # for it is what the wrapper does for all of them. Subclassing BaseTool
  # enrols the class in the global registry, so each one is withdrawn again
  # before the next example reads the tool list.
  def build_tool(&body)
    Class.new(RailsAiContext::Tools::BaseTool) do
      tool_name "rails_spec_probe"
      description "probe"
      class_exec(&body)
    end.tap { |klass| @built_tools << klass }
  end

  before do
    @built_tools = []
    RailsAiContext::Tools::BaseTool.session_reset!
  end

  after { @built_tools.each(&:abstract!) }

  it "runs a tool call as one run, so a lookup it repeats per route is answered once" do
    reads = 0
    tool = build_tool do
      define_singleton_method(:call) do |server_context: nil|
        2.times { RailsAiContext::RunCache.fetch([ :spec_probe ]) { reads += 1 } }
        text_response("ok")
      end
    end

    2.times { tool.call }

    expect(reads).to eq(2)
    expect(RailsAiContext::RunCache.active?).to be false
  end

  # A gem cleanup under a running server removes the files it loads lazily.
  it "answers a call that cannot load the gem's own files with a request to reconnect, not to retry" do
    tool = build_tool do
      define_singleton_method(:call) do |server_context: nil|
        raise LoadError, "cannot load such file -- /gems/rails-ai-context-1.0.0/lib/rails_ai_context/x"
      end
    end
    allow(RailsAiContext).to receive(:files_gone?).and_return(true)

    response = tool.call

    expect(response.error?).to be(true)
    expect(response.content.first[:text]).to eq(RailsAiContext.files_gone_message)
  end

  describe "call parameter recording" do
    it "records a tool's own arguments with no per-tool code" do
      tool = build_tool do
        input_schema(properties: { table: { type: "string" } })
        def self.call(table: nil, server_context: nil)
          text_response("ok")
        end
      end

      tool.call(table: "users")

      entry = RailsAiContext::Tools::BaseTool.session_queries.last
      expect(entry[:params]).to eq(table: "users")
    end

    it "drops nil and empty arguments rather than recording noise" do
      tool = build_tool do
        input_schema(properties: { table: { type: "string" }, scope: { type: "string" } })
        def self.call(table: nil, scope: nil, server_context: nil)
          text_response("ok")
        end
      end

      tool.call(table: "users", scope: "")

      expect(RailsAiContext::Tools::BaseTool.session_queries.last[:params]).to eq(table: "users")
    end

    it "never records the MCP server context object" do
      tool = build_tool do
        input_schema(properties: {})
        def self.call(server_context: nil)
          text_response("ok")
        end
      end

      tool.call(server_context: { session_id: "abc" })

      expect(RailsAiContext::Tools::BaseTool.session_queries.last[:params]).to eq({})
    end

    it "lets a tool reshape what gets recorded" do
      tool = build_tool do
        input_schema(properties: { sql: { type: "string" } })

        def self.session_params(kwargs)
          super.merge(sql: "REDACTED")
        end

        def self.call(sql: nil, server_context: nil)
          text_response("ok")
        end
      end

      tool.call(sql: "SELECT * FROM users")

      expect(RailsAiContext::Tools::BaseTool.session_queries.last[:params]).to eq(sql: "REDACTED")
    end

    # A composite tool answers by calling others. Those calls are how it
    # answered, not queries the client made, and the first of them used to
    # take the outer call's params with it.
    it "records the call the client made, not the tools it called to answer" do
      inner = build_tool do
        tool_name "rails_spec_inner"
        input_schema(properties: { name: { type: "string" } })
        def self.call(name: nil, server_context: nil)
          text_response("inner")
        end
      end
      outer = build_tool do
        tool_name "rails_spec_outer"
        input_schema(properties: { table: { type: "string" } })
        define_singleton_method(:call) do |table: nil, server_context: nil|
          inner.call(name: "x")
          text_response("outer")
        end
      end

      outer.call(table: "users")

      expect(RailsAiContext::Tools::BaseTool.session_queries.map { |q| [ q[:tool], q[:params] ] })
        .to eq([ [ "rails_spec_outer", { table: "users" } ] ])
    end

    it "does not leak a failed call's params into the next call" do
      tool = build_tool do
        input_schema(properties: { table: { type: "string" } })
        def self.call(table: nil, server_context: nil)
          raise "boom" if table == "explode"
          text_response("ok")
        end
      end

      tool.call(table: "explode")
      tool.call(table: "users")

      expect(RailsAiContext::Tools::BaseTool.session_queries.map { |q| q[:params] })
        .to eq([ { table: "users" } ])
    end
  end

  describe "detail normalization" do
    it "hands the tool a normalized detail" do
      seen = nil
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          seen = detail
          text_response("ok")
        end
      end

      tool.call(detail: "superdetailed")
      expect(seen).to eq(RailsAiContext::DetailLevel::DEFAULT)
    end

    it "fills in the default when detail is omitted but declared" do
      seen = :untouched
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          seen = detail
          text_response("ok")
        end
      end

      tool.call
      expect(seen).to eq(RailsAiContext::DetailLevel::DEFAULT)
    end

    it "passes a valid detail through untouched" do
      seen = nil
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          seen = detail
          text_response("ok")
        end
      end

      tool.call(detail: "full")
      expect(seen).to eq("full")
    end

    # The eleven per-tool "Unknown detail level" branches are gone, but the
    # signal they carried is not: a caller who mistypes still has to be told,
    # or the tool answers a question they did not ask and says nothing.
    it "tells the caller when it discarded an invalid detail" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| text_response("body") }
      end

      text = tool.call(detail: "bogus").content.first[:text]

      expect(text).to start_with("body")
      expect(text).to include("bogus")
      expect(text).to include("summary, standard, full")
    end

    it "says nothing when the detail was valid" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| text_response("body") }
      end

      expect(tool.call(detail: "full").content.first[:text]).to eq("body")
    end

    it "says nothing when detail was simply omitted" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| text_response("body") }
      end

      expect(tool.call.content.first[:text]).to eq("body")
    end

    it "does not carry one call's bad detail into the next" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| text_response("body") }
      end

      tool.call(detail: "bogus")

      expect(tool.call(detail: "full").content.first[:text]).to eq("body")
    end

    # These are the paths the note used to miss: it was appended inside
    # text_response, so any other way out of a tool dropped it, and a tool
    # that called another tool had its note consumed by the inner one.
    it "still says so when the tool answers through error_response" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| error_response("nope") }
      end

      text = tool.call(detail: "bogus").content.first[:text]

      expect(text).to include("nope")
      expect(text).to include("not a valid `detail`")
    end

    it "keeps the outer tool's note when it calls another tool" do
      inner = build_tool do
        tool_name "rails_spec_inner"
        input_schema(properties: {})
        define_singleton_method(:call) { |server_context: nil| text_response("inner") }
      end

      outer = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          inner.call
          text_response("outer")
        end
      end

      text = outer.call(detail: "bogus").content.first[:text]

      expect(text).to start_with("outer")
      expect(text).to include("not a valid `detail`")
    end

    it "does not report a note for the inner call that had no bad detail" do
      inner = build_tool do
        tool_name "rails_spec_inner"
        input_schema(properties: {})
        define_singleton_method(:call) { |server_context: nil| text_response("inner") }
      end

      inner_answer = nil
      outer = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          inner_answer = inner.call
          text_response("outer")
        end
      end

      outer.call(detail: "bogus")

      expect(inner_answer.content.first[:text]).to eq("inner")
    end

    it "shortens an absurd detail rather than echoing it past the truncation cap" do
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) { |detail: nil, server_context: nil| text_response("body") }
      end

      text = tool.call(detail: "z" * 5_000).content.first[:text]

      expect(text).to include("not a valid `detail`")
      expect(text.length).to be < 500
    end

    # append_note rebuilds the response, so anything it forgets to carry over
    # is silently dropped. No tool sets these today; nothing says one won't.
    it "keeps the rest of the response it rebuilds" do
      # `meta` arrived in mcp 0.13, the gemspec floor; SafeCall.rebuilt still asks for it.
      supports_meta = MCP::Tool::Response.instance_methods.include?(:meta)
      extra = supports_meta ? { meta: { source: "spec" } } : {}

      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          MCP::Tool::Response.new(
            [ { type: "text", text: "body" } ],
            structured_content: { rows: 2 },
            **extra
          )
        end
      end

      response = tool.call(detail: "bogus")

      expect(response.content.first[:text]).to include("not a valid `detail`")
      expect(response.structured_content).to eq(rows: 2)
      expect(response.meta).to eq(source: "spec") if supports_meta
    end

    # `meta` arrived in mcp 0.13, the gemspec floor, and SafeCall.rebuilt still
    # asks for it rather than assuming it. Reading or passing it unconditionally
    # would turn a good answer into "Tool X failed: NoMethodError" on a response
    # that lacks it, and the lockfile resolves a version that has it, so nothing
    # else would notice.
    it "still appends the note on an SDK whose response has no meta" do
      metaless = Class.new do
        attr_reader :content, :structured_content

        def initialize(content) = (@content = content)
        def error? = false
      end

      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: RailsAiContext::DetailLevel::ALL } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          metaless.new([ { type: "text", text: "body" } ])
        end
      end

      text = tool.call(detail: "bogus").content.first[:text]

      expect(text).to start_with("body")
      expect(text).to include("not a valid `detail`")
    end

    it "leaves a detail that spells its own levels alone" do
      seen = nil
      tool = build_tool do
        input_schema(properties: { detail: { type: "string", enum: %w[quick standard full] } })
        define_singleton_method(:call) do |detail: nil, server_context: nil|
          seen = detail
          text_response("ok")
        end
      end

      tool.call(detail: "quick")
      expect(seen).to eq("quick")
    end

    it "leaves a tool with no detail parameter alone" do
      received = nil
      tool = build_tool do
        input_schema(properties: { table: { type: "string" } })
        define_singleton_method(:call) do |**kwargs|
          received = kwargs
          text_response("ok")
        end
      end

      tool.call(table: "users")
      expect(received).to eq(table: "users")
    end
  end

  describe "failure wrapping" do
    it "still turns an exception into an error response" do
      tool = build_tool do
        input_schema(properties: {})
        def self.call(server_context: nil)
          raise "boom"
        end
      end

      response = tool.call
      expect(response.error?).to be(true)
      expect(response.content.first[:text]).to include("rails_spec_probe failed")
    end

    # A SyntaxError out of an app file a tool reached is a ScriptError, which
    # the rescue let through: past the MCP SDK too, it ended the stdio
    # server, and every tool with it.
    it "turns a ScriptError into an error response, as it does any other failure" do
      tool = build_tool do
        input_schema(properties: {})
        def self.call(server_context: nil)
          raise SyntaxError, "app/models/post.rb:7: syntax errors found"
        end
      end

      response = tool.call
      expect(response.error?).to be(true)
      expect(response.content.first[:text]).to start_with("Tool rails_spec_probe failed: SyntaxError: app/models/post.rb:7: syntax errors found")
    end

    # The frame names a file inside the gem, which on an installed gem is an
    # absolute path under the machine's GEM_HOME.
    it "keeps the install path out of the frame it names" do
      tool = build_tool do
        input_schema(properties: {})
        def self.call(server_context: nil)
          RailsAiContext::Tools::BaseTool.find_closest_match(nil, nil)
        end
      end

      text = tool.call.content.first[:text]

      gem_root = File.expand_path("../../../..", __dir__)
      expect(text).to match(%r{At: \S*lib/rails_ai_context/tools/base_tool\.rb:\d+})
      expect(text).not_to include(gem_root)
    end

    # An app object with no root is the only way resolving it fails, and it
    # still has to name the frame.
    it "names the frame when the app has no root to relativize against" do
      tool = build_tool do
        input_schema(properties: {})
        def self.rails_app
          nil
        end

        def self.call(server_context: nil)
          RailsAiContext::Tools::BaseTool.find_closest_match(nil, nil)
        end
      end

      expect(tool.call.content.first[:text]).to match(%r{At: \S*base_tool\.rb:\d+})
    end

    # A fault resolving the root ran inside the rescue that answers a tool
    # failure, so it left this net and reached the client as the -32603 the
    # net exists to prevent. It degrades instead, and to the same shape the
    # no-app branch four lines up already uses: an empty root still strips the
    # prefix that names the machine, so the frame stays portable.
    it "keeps the frame portable when resolving the root faults" do
      tool = build_tool do
        input_schema(properties: {})
        def self.rails_app
          raise ArgumentError, "resolver bug"
        end

        def self.call(server_context: nil)
          RailsAiContext::Tools::BaseTool.find_closest_match(nil, nil)
        end
      end

      response = tool.call
      text = response.content.first[:text]
      gem_root = File.expand_path("../../../..", __dir__)

      expect(response.error?).to be(true)
      expect(text).to include("lib/rails_ai_context/tools/base_tool.rb:")
      expect(text).not_to include("At: #{gem_root}")
    end

    # A frame in a file no portable form names (the Ruby install, a vendored
    # script) was reported as its absolute path, which carries the home
    # directory of the machine that answered.
    it "names a frame no portable form covers by its file alone" do
      Dir.mktmpdir do |dir|
        script = File.join(dir, "outside_probe.rb")
        File.write(script, "module OutsideProbe; def self.fail!; nil.empty?; end; end\n")
        load script
        tool = build_tool do
          input_schema(properties: {})
          def self.call(server_context: nil)
            OutsideProbe.fail!
          end
        end

        text = tool.call.content.first[:text]

        expect(text).to match(/^At: outside_probe\.rb:1:/)
        expect(text).not_to include(dir)
      ensure
        Object.send(:remove_const, :OutsideProbe) if defined?(OutsideProbe)
      end
    end

    # A SyntaxError message starts with the absolute path of the file that cannot load.
    it "keeps the machine's paths out of the message it echoes" do
      Dir.mktmpdir do |dir|
        script = File.join(dir, "broken_probe.rb")
        File.write(script, "class BrokenProbe\n  def a(\nend\n")
        tool = build_tool do
          input_schema(properties: {})
          define_singleton_method(:call) { |server_context: nil| load script }
        end

        text = tool.call.content.first[:text]

        expect(text).to start_with("Tool rails_spec_probe failed: SyntaxError: broken_probe.rb:3:")
        expect(text).not_to include(dir)
      end
    end

    context "with a home folder in the message" do
      def message_line(error, root: nil)
        tool = build_tool do
          input_schema(properties: {})
          define_singleton_method(:rails_app) { root && Struct.new(:root).new(Pathname.new(root)) }
          define_singleton_method(:call) { |server_context: nil| raise error }
        end
        tool.call.content.first[:text].lines.first.chomp.delete_prefix("Tool rails_spec_probe failed: ")
      end

      {
        "macOS" => "/Users/Jane Doe/shop/app/models/order.rb",
        "Linux" => "/home/jane doe/shop/app/models/order.rb",
        "Windows" => "C:/Users/Jane Doe/shop/app/models/order.rb",
        "Windows, backslashes" => "C:\\Users\\Jane Doe\\shop\\app\\models\\order.rb"
      }.each do |os, path|
        it "names a #{os} file under a home with a space by its file alone" do
          expect(message_line(Errno::ENOENT.new(path))).to eq("Errno::ENOENT: No such file or directory - order.rb")
          expect(message_line(LoadError.new("cannot load such file -- #{path}"))).to eq("LoadError: cannot load such file -- order.rb")
          expect(message_line(SyntaxError.new("#{path}:3: syntax errors found"))).to eq("SyntaxError: order.rb:3: syntax errors found")
        end
      end

      {
        "macOS" => "/Users/Jane Doe",
        "Linux" => "/home/jane",
        "Windows" => "C:\\Users\\Jane Doe\\"
      }.each do |os, home|
        it "names a #{os} home folder by ~" do
          expect(message_line(Errno::EACCES.new(home))).to eq("Errno::EACCES: Permission denied - ~")
        end
      end

      it "names a file under a quoted home by its file alone" do
        line = message_line(RuntimeError.new("cannot read '/Users/Sean O'Brien/shop/config/app.yml' (closed)"))

        expect(line).to eq("RuntimeError: cannot read 'app.yml' (closed)")
      end

      it "names each of two paths in one line by its file alone" do
        line = message_line(RuntimeError.new("copy /home/jane doe/a.rb to C:\\Users\\Jane Doe\\b.rb failed"))

        expect(line).to eq("RuntimeError: copy a.rb to b.rb failed")
      end

      it "names a path after a URI scheme by its file alone" do
        allow(Dir).to receive(:home).and_return("/Users/Jane Doe")

        expect(message_line(RuntimeError.new("bad file:///Users/Jane Doe/shop/x.rb"))).to eq("RuntimeError: bad file://x.rb")
      end

      {
        "a home under another prefix" => "/System/Volumes/Data/Users/Jane Doe/shop/x.rb",
        "a Linux home under another prefix" => "/var/home/jane doe/shop/x.rb",
        "a path in escaped JSON" => "C:\\\\Users\\\\Jane Doe\\\\shop\\\\x.rb"
      }.each do |shape, path|
        it "names a file under #{shape} by its file alone" do
          expect(message_line(Errno::ENOENT.new(path))).to eq("Errno::ENOENT: No such file or directory - x.rb")
        end
      end

      it "names another user's home folder in a URL or after a colon by ~" do
        expect(message_line(RuntimeError.new("bad file:///home/jane doe"))).to eq("RuntimeError: bad file://~")
        expect(message_line(RuntimeError.new("not in /opt/bin:/Users/Jane Doe."))).to eq("RuntimeError: not in bin:~.")
      end

      it "keeps a web URL and a regex literal in the message whole" do
        url = "GET https://api.example.com/users/someone/repos returned 404"
        regex = "target of repeat operator is not specified: /\\d+\\s*\\w+/"

        expect(message_line(RuntimeError.new(url))).to eq("RuntimeError: #{url}")
        expect(message_line(RegexpError.new(regex))).to eq("RegexpError: #{regex}")
      end

      it "keeps the sentence after a bare home folder" do
        line = message_line(RuntimeError.new("could not open /Users/jane while loading the config"))

        expect(line).to eq("RuntimeError: could not open ~ while loading the config")
      end

      it "names a path in a message with bytes no encoding reads by its file alone" do
        expect(message_line(RuntimeError.new("cannot open /home/j\xFFne/x.rb"))).to eq("RuntimeError: cannot open x.rb")
      end

      it "keeps the prose after a path whole" do
        line = message_line(RuntimeError.new("cannot load such file -- /opt/gems/foo (required by lib/tasks/x.rake)"))

        expect(line).to eq("RuntimeError: cannot load such file -- foo (required by lib/tasks/x.rake)")
      end

      it "names a home folder in the frame by ~" do
        tool = build_tool { input_schema(properties: {}) }

        expect(tool.send(:portable_origin, "/private/home/Jane Doe:3:in 'x'")).to eq("~:3:in 'x'")
        expect(tool.send(:portable_origin, "/var/home/jane doe/x.rb:3:in 'x'")).to eq("x.rb:3:in 'x'")
      end

      it "names a file in an app whose root holds a space from that root" do
        line = message_line(Errno::ENOENT.new("/Users/Jane Doe/shop/app/models/order.rb"), root: "/Users/Jane Doe/shop")

        expect(line).to eq("Errno::ENOENT: No such file or directory - app/models/order.rb")
      end
    end

    it "names an eval frame given a file by that file alone" do
      Dir.mktmpdir do |dir|
        script = File.join(dir, "eval_probe.rb")
        tool = build_tool do
          input_schema(properties: {})
          define_singleton_method(:call) { |server_context: nil| eval("raise 'x'", binding, script, 1) } # rubocop:disable Security/Eval
        end

        text = tool.call.content.first[:text]

        expect(text).to match(/^At: eval_probe\.rb:1:/)
        expect(text).not_to include(dir)
      end
    end

    # Ruby 3.3 and later spell an eval with no file as `(eval at FILE:LINE)`,
    # and splitting that frame on its first colon left FILE absolute.
    it "keeps the file inside an eval frame portable" do
      Dir.mktmpdir do |dir|
        script = File.join(dir, "instance_eval_probe.rb")
        File.write(script, "module InstanceEvalProbe; def self.fail! = Object.new.instance_eval(\"nil.empty?\"); end\n")
        load script
        tool = build_tool do
          input_schema(properties: {})
          def self.call(server_context: nil)
            InstanceEvalProbe.fail!
          end
        end

        text = tool.call.content.first[:text]

        expect(text).to match(/^At: \(eval(?: at instance_eval_probe\.rb:1)?\):1:/)
        expect(text).not_to include(dir)
      ensure
        Object.send(:remove_const, :InstanceEvalProbe) if defined?(InstanceEvalProbe)
      end
    end

    # A Windows frame has a colon after its drive letter, and splitting the
    # frame on its first colon took "D" for the file: the whole path went out.
    context "with a frame from a Windows path" do
      before { stub_const("File::ALT_SEPARATOR", "\\") }

      let(:tool) do
        build_tool do
          def self.rails_app
            nil
          end
        end
      end

      it "names the file past the drive letter" do
        origin = tool.send(:portable_origin, "D:/a/_temp/d1/outside_probe.rb:3:in 'OutsideProbe.fail!'")

        expect(origin).to eq("outside_probe.rb:3:in 'OutsideProbe.fail!'")
      end

      it "names the file inside an eval frame past the drive letter" do
        origin = tool.send(:portable_origin, "(eval at D:/a/_temp/d1/instance_eval_probe.rb:1):1:in 'InstanceEvalProbe.fail!'")

        expect(origin).to eq("(eval at instance_eval_probe.rb:1):1:in 'InstanceEvalProbe.fail!'")
      end
    end

    it "splits a frame at its line number when the path holds a colon" do
      tool = build_tool do
        def self.rails_app
          nil
        end
      end

      expect(tool.send(:portable_origin, "/srv/build:2/app/outside_probe.rb:7:in 'x'")).to eq("outside_probe.rb:7:in 'x'")
    end
  end

  # An unknown parameter reached the tool as an unknown keyword, so the answer
  # was an ArgumentError with a backtrace. The CLI refuses the same mistake by
  # naming the params the tool takes.
  describe "unknown parameters" do
    it "refuses a parameter the tool does not take and names the valid ones" do
      tool = build_tool do
        input_schema(properties: { view: { type: "string" }, detail: { type: "string" } })
        def self.call(view: nil, detail: nil, server_context: nil)
          text_response("ok")
        end
      end

      response = tool.call(views: "posts/index")

      expect(response.error?).to be(true)
      text = response.content.first[:text]
      expect(text).to include("Unknown param: 'views' - did you mean 'view'?")
      expect(text).to include("Valid params: view, detail")
      expect(text).not_to include("ArgumentError")
    end

    it "says a tool takes no params rather than naming none" do
      tool = build_tool do
        input_schema(properties: {})
        def self.call(server_context: nil)
          text_response("ok")
        end
      end

      expect(tool.call(table: "users").content.first[:text]).to include("This tool takes no params.")
    end

    it "reads the schema, not the signature, so a loose tool refuses the same" do
      tool = build_tool do
        input_schema(properties: { view: { type: "string" } })
        def self.call(**kwargs)
          text_response("got #{kwargs.keys.sort.join(', ')}")
        end
      end

      expect(tool.call(anything: 1).content.first[:text]).to include("Unknown param: 'anything'")
    end

    it "lets the internal server_context through" do
      tool = build_tool do
        input_schema(properties: { view: { type: "string" } })
        def self.call(view: nil, server_context: nil)
          text_response("ok")
        end
      end

      expect(tool.call(view: "posts/index", server_context: {}).content.first[:text]).to include("ok")
    end
  end
  # executor.wrap reports anything crossing it to the host app's
  # error_reporter as unhandled. A tool failure is handled here - it becomes an
  # isError result - so letting it cross would page a team over a non-event.
  describe "host error reporting" do
    it "does not report a tool failure to the host app's error reporter" do
      tool = build_tool do
        def self.call(**_kwargs)
          raise ArgumentError, "boom"
        end
      end
      allow(RailsAiContext::CodeReloader).to receive(:reloadable?).and_return(true)

      reported = []
      subscriber = Object.new
      subscriber.define_singleton_method(:report) { |error, **| reported << error }
      Rails.error.subscribe(subscriber)

      response = tool.call
      expect(response.error?).to be(true)
      expect(reported).to be_empty
    ensure
      Rails.error.unsubscribe(subscriber) if subscriber && Rails.error.respond_to?(:unsubscribe)
    end
  end
end
