# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::AuthIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  describe "#call" do
    subject(:result) { introspector.call }

    it "does not return an error" do
      expect(result).not_to have_key(:error)
    end

    context "when the source walk raises" do
      before { allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk_source).and_raise(ArgumentError, "boom") }

      it "scans the models and app/controllers once each" do
        scan = RailsAiContext::Introspectors::SourceScan
        allow(scan).to receive(:paths).and_call_original
        expect(scan).to receive(:model_paths).once.and_call_original
        expect(scan).to receive(:paths).with(anything, hash_including(kind: "app/controllers")).once.and_call_original

        expect(result[:devise_modules_per_model]).to eq({})
      end
    end

    it "returns authentication as a hash" do
      expect(result[:authentication]).to be_a(Hash)
    end

    it "returns authorization as a hash" do
      expect(result[:authorization]).to be_a(Hash)
    end

    it "returns security as a hash" do
      expect(result[:security]).to be_a(Hash)
    end

    it "returns empty auth when no auth framework present" do
      expect(result[:authentication][:devise]).to be_nil
      expect(result[:authentication][:rails_auth]).to be_nil
    end

    it "returns empty authorization when no policies" do
      expect(result[:authorization][:pundit]).to be_nil
      expect(result[:authorization][:cancancan]).to be_nil
    end

    context "with Devise settings in the initializer" do
      let(:devise_init) { File.join(Rails.root, "config/initializers/devise.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(devise_init))
        File.write(devise_init, <<~RUBY)
          Devise.setup do |config|
            config.timeout_in = 30.minutes
            config.lock_strategy = :failed_attempts
            config.maximum_attempts =
              5
            config.unlock_strategy = :time
            config.password_length = 6..128
            config.mailer_sender = "noreply@example.com"
          end
        RUBY
      end

      after { FileUtils.rm_f(devise_init) }

      it "reads the settings from the assignment nodes" do
        expect(result[:authentication][:devise_settings]).to eq(
          timeout_in: "30.minutes",
          lock_strategy: "failed_attempts",
          maximum_attempts: 5,
          unlock_strategy: "time",
          password_length: "6..128"
        )
      end
    end

    context "with has_secure_password in a model" do
      let(:fixture_model) { File.join(Rails.root, "app/models/account.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Account < ApplicationRecord
            has_secure_password
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects has_secure_password with model name" do
        expect(result[:authentication][:has_secure_password]).to include("Account")
      end
    end

    # A named attribute (`has_secure_password :six_digit_code`) hashes a code or token, not the login password.
    context "with a named has_secure_password" do
      let(:models_dir) { File.join(Rails.root, "app/models") }

      before do
        File.write(File.join(models_dir, "email_code.rb"), <<~RUBY)
          class EmailCode < ApplicationRecord
            has_secure_password :six_digit_code, validations: false
          end
        RUBY
        File.write(File.join(models_dir, "account.rb"), <<~RUBY)
          class Account < ApplicationRecord
            has_secure_password
            has_secure_password :recovery_password
          end
        RUBY
      end

      after { %w[email_code.rb account.rb].each { |f| FileUtils.rm_f(File.join(models_dir, f)) } }

      it "counts only the default password as password authentication" do
        expect(result[:authentication][:has_secure_password]).to include("Account")
        expect(result[:authentication][:has_secure_password]).not_to include("EmailCode")
      end

      it "lists the named attributes on their own" do
        expect(result[:authentication][:secure_password_digests]).to include(
          "EmailCode" => [ "six_digit_code" ], "Account" => [ "recovery_password" ]
        )
      end
    end

    # One class can be written in several files (app/models and a pack); a file without the macro must not hide it.
    context "with a has_secure_password class reopened in a pack" do
      let(:files) do
        { "app/models/vault.rb" => "class Vault < ApplicationRecord\n  has_secure_password\n  has_secure_password :recovery_code\nend\n",
          "packs/billing/app/models/vault.rb" => "class Vault < ApplicationRecord\n  def extra; end\nend\n" }
      end

      before do
        files.each do |path, body|
          full = File.join(Rails.root, path)
          FileUtils.mkdir_p(File.dirname(full))
          File.write(full, body)
        end
      end

      after do
        files.each_key { |path| FileUtils.rm_f(File.join(Rails.root, path)) }
        FileUtils.rm_rf(File.join(Rails.root, "packs"))
      end

      it "keeps the password and digest from the file that declares them" do
        expect(result[:authentication][:has_secure_password]).to include("Vault")
        expect(result[:authentication][:secure_password_digests]).to include("Vault" => [ "recovery_code" ])
      end
    end

    # A nested class's macros are its own.
    context "with a has_secure_password in a nested class" do
      let(:fixture_model) { File.join(Rails.root, "app/models/locker.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Locker < ApplicationRecord
            has_secure_password :recovery_password

            class Token < ApplicationRecord
              has_secure_password :code
            end
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "does not credit the nested class's digest to the outer model" do
        expect(result[:authentication][:secure_password_digests]["Locker"]).to eq([ "recovery_password" ])
      end
    end

    context "with a Devise model in a pack that names omniauth providers" do
      it "lists the providers" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "packs/accounts/app/models"))
          File.write(File.join(root, "packs/accounts/app/models/member.rb"),
                     "class Member < ApplicationRecord\n  devise :omniauthable, omniauth_providers: [:github]\nend\n")

          authn = described_class.new(RailsAiContext::StaticApp.new(root)).call[:authentication]

          expect(authn[:omniauth_providers]).to eq([ "github" ])
        end
      end
    end

    context "with Devise in a model" do
      let(:fixture_model) { File.join(Rails.root, "app/models/admin.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Admin < ApplicationRecord
            devise :database_authenticatable, :registerable, :recoverable
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "detects Devise models with modules" do
        devise_entry = result[:authentication][:devise]&.find { |d| d[:model] == "Admin" }
        expect(devise_entry).not_to be_nil
        expect(devise_entry[:matches].first).to include("database_authenticatable")
      end
    end

    context "with a policies directory and no pundit in the lockfile" do
      let(:policies_dir) { File.join(Rails.root, "app/policies") }

      before do
        FileUtils.mkdir_p(policies_dir)
        File.write(File.join(policies_dir, "post_policy.rb"), "class PostPolicy; end")
      end

      after { FileUtils.rm_rf(policies_dir) }

      it "names the policy classes without calling them Pundit" do
        expect(result[:authorization][:policies]).to include("PostPolicy")
        expect(result[:authorization][:pundit]).to be_nil
      end
    end

    context "with policies and pundit in the lockfile" do
      it "names Pundit" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "app/policies"))
          File.write(File.join(root, "app/policies/post_policy.rb"), "class PostPolicy; end")
          File.write(File.join(root, "Gemfile.lock"), <<~LOCK)
            GEM
              remote: https://rubygems.org/
              specs:
                pundit (2.4.0)

            DEPENDENCIES
              pundit
          LOCK

          authz = described_class.new(RailsAiContext::StaticApp.new(root)).call[:authorization]

          expect(authz[:pundit]).to eq([ "PostPolicy" ])
          expect(authz[:policies]).to be_nil
        end
      end
    end

    context "with policies only in a pack" do
      it "names them although the app has no app/policies" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "packs/billing/app/policies"))
          File.write(File.join(root, "packs/billing/app/policies/invoice_policy.rb"), "class InvoicePolicy; end")
          File.write(File.join(root, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    pundit (2.4.0)\n\nDEPENDENCIES\n  pundit\n")

          authz = described_class.new(RailsAiContext::StaticApp.new(root)).call[:authorization]

          expect(authz[:pundit]).to eq([ "InvoicePolicy" ])
        end
      end
    end

    # An app can keep it in config/initializers/rack-cors.rb, which the api
    # section already reads; the two sections name one file.
    it "finds the CORS initializer the api section reads" do
      Dir.mktmpdir do |dir|
        root = File.realpath(dir)
        FileUtils.mkdir_p(File.join(root, "config/initializers"))
        File.write(File.join(root, "config/initializers/rack-cors.rb"), <<~RUBY)
          Rails.application.config.middleware.insert_before 0, Rack::Cors do
            allow { origins "*" }
          end
        RUBY
        File.write(File.join(root, "Gemfile.lock"), <<~LOCK)
          GEM
            remote: https://rubygems.org/
            specs:
              rack-cors (2.0.2)

          DEPENDENCIES
            rack-cors
        LOCK
        app = RailsAiContext::StaticApp.new(root)

        expect(RailsAiContext::Introspectors::ApiIntrospector.new(app).static_call[:cors_config]).to include(file: "config/initializers/rack-cors.rb")
        expect(described_class.new(app).call[:security][:cors]).to eq(configured: true)
      end
    end

    # The generator's cors.rb ships commented out, and a file named for CORS
    # may configure something else: neither configures CORS in either section.
    it "calls CORS configured only when the api section reads a configuration" do
      [ "# Rails.application.config.middleware.insert_before 0, Rack::Cors do\n#   allow { origins \"*\" }\n# end\n",
        "CORS_ORIGINS = %w[a b].freeze\n" ].each do |body|
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "config/initializers"))
          File.write(File.join(root, "config/initializers/cors.rb"), body)
          File.write(File.join(root, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n    rack-cors (2.0.2)\n")

          expect(described_class.new(RailsAiContext::StaticApp.new(root)).call[:security][:cors]).to eq(configured: false)
        end
      end
    end

    context "with an Ability class and no cancancan in the lockfile" do
      let(:ability_path) { File.join(Rails.root, "app/models/ability.rb") }

      before { File.write(ability_path, "class Ability; end") }

      after { FileUtils.rm_f(ability_path) }

      it "names the file without calling it CanCanCan" do
        expect(result[:authorization][:ability_class]).to eq("app/models/ability.rb")
        expect(result[:authorization][:cancancan]).to be_nil
      end
    end

    context "with policies in a namespace directory" do
      let(:policies_dir) { File.join(Rails.root, "app/policies") }

      before do
        FileUtils.mkdir_p(File.join(policies_dir, "admin"))
        File.write(File.join(policies_dir, "collection_policy.rb"), "class CollectionPolicy; end")
        File.write(File.join(policies_dir, "status_policy.rb"), "class StatusPolicy; end")
        File.write(File.join(policies_dir, "admin", "collection_policy.rb"), "class Admin::CollectionPolicy; end")
        File.write(File.join(policies_dir, "admin", "status_policy.rb"), "class Admin::StatusPolicy; end")
      end

      after { FileUtils.rm_rf(policies_dir) }

      it "keeps the namespace in the constant name" do
        expect(result[:authorization][:policies]).to include("Admin::CollectionPolicy", "Admin::StatusPolicy")
      end

      it "still lists the top-level policy of the same base name" do
        expect(result[:authorization][:policies]).to include("CollectionPolicy", "StatusPolicy")
      end

      it "does not report one name twice for two different classes" do
        policies = result[:authorization][:policies]
        expect(policies.uniq.size).to eq(policies.size)
      end

      it "leaves out a file whose own constant is a module, even one nesting a class" do
        File.write(File.join(policies_dir, "authorizer.rb"), "module Authorizer\n  def self.for(user) = user\n\n  class RoleBasedQueries\n  end\nend\n")

        expect(result[:authorization][:policies]).not_to include("Authorizer")
        expect(result[:authorization][:policies]).to include("CollectionPolicy")
      end

      it "handles a namespace nested more than one level deep" do
        FileUtils.mkdir_p(File.join(policies_dir, "admin", "reports"))
        File.write(File.join(policies_dir, "admin", "reports", "note_policy.rb"), "class Admin::Reports::NotePolicy; end")

        expect(result[:authorization][:policies]).to include("Admin::Reports::NotePolicy")
      end
    end

    context "with CSP initializer" do
      let(:csp_file) { File.join(Rails.root, "config/initializers/content_security_policy.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(csp_file))
        File.write(csp_file, "Rails.application.configure do\n  config.content_security_policy do |policy|\n    policy.default_src :self\n  end\nend\n")
      end

      after { FileUtils.rm_f(csp_file) }

      it "detects CSP" do
        expect(result[:security][:csp]).to be true
      end

      # The generator writes the file with every line commented out.
      it "does not call a commented-out policy CSP" do
        File.write(csp_file, "# Rails.application.configure do\n#   config.content_security_policy do |policy|\n#     policy.default_src :self, :https\n#   end\n# end\n")

        expect(result[:security]).not_to have_key(:csp)
      end

      it "detects a policy config/application.rb sets beside the commented-out file" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "config/initializers"))
          File.write(File.join(root, "config/initializers/content_security_policy.rb"), "# Rails.application.config.content_security_policy do |policy|\n# end\n")
          File.write(File.join(root, "config/application.rb"), "module Shop\n  class Application < Rails::Application\n    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n  end\nend\n")

          expect(described_class.new(RailsAiContext::StaticApp.new(root)).call[:security]).to eq(csp: true)
        end
      end

      it "reads only the environment file of the environment the answer is for" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "config/environments"))
          File.write(File.join(root, "config/environments/production.rb"), "Rails.application.configure do\n  config.content_security_policy do |policy|\n    policy.default_src :self\n  end\nend\n")
          static = described_class.new(RailsAiContext::StaticApp.new(root))

          allow(RailsAiContext).to receive(:environment_name).and_return("development")
          expect(static.call[:security]).not_to have_key(:csp)

          allow(RailsAiContext).to receive(:environment_name).and_return("production")
          expect(static.call[:security]).to eq(csp: true)
        end
      end
    end

    it "returns devise_modules_per_model as a hash" do
      expect(result[:devise_modules_per_model]).to be_a(Hash)
    end

    context "with Devise modules in a model" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Member < ApplicationRecord
            devise :database_authenticatable, :registerable, :recoverable,
                   :rememberable, :validatable
          end
        RUBY
      end

      after { FileUtils.rm_f(fixture_model) }

      it "extracts Devise modules per model" do
        modules = result[:devise_modules_per_model]["Member"]
        expect(modules).to include("database_authenticatable", "registerable", "recoverable", "rememberable", "validatable")
      end
    end

    context "with a Devise module in a concern's prepended block" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }
      let(:fixture_concern) { File.join(Rails.root, "app/models/trackish.rb") }

      before do
        File.write(fixture_model, "class Member < ApplicationRecord\n  devise :database_authenticatable\n  include Trackish\nend\n")
        File.write(fixture_concern, "module Trackish\n  extend ActiveSupport::Concern\n\n  prepended do\n    devise :trackable\n  end\nend\n")
      end

      after { FileUtils.rm_f([ fixture_model, fixture_concern ]) }

      # ActiveSupport::Concern runs a prepended block only on prepend.
      it "leaves out what the block runs only for a class that prepends the concern" do
        expect(result[:devise_modules_per_model]["Member"]).to eq(%w[database_authenticatable])
      end
    end

    context "with a Devise module added by a module the concern nests and includes" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }
      let(:fixture_concern) { File.join(Rails.root, "app/models/lockdown.rb") }

      before do
        File.write(fixture_model, "class Member < ApplicationRecord\n  devise :database_authenticatable\n  include Lockdown\nend\n")
        File.write(fixture_concern, <<~RUBY)
          module Lockdown
            extend ActiveSupport::Concern
            module Devisey
              extend ActiveSupport::Concern
              included { devise :lockable }
            end
            module Unused
              extend ActiveSupport::Concern
              included { devise :confirmable }
            end
            include Devisey
            included { devise :trackable }
          end
        RUBY
      end

      after { FileUtils.rm_f([ fixture_model, fixture_concern ]) }

      # Booted: Member.devise_modules is [:database_authenticatable, :lockable, :trackable].
      it "lists the included module's modules and not the nested one's it never includes" do
        expect(result[:devise_modules_per_model]["Member"]).to contain_exactly("database_authenticatable", "lockable", "trackable")
      end
    end

    context "with a Devise module added by a top-level concern the concern includes" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }
      let(:fixture_concern) { File.join(Rails.root, "app/models/secured.rb") }
      let(:fixture_included) { File.join(Rails.root, "app/models/lockable_member.rb") }

      before do
        File.write(fixture_model, "class Member < ApplicationRecord\n  devise :database_authenticatable\n  include Secured\nend\n")
        File.write(fixture_concern, "module Secured\n  extend ActiveSupport::Concern\n  include LockableMember\nend\n")
        File.write(fixture_included, "module LockableMember\n  extend ActiveSupport::Concern\n  included { devise :lockable }\nend\n")
      end

      after { FileUtils.rm_f([ fixture_model, fixture_concern, fixture_included ]) }

      # Ruby: Member.ancestors holds LockableMember, whose included block runs on Member.
      it "lists the included concern's modules" do
        expect(result[:devise_modules_per_model]["Member"]).to contain_exactly("database_authenticatable", "lockable")
      end
    end

    context "with a Devise module added by a nested module that shares a top-level concern's name" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }
      let(:fixture_concern) { File.join(Rails.root, "app/models/guarded.rb") }
      let(:fixture_homonym) { File.join(Rails.root, "app/models/trackers.rb") }

      before do
        File.write(fixture_model, "class Member < ApplicationRecord\n  devise :database_authenticatable\n  include Guarded\nend\n")
        File.write(fixture_homonym, "module Trackers\n  extend ActiveSupport::Concern\n  included { devise :confirmable }\nend\n")
        File.write(fixture_concern, <<~RUBY)
          module Guarded
            extend ActiveSupport::Concern
            module Trackers
              extend ActiveSupport::Concern
              included { devise :timeoutable }
            end
            include Trackers
          end
        RUBY
      end

      after { FileUtils.rm_f([ fixture_model, fixture_concern, fixture_homonym ]) }

      # Ruby: Member.ancestors holds Guarded::Trackers, never the top-level Trackers.
      it "lists the nested module's modules" do
        expect(result[:devise_modules_per_model]["Member"]).to contain_exactly("database_authenticatable", "timeoutable")
      end
    end

    context "with a Devise module added by a concern's included block" do
      let(:fixture_model) { File.join(Rails.root, "app/models/member.rb") }
      let(:fixture_concern) { File.join(Rails.root, "app/models/member_omniauthable.rb") }

      before do
        File.write(fixture_model, <<~RUBY)
          class Member < ApplicationRecord
            include MemberOmniauthable
            devise :registerable
          end
        RUBY
        File.write(fixture_concern, <<~RUBY)
          module MemberOmniauthable
            extend ActiveSupport::Concern

            included do
              devise :omniauthable
              devise :pam_authenticatable if ENV["PAM_ENABLED"] == "true"
            end
          end
        RUBY
      end

      after { FileUtils.rm_f([ fixture_model, fixture_concern ]) }

      it "lists the concern's unconditional modules with the model's own" do
        expect(result[:devise_modules_per_model]["Member"]).to eq(%w[registerable omniauthable])
      end

      it "walks a concern once however many devise models include it" do
        second = File.join(Rails.root, "app/models/guest_member.rb")
        File.write(second, "class GuestMember < ApplicationRecord\n  include MemberOmniauthable\n  devise :registerable\nend\n")
        walks = 0
        allow(RailsAiContext::Introspectors::SourceIntrospector).to receive(:walk_dispatch).and_wrap_original do |original, parsed, map|
          walks += 1 if map.key?(:mixins) && parsed.source.source.start_with?("module MemberOmniauthable")
          original.call(parsed, map)
        end

        per_model = result[:devise_modules_per_model]
        expect(per_model.values_at("Member", "GuestMember")).to eq([ %w[registerable omniauthable] ] * 2)
        expect(walks).to eq(1)
      ensure
        FileUtils.rm_f(second)
      end
    end

    context "with no Devise models" do
      it "returns empty hash for devise_modules_per_model" do
        expect(result[:devise_modules_per_model]).to eq({})
      end
    end

    describe "token_auth" do
      it "returns a hash with token auth keys" do
        expect(result[:token_auth]).to be_a(Hash)
        expect(result[:token_auth]).to have_key(:devise_jwt)
        expect(result[:token_auth]).to have_key(:doorkeeper)
        expect(result[:token_auth]).to have_key(:http_token_auth)
      end

      it "returns devise_jwt as not detected when gem is absent" do
        expect(result[:token_auth][:devise_jwt]).to eq({ detected: false })
      end

      it "returns doorkeeper as nil when gem is absent" do
        expect(result[:token_auth][:doorkeeper]).to be_nil
      end

      it "returns empty array for http_token_auth when no controllers use it" do
        expect(result[:token_auth][:http_token_auth]).to eq([])
      end

      context "with devise-jwt gem and initializer" do
        let(:lock_path) { File.join(Rails.root, "Gemfile.lock") }
        let(:devise_init) { File.join(Rails.root, "config/initializers/devise.rb") }

        before do
          File.write(lock_path, <<~LOCK)
            GEM
              remote: https://rubygems.org/
              specs:
                devise-jwt (0.11.0)

            PLATFORMS
              ruby
          LOCK
          FileUtils.mkdir_p(File.dirname(devise_init))
          File.write(devise_init, <<~RUBY)
            Devise.setup do |config|
              config.jwt do |jwt|
                jwt.secret = Rails.application.credentials.devise_jwt_secret_key!
              end
            end
          RUBY
        end

        after do
          FileUtils.rm_f(lock_path)
          FileUtils.rm_f(devise_init)
        end

        it "detects devise-jwt with jwt configuration" do
          expect(result[:token_auth][:devise_jwt]).to eq({ detected: true, jwt_configured: true })
        end
      end

      context "with doorkeeper gem and initializer" do
        let(:lock_path) { File.join(Rails.root, "Gemfile.lock") }
        let(:doorkeeper_init) { File.join(Rails.root, "config/initializers/doorkeeper.rb") }

        before do
          File.write(lock_path, <<~LOCK)
            GEM
              remote: https://rubygems.org/
              specs:
                doorkeeper (5.6.0)

            PLATFORMS
              ruby
          LOCK
          FileUtils.mkdir_p(File.dirname(doorkeeper_init))
          File.write(doorkeeper_init, <<~RUBY)
            Doorkeeper.configure do
              grant_flows %w[authorization_code client_credentials]
              access_token_expires_in 2.hours
            end
          RUBY
        end

        after do
          FileUtils.rm_f(lock_path)
          FileUtils.rm_f(doorkeeper_init)
        end

        it "detects doorkeeper with grant_flows and expiration" do
          dk = result[:token_auth][:doorkeeper]
          expect(dk[:detected]).to be true
          expect(dk[:grant_flows]).to eq(%w[authorization_code client_credentials])
          expect(dk[:access_token_expires_in]).to eq("2.hours")
        end
      end

      context "with http token auth in a controller" do
        let(:controller_file) { File.join(Rails.root, "app/controllers/api_tokens_controller.rb") }

        before do
          File.write(controller_file, <<~RUBY)
            class ApiTokensController < ApplicationController
              before_action :authenticate

              private

              def authenticate
                authenticate_or_request_with_http_token do |token|
                  ApiToken.find_by(token: token)
                end
              end
            end
          RUBY
        end

        after { FileUtils.rm_f(controller_file) }

        it "detects controllers using HTTP token auth" do
          expect(result[:token_auth][:http_token_auth]).to include("app/controllers/api_tokens_controller.rb")
        end
      end
    end

    describe "Rails 8 built-in auth depth" do
      let(:session_model)         { File.join(Rails.root, "app/models/session.rb") }
      let(:current_model)         { File.join(Rails.root, "app/models/current.rb") }
      let(:auth_concern)          { File.join(Rails.root, "app/controllers/concerns/authentication.rb") }
      let(:sessions_controller)   { File.join(Rails.root, "app/controllers/sessions_controller.rb") }
      let(:passwords_controller)  { File.join(Rails.root, "app/controllers/passwords_controller.rb") }
      let(:public_controller)     { File.join(Rails.root, "app/controllers/public_controller.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(auth_concern))
        File.write(session_model, "class Session < ApplicationRecord; end")
        File.write(current_model, "class Current < ActiveSupport::CurrentAttributes; end")
        File.write(auth_concern, "module Authentication; extend ActiveSupport::Concern; end")
        File.write(sessions_controller, "class SessionsController < ApplicationController; end")
        File.write(passwords_controller, "class PasswordsController < ApplicationController; end")
        File.write(public_controller, <<~RUBY)
          class PublicController < ApplicationController
            allow_unauthenticated_access only: %i[index show]
          end
        RUBY
      end

      after do
        [ session_model, current_model, auth_concern, sessions_controller, passwords_controller, public_controller ].each do |f|
          FileUtils.rm_f(f)
        end
      end

      it "detects Rails 8 auth as a hash with full depth" do
        rails_auth = result[:authentication][:rails_auth]
        expect(rails_auth).to be_a(Hash)
        expect(rails_auth[:detected]).to eq(true)
        expect(rails_auth[:authentication_concern]).to eq("app/controllers/concerns/authentication.rb")
        expect(rails_auth[:sessions_controller]).to eq("app/controllers/sessions_controller.rb")
        expect(rails_auth[:passwords_controller]).to eq("app/controllers/passwords_controller.rb")
      end

      it "lists controllers with allow_unauthenticated_access including scope" do
        unauth = result[:authentication][:rails_auth][:allow_unauthenticated_access]
        expect(unauth).to be_an(Array)
        public_entry = unauth.find { |h| h[:file] == "app/controllers/public_controller.rb" }
        expect(public_entry).not_to be_nil
        expect(public_entry[:scope]).to include("only:")
        expect(public_entry[:scope]).to include("index")
      end
    end

    describe "Rails 8 auth - edge cases for allow_unauthenticated_access" do
      let(:session_model)  { File.join(Rails.root, "app/models/session.rb") }
      let(:current_model)  { File.join(Rails.root, "app/models/current.rb") }
      let(:multi_ctrl)     { File.join(Rails.root, "app/controllers/multi_controller.rb") }
      let(:except_ctrl)    { File.join(Rails.root, "app/controllers/except_controller.rb") }
      let(:bare_ctrl)      { File.join(Rails.root, "app/controllers/bare_controller.rb") }
      let(:commented_ctrl) { File.join(Rails.root, "app/controllers/commented_controller.rb") }

      before do
        File.write(session_model, "class Session < ApplicationRecord; end")
        File.write(current_model, "class Current < ActiveSupport::CurrentAttributes; end")

        File.write(multi_ctrl, <<~RUBY)
          class MultiController < ApplicationController
            allow_unauthenticated_access only: %i[index]
            allow_unauthenticated_access except: %i[destroy]
          end
        RUBY

        File.write(except_ctrl, <<~RUBY)
          class ExceptController < ApplicationController
            allow_unauthenticated_access except: %i[secret_action]
          end
        RUBY

        File.write(bare_ctrl, <<~RUBY)
          class BareController < ApplicationController
            allow_unauthenticated_access
          end
        RUBY

        File.write(commented_ctrl, <<~RUBY)
          class CommentedController < ApplicationController
            allow_unauthenticated_access only: %i[index] # legacy public action
          end
        RUBY
      end

      after do
        [ session_model, current_model, multi_ctrl, except_ctrl, bare_ctrl, commented_ctrl ].each do |f|
          FileUtils.rm_f(f)
        end
      end

      it "yields ONE entry per allow_unauthenticated_access declaration in the same file" do
        unauth  = result[:authentication][:rails_auth][:allow_unauthenticated_access]
        entries = unauth.select { |h| h[:file] == "app/controllers/multi_controller.rb" }
        expect(entries.size).to eq(2)
        expect(entries.map { |h| h[:scope] }).to include(
          a_string_starting_with("only:"),
          a_string_starting_with("except:")
        )
      end

      it "captures the except: scope" do
        unauth = result[:authentication][:rails_auth][:allow_unauthenticated_access]
        entry  = unauth.find { |h| h[:file] == "app/controllers/except_controller.rb" }
        expect(entry).not_to be_nil
        expect(entry[:scope]).to start_with("except:")
        expect(entry[:scope]).to include("secret_action")
      end

      it "uses 'all actions' fallback when no scope is given" do
        unauth = result[:authentication][:rails_auth][:allow_unauthenticated_access]
        entry  = unauth.find { |h| h[:file] == "app/controllers/bare_controller.rb" }
        expect(entry).not_to be_nil
        expect(entry[:scope]).to eq("all actions")
      end

      it "strips trailing line comments from the captured scope" do
        unauth = result[:authentication][:rails_auth][:allow_unauthenticated_access]
        entry  = unauth.find { |h| h[:file] == "app/controllers/commented_controller.rb" }
        expect(entry).not_to be_nil
        expect(entry[:scope]).not_to include("legacy public action")
        expect(entry[:scope]).not_to include("#")
        expect(entry[:scope]).to include("only:")
      end
    end
  end

  describe "Rodauth and Action Policy" do
    it "reads the Rodauth auth class and the Action Policy policies" do
      Dir.mktmpdir do |dir|
        root = File.realpath(dir)
        FileUtils.mkdir_p(File.join(root, "app/misc"))
        FileUtils.mkdir_p(File.join(root, "app/policies"))
        File.write(File.join(root, "app/misc/rodauth_main.rb"), <<~RUBY)
          class RodauthMain < Rodauth::Rails::Auth
            configure do
              enable :login
            end
          end
        RUBY
        File.write(File.join(root, "app/misc/rodauth_app.rb"), "class RodauthApp < Rodauth::Rails::App\nend\n")
        File.write(File.join(root, "app/policies/application_policy.rb"), "class ApplicationPolicy < ActionPolicy::Base\nend\n")
        File.write(File.join(root, "Gemfile.lock"), <<~LOCK)
          GEM
            remote: https://rubygems.org/
            specs:
              action_policy (0.7.7)
              rodauth-rails (2.2.2)

          DEPENDENCIES
            action_policy
            rodauth-rails
        LOCK

        result = described_class.new(RailsAiContext::StaticApp.new(root)).call

        expect(result[:authentication][:rodauth]).to eq(classes: [ "RodauthMain" ])
        expect(result[:authorization]).to eq(action_policy: [ "ApplicationPolicy" ])
      end
    end
  end

  describe "#gem_present?" do
    around { |example| Dir.mktmpdir { |dir| @root = dir; example.run } }

    def introspect(lock)
      File.write(File.join(@root, "Gemfile.lock"), lock)
      described_class.new(double("app", root: @root))
    end

    it "sees a gem in the GIT section" do
      lock = <<~LOCK
        GIT
          remote: https://github.com/heartcombo/devise.git
          revision: 0123456789abcdef0123456789abcdef01234567
          specs:
            devise (4.9.4)
      LOCK
      expect(introspect(lock).send(:gem_present?, "devise")).to be(true)
    end

    it "does not match a longer gem name that starts with the query" do
      lock = <<~LOCK
        GEM
          remote: https://rubygems.org/
          specs:
            devise-two-factor (5.0.0)
      LOCK
      expect(introspect(lock).send(:gem_present?, "devise")).to be(false)
    end
  end

  describe "Devise models keyed by declared name" do
    subject(:result) { described_class.new(RailsAiContext::StaticApp.new(IntrospectedFixture::ROOT)).call }

    it "keeps Admin::User apart from User" do
      per_model = result[:devise_modules_per_model]
      expect(per_model["User"]).to eq(%w[database_authenticatable registerable])
      expect(per_model["Admin::User"]).to eq(%w[database_authenticatable])
    end

    it "lists both models under authentication.devise" do
      expect(result[:authentication][:devise].map { |d| d[:model] }).to include("User", "Admin::User")
    end
  end

  describe "controllers in a pack" do
    let(:pack_controller) { File.join(Rails.root, "packs", "billing", "app", "controllers", "invoices_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(pack_controller))
      File.write(pack_controller, <<~RUBY)
        class InvoicesController < ApplicationController
          before_action :authenticate

          def authenticate
            authenticate_or_request_with_http_token { |token, _| token == "x" }
          end
        end
      RUBY
    end

    after { FileUtils.rm_rf(File.join(Rails.root, "packs")) }

    it "reports token auth from a pack controller" do
      result = described_class.new(Rails.application).call
      expect(result[:token_auth][:http_token_auth]).to include("packs/billing/app/controllers/invoices_controller.rb")
    end
  end
end
