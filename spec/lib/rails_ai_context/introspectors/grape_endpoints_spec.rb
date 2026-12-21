# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Introspectors::GrapeEndpoints do
  around do |example|
    Dir.mktmpdir("grape") do |dir|
      @root = File.realpath(dir)
      example.run
    end
  end

  def write(relative, body)
    path = File.join(@root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, body)
  end

  def endpoints(mounts)
    described_class.call(@root, mounts).transform_values { |list| list.map { |e| described_class.line(e) } }
  end

  it "reads the endpoints of a Grape API mounted in the routes, under its prefix, version and namespaces" do
    write("app/api/v1/users.rb", <<~RUBY)
      module V1
        class Users < Grape::API
          version "v1", using: :path
          format :json

          resource :users do
            params { requires :id, type: Integer }
            get(":id") { { id: params[:id] } }
            post { { ok: true } }
          end
        end
      end
    RUBY

    expect(endpoints([ { engine: "V1::Users", path: "/api" } ])).to eq(
      "V1::Users" => [ "`GET` `/api/v1/users/:id` - params: id (Integer, required)", "`POST` `/api/v1/users`" ]
    )
  end

  it "follows a Grape mount, a prefix, route_param and a base class of the app's own" do
    write("app/api/base.rb", "class Base < Grape::API::Instance\nend\n")
    write("app/api/root.rb", <<~RUBY)
      class Root < Grape::API
        prefix :api
        version "v2", using: :header, vendor: "acme"
        mount Posts
        mount Root
      end
    RUBY
    write("app/api/posts.rb", <<~RUBY)
      class Posts < Base
        namespace :posts do
          route_param :id, type: Integer do
            params do
              optional :full, type: Boolean
            end
            get { Http.get("x") }
          end
        end
      end
    RUBY

    expect(endpoints([ { engine: "Root", path: "/" } ])).to eq(
      "Root" => [ "`GET` `/api/posts/:id` - params: id (Integer, required), full (Boolean)" ]
    )
  end

  it "mounts the top-level API a name written from the root names, however near a namespaced one is" do
    write("app/api/users.rb", "class Users < ::Grape::API\n  get(:top) { {} }\nend\n")
    write("app/api/v1/users.rb", "module V1\n  class Users < Grape::API\n    get(:inner) { {} }\n  end\nend\n")
    write("app/api/v1/root.rb", "module V1\n  class Root < Grape::API\n    mount ::Users\n  end\nend\n")

    expect(endpoints([ { engine: "V1::Root", path: "/" } ])).to eq("V1::Root" => [ "`GET` `/top`" ])
  end

  # Prism reads past a missing `end`, so a half-written API still answers the
  # endpoint it declares, and a binary-encoded file is read without raising.
  it "answers nothing for a mount that is not a Grape API, an empty file and no api dir, and reads what parses of a broken file" do
    expect(described_class.call(@root, [ { engine: "Sidekiq::Web", path: "/sidekiq" } ])).to eq({})

    write("app/api/empty.rb", "")
    write("app/api/broken.rb", "class Broken < Grape::API\n  get do\n")
    write("lib/api/latin.rb", "# encoding: binary\nclass Latin < Grape::API\n  get(\"\xE9\") { }\nend\n".b)

    expect(described_class.call(@root, [ { engine: "Sidekiq::Web", path: "/sidekiq" }, { engine: nil, path: nil } ])).to eq({})
    found = endpoints([ { engine: "Broken", path: "/b" }, { engine: "Latin", path: nil } ])
    expect(found.keys).to eq(%w[Broken Latin])
    expect(found["Broken"]).to eq([ "`GET` `/b`" ])
    expect(found["Latin"]).to contain_exactly(a_string_starting_with("`GET` `/"))
  end
end
