# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::PerformanceCheck do
  describe ".call" do
    let(:performance_data) do
      {
        n_plus_one_risks: [
          { model: "Post", association: "comments", controller: "app/controllers/posts_controller.rb",
            action: "index", risk: "high",
            suggestion: "Add .includes(:comments) to the Post query to avoid N+1 queries" },
          { model: "User", association: "comments", controller: "app/controllers/users_controller.rb",
            action: "index", risk: "medium",
            suggestion: "User query has preloading but missing :comments - add it to the includes list" },
          { model: "Post", association: "tags", controller: "app/controllers/posts_controller.rb",
            action: "show", risk: "low",
            suggestion: "tags is preloaded - no action needed" }
        ],
        missing_counter_cache: [],
        missing_fk_indexes: [
          { table: "comments", column: "user_id", suggestion: "add_index :comments, :user_id" },
          { table: "comments", column: "post_id", suggestion: "add_index :comments, :post_id" }
        ],
        model_all_in_controllers: [
          { controller: "app/controllers/posts_controller.rb", model: "Post",
            suggestion: "Post.all loads all records into memory. Consider pagination or scoping." }
        ],
        eager_load_candidates: [
          { model: "Post", associations: %w[comments tags],
            suggestion: "Consider eager loading when rendering Post with associations: comments, tags" }
        ],
        summary: {
          total_issues: 7, n_plus_one_risks: 3, missing_counter_cache: 0,
          missing_fk_indexes: 2, model_all_in_controllers: 1, eager_load_candidates: 1
        }
      }
    end

    before do
      allow(described_class).to receive(:cached_context).and_return({
        performance: performance_data,
        models: { "Post" => {}, "User" => {}, "Comment" => {} }
      })
    end

    # The summary labels and the detail headings are spelled differently on
    # purpose, so they are pinned separately.
    it "labels every summary count" do
      text = described_class.call(detail: "summary").content.first[:text]

      expect(text).to include("- N+1 risks: 3 (1 high, 1 medium, 1 low)")
      expect(text).to include("- Missing counter_cache: 0")
      expect(text).to include("- Missing FK indexes: 2")
      expect(text).to include("- Model.all in controllers: 1")
      expect(text).to include("- Eager load candidates: 1")
    end

    it "names the database a finding is in, and each database it did not check" do
      performance_data[:missing_fk_indexes] << { table: "page_views", column: "user_id", database: "analytics", suggestion: "add_index :page_views, :user_id" }
      performance_data[:unchecked_databases] = [ { name: "reporting", reason: "db/reporting_schema.rb is not on disk" } ]

      %w[summary standard].each do |detail|
        text = described_class.call(detail: detail).content.first[:text]
        expect(text).to include("**Not checked:** reporting (db/reporting_schema.rb is not on disk)")
      end
      expect(described_class.call(detail: "standard").content.first[:text]).to include("- **page_views** (analytics database)\n  add_index :page_views, :user_id")
    end

    it "says the key order it assumed for a replayed schema, in the summary too" do
      performance_data[:assumed_key_order] = "1 table whose remove_foreign_key with no column took the key MySQL lists first (assuming MySQL; MariaDB lists another first)"

      %w[summary standard].each do |detail|
        expect(described_class.call(detail: detail).content.first[:text])
          .to include("**Assumed:** 1 table whose remove_foreign_key with no column took the key MySQL lists first (assuming MySQL; MariaDB lists another first); a foreign key finding on it may name the other key\n")
      end
    end

    it "says a database it did not check is one only another environment configures" do
      performance_data[:unchecked_databases] = [ { name: "warehouse", reason: "db/warehouse_schema.rb is not on disk" } ]
      allow(described_class).to receive(:cached_context).and_return(
        performance: performance_data, models: {},
        multi_database: { databases: [ { name: "primary" }, { name: "warehouse", environments: %w[production] } ] }
      )

      expect(described_class.call(detail: "summary").content.first[:text])
        .to include("**Not checked:** warehouse (production only, db/warehouse_schema.rb is not on disk)\n")
    end

    it "says a finding's database is one only another environment configures" do
      performance_data[:missing_fk_indexes] << { table: "jobs", column: "batch_id", database: "queue", suggestion: "add_index :jobs, :batch_id" }
      allow(described_class).to receive(:cached_context).and_return(
        performance: performance_data, models: {},
        multi_database: { databases: [ { name: "primary" }, { name: "queue", environments: %w[production] } ] }
      )

      expect(described_class.call(detail: "standard").content.first[:text]).to include("- **jobs** (queue database, production only)\n  add_index :jobs, :batch_id")
    end

    it "heads every detail section" do
      text = described_class.call(detail: "standard").content.first[:text]

      expect(text.scan(/^## .*/)).to eq([
        "## N+1 Query Risks (3) (1 high, 1 medium, 1 low)",
        "## Missing FK Indexes (2)",
        "## Model.all in Controllers (1)",
        "## Eager Load Candidates (1)"
      ])
    end

    it "renders one category at a time" do
      text = described_class.call(category: "indexes").content.first[:text]

      expect(text.scan(/^## .*/)).to eq([ "## Missing FK Indexes (2)" ])
    end

    it "accepts a plural lower-case model name" do
      response = described_class.call(model: "posts")
      text = response.content.first[:text]
      expect(text).not_to include("not found")
      expect(text).to include("includes(:comments)")
    end

    it "returns standard detail with suggestions" do
      response = described_class.call(detail: "standard")
      text = response.content.first[:text]
      expect(text).to include("includes(:comments)")
      expect(text).to include("pagination")
    end

    it "renders risk badges" do
      response = described_class.call(category: "n_plus_one")
      text = response.content.first[:text]
      expect(text).to include("[HIGH]")
      expect(text).to include("[MEDIUM]")
      expect(text).to include("[low]")
    end

    it "sorts N+1 risks high-first" do
      response = described_class.call(category: "n_plus_one")
      text = response.content.first[:text]
      high_pos = text.index("[HIGH]")
      medium_pos = text.index("[MEDIUM]")
      low_pos = text.index("[low]")
      expect(high_pos).to be < medium_pos
      expect(medium_pos).to be < low_pos
    end

    it "keeps N+1 risks of one level in the order they were found" do
      performance_data[:n_plus_one_risks] = (1..24).map do |i|
        { model: format("M%02d", i), association: "things", risk: %w[high medium low][i % 3] }
      end

      text = described_class.call(category: "n_plus_one").content.first[:text]
      expected = [ 0, 1, 2 ].flat_map { |r| (1..24).select { |i| i % 3 == r }.map { |i| format("M%02d", i) } }
      expect(text.scan(/\*\*(M\d\d)\*\*/).flatten).to eq(expected)
    end

    it "shows association name with model in N+1 section" do
      response = described_class.call(category: "n_plus_one")
      text = response.content.first[:text]
      expect(text).to include("**Post**.comments")
      expect(text).to include("**User**.comments")
    end

    it "filters by model name for model-keyed items" do
      response = described_class.call(model: "Post")
      text = response.content.first[:text]
      expect(text).to include("Post")
      expect(text).not_to include("**User**")
    end

    it "filters by model name and matches table-keyed items" do
      response = described_class.call(model: "Comment", detail: "standard")
      text = response.content.first[:text]
      expect(text).to include("comments")
    end

    it "matches a table-keyed finding by the table the model names with self.table_name" do
      allow(described_class).to receive(:cached_context).and_return({
        performance: performance_data,
        models: { "Post" => {}, "Tagging" => { table_name: "comments" } }
      })
      text = described_class.call(model: "Tagging", category: "indexes").content.first[:text]

      expect(text).to include("**Total issues found:** 2")
      expect(text).to include("add_index :comments, :user_id")
    end

    it "filters by category" do
      response = described_class.call(category: "indexes")
      text = response.content.first[:text]
      expect(text).to include("FK Indexes")
      expect(text).not_to include("N+1")
    end

    it "shows the call site with the risk" do
      response = described_class.call(detail: "standard", category: "n_plus_one")
      text = response.content.first[:text]
      expect(text).to include("**Post**.comments (app/controllers/posts_controller.rb#index)")
    end

    # Two call sites on one association are two findings. Printed without the
    # call site they read as one line repeated, and the header's count then
    # counts rows the reader cannot tell apart.
    it "tells two call sites on the same association apart at standard detail" do
      performance_data[:n_plus_one_risks] << {
        model: "Post", association: "comments", controller: "app/controllers/admin/posts_controller.rb",
        action: "show", risk: "high",
        suggestion: "Add .includes(:comments) to the Post query to avoid N+1 queries"
      }

      response = described_class.call(detail: "standard", category: "n_plus_one")
      lines = response.content.first[:text].lines.grep(/^- \[/).map(&:strip)

      expect(lines.size).to eq(4)
      expect(lines.uniq.size).to eq(4)
    end

    # An N+1 row already carries its whole call site at standard, so full
    # has nothing to add there; the other sections gain their fields.
    it "prints the same N+1 rows at full as at standard" do
      full = described_class.call(detail: "full", category: "n_plus_one").content.first[:text]
      standard = described_class.call(detail: "standard", category: "n_plus_one").content.first[:text]
      expect(full).to eq(standard)
    end

    it "adds the column behind an index finding at full detail only" do
      full = described_class.call(detail: "full", category: "indexes").content.first[:text]
      standard = described_class.call(detail: "standard", category: "indexes").content.first[:text]
      expect(full).to include("  Column: user_id")
      expect(standard).not_to include("Column:")
    end

    it "includes risk counts in N+1 section header" do
      response = described_class.call(category: "n_plus_one")
      text = response.content.first[:text]
      expect(text).to include("N+1 Query Risks (3)")
      expect(text).to include("1 high")
    end

    it "does not claim the app looks good when a category filter hides issues elsewhere" do
      response = described_class.call(category: "counter_cache")
      text = response.content.first[:text]
      expect(text).to include("No issues found in category 'counter_cache'")
      expect(text).not_to include("Your app looks good!")
    end

    it "counts only what both the model and the category filter keep" do
      text = described_class.call(model: "Post", category: "indexes").content.first[:text]

      expect(text).to include("**Total issues found:** 0")
      expect(text).to include("No issues found for Post in category 'indexes'")
    end

    it "counts in the total the same rows the sections print" do
      text = described_class.call(model: "Post", detail: "standard").content.first[:text]
      total = text[/\*\*Total issues found:\*\* (\d+)/, 1].to_i
      headed = text.scan(/^## .*?\((\d+)\)/).flatten.sum(&:to_i)

      expect(total).to be > 0
      expect(headed).to eq(total)
    end

    it "lists in summary only the categories the filter keeps" do
      text = described_class.call(model: "Post", category: "model_all", detail: "summary").content.first[:text]

      expect(text).to include("**Total issues found:** 1")
      expect(text.scan(/^- .*/)).to eq([ "- Model.all in controllers: 1" ])
    end

    it "shows the unqualified good-news message only with no filters and zero issues" do
      allow(described_class).to receive(:cached_context).and_return({
        performance: {
          n_plus_one_risks: [], missing_counter_cache: [], missing_fk_indexes: [],
          model_all_in_controllers: [], eager_load_candidates: []
        },
        models: {}
      })

      response = described_class.call
      text = response.content.first[:text]
      expect(text).to include("No performance issues detected. Your app looks good!")
    end

    it "does not claim the app looks good when a database was not checked" do
      allow(described_class).to receive(:cached_context).and_return({
        performance: {
          n_plus_one_risks: [], missing_counter_cache: [], missing_fk_indexes: [],
          model_all_in_controllers: [], eager_load_candidates: [],
          unchecked_databases: [ { name: "reporting", reason: "db/reporting_schema.rb is not on disk" } ]
        },
        models: {}
      })

      text = described_class.call.content.first[:text]
      expect(text).to include("No performance issues detected in the databases checked.")
      expect(text).not_to include("Your app looks good!")
    end

    it "handles N+1 items without risk field gracefully" do
      # Backward compatibility: old-format data without risk field
      performance_data[:n_plus_one_risks] = [
        { model: "Post", association: "comments", controller: "app/controllers/posts_controller.rb",
          suggestion: "Add .includes(:comments)" }
      ]
      response = described_class.call(category: "n_plus_one")
      text = response.content.first[:text]
      expect(text).to include("**Post**.comments")
    end
  end
end
