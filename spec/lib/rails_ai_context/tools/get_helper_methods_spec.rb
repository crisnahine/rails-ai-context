# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Tools::GetHelperMethods do
  before { described_class.reset_cache! }

  describe ".call" do
    it "lists all helpers with default params" do
      result = described_class.call
      text = result.content.first[:text]
      expect(text).to be_a(String)
      expect(text.length).to be > 0
      expect(text).to include("Helpers")
    end

    it "lists helpers with method counts for detail:summary" do
      result = described_class.call(detail: "summary")
      text = result.content.first[:text]
      expect(text).to include("ApplicationHelper")
      expect(text).to include("PostsHelper")
      expect(text).to include("- 1 method")
    end

    it "lists helpers with method signatures for detail:standard" do
      result = described_class.call(detail: "standard")
      text = result.content.first[:text]
      expect(text).to include("ApplicationHelper")
      expect(text).to include("page_title")
      expect(text).to include("- `post_excerpt(post, length: 100)`")
    end

    it "starts detail:full with the detail:standard listing" do
      standard = described_class.call(detail: "standard").content.first[:text]
      full = described_class.call(detail: "full").content.first[:text]

      expect(full).to start_with(standard)
    end

    context "at detail:full in an app whose Gemfile names helper gems its views call" do
      around do |example|
        Dir.mktmpdir("helper-gems") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def page_title = \"t\"\nend\n")
          File.write(File.join(dir, "Gemfile"), %(gem "devise"\ngem "pagy"\n))
          File.write(File.join(dir, "app/views/posts/index.html.erb"), "<%= current_user %> <%= pagy_nav(@pagy) %>\n")
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "lists the app's helpers and names no gem's, saying those are not listed" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("## ApplicationHelper", "- `page_title`")
        expect(text).to include("_Helpers that gems or on_load hooks add are not listed here._")
        expect(text).not_to include("Framework Helpers")
        expect(text).not_to include("pagy_nav")
      end
    end

    context "at detail:full, static, in an app whose lockfile holds helper gems" do
      around do |example|
        Dir.mktmpdir("helper-lock") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def page_title = \"t\"\nend\n")
          File.write(File.join(dir, "config/routes.rb"), "Rails.application.routes.draw do\n  devise_for :members\nend\n")
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      def lock(gems)
        File.write(File.join(@root, "Gemfile"), gems.keys.map { |name| %(gem "#{name}"\n) }.join)
        File.write(File.join(@root, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n" \
                   "#{gems.map { |name, version| "    #{name} (#{version})\n" }.join}\nPLATFORMS\n  ruby\n\n" \
                   "DEPENDENCIES\n#{gems.keys.map { |name| "  #{name}\n" }.join}")
      end

      def full_text = described_class.call(detail: "full").content.first[:text]

      it "names Devise's helpers by the devise_for scope the routes spell, and says where the names come from" do
        lock("devise" => "4.9.4", "turbo-rails" => "2.0.11")

        text = full_text
        expect(text).to include("## Framework Helpers\n_Named from the gems the lockfile holds; the helpers were not read from the gems._\n" \
                                "- **Devise:** `current_member`, `member_signed_in?`, `member_session`\n" \
                                "- **Turbo:** `turbo_frame_tag`, `turbo_stream_from`, `turbo_stream`\n")
        expect(text).to include("_Other helpers that gems or on_load hooks add are not listed here._")
        expect(text).not_to include("current_user")
      end

      it "gives only Devise's pattern when no devise_for scope is readable" do
        lock("devise" => "4.9.4")
        File.write(File.join(@root, "config/routes.rb"), "Rails.application.routes.draw do\n  devise_for(*AUTH_SCOPES)\nend\n")

        expect(full_text).to include("- **Devise:** names follow each `devise_for` scope: `current_<scope>`, `<scope>_signed_in?`, " \
                                     "`<scope>_session`; no `devise_for` scope was read here\n")
        expect(full_text).not_to include("current_member", "current_user")
      end

      it "names Devise's helpers under the as an enclosing scope gives the mapping" do
        lock("devise" => "4.9.4")
        File.write(File.join(@root, "config/routes.rb"), "Rails.application.routes.draw do\n  namespace :admin do\n    devise_for :users\n  end\nend\n")

        expect(full_text).to include("- **Devise:** `current_admin_user`, `admin_user_signed_in?`, `admin_user_session`\n")
      end

      it "reads the name an `as:` or `singular:` option gives the Devise mapping" do
        lock("devise" => "4.9.4")
        File.write(File.join(@root, "config/routes.rb"),
                   "Rails.application.routes.draw do\n  devise_for :users, as: :staff\n  devise_for :people, singular: :member\nend\n")

        expect(full_text).to include("- **Devise:** `current_staff_user`, `staff_user_signed_in?`, `staff_user_session`, " \
                                     "`current_member`, `member_signed_in?`, `member_session`\n")
      end

      it "names pagy_nav only for a pagy version that ships it" do
        lock("pagy" => "43.0.2")
        expect(full_text).not_to include("pagy_nav", "Framework Helpers")

        lock("pagy" => "9.3.4")
        expect(full_text).to include("- **Pagy:** `pagy_nav`, `pagy_info`")
      end

      it "names Webpacker's image_pack_path only for a version that ships it, on one line either way" do
        lock("webpacker" => "5.4.4")
        expect(full_text).to include("- **Webpacker:** `asset_pack_path`, `asset_pack_url`\n")
        expect(full_text).not_to include("image_pack_path")

        lock("webpacker" => "6.0.0.rc.6")
        expect(full_text.scan("**Webpacker:**").size).to eq(1)
        expect(full_text).to include("- **Webpacker:** `asset_pack_path`, `asset_pack_url`, `image_pack_path`, `image_pack_url`\n")
      end

      it "names nothing for a gem the lockfile does not hold" do
        lock("rails" => "8.0.2")

        expect(full_text).not_to include("Framework Helpers", "Devise", "turbo_frame_tag")
        expect(full_text).to include("_Helpers that gems or on_load hooks add are not listed here._")
      end

      it "prints no such section booted, where the running app's names are read instead" do
        lock("devise" => "4.9.4", "pagy" => "9.3.4")
        allow(described_class).to receive(:booted_app?).and_return(true)
        stub_const("ApplicationController", Class.new(ActionController::Base))

        expect(full_text).not_to include("Framework Helpers", "pagy_nav", "current_member")
      end
    end

    context "when a helper's name shows up in a view only inside another name" do
      around do |example|
        Dir.mktmpdir("helper-words") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/views/posts"))
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          File.write(File.join(dir, "app/helpers/application_helper.rb"), <<~RUBY)
            module ApplicationHelper
              def title(text) = content_for(:title, text)
              def icon(name) = tag.i(class: "icon-\#{name}")
              def helper_m1 = 1
              def admin? = true
              def share_path = "#"
            end
          RUBY
          File.write(File.join(dir, "app/views/posts/show.html.erb"),
                     %(<title>Posts</title>\n<h1><%= @post.subtitle %></h1>\n<i class="icon-edit"></i>\n) +
                     %(<%= helper_m10 %> <%= link_to "Edit title", "#" %> <%= render "form", title: "x" %>\n))
          File.write(File.join(dir, "app/views/posts/index.html.erb"),
                     %(<% title "Posts" %>\n<%= icon :edit %>\n<%= admin? ? helper_m1 : "" %>\n))
          File.write(File.join(dir, "app/views/posts/edit.html.haml"), %(= title("Edit")\n))
          File.write(File.join(dir, "app/views/posts/new.html.haml"), %(%a(href=share_path) Share\n))
          File.write(File.join(dir, "app/views/posts/list.html.slim"), %(h1 Posts\np = icon :edit\np Hello \#{helper_m1}\n))
          File.write(File.join(dir, "app/views/posts/head.html.haml"), %(%head\n  %title Posts\n%p Pick a title, admin?\n))
          File.write(File.join(dir, "app/views/posts/heading.html.slim"), %(title Posts\np Pick a title, admin?\n))
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "counts only a view that calls the helper by its own name" do
        text = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]
        refs = text[/## View References\n(.*?)(?:\n\n|\z)/m, 1]

        expect(refs.lines.map(&:chomp)).to contain_exactly(
          "- `title` used in: posts/edit.html.haml, posts/index.html.erb",
          "- `icon` used in: posts/index.html.erb, posts/list.html.slim",
          "- `helper_m1` used in: posts/index.html.erb, posts/list.html.slim",
          "- `admin?` used in: posts/index.html.erb",
          "- `share_path` used in: posts/new.html.haml"
        )
      end
    end

    # Rendering either partial with `locals: { title: "Local" }` prints <h1>Local</h1> on Rails 7.1 and later (haml 7.4 too):
    # the strict locals comment makes `title` a keyword argument of the template. Rails 7.0 ignores the comment.
    context "when a template declares a strict local named like a helper" do
      around do |example|
        Dir.mktmpdir("helper-strict-locals") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/views/application"))
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def title = \"Shop\"\nend\n")
          File.write(File.join(dir, "app/views/application/_heading.html.haml"), "-# locals: (title:)\n%h1= title\n")
          File.write(File.join(dir, "app/views/application/_heading_erb.html.erb"), "<%# locals: (title:) -%>\n<h1><%= title %></h1>\n")
          File.write(File.join(dir, "app/views/application/_plain.html.erb"), "<h1><%= title %></h1>\n")
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
        allow(RailsAiContext::Introspectors::RailsVersion).to receive(:of).and_return("7.1.6")
      end

      it "counts no reference where the bare name reads the local" do
        text = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]

        expect(text).to include("`title` used in: application/_plain.html.erb\n")
      end

      # Ruby sends `title("Home")` to the method even when a local named title exists.
      it "counts a call with parentheses, which never reads the local" do
        File.write(File.join(@root, "app/views/application/_called.html.erb"), "<%# locals: (title:) -%>\n<h1><%= title(\"Home\") %></h1>\n")
        text = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]

        expect(text).to include("`title` used in: application/_called.html.erb, application/_plain.html.erb\n")
      end

      it "counts the reference on Rails 7.0, which reads no strict locals comment" do
        File.write(File.join(@root, "Gemfile.lock"), "GEM\n  specs:\n    rails (7.0.8)\n    railties (7.0.8)\n\nDEPENDENCIES\n  rails\n")
        allow(RailsAiContext::Introspectors::RailsVersion).to receive(:of).and_call_original
        previous = RailsAiContext.tier
        RailsAiContext.tier = :static
        text = begin
          described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]
        ensure
          RailsAiContext.tier = previous
        end

        expect(text).to include("`title` used in: application/_heading.html.haml, application/_heading_erb.html.erb, application/_plain.html.erb")
      end
    end

    # Ruby reads `item` after `do |item|` and `status` after `status = 1` as locals, so neither call reaches the helper.
    context "when a template binds a local named like a helper" do
      it "counts a reference only where the bare name is not yet the local" do
        Dir.mktmpdir("helper-template-locals") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/items"))
          FileUtils.mkdir_p(File.join(root, "app/helpers"))
          File.write(File.join(root, "app/helpers/items_helper.rb"), "module ItemsHelper\n  def item = nil\n  def status = nil\nend\n")
          File.write(File.join(root, "app/views/items/index.html.erb"), "<% @items.each do |item| %><%= item.name %><% end %>\n")
          File.write(File.join(root, "app/views/items/show.html.erb"), "<% status = 1 %><%= status %>\n")
          File.write(File.join(root, "app/views/items/edit.html.erb"), "<%= status %><% status = 1 %><%= item(1) %><% [1].each { |item| item } %>\n")
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(root))
          allow(described_class).to receive(:cached_context).and_return({})

          text = described_class.call(helper: "ItemsHelper", detail: "full").content.first[:text]

          expect(text.lines.map(&:chomp)).to include("- `item` used in: items/edit.html.erb", "- `status` used in: items/edit.html.erb")
        end
      end

      # A local bound inside a block ends with it, a parameter default calls the method, `x += 1` reads a
      # local, and `title "x"` with arguments is a call whatever locals exist.
      it "reads locals as Ruby scopes them" do
        Dir.mktmpdir("helper-template-scopes") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/items"))
          FileUtils.mkdir_p(File.join(root, "app/helpers"))
          File.write(File.join(root, "app/helpers/items_helper.rb"), "module ItemsHelper\n  def status = nil\n  def title(*) = nil\n  def count = nil\n  def item = nil\nend\n")
          File.write(File.join(root, "app/views/items/index.html.erb"), "<% @items.each do |i| %><% status = i.status %><%= status %><% end %>\n<p><%= status %></p>\n")
          File.write(File.join(root, "app/views/items/show.html.erb"), "<% [1].each do |a, b = title| %><%= a %><% end %><% count += 1 %>\n")
          File.write(File.join(root, "app/views/items/edit.html.erb"), "<% title = 1 %><%= title \"Edit\" %>\n")
          File.write(File.join(root, "app/views/items/new.html.haml"), "- count = 1\n%p= count\n- @items.each do |item|\n  %p= item.name\n")
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(root))
          allow(described_class).to receive(:cached_context).and_return({})

          lines = described_class.call(helper: "ItemsHelper", detail: "full").content.first[:text].lines.map(&:chomp)

          expect(lines).to include("- `status` used in: items/index.html.erb", "- `title` used in: items/edit.html.erb, items/show.html.erb")
          expect(lines.grep(/`(?:count|item)` used in/)).to be_empty
        end
      end
    end

    context "when a view names a helper only in a Ruby comment inside a code tag" do
      it "counts no reference from that view" do
        Dir.mktmpdir("helper-comment") do |root|
          FileUtils.mkdir_p(File.join(root, "app/views/posts"))
          FileUtils.mkdir_p(File.join(root, "app/helpers"))
          File.write(File.join(root, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def status_badge(article) = article\nend\n")
          File.write(File.join(root, "app/views/posts/show.html.erb"), "<% # status_badge(article) %>\n<%\n  # status_badge(@post)\n%>\n")
          File.write(File.join(root, "app/views/posts/index.html.erb"), "<%= status_badge(@post) %>\n")
          allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(root))
          allow(described_class).to receive(:cached_context).and_return({})

          text = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]

          expect(text.lines.map(&:chomp)).to include("- `status_badge` used in: posts/index.html.erb")
        end
      end
    end

    context "when a template lives in a view path the app appends" do
      around do |example|
        Dir.mktmpdir("helper-overlay") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/views"))
          FileUtils.mkdir_p(File.join(dir, "enterprise/app/views/posts"))
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          FileUtils.mkdir_p(File.join(dir, "config"))
          File.write(File.join(dir, "config/application.rb"), "config.paths[\"app/views\"] << \"enterprise/app/views\"\n")
          File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def page_title = \"t\"\nend\n")
          File.write(File.join(dir, "Gemfile"), "gem \"devise\"\n")
          File.write(File.join(dir, "enterprise/app/views/posts/index.html.erb"), "<%= page_title %> <%= current_user %>\n")
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "reads it for view references" do
        helper = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]
        expect(helper).to include("`page_title` used in: posts/index.html.erb")
      end

      it "leaves out a class kept under app/helpers, which no view mixes in" do
        FileUtils.mkdir_p(File.join(@root, "app/helpers/wiki_pages"))
        File.write(File.join(@root, "app/helpers/wiki_pages/at_version.rb"),
                   "module WikiPages\n  class AtVersion < SimpleDelegator\n    def latest_version = 1\n  end\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]
        expect(text).to include("# Helpers (1)", "ApplicationHelper")
        expect(text).not_to include("AtVersion")
      end

      it "skips a view in it that links out of the app or loops" do
        Dir.mktmpdir("outside") do |outside|
          File.write(File.join(outside, "leak.html.erb"), "<%= page_title %>\n")
          File.symlink(File.join(outside, "leak.html.erb"), File.join(@root, "enterprise/app/views/posts/leak.html.erb"))
          File.symlink("loop.html.erb", File.join(@root, "enterprise/app/views/posts/loop.html.erb"))

          text = described_class.call(helper: "ApplicationHelper", detail: "full").content.first[:text]
          expect(text).to include("`page_title` used in: posts/index.html.erb")
          expect(text).not_to include("leak.html.erb")
          expect(text).not_to include("loop.html.erb")
        end
      end
    end

    context "with helpers defining the same number of methods" do
      around do |example|
        Dir.mktmpdir("helper-ties") do |dir|
          (1..24).each do |i|
            name = format("h%02d", i)
            methods = (1..(i.even? ? 2 : 1)).map { |m| "  def #{name}_m#{m}; end\n" }.join
            FileUtils.mkdir_p(File.join(dir, "app/helpers"))
            File.write(File.join(dir, "app/helpers/#{name}_helper.rb"), "module #{name.capitalize}Helper\n#{methods}end\n")
          end
          @root = dir
          example.run
        end
      end

      before do
        allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "lists them in path order" do
        text = described_class.call(detail: "summary").content.first[:text]
        evens = (2..24).step(2).map { |i| format("H%02dHelper", i) }
        odds = (1..23).step(2).map { |i| format("H%02dHelper", i) }
        expect(text.scan(/H\d\dHelper/).uniq).to eq(evens + odds)
      end
    end

    # An app that registers an acronym keeps JsonLdHelper in jsonld_helper.rb;
    # underscoring the name here, knowing none of the app's acronyms, looked
    # for json_ld_helper.rb.
    context "with a helper the app names through an acronym" do
      let(:tmpdir) { Dir.mktmpdir }

      before do
        FileUtils.mkdir_p(File.join(tmpdir, "app", "helpers", "activitypub"))
        File.write(File.join(tmpdir, "app", "helpers", "jsonld_helper.rb"), <<~RUBY)
          module JsonLdHelper
            def context_url; end
          end
        RUBY
        File.write(File.join(tmpdir, "app", "helpers", "activitypub", "links_helper.rb"), <<~RUBY)
          module ActivityPub::LinksHelper
            def actor_url; end
          end
        RUBY
        allow(Rails.application).to receive(:root).and_return(Pathname.new(tmpdir))
      end

      after { FileUtils.remove_entry(tmpdir) }

      it "finds it by the name the app writes" do
        text = described_class.call(helper: "JsonLdHelper").content.first[:text]
        expect(text).to include("context_url")
        expect(text).not_to include("not found")
      end

      it "finds a helper under an acronym namespace" do
        text = described_class.call(helper: "ActivityPub::LinksHelper").content.first[:text]
        expect(text).to include("actor_url")
      end
    end

    it "shows specific helper by module name" do
      result = described_class.call(helper: "ApplicationHelper")
      text = result.content.first[:text]
      expect(text).to include("ApplicationHelper")
      expect(text).to include("page_title")
      expect(text).to include("app/helpers/application_helper.rb")
    end

    # ApplicationHelper sent the reader to an ApplicationController no
    # listing answers for.
    it "points only at a controller the app has" do
      text = described_class.call(helper: "ApplicationHelper").content.first[:text]
      expect(text).not_to include("ApplicationController")
    end

    it "shows specific helper by short name" do
      result = described_class.call(helper: "PostsHelper")
      text = result.content.first[:text]
      expect(text).to include("PostsHelper")
      expect(text).to include("post_excerpt")
    end

    it "answers too-large rather than could-not-read for a helper over the cap" do
      allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(10)

      text = described_class.call(helper: "ApplicationHelper").content.first[:text]
      expect(text).to include("Helper file too large")
    end

    it "returns not-found for unknown helper" do
      result = described_class.call(helper: "NonexistentHelper")
      text = result.content.first[:text]
      expect(text).to include("not found")
      expect(text).to include("ApplicationHelper")
    end

    it "says which gem defines a helper method the app's helpers do not, booted" do
      version = Gem.loaded_specs["actionview"].version
      text = described_class.call(helper: "link_to").content.first[:text]

      expect(text).to start_with("Helper 'link_to' is not in the app: the actionview gem (#{version}) defines it, " \
                                 "in `actionview-#{version}/lib/action_view/helpers/url_helper.rb`.")
      expect(described_class.call(helper: "zzz_no_one_defines_this").content.first[:text]).to start_with("Helper 'zzz_no_one_defines_this' not found.")
    end

    it "draws routes Rails draws on first use before asking, since a route macro can define a gem's helpers" do
      skip "routes are drawn at boot before Rails 8" unless Rails.application.respond_to?(:reload_routes_unless_loaded)

      with_fake_gem({ "lib/fake_gem/helpers.rb" => "module FakeGemRouteHelpers\n  def current_fake_gem_user; end\nend\n" },
                    constants: [ :FakeGemRouteHelpers ]) do
        drawn = false
        view = Object.new.extend(FakeGemRouteHelpers)
        allow(Rails.application).to receive(:reload_routes_unless_loaded) { drawn = true }
        allow(ActionController::Base).to receive(:helpers) { drawn ? view : Object.new }

        text = described_class.call(helper: "current_fake_gem_user").content.first[:text]
        expect(text).to start_with("Helper 'current_fake_gem_user' is not in the app: the fake_gem gem (1.0) defines it, " \
                                   "in `fake_gem-1.0/lib/fake_gem/helpers.rb`.")
      end
    end

    [ NameError.new("uninitialized constant AdminConstraint"), SyntaxError.new("config/routes.rb:3: syntax error") ].each do |error|
      it "still names the gem when drawing routes raises #{error.class}" do
        skip "routes are drawn at boot before Rails 8" unless Rails.application.respond_to?(:reload_routes_unless_loaded)

        allow(Rails.application).to receive(:reload_routes_unless_loaded).and_raise(error)
        version = Gem.loaded_specs["actionview"].version

        expect(described_class.call(helper: "link_to").content.first[:text])
          .to start_with("Helper 'link_to' is not in the app: the actionview gem (#{version}) defines it")
      end
    end

    it "says not found, and that a gem may define it, static" do
      allow(RailsAiContext).to receive(:static_tier?).and_return(true)
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(Rails.root.to_s))

      expect(described_class.call(helper: "link_to").content.first[:text]).to include(
        "Helper 'link_to' not found.", "_Only the app's own files are read here; a gem may define it, which is read only with the app booted._"
      )
    end

    it "reads an invalid detail level as the default, and says so" do
      text = described_class.call(detail: "bogus").content.first[:text]

      expect(text).to start_with(described_class.call(detail: "standard").content.first[:text])
      expect(text).to include("bogus")
      expect(text).to include("not a valid `detail`")
    end

    it "shows view cross-references at detail:full for a specific helper" do
      result = described_class.call(helper: "ApplicationHelper", detail: "full")
      text = result.content.first[:text]
      expect(text).to include("ApplicationHelper")
      # Should attempt view cross-reference even if none found
      expect(text).to match(/View References|No view references/)
    end

    it "includes method parameter signatures" do
      result = described_class.call(helper: "PostsHelper")
      text = result.content.first[:text]
      expect(text).to include("- `post_excerpt(post, length: 100)`")
    end

    context "with a def inside a heredoc" do
      it "lists only the methods the helper really defines" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "app", "helpers"))
          File.write(File.join(root, "app", "helpers", "docs_helper.rb"), <<~RUBY)
            module DocsHelper
              USAGE = <<~USAGE
                def example_usage
                end
              USAGE

              def visible(name); end

              private

              def hidden; end
            end
          RUBY
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call(helper: "DocsHelper").content.first[:text]

          expect(text).to include("## Methods (1)")
          expect(text).to include("- `visible(name)`")
          expect(text).not_to include("example_usage")
        end
      end
    end

    context "with the modules a helper includes" do
      def includes_of(source)
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "app", "helpers"))
          File.write(File.join(root, "app", "helpers", "docs_helper.rb"), source)
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call(helper: "DocsHelper").content.first[:text]
          return text[/## Includes\n(.*?)(?:\n\n|\z)/m, 1].to_s.lines.map(&:chomp)
        end
      end

      it "lists no include written inside a heredoc" do
        source = "module DocsHelper\n  DOC = <<~T\n    include Fake\n  T\n  include Real\n\n  def visible; end\nend\n"

        expect(includes_of(source)).to eq([ "- Real" ])
      end

      it "lists every module one include names, as written" do
        source = "module DocsHelper\n  include A::SanitizeHelper, A::TextHelper\n\n  def visible; end\nend\n"

        expect(includes_of(source)).to eq([ "- A::SanitizeHelper", "- A::TextHelper" ])
      end

      it "lists a module named by an expression as its source text" do
        source = "module DocsHelper\n  include Rails.application.routes.url_helpers\n  include Real\n\n  def visible; end\nend\n"

        expect(includes_of(source)).to eq([ "- Rails.application.routes.url_helpers", "- Real" ])
      end
    end

    context "when helpers live only in a pack" do
      it "lists the pack helper and names its real path" do
        Dir.mktmpdir do |root|
          dir = File.join(root, "packs", "billing", "app", "helpers")
          FileUtils.mkdir_p(dir)
          File.write(File.join(dir, "invoice_helper.rb"), <<~RUBY)
            module InvoiceHelper
              def invoice_total(invoice); end
            end
          RUBY
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call(helper: "InvoiceHelper").content.first[:text]
          expect(text).to include("# InvoiceHelper")
          expect(text).to include("packs/billing/app/helpers/invoice_helper.rb")
        end
      end
    end

    # Packs and engines are searched too, so naming app/helpers/ alone told a
    # packwerk app to look somewhere the tool had not looked.
    context "when nothing anywhere holds a helper" do
      it "names every directory it searched" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "packs", "billing", "app", "helpers"))
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call.content.first[:text]
          expect(text).to include("No helper files found in app/helpers/, packs/*/app/helpers/ or engines/*/app/helpers/.")
        end
      end

      it "names a configured extra_app_paths directory among the places searched" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "custom", "app", "helpers"))
          allow(RailsAiContext.configuration).to receive(:extra_app_paths).and_return([ "custom/app" ])
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call.content.first[:text]
          expect(text).to include("No helper files found in")
          expect(text).to include("custom/app/helpers/")
        end
      end

      it "lists helper_method declarations when the app has no helpers directory" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "app", "controllers"))
          File.write(File.join(root, "app", "controllers", "application_controller.rb"),
                     "class ApplicationController < ActionController::Base\n  helper_method :current_user\n  def current_user; end\nend\n")
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))

          text = described_class.call.content.first[:text]
          expect(text).not_to include("No helpers directory found")
          expect(text).to include("## Declared in controllers with helper_method (1)")
          expect(text).to include("`current_user` (ApplicationController")

          FileUtils.mkdir_p(File.join(root, "app", "helpers"))
          expect(described_class.call.content.first[:text]).to include("`current_user` (ApplicationController")
        end
      end

      it "reads the controllers once per call, with or without a helpers directory" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "app", "controllers"))
          File.write(File.join(root, "app", "controllers", "application_controller.rb"),
                     "class ApplicationController < ActionController::Base\n  helper_method :current_user\n  def current_user; end\nend\n")
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
          expect(described_class).to receive(:controller_helper_methods).twice.and_call_original

          described_class.call
          FileUtils.mkdir_p(File.join(root, "app", "helpers"))
          expect(described_class.call.content.first[:text]).to include("`current_user` (ApplicationController")
        end
      end
    end

    context "when an engine and a pack hold the same helper path" do
      def two_root_app(root)
        engine = File.join(root, "engines", "billing", "app", "helpers")
        pack = File.join(root, "packs", "billing", "app", "helpers")
        [ engine, pack ].each { |d| FileUtils.mkdir_p(d) }
        File.write(File.join(engine, "invoice_helper.rb"), <<~RUBY)
          module InvoiceHelper
            def engine_total(invoice); end
          end
        RUBY
        File.write(File.join(pack, "invoice_helper.rb"), <<~RUBY)
          module InvoiceHelper
            def pack_total(invoice); end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
      end

      it "names the other file behind the module rather than answering as if it were alone" do
        Dir.mktmpdir do |root|
          two_root_app(root)

          text = described_class.call(helper: "InvoiceHelper").content.first[:text]

          expect(text).to include("engines/billing/app/helpers/invoice_helper.rb")
          expect(text).to include("packs/billing/app/helpers/invoice_helper.rb")
          expect(text).to include("Also defined in")
        end
      end

      it "lists the shared module name once in the not-found alternatives" do
        Dir.mktmpdir do |root|
          two_root_app(root)

          text = described_class.call(helper: "NopeHelper").content.first[:text]

          expect(text).to include("Available: InvoiceHelper\n")
        end
      end
    end

    context "when two namespaces hold the same helper file name" do
      def two_namespace_app(root)
        helpers = File.join(root, "app", "helpers")
        FileUtils.mkdir_p(File.join(helpers, "admin"))
        FileUtils.mkdir_p(File.join(helpers, "reports"))
        File.write(File.join(helpers, "admin", "dashboard_helper.rb"), <<~RUBY)
          module Admin
            module DashboardHelper
              def admin_total; end
            end
          end
        RUBY
        File.write(File.join(helpers, "reports", "dashboard_helper.rb"), <<~RUBY)
          module Reports
            module DashboardHelper
              def reports_total; end
            end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
      end

      it "does not claim the other namespace defines the module in the heading" do
        Dir.mktmpdir do |root|
          two_namespace_app(root)

          text = described_class.call(helper: "DashboardHelper").content.first[:text]

          expect(text).to include("# Admin::DashboardHelper")
          expect(text).not_to include("Also defined in")
        end
      end

      it "names the other module and its path instead of dropping it" do
        Dir.mktmpdir do |root|
          two_namespace_app(root)

          text = described_class.call(helper: "DashboardHelper").content.first[:text]

          expect(text).to include("Same file name, different module")
          expect(text).to include("Reports::DashboardHelper")
          expect(text).to include("app/helpers/reports/dashboard_helper.rb")
        end
      end
    end

    # A plugin can nest its tree under its own namespace:
    # plugins/forum-ai/app/helpers/forum_ai/ai_bot/shared_ai_conversations_helper.rb
    # declares the namespace its path carries; one written under a bare path
    # still answers to the constant the file declares.
    context "when a plugin's helper declares a namespace its path does not carry" do
      def plugin_app(root)
        plugin = File.join(root, "plugins", "forum-chat-integration")
        FileUtils.mkdir_p(File.join(plugin, "app", "helpers"))
        File.write(File.join(plugin, "plugin.rb"), "# name: forum-chat-integration\n")
        File.write(File.join(plugin, "app", "helpers", "channel_helper.rb"), <<~RUBY)
          module ForumChatIntegration
            module ChannelHelper
              def self.process_command; end

              def channel_name; end
            end
          end
        RUBY
        # `helper :all` reads only *_helper.rb, so this module of class methods reaches no view.
        File.write(File.join(plugin, "app", "helpers", "helper.rb"), "module ForumChatIntegration\n  module Helper\n    def self.status; end\n  end\nend\n")
        FileUtils.mkdir_p(File.join(root, "app", "helpers"))
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
      end

      it "lists it and answers it under the constant the file declares" do
        Dir.mktmpdir do |root|
          plugin_app(root)

          listing = described_class.call.content.first[:text]
          expect(listing).to include("ForumChatIntegration::ChannelHelper")
          expect(listing).not_to include("ForumChatIntegration::Helper ")

          text = described_class.call(helper: "ForumChatIntegration::ChannelHelper").content.first[:text]
          expect(text).to include("# ForumChatIntegration::ChannelHelper")
          expect(text).to include("channel_name")
        end
      end
    end

    context "when an API-only app has no app/helpers directory" do
      it "answers not applicable instead of not found" do
        Dir.mktmpdir do |root|
          allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(root))
          allow(described_class).to receive(:cached_context).and_return(api: { api_only: true })

          text = described_class.call.content.first[:text]
          expect(text).to include("Not applicable")
          expect(text).to include("API-only")
        end
      end
    end

    context "with view helpers a controller declares with helper_method" do
      around do |example|
        Dir.mktmpdir("helper-method") do |dir|
          @root = dir
          FileUtils.mkdir_p(File.join(dir, "app/helpers"))
          FileUtils.mkdir_p(File.join(dir, "app/controllers/concerns"))
          File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\nend\n")
          File.write(File.join(dir, "app/controllers/application_controller.rb"), <<~RUBY)
            class ApplicationController < ActionController::Base
              helper_method :current_user, :authenticated?
              private
              def current_user; end
              def authenticated? = current_user.present?
            end
          RUBY
          File.write(File.join(dir, "app/controllers/concerns/authentication.rb"), <<~RUBY)
            module Authentication
              extend ActiveSupport::Concern
              included do
                helper_method def signed_in_as = Current.user
              end
            end
          RUBY
          File.write(File.join(dir, "app/controllers/posts_controller.rb"), "class PostsController < ApplicationController\nend\n")
          example.run
        end
      end

      before do
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
        allow(described_class).to receive(:cached_context).and_return({})
      end

      it "lists each one with the controller or concern that declares it" do
        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("## Declared in controllers with helper_method (3)")
        expect(text).to include("- `current_user` (ApplicationController, `app/controllers/application_controller.rb`)")
        expect(text).to include("- `authenticated?` (ApplicationController, `app/controllers/application_controller.rb`)")
        expect(text).to include("- `signed_in_as` (Authentication, `app/controllers/concerns/authentication.rb`)")
      end

      it "reads past a controller it cannot parse or decode" do
        File.write(File.join(@root, "app/controllers/broken_controller.rb"), "class BrokenController\n  helper_method :x,\n")
        File.binwrite(File.join(@root, "app/controllers/odd_controller.rb"), "class OddController\n  # \xFF\n  helper_method :odd\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `current_user` (ApplicationController")
        expect(text).to include("- `odd` (OddController")
      end

      it "names a helper_method def by the method it defines, a setter included" do
        File.write(File.join(@root, "app/controllers/widgets_controller.rb"), <<~RUBY)
          class WidgetsController < ApplicationController
            helper_method def current_widget=(widget)
              @widget = widget
            end
          end
        RUBY

        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("- `current_widget=` (WidgetsController")
      end

      it "parses a controller declaring helpers once" do
        source = "class WidgetsController < ApplicationController\n  helper_method def current_widget = nil\nend\n"
        File.write(File.join(@root, "app/controllers/widgets_controller.rb"), source)
        allow(Prism).to receive(:parse).and_call_original

        described_class.call(detail: "full")

        expect(Prism).to have_received(:parse).with(source, version: RailsAiContext::AstCache::NEWEST_GRAMMAR).once
      end

      it "counts them in the summary" do
        text = described_class.call(detail: "summary").content.first[:text]

        expect(text).to include("- **helper_method in controllers** - 3 methods")
      end

      it "lists the ones a module outside app/controllers declares when a controller includes it" do
        FileUtils.mkdir_p(File.join(@root, "lib/shop/core/controller_helpers"))
        File.write(File.join(@root, "lib/shop/core/controller_helpers/order.rb"), <<~RUBY)
          module Shop
            module Core
              module ControllerHelpers
                module Order
                  def self.included(base)
                    base.class_eval { helper_method :current_order }
                  end
                end
              end
            end
          end
        RUBY
        File.write(File.join(@root, "lib/shop/authentication_helpers.rb"), <<~RUBY)
          module Shop::AuthenticationHelpers
            def self.included(receiver)
              receiver.helper_method :shop_current_user
            end
          end
        RUBY
        File.write(File.join(@root, "lib/unused_helpers.rb"), "module UnusedHelpers\n  helper_method :never\nend\n")
        File.write(File.join(@root, "app/controllers/base_controller.rb"), <<~RUBY)
          class BaseController < ApplicationController
            include Shop::Core::ControllerHelpers::Order
            include Shop::AuthenticationHelpers
          end
        RUBY

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `current_order` (Shop::Core::ControllerHelpers::Order, `lib/shop/core/controller_helpers/order.rb`)")
        expect(text).to include("- `shop_current_user` (Shop::AuthenticationHelpers, `lib/shop/authentication_helpers.rb`)")
        expect(text).not_to include("never")
      end

      it "lists the ones a lib module declares however the controller writes the include" do
        FileUtils.mkdir_p(File.join(@root, "lib"))
        %w[paren_mod second_mod multi_line_mod send_mod lead_mod].each do |name|
          File.write(File.join(@root, "lib/#{name}.rb"), "module #{name.camelize}\n  def self.included(base)\n    base.helper_method :#{name}_helper\n  end\nend\n")
        end
        File.write(File.join(@root, "app/controllers/paren_controller.rb"), "class ParenController < ApplicationController\n  include(ParenMod)\nend\n")
        File.write(File.join(@root, "app/controllers/second_controller.rb"), "class SecondController < ApplicationController\n  include Comparable, SecondMod\nend\n")
        File.write(File.join(@root, "app/controllers/multi_line_controller.rb"), "class MultiLineController < ApplicationController\n  include Comparable,\n          MultiLineMod\nend\n")
        File.write(File.join(@root, "app/controllers/send_controller.rb"), "class SendController < ApplicationController\n  send(:include, SendMod)\nend\n")
        File.write(File.join(@root, "app/controllers/lead_controller.rb"), "class LeadController < ApplicationController\n  include ::LeadMod\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `paren_mod_helper` (ParenMod, `lib/paren_mod.rb`)")
        expect(text).to include("- `second_mod_helper` (SecondMod, `lib/second_mod.rb`)")
        expect(text).to include("- `multi_line_mod_helper` (MultiLineMod, `lib/multi_line_mod.rb`)")
        expect(text).to include("- `send_mod_helper` (SendMod, `lib/send_mod.rb`)")
        expect(text).to include("- `lead_mod_helper` (LeadMod, `lib/lead_mod.rb`)")
      end

      it "lists the ones a lib module declares when its path splits an acronym the app registers" do
        FileUtils.mkdir_p([ File.join(@root, "lib"), File.join(@root, "config/initializers") ])
        File.write(File.join(@root, "config/initializers/inflections.rb"), "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym 'JsonLd' }\n")
        File.write(File.join(@root, "lib/json_ld_helpers.rb"), "module JsonLdHelpers\n  def self.included(base)\n    base.helper_method :json_ld_tag\n  end\nend\n")
        File.write(File.join(@root, "app/controllers/feed_controller.rb"), "class FeedController < ApplicationController\n  include JsonLdHelpers\nend\n")

        text = RailsAiContext::RunCache.around_app(RailsAiContext::StaticApp.new(@root)) do
          described_class.call(detail: "standard").content.first[:text]
        end

        expect(text).to include("- `json_ld_tag` (JsonLdHelpers, `lib/json_ld_helpers.rb`)")
      end

      it "lists the ones a lib module declares when only an inflector override spells its file" do
        FileUtils.mkdir_p(File.join(@root, "lib"))
        File.write(File.join(@root, "lib/html_parser.rb"), "module HTMLParser\n  def self.included(base)\n    base.helper_method :parse_tag\n  end\nend\n")
        File.write(File.join(@root, "app/controllers/page_controller.rb"), "class PageController < ApplicationController\n  include HTMLParser\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `parse_tag` (HTMLParser, `lib/html_parser.rb`)")
      end

      it "reads a controller's include from its compact namespace alone" do
        FileUtils.mkdir_p(File.join(@root, "lib/admin"))
        File.write(File.join(@root, "lib/admin/tags.rb"), "module Admin::Tags\n  def self.included(base)\n    base.helper_method :admin_tag\n  end\nend\n")
        File.write(File.join(@root, "lib/tags.rb"), "module Tags\n  def self.included(base)\n    base.helper_method :plain_tag\n  end\nend\n")
        FileUtils.mkdir_p(File.join(@root, "app/controllers/admin"))
        File.write(File.join(@root, "app/controllers/admin/feed_controller.rb"), "class Admin::FeedController < ApplicationController\n  include Tags\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `plain_tag` (Tags, `lib/tags.rb`)")
        expect(text).not_to include("admin_tag")
      end

      it "reads a controller's include from the module it is written in before the top level" do
        FileUtils.mkdir_p(File.join(@root, "lib/admin"))
        File.write(File.join(@root, "lib/admin/tags.rb"), "module Admin::Tags\n  def self.included(base)\n    base.helper_method :admin_tag\n  end\nend\n")
        File.write(File.join(@root, "lib/tags.rb"), "module Tags\n  def self.included(base)\n    base.helper_method :plain_tag\n  end\nend\n")
        FileUtils.mkdir_p(File.join(@root, "app/controllers/admin"))
        File.write(File.join(@root, "app/controllers/admin/feed_controller.rb"), "module Admin\n  class FeedController < ApplicationController\n    include Tags\n  end\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `admin_tag` (Admin::Tags, `lib/admin/tags.rb`)")
        expect(text).not_to include("plain_tag")
      end

      it "parses a lib module kept in its outer constant's file once" do
        FileUtils.mkdir_p(File.join(@root, "lib"))
        source = "module OuterKit\n  module Helpers\n    extend ActiveSupport::Concern\n    included do\n      helper_method :kit_title\n    end\n  end\nend\n"
        File.write(File.join(@root, "lib/outer_kit.rb"), source)
        File.write(File.join(@root, "app/controllers/kit_controller.rb"), "class KitController < ApplicationController\n  include OuterKit::Helpers\nend\n")
        allow(Prism).to receive(:parse).and_call_original

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `kit_title` (OuterKit::Helpers, `lib/outer_kit.rb`)")
        expect(Prism).to have_received(:parse).with(source, version: RailsAiContext::AstCache::NEWEST_GRAMMAR).once
      end

      it "lists the ones a module kept in its outer constant's lib file declares" do
        FileUtils.mkdir_p(File.join(@root, "lib"))
        File.write(File.join(@root, "lib/canonical.rb"), <<~RUBY)
          module Canonical
            helper_method :outside_the_module

            module ControllerExtensions
              def self.included(base)
                base.helper_method :default_canonical
              end
            end
          end
        RUBY
        File.write(File.join(@root, "app/controllers/base_controller.rb"), <<~RUBY)
          class BaseController < ApplicationController
            include Canonical::ControllerExtensions
          end
        RUBY

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `default_canonical` (Canonical::ControllerExtensions, `lib/canonical.rb`)")
        expect(text).not_to include("outside_the_module")
      end

      it "lists the ones a Module.new module kept in its outer constant's lib file declares" do
        FileUtils.mkdir_p(File.join(@root, "lib"))
        File.write(File.join(@root, "lib/shop.rb"), <<~RUBY)
          module Shop
            helper_method :outside_the_module
          end

          Shop::Auth = Module.new do
            def self.included(base)
              base.helper_method :current_buyer
            end
          end
        RUBY
        File.write(File.join(@root, "app/controllers/base_controller.rb"), "class BaseController < ApplicationController\n  include Shop::Auth\nend\n")

        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- `current_buyer` (Shop::Auth, `lib/shop.rb`)")
        expect(text).not_to include("outside_the_module")
      end
    end

    # module_function leaves a private instance copy, which a view calls like any helper.
    it "lists a module_function helper with the others" do
      Dir.mktmpdir("helper-mf") do |dir|
        FileUtils.mkdir_p(File.join(dir, "app/helpers"))
        File.write(File.join(dir, "app/helpers/database_helper.rb"), <<~RUBY)
          module DatabaseHelper
            def replica_enabled?
              true
            end
            module_function :replica_enabled?

            def with_primary(&block); end

            private

            def internal; end
          end
        RUBY
        allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(dir))
        allow(described_class).to receive(:cached_context).and_return({})

        listing = described_class.call(detail: "standard").content.first[:text]
        shown = described_class.call(helper: "DatabaseHelper").content.first[:text]

        expect(listing).to include("- `replica_enabled?`\n- `with_primary(&block)`")
        expect(listing).not_to include("internal")
        expect(shown).to include("## Methods (2)")
      end
    end
  end

  describe "helper_method names the running app holds beyond the source" do
    around do |example|
      Dir.mktmpdir do |dir|
        @root = dir
        FileUtils.mkdir_p(File.join(dir, "app/helpers"))
        FileUtils.mkdir_p(File.join(dir, "app/controllers"))
        File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper\n  def page_title = \"t\"\nend\n")
        File.write(File.join(dir, "app/controllers/application_controller.rb"),
                   "class ApplicationController < ActionController::Base\n  helper_method :current_user\n  def current_user; end\nend\n")
        example.run
      end
    end

    before do
      allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(@root))
      allow(described_class).to receive(:built_context).and_return(
        controllers: { controllers: { "PostsController" => { actions: [], runtime_helper_methods: [
          { name: "current_user", reflection_only: true, label: "app/controllers/application_controller.rb:3" },
          { name: "posts_scope", reflection_only: true, label: "config/initializers/posts.rb:2" }
        ] } } }
      )
    end

    it "lists them booted, each tagged, and says only gem helper modules go unlisted" do
      with_fake_gem do |gem_dir|
        base = Class.new(ActionController::Base) { helper_method :current_user }
        base.class_eval("helper_method :can?\ndef can?(*); end", File.join(gem_dir, "lib/ability.rb"), 4)
        stub_const("ApplicationController", base)
        allow(described_class).to receive(:booted_app?).and_return(true)

        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("## Declared in controllers with helper_method (3)\n" \
                                "- `current_user` (ApplicationController, `app/controllers/application_controller.rb`)\n" \
                                "- `can?` (ApplicationController, `fake_gem-1.0/lib/ability.rb:5`) _(added by fake_gem)_\n" \
                                "- `posts_scope` (PostsController, `config/initializers/posts.rb:2`) " \
                                "_(reflection only: no line the source reader parses declares it)_")
        expect(text).to include("_Helper modules that gems or on_load hooks add are not listed here; " \
                                "the helper_method names they declare are, read from the running app._")
      end
    end

    it "reads ApplicationController's from the running class and builds no context when none is held" do
      with_fake_gem do |gem_dir|
        base = Class.new(ActionController::Base) { helper_method :current_user }
        base.class_eval("helper_method :can?\ndef can?(*); end", File.join(gem_dir, "lib/ability.rb"), 4)
        stub_const("ApplicationController", base)
        allow(described_class).to receive(:booted_app?).and_return(true)
        allow(described_class).to receive(:built_context).and_call_original
        expect(described_class).not_to receive(:cached_context)
        expect(RailsAiContext).not_to receive(:introspect)

        text = described_class.call(detail: "full").content.first[:text]

        expect(text).to include("## Declared in controllers with helper_method (2)\n" \
                                "- `current_user` (ApplicationController, `app/controllers/application_controller.rb`)\n" \
                                "- `can?` (ApplicationController, `fake_gem-1.0/lib/ability.rb:5`) _(added by fake_gem)_\n")
      end
    end

    it "keeps the static answer and its note" do
      text = described_class.call(detail: "full").content.first[:text]

      expect(text).to include("## Declared in controllers with helper_method (1)")
      expect(text).not_to include("posts_scope", "can?")
      expect(text).to include("_Helpers that gems or on_load hooks add are not listed here._")
    end
  end
end
