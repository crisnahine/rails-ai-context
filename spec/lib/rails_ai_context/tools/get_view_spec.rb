# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Tools::GetView do
  before { described_class.reset_cache! }

  # Points the tool at the temp app an around block made under @root, and
  # fills the views section the way the introspector reads that app.
  shared_context "with the views of the temp app at @root" do
    before do
      app = RailsAiContext::StaticApp.new(@root)
      allow(described_class).to receive(:rails_app).and_return(app)
      allow(described_class).to receive(:cached_context).and_return(
        view_templates: RailsAiContext::Introspectors::ViewTemplateIntrospector.new(app).call
      )
    end
  end

  describe "a locale copy in a locale the app declares" do
    around do |example|
      Dir.mktmpdir("view-app-locale") do |root|
        FileUtils.mkdir_p(File.join(root, "app/views/posts"))
        FileUtils.mkdir_p(File.join(root, "config/locales"))
        File.write(File.join(root, "config/locales/fil.yml"), "fil:\n  hello: Kumusta\n")
        File.write(File.join(root, "app/views/posts/show.fil.html.erb"), "<h1>Ipakita</h1>\n")
        File.write(File.join(root, "app/views/posts/show.html.erb"), "<h1>Show</h1>\n")
        @root = root
        example.run
      end
    end

    it "is not the template an extension-less name reads, with or without the i18n section" do
      app = RailsAiContext::StaticApp.new(@root)
      allow(described_class).to receive(:rails_app).and_return(app)
      allow(described_class).to receive(:cached_context).and_return(
        view_templates: RailsAiContext::Introspectors::ViewTemplateIntrospector.new(app).call
      )

      expect(described_class.call(path: "posts/show").content.first[:text]).to include("<h1>Show</h1>")
    end

    it "parses the locale files once for the context the server holds, not again on each call" do
      allow(RailsAiContext).to receive_messages(default_app: RailsAiContext::StaticApp.new(@root), static_tier?: true)
      allow(RailsAiContext).to receive(:introspect).and_call_original
      parsed = []
      allow_any_instance_of(RailsAiContext::Introspectors::I18nIntrospector).to receive(:index_locale_file).and_wrap_original do |original, path|
        parsed << path
        original.call(path)
      end

      RailsAiContext::RunCache.around { described_class.cached_context }
      texts = Array.new(2) { described_class.call(path: "posts/show").content.first[:text] }

      expect(texts).to all(include("<h1>Show</h1>"))
      expect(RailsAiContext).to have_received(:introspect).once
      expect(parsed.map { |path| File.basename(path) }).to eq(%w[fil.yml])
    ensure
      described_class.reset_cache!
    end
  end

  describe ".call" do
    it "lists views with detail:summary" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("Views")
      expect(text).to include("posts")
    end

    # The template and partial counts left the layouts out, so the numbers in
    # the heading never added up to the files under app/views.
    it "counts layouts in the heading so the file count reconciles" do
      text = described_class.call(detail: "summary").content.first[:text]

      expect(text).to match(/# Views \(\d+ templates?, \d+ partials?, 1 layout\)/)
    end

    it "leaves layouts out of the heading when the listing is one controller" do
      text = described_class.call(controller: "posts", detail: "summary").content.first[:text]

      expect(text).to match(/# Views \(\d+ templates?, \d+ partials?\)/)
      expect(text).not_to include("layout)")
    end

    context "with a template that has no handler extension" do
      let(:worker) { Rails.root.join("app/views/gv_pwa/service-worker.js") }

      before do
        FileUtils.mkdir_p(File.dirname(worker))
        File.write(worker, "self.addEventListener(\"push\", () => {})\n")
        described_class.reset_cache!
      end

      after do
        FileUtils.rm_rf(File.dirname(worker))
        described_class.reset_cache!
      end

      it "lists it, since Rails renders it with the raw handler" do
        text = described_class.call(controller: "gv_pwa", detail: "summary").content.first[:text]

        expect(text).to include("gv_pwa/service-worker.js")
      end

      it "shows its content fenced as what it is" do
        text = described_class.call(path: "gv_pwa/service-worker.js").content.first[:text]

        expect(text).not_to include("No template handler renders this file")
        expect(text).to include("```js\nself.addEventListener")
      end
    end

    # app/views/layouts holds the partials the layouts render, and the partial
    # listing already counts them; counting them again as layouts made the
    # heading claim more layouts than the app has.
    context "with a partial under app/views/layouts" do
      let(:partial) { Rails.root.join("app/views/layouts/_gv_footer.html.erb") }

      before do
        File.write(partial, "<footer></footer>\n")
        described_class.reset_cache!
      end

      after do
        FileUtils.rm_f(partial)
        described_class.reset_cache!
      end

      it "does not count it as a layout" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text).to match(/# Views \(\d+ templates?, \d+ partials?, 1 layout\)/)
      end

      it "leaves it out of the layouts listing" do
        text = described_class.call(controller: "layouts", detail: "summary").content.first[:text]

        expect(text).to include("layouts/application.html.erb")
        expect(text).not_to include("_gv_footer")
      end
    end

    it "lists views for a specific controller" do
      result = described_class.call(controller: "posts", detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("index.html.erb")
      expect(text).to include("show.html.erb")
    end

    it "returns specific view content by path" do
      result = described_class.call(path: "posts/index.html.erb")
      text = result.content.first[:text]
      expect(text).to include("posts/index.html.erb")
      expect(text).to include("Posts")
    end

    it "accepts the full repo-relative path (with the app/views/ prefix) the same as the app/views-relative form" do
      result = described_class.call(path: "app/views/posts/index.html.erb")
      text = result.content.first[:text]
      expect(text).to include("posts/index.html.erb")
      expect(text).to include("Posts")
    end

    it "returns error for non-existent path" do
      result = described_class.call(path: "nonexistent/show.html.erb")
      text = result.content.first[:text]
      expect(text).to include("not found")
    end

    it "prevents path traversal" do
      result = described_class.call(path: "../../etc/passwd")
      expect(result.error?).to be(true)
      expect(result.content.first[:text]).to eq("Path not allowed: ../../etc/passwd")
    end

    it "returns error for unknown controller" do
      result = described_class.call(controller: "zzz_nonexistent")
      text = result.content.first[:text]
      expect(text).to include("No views for")
    end

    it "says which gem's views hold a folder the app's do not, booted, and that a gem may, static" do
      with_fake_gem({ "app/views/fake_gem_space/sessions/new.html.erb" => "<%= raise 'read' %>\n" }) do |dir|
        saved = ActionController::Base.view_paths
        ActionController::Base.append_view_path(File.join(dir, "app/views"))

        expect(described_class.call(controller: "fake_gem_space/sessions").content.first[:text]).to start_with(
          "View folder 'fake_gem_space/sessions' is not in the app: the fake_gem gem (1.0) defines it, " \
          "in `fake_gem-1.0/app/views/fake_gem_space/sessions`."
        )

        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        text = described_class.call(controller: "fake_gem_space/sessions").content.first[:text]
        expect(text).to include("No views for 'fake_gem_space/sessions'.",
                                "_Only the app's own files are read here; a gem may define it, which is read only with the app booted._")
      ensure
        ActionController::Base.view_paths = saved
      end
    end

    it "returns standard detail with partial and stimulus refs" do
      result = described_class.call(controller: "posts", detail: "standard")
      text = result.content.first[:text]
      expect(text).to include("index.html.erb")
      expect(text).to include("renders: posts/post")
      expect(text).to include("stimulus: search, tabs")
    end

    it "returns full detail with template content for a controller" do
      result = described_class.call(controller: "posts", detail: "full")
      text = result.content.first[:text]
      expect(text).to include("```erb")
      expect(text).to include("Posts")
    end

    it "returns hint when full detail used without controller" do
      result = described_class.call(detail: "full")
      text = result.content.first[:text]
      expect(text).to include("controller:")
    end

    context "when the payload recorded no Phlex components" do
      around do |example|
        Dir.mktmpdir("phlex-fallback") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/views/reports"))
          File.write(File.join(dir, "app/views/reports/show.rb"), <<~RUBY)
            class Reports::Show < ApplicationView
              def view_template
                render Components::Reports::Header.new
                link_to "back", root_path
              end
            end
          RUBY
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: { templates: { "reports/show.rb" => { lines: 6, phlex: true } }, partials: {} }
        )
      end

      it "falls back to reading the components and helpers off the file" do
        text = described_class.call(controller: "reports", detail: "standard").content.first[:text]

        expect(text).to include("components: Components::Reports::Header")
        expect(text).to include("helpers: link_to")
      end
    end

    context "with Phlex views" do
      it "lists Phlex views in summary with [phlex] tag" do
        result = described_class.call(controller: "articles", detail: "summary")
        text = result.content.first[:text]
        expect(text).to include("show.rb")
        expect(text).to include("[phlex]")
      end

      it "shows components in summary for Phlex views" do
        result = described_class.call(controller: "articles", detail: "summary")
        text = result.content.first[:text]
        expect(text).to include("components:")
      end

      it "shows components in standard detail for Phlex views" do
        result = described_class.call(controller: "articles", detail: "standard")
        text = result.content.first[:text]
        expect(text).to include("[phlex]")
        expect(text).to include("components:")
        expect(text).to include("Components::Articles::ArticleUser")
      end

      it "shows helpers in standard detail for Phlex views" do
        result = described_class.call(controller: "articles", detail: "standard")
        text = result.content.first[:text]
        expect(text).to include("helpers:")
        expect(text).to include("link_to")
      end

      it "shows stimulus controllers in standard detail for Phlex views" do
        result = described_class.call(controller: "articles", detail: "standard")
        text = result.content.first[:text]
        expect(text).to include("stimulus:")
        expect(text).to include("infinite_scroll")
      end

      it "shows ivars in standard detail for Phlex views" do
        result = described_class.call(controller: "articles", detail: "standard")
        text = result.content.first[:text]
        expect(text).to include("ivars:")
        expect(text).to include("article")
        expect(text).to include("comments")
      end

      it "returns Phlex view content by path" do
        result = described_class.call(path: "articles/show.rb")
        text = result.content.first[:text]
        expect(text).to include("articles/show.rb")
        expect(text).to include("view_template")
      end
    end

    context "caller-supplied paths" do
      it "rejects sensitive caller-supplied paths before any filesystem stat" do
        result = described_class.call(path: "../../config/master.key")
        text = result.content.first[:text]
        expect(text).to match(/not allowed|denied|sensitive/)
      end

      it "denies a sensitive name under app/views" do
        result = described_class.call(path: ".env")
        expect(result.error?).to be(true)
        expect(result.content.first[:text]).to eq("Path not allowed: .env (sensitive file)")
      end

      # The folder of a missing view was globbed as written, and each `{a,b}` doubled the work on every view file.
      it "reads a missing view's folder as a name, never as a glob", :cpu_timed do
        expect(described_class.call(path: "posts/nope.html.erb").content.first[:text]).to include("Files in posts/: posts/_form.html.erb")
        expect(described_class.call(path: "{posts,x}/nope.html.erb").content.first[:text]).not_to include("posts/_form")

        text = nil
        expect(cpu_seconds { text = described_class.call(path: "#{'{a,b}' * 24}/x.erb").content.first[:text] }).to be < 5
        expect(text).to start_with("View not found")
      end
    end

    # The payload-less listing reads the same app/views directory, so its
    # heading has to reconcile against the same files.
    context "when the payload carries no views section" do
      before { allow(described_class).to receive(:cached_context).and_return({}) }

      it "counts layouts and partials in the heading it reads off disk" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text).to match(/# Views \(\d+ templates?, \d+ partials?, \d+ layouts?\)/)
      end

      it "answers the pointer its own heading prints" do
        heading = described_class.call(detail: "summary").content.first[:text]
        expect(heading).to include('`controller:"layouts"`')

        text = described_class.call(controller: "layouts", detail: "summary").content.first[:text]

        expect(text).to include("layouts/application.html.erb")
      end

      it "leaves layouts out of the heading when the listing is one controller" do
        text = described_class.call(controller: "posts", detail: "summary").content.first[:text]

        expect(text).to match(/# Views \(\d+ templates?, \d+ partials?\)/)
        expect(text).not_to include("layout)")
      end

      # The disk listing answered every detail level with one bare file list,
      # and a filter miss with an empty heading.
      it "gives full detail the template content it gives with the section" do
        text = described_class.call(controller: "posts", detail: "full").content.first[:text]

        expect(text).to include("```erb")
        expect(text).to include("Posts")
      end

      it "answers a filter miss as it does with the section" do
        text = described_class.call(controller: "zzz_nonexistent").content.first[:text]

        expect(text).to include("No views for 'zzz_nonexistent'.")
      end
    end

    # The disk listing tested the path on disk for a layouts folder, so an app
    # checked out under one listed no templates at all.
    context "with an app under a folder named layouts and no views section" do
      around do |example|
        Dir.mktmpdir("view-layouts-dir") do |dir|
          root = File.join(dir, "layouts/shop")
          { "layouts/application.html.erb" => "<%= yield %>\n",
            "posts/index.html.erb" => "<h1>Posts</h1>\n",
            "admin/layouts/index.html.erb" => "<h1>Layouts</h1>\n" }.each do |relative, body|
            FileUtils.mkdir_p(File.dirname(File.join(root, "app/views", relative)))
            File.write(File.join(root, "app/views", relative), body)
          end
          @root = root
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "lists every template but the layouts" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text).to include("# Views (2 templates, 0 partials, 1 layout)")
        expect(text).to include("- admin/layouts/index.html.erb").and include("- posts/index.html.erb")
      end
    end

    context "with a layout in a subfolder of app/views/layouts" do
      around do |example|
        Dir.mktmpdir("view-nested-layout") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/layouts/admin"))
          FileUtils.mkdir_p(File.join(root, "app/views/users"))
          File.write(File.join(root, "app/views/layouts/application.html.erb"), "<%= yield %>\n")
          File.write(File.join(root, "app/views/layouts/admin/application.html.erb"), "<aside><%= yield :sidebar %></aside>\n<%= yield %>\n")
          File.write(File.join(root, "app/views/users/index.html.erb"), "<h1>Users</h1>\n")
          @root = root
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: { templates: { "users/index.html.erb" => { lines: 1 } }, partials: {} }
        )
      end

      it "lists it by its path and counts it" do
        layouts = described_class.call(controller: "layouts", detail: "summary").content.first[:text]
        expect(layouts).to include("# Layouts (2 files)")
        expect(layouts).to include("- layouts/admin/application.html.erb (2 lines)").and include("- layouts/application.html.erb (1 line)")

        full = described_class.call(controller: "layouts", detail: "full").content.first[:text]
        expect(full).to include("## layouts/admin/application.html.erb\n```erb\n<aside><%= yield :sidebar %></aside>")

        expect(described_class.call(detail: "summary").content.first[:text]).to include("# Views (1 template, 0 partials, 2 layouts)")
      end
    end

    # Rails hands a partial the keys of either render shape as its locals.
    context "with a partial rendered with locals" do
      around do |example|
        Dir.mktmpdir("view-partial-locals") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/index.html.erb"), %(<%= render "posts/form", post: @post, title: "x" %>\n))
          File.write(File.join(root, "app/views/posts/edit.html.erb"), %(<%= render partial: "posts/form", locals: { post: @post, mode: :edit } %>\n))
          File.write(File.join(root, "app/views/posts/_form.html.erb"), "<p><%= title %></p>\n")
          FileUtils.mkdir_p(File.join(root, "app/views/users"))
          File.write(File.join(root, "app/views/users/index.html.erb"), %(<%= render "users/form", user: @user, note: "a: b" %>\n))
          File.write(File.join(root, "app/views/users/_form.html.erb"), "<p><%= note %></p>\n")
          File.write(File.join(root, "app/views/posts/show.html.erb"), %(<%= render "posts/list", posts: @posts %>\n))
          File.write(File.join(root, "app/views/posts/_list.html.erb"), %(<% posts.each do |i| %><%= render "item", item: i %><% end %>\n))
          File.write(File.join(root, "app/views/posts/_item.html.erb"), "<p><%= item.title %></p>\n")
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "names the keys every render call of that partial passes" do
        text = described_class.call.content.first[:text]

        expect(text).to include("- posts/_form.html.erb (1 line) **locals:** mode, post, title")
        expect(text).to include("- users/_form.html.erb (1 line) **locals:** note, user")
      end

      # A partial only another partial renders gets its locals from that call,
      # its bare name looked up in the rendering partial's folder.
      it "names the keys a partial passes when it renders one, reading each file once" do
        reads = Hash.new(0)
        allow(RailsAiContext::SafeFile).to receive(:read).and_wrap_original do |orig, path, **kwargs|
          reads[path.to_s] += 1
          orig.call(path, **kwargs)
        end

        text = described_class.call(controller: "posts").content.first[:text]

        expect(reads.keys.grep(%r{posts/_list})).not_to be_empty
        expect(reads.values).to all(eq(1))

        expect(text).to include("- posts/_item.html.erb (1 line) **locals:** item")
        expect(text).to include("- posts/_list.html.erb (1 line) **locals:** posts")
      end
    end

    # RenderingHelper#render: after a positional name the hash that follows is
    # the locals whole, so a `locals:` key there is one local named `locals`.
    context "with render calls whose locals Rails reads by its own rules" do
      around do |example|
        Dir.mktmpdir("view-render-locals") do |root|
          %w[posts shared].each { |d| FileUtils.mkdir_p(File.join(root, "app/views", d)) }
          File.write(File.join(root, "app/views/posts/index.html.erb"), %(<%= render "posts/form",\n      post: @post,\n      title: "x" %>\n))
          File.write(File.join(root, "app/views/posts/edit.html.erb"), %(<%= render "posts/form", post: @post, opts: { size: 1 } %>\n))
          File.write(File.join(root, "app/views/posts/show.html.erb"), %(<%= render "shared/badge", locals: { user: current_user } %>\n))
          File.write(File.join(root, "app/views/posts/_form.html.erb"), "<p><%= post.title %></p>\n")
          File.write(File.join(root, "app/views/shared/_badge.html.erb"), "<p>badge</p>\n")
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "names a multi-line call's keys, a nested hash's owner only, and a positional locals: as one local" do
        text = described_class.call.content.first[:text]

        expect(text).to include("- posts/_form.html.erb (1 line) **locals:** opts, post, title")
        expect(text).to include("- shared/_badge.html.erb (1 line) **locals:** locals")
      end
    end

    # ObjectRenderer names the record after `as:` or the partial, and
    # CollectionRenderer#retrieve_variable adds its _counter and _iteration.
    # A bare name is looked up under the controller's prefixes: its own folder, then application.
    context "with records rendered into a partial and a bare name found in application" do
      around do |example|
        Dir.mktmpdir("view-record-locals") do |root|
          %w[posts application].each { |d| FileUtils.mkdir_p(File.join(root, "app/views", d)) }
          File.write(File.join(root, "app/views/posts/index.html.erb"), <<~ERB)
            <%= render partial: "posts/item", collection: @items %>
            <%= render partial: "posts/row", collection: @rows, as: :entry %>
            <%= render "flash", notice: @notice %>
          ERB
          File.write(File.join(root, "app/views/posts/show.html.erb"), %(<%= render partial: "posts/card", object: @post %>\n))
          %w[posts/_item posts/_row posts/_card application/_flash].each do |name|
            File.write(File.join(root, "app/views/#{name}.html.erb"), "<p>x</p>\n")
          end
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "names the record local Rails gives the partial, and the locals of a bare name's application partial" do
        text = described_class.call.content.first[:text]

        expect(text).to include("- posts/_item.html.erb (1 line) **locals:** item, item_counter, item_iteration")
        expect(text).to include("- posts/_row.html.erb (1 line) **locals:** entry, entry_counter, entry_iteration")
        expect(text).to include("- posts/_card.html.erb (1 line) **locals:** card")
        expect(text).to include("- application/_flash.html.erb (1 line) **locals:** notice")
      end
    end

    context "with turbo frames and streams named in comments and strings" do
      around do |example|
        Dir.mktmpdir("view-turbo") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/show.html.erb"), <<~ERB)
            <%# turbo_stream_from "old_stream" %>
            <%# turbo_frame_tag "old_frame" %>
            <% note = "turbo_frame_tag 'ghost_frame'" %>
            <% x = 1 # turbo_stream_from "gone_stream" %>
            <%= turbo_frame_tag "post" do %><% end %>
          ERB
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "lists only the frames and streams the template's Ruby opens" do
        text = described_class.call(controller: "posts").content.first[:text]

        expect(text).to include("- **posts/show.html.erb** (5 lines) - turbo: frame:post\n")
      end
    end

    # A stream whose argument text sat inside a frame id was taken for a
    # duplicate of that frame and dropped.
    context "with a stream named like a frame on the same page" do
      around do |example|
        Dir.mktmpdir("view-turbo-names") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/show.html.erb"), <<~ERB)
            <%= turbo_frame_tag "current_user_menu" do %><% end %>
            <%= turbo_stream_from current_user %>
          ERB
          File.write(File.join(root, "app/views/posts/index.html.erb"), <<~ERB)
            <%= turbo_frame_tag :notifications do %><% end %>
            <%= turbo_stream_from :notifications %>
          ERB
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "lists the stream beside the frame whose id holds its text" do
        text = described_class.call(controller: "posts").content.first[:text]

        expect(text).to include("- **posts/show.html.erb** (2 lines) - turbo: frame:current_user_menu, stream:current_user\n")
        expect(text).to include("- **posts/index.html.erb** (2 lines) - turbo: frame:notifications, stream::notifications\n")
      end
    end

    # A refusal came back as a string in place of the text, so a template
    # holding the same words was taken for a missing file, and full detail
    # fenced the reason as if the file said it.
    context "with a template whose text reads like a refusal" do
      around do |example|
        Dir.mktmpdir("view-refusal-text") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/missing.html.erb"), "<p>(file not found)</p><%= @post.title %>\n")
          File.write(File.join(root, "app/views/posts/index.html.erb"), "<h1>Posts</h1>\n")
          @root = root
          example.run
        end
      end

      include_context "with the views of the temp app at @root"

      it "reads the template's ivars all the same" do
        text = described_class.call(controller: "posts").content.first[:text]

        expect(text).to include("- **posts/missing.html.erb** (1 line) - ivars: post\n")
      end

      it "says outside the fence that a file could not be read" do
        unreadable = File.realpath(File.join(@root, "app/views/posts/index.html.erb"))
        allow(RailsAiContext::SafeFile).to receive(:read).and_call_original
        allow(RailsAiContext::SafeFile).to receive(:read).with(unreadable).and_return(nil)

        text = described_class.call(controller: "posts", detail: "full").content.first[:text]

        expect(text).to include("## posts/index.html.erb\n_Not shown: error reading file._\n")
        expect(text).to include("```erb\n<p>(file not found)</p>")
      end
    end

    context "with form helpers and components the views section counted" do
      around do |example|
        Dir.mktmpdir("view-builders") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/new.html.erb"), %(<%= form_with model: @post do |f| %><% end %>\n<%= render AlertComponent.new %>\n))
          File.write(File.join(root, "app/views/posts/edit.html.erb"), %(<%= form_with model: @post do |f| %><% end %>\n))
          FileUtils.mkdir_p(File.join(root, "app/views/comments"))
          File.write(File.join(root, "app/views/comments/index.html.erb"), %(<%= form_for @comment do |f| %><% end %>\n<p>none</p>\n))
          @root = root
          example.run
        end
      end

      before do
        app = RailsAiContext::StaticApp.new(@root)
        allow(described_class).to receive(:rails_app).and_return(app)
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: RailsAiContext::Introspectors::ViewTemplateIntrospector.new(app).call,
          views: RailsAiContext::Introspectors::ViewIntrospector.new(app).call
        )
      end

      it "names each form helper with its count, and each component" do
        text = described_class.call(controller: "posts").content.first[:text]

        expect(text).to include("**Form builders:** form_with (2)\n")
        expect(text).to include("**ViewComponents:** AlertComponent\n")
      end

      it "counts only the views a controller filter lists" do
        text = described_class.call(controller: "comments").content.first[:text]

        expect(text).to include("**Form builders:** form_for (1)\n")
        expect(text).not_to include("form_with", "ViewComponents")
      end

      it "counts every view when nothing filters the list" do
        text = described_class.call.content.first[:text]

        expect(text).to include("**Form builders:** form_with (2), form_for (1)\n")
        expect(text).to include("**ViewComponents:** AlertComponent\n")
      end
    end

    # An agent edits the view from this text, so it is the file as written.
    context "with a view read by path that holds an icon and repeated classes" do
      let(:source) do
        cls = "px-4 py-2 rounded-lg bg-blue-600 text-white hover:bg-blue-700 focus:outline-none focus:ring-2"
        %(<a class="#{cls}" href="/a"><svg viewBox="0 0 20 20"><path d="M10 0L0 10"/></svg>A</a>\n) +
          %(<a class="#{cls}" href="/b">B</a>\n<a class="#{cls}" href="/c">C</a>\n)
      end

      around do |example|
        Dir.mktmpdir("view-exact") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/orders"))
          File.write(File.join(root, "app/views/orders/index.html.erb"), source)
          FileUtils.mkdir_p(File.join(root, "app/views/layouts"))
          File.write(File.join(root, "app/views/layouts/application.html.erb"), source)
          @root = root
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: { templates: { "orders/index.html.erb" => { lines: 3 } }, partials: {} }
        )
      end

      it "returns the file's exact text" do
        text = described_class.call(path: "orders/index.html.erb").content.first[:text]

        expect(text).to eq("# orders/index.html.erb\n\n```erb\n#{source}\n```")
      end

      it "shows each layout exactly in the full layouts listing" do
        text = described_class.call(controller: "layouts", detail: "full").content.first[:text]

        expect(text).to include("## layouts/application.html.erb\n```erb\n#{source}\n```")
      end

      it "says above a controller's full listing that it shortened icons and repeated classes" do
        text = described_class.call(controller: "orders", detail: "full").content.first[:text]

        expect(text).to include("_Inline SVG icons and repeated class strings are shortened here; read a file by `path:` for its exact text._")
        expect(text).to include("<!-- svg icon -->")
      end

      it "says nothing about shortening when the controller's views had nothing to shorten" do
        File.write(File.join(@root, "app/views/orders/index.html.erb"), "<p>Orders</p>\n")

        text = described_class.call(controller: "orders", detail: "full").content.first[:text]

        expect(text).to include("<p>Orders</p>")
        expect(text).not_to include("shortened")
      end
    end

    context "with a controller that declares its layout" do
      around do |example|
        Dir.mktmpdir("view-layout") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/layouts"))
          FileUtils.mkdir_p(File.join(root, "app/views/users"))
          File.write(File.join(root, "app/views/layouts/admin.html.erb"), "")
          File.write(File.join(root, "app/views/users/index.html.erb"), "<h1>Users</h1>\n")
          @root = root
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: { templates: { "users/index.html.erb" => { lines: 1 } }, partials: {} },
          controllers: { controllers: { "UsersController" => { parent_class: "ActionController::Base", layout: { name: "admin", only: [ "index" ] },
                                                               file: "app/controllers/users_controller.rb" } } }
        )
      end

      it "says which layout the controller's views render in, at every detail level" do
        %w[summary standard full].each do |detail|
          text = described_class.call(controller: "users", detail: detail).content.first[:text]

          expect(text).to include("**Layout:** `admin` (declared in UsersController, only: index); other actions: none")
        end
      end
    end

    # The controller's full listing printed each template as written, while
    # the same template read by path, and every layout, had its secrets
    # filtered.
    context "with a template and a partial that hold a literal secret" do
      around do |example|
        Dir.mktmpdir("view-secrets") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          File.write(File.join(root, "app/views/posts/show.html.erb"), <<~ERB)
            <% api_key = "FAKE-VIEW-KEY-0009" %>
            <%= render "posts/post", post: @post, token: "FAKE-RENDER-SITE-TOKEN-0010" %>
          ERB
          File.write(File.join(root, "app/views/posts/_post.html.erb"), <<~ERB)
            <% secret = "FAKE-PARTIAL-SECRET-0011" %>
            <%= post.title %>
          ERB
          @root = root
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: { templates: { "posts/show.html.erb" => { lines: 2 } }, partials: { "posts/_post.html.erb" => { lines: 2 } } }
        )
      end

      it "filters them in the controller's full listing, as a read by path does" do
        text = described_class.call(controller: "posts", detail: "full").content.first[:text]
        by_path = described_class.call(path: "posts/show.html.erb").content.first[:text]

        expect(text).not_to include("FAKE-")
        expect(text).to include(%(<% api_key = "[FILTERED]" %>), %(token: "[FILTERED]" %>), %(<% secret = "[FILTERED]" %>))
        expect(text).to include("<%= post.title %>")
        expect(by_path).to include(%(<% api_key = "[FILTERED]" %>))
      end
    end

    # A template at the root of app/views has no directory. Splitting its key
    # on "/" made its own filename the group, so the group was empty, the row
    # never printed, and the header counted a file the body never listed.
    context "with a template directly under app/views" do
      before do
        allow(described_class).to receive(:cached_context).and_return(
          view_templates: {
            templates: {
              "notice.text.erb" => { lines: 2 },
              "pdfs/summary.html.erb" => { lines: 2 }
            },
            partials: {}
          }
        )
      end

      it "lists the root template in the standard listing" do
        text = described_class.call.content.first[:text]

        expect(text).to include("# Views (2 templates, 0 partials")
        expect(text).to include("notice.text.erb")
        expect(text).to include("pdfs/summary.html.erb")
      end

      it "groups it under a root heading rather than under its own filename" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text).to include("## (app/views root)")
        expect(text).not_to include("## notice.text.erb/")
      end

      # "(" sorts before every letter, so a plain sort put the bucket that is
      # not a directory ahead of every directory.
      it "lists the root group after the directories" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text.index("## pdfs")).to be < text.index("## (app/views root)")
      end

      it "does not offer the filename as a directory to filter by" do
        text = described_class.call(controller: "notice").content.first[:text]

        expect(text).to include("Directories with views: pdfs")
        expect(text).not_to include("notice.text.erb")
      end

      it "names it once in the full listing of directories" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("`controller:\"pdfs\"`")
        expect(text).not_to include("`controller:\"notice.text.erb\"`")
      end

      # The root bucket is not a directory, so offering it as a filter is the
      # same dead end the filename group was.
      it "does not offer the root bucket as a controller to filter by" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).not_to include("controller:\"(app/views root)\"")
        # The old grouping offered the template's own filename as a directory,
        # which matched nothing when passed back.
        expect(text).not_to include("controller:\"notice.text.erb\"")
        expect(text.scan(/controller:"(?!layouts")/).size).to eq(1)
        expect(text).to include("`path:")
      end
    end

    context "when the app is API-only" do
      around do |example|
        Dir.mktmpdir("api-no-views") do |dir|
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          view_templates: { templates: {}, partials: {} }
        )
      end

      it "reports API-only apps as not applicable instead of an empty listing" do
        response = described_class.call(controller: "users")
        text = response.content.first[:text]
        expect(text).to include("Not applicable")
        expect(text).to include("API-only")
      end

      it "reports API-only apps as not applicable for the default unfiltered listing" do
        response = described_class.call
        text = response.content.first[:text]
        expect(text).to include("Not applicable")
        expect(text).to include("API-only")
      end
    end

    context "when the app is API-only but has real views (e.g. mailer templates)" do
      before do
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          view_templates: {
            templates: { "user_mailer/welcome.html.erb" => { lines: 10 } },
            partials: {}
          }
        )
      end

      it "says unbooted that the views of the engine a test/dummy runs in are not read" do
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        allow(RailsAiContext::PathResolver).to receive(:test_root).and_return("/engine")

        text = described_class.call(controller: "posts").content.first[:text]
        expect(text).to include("_The views of the engine this app runs in are read only with the app booted._")
      end

      it "says unbooted in the view listing and on a path miss that the engine's views are not read" do
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        allow(RailsAiContext::PathResolver).to receive(:test_root).and_return("/engine")
        note = "_The views of the engine this app runs in are read only with the app booted._"

        expect(described_class.call.content.first[:text]).to include(note)
        expect(described_class.call(path: "b3eng/widgets/show.html.erb").content.first[:text]).to include(note)
      end

      it "keeps the original recovery copy for a controller filter miss instead of the API-only note" do
        response = described_class.call(controller: "posts")
        text = response.content.first[:text]
        expect(text).to include("No views for 'posts'")
        expect(text).to include("Directories with views: user_mailer")
        expect(text).not_to include("Not applicable")
      end

      it "lists the real views for the unfiltered default call" do
        response = described_class.call
        text = response.content.first[:text]
        expect(text).to include("user_mailer/welcome.html.erb")
        expect(text).not_to include("Not applicable")
      end
    end

    context "when the app is API-only and keeps the two mailer layouts rails new creates" do
      around do |example|
        Dir.mktmpdir("api-mailer-layouts") do |dir|
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config/application.rb"), "module Demo\n  class Application < Rails::Application\n    config.api_only = true\n  end\nend\n")
          layouts = File.join(dir, "app/views/layouts")
          FileUtils.mkdir_p(layouts)
          File.write(File.join(layouts, "mailer.html.erb"), "<html><body><%= yield %></body></html>\n")
          File.write(File.join(layouts, "mailer.text.erb"), "<%= yield %>\n")
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return(
          api: { api_only: true },
          view_templates: { templates: {}, partials: {} }
        )
      end

      it "counts the layouts instead of saying app/views does not exist" do
        text = described_class.call.content.first[:text]

        expect(text).not_to include("does not exist")
        expect(text).to include("# Views (0 templates, 0 partials, 2 layouts)")
      end

      it "points the full listing at the layouts" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("- `controller:\"layouts\"` (2 layouts)")
      end

      it "says a controller filter miss is a miss, not a missing directory" do
        text = described_class.call(controller: "users").content.first[:text]

        expect(text).not_to include("does not exist")
        expect(text).to include("No views for 'users'. The app has only layouts, listed by `controller:\"layouts\"`.")
      end
    end

    context "when the app puts a view path before app/views, inside it" do
      around do |example|
        Dir.mktmpdir("declared-view-path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config/application.rb"), "config.paths[\"app/views\"].unshift(Rails.root.join(\"app/views/custom\").to_s)\n")
          FileUtils.mkdir_p(File.join(dir, "app/views/custom/posts"))
          File.write(File.join(dir, "app/views/custom/posts/show.html.erb"), "<h1>Post</h1>\n")
          File.write(File.join(dir, "app/views/posts/index.html.erb").tap { |f| FileUtils.mkdir_p(File.dirname(f)) }, "<h1>Posts</h1>\n")
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "files its template under the controller that renders it" do
        expect(described_class.call(controller: "posts").content.first[:text]).to include("- **posts/index.html.erb**", "- **posts/show.html.erb**")
        expect(described_class.call.content.first[:text]).not_to include("custom/")
      end
    end

    context "list_layouts hardening" do
      let(:views_dir) { Rails.root.join("app", "views") }
      let(:layouts_dir) { views_dir.join("layouts") }

      it "does not reveal content of a symlink inside layouts/ that escapes layouts_dir" do
        # Put a secret outside layouts/, symlink it in, and confirm
        # list_layouts(detail:"full") does NOT embed the secret content.
        # The fix applies separator-aware realpath containment per file.
        FileUtils.mkdir_p(layouts_dir)
        secret_dir = Rails.root.join("tmp", "_gv_layout_escape_#{Process.pid}")
        FileUtils.mkdir_p(secret_dir)
        secret_file = secret_dir.join("secret.html.erb")
        File.write(secret_file, "<!-- LAYOUT ESCAPE SECRET -->")

        symlink = layouts_dir.join("gv_escape_#{Process.pid}.html.erb")
        File.symlink(secret_file, symlink)

        result = described_class.call(controller: "layouts", detail: "full")
        text = result.content.first[:text]
        expect(text).not_to include("LAYOUT ESCAPE SECRET")
      ensure
        FileUtils.rm_f(symlink) if defined?(symlink)
        FileUtils.rm_rf(secret_dir) if defined?(secret_dir)
      end

      it "does not read a symlinked sensitive file inside layouts/" do
        # The link has a template name, so the layout listing picks it up, and
        # its target stays under app/views, so only the sensitive check on the
        # realpath can refuse it.
        FileUtils.mkdir_p(layouts_dir)
        secret = views_dir.join("_gv_layout_master_#{Process.pid}.key")
        File.write(secret, "should-never-leak-as-layout")
        symlink = layouts_dir.join("gv_layout_key_#{Process.pid}.html.erb")
        File.symlink(secret, symlink)

        result = described_class.call(controller: "layouts", detail: "full")
        text = result.content.first[:text]
        expect(text).not_to include("should-never-leak-as-layout")
      ensure
        FileUtils.rm_f(symlink) if defined?(symlink)
        FileUtils.rm_f(secret) if defined?(secret)
      end
    end
  end

  describe "a variant and a locale of one template" do
    around do |example|
      Dir.mktmpdir("view-alternates") do |dir|
        @root = File.realpath(dir)
        FileUtils.mkdir_p(File.join(@root, "app/views/posts"))
        File.write(File.join(@root, "app/views/posts/show.html.erb"), "<%= @post.title %>\n")
        File.write(File.join(@root, "app/views/posts/show.html+mobile.erb"), "<%= @post.title %>\n")
        File.write(File.join(@root, "app/views/posts/show.fr.html.erb"), "<%= @post.title %>\n")
        example.run
      end
    end

    before { allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root)) }

    let(:templates) do
      %w[posts/show.html.erb posts/show.html+mobile.erb posts/show.fr.html.erb].to_h { |t| [ t, { lines: 1 } ] }
    end

    %w[summary standard].each do |detail|
      it "ties each to show in the #{detail} listing" do
        allow(described_class).to receive(:cached_context).and_return(view_templates: { templates: templates, partials: {} })
        text = described_class.call(controller: "posts", detail: detail).content.first[:text]

        expect(text).to match(/posts\/show\.html\+mobile\.erb\** \(1 line\).*`mobile` variant of `show`/)
        expect(text).to match(/posts\/show\.fr\.html\.erb\** \(1 line\).*`fr` locale of `show`/)
        expect(text).not_to match(/posts\/show\.html\.erb.*of `show`/)
      end
    end

    %w[summary standard].each do |detail|
      it "ties a partial's variant to its partial in the #{detail} listing" do
        partials = { "posts/_card.html.erb" => { lines: 1 }, "posts/_card.html+mobile.erb" => { lines: 1, fields: %w[title] } }
        allow(described_class).to receive(:cached_context).and_return(view_templates: { templates: {}, partials: partials })
        text = described_class.call(controller: "posts", detail: detail).content.first[:text]

        expect(text).to match(/posts\/_card\.html\+mobile\.erb \(1 line\) `mobile` variant of `card`/)
        expect(text).not_to match(/posts\/_card\.html\.erb.*of `card`/)
      end
    end

    it "labels a locale the app makes available in any spelling, unbooted from the locale files" do
      FileUtils.mkdir_p(File.join(@root, "config/locales"))
      File.write(File.join(@root, "config/locales/zh-Hant.yml"), "zh-Hant:\n  hello: Ni hao\n")
      listing = { templates: { "posts/index.zh-Hant.html.erb" => { lines: 1 } }, partials: {} }
      allow(described_class).to receive(:cached_context).and_return(view_templates: listing)

      expect(described_class.call(controller: "posts", detail: "summary").content.first[:text]).to include("`zh-Hant` locale of `index`")
    end

    it "labels a locale the app makes available in any spelling, booted from I18n" do
      listing = { templates: { "posts/index.zh-Hant.html.erb" => { lines: 1 } }, partials: {} }
      allow(RailsAiContext).to receive(:default_app).and_return(Rails.application)
      allow(described_class).to receive(:cached_context).and_return(view_templates: listing)
      allow(I18n).to receive(:available_locales).and_return([ :en, :"zh-Hant" ])

      expect(described_class.call(controller: "posts", detail: "summary").content.first[:text]).to include("`zh-Hant` locale of `index`")
    end

    it "ties each to show when the listing is read off disk" do
      allow(described_class).to receive(:cached_context).and_return({})
      text = described_class.call(controller: "posts", detail: "summary").content.first[:text]

      expect(text).to include("- posts/show.html+mobile.erb (1 line) `mobile` variant of `show`")
      expect(text).to include("- posts/show.fr.html.erb (1 line) `fr` locale of `show`")
    end

    it "ties each to show in the plain file list left when the templates cannot be read" do
      allow(described_class).to receive(:cached_context).and_return({})
      allow_any_instance_of(RailsAiContext::Introspectors::ViewTemplateIntrospector).to receive(:call).and_raise(RuntimeError, "unreadable")
      text = described_class.call(controller: "posts", detail: "summary").content.first[:text]

      expect(text).to include("- posts/show.html+mobile.erb - `mobile` variant of `show`")
      expect(text).to include("_The templates could not be read, so this is the file list at any detail level")
    end
  end
end
