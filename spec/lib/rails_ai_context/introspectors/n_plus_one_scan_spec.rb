# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require "open3"

RSpec.describe RailsAiContext::Introspectors::NPlusOneScan do
  def risks_in(files, models)
    Dir.mktmpdir do |dir|
      write_files(dir, files)
      described_class.new(dir, models, locales: nil).call
    end
  end

  let(:models) do
    {
      "Post" => { associations: [ { name: "user", type: "belongs_to" } ] },
      "User" => { associations: [ { name: "posts", type: "has_many" } ] }
    }
  end

  # ActionView reads the strict locals up to the `)` that closes the comment, so a call in a default does not end it.
  it "reads a strict locals default written after a default that calls a method" do
    risks = risks_in({
      "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n",
      "app/views/posts/index.html.erb" => "<%= render partial: \"posts/card\", collection: @posts, as: :post %>\n",
      "app/views/posts/_card.html.erb" => "<%# locals: (post:, heading: t(\".heading\"), show_author: false) -%>\n" \
                                          "<% if show_author %><%= post.user.name %><% end %>\n"
    }, models)

    expect(risks).to be_empty
  end

  it "grades a collection a branch picks by what every branch preloads" do
    risk_for = lambda do |query|
      risks_in({
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = #{query}\n  end\nend\n",
        "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><%= post.user.name %><% end %>\n"
      }, models).map { |r| r[:risk] }
    end

    expect(risk_for.call("params[:all] ? Post.all : Post.includes(:user)")).to eq([ "high" ])
    expect(risk_for.call("params[:all] ? Post.includes(:user).order(:id) : Post.includes(:user)")).to eq([ "low" ])
    expect(risk_for.call("params[:all] ? Post.preload(:posts) : Post.includes(:user)")).to eq([ "medium" ])
    expect(risk_for.call("Post.where(title: \"日本語\").includes(:user)")).to eq([ "low" ])
  end

  it "keeps an association every branch preloads, however each branch spells it" do
    nested = models.merge(
      "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
      "Comment" => { associations: [ { name: "user", type: "belongs_to" } ] }
    )
    risk_for = lambda do |query|
      risks_in({
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = #{query}\n  end\nend\n",
        "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><% post.comments.each do |comment| %><%= comment.user.name %><% end %><% end %>\n"
      }, nested).map { |r| [ r[:association], r[:risk] ] }
    end

    expect(risk_for.call("params[:all] ? Post.includes(comments: :user) : Post.includes(:comments)")).to eq([ %w[comments low], %w[user high] ])
    expect(risk_for.call("params[:all] ? Post.includes(:comments) : Post.includes(\"comments\")")).to eq([ %w[comments low], %w[user high] ])
    expect(risk_for.call("params[:all] ? Post.includes(comments: [:user, :post]) : Post.includes(\"comments\" => :user)")).to eq([ %w[comments low], %w[user low] ])
  end

  it "renders a localized template's partial in the template's own format" do
    risks = risks_in({
      "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n",
      "app/views/posts/index.fr.text.erb" => "<%= render partial: \"posts/card\", collection: @posts, as: :post %>\n",
      "app/views/posts/_card.html.erb" => "<%= post.id %>\n",
      "app/views/posts/_card.text.erb" => "<%= post.user.name %>\n"
    }, models)

    expect(risks.map { |r| r.values_at(:model, :association, :view) }).to eq([ [ "Post", "user", "posts/_card.text.erb" ] ])
  end

  it "renders the partial in a format the app registers itself before a partial that names no format" do
    Mime::Type.register("application/vnd.ms-excel", :xls)
    risks = risks_in({
      "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.all\n  end\nend\n",
      "app/views/posts/index.xls.erb" => "<%= render partial: \"posts/card\", collection: @posts, as: :post %>\n",
      "app/views/posts/_card.erb" => "<%= post.id %>\n",
      "app/views/posts/_card.xls.erb" => "<%= post.user.name %>\n"
    }, models)

    expect(risks.map { |r| r.values_at(:model, :association, :view) }).to eq([ [ "Post", "user", "posts/_card.xls.erb" ] ])
  ensure
    Mime::Type.unregister(:xls)
  end

  it "does not read a word inside a scope's SQL string as a call to the scope of that name" do
    scoped = models.merge("Post" => models["Post"].merge(scopes: [
      { name: "recent", body: "where(\"source = 'syndicated'\")" }, { name: "syndicated", body: "includes(:user)" }
    ]))

    risks = risks_in({
      "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.recent\n  end\nend\n",
      "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><%= post.user.name %><% end %>\n"
    }, scoped)

    expect(risks.map { |r| r.values_at(:model, :association, :risk) }).to eq([ [ "Post", "user", "high" ] ])
  end

  it "reads a single record's association against what that record's own query preloads for it" do
    nested = {
      "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
      "Comment" => { associations: [ { name: "user", type: "belongs_to" }, { name: "post", type: "belongs_to" } ] },
      "User" => { associations: [] }
    }
    risk_for = lambda do |query|
      risks_in({
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def show\n    @post = #{query}\n  end\nend\n",
        "app/views/posts/show.html.erb" => "<% @post.comments.each do |comment| %><%= comment.user.name %><% end %>\n"
      }, nested).find { |r| r[:model] == "Comment" && r[:association] == "user" }&.dig(:risk)
    end

    expect(risk_for.call("Post.includes(:comments).find(params[:id])")).to eq("high")
    expect(risk_for.call("Post.includes(comments: :user).find(params[:id])")).not_to eq("high")
  end

  it "reads a nested loop record's association against what the outer query preloads for that level" do
    nested = {
      "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
      "Comment" => { associations: [ { name: "user", type: "belongs_to" }, { name: "post", type: "belongs_to" } ] },
      "User" => { associations: [] }
    }
    risk_for = lambda do |query|
      risks_in({
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = #{query}\n  end\nend\n",
        "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><% post.comments.each do |comment| %><%= comment.user.name %><% end %><% end %>\n"
      }, nested).find { |r| r[:model] == "Comment" && r[:association] == "user" }[:risk]
    end

    expect(risk_for.call("Post.includes(:user, :comments)")).to eq("high")
    expect(risk_for.call("Post.includes(comments: :user)")).to eq("low")
    expect(risk_for.call("Post.includes(:user, comments: [ :post, :user ])")).to eq("low")
  end

  describe "a query written on a preloaded association" do
    let(:nested) do
      {
        "Post" => { associations: [ { name: "user", type: "belongs_to" }, { name: "comments", type: "has_many" } ] },
        "Comment" => { associations: [ { name: "user", type: "belongs_to" }, { name: "post", type: "belongs_to" } ] },
        "User" => { associations: [] }
      }
    end

    def risks_for(action, query, view)
      risks_in({
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def #{action}\n    #{query}\n  end\nend\n",
        "app/views/posts/#{action}.html.erb" => "#{view}\n"
      }, nested).to_h { |r| [ "#{r[:model]}.#{r[:association]}", r.values_at(:risk, :suggestion) ] }
    end

    # Rails runs a new query for `@post.comments.order(:id)`, and the records it loads carry none of the owner's preloads.
    it "grades a single record's association by its own chain once a query method follows" do
      query = "@post = Post.includes(comments: :user).find(params[:id])"
      user_risk = lambda do |walked|
        risks_for("show", query, "<% #{walked} do |comment| %><%= comment.user.name %><% end %>")["Comment.user"]&.first
      end

      expect(user_risk.call("@post.comments.order(:id).each")).to eq("high")
      expect(user_risk.call("@post.comments.where(approved: true).each")).to eq("high")
      expect(user_risk.call("@post.comments.reverse_order.each")).to eq("high")
      expect(user_risk.call("@post.comments.order(:id).includes(:user).each")).to eq("low")
      expect(user_risk.call("@post.comments.reverse.each")).to eq("low")
      expect(user_risk.call("@post.comments.select { |c| c.user_id }.each")).to eq("low")

      picked = risks_for("show", "#{query}\n    @comments = params[:all] ? @post.comments : @post.comments.to_a",
                         "<% @comments.order(:id).each do |comment| %><%= comment.user.name %><% end %>")
      expect(picked["Comment.user"].first).to eq("high")
    end

    it "grades a loop record's association by its own chain once a query method follows, and the association as a query per record" do
      risks = risks_for("index", "@posts = Post.includes(comments: :user)",
                        "<% @posts.each do |post| %><% post.comments.order(:id).each do |comment| %><%= comment.user.name %><% end %><% end %>")

      expect(risks["Comment.user"].first).to eq("high")
      expect(risks["Post.comments"]).to eq([ "high", "`.comments.order` runs a query for each Post, preloaded or not: " \
                                                     "sort or filter the preloaded records in Ruby, or preload a scoped association" ])
    end

    # Enumerable and the Array methods Relation hands to its records read the loaded target, block or not.
    it "keeps every read of the loaded records graded by the preloads" do
      reads = [
        "post.comments.in_groups_of(3) do |row| row end", "post.comments.each_slice(2) { |pair| pair }",
        "post.comments.reverse_each { |c| c }", "post.comments.each.with_index { |c, i| c }",
        "post.comments.each_with_index.map { |c, i| c }", "post.comments.inject(0) { |sum, c| sum + c.id }",
        "post.comments.reduce(:+)", "post.comments[0]", "post.comments.sort { |a, b| a.id <=> b.id }",
        "post.comments.each_cons(2) { |a, b| a }", "post.comments.uniq", "post.comments.map(&:id)",
        "post.comments.select(&:approved?)", "post.comments.find { |c| c.id == 1 }", "post.comments.group_by(&:post_id)"
      ]
      reads.each do |read|
        risks = risks_for("index", "@posts = Post.includes(comments: :user)", "<% @posts.each do |post| %><% #{read} %><% end %>")

        expect([ read, risks["Post.comments"]&.first ]).to eq([ read, "low" ])
      end
    end

    it "keeps the nested preloads on records a read hands on" do
      risks = risks_for("show", "@post = Post.includes(comments: :user).find(params[:id])",
                        "<% @post.comments.sort { |a, b| a.id <=> b.id }.each do |comment| %><%= comment.user.name %><% end %>")

      expect(risks["Comment.user"].first).to eq("low")
    end

    it "grades a scope, a class method, a finder or a select of columns on the association as a query per record" do
      models = nested.merge("Comment" => nested["Comment"].merge(scopes: [ { name: "approved", body: "where(approved: true)" } ],
                                                                 class_methods: [ "recent" ]))
      {
        "post.comments.approved.each { |c| c }" => "approved", "post.comments.recent.each { |c| c }" => "recent",
        "post.comments.find(params[:id])" => "find", "post.comments.select(:id).each { |c| c }" => "select",
        "post.comments.reload.each { |c| c }" => "reload", "post.comments.all.each { |c| c }" => "all",
        "post.comments.reverse_order.each { |c| c }" => "reverse_order", "post.comments.find_by_body(\"x\")" => "find_by_body",
        "post.comments.find_by_id!(1)" => "find_by_id!", "post.comments.load_async.each { |c| c }" => "load_async",
        "post.comments.sum(:id)" => "sum", "post.comments.exists?" => "exists?"
      }.each do |call, name|
        risk = risks_in({
          "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.includes(comments: :user)\n  end\nend\n",
          "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><% #{call} %><% end %>\n"
        }, models).find { |r| r[:model] == "Post" && r[:association] == "comments" }

        expect([ call, risk&.dig(:risk), risk&.dig(:suggestion)&.start_with?("`.comments.#{name}` runs a query") ]).to eq([ call, "high", true ])
      end
    end

    it "keeps the nested preloads only on records a read hands on" do
      user_risk = lambda do |walked|
        risks_for("index", "@posts = Post.includes(comments: :user)",
                  "<% @posts.each do |post| %><% #{walked} do |comment| %><%= comment.user.name %><% end %><% end %>")["Comment.user"]
      end

      expect(user_risk.call("post.comments.reverse_order.each")).to eq([ "high", "Add .includes(:user) to the Comment query to avoid N+1 queries" ])
      expect(user_risk.call("post.comments.all.each")&.first).to eq("high")
      expect(user_risk.call("post.comments.to_a.each")&.first).to eq("low")
    end

    # Rails 7.1 batches a loaded relation's own records.
    it "grades a batch on a loaded association by the app's Rails version" do
      batch_risk = lambda do |version|
        allow(RailsAiContext::Introspectors::RailsVersion).to receive(:of).and_return(version)
        risks_for("index", "@posts = Post.includes(comments: :user)",
                  "<% @posts.each do |post| %><% post.comments.find_each do |comment| %><%= comment.user.name %><% end %><% end %>")
          .transform_values(&:first)
      end

      expect(batch_risk.call("7.0.10")).to eq("Post.comments" => "high", "Comment.user" => "high")
      expect(batch_risk.call("7.1.0")).to eq("Post.comments" => "low", "Comment.user" => "low")
    end

    it "says a call it cannot place may run a query, and never that no action is needed" do
      %w[page(params[:page]) kept decorate].each do |call|
        risks = risks_for("index", "@posts = Post.includes(comments: :user)",
                          "<% @posts.each do |post| %><% post.comments.#{call}.each { |c| c } %><% end %>")
        name = call[/\A\w+/]

        expect([ call, risks["Post.comments"] ]).to eq([ call, [ "medium", "`.comments.#{name}` may run a query for each Post: " \
                                                                           "a scope or class method of Comment runs one even when :comments is preloaded" ] ])
      end
    end

    it "keeps the preload advice for a call it cannot place when the grade stands without it" do
      expect(risks_for("index", "@posts = Post.all", "<% @posts.each do |post| %><% post.comments.decorate.each { |c| c } %><% end %>")["Post.comments"])
        .to eq([ "high", "Add .includes(:comments) to the Post query to avoid N+1 queries" ])
      expect(risks_for("index", "@posts = Post.includes(:user)", "<% @posts.each do |post| %><% post.comments.decorate.each { |c| c } %><% end %>")["Post.comments"])
        .to eq([ "medium", "Post query has preloading but missing :comments - add it to the includes list" ])
    end

    # A call ActiveSupport adds to Enumerable or Object reads the loaded records, whether or not the scanning process loaded it.
    it "grades a read ActiveSupport adds the same in a process that never loaded it" do
      calls = %i[index_by index_with compact_blank exclude? including in? presence_in try to_json to_param to_query]
      lib = File.expand_path("../../../../lib", __dir__)
      script = "require \"rails_ai_context\"; print %i[#{calls.join(" ")}].map { |name| " \
               "RailsAiContext::Introspectors::NPlusOneScan.relation_call(name, \"8.0.5\").inspect }.join(\" \")"
      out, err, status = Open3.capture3(RbConfig.ruby, "-I", lib, "-e", script)

      expect([ status.success?, err ]).to eq([ true, "" ])
      expect(calls.zip(out.split)).to eq(calls.map { |name| [ name, ":read" ] })
      expect(calls.map { |name| described_class.relation_call(name, "8.0.5") }).to all(eq(:read))
    end

    it "grades a read of the loaded records through ActiveSupport as preloaded" do
      %w[index_by(&:id) index_with(&:id) compact_blank to_json].each do |call|
        risks = risks_for("index", "@posts = Post.includes(comments: :user)", "<% @posts.each do |post| %><% post.comments.#{call} %><% end %>")

        expect([ call, risks["Post.comments"] ]).to eq([ call, [ "low", "comments is preloaded - no action needed" ] ])
      end
    end

    # A copy of a relation is reset, so it loads its records again.
    it "grades a copy of a preloaded association as a query" do
      %w[dup clone deep_dup].each do |call|
        risks = risks_for("index", "@posts = Post.includes(:comments)", "<% @posts.each do |post| %><% post.comments.#{call}.each { |c| c } %><% end %>")

        expect([ call, risks["Post.comments"]&.first ]).to eq([ call, "high" ])
      end
    end

    # A target class the scan has no record of is neither a read nor a query it can vouch for, on either tier.
    it "says a call it cannot place on an association to an unscanned class may run a query, naming the class" do
      tags = { "Post" => { associations: [ { name: "tags", type: "has_many", class_name: "Vendor::Tag" } ] } }
      [ false, true ].each do |booted|
        risk = Dir.mktmpdir do |dir|
          write_files(dir, {
            "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index\n    @posts = Post.includes(:tags)\n  end\nend\n",
            "app/views/posts/index.html.erb" => "<% @posts.each do |post| %><% post.tags.page(1).each { |t| t } %><% end %>\n"
          })
          described_class.new(dir, tags, locales: nil, booted: booted).call.first&.values_at(:risk, :suggestion)
        end

        expect([ booted, risk ]).to eq([ booted, [ "medium", "`.tags.page` may run a query for each Post: " \
                                                             "a scope or class method of Vendor::Tag runs one even when :tags is preloaded" ] ])
      end
    end

    it "asks the booted model whether a call it cannot place is a scope or class method" do
      stub_const("Forum", Class.new(ActiveRecord::Base) { self.table_name = "rac_forums" })
      stub_const("Topic", Class.new(ActiveRecord::Base) { self.table_name = "rac_topics" })
      Topic.scope(:page, ->(n) { limit(n) })
      forums = { "Forum" => { associations: [ { name: "topics", type: "has_many" } ] }, "Topic" => { associations: [] } }
      booted = lambda do |call|
        Dir.mktmpdir do |dir|
          write_files(dir, {
            "app/controllers/forums_controller.rb" => "class ForumsController < ApplicationController\n  def index\n    @forums = Forum.includes(:topics)\n  end\nend\n",
            "app/views/forums/index.html.erb" => "<% @forums.each do |forum| %><% forum.topics.#{call}.each { |t| t } %><% end %>\n"
          })
          described_class.new(dir, forums, booted: true, locales: nil).call.first&.values_at(:risk, :suggestion)
        end
      end

      expect(booted.call("page(1)")).to eq([ "high", "`.topics.page` runs a query for each Forum, preloaded or not: " \
                                                     "sort or filter the preloaded records in Ruby, or preload a scoped association" ])
      expect(booted.call("decorate")).to eq([ "low", "topics is preloaded - no action needed" ])
      %w[index_by(&:id) index_with(&:id) compact_blank].each { |read| expect([ read, booted.call(read)&.first ]).to eq([ read, "low" ]) }
    end

    # A gem that defines a name on both the association proxy and the model class, as a decorator gem does for
    # `decorate`, answers it from the proxy, over the loaded records.
    it "grades a call the booted association proxy defines itself as a read, even when the model class defines it too" do
      stub_const("Forum", Class.new(ActiveRecord::Base) { self.table_name = "rac_forums" })
      stub_const("Topic", Class.new(ActiveRecord::Base) { self.table_name = "rac_topics" })
      Topic.define_singleton_method(:decorate) { all }
      proxy = ActiveRecord::Associations::CollectionProxy
      allow(proxy).to receive(:public_method_defined?).and_call_original
      allow(proxy).to receive(:public_method_defined?).with(:decorate).and_return(true)
      forums = { "Forum" => { associations: [ { name: "topics", type: "has_many" } ] }, "Topic" => { associations: [] } }
      risk = Dir.mktmpdir do |dir|
        write_files(dir, {
          "app/controllers/forums_controller.rb" => "class ForumsController < ApplicationController\n  def index\n    @forums = Forum.includes(:topics)\n  end\nend\n",
          "app/views/forums/index.html.erb" => "<% @forums.each do |forum| %><% forum.topics.decorate.each { |t| t } %><% end %>\n"
        })
        described_class.new(dir, forums, locales: nil, booted: true).call.first&.values_at(:risk, :suggestion)
      end

      expect(risk).to eq([ "low", "topics is preloaded - no action needed" ])
    end

    it "keeps an association walked from its loaded records graded by the preloads" do
      risks = risks_for("index", "@posts = Post.includes(comments: :user)",
                        "<% @posts.each do |post| %><% post.comments.reverse.each do |comment| %><%= comment.user.name %><% end %>" \
                        "<%= post.comments.size %><%= post.comments.first&.id %><% end %>")

      expect(risks.transform_values(&:first)).to eq("Post.comments" => "low", "Comment.user" => "low")
    end
  end

  # Each relation method the loaded ActiveRecord defines, run on a loaded association: the scan must place
  # it, and call it a query exactly when Rails sends one.
  describe "the Rails relation methods" do
    def queries_run
      count = 0
      counter = lambda do |*, payload|
        count += 1 unless payload[:name] == "SCHEMA" || payload[:sql].to_s.match?(/\A\s*(?:BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i)
      end
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
        ActiveRecord::Base.transaction(requires_new: true) do
          yield
        rescue StandardError
          nil
        ensure
          raise ActiveRecord::Rollback
        end
      end
      count
    end

    def call_args(name, topics)
      return [ [ topics.first ] ] if name == :excluding!

      row = { body: "z", forum_id: topics.first.forum_id, created_at: Time.now, updated_at: Time.now }
      case name.to_s.delete_suffix("!").delete_prefix("_").delete_prefix("async_")
      when "select", "reselect", "pluck", "pick", "sum", "average", "minimum", "maximum", "order", "reorder", "group", "regroup" then [ :id ]
      when "joins", "left_joins", "left_outer_joins", "includes", "preload", "eager_load", "references", "extract_associated" then [ :forum ]
      when "where", "rewhere", "find_by", "exists?", "find_or_create_by", "find_or_initialize_by", "find_sole_by", "delete_by", "destroy_by"
        [ { body: "b0" } ]
      when "create_with", "update", "update_all", "create", "new", "build" then [ { body: "z" } ]
      when "<<", "append", "push", "concat", "prepend" then [ Topic.new(body: "n") ]
      when "replace" then [ [ topics.first ] ]
      when "update_counters" then [ { forum_id: 0 } ]
      when "sanitize_sql_like" then [ "x" ]
      when "create_or_find_by" then [ { body: "z" } ]
      when "find" then [ topics.first.id ]
      when "find_by_body" then [ "b0" ]
      when "limit", "offset" then [ 1 ]
      when "in_order_of" then [ :id, topics.map(&:id) ]
      when "calculate" then [ :sum, :id ]
      when "from" then [ "rac_topics" ]
      when "merge", "or", "and", "structurally_compatible" then [ Topic.where(body: "b0") ]
      when "only", "except", "unscope" then [ :order ]
      when "annotate", "optimizer_hints" then [ "x" ]
      when "having" then [ "count(*) > 0" ]
      when "with", "with_recursive" then [ { c: Topic.where(body: "b0") } ]
      when "extending" then [ Module.new ]
      when "excluding", "without", "include?", "member?", "delete", "destroy" then [ topics.first ]
      when "insert", "upsert" then [ row ]
      when "insert_all", "upsert_all" then [ [ row ] ]
      else []
      end
    end

    def loaded(result)
      case result
      when ActiveRecord::Relation, Enumerator then result.to_a
      when ActiveRecord::Batches::BatchEnumerator then result.each(&:to_a)
      else defined?(ActiveRecord::Promise) && result.is_a?(ActiveRecord::Promise) ? result.value : result
      end
    end

    it "places each one, and calls it a query exactly when it runs one on a loaded association" do
      names = ActiveRecord::Querying::QUERYING_METHODS +
              [ ActiveRecord::QueryMethods, ActiveRecord::SpawnMethods, ActiveRecord::FinderMethods,
                ActiveRecord::Calculations, ActiveRecord::Batches ].flat_map { |mod| mod.public_instance_methods(false) } +
              [ ActiveRecord::Relation, ActiveRecord::Delegation, ActiveRecord::Associations::CollectionProxy ]
                .flat_map { |mod| mod.public_instance_methods(false) } + %i[find_by_body find_by_body!]
      connection = ActiveRecord::Base.connection
      connection.create_table(:rac_forums, force: true)
      connection.create_table(:rac_topics, force: true) { |t| t.integer :forum_id; t.string :body; t.timestamps }
      stub_const("Forum", Class.new(ActiveRecord::Base) { self.table_name = "rac_forums" })
      stub_const("Topic", Class.new(ActiveRecord::Base) { self.table_name = "rac_topics" })
      Forum.has_many(:topics)
      Topic.belongs_to(:forum)
      forum = Forum.create!
      3.times { |i| forum.topics.create!(body: "b#{i}") }

      version = ActiveRecord.version.to_s
      wrong = names.uniq.sort.reject do |name|
        topics = Forum.includes(:topics).find(forum.id).topics
        args = call_args(name, topics.to_a)
        block = { _exec_scope: proc { where(body: "b0") }, scoping: proc { Topic.where(body: "b0").to_a } }[name]
        ran = queries_run { loaded(topics.public_send(name, *args, &block)) }.positive?
        placed = described_class.relation_call(name, version)
        placed && ran == (placed == :query)
      end

      expect(wrong).to eq([])
    ensure
      connection.drop_table(:rac_topics, if_exists: true)
      connection.drop_table(:rac_forums, if_exists: true)
    end
  end
end
