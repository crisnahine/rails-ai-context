# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::Tools::GetControllers, "hydration" do
  before do
    described_class.reset_cache!
    allow(RailsAiContext.configuration).to receive(:hydration_enabled).and_return(hydration_enabled)
    allow(RailsAiContext.configuration).to receive(:hydration_max_hints).and_return(5)
  end

  let(:controllers) do
    {
      "PostsController" => {
        actions: %w[index show create],
        filters: [],
        strong_params: [ { name: "post_params", permits: %w[title body] } ],
        parent_class: "ApplicationController",
        file: "app/controllers/posts_controller.rb"
      }
    }
  end

  let(:models) do
    {
      "Post" => {
        table_name: "posts",
        associations: [ { name: "comments", type: "has_many", class_name: "Comment" } ],
        validations: [ { kind: "presence", attributes: [ "title" ] } ]
      }
    }
  end

  let(:schema) do
    {
      tables: {
        "posts" => {
          columns: [
            { name: "id", type: "integer", null: false },
            { name: "title", type: "string", null: false }
          ],
          primary_key: "id"
        }
      }
    }
  end

  before do
    allow(described_class).to receive(:cached_context).and_return({
      controllers: { controllers: controllers },
      models: models,
      schema: schema
    })
  end

  context "when hydration_enabled is true" do
    let(:hydration_enabled) { true }

    # The hydrator parses the file on disk: the test app's
    # app/controllers/posts_controller.rb, which names Post.
    it "includes schema hints when controller references models" do
      result = described_class.call(controller: "PostsController")
      text = result.content.first[:text]
      expect(text).to include("Schema Hints")
      expect(text).to include("Post")
    end

    { "a controller" => {}, "an action" => { action: "index" } }.each do |mode, extra|
      it "marks #{mode}'s answer hydrated and names the models its hints hold" do
        result = described_class.call(controller: "PostsController", **extra)

        expect(described_class.hydrated?(result)).to be(true)
        expect(described_class.hint_models(result)).to eq([ "Post" ])
      end

      it "leaves #{mode}'s hints out for a composer that asks, and still names the models" do
        result = RailsAiContext::Tools::GetContext.compose_without_hints(described_class, controller: "PostsController", **extra)

        expect(result.content.first[:text]).not_to include("Schema Hints")
        expect(described_class.hydrated?(result)).to be(false)
        expect(described_class.hint_models(result)).to eq([ "Post" ])
        expect(described_class.call(controller: "PostsController", **extra).content.first[:text]).to include("## Schema Hints")
      end
    end
  end

  context "when hydration_enabled is false" do
    let(:hydration_enabled) { false }

    it "suppresses schema hints" do
      result = described_class.call(controller: "PostsController")
      text = result.content.first[:text]
      expect(text).not_to include("Schema Hints")
    end
  end

  context "when controller has no model references" do
    let(:hydration_enabled) { true }
    let(:tmpdir) { Dir.mktmpdir }

    # A real file, so the hydrator parses it and finds no model; with no
    # file the tool never calls the hydrator at all.
    before do
      FileUtils.mkdir_p(File.join(tmpdir, "app", "controllers"))
      File.write(File.join(tmpdir, "app", "controllers", "health_controller.rb"), <<~RUBY)
        class HealthController < ApplicationController
          def index
            render json: { status: "ok" }
          end
        end
      RUBY
      allow(described_class).to receive(:rails_app).and_return(RailsAiContext::StaticApp.new(tmpdir))
      allow(described_class).to receive(:cached_context).and_return({
        controllers: {
          controllers: {
            "HealthController" => {
              actions: %w[index],
              filters: [],
              strong_params: [],
              parent_class: "ApplicationController",
              file: "app/controllers/health_controller.rb"
            }
          }
        },
        models: models,
        schema: schema
      })
    end

    after { FileUtils.remove_entry(tmpdir) }

    it "does not include schema hints section" do
      result = described_class.call(controller: "HealthController")
      text = result.content.first[:text]
      expect(text).not_to include("Schema Hints")
    end
  end
end
