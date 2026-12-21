# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::DevOpsIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    it "returns nil for puma when no config exists" do
      expect(result[:puma]).to be_nil
    end

    it "returns empty procfile array when no Procfile exists" do
      expect(result[:procfile]).to eq([])
    end

    it "returns nil for deployment when no deploy config exists" do
      expect(result[:deployment]).to be_nil
    end

    it "returns nil for docker when no Dockerfile exists" do
      expect(result[:docker]).to be_nil
    end

    context "with a Puma config" do
      let(:puma_config) { File.join(Rails.root, "config/puma.rb") }

      before do
        File.write(puma_config, <<~RUBY)
          threads 5, 10
          workers 2
          port ENV.fetch("PORT", 3000)
        RUBY
      end

      after { FileUtils.rm_f(puma_config) }

      it "extracts Puma threads" do
        expect(result[:puma][:threads_min]).to eq(5)
        expect(result[:puma][:threads_max]).to eq(10)
      end

      it "extracts Puma workers" do
        expect(result[:puma][:workers]).to eq(2)
      end

      it "extracts Puma port" do
        expect(result[:puma][:port]).to eq(3000)
      end
    end

    context "with a Puma config the digit reader can trip over" do
      let(:puma_config) { File.join(Rails.root, "config/puma.rb") }

      after { FileUtils.rm_f(puma_config) }

      it "reads the default, not a digit out of the ENV name" do
        File.write(puma_config, %(port ENV.fetch("PORT_2", 3000)\n))

        expect(result[:puma][:port]).to eq(3000)
      end

      it "ignores a call that has a receiver" do
        File.write(puma_config, "config.port 9292\n")

        expect(result[:puma]).to be_nil
      end

      it "leaves threads unset when only one number is given" do
        File.write(puma_config, "threads 5\n")

        expect(result[:puma]).to be_nil
      end

      it "reads the numbers out of ENV fetch blocks" do
        File.write(puma_config, <<~RUBY)
          threads ENV.fetch("RAILS_MIN_THREADS") { 5 }, ENV.fetch("RAILS_MAX_THREADS") { 5 }
        RUBY

        expect(result[:puma]).to eq(threads_min: 5, threads_max: 5)
      end

      it "leaves a computed setting unread rather than taking its first digits" do
        File.write(puma_config, <<~RUBY)
          workers Etc.nprocessors - 1
          port ENV.fetch("PORT", 3000) * 2
          threads 1, 5
        RUBY

        expect(result[:puma]).to eq(threads_min: 1, threads_max: 5)
      end

      it "reads the default an ENV read falls back to with ||, as Heroku's puma.rb writes it" do
        File.write(puma_config, <<~RUBY)
          workers Integer(ENV['WEB_CONCURRENCY'] || 2)
          threads_count = Integer(ENV['RAILS_MAX_THREADS'] || 5)
          threads threads_count, threads_count
          port (ENV['PORT'] || 3000).to_i
        RUBY

        expect(result[:puma]).to eq(workers: 2, port: 3000)
      end

      # The generated puma.rb sets workers only in production, so refusing to
      # look inside a block would answer "no workers configured" for the
      # config most apps ship.
      it "reads a setting the generated puma.rb guards behind a conditional" do
        File.write(puma_config, <<~RUBY)
          if ENV.fetch("RAILS_ENV", "development") == "production"
            workers ENV.fetch("WEB_CONCURRENCY", 3)
          end
        RUBY

        expect(result[:puma]).to eq(workers: 3)
      end

      # The price of reading nested settings: nesting no longer hides one, so
      # a name set twice reports the last, wherever it sits.
      it "takes the last setting of a name, block-nested or not" do
        File.write(puma_config, <<~RUBY)
          workers 2
          on_worker_boot do
            workers 3
          end
        RUBY

        expect(result[:puma]).to eq(workers: 3)
      end
    end

    context "with a Procfile" do
      let(:procfile) { File.join(Rails.root, "Procfile") }

      before do
        File.write(procfile, <<~PROCFILE)
          web: bundle exec puma -C config/puma.rb
          worker: bundle exec sidekiq
        PROCFILE
      end

      after { FileUtils.rm_f(procfile) }

      it "parses Procfile entries" do
        entries = result[:procfile].flat_map { |p| p[:entries] }
        names = entries.map { |e| e[:name] }
        expect(names).to include("web", "worker")
      end
    end

    # A command was kept as written, and `rails ai:context` writes the entries
    # into .ai-context.json, a file it asks the team to commit.
    context "with a secret on a Procfile line" do
      let(:procfile) { File.join(Rails.root, "Procfile.dev") }
      let(:secret) { "Xk2mQ9pLw7Rt#{'Z4ab'}" }

      before do
        File.write(procfile, <<~PROCFILE)
          redis: redis-server --requirepass #{secret} --port 6380
          worker: DB_PASSWORD=#{secret} bundle exec sidekiq
          web: bin/rails server -p 3000
        PROCFILE
      end

      after { FileUtils.rm_f(procfile) }

      it "filters the secret and keeps the rest of the command" do
        entries = result[:procfile].find { |p| p[:file] == "Procfile.dev" }[:entries]

        expect(entries).to eq([
          { name: "redis", command: "redis-server --requirepass [FILTERED] --port 6380" },
          { name: "worker", command: "DB_PASSWORD=[FILTERED] bundle exec sidekiq" },
          { name: "web", command: "bin/rails server -p 3000" }
        ])
      end
    end

    context "with a Dockerfile" do
      let(:dockerfile) { File.join(Rails.root, "Dockerfile") }

      before do
        File.write(dockerfile, <<~DOCKER)
          FROM ruby:3.3-slim AS base
          FROM base AS build
          RUN bundle install
        DOCKER
      end

      after { FileUtils.rm_f(dockerfile) }

      it "detects multi-stage Docker build" do
        expect(result[:docker][:multi_stage]).to be true
        expect(result[:docker][:base_images]).to include("ruby:3.3-slim AS base")
      end

      it "finds a compose file under the name Compose v2 looks for first" do
        compose = File.join(Rails.root, "compose.yaml")
        File.write(compose, "services: {}\n")

        expect(result[:docker][:compose]).to be true
      ensure
        FileUtils.rm_f(compose)
      end
    end

    context "with only a Dockerfile.dev" do
      let(:dockerfile) { File.join(Rails.root, "Dockerfile.dev") }

      before { File.write(dockerfile, "FROM ruby:3.3\n") }
      after { FileUtils.rm_f(dockerfile) }

      it "reads Dockerfile.dev as the Docker build file" do
        expect(result[:docker][:base_images]).to eq([ "ruby:3.3" ])
      end
    end

    context "with health check route" do
      let(:routes_file) { File.join(Rails.root, "config/routes.rb") }
      let!(:original_routes) { File.read(routes_file) }

      after { File.write(routes_file, original_routes) }

      it "detects health check with word boundary" do
        File.write(routes_file, original_routes.sub(/^end/, "  get \"up\" => \"rails/health#show\"\nend"))

        expect(result[:health_check]).to be true
      end

      it "does not count a route whose path only contains a health word" do
        File.write(routes_file, original_routes.sub(/^end/, "  get \"/uploads\" => \"uploads#index\"\n  get \"status_report\" => \"reports#show\"\nend"))

        expect(result[:health_check]).to be_nil
      end

      it "does not count a health route that is commented out" do
        File.write(routes_file, original_routes + "\n# get \"up\" => \"rails/health#show\"\n")

        expect(result[:health_check]).to be_nil
      end

      it "detects the Rails health controller mounted on a path of the app's own" do
        File.write(routes_file, original_routes.sub(/^end/, "  get \"_health\" => \"rails/health#show\", as: :rails_health_check\nend"))

        expect(result[:health_check]).to be true
      end

      it "detects a health route served by a proc" do
        File.write(routes_file, original_routes.sub(/^end/, "  get \"healthz\", to: proc { [ 200, {}, [ \"ok\" ] ] }\nend"))

        expect(result[:health_check]).to be true
      end

      it "does not count a proc route whose path only contains a health word" do
        File.write(routes_file, original_routes.sub(/^end/, "  get \"uploads\", to: proc { [ 200, {}, [ \"ok\" ] ] }\nend"))

        expect(result[:health_check]).to be_nil
      end

      it "does not take a status action on a record for a health check" do
        File.write(routes_file, "Rails.application.routes.draw do\n  resources :orders do\n    member { patch \"status\" }\n  end\nend\n")

        expect(result[:health_check]).to be_nil
      end

      it "does not take a status action on a collection for a health check" do
        File.write(routes_file, "Rails.application.routes.draw do\n  resources :orders, only: [] do\n    get :status, on: :collection\n    collection { get :ping }\n  end\n  resource :account do\n    get :status\n  end\nend\n")

        expect(result[:health_check]).to be_nil
      end

      it "detects a health route under an optional scope" do
        File.write(routes_file, "Rails.application.routes.draw do\n  scope \"(:locale)\" do\n    get \"health\", to: \"health#show\"\n  end\nend\n")

        expect(result[:health_check]).to be true
      end
    end
  end
end
