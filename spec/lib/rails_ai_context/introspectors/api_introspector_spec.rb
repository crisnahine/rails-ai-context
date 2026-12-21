# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::ApiIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "returns api_only as false for standard app" do
      expect(result[:api_only]).to be false
    end

    it "returns serializers as a hash" do
      expect(result[:serializers]).to be_a(Hash)
    end

    it "returns api versioning array" do
      expect(result[:api_versioning]).to be_an(Array)
    end

    it "returns rate limiting as empty hash when no rate limiting" do
      expect(result[:rate_limiting]).to eq({})
    end

    it "detects v1 API versioning from directory structure" do
      expect(result[:api_versioning]).to include("v1")
    end

    it "returns nil for graphql when no app/graphql dir" do
      expect(result[:graphql]).to be_nil
    end

    context "with a serializer directory" do
      let(:serializers_dir) { File.join(Rails.root, "app/serializers") }
      let(:serializer_file) { File.join(serializers_dir, "post_serializer.rb") }

      before do
        FileUtils.mkdir_p(serializers_dir)
        File.write(serializer_file, <<~RUBY)
          class PostSerializer
            def call(post)
              { id: post.id, title: post.title }
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(serializers_dir) }

      it "detects serializer classes" do
        expect(result[:serializers][:serializer_classes]).to include("PostSerializer")
      end

      it "does not count a mixin holding a Class.new error constant as a serializer class" do
        File.write(File.join(serializers_dir, "serialization_helpers.rb"),
                   "module SerializationHelpers\n  FormatError = Class.new(StandardError)\n\n  def fmt; end\nend\n")

        expect(result[:serializers][:serializer_classes]).to eq([ "PostSerializer" ])
      end
    end

    context "with rack-attack initializer" do
      let(:init_path) { File.join(Rails.root, "config/initializers/rack_attack.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, "# Rack::Attack config")
      end

      after { FileUtils.rm_f(init_path) }

      it "detects rack_attack rate limiting" do
        expect(result[:rate_limiting]).to eq({ rack_attack: true, file: "config/initializers/rack_attack.rb" })
      end
    end

    context "with a rack-attack initializer spelled with a hyphen and a load-order prefix" do
      let(:init_path) { File.join(Rails.root, "config/initializers/009-rack-attack.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, "# Rack::Attack config")
      end

      after { FileUtils.rm_f(init_path) }

      it "detects it and names the file the app has" do
        expect(result[:rate_limiting]).to eq({ rack_attack: true, file: "config/initializers/009-rack-attack.rb" })
      end
    end

    context "with Rack::Attack and Rack::Cors in the middleware stack and no initializer named for either" do
      before do
        stack = %w[Rack::Attack Rack::Cors].map { |name| double(name: name, klass: name) }
        allow(Rails.application).to receive(:middleware).and_return(stack)
      end

      it "reports both from the stack" do
        expect(result[:rate_limiting]).to eq({ rack_attack: true, in_stack: true })
        expect(result[:cors_config]).to eq({ in_stack: true, origins: [], allows: [] })
        expect(introspector.cors_configured?).to be true
      end
    end

    describe "openapi_spec" do
      it "returns an empty array when no spec files exist" do
        expect(result[:openapi_spec]).to eq([])
      end

      context "with OpenAPI spec files" do
        let(:dirs) { %w[openapi swagger docs public doc app/api].map { |d| File.join(Rails.root, d) } }

        before do
          write_file(Rails.root, "openapi/v1.yaml", "openapi: 3.0.0\ninfo: { title: A, version: '1' }\n")
          write_file(Rails.root, "swagger/v2/api.json", '{"swagger": "2.0", "info": {}}')
          write_file(Rails.root, "docs/_config.yml", "title: My docs site\n")
          write_file(Rails.root, "docs/locales/en.yml", "en: { hello: Hi }\n")
          write_file(Rails.root, "docs/nested.yml", "components:\n  openapi: 3.0.0\n")
          write_file(Rails.root, "public/openapi.yml", "# the public spec\nopenapi: 3.0.0\n")
          write_file(Rails.root, "doc/api/openapi.yaml", "openapi: 3.0.0\n")
          write_file(Rails.root, "app/api/v0/openapi.json", '{"openapi":"3.0.0", "paths": {}}')
          write_file(Rails.root, "public/broken.json", '{"openapi": ')
          write_file(Rails.root, "docs/features.yml", "swagger:\n  enabled: true\n  ui_path: /docs\n")
          write_file(Rails.root, "docs/settings.json", '{"swagger": {"enabled": true}}')
        end

        after { dirs.each { |dir| FileUtils.rm_rf(dir) } }

        it "lists the files whose top-level key is openapi or swagger, wherever they live" do
          expect(result[:openapi_spec]).to eq(%w[
            app/api/v0/openapi.json doc/api/openapi.yaml openapi/v1.yaml public/openapi.yml swagger/v2/api.json
          ])
        end

        it "never looks for a spec among uploaded files" do
          write_file(Rails.root, "public/system/users/000/001/openapi.json", '{"openapi": "3.0.0"}')
          write_file(Rails.root, "public/uploads/spec.yml", "openapi: 3.0.0\n")

          expect(result[:openapi_spec]).not_to include(a_string_matching(%r{public/(?:system|uploads)/}))
        end

        it "lists a spec in an API namespace that shares a name with a build or upload folder" do
          write_file(Rails.root, "app/api/system/openapi.json", '{"openapi": "3.0.0"}')
          write_file(Rails.root, "app/api/assets/openapi.json", '{"openapi": "3.0.0"}')
          write_file(Rails.root, "docs/vite/api.yml", "openapi: 3.0.0\n")

          expect(result[:openapi_spec]).to include("app/api/system/openapi.json", "app/api/assets/openapi.json", "docs/vite/api.yml")
        end

        it "does not open a locale file to look for a spec key" do
          allow(RailsAiContext::SafePath).to receive(:locate).and_call_original
          result

          expect(RailsAiContext::SafePath).not_to have_received(:locate).with(%r{(?:\A|/)locales/}, any_args)
          expect(RailsAiContext::SafePath).to have_received(:locate).with("openapi/v1.yaml", any_args)
        end

        it "reads no API version from a version directory that holds only a spec" do
          expect(result[:api_versioning_dirs]).not_to include("app/api/v0")
        end

        it "lists a spec over the per-file read limit by its head" do
          allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(1_000)
          paths = (1..2_000).to_h { |i| [ "/items/#{i}", { "get" => { "summary" => "Item #{i}" } } ] }
          write_file(Rails.root, "swagger/v1/big.json", JSON.generate({ "openapi" => "3.0.0", "paths" => paths }))
          write_file(Rails.root, "swagger/v1/big.yaml", "openapi: 3.0.0\npaths:\n" + paths.keys.map { |key| "  #{key}: {}\n" }.join)
          write_file(Rails.root, "swagger/v1/nested_big.json", JSON.generate({ "x" => { "openapi" => "3.0.0" }, "info" => paths }))
          write_file(Rails.root, "swagger/v1/settings_big.json", JSON.generate({ "swagger" => { "enabled" => true }, "info" => paths }))

          expect(result[:openapi_spec]).to include("swagger/v1/big.json", "swagger/v1/big.yaml")
          expect(result[:openapi_spec]).not_to include("swagger/v1/nested_big.json", "swagger/v1/settings_big.json")
        end
      end
    end

    context "with a serializer layer inside an in-repo engine" do
      let(:engine_dir) { File.join(Rails.root, "engines/billing/app/services/serializers") }

      before do
        FileUtils.mkdir_p(engine_dir)
        File.write(File.join(engine_dir, "invoice_serializer.rb"), "class InvoiceSerializer; end\n")
      end

      after { FileUtils.rm_rf(File.join(Rails.root, "engines")) }

      it "names it the way it names the app's own" do
        expect(result[:serializers][:serializer_dirs])
          .to include({ path: "engines/billing/app/services/serializers", files: 1 })
      end
    end

    context "with an ActiveRecord coder under app/models/serializers" do
      let(:coder_dir) { File.join(Rails.root, "app/models/serializers") }

      before do
        FileUtils.mkdir_p(coder_dir)
        File.write(File.join(coder_dir, "indifferent_hash_serializer.rb"), <<~RUBY)
          module Serializers
            module IndifferentHashSerializer
              module_function

              def dump(hash) = hash

              def load(value) = value.to_h.with_indifferent_access
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(coder_dir) }

      it "does not call it a serializer layer" do
        expect(result[:serializers][:serializer_dirs]).to be_nil
      end
    end

    context "with a resource namespace under api whose name starts with v" do
      let(:vendors_dir) { File.join(Rails.root, "app/controllers/api/vendors") }

      before do
        FileUtils.mkdir_p(vendors_dir)
        File.write(File.join(vendors_dir, "invoices_controller.rb"),
                   "module Api; module Vendors; class InvoicesController < ApplicationController; end; end; end\n")
      end

      after { FileUtils.rm_rf(vendors_dir) }

      it "does not report the namespace as an API version" do
        expect(result[:api_versioning]).to eq([ "v1" ])
        expect(result[:api_versioning_dirs]).to eq([ "app/controllers/api/v1" ])
      end
    end

    context "with a Grape API under lib/api" do
      let(:grape_dir) { File.join(Rails.root, "lib/api/v3/work_packages") }

      before do
        FileUtils.mkdir_p(grape_dir)
        File.write(File.join(grape_dir, "api.rb"), "module API; module V3; class WorkPackagesAPI < ::API::RootAPI; end; end; end\n")
      end

      after { FileUtils.rm_rf(File.join(Rails.root, "lib/api")) }

      it "reports the version and the directory it came from" do
        expect(result[:api_versioning]).to include("v3")
        expect(result[:api_versioning_dirs]).to include("lib/api/v3")
      end
    end

    context "with resolvers kept in app/graphql/resolvers" do
      let(:graphql_dir) { File.join(Rails.root, "app/graphql") }

      before do
        FileUtils.mkdir_p(File.join(graphql_dir, "resolvers"))
        File.write(File.join(graphql_dir, "resolvers/base_resolver.rb"),
                   "module Resolvers\n  class BaseResolver < GraphQL::Schema::Resolver\n  end\nend\n")
        File.write(File.join(graphql_dir, "resolvers/posts_resolver.rb"),
                   "module Resolvers\n  class PostsResolver < BaseResolver\n  end\nend\n")
      end

      after { FileUtils.rm_rf(graphql_dir) }

      it "lists the resolver classes and not their folder" do
        expect(result[:graphql_details][:resolvers]).to contain_exactly("BaseResolver", "PostsResolver")
      end
    end

    context "with a GraphQL schema whose query fields come from a macro" do
      let(:graphql_dir) { File.join(Rails.root, "app/graphql") }

      before do
        FileUtils.mkdir_p(File.join(graphql_dir, "types"))
        FileUtils.mkdir_p(File.join(graphql_dir, "mutations"))
        File.write(File.join(graphql_dir, "types/base_object.rb"), "module Types; class BaseObject; end; end\n")
        File.write(File.join(graphql_dir, "types/user_type.rb"), "module Types; class UserType < BaseObject; end; end\n")
        File.write(File.join(graphql_dir, "mutations/base_mutation.rb"),
                   "module Mutations; class BaseMutation < GraphQL::Schema::RelayClassicMutation; end; end\n")
        File.write(File.join(graphql_dir, "types/query_type.rb"), <<~RUBY)
          module Types
            class QueryType < Types::BaseObject
              collection_and_object_by_id_fields :user, Types::UserType
            end
          end
        RUBY
      end

      after { FileUtils.rm_rf(graphql_dir) }

      it "counts a concrete type that subclasses graphql-ruby directly" do
        File.write(File.join(graphql_dir, "types/speed_grader_settings_type.rb"),
                   "module Types; class SpeedGraderSettingsType < GraphQL::Schema::Object; end; end\n")

        expect(result[:graphql][:types]).to eq(3)
      end

      it "counts a type whose file also declares a graphql-ruby loader" do
        File.write(File.join(graphql_dir, "types/learning_outcome_type.rb"), <<~RUBY)
          module Types
            class LearningOutcomeType < Types::BaseObject
              class AssessedLoader < GraphQL::Batch::Loader
              end
            end
          end
        RUBY

        expect(result[:graphql][:types]).to eq(3)
      end

      it "counts a type that names itself in the schema even when something inherits it" do
        File.write(File.join(graphql_dir, "types/assignment_type.rb"), <<~RUBY)
          module Types
            class AssignmentType < Types::BaseObject
              graphql_name "Assignment"
            end
          end
        RUBY
        File.write(File.join(graphql_dir, "types/quiz_assignment_type.rb"),
                   "module Types; class QuizAssignmentType < Types::AssignmentType; end; end\n")

        expect(result[:graphql][:types]).to eq(4)
      end

      it "counts a Base-named graphql-ruby subclass that puts values in the schema" do
        File.write(File.join(graphql_dir, "types/base_currency_type.rb"), <<~RUBY)
          module Types
            class BaseCurrencyType < GraphQL::Schema::Enum
              value "USD"
              value "EUR"
            end
          end
        RUBY

        expect(result[:graphql][:types]).to eq(3)
      end

      it "leaves out a base that puts nothing in the schema, inherited or not" do
        File.write(File.join(graphql_dir, "types/base_scalar.rb"),
                   "module Types; class BaseScalar < GraphQL::Schema::Scalar; end; end\n")

        expect(result[:graphql][:types]).to eq(2)
      end

      it "counts a type whose name starts with Base but which nothing inherits from" do
        File.write(File.join(graphql_dir, "types/base_currency_type.rb"),
                   "module Types; class BaseCurrencyType < Types::BaseObject; end; end\n")

        expect(result[:graphql][:types]).to eq(3)
      end

      it "leaves out the base classes and says the query fields are not countable" do
        graphql = result[:graphql]

        expect(graphql[:types]).to eq(2)
        expect(graphql[:mutations]).to eq(0)
        expect(graphql).not_to have_key(:queries)
        expect(graphql[:query_root]).to eq(
          { file: "app/graphql/types/query_type.rb", fields: 0, macro_declared: true }
        )
      end
    end

    describe "cors_config" do
      context "with an if/elsif/else chain of origins" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                if Rails.env.production?
                  origins "https://app.example.com"
                elsif Rails.env.staging?
                  origins "https://staging.example.com"
                else
                  origins "*"
                end
                resource "*"
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "gives each branch its own condition and marks the last as otherwise" do
          expect(result[:cors_config][:allows].first[:origins]).to eq([
            { value: "https://app.example.com", condition: "Rails.env.production?" },
            { value: "https://staging.example.com", condition: "Rails.env.staging?" },
            { value: "*", otherwise: true }
          ])
        end
      end

      context "with a comment inside a multi-line condition" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            # Orígenes permitidos: café, niño
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                if Rails.env.development? || # local ✓
                   ENV["OPEN_CORS"]
                  origins "*"
                else
                  origins ENV.fetch("ORIGINS") { "x" }.split(",") # größe
                end
                resource "*"
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "drops the comment before folding the condition onto one line" do
          expect(result[:cors_config][:allows].first[:origins]).to eq([
            { value: "*", condition: "Rails.env.development? || ENV[\"OPEN_CORS\"]" },
            { value: "ENV.fetch(\"ORIGINS\") { \"x\" }.split(\",\")", computed: true, otherwise: true }
          ])
          expect(result[:cors_config][:inserts]).to eq([ "Rack::Cors" ])
        end

        it "parses the file once" do
          parses = 0
          allow(Prism).to receive(:parse).and_wrap_original do |original, source, *rest, **opts|
            parses += 1 if source.include?("OPEN_CORS")
            original.call(source, *rest, **opts)
          end
          RailsAiContext::AstCache.clear

          expect(result[:cors_config][:allows].first[:origins].first[:condition]).to include("OPEN_CORS")
          expect(parses).to eq(1)
        end
      end

      it "returns nil when no cors initializer exists" do
        expect(result[:cors_config]).to be_nil
      end

      context "with the allow block commented out and no gem named" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            # allow do
            #   origins "example.com"
            #   resource "*", headers: :any
            # end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "reads it as a CORS config with nothing active in it" do
          expect(result[:cors_config]).to eq(
            { file: "config/initializers/cors.rb", origins: [], allows: [], commented_out: true }
          )
        end
      end

      context "with an initializer whose name matches but configures no CORS" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/legacy_cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, "Rails.application.config.x.legacy_cors_reporting = true\n")
        end

        after { FileUtils.rm_f(cors_path) }

        it "is not a CORS config" do
          expect(result[:cors_config]).to be_nil
        end
      end

      context "with an initializer that defines its own CORS middleware" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/008-rack-cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            class Forum::Cors
              def call(env)
              end
            end

            Rails.configuration.middleware.insert_before ActionDispatch::Flash, Forum::Cors
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "names the file and the middleware it inserts" do
          cors = result[:cors_config]

          expect(cors[:file]).to eq("config/initializers/008-rack-cors.rb")
          expect(cors[:allows]).to eq([])
          expect(cors[:inserts]).to eq([ "Forum::Cors" ])
        end
      end

      context "with Rack::Cors inserted from an initializer not named for it, under a multibyte comment" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/middleware.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            # Middleware de la aplicación
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                origins "https://shop.example.com"
                resource "*"
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "finds the config and names the inserted middleware" do
          cors = result[:cors_config]

          expect(cors[:file]).to eq("config/initializers/middleware.rb")
          expect(cors[:inserts]).to eq([ "Rack::Cors" ])
          expect(cors[:origins]).to eq([ "https://shop.example.com" ])
        end
      end

      context "with the generated initializer left commented out" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, "# Rails.application.config.middleware.insert_before 0, Rack::Cors do\n#   allow do\n#   end\n# end\n")
        end

        after { FileUtils.rm_f(cors_path) }

        it "says the file is there with nothing active in it" do
          cors = result[:cors_config]

          expect(cors[:file]).to eq("config/initializers/cors.rb")
          expect(cors[:commented_out]).to be true
          expect(introspector.cors_configured?).to be false
        end

        it "reads Rack::Cors from the booted stack before the commented-out file" do
          allow(Rails.application).to receive(:middleware).and_return([ double(name: "Rack::Cors", klass: "Rack::Cors") ])

          expect(result[:cors_config]).to eq({ in_stack: true, origins: [], allows: [] })
          expect(introspector.cors_configured?).to be true
        end

        it "reads another initializer that inserts Rack::Cors before the commented-out file" do
          other = File.join(Rails.root, "config/initializers/security.rb")
          File.write(other, "Rails.application.config.middleware.insert_before 0, Rack::Cors do\n  allow do\n    origins \"https://app.example.com\"\n  end\nend\n")

          expect(result[:cors_config]).to include(file: "config/initializers/security.rb", origins: [ "https://app.example.com" ])
        ensure
          FileUtils.rm_f(other)
        end
      end

      context "with an origins block that filters before echoing" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                origins do |source, env|
                  next false unless Allowlist.allows?(env)

                  source
                end

                resource "/api/*"
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "does not call it an echo of every origin" do
          origin = result[:cors_config][:allows].first[:origins].first

          expect(origin[:computed]).to be true
          expect(origin[:echoes_request_origin]).to be false
        end
      end

      context "with the initializer named after the gem" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/rack-cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            Rails.application.config.middleware.insert_after Rails::Rack::Logger, Rack::Cors do
              allow do
                origins "example.com"
                resource "/api/v3*"
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "reads it under the name the app gives it" do
          expect(result[:cors_config][:file]).to eq("config/initializers/rack-cors.rb")
        end
      end

      context "with cors initializer" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                origins "localhost:3000", "example.com"
                resource "*", headers: :any, methods: [:get, :post]
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "detects CORS config with origins" do
          cors = result[:cors_config]
          expect(cors[:file]).to eq("config/initializers/cors.rb")
          expect(cors[:origins]).to include("localhost:3000", "example.com")
        end
      end

      # One flat list read as though every origin, `*` included, reached
      # every resource, in every environment.
      context "with several allow blocks and an environment branch" do
        let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

        before do
          FileUtils.mkdir_p(File.dirname(cors_path))
          File.write(cors_path, <<~RUBY)
            Rails.application.config.middleware.insert_before 0, Rack::Cors do
              allow do
                if Rails.env.production?
                  origins 'https://app.example.com'
                else
                  origins '*'
                end
                resource '*', headers: :any, methods: %i[get post]
              end

              allow do
                origins '*'
                resource '/api/v1/public/items', headers: :any, methods: %i[get]
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(cors_path) }

        it "keeps each allow block's resources and its origins together" do
          allows = result[:cors_config][:allows]

          expect(allows.size).to eq(2)
          expect(allows.first[:resources]).to eq([ "*" ])
          expect(allows.first[:origins]).to contain_exactly(
            { value: "https://app.example.com", condition: "Rails.env.production?" },
            { value: "*", otherwise: true }
          )
          expect(allows.last[:resources]).to eq([ "/api/v1/public/items" ])
          expect(allows.last[:origins]).to eq([ { value: "*" } ])
        end
      end
    end

    context "with origins computed rather than listed" do
      let(:cors_path) { File.join(Rails.root, "config/initializers/cors.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(cors_path))
        File.write(cors_path, <<~RUBY)
          Rails.application.config.middleware.insert_before(0, Rack::Cors) do
            allow do
              origins do |source, _env|
                source
              end

              resource "/openapi.yml"

              %w[articles comments].each do |name|
                resource "/api/\#{name}/*"
              end
            end

            allow do
              origins ENV["EXTRA_ORIGINS"].to_s.split(",")
              resource "/api/articles/*"
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(cors_path) }

      it "reports the config and says the origins are computed" do
        cors = result[:cors_config]

        expect(cors[:file]).to eq("config/initializers/cors.rb")
        expect(cors[:allows].first[:resources]).to eq([ "/openapi.yml", "\"/api/\#{name}/*\"" ])
        expect(cors[:allows].first[:origins])
          .to eq([ { value: "a block", computed: true, echoes_request_origin: true } ])
        expect(cors[:allows].last[:origins])
          .to eq([ { value: "ENV[\"EXTRA_ORIGINS\"].to_s.split(\",\")", computed: true } ])
      end
    end

    describe "api_client_generation" do
      it "detects codegen tools from permanent package.json fixture" do
        # Permanent package.json has openapi-typescript, @graphql-codegen/cli, orval
        expect(result[:api_client_generation]).to include("openapi-typescript", "@graphql-codegen/cli", "orval")
      end

      it "detects a codegen tool named only in a frontend directory's package.json" do
        Dir.mktmpdir do |root|
          FileUtils.mkdir_p(File.join(root, "frontend"))
          File.write(File.join(root, "frontend/package.json"), '{"devDependencies":{"orval":"^6.0.0"}}')

          static = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
          expect(static[:api_client_generation]).to eq([ "orval" ])
        end
      end
    end
  end

  describe "#detect_pagination" do
    around { |example| Dir.mktmpdir { |dir| @root = dir; example.run } }

    def pagination_for(lock)
      File.write(File.join(@root, "Gemfile.lock"), lock)
      described_class.new(double("app", root: @root)).send(:detect_pagination)
    end

    it "sees pagy in the GIT section" do
      lock = <<~LOCK
        GIT
          remote: https://github.com/ddnexus/pagy.git
          revision: 0123456789abcdef0123456789abcdef01234567
          specs:
            pagy (9.3.3)

        DEPENDENCIES
          pagy!
      LOCK
      expect(pagination_for(lock)).to eq([ "pagy" ])
    end

    it "does not report pagy that another gem locks for itself" do
      lock = <<~LOCK
        GEM
          remote: https://rubygems.org/
          specs:
            avo (3.0.0)
              pagy (>= 7)
            pagy (9.3.3)

        DEPENDENCIES
          avo
      LOCK
      expect(pagination_for(lock)).to be_nil
    end

    it "does not report kaminari for kaminari-actionview alone" do
      lock = <<~LOCK
        GEM
          remote: https://rubygems.org/
          specs:
            kaminari-actionview (1.2.2)
      LOCK
      expect(pagination_for(lock)).to be_nil
    end
  end

  # Everything a pack contributes is read off disk, so a tmpdir app answers
  # these the way the booted one does, without writing into the dummy app.
  describe "a pack" do
    def in_app_with_pack
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/controllers/api/v1"))
        File.write(File.join(root, "app/controllers/api/v1/posts_controller.rb"),
          "class Api::V1::PostsController < ApplicationController\nend\n")
        yield root
      end
    end

    it "sees a pack's API version and its rate limiting" do
      in_app_with_pack do |root|
        pack = File.join(root, "packs/billing/app/controllers/api/v2")
        FileUtils.mkdir_p(pack)
        File.write(File.join(pack, "invoices_controller.rb"), <<~RUBY)
          class Api::V2::InvoicesController < ApplicationController
            rate_limit to: 10, within: 1.minute
          end
        RUBY

        result = described_class.new(RailsAiContext::StaticApp.new(root)).static_call

        expect(result[:api_versioning]).to include("v1", "v2")
        expect(result[:rate_limiting]).to eq({ rails_rate_limiting: true })
      end
    end

    it "counts a pack's serializers and jbuilder templates" do
      in_app_with_pack do |root|
        pack = File.join(root, "packs/billing/app")
        FileUtils.mkdir_p(File.join(pack, "serializers"))
        FileUtils.mkdir_p(File.join(pack, "views/invoices"))
        File.write(File.join(pack, "serializers/invoice_serializer.rb"), "class InvoiceSerializer\nend\n")
        File.write(File.join(pack, "views/invoices/show.json.jbuilder"), "json.id @invoice.id\n")

        result = described_class.new(RailsAiContext::StaticApp.new(root)).static_call

        expect(result[:serializers][:serializer_classes]).to include("InvoiceSerializer")
        expect(result[:serializers][:jbuilder]).to eq(1)
      end
    end
  end

  describe "#static_call" do
    it "reads Rack::Attack from any initializer whose code names it, and not from a comment" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "config/initializers"))
        File.write(File.join(root, "config/initializers/notes.rb"), "# Rack::Attack.throttle lives elsewhere\n")
        File.write(File.join(root, "config/initializers/security.rb"), "Rack::Attack.throttle(\"req/ip\", limit: 5, period: 1) { |req| req.ip }\n")

        result = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
        expect(result[:rate_limiting]).to eq({ rack_attack: true, file: "config/initializers/security.rb" })

        File.delete(File.join(root, "config/initializers/security.rb"))
        expect(described_class.new(RailsAiContext::StaticApp.new(root)).static_call[:rate_limiting]).to eq({})
      end
    end

    it "reads CORS rules and Rack::Attack from an initializer not named for either, and nothing from a stack it has not got" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "config/initializers"))
        File.write(File.join(root, "config/initializers/gems.rb"), <<~RUBY)
          Rails.application.config.middleware.use Rack::Attack
          Rails.application.config.middleware.insert_before 0, Rack::Cors do
            allow do
              origins "https://app.example.com"
              resource "/api/*", headers: :any
            end
          end
        RUBY
        File.write(File.join(root, "config/initializers/mailer.rb"), "Rails.application.config.middleware.use Rack::Deflater\n")
        allow(Rails.application).to receive(:middleware).and_return([ double(name: "Rack::Attack", klass: "Rack::Attack") ])

        result = described_class.new(RailsAiContext::StaticApp.new(root)).static_call

        expect(result[:cors_config]).to include(file: "config/initializers/gems.rb", origins: [ "https://app.example.com" ])
        expect(result[:rate_limiting]).to eq({ rack_attack: true, file: "config/initializers/gems.rb" })
      end
    end

    it "names serializers by the constant they declare, not by camelizing the path" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/serializers/activitypub"))
        File.write(File.join(root, "app/serializers/activitypub/x_serializer.rb"), <<~RUBY)
          class ActivityPub::XSerializer
          end
        RUBY

        static = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
        expect(static[:serializers][:serializer_classes]).to eq([ "ActivityPub::XSerializer" ])
      end
    end

    # The scan reads every serializer root, so a class a pack has taken over
    # from the app is two files answering one name. The list is of classes,
    # not of files.
    it "names a class two serializer roots both hold once" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/serializers"))
        FileUtils.mkdir_p(File.join(root, "packs/billing/app/serializers"))
        File.write(File.join(root, "app/serializers/invoice_serializer.rb"), "class InvoiceSerializer\nend\n")
        File.write(File.join(root, "packs/billing/app/serializers/invoice_serializer.rb"),
                   "class InvoiceSerializer\nend\n")

        static = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
        expect(static[:serializers][:serializer_classes]).to eq([ "InvoiceSerializer" ])
      end
    end

    it "keeps a serializer file that declares nothing, under the name its path spells" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/serializers"))
        File.write(File.join(root, "app/serializers/shared_fields.rb"), "SHARED = %i[id].freeze\n")
        File.write(File.join(root, "app/serializers/post_serializer.rb"), "class PostSerializer\nend\n")

        static = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
        expect(static[:serializers][:serializer_classes]).to eq([ "PostSerializer", "SharedFields" ])
      end
    end

    it "leaves out a mixin module that serializers include" do
      Dir.mktmpdir do |root|
        FileUtils.mkdir_p(File.join(root, "app/serializers"))
        File.write(File.join(root, "app/serializers/serializer_post_processing.rb"), "module SerializerPostProcessing\nend\n")
        File.write(File.join(root, "app/serializers/post_serializer.rb"),
                   "class PostSerializer\n  include SerializerPostProcessing\nend\n")

        static = described_class.new(RailsAiContext::StaticApp.new(root)).static_call
        expect(static[:serializers][:serializer_classes]).to eq([ "PostSerializer" ])
      end
    end

    def static_serializers(files)
      Dir.mktmpdir do |root|
        files.each do |relative, content|
          FileUtils.mkdir_p(File.dirname(File.join(root, relative)))
          File.write(File.join(root, relative), content)
        end
        return described_class.new(RailsAiContext::StaticApp.new(root)).static_call[:serializers]
      end
    end

    it "reads Blueprinter blueprints, Alba resources and RABL templates as the serialization layer" do
      serializers = static_serializers(
        "app/blueprints/account_blueprint.rb" => "class AccountBlueprint < Blueprinter::Base\n  identifier :id\n  fields :email\nend\n",
        "app/resources/account_resource.rb" => "class AccountResource\n  include Alba::Resource\n  attributes :id, :email\nend\n",
        "app/resources/admin_resource.rb" => "class AdminResource < AccountResource\nend\n",
        "app/resources/plain.rb" => "class Plain\nend\n",
        "app/views/accounts/show.json.rabl" => "object @account\nattributes :id, :email\n"
      )

      expect(serializers[:serializer_classes]).to eq(%w[AccountBlueprint AccountResource AdminResource])
      expect(serializers[:rabl]).to eq(1)
    end

    it "counts a resource that inherits its namespace's base by the name it writes inside the module" do
      serializers = static_serializers(
        "app/resources/api/base_resource.rb" => "module Api\n  class BaseResource < JSONAPI::Resource\n  end\nend\n",
        "app/resources/api/user_resource.rb" => "module Api\n  class UserResource < BaseResource\n    attributes :email\n  end\nend\n"
      )

      expect(serializers[:serializer_classes]).to eq(%w[Api::BaseResource Api::UserResource])
    end

    it "does not count an Active Job argument serializer as a response serializer" do
      serializers = static_serializers(
        "app/serializers/money_serializer.rb" => <<~RUBY,
          class MoneySerializer < ActiveJob::Serializers::ObjectSerializer
            def serialize(money) = super("cents" => money.cents)
            def deserialize(hash) = hash["cents"]
            def klass = Integer
          end
        RUBY
        "app/serializers/post_serializer.rb" => "class PostSerializer < ActiveModel::Serializer\nend\n"
      )

      expect(serializers[:serializer_classes]).to eq(%w[PostSerializer])
    end

    it "answers every key the booted tier answers, since only the mode needs a runtime" do
      static = described_class.new(RailsAiContext::StaticApp.new(Rails.root.to_s)).static_call
      booted = described_class.new(Rails.application).call

      expect(static.keys).to match_array(booted.keys)
      expect(static).not_to have_key(:unavailable_sections)
    end

    it "lets a failing detection raise rather than report the section as needing a boot" do
      introspector = described_class.new(RailsAiContext::StaticApp.new(Rails.root.to_s))
      allow(introspector).to receive(:detect_rate_limiting).and_raise(RuntimeError, "boom")

      expect { introspector.static_call }.to raise_error(RuntimeError, "boom")
    end

    it "reads the versions, serializers and rate limiting from source" do
      static = described_class.new(RailsAiContext::StaticApp.new(Rails.root.to_s)).static_call
      booted = described_class.new(Rails.application).call

      expect(static[:api_versioning]).to eq(booted[:api_versioning])
      expect(static[:serializers]).to eq(booted[:serializers])
      expect(static[:rate_limiting]).to eq(booted[:rate_limiting])
    end
  end
end
