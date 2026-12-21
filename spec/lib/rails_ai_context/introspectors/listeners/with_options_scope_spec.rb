# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::WithOptionsScope do
  # The module prepends its own handlers, so a listener with a leave hook of
  # its own only keeps it if the prepended one passes the event on.
  let(:listener_class) do
    Class.new(RailsAiContext::Introspectors::Listeners::BaseListener) do
      include RailsAiContext::Introspectors::Listeners::WithOptionsScope

      def on_call_node_enter(node)
        @results << [ :enter, node.name ] if node.name == :probe
      end

      def on_call_node_leave(node)
        @results << [ :leave, node.name ] if node.name == :probe
      end
    end
  end

  def run(source)
    listener = listener_class.new
    result = Prism.parse(source)
    listener.comments = result.comments
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(result.value)
    listener.results
  end

  it "passes the leave event on to the listener's own hook" do
    expect(run("probe :x")).to eq([ [ :enter, :probe ], [ :leave, :probe ] ])
  end

  it "passes the leave event on for a call inside a with_options block and one after it" do
    results = run(<<~RUBY)
      with_options on: :create do
        probe :x
      end
      probe :y
    RUBY

    expect(results.count { |event, _| event == :leave }).to eq(2)
  end

  it "closes its own scope on the call that opened it" do
    scoped = Class.new(listener_class) do
      def on_call_node_enter(node)
        super
        @results << [ node.arguments.arguments.first.unescaped, scope_options(nil) ] if node.name == :probe
      end
    end
    listener = scoped.new
    result = Prism.parse(<<~RUBY)
      with_options on: :create do
        probe :x
      end
      probe :y
    RUBY
    listener.comments = result.comments
    RailsAiContext::Introspectors::ListenerRegistration.dispatcher_for(listener).dispatch(result.value)
    options = listener.results.select { |row| row.first.is_a?(String) }.to_h

    expect(options["x"]).not_to be_empty
    expect(options["y"]).to eq({})
  end
end
