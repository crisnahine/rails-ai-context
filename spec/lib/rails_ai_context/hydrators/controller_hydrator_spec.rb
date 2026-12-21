# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Hydrators::ControllerHydrator do
  let(:context) do
    {
      models: {
        "Post" => {
          table_name: "posts",
          associations: [ { name: "user", type: "belongs_to", class_name: "User" } ],
          validations: [ { kind: "presence", attributes: [ "title" ] } ]
        },
        "Comment" => {
          table_name: "comments",
          associations: [ { name: "post", type: "belongs_to", class_name: "Post" } ],
          validations: []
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
            columns: [
              { name: "id", type: "integer", null: false },
              { name: "title", type: "string", null: false }
            ],
            primary_key: "id"
          },
          "comments" => {
            columns: [
              { name: "id", type: "integer", null: false },
              { name: "body", type: "text" }
            ],
            primary_key: "id"
          },
          "oauth_client_configs" => {
            columns: [ { name: "id", type: "integer", null: false } ],
            primary_key: "id"
          }
        }
      }
    }
  end

  let(:tmp_dir) { File.join(Dir.tmpdir, "rai_hydrator_test_#{Process.pid}") }

  before { FileUtils.mkdir_p(tmp_dir) }
  after { FileUtils.rm_rf(tmp_dir) }

  def write_controller(content)
    path = File.join(tmp_dir, "test_controller.rb")
    File.write(path, content)
    path
  end

  describe ".call_trees" do
    it "hints only the models the given snippets name" do
      trees = [ "  def index\n    @posts = Post.all\n  end\n", "  def load\n    Post.first\n  end\n" ]
        .map { |code| RailsAiContext::AstCache.parse_uncached(code) }

      expect(described_class.call_trees(trees, context: context).hints.map(&:model_name)).to eq([ "Post" ])
    end

    it "returns empty result for no snippet" do
      expect(described_class.call_trees([ nil ], context: context).any?).to be false
    end
  end

  describe ".call" do
    it "returns schema hints for models referenced in controller" do
      path = write_controller(<<~RUBY)
        class PostsController < ApplicationController
          def show
            @post = Post.find(params[:id])
            @comments = Comment.where(post_id: @post.id)
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result).to be_a(RailsAiContext::HydrationResult)
      expect(result.any?).to be true
      expect(result.hints.map(&:model_name)).to include("Post", "Comment")
    end

    it "returns empty result for nonexistent file" do
      result = described_class.call("/nonexistent/file.rb", context: context)
      expect(result.any?).to be false
    end

    it "returns empty result when no models referenced" do
      path = write_controller(<<~RUBY)
        class HealthController < ApplicationController
          def index
            render json: { status: "ok" }
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result.any?).to be false
    end

    # A controller names services, serializers and plain constants. Each one
    # read as a model the introspection data had lost, next to the models it
    # had found.
    it "says nothing about a constant that is not a model" do
      path = write_controller(<<~RUBY)
        class PostsController < ApplicationController
          def show
            @post = Post.find(params[:id])
            render json: Serializers::Api::V1::Post.show(@post)
          rescue ActiveRecord::RecordNotFound
            render_error(ERROR_MESSAGES.posts.not_found, :not_found)
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result.hints.map(&:model_name)).to eq([ "Post" ])
    end

    it "detects models from params.require" do
      path = write_controller(<<~RUBY)
        class PostsController < ApplicationController
          private
          def post_params
            params.require(:post).permit(:title, :body)
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result.hints.map(&:model_name)).to include("Post")
    end

    it "hints once, for a model the acronym inflects two ways" do
      path = write_controller(<<~RUBY)
        class ConfigsController < ApplicationController
          def create
            @config = OAuthClientConfig.create!(config_params)
          end

          private

          def config_params
            params.require(:oauth_client_config).permit(:name)
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result.hints.map(&:model_name)).to eq([ "OAuthClientConfig" ])
    end

    it "respects hydration_max_hints configuration" do
      allow(RailsAiContext.configuration).to receive(:hydration_max_hints).and_return(1)

      path = write_controller(<<~RUBY)
        class PostsController < ApplicationController
          def show
            @post = Post.find(params[:id])
            @comments = Comment.where(post_id: @post.id)
          end
        end
      RUBY

      result = described_class.call(path, context: context)
      expect(result.hints.size).to eq(1)
    end
  end
end
