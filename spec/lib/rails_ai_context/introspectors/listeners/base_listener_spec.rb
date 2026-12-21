# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::BaseListener do
  # Records what the shared readers make of each `probe` call's first argument.
  let(:probe_listener) do
    Class.new(described_class) do
      def on_call_node_enter(node)
        return unless node.name == :probe

        arg = node.arguments&.arguments&.first
        @results << { one: literal_string(arg), many: literal_strings(arg) }
      end
    end
  end

  def read(source)
    listener = probe_listener.new
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
    listener.results.first
  end

  it "reads a string and a symbol by their characters, escapes applied" do
    expect(read(%(probe "plain"))[:one]).to eq("plain")
    expect(read(%(probe :"tab\\tname"))[:one]).to eq("tab\tname")
  end

  it "reads nothing from an interpolated or non-literal argument" do
    expect(read(%(probe "a\#{b}"))).to eq(one: nil, many: [])
    expect(read(%(probe some_call))).to eq(one: nil, many: [])
  end

  it "reads an array's literals and drops what it cannot read" do
    expect(read(%(probe [:a, "b", c, :"d\\te"]))[:many]).to eq([ "a", "b", "d\te" ])
  end

  # extract_first_symbol reads a call's first argument the way extract_key reads a hash key.
  it "reads a call's first symbol or string as extract_key does, and marks anything else inferred" do
    listener = Class.new(described_class) do
      def on_call_node_enter(node)
        @results << extract_first_symbol(node) if node.name == :probe
      end
    end.new
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener)
      .dispatch(Prism.parse(%(probe :a\nprobe "b"\nprobe NAME\nprobe)).value)
    expect(listener.results).to eq([ :a, :b, RailsAiContext::Confidence::INFERRED, RailsAiContext::Confidence::INFERRED ])
  end

  it "wraps a single literal in an array" do
    expect(read(%(probe :only))[:many]).to eq([ "only" ])
  end

  # SchemaDumper#schema_expression writes a proc default as `-> { "sql" }`, the SQL's own inspect.
  it "reads a proc whose body is one string as the dump writes it, and keeps any other proc as written" do
    listener = Class.new(described_class) do
      def on_call_node_enter(node)
        @results << default_fields(node).slice(:default_source, :default_literal) if node.name == :probe
      end
    end.new
    source = "probe default: -> { 'now()' }\nprobe default: lambda { \"it's\" }\nprobe default: -> { Time.now }\n"
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

    expect(listener.results).to eq([ { default_source: '-> { "now()" }', default_literal: "now()" },
                                     { default_source: %(-> { "it's" }), default_literal: "it's" }, { default_source: "-> { Time.now }" } ])
  end

  it "reads every proc spelling as a proc default, and a named callable as not one" do
    listener = Class.new(described_class) do
      def on_call_node_enter(node)
        @results << default_fields(node)[:default_proc] if node.name == :probe
      end
    end.new
    source = "probe default: -> { 1 }\nprobe default: lambda { 1 }\nprobe default: proc { 1 }\n" \
             "probe default: Proc.new { 1 }\nprobe default: ::Proc.new { 1 }\nprobe default: Clock.new { 1 }\nprobe default: :now"
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)

    expect(listener.results).to eq([ true, true, true, true, true, false, false ])
  end

  describe "keyword options" do
    let(:options_listener) do
      Class.new(described_class) do
        def on_call_node_enter(node)
          return unless node.name == :probe

          @results << { literal: extract_keyword_options(node), source: extract_keyword_sources(node) }
        end
      end
    end

    def options(source)
      listener = options_listener.new
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      listener.results.first
    end

    # A value nested in an option hash used to come back as the marker even
    # when the caller asked for the source.
    it "reads a nested expression as its source, the way a top-level one reads" do
      read = options(%(probe inclusion: { in: proc { Date.parse("1900-01-01").. } }, if: :draft?))

      expect(read[:source]).to eq(inclusion: { in: %(proc { Date.parse("1900-01-01").. }) }, if: :draft?)
      expect(read[:literal]).to eq(inclusion: { in: "[INFERRED]" }, if: :draft?)
    end

    it "reads a nested expression inside an array as its source" do
      read = options(%(probe in: [ "a", SOME_CONST, other_call ]))

      expect(read[:source]).to eq(in: [ "a", "SOME_CONST", "other_call" ])
    end

    it "leaves a nested literal alone" do
      read = options(%(probe length: { maximum: 255, allow_nil: true }))

      expect(read[:source]).to eq(length: { maximum: 255, allow_nil: true })
      expect(read[:source]).to eq(read[:literal])
    end
  end

  describe "a constant reference read through the constants the file writes" do
    let(:constant_listener) do
      Class.new(described_class) do
        include RailsAiContext::Introspectors::Listeners::RoutesWalk

        def on_call_node_enter(node)
          @results << written_value(node.arguments.arguments.first).slice if node.name == :probe
        end
      end
    end

    def probe(source)
      listener = constant_listener.new
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(Prism.parse(source).value)
      listener.results
    end

    # Ruby: a bare name in Ke < Base1 finds Base1::TO before the top level's TO.
    it "looks a bare name up through the superclass of the class it is read in, before the top level" do
      expect(probe(%(TO = "posts#show"\nclass Base1\n  TO = "posts#index"\nend\nclass Ke < Base1\n  probe TO\nend\n))).to eq([ %("posts#index") ])
    end

    # Ruby: Foo::M is Bar::M through Foo's superclass, so Foo::M::X is Bar::M::X.
    it "reads each later segment of a path through the superclasses of the scope before it" do
      source = %(class Bar\n  module M\n    X = "bar"\n  end\nend\nclass Foo < Bar\nend\nprobe Foo::M::X\n)

      expect(probe(source)).to eq([ %("bar") ])
    end
  end

  describe "a node's one-line source" do
    let(:folding_listener) do
      Class.new(described_class) do
        def on_call_node_enter(node)
          @results << one_line_source(node) if node.name == :probe
        end
      end
    end

    # Counts each comment's location reads, so a scan of every comment shows up.
    def counted_comments(comments)
      reads = Hash.new(0)
      wrapped = comments.map do |comment|
        Object.new.tap do |proxy|
          proxy.define_singleton_method(:location) do
            reads[comment] += 1
            comment.location
          end
        end
      end
      [ wrapped, reads ]
    end

    it "cuts only the comments inside the node, reading few of the file's others" do
      source = (1..500).map { |i| "# note #{i}\n" }.join + "probe(a, # inner\n  b)\n" + (1..500).map { |i| "# tail #{i}\n" }.join
      parsed = Prism.parse(source)
      comments, reads = counted_comments(parsed.comments)
      listener = folding_listener.new
      listener.comments = comments
      RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(parsed.value)

      expect(listener.results).to eq([ "probe(a, b)" ])
      expect(reads.size).to be < 50
    end
  end
end
