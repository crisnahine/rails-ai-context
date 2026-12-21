# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::GemfileDslListener do
  it "detects gem with name only" do
    results = parse_and_dispatch('gem "rails"')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.size).to eq(1)
    expect(gems.first).to include(name: "rails", version: nil)
  end

  it "detects gem with version" do
    results = parse_and_dispatch('gem "rails", "~> 7.1"')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.first).to include(name: "rails", version: "~> 7.1")
  end

  it "detects gem with path option" do
    results = parse_and_dispatch('gem "my_engine", path: "../engines/my_engine"')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.first[:options]).to include(path: "../engines/my_engine")
  end

  it "detects gem with git and branch options" do
    results = parse_and_dispatch('gem "devise", git: "https://github.com/heartcombo/devise", branch: "main"')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.first[:options]).to include(git: "https://github.com/heartcombo/devise", branch: "main")
  end

  it "detects gem with require: false" do
    results = parse_and_dispatch('gem "bootsnap", require: false')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.first[:options]).to include(require: false)
  end

  it "detects group block and tags gems within" do
    results = parse_and_dispatch(<<~RUBY)
      group :development, :test do
        gem "rspec-rails"
        gem "factory_bot_rails"
      end
    RUBY

    gems = results.select { |r| r[:type] == :gem }
    expect(gems.size).to eq(2)
    gems.each do |g|
      expect(g[:groups]).to contain_exactly(:development, :test)
    end
  end

  it "does not leak group context after block ends" do
    results = parse_and_dispatch(<<~RUBY)
      group :test do
        gem "rspec"
      end
      gem "rails"
    RUBY

    gems = results.select { |r| r[:type] == :gem }
    rspec = gems.find { |g| g[:name] == "rspec" }
    rails = gems.find { |g| g[:name] == "rails" }

    expect(rspec[:groups]).to eq([ :test ])
    expect(rails[:groups]).to eq([])
  end

  it "detects gem with inline group option" do
    results = parse_and_dispatch('gem "web-console", group: :development')
    gems = results.select { |r| r[:type] == :gem }
    expect(gems.first[:groups]).to eq([ :development ])
  end

  # Expected groups are Bundler::Dsl.evaluate(...).dependencies on the same Gemfile.
  it "reads groups the way Bundler does: groups: before group:, both added to the block's groups" do
    results = parse_and_dispatch(<<~RUBY)
      gem "rspec-rails", groups: [:development, :test]
      group :development do
        gem "web-console", group: :test
      end
      gem "both", groups: [:a], group: :b
    RUBY

    gems = results.select { |r| r[:type] == :gem }.to_h { |g| [ g[:name], g ] }
    expect(gems["rspec-rails"][:groups]).to eq([ :development, :test ])
    expect(gems["web-console"][:groups]).to eq([ :development, :test ])
    expect(gems["both"][:groups]).to eq([ :a ])
    expect(gems.values.map { |g| g[:options].keys }.flatten).not_to include(:group, :groups)
  end

  it "gives each gem in a path or git block that block's source, unless the gem names its own" do
    results = parse_and_dispatch(<<~RUBY)
      path "engines" do
        gem "admin"
        gem "billing", git: "https://example.test/billing.git"
      end
      git "https://example.test/kit.git" do
        gem "kit_a"
      end
      gem "rails"
    RUBY

    options = results.select { |r| r[:type] == :gem }.to_h { |r| [ r[:name], r[:options] ] }
    expect(options).to eq(
      "admin" => { path: "engines" },
      "billing" => { git: "https://example.test/billing.git" },
      "kit_a" => { git: "https://example.test/kit.git" },
      "rails" => {}
    )
  end

  # Bundler::Dsl#github opens a git source block, and every git source names one on a gem.
  it "gives each gem in a github block that source, and lets a gem's own git source name win over it" do
    results = parse_and_dispatch(<<~RUBY)
      git_source(:forge) { |repo| "https://forge.example.test/\#{repo}.git" }
      github "acme/kit" do
        gem "kit_a"
        gem "kit_b", gitlab: "acme/kit_b"
        gem "kit_c", forge: "acme/kit_c"
      end
    RUBY

    options = results.select { |r| r[:type] == :gem }.to_h { |r| [ r[:name], r[:options] ] }
    expect(options).to eq(
      "kit_a" => { github: "acme/kit" },
      "kit_b" => { gitlab: "acme/kit_b" },
      "kit_c" => { forge: "acme/kit_c" }
    )
    expect(results.find { |r| r[:type] == :git_source }).to include(name: "forge")
  end

  it "records only the entries the Gemfile readers use: no source or group records" do
    results = parse_and_dispatch(<<~RUBY)
      source "https://rubygems.org"
      group :test do
        gem "rspec"
      end
    RUBY

    expect(results.map { |r| r[:type] }).to eq([ :gem ])
  end

  it "includes line locations" do
    results = parse_and_dispatch(<<~RUBY)
      source "https://rubygems.org"
      gem "rails"
      ruby "3.3.6"
    RUBY

    expect(results.map { |r| r[:location] }).to eq([ 2, 3 ])
  end

  it "records the ruby call with its engine, and the calls that add gems the file does not name" do
    results = parse_and_dispatch(<<~RUBY)
      ruby "3.1.4", engine: "jruby", engine_version: "9.4.8.0"
      gemspec
      %w[rails pg].each { |name| gem name }
      eval_gemfile ENV.fetch("EXTRA")
    RUBY

    expect(results.find { |r| r[:type] == :ruby }).to include(version: "3.1.4", engine: "jruby", engine_version: "9.4.8.0")
    expect(results.select { |r| r[:type] == :unknown_gems }.map { |r| r[:call] }).to eq(%i[gemspec gem eval_gemfile])
  end

  it "reads an eval_gemfile path File.expand_path anchors at __dir__, written with ::File too" do
    results = parse_and_dispatch(<<~RUBY)
      eval_gemfile File.expand_path("a.rb", __dir__)
      eval_gemfile ::File.expand_path("b.rb", __dir__)
      eval_gemfile File.expand_path("c.rb", other.__dir__)
    RUBY

    expect(results.map { |r| r[:path] || r[:type] }).to eq([ "a.rb", "b.rb", :unknown_gems ])
  end

  it "extracts version, require: false, and array group from a complex gem line" do
    results = parse_and_dispatch('gem "rails", "~> 7.1", require: false, group: [:dev, :test]')
    gems = results.select { |r| r[:type] == :gem }

    expect(gems.size).to eq(1)
    gem = gems.first
    expect(gem[:name]).to eq("rails")
    expect(gem[:version]).to eq("~> 7.1")
    expect(gem[:options]).to include(require: false)
    expect(gem[:groups]).to contain_exactly(:dev, :test)
  end
end
