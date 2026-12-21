# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::GemIntrospector do
  let(:tmpdir) { Dir.mktmpdir }
  let(:app) { double("app", root: tmpdir) }
  let(:introspector) { described_class.new(app) }

  after { FileUtils.remove_entry(tmpdir) }

  describe "#call" do
    # An absent lockfile is a source the app never wrote, which every other
    # section reports as unavailable; a lockfile it could not read is a
    # failure and stays one.
    it "reports a missing Gemfile.lock as unavailable, not as a failure" do
      result = introspector.call
      expect(result).to eq({ unavailable: "No Gemfile.lock found" })
    end

    it "says why rather than reporting no gems when the lockfile has no gem entries" do
      File.write(File.join(tmpdir, "Gemfile.lock"), "not a lockfile\n")

      expect(introspector.call).to eq({ error: "Gemfile.lock has no specs section" })
    end

    context "with a Gemfile.lock" do
      let(:lockfile_content) do
        <<~LOCK
          GEM
            remote: https://rubygems.org/
            specs:
              devise (4.9.4)
              pundit (2.4.0)
              sidekiq (7.3.0)
              turbo-rails (2.0.11)
              pg (1.5.9)
              rspec-rails (7.1.0)
              pagy (9.3.3)
              nokogiri (1.16.7)
              rails (8.0.0)
              actionpack (8.0.0)

          PLATFORMS
            ruby

          DEPENDENCIES
            devise
            nokogiri
            pagy
            pg
            pundit
            rails (~> 8.0)
            rspec-rails
            sidekiq
            turbo-rails
        LOCK
      end

      before do
        File.write(File.join(tmpdir, "Gemfile.lock"), lockfile_content)
      end

      describe "a note names only a file the app has" do
        let(:lockfile_content) do
          <<~LOCK
            GEM
              remote: https://rubygems.org/
              specs:
                rack-cors (2.0.2)
                sprockets-rails (3.5.2)

            PLATFORMS
              ruby

            DEPENDENCIES
              rack-cors
              rails
              sprockets-rails
          LOCK
        end

        def note_for(name)
          introspector.call[:notable_gems].find { |gem| gem[:name] == name }[:note]
        end

        it "names the initializer the app spells with a hyphen" do
          FileUtils.mkdir_p(File.join(tmpdir, "config/initializers"))
          File.write(File.join(tmpdir, "config/initializers/rack-cors.rb"), "")

          expect(note_for("rack-cors")).to include("config/initializers/rack-cors.rb")
        end

        it "drops the path when the file is nowhere" do
          expect(note_for("sprockets-rails")).to eq("Asset pipeline via Sprockets.")
          expect(note_for("rack-cors")).to eq("CORS middleware.")
        end

        context "with a note that is one sentence" do
          let(:lockfile_content) do
            <<~LOCK
              GEM
                remote: https://rubygems.org/
                specs:
                  pundit (2.4.0)
                  stimulus-rails (1.3.4)
                  mongoid (9.0.2)
                  rswag-api (2.17.0)

              PLATFORMS
                ruby

              DEPENDENCIES
                action_policy
                mongoid
                pundit
                rails
                rolify
                rswag-api
                stimulus-rails
            LOCK
          end

          it "names action_policy and rolify as auth gems, so onboard can fall back to them" do
            File.write(File.join(tmpdir, "Gemfile.lock"), lockfile_content.sub(/^(\s*)pundit \(2\.4\.0\)/, "\\1action_policy (0.7.3)\n\\1rolify (6.0.1)"))
            auth = introspector.call[:notable_gems].select { |gem| gem[:category] == "auth" }.map { |gem| gem[:name] }
            expect(auth).to include("action_policy", "rolify")
          end

          it "drops the path clause and keeps what the gem is" do
            expect(note_for("pundit")).to eq("Authorization via Pundit policies.")
            expect(note_for("stimulus-rails")).to eq("Stimulus.js controllers.")
          end

          it "says rswag-api serves from its configured openapi_root, never naming a directory the app may not use" do
            expect(note_for("rswag-api")).to eq("Serves OpenAPI specs from its configured openapi_root.")

            FileUtils.mkdir_p(File.join(tmpdir, "config/initializers"))
            File.write(File.join(tmpdir, "config/initializers/rswag_api.rb"), "c.openapi_root = Rails.root.join('public', 'api-docs').to_s\n")
            expect(note_for("rswag-api")).to eq("Serves OpenAPI specs from its configured openapi_root. Set in config/initializers/rswag_api.rb.")
          end

          it "keeps a path the note names because the app does not have it" do
            expect(note_for("mongoid")).to eq("MongoDB ODM - schema lives in the documents, not db/schema.rb.")
          end
        end
      end

      it "reads the Gemfile through the one Gemfile reader" do
        File.write(File.join(tmpdir, "Gemfile"), "gem \"house_style\", path: \"vendor/house_style\"\n")
        expect(RailsAiContext::Introspectors::GemfileGems).to receive(:entries).once.and_call_original

        expect(introspector.call[:local_gems]).to eq([ { name: "house_style", source: "path", location: "vendor/house_style" } ])
      end

      it "walks the Gemfile once when the walk raises" do
        File.write(File.join(tmpdir, "Gemfile"), "gem \"devise\"\n")
        expect(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk).once.and_raise(ArgumentError, "boom")

        result = introspector.call
        expect(result[:local_gems]).to eq([])
        expect(result[:gem_groups]).to eq({})
      end

      it "reads the local gems and the groups out of the Gemfile" do
        File.write(File.join(tmpdir, "Gemfile"), <<~RUBY)
          gem "devise"
          gem "house_style", path: "vendor/house_style"
          gem "pagy", git: "https://example.test/pagy.git"
          group :test do
            gem "rspec-rails"
          end
        RUBY

        result = introspector.call

        expect(result[:local_gems]).to contain_exactly(
          { name: "house_style", source: "path", location: "vendor/house_style" },
          { name: "pagy", source: "git", location: "https://example.test/pagy.git" }
        )
        expect(result[:gem_groups]).to eq({ "test" => [ "rspec-rails" ] })
      end

      it "lists a gem from a github block, a git source option or the Gemfile's own git source as a git gem" do
        File.write(File.join(tmpdir, "Gemfile"), <<~RUBY)
          git_source(:forge) { |repo| "https://forge.example.test/\#{repo}.git" }
          github "acme/kit" do
            gem "kit_a"
          end
          gem "kit_b", github: "acme/kit_b"
          gem "kit_c", forge: "acme/kit_c"
          gem "kit_d", bitbucket: "acme/kit_d", branch: "main"
        RUBY

        expect(introspector.call[:local_gems]).to contain_exactly(
          { name: "kit_a", source: "git", location: "github: acme/kit" },
          { name: "kit_b", source: "git", location: "github: acme/kit_b" },
          { name: "kit_c", source: "git", location: "forge: acme/kit_c" },
          { name: "kit_d", source: "git", location: "bitbucket: acme/kit_d" }
        )
      end

      # Bundler::Dsl gives the gem [:development, :development]: one group, named twice.
      it "lists a gem once under a group its group: option repeats as a string" do
        File.write(File.join(tmpdir, "Gemfile"), <<~RUBY)
          group :development do
            gem "c", group: "development"
          end
        RUBY

        expect(introspector.call[:gem_groups]).to eq({ "development" => [ "c" ] })
      end

      # The URL went out as the Gemfile has it, and `rails ai:context` writes
      # it into .ai-context.json, a file it asks the team to commit.
      it "filters the credentials a git source carries" do
        token = "Xk2mQ9pLw7Rt#{'Z4ab'}"
        File.write(File.join(tmpdir, "Gemfile"), <<~RUBY)
          gem "private_gem", git: "https://deploy:#{token}@git.example.test/acme/private_gem.git"
          gem "other_gem", git: "https://#{"ghp_#{'a' * 36}"}@github.com/acme/other_gem.git"
        RUBY

        expect(introspector.call[:local_gems]).to contain_exactly(
          { name: "private_gem", source: "git", location: "https://[FILTERED]@git.example.test/acme/private_gem.git" },
          { name: "other_gem", source: "git", location: "https://[FILTERED]@github.com/acme/other_gem.git" }
        )
      end

      it "returns total gem count" do
        result = introspector.call
        expect(result[:total_gems]).to eq(10)
      end

      it "detects notable gems" do
        result = introspector.call
        names = result[:notable_gems].map { |g| g[:name] }
        expect(names).to include("devise", "pundit", "sidekiq", "turbo-rails", "pg", "rspec-rails", "pagy", "nokogiri")
      end

      it "includes version for notable gems" do
        result = introspector.call
        devise = result[:notable_gems].find { |g| g[:name] == "devise" }
        expect(devise[:version]).to eq("4.9.4")
      end

      it "categorizes gems correctly" do
        result = introspector.call
        categories = result[:categories]
        expect(categories["auth"]).to include("devise", "pundit")
        expect(categories["jobs"]).to include("sidekiq")
        expect(categories["frontend"]).to include("turbo-rails")
        expect(categories["database"]).to include("pg")
        expect(categories["testing"]).to include("rspec-rails")
        expect(categories["pagination"]).to include("pagy")
      end

      it "includes category and note for each notable gem" do
        result = introspector.call
        devise = result[:notable_gems].find { |g| g[:name] == "devise" }
        expect(devise[:category]).to eq("auth")
        expect(devise[:note]).to include("Devise")
      end

      it "does not include non-notable gems in notable_gems" do
        result = introspector.call
        names = result[:notable_gems].map { |g| g[:name] }
        expect(names).not_to include("rails", "actionpack")
      end
    end

    context "with minimal Gemfile.lock" do
      before do
        content = <<~LOCK
          GEM
            remote: https://rubygems.org/
            specs:
              rails (8.0.0)
              puma (6.5.0)

          PLATFORMS
            ruby

          DEPENDENCIES
            puma
            rails
        LOCK
        File.write(File.join(tmpdir, "Gemfile.lock"), content)
      end

      it "detects puma as a notable gem" do
        result = introspector.call
        names = result[:notable_gems].map { |g| g[:name] }
        expect(names).to include("puma")
      end

      it "returns server category for puma" do
        result = introspector.call
        expect(result[:categories]).to have_key("server")
        expect(result[:categories]["server"]).to include("puma")
      end

      it "returns correct total count" do
        result = introspector.call
        expect(result[:total_gems]).to eq(2)
      end
    end

    context "with a gem only in the GIT section" do
      before do
        content = <<~LOCK
          GIT
            remote: https://github.com/heartcombo/devise.git
            revision: 0123456789abcdef0123456789abcdef01234567
            specs:
              devise (4.9.4)
                railties (>= 4.1.0)

          GEM
            remote: https://rubygems.org/
            specs:
              rails (8.0.0)

          RUBY VERSION
             ruby 3.3.4p94

          DEPENDENCIES
            devise!
        LOCK
        File.write(File.join(tmpdir, "Gemfile.lock"), content)
      end

      it "reports the git gem as notable" do
        result = introspector.call
        names = result[:notable_gems].map { |g| g[:name] }
        expect(names).to include("devise")
      end

      # Named for its source: the context's own ruby_version is the Ruby the
      # app runs on, and a reader seeing both needs to know which is which.
      it "reads the ruby version from the RUBY VERSION section" do
        result = introspector.call

        expect(result[:declared_ruby_version]).to eq("3.3.4p94")
        expect(result[:declared_ruby_version_source]).to eq("Gemfile.lock")
        expect(result).not_to have_key(:ruby_version)
      end
    end

    context "with a lockfile Bundler indented by two spaces" do
      before do
        content = <<~LOCK
          GEM
            remote: https://rubygems.org/
            specs:
              rails (8.0.0)

          RUBY VERSION
            ruby 4.0.6
        LOCK
        File.write(File.join(tmpdir, "Gemfile.lock"), content)
      end

      it "still names the ruby version" do
        expect(introspector.call[:declared_ruby_version]).to eq("4.0.6")
      end
    end

    context "with empty GEM section" do
      before do
        content = <<~LOCK
          GEM
            remote: https://rubygems.org/
            specs:

          PLATFORMS
            ruby
        LOCK
        File.write(File.join(tmpdir, "Gemfile.lock"), content)
      end

      it "returns zero gems" do
        result = introspector.call
        expect(result[:total_gems]).to eq(0)
        expect(result[:notable_gems]).to eq([])
        expect(result[:categories]).to eq({})
      end
    end
  end

  # Every Rails app resolves minitest through activesupport, so an RSpec-only
  # app was told it had a Minitest suite in a test/ directory it does not have.
  describe "a notable gem that arrives as someone else's dependency" do
    def write_lockfile(dependencies)
      File.write(File.join(tmpdir, "Gemfile.lock"), <<~LOCK)
        GEM
          remote: https://rubygems.org/
          specs:
            activesupport (8.0.5.1)
              minitest (>= 5.1)
            minitest (5.25.4)
            rspec-rails (8.0.4)

        DEPENDENCIES
        #{dependencies.map { |d| "  #{d}" }.join("\n")}
      LOCK
    end

    it "leaves minitest out when nothing in the app points at it" do
      write_lockfile([ "rspec-rails (= 8.0.4)" ])

      expect(introspector.call[:notable_gems].map { |g| g[:name] }).not_to include("minitest")
    end

    it "keeps it when the Gemfile names it" do
      write_lockfile([ "minitest", "rspec-rails (= 8.0.4)" ])

      expect(introspector.call[:notable_gems].map { |g| g[:name] }).to include("minitest")
    end

    it "keeps it when the app has a test directory" do
      write_lockfile([ "rspec-rails (= 8.0.4)" ])
      FileUtils.mkdir_p(File.join(tmpdir, "test"))

      expect(introspector.call[:notable_gems].map { |g| g[:name] }).to include("minitest")
    end
  end

  # The rails gem depends on sprockets-rails and rails/all loads it up to 7.0.0.alpha2; 7.0.0.rc1 drops both.
  describe "sprockets-rails beside a Rails that may pull it in" do
    def write_app(rails)
      File.write(File.join(tmpdir, "Gemfile.lock"), <<~LOCK)
        GEM
          remote: https://rubygems.org/
          specs:
            rails (#{rails})
              sprockets-rails (>= 2.0.0)
            sprockets-rails (3.4.2)

        DEPENDENCIES
          rails
      LOCK
      FileUtils.mkdir_p(File.join(tmpdir, "config"))
      File.write(File.join(tmpdir, "config/application.rb"), %(require "rails"\nrequire "active_record/railtie"\n))
    end

    it "leaves it out on a 7.0 alpha whose application loads no Sprockets" do
      write_app("7.0.0.alpha2")

      expect(introspector.uses?("sprockets-rails")).to be(false)
    end

    it "keeps it from 7.0.0.rc1, where only another gem pulls it in" do
      write_app("7.0.0.rc1")

      expect(introspector.uses?("sprockets-rails")).to be(true)
    end
  end

  describe "NOTABLE_GEMS" do
    it "flags as an engine only gems it lists" do
      expect(described_class::IN_APP_GEMS - described_class::NOTABLE_GEMS.keys).to be_empty
    end

    it "covers all expected categories" do
      categories = described_class::NOTABLE_GEMS.values.map { |v| v[:category] }.uniq
      expect(categories).to include(:auth, :jobs, :frontend, :api, :database, :testing, :deploy, :monitoring, :admin, :pagination, :search, :forms, :server)
    end

    it "has a note for every gem" do
      described_class::NOTABLE_GEMS.each do |gem_name, info|
        expect(info[:note]).to be_a(String), "Missing note for #{gem_name}"
        expect(info[:note]).not_to be_empty, "Empty note for #{gem_name}"
      end
    end

    it "includes solid_errors under monitoring" do
      entry = described_class::NOTABLE_GEMS["solid_errors"]
      expect(entry).not_to be_nil
      expect(entry[:category]).to eq(:monitoring)
    end

    # trilogy builds a C extension, and `rails new -d mysql` still picks mysql2.
    it "does not call trilogy pure Ruby or the Rails default" do
      expect(described_class::NOTABLE_GEMS["trilogy"][:note]).not_to match(/pure Ruby|default/i)
    end

    # The engine adds no route to the app: the path is wherever the app's routes mount it.
    it "names no mount path for solid_errors" do
      expect(described_class::NOTABLE_GEMS["solid_errors"][:note]).not_to include("/solid_errors")
    end

    # Each of these changes how code in an app is written, and an app built
    # on them read as an app with none of them.
    it "covers the gems that shape an app's architecture" do
      %w[active_interaction paper_trail rack-cors sidekiq-scheduler sidekiq-unique-jobs
         lockbox blind_index neighbor stripe webauthn figaro].each do |name|
        expect(described_class::NOTABLE_GEMS).to have_key(name)
      end
    end

    # notable_gems holds only these gems, so a tool's own list of gem names
    # that are not here can never match.
    it "lists every gem a tool looks for in the notable gems" do
      expect(described_class::AUTHORIZATION_GEMS + %w[pay] - described_class::NOTABLE_GEMS.keys).to be_empty
    end

    it "files every auth gem under authentication or authorization, never both" do
      auth = described_class::NOTABLE_GEMS.select { |_, info| info[:category] == :auth }.keys

      expect(described_class::AUTHENTICATION_GEMS + described_class::AUTHORIZATION_GEMS).to match_array(auth)
    end

    it "ends every note with terminal punctuation" do
      described_class::NOTABLE_GEMS.each do |gem_name, info|
        expect(info[:note]).to match(/[.!?)]\z/), "Note for #{gem_name} is missing terminal punctuation: #{info[:note].inspect}"
      end
    end
  end
end
