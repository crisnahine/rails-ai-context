# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::GrapeApiListener do
  def records(source)
    RailsAiContext::Introspectors::SourceIntrospector.walk_source(source, { grape: described_class })[:grape]
  end

  it "names a class whose compact path starts at the module around it" do
    expect(records("module V1\n  class V1::Users < Grape::API\n  end\nend\n")).to eq([ { kind: :class, owner: "V1::Users", superclass: "Grape::API" } ])
  end

  # Ruby: `V1 = Module.new` inside module V1 declares V1::V1, so `class V1::Users` is V1::V1::Users.
  it "reads a compact path's first segment against a constant written above it" do
    expect(records("module V1\n  V1 = Module.new\n  class V1::Users < Grape::API\n  end\nend\n")).to eq([ { kind: :class, owner: "V1::V1::Users", superclass: "Grape::API" } ])
    # `V1 ||=` inside module V1 finds ::V1 already defined and assigns nothing.
    expect(records("module V1\n  V1 ||= Module.new\n  class V1::Users < Grape::API\n  end\nend\n")).to eq([ { kind: :class, owner: "V1::Users", superclass: "Grape::API" } ])
    expect(records("module V1\n  V1, V2 = Module.new, Module.new\n  class V1::Users < Grape::API\n  end\nend\n")).to eq([ { kind: :class, owner: "V1::V1::Users", superclass: "Grape::API" } ])
  end

  it "records endpoints with their namespaces and params, and skips calls inside an endpoint body" do
    found = records(<<~RUBY)
      module V1
        class Users < Grape::API
          version "v1", using: :path
          mount Admin => "/admin"
          resource :users do
            params do
              requires :id, type: Integer
              optional :tags, type: Array do
                requires :name
              end
            end
            get(":id") { get "/elsewhere" }
          end
        end
      end
    RUBY

    expect(found).to contain_exactly(
      { kind: :class, owner: "V1::Users", superclass: "Grape::API" },
      { kind: :version, owner: "V1::Users", value: "v1", using: "path" },
      { kind: :mount, owner: "V1::Users", target: "Admin", path: "/admin", namespace: [] },
      { kind: :endpoint, owner: "V1::Users", verb: "GET", path: ":id", namespace: [ "users" ],
        params: [ { name: "id", type: "Integer", required: true }, { name: "tags", type: "Array", required: false } ] }
    )
  end

  it "gives a route_param's param and a params block before a namespace to every endpoint inside it, and to none after" do
    found = records(<<~RUBY).select { |r| r[:kind] == :endpoint }.map { |r| [ r[:path], r[:params].map { |p| p[:name] } ] }
      class Users < Grape::API
        route_param :user_id, type: Integer do
          get(:posts) {}
          get(:comments) {}
        end
        params { requires :token }
        resource :admin do
          params { optional :page }
          get(:list) {}
          get(:stats) {}
        end
        get(:health) {}
      end
    RUBY

    expect(found).to eq([
      [ "posts", [ "user_id" ] ], [ "comments", [ "user_id" ] ],
      [ "list", [ "token", "page" ] ], [ "stats", [ "token" ] ], [ "health", [] ]
    ])
  end

  it "reads group inside a params block as requires, and group outside one as a namespace" do
    found = records(<<~RUBY).select { |r| r[:kind] == :endpoint }.map { |r| [ r[:path], r[:namespace], r[:params] ] }
      class Users < Grape::API
        params do
          requires :id, type: Integer
          group :address, type: Hash do
            requires :street
          end
        end
        get(":id") {}
        group :admin do
          get(:stats) {}
        end
      end
    RUBY

    expect(found).to eq([
      [ ":id", [], [ { name: "id", type: "Integer", required: true }, { name: "address", type: "Hash", required: true } ] ],
      [ "stats", [ "admin" ], [] ]
    ])
  end

  it "reads group nested deeper in a params block as a param, not a namespace" do
    found = records(<<~RUBY).select { |r| r[:kind] == :endpoint }.map { |r| [ r[:namespace], r[:params].map { |p| p[:name] } ] }
      class Users < Grape::API
        params do
          requires :id, type: Integer
          requires :user, type: Hash do
            group :address, type: Hash do
              requires :street
            end
          end
          given :id do
            group :extra, type: Hash do
              optional :note
            end
          end
        end
        get(":id") {}
      end
    RUBY

    expect(found).to eq([ [ [], %w[id user] ] ])
  end

  it "records nothing outside a class" do
    expect(records("get '/x'\nnamespace(:a) { post }\n")).to eq([])
  end
end
