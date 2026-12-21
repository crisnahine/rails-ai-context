# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Hydrators::ViewHydrator do
  let(:context) do
    {
      models: {
        "Post" => {
          table_name: "posts",
          associations: [ { name: "comments", type: "has_many" } ],
          validations: [ { kind: "presence", attributes: [ "title" ] } ]
        },
        "User" => {
          table_name: "users",
          associations: [],
          validations: [ { kind: "presence", attributes: [ "email" ] } ]
        },
        "OAuthClientConfig" => {
          table_name: "oauth_client_configs",
          associations: [],
          validations: []
        }
      },
      schema: {
        tables: {
          "posts" => {
            columns: [ { name: "id", type: "integer" }, { name: "title", type: "string" } ],
            primary_key: "id"
          },
          "users" => {
            columns: [ { name: "id", type: "integer" }, { name: "email", type: "string" } ],
            primary_key: "id"
          },
          "oauth_client_configs" => {
            columns: [ { name: "id", type: "integer" } ],
            primary_key: "id"
          }
        }
      }
    }
  end

  describe ".call" do
    it "resolves @post to Post model" do
      result = described_class.call(%w[post], context: context)
      expect(result.any?).to be true
      expect(result.hints.first.model_name).to eq("Post")
    end

    it "resolves plural @posts to Post model" do
      result = described_class.call(%w[posts], context: context)
      expect(result.any?).to be true
      expect(result.hints.first.model_name).to eq("Post")
    end

    it "resolves multiple ivars to different models" do
      result = described_class.call(%w[post user], context: context)
      expect(result.hints.size).to eq(2)
      expect(result.hints.map(&:model_name)).to contain_exactly("Post", "User")
    end

    it "reads framework ivars like page, query, flash as no model when the app has none" do
      result = described_class.call(%w[page query flash], context: context)
      expect(result.any?).to be false
    end

    it "resolves @order to the app's Order model, as it does @orders" do
      context[:models]["Order"] = { table_name: "orders", associations: [], validations: [] }
      context[:schema][:tables]["orders"] = { columns: [ { name: "id", type: "integer" } ], primary_key: "id" }

      expect(described_class.call(%w[order], context: context).hints.map(&:model_name)).to eq([ "Order" ])
      expect(described_class.call(%w[page], context: context).any?).to be false
    end

    it "returns empty for nil input" do
      result = described_class.call(nil, context: context)
      expect(result.any?).to be false
    end

    it "returns empty for empty array" do
      result = described_class.call([], context: context)
      expect(result.any?).to be false
    end

    it "reads an ivar that names no model as no model" do
      result = described_class.call(%w[posts stats chart_data], context: context)
      expect(result.hints.map(&:model_name)).to eq([ "Post" ])
    end

    it "deduplicates singular and plural forms" do
      result = described_class.call(%w[post posts], context: context)
      expect(result.hints.size).to eq(1)
      expect(result.hints.first.model_name).to eq("Post")
    end

    it "respects hydration_max_hints configuration" do
      allow(RailsAiContext.configuration).to receive(:hydration_max_hints).and_return(1)
      result = described_class.call(%w[post user], context: context)
      expect(result.hints.size).to eq(1)
    end

    it "hints once, for a model the acronym inflects two ways" do
      result = described_class.call(%w[oauth_client_config oauth_client_configs], context: context)

      expect(result.hints.map(&:model_name)).to eq([ "OAuthClientConfig" ])
    end
  end
end
