# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::NodeSource do
  def call_node(source)
    Prism.parse(source).value.statements.body.first
  end

  it "keeps a heredoc's body, which the node's own slice stops before" do
    node = call_node(<<~RUBY)
      where(<<~SQL, id)
        state = 'open'
      SQL
    RUBY

    expect(node.slice).not_to include("state = 'open'")
    expect(described_class.text(node)).to include("where(<<~SQL, id)")
    expect(described_class.text(node)).to include("state = 'open'")
  end

  it "slices a text with the same offsets in place of the parsed source, heredoc body included" do
    source = "where(id, # note\n      <<~SQL)\n  state = 'open'\nSQL\n"
    node = call_node(source)
    blanked = RailsAiContext::RubySource.without_comments_bytes(source)

    text = described_class.text(node, blanked)
    expect(text).not_to include("note")
    expect(text).to include("<<~SQL)")
    expect(text).to include("state = 'open'")
  end

  it "slices the right bytes after a multibyte comment" do
    source = "# Größe ✓\nwhere(id, # niño\n      <<~SQL)\n  state = 'open'\nSQL\n"
    node = call_node(source)

    text = described_class.text(node, RailsAiContext::RubySource.without_comments_bytes(source))
    expect(text).to start_with("where(id,")
    expect(text).not_to include("niño")
    expect(text).to include("<<~SQL)", "state = 'open'")
  end

  it "keeps the body of a heredoc the file never closes" do
    node = call_node("where(<<~SQL, id)\n  state = 'open'\n")

    expect(described_class.text(node)).to include("state = 'open'")
  end

  it "answers the slice when the node opens no heredoc" do
    node = call_node("where(state: 'open')")

    expect(described_class.text(node)).to eq("where(state: 'open')")
  end

  it "keeps every heredoc body a node opens" do
    node = call_node(<<~RUBY)
      pair(<<~A, <<~B)
        first
      A
        second
      B
    RUBY

    text = described_class.text(node)
    expect(text).to include("first")
    expect(text).to include("second")
  end
end
