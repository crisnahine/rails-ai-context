# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::ViewIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "discovers layouts as hashes with name key" do
      names = result[:layouts].map { |l| l[:name] }
      expect(names).to include("application.html.erb")
    end

    # Without a subfolder under layouts/ there is no directory for the
    # listing to leak, so this builds one.
    context "with a layout in a subfolder of app/views/layouts" do
      let(:dir) { File.join(Rails.root, "app/views/layouts/vi_admin") }

      before do
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, "application.html.erb"), "<%= yield %>\n")
      end

      after { FileUtils.rm_rf(dir) }

      it "names it by its path under layouts/ and does not include directories in layouts" do
        names = result[:layouts].map { |l| l[:name] }
        expect(names).to include("vi_admin/application.html.erb")
        expect(names).not_to include("vi_admin")
        names.each do |name|
          full_path = File.join(Rails.root, "app/views/layouts", name)
          expect(File.file?(full_path)).to be(true), "Expected #{name} to be a file, not a directory"
        end
      end
    end

    context "with a partial under app/views/layouts" do
      let(:partial) { File.join(Rails.root, "app/views/layouts/_vi_footer.html.erb") }

      before { File.write(partial, "<footer></footer>\n") }
      after { FileUtils.rm_f(partial) }

      it "reads it as a partial, not as a layout" do
        expect(result[:layouts].map { |l| l[:name] }).not_to include("_vi_footer.html.erb")
        expect(result[:partials][:per_controller]["layouts"]).to include("_vi_footer.html.erb")
      end
    end

    it "discovers templates grouped by controller" do
      expect(result[:templates]).to have_key("posts")
      expect(result[:templates]["posts"]).to include("index.html.erb")
      expect(result[:templates]["posts"]).to include("show.html.erb")
    end

    context "with a non-template file whose name starts with an underscore" do
      let(:asset_path) { File.join(Rails.root, "app/views/posts/_logo.png") }
      let(:dir_path) { File.join(Rails.root, "app/views/posts/_bits") }

      before do
        File.binwrite(asset_path, "\x89PNG\r\n")
        FileUtils.mkdir_p(dir_path)
      end

      after do
        FileUtils.rm_f(asset_path)
        FileUtils.rm_rf(dir_path)
      end

      it "does not list it as a partial" do
        listed = result[:partials][:per_controller]["posts"].to_a
        expect(listed).not_to include("_logo.png")
        expect(listed).not_to include("_bits")
      end
    end

    it "excludes partials from templates" do
      result[:templates].each do |_controller, templates|
        templates.each do |t|
          expect(t).not_to start_with("_")
        end
      end
    end

    it "excludes layouts from templates" do
      expect(result[:templates]).not_to have_key("layouts")
    end

    it "discovers partials in per_controller" do
      expect(result[:partials][:per_controller]).to have_key("posts")
      expect(result[:partials][:per_controller]["posts"]).to include("_post.html.erb")
    end

    it "returns shared partials as sorted array" do
      expect(result[:partials][:shared]).to eq([ "_status_badge.html.erb" ])
    end

    context "with a second partial in app/views/shared" do
      let(:partial) { File.join(Rails.root, "app/views/shared/_alert.html.erb") }

      before { File.write(partial, "<div role=\"alert\"></div>\n") }
      after { FileUtils.rm_f(partial) }

      it "lists shared partials by name, not under per_controller" do
        expect(result[:partials][:shared]).to eq([ "_alert.html.erb", "_status_badge.html.erb" ])
        expect(result[:partials][:per_controller]).not_to have_key("shared")
      end
    end

    context "with a class kept under app/helpers" do
      let(:dir) { File.join(Rails.root, "app/helpers/vi_wiki_pages") }

      before do
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, "at_version.rb"), "class ViWikiPages::AtVersion < SimpleDelegator\n  def latest_version; end\nend\n")
        File.write(File.join(dir, "titles_helper.rb"), "module ViWikiPages::TitlesHelper\n  def wiki_title; end\nend\n")
      end

      after { FileUtils.rm_rf(dir) }

      it "lists the module helper and leaves the class out" do
        files = result[:helpers].map { |h| h[:file] }
        expect(files).to include("vi_wiki_pages/titles_helper.rb")
        expect(files).not_to include("vi_wiki_pages/at_version.rb")
      end
    end

    context "with a helper in an in-repo engine" do
      let(:engines) { File.join(Rails.root, "engines") }
      let(:dir) { File.join(engines, "vi_billing/app/helpers") }

      before do
        @made_engines = !Dir.exist?(engines)
        FileUtils.mkdir_p(dir)
        File.write(File.join(dir, "vi_invoice_helper.rb"), "module ViInvoiceHelper\n  def vi_invoice_badge; end\nend\n")
      end

      after { FileUtils.rm_rf(@made_engines ? engines : File.join(engines, "vi_billing")) }

      it "lists it by its path from the root, as rails_get_helper_methods does" do
        helper = result[:helpers].find { |h| h[:file] == "engines/vi_billing/app/helpers/vi_invoice_helper.rb" }
        expect(helper && helper[:methods]).to eq([ "vi_invoice_badge" ])
        expect(result[:helpers].map { |h| h[:file] }).to include("application_helper.rb")
      end
    end

    # helper :all mixes in the module's instance methods only, and a concern's module is named without Concerns::.
    context "with singleton methods and a concern under app/helpers" do
      let(:files) { [ File.join(Rails.root, "app/helpers/vi_rows_helper.rb"), File.join(Rails.root, "app/helpers/concerns/vi_badges_helper.rb") ] }

      before do
        FileUtils.mkdir_p(File.dirname(files.last))
        File.write(files.first, "module ViRowsHelper\n  class Row\n    def row_user; end\n  end\n  def self.build; end\n  def full_name; end\nend\n")
        File.write(files.last, "module ViBadgesHelper\n  def vi_badge; end\nend\n")
      end

      after do
        FileUtils.rm_f(files)
        Dir.rmdir(File.dirname(files.last)) if Dir.empty?(File.dirname(files.last))
      end

      it "lists only the instance methods of the module the file is named for, as HelperNames reads them" do
        methods = result[:helpers].to_h { |h| [ h[:file], h[:methods] ] }
        expect(methods.values_at("vi_rows_helper.rb", "concerns/vi_badges_helper.rb")).to eq([ [ "full_name" ], [ "vi_badge" ] ])
      end
    end

    it "extracts helpers with methods" do
      helper_files = result[:helpers].map { |h| h[:file] }
      expect(helper_files).to include("application_helper.rb", "posts_helper.rb")

      app_helper = result[:helpers].find { |h| h[:file] == "application_helper.rb" }
      expect(app_helper[:methods]).to include("page_title")

      posts_helper = result[:helpers].find { |h| h[:file] == "posts_helper.rb" }
      expect(posts_helper[:methods]).to include("post_excerpt")
    end

    it "detects erb template engine" do
      expect(result[:template_engines]).to include("erb")
    end

    it "detects form builders used in views" do
      expect(result[:form_builders_detected]).to be_a(Hash)
      expect(result[:form_builders_detected]["form_with"]).to be >= 1
    end

    it "returns component_usage as array" do
      expect(result[:component_usage]).to be_an(Array)
    end

    context "with component render calls in views" do
      let(:fixture_view) { File.join(Rails.root, "app/views/posts/components_test.html.erb") }

      before do
        File.write(fixture_view, <<~ERB)
          <%= render AlertComponent.new(message: "Hello") %>
          <%= render CardComponent.new(title: "World") %>
        ERB
      end

      after { FileUtils.rm_f(fixture_view) }

      it "detects component usage from render calls" do
        expect(result[:component_usage]).to include("AlertComponent", "CardComponent")
      end
    end
  end

  describe ".components_in" do
    it "names the components a Phlex view renders as the view template introspector does" do
      source = "class Views::Cards < Phlex::HTML\n  def view_template\n    render((CardComponent.new))\n    renderBadgeComponent.new\n  end\nend\n"

      expect(described_class.components_in("app/views/cards.rb", source)).to eq([ "CardComponent" ])
      expect(described_class.components_in("app/views/cards.rb", source))
        .to eq(RailsAiContext::Introspectors::ViewTemplateIntrospector.extract_phlex_component_renders(source))
    end
  end

  describe "views under an in-repo plugin" do
    def introspect(root)
      described_class.new(RailsAiContext::StaticApp.new(root)).call
    end

    around do |example|
      Dir.mktmpdir do |root|
        @root = root
        FileUtils.mkdir_p(File.join(root, "app/views/posts"))
        File.write(File.join(root, "app/views/posts/index.html.erb"), "<%= form_with url: '/' %>\n")
        FileUtils.mkdir_p(File.join(root, "plugins/chat/app/views/user_notifications"))
        FileUtils.mkdir_p(File.join(root, "plugins/chat/app/models"))
        File.write(File.join(root, "plugins/chat/plugin.rb"), "# plugin\n")
        File.write(File.join(root, "plugins/chat/app/views/user_notifications/chat_summary.html.haml"),
                   "= simple_form_for @chat do |f|\n  = render ChatCardComponent.new\n")
        File.write(File.join(root, "plugins/chat/app/views/user_notifications/_row.html.haml"), "%div row\n")
        RailsAiContext::PathResolver.clear_code_roots
        example.run
      end
    end

    it "counts the plugin's template under its own controller" do
      expect(introspect(@root)[:templates]["user_notifications"]).to eq([ "chat_summary.html.haml" ])
    end

    it "counts the plugin's partial" do
      expect(introspect(@root)[:partials][:per_controller]["user_notifications"]).to eq([ "_row.html.haml" ])
    end

    it "reads the plugin's template engine, form builder and component" do
      result = introspect(@root)

      expect(result[:template_engines]).to include("haml")
      expect(result[:form_builders_detected]).to include("simple_form_for")
      expect(result[:component_usage]).to include("ChatCardComponent")
    end
  end

  describe "the form helpers and components views use" do
    def introspect(files)
      Dir.mktmpdir do |root|
        files.each do |relative, body|
          path = File.join(root, "app/views", relative)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, body)
        end
        return described_class.new(RailsAiContext::StaticApp.new(root)).call
      end
    end

    it "counts no form helper inside an ERB comment, a Ruby comment or a string" do
      source = <<~ERB
        <%# old: simple_form_for @post do |f| %>
        <% x = 1 # form_for @post do |f| %>
        <% hint = "semantic_form_for @post" %>
        <%= form_with model: @post do |f| %><% end %>
      ERB

      expect(introspect("posts/new.html.erb" => source)[:form_builders_detected]).to eq("form_with" => 1)
    end

    it "counts no component rendered inside an ERB comment, a Ruby comment or a string" do
      source = <<~ERB
        <%# render OldComponent.new %>
        <% # render LegacyComponent.new %>
        <% note = "render GhostComponent.new" %>
        <%= render AlertComponent.new(message: "Hi") %>
      ERB

      expect(introspect("posts/show.html.erb" => source)[:component_usage]).to eq([ "AlertComponent" ])
    end
  end

  # `layout "admin/application"` renders layouts/admin/application, so a
  # layout in a subfolder is named by its path under layouts/ and never merges
  # with the top-level one of the same file name.
  describe "a layout in a subfolder of app/views/layouts" do
    it "is listed by its path under layouts/ with its own slots" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/views/layouts/admin"))
        File.write(File.join(root, "app/views/layouts/application.html.erb"), "<html><body><%= yield %></body></html>\n")
        File.write(File.join(root, "app/views/layouts/admin/application.html.erb"),
                   "<html><body><aside><%= yield :sidebar %></aside><%= yield %></body></html>\n")

        expect(described_class.new(RailsAiContext::StaticApp.new(root)).call[:layouts]).to eq([
          { name: "admin/application.html.erb", yields: [ "sidebar", "(main)" ] },
          { name: "application.html.erb", yields: [ "(main)" ] }
        ])
      end
    end
  end

  describe "what a layout yields" do
    def yields_for(name, source)
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/views/layouts"))
        File.write(File.join(root, "app/views/layouts", name), source)
        layouts = described_class.new(RailsAiContext::StaticApp.new(root)).call[:layouts]
        return layouts.first[:yields]
      end
    end

    it "reads the main yield and named ones in ERB, whatever wraps them" do
      source = <<~ERB
        <% right_side = (yield :right_side).presence %>
        <% if content_for?(:head) %><%= yield(:head) %><% end %>
        <p>These results yield nothing.</p>
        <%# yield :commented_out %>
        <main><%= yield %></main>
      ERB

      expect(yields_for("application.html.erb", source)).to eq([ "right_side", "head", "(main)" ])
    end

    it "reads no yield or content_for inside a Ruby string or a Ruby comment" do
      source = %(<%= yield %>\n<% t = "yield :ghost_slot" %>\n<% x = 1 # content_for :old_slot %>\n)

      expect(yields_for("application.html.erb", source)).to eq([ "(main)" ])
    end

    it "does not read a content_for that sets content as one the layout yields" do
      source = %(<% content_for :title, "Home" %>\n<% content_for :js do %>x<% end %>\n<%= content_for(:head) %><%= yield %>\n)

      expect(yields_for("setter.html.erb", source)).to eq([ "head", "(main)" ])
    end

    it "reads no parenthesised content_for with a block or a value as a yield, in any template" do
      erb = %(<% content_for(:head) do %>x<% end %>\n<% content_for(:foot) { "x" } %>\n<% content_for("title", "Home") %>\n<%= yield %>\n)

      expect(yields_for("parens.html.erb", erb)).to eq([ "(main)" ])
      expect(yields_for("parens.html.haml", "- content_for(:bar) do\n  x\n= yield\n")).to eq([ "(main)" ])
      expect(yields_for("parens.html.slim", "- content_for(:bar) do\n  | x\n== yield\n")).to eq([ "(main)" ])
    end

    it "reads no yield out of HAML or Slim prose" do
      expect(yields_for("prose.html.haml", "%p Crops yield more\nFarms yield - and grow\n%main= yield :body\n")).to eq([ "body" ])
      expect(yields_for("prose.html.slim", "p Crops yield more\nmain == yield(:body)\n")).to eq([ "body" ])
    end

    it "reads a yield inside a HAML attribute hash or a Slim attribute value" do
      expect(yields_for("meta.html.haml", %(%meta{content: content_for?(:description) ? yield(:description) : "x"}\n)))
        .to eq([ "description" ])
      expect(yields_for("meta.html.slim", %(meta property="og:image" content=yield(:image)\n))).to eq([ "image" ])
    end

    it "reads a yield a HAML or Slim text line interpolates" do
      expect(yields_for("title.html.haml", "%title\n  Shop: \#{yield(:title)}\n%body= yield\n")).to eq([ "title", "(main)" ])
      expect(yields_for("title.html.slim", "title \#{yield(:title)}\nbody == yield\n")).to eq([ "title", "(main)" ])
      expect(yields_for("tag.html.haml", "%title \#{yield(:title)}\n")).to eq([ "title" ])
    end

    it "reads HAML" do
      expect(yields_for("admin.html.haml", "%head= yield :head\n%body\n  = yield\n-# = yield :old\n"))
        .to eq([ "head", "(main)" ])
    end

    it "reads Slim" do
      expect(yields_for("bare.html.slim", "- if content_for?(:foot)\n  == yield(:foot)\nmain == yield\n"))
        .to eq([ "foot", "(main)" ])
    end
  end
end
