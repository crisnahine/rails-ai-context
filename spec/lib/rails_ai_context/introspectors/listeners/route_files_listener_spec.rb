# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::RouteFilesListener do
  it "reads a list the app assigns, in order, mapped or not" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"] = %w(
        config/routes/api.rb
        config/routes.rb
        config/routes/admin.rb
      ).map { |relative_path| Rails.root.join(relative_path) }
    RUBY

    expect(results).to eq([ { op: :set, paths: %w[config/routes/api.rb config/routes.rb config/routes/admin.rb] } ])
  end

  it "reads a literal list mapped through Rails.root.join of each name, and nothing else a block computes" do
    results = parse_and_dispatch(<<~'RUBY')
      config.paths["config/routes.rb"].concat(%w(api admin).map { |n| Rails.root.join("config/routes/#{n}.rb") })
      config.paths["config/routes.rb"].concat(%w(a.rb).map { |n| Rails.root.join("config", "routes", n).to_s })
      config.paths["config/routes.rb"].concat(%w(b.rb).map { Rails.root.join("config/routes", _1) })
      config.paths["config/routes.rb"].concat(%w(api).map { |n| n.upcase })
      config.paths["config/routes.rb"].concat(%w(api).map { |n| Rails.root.join(base, n) })
      config.paths["config/routes.rb"].concat(%w(api).map { |n| Rails.root.join("config/routes/#{n}/#{version}.rb") })
    RUBY

    expect(results).to eq([
      { op: :append, paths: %w[config/routes/api.rb config/routes/admin.rb] },
      { op: :append, paths: [ "config/routes/a.rb" ] },
      { op: :append, paths: [ "config/routes/b.rb" ] },
      { op: :append, computed: true },
      { op: :append, computed: true },
      { op: :append, computed: true }
    ])
  end

  it "reads every pattern of a glob given a list" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"].concat(Dir.glob([Rails.root.join("config/routes/a/*.rb"), Rails.root.join("config/routes/b/*.rb")]))
    RUBY

    expect(results).to eq([ { op: :append, globs: %w[config/routes/a/*.rb config/routes/b/*.rb] } ])
  end

  it "reads an addition, a literal glob and a Rails.root.join" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"] << "config/routes/extra.rb"
      config.paths["config/routes.rb"].concat(Dir[Rails.root.join("config/routes/*.rb")])
      config.paths["config/routes.rb"].unshift(Rails.root.join("config", "routes", "first.rb"))
    RUBY

    expect(results).to eq([
      { op: :append, paths: [ "config/routes/extra.rb" ] },
      { op: :append, globs: [ "config/routes/*.rb" ] },
      { op: :prepend, paths: [ "config/routes/first.rb" ] }
    ])
  end

  it "reads a glob sorted or mapped to strings as the glob it lists" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"].concat(Dir[Rails.root.join("config/routes/*.rb")].sort)
      config.paths["config/routes.rb"].concat(Dir[Rails.root.join("config/routes/api/*.rb")].map(&:to_s))
    RUBY

    expect(results).to eq([
      { op: :append, globs: [ "config/routes/*.rb" ] },
      { op: :append, globs: [ "config/routes/api/*.rb" ] }
    ])
  end

  it "reads a path and a glob built on config.root" do
    results = parse_and_dispatch(<<~'RUBY')
      config.paths["config/routes.rb"] << "#{config.root}/config/routes/admin.rb"
      config.paths["config/routes.rb"].concat(Dir["#{config.root}/config/routes/*.rb"])
    RUBY

    expect(results).to eq([
      { op: :append, paths: [ "config/routes/admin.rb" ] },
      { op: :append, globs: [ "config/routes/*.rb" ] }
    ])
  end

  it "reads a glob through the top-level ::Dir as through Dir" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"].concat(::Dir[Rails.root.join("config/routes/*.rb")])
      config.paths["config/routes.rb"].concat(::Dir.glob(Rails.root.join("config/routes/admin/*.rb")))
    RUBY

    expect(results).to eq([
      { op: :append, globs: [ "config/routes/*.rb" ] },
      { op: :append, globs: [ "config/routes/admin/*.rb" ] }
    ])
  end

  it "says when the list is computed rather than guessing" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"].concat(route_files_for(tenant))
    RUBY

    expect(results).to eq([ { op: :append, computed: true } ])
  end

  it "leaves every other path setting alone" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["app/views"] << "themes/views"
      config.paths.add "lib/base", eager_load: true
    RUBY

    expect(results).to be_empty
  end

  it "keeps the order of several files given to one unshift" do
    results = parse_and_dispatch(<<~RUBY)
      config.paths["config/routes.rb"].unshift("config/routes/a.rb", "config/routes/b.rb")
    RUBY

    expect(results).to eq([
      { op: :prepend, paths: [ "config/routes/b.rb" ] },
      { op: :prepend, paths: [ "config/routes/a.rb" ] }
    ])
  end
end
