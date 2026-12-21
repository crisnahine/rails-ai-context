# frozen_string_literal: true

module RailsAiContext
  module Introspectors
    # Analyzes Gemfile.lock to identify installed gems and
    # map them to known patterns/frameworks the AI should know about.
    class GemIntrospector < Base
      extend StaticTier
      static_tier :files_only

      # Known gems that significantly affect how the app works.
      # The AI needs to know about these to give accurate advice.
      NOTABLE_GEMS = {
        # Auth
        "devise"          => { category: :auth, note: "Authentication via Devise. Check User model for devise modules." },
        "omniauth"        => { category: :auth, note: "OAuth integration via OmniAuth." },
        "pundit"          => { category: :auth, note: "Authorization via Pundit policies in app/policies/." },
        "cancancan"       => { category: :auth, note: "Authorization via CanCanCan abilities." },
        "action_policy"   => { category: :auth, note: "Authorization via Action Policy policies in app/policies/." },
        "rolify"          => { category: :auth, note: "Role management via Rolify." },
        "rodauth-rails"   => { category: :auth, note: "Authentication via Rodauth." },
        "authentication-zero" => { category: :auth, note: "Zero-dependency authentication generator for Rails." },
        "doorkeeper"      => { category: :auth, note: "OAuth 2 provider via Doorkeeper." },
        "devise-jwt"      => { category: :auth, note: "JWT authentication strategy for Devise." },
        "jwt"             => { category: :auth, note: "JWT token handling." },
        "sorcery"         => { category: :auth, note: "Authentication via Sorcery. Check config/initializers/sorcery.rb." },
        "clearance"       => { category: :auth, note: "Authentication via Clearance." },
        "authlogic"       => { category: :auth, note: "Authentication via Authlogic session classes." },

        # Background jobs
        "sidekiq"         => { category: :jobs, note: "Background jobs via Sidekiq." },
        "sidekiq-pro"     => { category: :jobs, note: "Sidekiq Pro: batches, reliable fetch, `Sidekiq::Batch`." },
        "sidekiq-scheduler" => { category: :jobs, note: "Recurring Sidekiq jobs from a schedule YAML." },
        "sidekiq-cron"    => { category: :jobs, note: "Cron-style recurring Sidekiq jobs." },
        "sidekiq-unique-jobs" => { category: :jobs, note: "Lock options on Sidekiq workers (`sidekiq_options lock:`)." },
        "sidekiq-throttled" => { category: :jobs, note: "Per-worker concurrency and rate limits for Sidekiq." },
        "good_job"        => { category: :jobs, note: "Background jobs via GoodJob (Postgres-backed)." },
        "solid_queue"     => { category: :jobs, note: "Background jobs via SolidQueue (Rails 8 default)." },
        "delayed_job"     => { category: :jobs, note: "Background jobs via DelayedJob." },
        "resque"          => { category: :jobs, note: "Background jobs via Resque (Redis-backed)." },
        "sneakers"        => { category: :jobs, note: "Background jobs via Sneakers (RabbitMQ)." },
        "shoryuken"       => { category: :jobs, note: "Background jobs via Shoryuken (AWS SQS)." },
        "mission_control-jobs" => { category: :jobs, note: "Job dashboard for SolidQueue/Resque/etc." },

        # Frontend
        "turbo-rails"     => { category: :frontend, note: "Hotwire Turbo for SPA-like navigation. Check Turbo Streams and Frames." },
        "stimulus-rails"  => { category: :frontend, note: "Stimulus.js controllers in app/javascript/controllers/." },
        "importmap-rails" => { category: :frontend, note: "Import maps for JS (no bundler). Check config/importmap.rb." },
        "jsbundling-rails" => { category: :frontend, note: "JS bundling (esbuild/webpack/rollup). Check package.json." },
        "cssbundling-rails" => { category: :frontend, note: "CSS bundling. Check package.json for Tailwind/PostCSS/etc." },
        "tailwindcss-rails" => { category: :frontend, note: "Tailwind CSS integration." },
        "react-rails"     => { category: :frontend, note: "React components in Rails views." },
        "inertia_rails"   => { category: :frontend, note: "Inertia.js for SPA with Rails backend." },
        "hotwire-native-rails" => { category: :frontend, note: "Hotwire Native Rails helpers for iOS/Android." },
        "propshaft"       => { category: :frontend, note: "Asset pipeline via Propshaft (Rails 8 default)." },
        "sprockets-rails" => { category: :frontend, note: "Asset pipeline via Sprockets. Check app/assets/config/manifest.js." },
        "sprockets"       => { category: :frontend, note: "Sprockets asset compilation." },
        "phlex-rails"     => { category: :frontend, note: "Phlex view components (Ruby-first HTML)." },
        "view_component"  => { category: :frontend, note: "ViewComponent for encapsulated view components." },
        "lookbook"        => { category: :frontend, note: "UI component preview and documentation via Lookbook." },

        # API
        "rswag-api"       => { category: :api, note: "Serves OpenAPI specs from its configured openapi_root. Set in config/initializers/rswag_api.rb." },
        "rswag-ui"        => { category: :api, note: "Swagger UI for API documentation." },
        "grape-swagger"   => { category: :api, note: "Swagger docs for Grape APIs." },
        "apipie-rails"    => { category: :api, note: "API documentation DSL for Rails." },
        "grape"           => { category: :api, note: "API framework via Grape. Check app/api/." },
        "graphql"         => { category: :api, note: "GraphQL API. Check app/graphql/ for types and mutations." },
        "jsonapi-serializer" => { category: :api, note: "JSON:API serialization." },
        "jbuilder"        => { category: :api, note: "JSON views via Jbuilder templates." },
        "alba"            => { category: :api, note: "Fast JSON serialization via Alba." },
        "blueprinter"     => { category: :api, note: "JSON serialization via Blueprinter." },
        "oj"              => { category: :api, note: "Optimized JSON parser/generator." },
        "fast_jsonapi"    => { category: :api, note: "Fast JSON:API serialization (Netflix)." },

        # Database
        "pg"              => { category: :database, note: "PostgreSQL adapter." },
        "mongoid"         => { category: :database, note: "MongoDB ODM - schema lives in the documents, not db/schema.rb." },
        "mysql2"          => { category: :database, note: "MySQL adapter." },
        "trilogy"         => { category: :database, note: "MySQL adapter via the Trilogy client (C extension, no libmysqlclient)." },
        "sqlite3"         => { category: :database, note: "SQLite adapter." },
        "litestack"       => { category: :database, note: "All-in-one SQLite-based backend (cache, jobs, cable, search)." },
        "redis"           => { category: :database, note: "Redis client." },
        "neighbor"        => { category: :database, note: "Vector columns and nearest-neighbour search on ActiveRecord." },
        "pgvector"        => { category: :database, note: "pgvector types for PostgreSQL vector columns." },
        "lockbox"         => { category: :database, note: "Application-level column encryption via Lockbox." },
        "blind_index"     => { category: :database, note: "Queryable hashes for Lockbox-encrypted columns." },
        "paper_trail"     => { category: :database, note: "Model versioning. Adds controller callbacks and a `versions` table." },
        "kredis"          => { category: :database, note: "Higher-level Redis data structures via Kredis." },
        "solid_cache"     => { category: :database, note: "Database-backed cache (Rails 8)." },
        "solid_cable"     => { category: :database, note: "Database-backed Action Cable (Rails 8)." },

        # File handling
        "activestorage"   => { category: :files, note: "Active Storage for file uploads." },
        "shrine"          => { category: :files, note: "File uploads via Shrine." },
        "carrierwave"     => { category: :files, note: "File uploads via CarrierWave." },
        "image_processing" => { category: :files, note: "Image processing for Active Storage variants." },
        "mini_magick"     => { category: :files, note: "ImageMagick wrapper for image manipulation." },
        "aws-sdk-s3"      => { category: :files, note: "AWS S3 client for cloud storage." },

        # Testing
        "rspec-rails"     => { category: :testing, note: "RSpec test framework. Tests in spec/." },
        "minitest"        => { category: :testing, note: "Minitest framework. Tests in test/." },
        "factory_bot_rails" => { category: :testing, note: "Test fixtures via FactoryBot in spec/factories/." },
        "faker"           => { category: :testing, note: "Fake data generation for tests." },
        "capybara"        => { category: :testing, note: "Integration/system tests with Capybara." },

        # Deployment
        "kamal"           => { category: :deploy, note: "Deployment via Kamal. Check config/deploy.yml." },
        "thruster"        => { category: :deploy, note: "HTTP/2 proxy for Rails via Thruster (Kamal companion)." },
        "capistrano"      => { category: :deploy, note: "Deployment via Capistrano. Check config/deploy/." },

        # Monitoring
        "sentry-rails"    => { category: :monitoring, note: "Error tracking via Sentry." },
        "datadog"         => { category: :monitoring, note: "APM and monitoring via Datadog." },
        "scout_apm"       => { category: :monitoring, note: "APM via Scout." },
        "newrelic_rpm"    => { category: :monitoring, note: "APM via New Relic." },
        "skylight"        => { category: :monitoring, note: "Performance monitoring via Skylight." },
        "solid_errors"    => { category: :monitoring, note: "Database-backed error tracking via Solid Errors. Its UI is wherever config/routes.rb mounts SolidErrors::Engine, if it does." },

        # Admin
        "activeadmin"     => { category: :admin, note: "Admin interface via ActiveAdmin." },
        "administrate"    => { category: :admin, note: "Admin dashboard via Administrate." },
        "avo"             => { category: :admin, note: "Admin panel via Avo." },
        "trestle"         => { category: :admin, note: "Admin framework via Trestle." },
        "motor-admin"     => { category: :admin, note: "Low-code admin panel via Motor Admin." },
        "madmin"          => { category: :admin, note: "Minimal admin interface via Madmin." },

        # Pagination
        "pagy"            => { category: :pagination, note: "Fast pagination via Pagy." },
        "kaminari"        => { category: :pagination, note: "Pagination via Kaminari." },
        "will_paginate"   => { category: :pagination, note: "Pagination via WillPaginate." },

        # Search
        "ransack"         => { category: :search, note: "Search and filtering via Ransack." },
        "pg_search"       => { category: :search, note: "PostgreSQL full-text search via pg_search." },
        "searchkick"      => { category: :search, note: "Elasticsearch integration via Searchkick." },
        "meilisearch-rails" => { category: :search, note: "Meilisearch integration." },

        # Forms
        "simple_form"     => { category: :forms, note: "Form builder via SimpleForm." },
        "cocoon"          => { category: :forms, note: "Nested form support via Cocoon." },

        # Server
        "puma"            => { category: :server, note: "Puma web server (Rails default)." },
        "falcon"          => { category: :server, note: "Falcon async web server." },
        "anycable"        => { category: :server, note: "AnyCable for high-performance WebSockets." },

        # Notifications
        "noticed"         => { category: :notifications, note: "Notification system via Noticed." },

        # Validation / dry-rb
        "dry-validation"  => { category: :validation, note: "Dry::Validation for complex validation schemas." },
        "dry-types"       => { category: :validation, note: "Dry::Types for type coercion and constraints." },
        "dry-struct"      => { category: :validation, note: "Dry::Struct for typed value objects." },
        "dry-monads"      => { category: :validation, note: "Dry::Monads for monadic error handling (Result, Maybe)." },

        # Utilities
        "nokogiri"        => { category: :utilities, note: "HTML/XML parsing via Nokogiri." },
        "httparty"        => { category: :utilities, note: "HTTP client via HTTParty." },
        "faraday"         => { category: :utilities, note: "HTTP client via Faraday." },
        "rest-client"     => { category: :utilities, note: "HTTP client via RestClient." },
        "flipper"         => { category: :utilities, note: "Feature flags via Flipper." },
        "bullet"          => { category: :utilities, note: "N+1 query detection via Bullet." },
        "rack-attack"     => { category: :utilities, note: "Rate limiting and throttling via Rack::Attack." },
        "rack-cors"       => { category: :utilities, note: "CORS middleware. Origins and resources in config/initializers/cors.rb." },
        "figaro"          => { category: :utilities, note: "ENV from config/application.yml via Figaro." },

        # Service objects
        "active_interaction" => { category: :services, note: "Service objects as ActiveInteraction::Base filters, run with .run / .run!." },
        "interactor"      => { category: :services, note: "Service objects via Interactor, run with .call." },
        "trailblazer-operation" => { category: :services, note: "Service objects as Trailblazer operations." },

        # Payments and external APIs
        "stripe"          => { category: :payments, note: "Stripe API client. Webhooks usually mount their own controller." },
        "plaid"           => { category: :payments, note: "Plaid API client for bank data." },
        "braintree"       => { category: :payments, note: "Braintree payments client." },
        "pay"             => { category: :payments, note: "Payments via the Pay engine: customers, subscriptions and charges per processor." },

        # Auth (hardware)
        "webauthn"        => { category: :auth, note: "WebAuthn/passkey registration and authentication." }
      }.freeze

      # The auth gems that decide what a user may do; every other auth gem says who the user is.
      AUTHORIZATION_GEMS = %w[pundit cancancan action_policy rolify].freeze
      AUTHENTICATION_GEMS = (NOTABLE_GEMS.select { |_, info| info[:category] == :auth }.keys - AUTHORIZATION_GEMS).freeze

      # Notable gems that run inside the app whichever gem brings them in: one that ships a Rails::Railtie or
      # Rails::Engine, and OmniAuth, the Rack middleware a gem pulls in only to mount it in the app.
      IN_APP_GEMS = %w[
        action_policy activeadmin administrate alba apipie-rails avo bullet carrierwave clearance cocoon cssbundling-rails
        datadog delayed_job devise devise-jwt doorkeeper factory_bot_rails falcon figaro flipper good_job grape graphql
        hotwire-native-rails importmap-rails inertia_rails jbuilder jsbundling-rails jsonapi-serializer kaminari kredis lockbox
        lookbook madmin mission_control-jobs mongoid motor-admin neighbor newrelic_rpm noticed omniauth paper_trail pg_search
        propshaft pundit rack-attack react-rails rodauth-rails rolify rspec-rails rswag-api rswag-ui sentry-rails sidekiq
        simple_form skylight solid_cable solid_cache solid_errors solid_queue sorcery stimulus-rails
        stripe tailwindcss-rails trestle turbo-rails view_component will_paginate
      ].to_set.freeze

      # @return [Hash] gem analysis
      def call
        lock = RailsAiContext::GemLock.for(root)
        if lock.missing?
          # A lockfile the app never wrote is an absent source, the way every
          # other section reports one; a lockfile this could not read failed.
          return lock.absent? ? { unavailable: lock.reason } : { error: lock.reason }
        end

        notable = detect_notable_gems(lock)

        {
          total_gems: lock.names.size,
          # Named for its source: the context's own ruby_version is the Ruby
          # the app runs on, and both are served from the same run.
          declared_ruby_version: lock.ruby_version,
          # Four files can name a Ruby version and they disagree often enough
          # that the answer has to say which one it read.
          declared_ruby_version_source: lock.ruby_version_source,
          notable_gems: notable,
          categories: categorize_gems(notable),
          local_gems: detect_local_gems,
          gem_groups: detect_gem_groups
        }
      end

      # The notable-gem rule on its own, for a section that names one of these gems without the gems section.
      def uses?(gem_name)
        lock = RailsAiContext::GemLock.for(root)
        !lock.missing? && lock.present?(gem_name) && app_uses?(gem_name, lock)
      end

      private

      def gemfile_gems
        @gemfile_gems ||= GemfileGems.entries(root)
      end

      def detect_local_gems
        git_sources = Listeners::GemfileDslListener::GIT_SOURCES +
                      gemfile_gems.filter_map { |entry| entry[:name].to_sym if entry[:type] == :git_source }
        gemfile_gems.filter_map do |entry|
          next unless entry[:type] == :gem
          opts = entry[:options] || {}
          if opts[:path]
            { name: entry[:name], source: "path", location: opts[:path].to_s }
          elsif opts[:git]
            # A private repository's URL may carry its credentials (`https://user:token@host/...`).
            { name: entry[:name], source: "git", location: RailsAiContext::Redaction.redact_source_line(opts[:git].to_s) }
          elsif (key = git_sources.find { |name| opts[name] })
            { name: entry[:name], source: "git", location: RailsAiContext::Redaction.redact_source_line("#{key}: #{opts[key]}") }
          end
        end
      rescue => e
        RailsAiContext.debug_fail(e, [], label: "detect_local_gems")
      end

      def detect_gem_groups
        groups = {}
        gemfile_gems.each do |entry|
          next unless entry[:type] == :gem && entry[:groups]&.any?
          entry[:groups].each do |g|
            (groups[g.to_s] ||= []) << entry[:name]
          end
        end
        groups
      rescue => e
        RailsAiContext.debug_fail(e, {}, label: "detect_gem_groups")
      end

      def detect_notable_gems(lock)
        NOTABLE_GEMS.filter_map do |gem_name, info|
          next unless lock.present?(gem_name) && app_uses?(gem_name, lock)

          {
            name: gem_name,
            version: lock.version(gem_name),
            category: info[:category].to_s,
            note: refine_note(gem_name, info[:note])
          }
        end
      end

      # A lockfile also holds what other gems depend on: Rails resolves every framework and
      # loads only those it is asked for, and activesupport pulls in minitest.
      def app_uses?(gem_name, lock)
        return true if lock.direct?(gem_name) || IN_APP_GEMS.include?(gem_name)
        return Dir.exist?(File.join(root, "test")) if gem_name == "minitest"
        # Rails 7.0.0.rc1 left Sprockets out of rails/all and the rails gem: a gem that pulls it in since loads it.
        return true if gem_name == "sprockets-rails" && lock.version("rails") && RailsVersion.at_least?(lock.version("rails"), "7.0.0.rc1")

        lock.present?("rails") && AppKind.loads_framework?(root, gem_name)
      end

      # What the app does with Redis is a question the app answers. The fixed
      # sentence named caching, sessions and Action Cable on an app that used
      # Solid Cache and cookie sessions.
      def refine_note(gem_name, note)
        note = resolve_note_paths(note)
        return note unless gem_name == "redis"

        store = cache_store_name
        store&.include?("redis") ? "#{note} Cache store: #{store}." : note
      end

      NOTE_PATH = %r{\b(?:app|config|db|lib|spec|test)/[\w./-]*}

      # A sentence naming a file is worth printing only when the file is there,
      # under the spelling the app gives it.
      def resolve_note_paths(note)
        sentences = note.split(/(?<=\.)\s+/)
        kept = sentences.filter_map do |sentence|
          resolved = sentence.gsub(NOTE_PATH) { |match| resolve_note_path(match) || match }
          next resolved unless missing_path?(resolved)
          next nil if sentences.size > 1

          without_path_clause(resolved)
        end
        kept.join(" ")
      end

      def missing_path?(sentence)
        sentence.scan(NOTE_PATH).any? { |match| resolve_note_path(match).nil? && !named_as_absent?(sentence, match) }
      end

      # `not db/schema.rb` names the path to say the app does not have one.
      def named_as_absent?(sentence, path)
        sentence.match?(/\b(?:not|no)\s+#{Regexp.escape(path)}/)
      end

      # The only sentence there is, so the path clause goes and the rest of
      # the description stays.
      def without_path_clause(sentence)
        cleaned = sentence.gsub(/\s+(?:in|from|at|under|to)\s+#{NOTE_PATH.source}/, "").squeeze(" ").strip
        cleaned.end_with?(".") ? cleaned : "#{cleaned}."
      end

      def resolve_note_path(path)
        bare = path.chomp(".")
        full = File.join(root, bare)
        return path if File.exist?(full) || Dir.exist?(full)
        return nil unless bare.start_with?("config/initializers/")

        found = PathResolver.app_initializer_files(root, File.basename(bare)).first
        found && path.sub(bare, found)
      end

      def cache_store_name
        return nil unless defined?(Rails) && Rails.respond_to?(:application) && Rails.application

        Array(Rails.application.config.cache_store).first.to_s.downcase.presence
      rescue StandardError
        nil
      end

      def categorize_gems(notable)
        notable.group_by { |g| g[:category] }
               .transform_values { |gems| gems.map { |g| g[:name] } }
      end
    end
  end
end
