# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::GetApi do
  before { described_class.reset_cache! }

  let(:api_data) do
    {
      api_only: true,
      serializers: {
        jbuilder: 3,
        serializer_classes: %w[OrderSerializer UserSerializer]
      },
      graphql: { types: 12, mutations: 4, queries: 2 },
      api_versioning: %w[v1 v2],
      rate_limiting: { rack_attack: true },
      openapi_spec: [ "openapi/schema.yaml" ],
      cors_config: { file: "config/initializers/cors.rb", origins: [ "example.com", "*" ] },
      api_client_generation: [ "openapi-typescript" ],
      graphql_details: {
        resolvers: %w[OrdersResolver],
        subscriptions: %w[OrderUpdated],
        dataloaders: %w[RecordLoader]
      },
      pagination: %w[pagy]
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({ api: api_data })
  end

  describe ".call" do
    context "with detail:summary" do
      it "returns a one-liner covering every detected area" do
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("API-only app (config.api_only = true)")
        expect(text).to include("Jbuilder (3 templates)")
        expect(text).to include("2 serializer classes")
        expect(text).to include("GraphQL: 12 types, 4 mutations, 2 queries")
        expect(text).to include("Versions: v1, v2")
        expect(text).to include("Rack::Attack")
        expect(text).to include("CORS configured (config/initializers/cors.rb)")
        expect(text).to include("Pagination: pagy")
        expect(text).not_to include("Not detected")
      end

      it "lists undetected areas honestly when nothing is configured" do
        allow(described_class).to receive(:cached_context).and_return({
          api: { api_only: true, serializers: {}, graphql: nil, api_versioning: [],
                 rate_limiting: {}, openapi_spec: [], cors_config: nil,
                 api_client_generation: [], graphql_details: nil, pagination: nil }
        })
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("API-only app (config.api_only = true)")
        expect(text).to include("Not detected: serializers, GraphQL, API versioning, rate limiting, CORS config, pagination gems.")
      end

      it "renders an unanswered section without a doubled colon" do
        allow(described_class).to receive(:cached_context).and_return(
          { api: { api_only: false, unavailable_sections: %w[serializers graphql] } }
        )
        result = described_class.call(detail: "summary")
        text = result.content.first[:text]

        expect(text).to include("Not answered without a booted app: serializers, GraphQL [UNAVAILABLE")
      end
    end

    context "with detail:standard" do
      it "includes the api_only mode" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Mode:** API-only app (config.api_only = true)")
      end

      it "includes serialization strategy" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Serialization:** Jbuilder (3 templates) + 2 serializer classes (OrderSerializer, UserSerializer)")
      end

      it "includes GraphQL counts" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**GraphQL:** 12 types, 4 mutations, 2 queries (app/graphql)")
      end

      it "says where query fields live when there is no queries directory" do
        api_data[:graphql] = { types: 12, mutations: 4,
                               query_root: { file: "app/graphql/types/query_type.rb", fields: 0, macro_declared: true } }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("12 types, 4 mutations, query fields declared through a macro in app/graphql/types/query_type.rb, not counted")
      end

      it "includes API versioning" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Versioning:** v1, v2 (app/controllers/api/)")
      end

      it "names the directories a version came from" do
        api_data[:api_versioning_dirs] = [ "app/controllers/api/v1", "lib/api/v3" ]
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("**Versioning:** v1, v2 (app/controllers/api/v1, lib/api/v3)")
      end

      it "includes rate limiting" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Rate limiting:** Rack::Attack (config/initializers/rack_attack.rb)")
      end

      it "includes CORS file and origins" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**CORS:** config/initializers/cors.rb (origins: example.com, *)")
      end

      it "says an origins block echoes the request origin" do
        api_data[:cors_config] = {
          file: "config/initializers/cors.rb",
          origins: [ "a block" ],
          allows: [ { origins: [ { value: "a block", computed: true, echoes_request_origin: true } ],
                      resources: [ "/openapi.yml" ] } ]
        }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("computed by a block that echoes the request Origin header (any origin is allowed)")
      end

      it "names the middleware a CORS initializer with no allow block inserts" do
        api_data[:cors_config] = { file: "config/initializers/008-rack-cors.rb", origins: [], allows: [],
                                   inserts: [ "Forum::Cors" ] }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("**CORS:** config/initializers/008-rack-cors.rb (no allow block; inserts Forum::Cors)")
      end

      it "says the same thing in the summary and in the detail" do
        api_data[:cors_config] = { file: "config/initializers/cors.rb", origins: [], allows: [], commented_out: true }
        summary = described_class.call(detail: "summary").content.first[:text]
        standard = described_class.call(detail: "standard").content.first[:text]

        expect(summary).to include("CORS initializer with nothing active in it (config/initializers/cors.rb)")
        expect(standard).to include("every line commented out, no CORS rules active")
        expect(summary).not_to include("CORS configured")
      end

      it "says a generated CORS initializer is still commented out" do
        api_data[:cors_config] = { file: "config/initializers/cors.rb", origins: [], allows: [], commented_out: true }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("**CORS:** config/initializers/cors.rb (every line commented out, no CORS rules active)")
      end

      it "reads a branch no condition picked as otherwise" do
        api_data[:cors_config] = {
          file: "config/initializers/cors.rb", origins: [],
          allows: [ { resources: [ "*" ], origins: [
            { value: "https://app.example.com", condition: "Rails.env.production?" },
            { value: "*", otherwise: true }
          ] } ]
        }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("`*` → https://app.example.com if Rails.env.production?, * otherwise")
        expect(text).not_to include("if else")
      end

      it "includes pagination gems" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Pagination:** pagy")
      end

      it "shows the Rails rate_limit macro variant" do
        api_data[:rate_limiting] = { rails_rate_limiting: true }
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Rate limiting:** Rails rate_limit macro (controller-level)")
      end

      it "does not include full-only sections" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).not_to include("OpenAPI Specs")
        expect(text).not_to include("API Client Generation")
        expect(text).not_to include("GraphQL Details")
      end
    end

    context "with detail:full" do
      it "includes everything from standard" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("**Mode:** API-only app (config.api_only = true)")
        expect(text).to include("**Serialization:** Jbuilder (3 templates)")
        expect(text).to include("**Pagination:** pagy")
      end

      it "includes OpenAPI spec files" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("OpenAPI Specs")
        expect(text).to include("`openapi/schema.yaml`")
      end

      it "includes API client generation tools" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("API Client Generation")
        expect(text).to include("openapi-typescript")
      end

      it "includes GraphQL details" do
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("GraphQL Details")
        expect(text).to include("**Resolvers:** OrdersResolver")
        expect(text).to include("**Subscriptions:** OrderUpdated")
        expect(text).to include("**Dataloaders:** RecordLoader")
      end

      it "states when no OpenAPI specs exist instead of omitting the section" do
        api_data[:openapi_spec] = []
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("No OpenAPI/Swagger spec files detected.")
      end

      it "lists all serializer classes when more than eight exist" do
        api_data[:serializers] = { serializer_classes: (1..10).map { |i| "Serializer#{i}" } }
        result = described_class.call(detail: "full")
        text = result.content.first[:text]

        expect(text).to include("Serializer Classes")
        expect(text).to include("- Serializer9")
        expect(text).to include("- Serializer10")
      end
    end

    context "on a full-stack HTML app with minimal API surface" do
      let(:html_app_data) do
        {
          api_only: false,
          serializers: { jbuilder: 3 },
          graphql: nil,
          api_versioning: [],
          rate_limiting: {},
          openapi_spec: [],
          cors_config: nil,
          api_client_generation: [],
          graphql_details: nil,
          pagination: nil
        }
      end

      before do
        allow(described_class).to receive(:cached_context).and_return({ api: html_app_data })
      end

      it "reports full-stack mode and honest not-detected lines" do
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Mode:** Full-stack app (config.api_only = false)")
        expect(text).to include("**Serialization:** Jbuilder (3 templates)")
        expect(text).to include("**GraphQL:** not detected (no app/graphql directory)")
        expect(text).to include("**Versioning:** not detected (no api/v<number> directory with Ruby code under app/controllers, app/api or lib/api)")
        expect(text).to include("**Rate limiting:** not detected (no Rack::Attack in the middleware stack, no rate_limit macro)")
        expect(text).to include("**CORS:** not detected (no Rack::Cors in the middleware stack)")
        expect(text).to include("**Pagination:** no pagination gem detected (pagy/kaminari/will_paginate)")
      end

      it "names what the static tier read when it detects no rate limiting or CORS" do
        allow(RailsAiContext).to receive(:static_tier?).and_return(true)
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("**Rate limiting:** not detected (no initializer names Rack::Attack, no rate_limit macro; " \
                                "middleware a gem inserts at boot is not read without booting)")
        expect(text).to include("**CORS:** not detected (no initializer inserts Rack::Cors; " \
                                "middleware a gem inserts at boot is not read without booting)")
      end

      it "says Rack::Attack and Rack::Cors are in the middleware stack when no initializer names them" do
        html_app_data[:rate_limiting] = { rack_attack: true, in_stack: true }
        html_app_data[:cors_config] = { in_stack: true, origins: [], allows: [] }

        standard = described_class.call(detail: "standard").content.first[:text]
        summary = described_class.call(detail: "summary").content.first[:text]

        expect(standard).to include("**Rate limiting:** Rack::Attack (in the middleware stack; no initializer read for it)")
        expect(standard).to include("**CORS:** Rack::Cors (in the middleware stack; no initializer read for it)")
        expect(summary).to include("Rate limiting: Rack::Attack (in the middleware stack; no initializer read for it)")
        expect(summary).to include("CORS configured (Rack::Cors in the middleware stack)")
        expect(summary).not_to include("Not detected: rate limiting")
      end

      it "says none detected for serialization when nothing exists" do
        html_app_data[:serializers] = {}
        result = described_class.call(detail: "standard")
        text = result.content.first[:text]

        expect(text).to include("**Serialization:** none detected (no .jbuilder or .rabl templates, " \
                                "no serializer classes in app/serializers, app/blueprints or app/resources)")
      end

      it "names RABL templates beside the serializer classes" do
        html_app_data[:serializers] = { rabl: 1, serializer_classes: %w[AccountBlueprint AccountResource] }
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("**Serialization:** RABL (1 template) + 2 serializer classes (AccountBlueprint, AccountResource)")
      end
    end

    context "when api data is missing" do
      it "returns a helpful message about enabling the introspector" do
        allow(described_class).to receive(:cached_context).and_return({})
        result = described_class.call
        text = result.content.first[:text]

        expect(text).to include("No API layer data available")
        expect(text).to include(":api")
        expect(text).to include("config.introspectors")
      end
    end

    context "when api data has an error" do
      it "returns a helpful message about enabling the introspector" do
        allow(described_class).to receive(:cached_context).and_return({ api: { error: "boom" } })
        result = described_class.call
        text = result.content.first[:text]

        expect(text).to include("No API layer data available")
        expect(text).to include(":api")
      end
    end

    context "in the static tier" do
      before do
        allow(described_class).to receive(:cached_context)
          .and_return({ api: RailsAiContext::Introspectors::ApiIntrospector.new(
            RailsAiContext::StaticApp.new(IntrospectedFixture::ROOT)
          ).send(:static_call) })
      end

      it "names the versions the fixture's source carries" do
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- **Versioning:** v1")
      end
    end

    context "when the section names a key it could not answer" do
      it "renders it as unavailable rather than as a filesystem finding" do
        allow(described_class).to receive(:cached_context).and_return(
          { api: { api_only: false, unavailable_sections: %w[api_versioning] } }
        )
        text = described_class.call(detail: "standard").content.first[:text]

        expect(text).to include("- **Versioning:** [UNAVAILABLE")
        expect(text).not_to include("no app/controllers/api/v* directories")
      end
    end

    context "with unknown detail level" do
      it "reads an invalid detail level as the default, and says so" do
        text = described_class.call(detail: "verbose").content.first[:text]

        expect(text).to start_with(described_class.call(detail: "standard").content.first[:text])
        expect(text).to include("verbose")
        expect(text).to include("not a valid `detail`")
      end
    end
  end

  # 91 hand-rolled serializer modules under app/services/serializers, and the
  # headline pushed an agent toward jbuilder or a new app/serializers class.
  describe "an app with its own serializer layer" do
    it "names the directory instead of reporting none" do
      allow(described_class).to receive(:cached_context).and_return({
        api: { serializers: { serializer_dirs: [ { path: "app/services/serializers", files: 91 } ] } }
      })

      text = described_class.call.content.first[:text]

      expect(text).to include("no serializer framework detected")
      expect(text).to include("app/services/serializers (91 files)")
    end
  end
end
