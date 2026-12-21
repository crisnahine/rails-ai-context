# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::ScopesListener do
  it "detects simple scopes" do
    results = parse_and_dispatch("scope :active, -> { where(active: true) }")
    expect(results.size).to eq(1)
    expect(results.first[:name]).to eq("active")
  end

  it "detects scopes with parameters" do
    results = parse_and_dispatch("scope :by_role, ->(role) { where(role: role) }")
    expect(results.first[:name]).to eq("by_role")
  end

  it "detects multiple scopes" do
    source = <<~RUBY
      scope :active, -> { where(active: true) }
      scope :recent, -> { order(created_at: :desc) }
    RUBY
    results = parse_and_dispatch(source)
    expect(results.map { |s| s[:name] }).to contain_exactly("active", "recent")
  end

  it "includes confidence tag" do
    results = parse_and_dispatch("scope :active, -> { where(active: true) }")
    expect(results.first[:confidence]).to eq("[VERIFIED]").or eq("[INFERRED]")
  end

  it "includes line location" do
    results = parse_and_dispatch("scope :active, -> { where(active: true) }")
    expect(results.first[:location]).to eq(1)
  end

  # `lambda { }` is a call with a block, not a LambdaNode, so the body read
  # as empty and the scope as inferred.
  it "reads the body of a multi-line lambda scope" do
    results = parse_and_dispatch(<<~RUBY)
      scope :published, lambda {
        where(published: true)
          .where("published_at <= ?", Time.current)
      }
    RUBY

    expect(results.first[:body]).to eq(%(where(published: true).where("published_at <= ?", Time.current)))
    expect(results.first[:confidence]).to eq("[VERIFIED]")
  end

  it "reads the parameters of a lambda-call scope" do
    results = parse_and_dispatch("scope :by_role, lambda { |role| where(role: role) }")

    expect(results.first[:required_params]).to eq([ "role" ])
    expect(results.first[:body]).to eq("where(role: role)")
  end

  it "reads the body of a block-form scope" do
    results = parse_and_dispatch("scope :active do where(active: true) end")

    expect(results.first[:body]).to eq("where(active: true)")
  end

  # Folding a body onto one line puts whatever follows a comment behind the
  # `#`, and the entry still claimed to be verified.
  it "drops a comment inside the body before folding it onto one line" do
    results = parse_and_dispatch(<<~RUBY)
      scope :live, -> { where(published: true) # only published
        .order(:id) }
    RUBY

    expect(results.first[:body]).to eq("where(published: true).order(:id)")
    expect(results.first[:confidence]).to eq("[VERIFIED]")
  end

  it "joins a string split by a backslash continuation with one space" do
    source = "scope :unbooked, -> {\n  where('availability = ' \\\n        'COALESCE(x, 0)')\n}"
    results = parse_and_dispatch(source)

    expect(results.first[:body]).to eq("where('availability = ' 'COALESCE(x, 0)')")
  end

  it "folds the lines after a multibyte literal" do
    results = parse_and_dispatch("scope :a, -> {\n  where(n: \"\u00e9\")\n    .order(:y)\n}")

    expect(results.first[:body]).to eq("where(n: \"\u00e9\").order(:y)")
    expect(results.first[:body].encoding).to eq(Encoding::UTF_8)
  end

  it "joins statements after a multibyte literal with a semicolon" do
    results = parse_and_dispatch("scope :b, -> {\n  where(a: \"\u00e9\")\n  where(b: 1).limit(2)\n}")

    expect(results.first[:body]).to eq("where(a: \"\u00e9\"); where(b: 1).limit(2)")
  end

  it "joins a backslash continuation after a multibyte literal" do
    results = parse_and_dispatch("scope :c, -> {\n  where('\u00e9 = ' \\\n        'x').order(:id)\n}")

    expect(results.first[:body]).to eq("where('\u00e9 = ' 'x').order(:id)")
  end

  it "leaves no space in front of a leading-dot continuation" do
    results = parse_and_dispatch("scope :ordered, lambda { where(y: 2)\n  .order(:id) }")

    expect(results.first[:body]).to eq("where(y: 2).order(:id)")
  end

  # The walk is what hands a listener the comments, so the fix is only real
  # if it survives the seam every introspector goes through.
  it "drops the comment through the walk the introspectors use" do
    source = <<~RUBY
      scope :live, -> { where(published: true) # only published
        .order(:id) }
    RUBY

    walked = RailsAiContext::Introspectors::SourceIntrospector
      .walk_source(source, { scopes: described_class })[:scopes]

    expect(walked.first[:body]).to eq("where(published: true).order(:id)")
  end

  # `scope :x, CALLABLE do ... end` passes the body as the callable and the
  # block as an extension, so reporting the block reported the wrong code.
  it "leaves an extension block out of the body when the call passes a callable" do
    results = parse_and_dispatch("scope :recent, RecentQuery do\n  def label\n    \"recent\"\n  end\nend")

    expect(results.first[:body]).to be_nil
    expect(results.first[:confidence]).to eq("[INFERRED]")
  end

  # Folding every newline to a space ran two statements together, so the body
  # read as Ruby the file never wrote and still claimed to be verified.
  describe "a body of more than one statement" do
    it "separates the statements of a not_ready_for_checkout scope" do
      results = parse_and_dispatch(<<~RUBY)
        scope :not_ready_for_checkout, lambda {
          ready_enterprises = Enterprise.default_scoped.ready_for_checkout.
            except(:select).
            select('DISTINCT enterprises.id')

          if ready_enterprises.any?
            where.not(enterprises: { id: ready_enterprises })
          else
            where(nil)
          end
        }
      RUBY

      expect(results.first[:body]).to eq(
        "ready_enterprises = Enterprise.default_scoped.ready_for_checkout.except(:select)." \
        "select('DISTINCT enterprises.id'); if ready_enterprises.any?; " \
        "where.not(enterprises: { id: ready_enterprises }); else where(nil); end"
      )
      expect(Prism.parse("lambda { #{results.first[:body]} }")).to be_success
    end

    it "separates the statements of a due_for_publication scope" do
      results = parse_and_dispatch(<<~RUBY)
        scope :due_for_publication, ->(within_time = 0) {
          cutoff = Time.zone.now + within_time
          scheduled.where(arel_table[:scheduled_publication].lteq(cutoff))
        }
      RUBY

      expect(results.first[:body]).to eq(
        "cutoff = Time.zone.now + within_time; " \
        "scheduled.where(arel_table[:scheduled_publication].lteq(cutoff))"
      )
    end

    # A newline the lexer names NEWLINE still separates nothing where the next
    # line opens with a closing bracket.
    it "opens no statement in front of a closing bracket" do
      results = parse_and_dispatch(<<~RUBY)
        scope :editable_by_producers, ->(enterprises) {
          joins(
            :distributor, line_items: :supplier
          ).where(
            supplier: { id: enterprises }
          )
        }
      RUBY

      expect(results.first[:body]).to eq("joins( :distributor, line_items: :supplier ).where( supplier: { id: enterprises } )")
      expect(Prism.parse("lambda { #{results.first[:body]} }")).to be_success
    end

    it "keeps a case body's branches apart" do
      results = parse_and_dispatch(<<~RUBY)
        scope :by_state, lambda { |state|
          case state
          when :draft
            where(state: "draft")
          else
            all
          end
        }
      RUBY

      expect(results.first[:body]).to eq('case state; when :draft; where(state: "draft"); else all; end')
      expect(Prism.parse("lambda { #{results.first[:body]} }")).to be_success
    end

    # A heredoc's body exists only on its own lines, so there is no one line
    # to fold it onto: folding it produced an unterminated heredoc.
    it "leaves a body carrying a heredoc unfolded" do
      results = parse_and_dispatch(<<~RUBY)
        scope :tagged_with_all, lambda { |tag_ids|
          Array(tag_ids).map(&:to_i).reduce(self) do |result, id|
            result.where(<<~SQL.squish, tag_id: id)
              EXISTS(SELECT 1 FROM taggings WHERE tag_id = :tag_id)
            SQL
          end
        }
      RUBY

      expect(results.first[:body]).to include("\n")
      expect(Prism.parse("lambda { #{results.first[:body]} }")).to be_success
    end

    it "keeps the heredoc's body when the heredoc opens on the body's last line" do
      results = parse_and_dispatch(<<~RUBY)
        scope :with_parents, ->(ids) { where(<<~SQL, ids: ids) }
          id IN (:ids)
          OR id IN (SELECT parent_category_id FROM categories WHERE id IN (:ids))
        SQL
        scope :visible, -> { where(hidden: false) }
      RUBY

      body = results.find { |r| r[:name] == "with_parents" }[:body]
      expect(body).to start_with("where(<<~SQL, ids: ids)\n")
      expect(body).to include("OR id IN (SELECT parent_category_id")
      expect(body).not_to include("visible")
      expect(Prism.parse("lambda { #{body}\n}")).to be_success
    end
  end

  # An authored_by scope can pass SQL as a plain string written across
  # lines; the fold left the newlines inside it and the row ran on.
  it "respells a multi-line string literal on one line, as the same string" do
    results = parse_and_dispatch(<<~'RUBY')
      scope :authored_by, lambda { |user|
        where(
          "EXISTS (
            SELECT 1 FROM edition_authors
            WHERE user_id = ?
          )",
          user.id
        )
      }
    RUBY

    body = results.first[:body]
    expect(body).not_to include("\n")
    expect(body).to include('"EXISTS (\n      SELECT 1 FROM edition_authors')
    strings = []
    collect = ->(n) { n.is_a?(Prism::StringNode) ? strings << n.unescaped : n.compact_child_nodes.each(&collect) }
    collect.call(Prism.parse("lambda { #{body} }").value)
    expect(strings).to include("EXISTS (\n      SELECT 1 FROM edition_authors\n      WHERE user_id = ?\n    )")
  end

  it "respells a single-quoted multi-line literal so it still means the same string" do
    results = parse_and_dispatch("scope :x, -> { where('a\n  b') }")

    expect(results.first[:body]).to eq('where("a\n  b")')
  end

  # The names were nowhere in the answer: the scopes surfaced as class
  # methods, untagged.
  describe "a scope declared in a loop" do
    it "names one scope per element of a constant the file assigns a literal list" do
      results = parse_and_dispatch(<<~RUBY)
        class Notification
          KINDS = %w[order_shipped price_drop].freeze

          KINDS.each do |kind_name|
            scope kind_name.to_sym, -> { where(kind: kind_name) }
          end
        end
      RUBY

      expect(results.map { |s| s.slice(:name, :body, :confidence) }).to eq([
        { name: "order_shipped", body: "where(kind: kind_name)", confidence: "[INFERRED]" },
        { name: "price_drop", body: "where(kind: kind_name)", confidence: "[INFERRED]" }
      ])
    end

    it "reads an inline list and a name built around the element" do
      results = parse_and_dispatch(<<~RUBY)
        %i[draft live].each { |state| scope :"\#{state}_only", -> { where(state: state) } }
        %w[a b].each_with_index { |letter, i| scope "by_\#{letter}", -> { where(letter: letter) } }
      RUBY

      expect(results.map { |s| s[:name] }).to eq(%w[draft_only live_only by_a by_b])
    end

    it "names nothing it cannot read the list or the name of" do
      results = parse_and_dispatch(<<~RUBY)
        Kind.all.each { |kind| scope kind.name, -> { where(kind: kind) } }
        STATES.each { |state| scope state, -> { where(state: state) } }
      RUBY

      expect(results).to be_empty
    end
  end

  # docs/INTROSPECTORS.md: a section raises and Introspector#call records the
  # error. A swallowed failure read as a scope with no body and no params.
  it "lets a failure reading the scope body raise" do
    allow_any_instance_of(described_class).to receive(:one_line_source).and_raise(ArgumentError, "unreadable body")

    expect { parse_and_dispatch("scope :active, -> { where(active: true) }") }
      .to raise_error(ArgumentError, "unreadable body")
  end
end
