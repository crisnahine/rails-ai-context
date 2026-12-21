# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::TurboIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "discovers turbo frames with id, file and line" do
      expect(result[:turbo_frames]).to be_an(Array)
      frame = result[:turbo_frames].find { |f| f[:id] == "post" }
      expect(frame).not_to be_nil
      expect(frame[:file]).to eq("app/views/posts/show.html.erb")
      expect(frame[:line]).to eq(1)
    end

    it "discovers turbo stream templates" do
      expect(result[:turbo_streams]).to include("posts/create.turbo_stream.erb")
    end

    it "returns model_broadcasts as empty when no broadcasts in models" do
      expect(result[:model_broadcasts]).to eq([])
    end

    describe "morph_meta" do
      it "detects turbo-refresh-method morph meta tag in layouts" do
        expect(result[:morph_meta]).to be true
      end

      it "reads a layout in a subfolder of layouts, and the partial a layout renders its head from" do
        %w[admin/application.html.erb _head.html.erb].each do |name|
          Dir.mktmpdir do |dir|
            FileUtils.mkdir_p(File.join(dir, "app/views/layouts/admin"))
            File.write(File.join(dir, "app/views/layouts", name), %(<meta name="turbo-refresh-method" content="morph">\n))

            expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:morph_meta]).to be(true), name
          end
        end
      end

      it "reads morph set through turbo-rails' helpers, from a layout or a view, and a single-quoted meta tag" do
        {
          "layouts/application.html.erb" => "<head><%= turbo_refreshes_with method: :morph, scroll: :preserve %></head>\n",
          "posts/index.html.erb" => "<% turbo_refreshes_with(scroll: :preserve, method: :morph) %>\n",
          "layouts/admin.html.erb" => "<head><%= turbo_refresh_method_tag(:morph) %></head>\n",
          "layouts/plain.html.erb" => "<meta name='turbo-refresh-method' content='morph'>\n",
          "layouts/wrapped.html.erb" => "<head><%= turbo_refreshes_with(\n  method: :morph,\n  scroll: :preserve) %></head>\n",
          "layouts/string.html.erb" => "<head><%= turbo_refreshes_with scroll: :preserve,\n  method: \"morph\" %></head>\n",
          "layouts/tag.html.erb" => "<head><%= turbo_refresh_method_tag(\n  \"morph\") %></head>\n",
          "layouts/haml.html.haml" => "%head\n  = turbo_refreshes_with method: :morph\n"
        }.each do |name, source|
          Dir.mktmpdir do |dir|
            FileUtils.mkdir_p(File.dirname(File.join(dir, "app/views", name)))
            File.write(File.join(dir, "app/views", name), source)

            expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:morph_meta]).to be(true), name
          end
        end
      end

      it "does not read morph from replace, a commented-out helper, or a meta tag outside the layouts" do
        {
          "layouts/application.html.erb" => "<head><%= turbo_refreshes_with method: :replace %></head>\n",
          "layouts/admin.html.erb" => "<head><%# turbo_refreshes_with method: :morph %></head>\n",
          "posts/index.html.erb" => %(<p>name="turbo-refresh-method" content="morph"</p>\n),
          "layouts/wrapped.html.erb" => "<head><%= turbo_refreshes_with(\n  method: :replace,\n  scroll: :preserve) %></head>\n<p>morph</p>\n",
          "layouts/other.html.erb" => "<head><%= turbo_refreshes_with scroll: :preserve %><%= other method: :morph %></head>\n"
        }.each do |name, source|
          Dir.mktmpdir do |dir|
            FileUtils.mkdir_p(File.dirname(File.join(dir, "app/views", name)))
            File.write(File.join(dir, "app/views", name), source)

            expect(described_class.new(RailsAiContext::StaticApp.new(dir)).call[:morph_meta]).to be(false), name
          end
        end
      end
    end

    describe "permanent_elements" do
      it "extracts id from permanent elements" do
        element_with_id = result[:permanent_elements].find { |e| e[:id] == "main-content" }
        expect(element_with_id).not_to be_nil
      end

      it "includes permanent elements from view templates" do
        show_element = result[:permanent_elements].find { |e| e[:file] == "posts/show.html.erb" }
        expect(show_element).not_to be_nil
      end
    end

    describe "turbo_drive_settings" do
      it "counts data-turbo-action occurrences" do
        expect(result[:turbo_drive_settings][:"data-turbo-action"]).to be >= 1
      end

      it "counts the HAML and Ruby-hash spellings of data-turbo" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
          File.write(File.join(dir, "app/views/posts/index.html.haml"),
                     %(%a{ "data-turbo": "false", "data-turbo-action" => "replace" } x\n))
          File.write(File.join(dir, "app/views/posts/show.html.erb"),
                     %(<%= link_to "x", "/", "data-turbo" => "false" %>\n) +
                     %(<%= link_to "y", "/", "data-turbo": false %>\n))

          counts = described_class.new(double(root: dir)).send(:extract_turbo_drive_settings)

          expect(counts[:"data-turbo-false"]).to eq(3)
          expect(counts[:"data-turbo-action"]).to eq(1)
        end
      end

      it "counts the Rails data hash keys turbo: false and turbo_preload:" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
          File.write(File.join(dir, "app/views/posts/index.html.erb"),
                     %(<%= link_to "x", "/", data: { turbo: false } %>\n) +
                     %(<%= button_to "z", "/", data: { turbo: "false" } %>\n) +
                     %(<%= link_to "y", "/", data: { turbo_preload: true } %>\n) +
                     %(<%= link_to "w", "/", data: { turbo: true } %>\n))

          counts = described_class.new(double(root: dir)).send(:extract_turbo_drive_settings)

          expect(counts[:"data-turbo-false"]).to eq(2)
          expect(counts[:"data-turbo-preload"]).to eq(1)
        end
      end

      it "reads the data hash the way Rails writes it: any key spelling, dasherized, and only under data:" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
          File.write(File.join(dir, "app/views/posts/index.html.erb"),
                     %(<%= link_to "a", "/", data: { "turbo" => false } %>\n) +
                     %(<%= link_to "b", "/", data: { :turbo => "false", "turbo-preload" => true } %>\n) +
                     %(<%= link_to "c", "/", data: { turbo_action: :replace } %>\n) +
                     %(<%= render "row", locals: { turbo: false, turbo_preload: true } %>\n) +
                     %(<%= link_to "d", "/", data: { "data-turbo" => false, turbo_preload: nil } %>\n))
          File.write(File.join(dir, "app/views/posts/show.html.haml"),
                     %(%a{ data: { turbo: false } } x\n%a(data-turbo="false") y\n))

          counts = described_class.new(double(root: dir)).send(:extract_turbo_drive_settings)

          expect(counts).to eq("data-turbo-false": 4, "data-turbo-action": 1, "data-turbo-preload": 1)
        end
      end

      it "counts an attribute in a layout once, not twice" do
        Dir.mktmpdir do |dir|
          FileUtils.mkdir_p(File.join(dir, "app/views/layouts"))
          File.write(File.join(dir, "app/views/layouts/application.html.erb"),
                     %(<body data-turbo-action="advance"><%= yield %></body>))

          counts = described_class.new(double(root: dir)).send(:extract_turbo_drive_settings)

          expect(counts[:"data-turbo-action"]).to eq(1)
        end
      end
    end

    describe "turbo_stream_responses" do
      it "detects format.turbo_stream in PostsController#create" do
        response = result[:turbo_stream_responses].find { |r| r[:controller] == "PostsController" && r[:action] == "create" }
        expect(response).not_to be_nil
      end
    end

    context "with a model that uses broadcasts" do
      let(:fixture_model) { File.join(Rails.root, "app/models/message.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Message < ApplicationRecord
            broadcasts_to :room
            broadcasts_refreshes_to :room
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects model broadcasts, one entry per macro" do
        broadcasts = result[:model_broadcasts].select { |b| b[:model] == "Message" }
        expect(broadcasts.map { |b| b[:macro] }).to eq(%w[broadcasts_to broadcasts_refreshes_to])
        expect(broadcasts.map { |b| b[:stream] }).to eq(%w[room room])
        expect(broadcasts.map { |b| b[:line] }).to eq([ 2, 3 ])
        expect(broadcasts.first[:file]).to eq("app/models/message.rb")
      end
    end

    describe "turbo_native" do
      it "returns false for detected when no native include" do
        expect(result[:turbo_native][:detected]).to be false
      end

      it "returns empty arrays and zero when no native usage" do
        native = result[:turbo_native]
        expect(native[:native_helpers]).to eq([])
        expect(native[:native_navigation]).to eq([])
        expect(native[:native_conditionals]).to eq(0)
      end

      context "with Turbo Native controllers" do
        let(:native_controller) { File.join(Rails.root, "app/controllers/native_controller.rb") }

        before do
          File.write(native_controller, <<~RUBY)
            class NativeController < ApplicationController
              include Turbo::Native::Navigation

              def show
                if turbo_native_app?
                  recede_or_redirect_to root_path
                else
                  redirect_to root_path
                end
              end

              def update
                resume_or_redirect_back_or_to root_path
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(native_controller) }

        it "detects Turbo::Native::Navigation include" do
          expect(result[:turbo_native][:detected]).to be true
        end

        it "detects native helper usage in controllers" do
          expect(result[:turbo_native][:native_helpers]).to include("app/controllers/native_controller.rb")
        end

        it "detects native navigation methods" do
          nav = result[:turbo_native][:native_navigation]
          expect(nav).to include(
            { file: "app/controllers/native_controller.rb", method: "recede_or_redirect_to" },
            { file: "app/controllers/native_controller.rb", method: "resume_or_redirect_back_or_to" }
          )
        end
      end

      context "with hotwire_native_app? in views" do
        let(:view_file) { File.join(Rails.root, "app/views/posts/_native_check.html.erb") }

        before do
          File.write(view_file, <<~ERB)
            <% if hotwire_native_app? %>
              <p>Native app detected</p>
            <% end %>
            <% if turbo_native_app? %>
              <p>Turbo native detected</p>
            <% end %>
          ERB
        end

        after { FileUtils.rm_f(view_file) }

        it "counts native conditionals in views" do
          expect(result[:turbo_native][:native_conditionals]).to be >= 2
        end
      end
    end
  end

  describe "against the static fixture" do
    let(:app) { RailsAiContext::StaticApp.new(IntrospectedFixture::ROOT) }

    it "records the fixture's frames and model broadcasts" do
      result = described_class.new(app).call

      expect(result[:turbo_frames]).to eq([
        { id: "dom_id(@post, :edit)", src: nil, file: "app/views/posts/edit.html.erb", line: 1, snippet: "<%= turbo_frame_tag dom_id(@post, :edit) do %>" },
        { id: "dom_id(@post, :edit)", src: nil, file: "app/views/posts/index.html.erb", line: 2, snippet: "<%= turbo_frame_tag dom_id(@post, :edit) %>" },
        { id: "post", src: nil, file: "app/views/posts/show.html.erb", line: 1, snippet: "<%= turbo_frame_tag :post do %>" }
      ])
      expect(result[:model_broadcasts]).to eq([
        { model: "Comment", macro: "broadcasts_to", stream: nil, streams: [ [ { expr: "post" }, { literal: "comments" } ] ],
          file: "app/models/comment.rb", line: 7, snippet: "broadcasts_to ->(comment) { [comment.post, :comments] }" }
      ])
    end

    it "keeps the subscription's line and source" do
      result = described_class.new(app).call

      expect(result[:stream_subscriptions]).to eq([
        { stream: "@post", parts: [ { expr: "@post" } ], file: "app/views/posts/index.html.erb", line: 1, snippet: "<%= turbo_stream_from @post %>" }
      ])
      expect(result[:explicit_broadcasts]).to eq([])
    end
  end

  it "reads a model outside app/models once, as a model, though it sits under app/services" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "services"))
      File.write(File.join(dir, "app", "services", "order.rb"),
                 "class Order < ApplicationRecord\n  broadcasts_to :store\n  after_commit { broadcast_replace_to :orders }\nend\n")

      result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

      expect(result[:model_broadcasts].map { |b| [ b[:model], b[:macro] ] }).to eq([ %w[Order broadcasts_to] ])
      expect(result[:explicit_broadcasts].size).to eq(1)
    end
  end

  describe "a subscription whose argument carries its own commas" do
    def streams_for(view)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "views", "posts"))
        File.write(File.join(dir, "app", "views", "posts", "index.html.erb"), view)
        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        result[:stream_subscriptions].map { |s| s[:stream] }
      end
    end

    it "keeps an array argument whole" do
      expect(streams_for("<%= turbo_stream_from [current_user, :notifications] %>\n"))
        .to eq([ "[current_user, :notifications]" ])
    end

    it "keeps a call argument whole" do
      expect(streams_for("<%= turbo_stream_from dom_id(@post, :x) %>\n")).to eq([ "dom_id(@post, :x)" ])
    end

    it "strips the colon from a whole symbol argument" do
      expect(streams_for("<%= turbo_stream_from :posts %>\n")).to eq([ "posts" ])
    end

    it "still splits two top-level arguments" do
      expect(streams_for("<%= turbo_stream_from \"posts\", :comments %>\n")).to eq([ "posts, comments" ])
    end

    it "reads a parenthesized call's arguments the way the bare call's are read" do
      expect(streams_for("<%= turbo_stream_from(:notifications) %>\n<%= turbo_stream_from(current_user, :alerts) %>\n"))
        .to eq([ "notifications", "current_user, alerts" ])
    end

    it "reads a parenthesis after a space as an argument, not the call's own" do
      expect(streams_for("<%= turbo_stream_from (:posts), :comments %>\n")).to eq([ "posts, comments" ])
    end

    it "skips a helper whose name only ends in turbo_stream_from" do
      expect(streams_for("<%= my_turbo_stream_from :posts %>\n<%= list.turbo_stream_from_cache %>\n")).to eq([])
    end
  end

  describe "a read that raises part way through the view walk" do
    it "does not leave the later collectors reading a truncated view list" do
      Dir.mktmpdir do |dir|
        views = File.join(dir, "app", "views", "posts")
        FileUtils.mkdir_p(views)
        File.write(File.join(views, "show.html.erb"), %(<div data-turbo-permanent id="inside"></div>\n))

        raised = false
        allow(RailsAiContext::SafeFile).to receive(:read).and_wrap_original do |original, *args, **opts|
          if !raised && args.first.to_s.end_with?("show.html.erb")
            raised = true
            raise "transient read failure"
          end
          original.call(*args, **opts)
        end

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames]).to eq([])
        expect(result[:permanent_elements]).to eq([ { file: "posts/show.html.erb", id: "inside" } ])
      end
    end
  end

  describe "a view symlinked out of app/views" do
    it "counts the in-tree view and not the escaping one" do
      Dir.mktmpdir do |dir|
        views = File.join(dir, "app", "views", "posts")
        outside = File.join(dir, "outside")
        FileUtils.mkdir_p(views)
        FileUtils.mkdir_p(outside)

        markup = lambda do |id|
          <<~ERB
            <div data-turbo-permanent id="#{id}"></div>
            <a data-turbo="false">x</a>
            <% if turbo_native_app? %><% end %>
          ERB
        end
        File.write(File.join(views, "show.html.erb"), markup.call("inside"))
        File.write(File.join(outside, "escaped.html.erb"), markup.call("escaped"))
        File.symlink(File.join(outside, "escaped.html.erb"), File.join(views, "escaped.html.erb"))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:permanent_elements]).to eq([ { file: "posts/show.html.erb", id: "inside" } ])
        expect(result[:turbo_drive_settings][:"data-turbo-false"]).to eq(1)
        expect(result[:turbo_native][:native_conditionals]).to eq(1)
      end
    end
  end

  describe "views only under a pack's views root" do
    it "reads permanent elements, drive settings and native conditionals from the files it lists frames from" do
      Dir.mktmpdir do |dir|
        views = File.join(dir, "packs", "web", "app", "views", "posts")
        FileUtils.mkdir_p(views)
        File.write(File.join(views, "show.html.erb"), <<~ERB)
          <%= turbo_frame_tag "post" do %><% end %>
          <div data-turbo-permanent id="player"></div>
          <a data-turbo="false">x</a>
          <% if turbo_native_app? %><% end %>
        ERB

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |frame| frame[:id] }).to eq([ "post" ])
        expect(result[:permanent_elements]).to eq([ { file: "posts/show.html.erb", id: "player" } ])
        expect(result[:turbo_drive_settings][:"data-turbo-false"]).to eq(1)
        expect(result[:turbo_native][:native_conditionals]).to eq(1)
      end
    end
  end

  describe "concerns and the model walk" do
    def app_in(dir)
      RailsAiContext::StaticApp.new(dir)
    end

    it "reports broadcasts declared in a model concern and a controller concern under the concern's name" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "concerns"))
        FileUtils.mkdir_p(File.join(dir, "app", "controllers", "concerns"))
        File.write(File.join(dir, "app", "models", "concerns", "commentable.rb"), <<~RUBY)
          module Commentable
            extend ActiveSupport::Concern
            included do
              broadcasts_to :comments
              after_create_commit -> { broadcast_append_to "comments" }
            end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "concerns", "streamy.rb"), <<~RUBY)
          module Streamy
            def refresh = broadcast_replace_to(:x)
          end
        RUBY

        result = described_class.new(app_in(dir)).call

        expect(result[:model_broadcasts]).to include(
          a_hash_including(model: "Commentable", macro: "broadcasts_to", stream: "comments", file: "app/models/concerns/commentable.rb", line: 4)
        )
        expect(result[:explicit_broadcasts]).to include(
          a_hash_including(method: "broadcast_append_to", stream: "comments", file: "app/models/concerns/commentable.rb", line: 5),
          a_hash_including(method: "broadcast_replace_to", stream: "x", file: "app/controllers/concerns/streamy.rb", line: 2)
        )
      end
    end

    it "parses each model file once for both lists" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        source = "class Post < ApplicationRecord\n  broadcasts\n  after_update_commit -> { broadcast_replace_to \"posts\" }\nend\n"
        File.write(File.join(dir, "app", "models", "post.rb"), source)
        allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk_source).and_call_original

        result = described_class.new(app_in(dir)).call

        expect(result[:model_broadcasts].size).to eq(1)
        expect(result[:explicit_broadcasts].size).to eq(1)
        expect(RailsAiContext::Introspectors::SourceIntrospector).to have_received(:walk_source).with(source, anything).once
      end
    end

    it "carries one entry per macro hit" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "room.rb"), "class Room < ApplicationRecord\n  broadcasts_to :lobby\n  broadcasts_refreshes\nend\n")

        broadcasts = described_class.new(app_in(dir)).call[:model_broadcasts]

        expect(broadcasts.map { |b| [ b[:macro], b[:stream], b[:line] ] }).to eq([
          [ "broadcasts_to", "lobby", 2 ], [ "broadcasts_refreshes", "self (model plural, refreshes)", 3 ]
        ])
      end
    end

    it "reads a frame tag with no argument as dynamic" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "views", "posts"))
        File.write(File.join(dir, "app", "views", "posts", "show.html.erb"), "<%= turbo_frame_tag %>\n<%= turbo_frame_tag do %>\n<% end %>\n")

        frames = described_class.new(app_in(dir)).call[:turbo_frames]

        expect(frames.map { |f| f[:id] }).to eq([ "(dynamic)", "(dynamic)" ])
      end
    end
  end

  describe "explicit broadcasts" do
    it "records each broadcast_*_to call with its stream, target and partial, wherever it sits" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        FileUtils.mkdir_p(File.join(dir, "app", "jobs"))
        File.write(File.join(dir, "app", "models", "post.rb"), <<~RUBY)
          class Post < ApplicationRecord
            # broadcast_append_to is documented here, not called
            after_create_commit -> { broadcast_append_to "posts", target: "list", partial: "posts/post" }
          end
        RUBY
        File.write(File.join(dir, "app", "jobs", "refresh_job.rb"), <<~RUBY)
          class RefreshJob < ApplicationJob
            def perform(post) = broadcast_replace_to("post_\#{post.id}")
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:explicit_broadcasts]).to eq([
          { method: "broadcast_append_to", stream: "posts", parts: [ { literal: "posts" } ], owner: "Post", target: "list", partial: "posts/post",
            file: "app/models/post.rb", line: 3, snippet: 'broadcast_append_to "posts", target: "list", partial: "posts/post"' },
          { method: "broadcast_replace_to", stream: "post_{id}", parts: nil, owner: "RefreshJob", target: nil, partial: nil,
            file: "app/jobs/refresh_job.rb", line: 2, snippet: 'broadcast_replace_to("post_#{post.id}")' }
        ])
        expect(result[:model_broadcasts]).to eq([])
      end
    end

    # The blog's notification broadcast named its stream `user` alone, so the
    # map warned on both ends of a stream that is wired.
    it "reads a stream passed as several arguments from all of them" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "notification.rb"), <<~RUBY)
          class Notification < ApplicationRecord
            belongs_to :user
            after_create_commit -> { broadcast_prepend_to user, :notifications, target: "notifications" }
            after_update_commit -> { broadcast_replace_to [user, :notifications] }
          end
        RUBY

        broadcasts = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:explicit_broadcasts]

        expect(broadcasts.map { |b| b.slice(:method, :stream, :parts) }).to eq([
          { method: "broadcast_prepend_to", stream: "user, notifications", parts: [ { expr: "user" }, { literal: "notifications" } ] },
          { method: "broadcast_replace_to", stream: "user, notifications", parts: [ { expr: "user" }, { literal: "notifications" } ] }
        ])
      end
    end
  end

  describe "one controller scan feeding four lists" do
    it "keeps the other lists when a controller's class line names no matching path" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "posts_controller.rb"), <<~RUBY)
          class SomethingElse < ApplicationController
            def create
              respond_to { |format| format.turbo_stream }
            end
          end
        RUBY
        File.write(File.join(dir, "app", "controllers", "notes_controller.rb"), <<~RUBY)
          class NotesController < ApplicationController
            include Turbo::Native::Navigation

            def show
              recede_or_redirect_to root_path if turbo_native_app?
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call
        expect(result).not_to have_key(:error)
        expect(result[:turbo_native][:detected]).to be true
        expect(result[:turbo_native][:native_helpers]).to eq([ "app/controllers/notes_controller.rb" ])
        expect(result[:turbo_native][:native_navigation].map { |r| r[:method] }).to eq([ "recede_or_redirect_to" ])
        expect(result[:turbo_stream_responses]).to eq([ { controller: "PostsController", action: "create" } ])
      end
    end

    it "does not tie an action to a turbo_stream response named only in a comment" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
        File.write(File.join(dir, "app", "controllers", "posts_controller.rb"), <<~RUBY)
          class PostsController < ApplicationController
            def index
              # format.turbo_stream was removed
            end

            def create
              respond_to { |format| format.turbo_stream }
            end
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_stream_responses]).to eq([ { controller: "PostsController", action: "create" } ])
      end
    end
  end

  it "does not list a controller under native helpers or navigation for names only in a comment" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "app", "controllers"))
      File.write(File.join(dir, "app", "controllers", "posts_controller.rb"), <<~RUBY)
        class PostsController < ApplicationController
          # later: recede_or_redirect_to and turbo_native_app?
          def index; end
        end
      RUBY
      File.write(File.join(dir, "app", "controllers", "trips_controller.rb"), <<~RUBY)
        class TripsController < ApplicationController
          def create
            return recede_or_redirect_to(root_path) if hotwire_native_app?
          end
        end
      RUBY

      native = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:turbo_native]

      expect(native[:native_helpers]).to eq([ "app/controllers/trips_controller.rb" ])
      expect(native[:native_navigation]).to eq([ { file: "app/controllers/trips_controller.rb", method: "recede_or_redirect_to" } ])
    end
  end

  describe "model broadcasts across every model directory" do
    it "names a pack model and a namespaced model by their declared names" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "admin"))
        FileUtils.mkdir_p(File.join(dir, "packs", "billing", "app", "models"))
        File.write(File.join(dir, "app", "models", "admin", "note.rb"),
                   "class Admin::Note < ApplicationRecord\n  broadcasts\nend\n")
        File.write(File.join(dir, "packs", "billing", "app", "models", "invoice.rb"),
                   "class Invoice < ApplicationRecord\n  broadcasts_to :account\nend\n")

        broadcasts = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:model_broadcasts]
        expect(broadcasts.map { |b| b[:model] }).to contain_exactly("Admin::Note", "Invoice")
      end
    end
  end

  describe "a turbo_stream response declared in a controller concern" do
    it "names the concern without the Concerns:: segment" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns/op_turbo"))
        File.write(File.join(dir, "app/controllers/concerns/op_turbo/component_stream.rb"), <<~RUBY)
          module OpTurbo
            module ComponentStream
              def update
                respond_to { |format| format.turbo_stream }
              end
            end
          end
        RUBY

        responses = described_class.new(RailsAiContext::StaticApp.new(dir)).call[:turbo_stream_responses]

        expect(responses.map { |r| r[:controller] }).to eq([ "OpTurbo::ComponentStream" ])
      end
    end
  end

  describe "a frame id or stream name holding a comma or a bracket inside a string" do
    it "splits the arguments at the call's own commas only" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/show.html.erb"),
                   %{<%= turbo_frame_tag "a, (b", src: "/x" %>\n<%= turbo_stream_from "room, (1", :chat %>\n})

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:id] }).to eq([ "a, (b" ])
        expect(result[:stream_subscriptions].map { |s| s[:stream] }).to eq([ "room, (1, chat" ])
      end
    end

    # shopapp's comments frame read src: `product_comments_path(@product`.
    it "keeps a src route helper's closing parenthesis" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/products"))
        File.write(File.join(dir, "app/views/products/show.html.erb"),
                   %(<%= turbo_frame_tag "comments", src: product_comments_path(@product), loading: :lazy %>\n) +
                   %(<%= turbo_frame_tag("tabs", src: tab_path(@product, tab: "a")) do %>\n<% end %>\n))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:src] }).to eq([ "product_comments_path(@product)", "tab_path(@product, tab: \"a\")" ])
        expect(result[:turbo_frames].map { |f| f[:id] }).to eq(%w[comments tabs])
      end
    end

    it "keeps a frame id or src written as an expression whole" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/show.html.erb"),
                   %(<%= turbo_frame_tag dom_id(post) + "_edit", src: "/items?page=" + page do %>\n<% end %>\n) +
                   %(<%= turbo_frame_tag :"post_\#{id}", src: "/x" %>\n))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:id] }).to eq([ %(dom_id(post) + "_edit"), "post_\#{id}" ])
        expect(result[:turbo_frames].map { |f| f[:src] }).to eq([ %("/items?page=" + page), "/x" ])
      end
    end

    it "unquotes an interpolated frame id or src whose interpolation holds a quoted string" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/show.html.erb"),
                   %(<%= turbo_frame_tag "tab_\#{params["tab"]}" do %><% end %>\n) +
                   %(<%= turbo_frame_tag "post", src: "/items/\#{item["id"]}" do %><% end %>\n) +
                   %(<%= turbo_frame_tag 'say "hi"' %>\n) +
                   %(<%= turbo_frame_tag :"caf\u00e9_\#{id}" %>\n))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:id] }).to eq([ %(tab_\#{params["tab"]}), "post", %(say "hi"), "caf\u00e9_\#{id}" ])
        expect(result[:turbo_frames].map { |f| f[:src] }).to eq([ nil, %(/items/\#{item["id"]}), nil, nil ])
      end
    end

    it "reads a frame id after a space before the paren, and only from turbo_frame_tag itself" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/index.html.erb"),
                   %(<%= turbo_frame_tag (:comments) do %>\n<% end %>\n<%= my_turbo_frame_tag(:other) %>\n))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:id] }).to eq([ "comments" ])
      end
    end

    it "reads a parenthesized frame id, keeping a call argument whole" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/index.html.erb"),
                   %(<%= turbo_frame_tag(:comments) do %>\n<% end %>\n<%= turbo_frame_tag(dom_id(@post)) do %>\n<% end %>\n))

        result = described_class.new(RailsAiContext::StaticApp.new(dir)).call

        expect(result[:turbo_frames].map { |f| f[:id] }).to eq([ "comments", "dom_id(@post)" ])
      end
    end
  end

  describe "ERB comments and calls wrapped over lines" do
    def result_for(files)
      Dir.mktmpdir do |dir|
        files.each do |relative, body|
          path = File.join(dir, relative)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, body)
        end
        described_class.new(RailsAiContext::StaticApp.new(dir)).call
      end
    end

    it "does not list a frame inside an ERB comment tag" do
      result = result_for("app/views/posts/index.html.erb" => <<~ERB)
        <%# turbo_frame_tag "old_frame" %>
        <%#= turbo_frame_tag "draft_panel" do %>
        <%= turbo_frame_tag "real" %>
      ERB

      expect(result[:turbo_frames].map { |f| [ f[:id], f[:line] ] }).to eq([ [ "real", 3 ] ])
    end

    it "reads a frame's src written on the next line of the call" do
      result = result_for("app/views/posts/index.html.erb" => <<~ERB)
        <%= turbo_frame_tag "lazy",
              src: posts_path %>
        <%= turbo_frame_tag "eager" %>
        <%= link_to "x", y, src: "other" %>
      ERB

      expect(result[:turbo_frames].map { |f| f.slice(:id, :src, :line, :snippet) }).to eq([
        { id: "lazy", src: "posts_path", line: 1, snippet: %(<%= turbo_frame_tag "lazy",) },
        { id: "eager", src: nil, line: 3, snippet: %(<%= turbo_frame_tag "eager" %>) }
      ])
    end

    it "reads a subscription's array as the parts Turbo joins, nested arrays flattened" do
      result = result_for("app/views/articles/show.html.erb" => <<~ERB)
        <%= turbo_stream_from ["rooms", :lobby] %>
        <%= turbo_stream_from [@article, ["comments"]] %>
        <%= turbo_stream_from *streams %>
      ERB

      expect(result[:stream_subscriptions].map { |s| s[:parts] }).to eq([
        [ { literal: "rooms" }, { literal: "lobby" } ],
        [ { expr: "@article" }, { literal: "comments" } ],
        nil
      ])
    end

    it "reads every stream part of a subscription wrapped over lines" do
      result = result_for("app/views/articles/show.html.erb" => <<~ERB)
        <%= turbo_stream_from @article,
              :comments %>
        <p>:other</p>
      ERB

      expect(result[:stream_subscriptions].map { |s| s.slice(:stream, :parts, :line) }).to eq([
        { stream: "@article, comments", parts: [ { expr: "@article" }, { literal: "comments" } ], line: 1 }
      ])
    end

    it "does not count a stream action inside an ERB comment tag" do
      result = result_for("app/views/posts/update.turbo_stream.erb" => <<~ERB)
        <%# turbo_stream.remove "x" %>
        <%-# <turbo-stream action="append"> %>
        <%= turbo_stream.replace "y" %>
      ERB

      expect(result[:stream_actions]).to eq("replace" => 1)
    end

    it "does not count a Turbo Drive attribute inside an ERB comment tag" do
      result = result_for("app/views/posts/index.html.erb" => <<~ERB)
        <%# was: data: { turbo_action: "replace" } %>
        <%= link_to "x", "/", data: { turbo_action: "advance" } %>
      ERB

      expect(result[:turbo_drive_settings][:"data-turbo-action"]).to eq(1)
    end

    it "counts a native conditional only where ERB runs it, which includes inside an HTML comment" do
      result = result_for("app/views/posts/index.html.erb" => <<~ERB)
        <%# hidden: if hotwire_native_app? %>
        <!-- if turbo_native_app? -->
        <!-- <% if turbo_native_app? %>native<% end %> -->
        <% if hotwire_native_app? %><% end %>
      ERB

      expect(result[:turbo_native][:native_conditionals]).to eq(2)
    end

    it "counts nothing a Ruby comment inside a code tag names, on one line or several" do
      result = result_for(
        "app/views/posts/index.html.erb" => <<~ERB,
          <%
            # turbo_frame_tag "multi_line_comment"
            # turbo_stream_from :old_stream
            # link_to "x", "/", data: { turbo_action: "replace" }
            # if hotwire_native_app?
            x = 1
          %>
          <% # turbo_frame_tag "single_line_comment" %>
          <% # link_to "x", "/", data: { turbo_action: "replace" } %>
          <%= turbo_frame_tag "real" %>
          <!-- <%= link_to "y", "/", data: { turbo_action: "advance" } %> -->
        ERB
        "app/views/posts/update.turbo_stream.erb" => <<~ERB
          <% # turbo_stream.remove "x" %>
          <%
            # turbo_stream.append "y"
          %>
          <%= turbo_stream.replace "z" %>
        ERB
      )

      expect(result[:turbo_frames].map { |f| [ f[:id], f[:line] ] }).to eq([ [ "real", 10 ] ])
      expect(result[:stream_subscriptions]).to eq([])
      expect(result[:stream_actions]).to eq("replace" => 1)
      expect(result[:turbo_drive_settings][:"data-turbo-action"]).to eq(1)
      expect(result[:turbo_native][:native_conditionals]).to eq(0)
    end

    it "ends a call's text where the Ruby call ends, not at the tag's close" do
      result = result_for("app/views/posts/index.html.erb" => <<~ERB)
        <%
          turbo_frame_tag "list", src: articles_path
          concat turbo_stream_from current_user, :notifications
        %>
        <% if signed_in?
          concat turbo_stream_from current_user, :alerts
        end %>
      ERB

      expect(result[:turbo_frames].map { |f| f.slice(:id, :src, :line) }).to eq([ { id: "list", src: "articles_path", line: 2 } ])
      expect(result[:stream_subscriptions].map { |s| s.slice(:stream, :parts, :line) }).to eq([
        { stream: "current_user, notifications", parts: [ { expr: "current_user" }, { literal: "notifications" } ], line: 3 },
        { stream: "current_user, alerts", parts: [ { expr: "current_user" }, { literal: "alerts" } ], line: 6 }
      ])
    end
  end

  describe "permanent elements" do
    def permanent_for(view)
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
        File.write(File.join(dir, "app/views/posts/index.html.erb"), view)
        described_class.new(RailsAiContext::StaticApp.new(dir)).call[:permanent_elements]
      end
    end

    it "reads the id attribute, not a data attribute ending in id" do
      expect(permanent_for(<<~ERB)).to eq([ { file: "posts/index.html.erb", id: "right" }, { file: "posts/index.html.erb", id: "audio" } ])
        <div data-id="wrong" id="right" data-turbo-permanent></div>
        <audio data-player-id='nope' data-turbo-permanent id='audio'></audio>
      ERB
    end

    it "finds an element whose attributes hold ERB tags, with the id as written" do
      expect(permanent_for(<<~ERB).map { |e| e[:id] }).to eq([ "<%= dom_id(@player) %>", %(<%= "row-\#{@row.id}" %>) ])
        <div id="<%= dom_id(@player) %>" data-turbo-permanent></div>
        <li class="<%= "a" if @b %>" id="<%= "row-\#{@row.id}" %>" data-turbo-permanent></li>
      ERB
    end

    it "finds an element a Rails tag helper writes data-turbo-permanent for, and skips a nil value Rails omits" do
      expect(permanent_for(<<~ERB).map { |e| e[:id] }).to eq(%w[player flash banner])
        <%= tag.div id: "player", data: { turbo_permanent: true } %>
        <%= content_tag :div, "", id: "flash", data: { turbo_permanent: "" } %>
        <%= tag.div "data-turbo-permanent": true, id: :banner do %>
        <% end %>
        <%= tag.div id: "gone", data: { turbo_permanent: nil } %>
        <%# tag.div id: "old", data: { turbo_permanent: true } %>
      ERB
    end
  end
end
