# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::SecurityIntrospector do
  let(:introspector) { described_class.new(Rails.application) }

  def deep_values(value)
    case value
    when Hash  then value.values.flat_map { |v| deep_values(v) }
    when Array then value.flat_map { |v| deep_values(v) }
    else [ value ]
    end
  end

  describe "#call" do
    subject(:result) { introspector.call }

    it "returns a Hash without error" do
      expect(result).to be_a(Hash)
      expect(result).not_to have_key(:error)
    end

    it "reports force_ssl as boolean" do
      expect(result[:force_ssl]).to eq(true).or(eq(false))
    end

    it "returns ssl_options as Hash" do
      expect(result[:ssl_options]).to be_a(Hash)
    end

    it "returns host_authorization with :hosts array" do
      expect(result[:host_authorization]).to be_a(Hash)
      expect(result[:host_authorization][:hosts]).to be_an(Array)
    end

    context "when the app sets force_ssl, HSTS and a hosts list" do
      before do
        allow(Rails.application.config).to receive(:force_ssl).and_return(true)
        allow(Rails.application.config).to receive(:ssl_options)
          .and_return({ hsts: { expires: 1.year, subdomains: true, preload: false }, redirect: { status: 308 } })
        allow(Rails.application.config).to receive(:hosts).and_return([ "example.com", ".example.org" ])
        allow(Rails.application.config).to receive(:host_authorization).and_return({ exclude: ->(_request) { true } })
      end

      it "reports force_ssl as set" do
        expect(result[:force_ssl]).to be(true)
      end

      it "reports the HSTS settings and the redirect options" do
        expect(result[:ssl_options]).to eq(
          hsts: { expires: 1.year.to_s, subdomains: true, preload: false },
          redirect: { status: 308 }
        )
      end

      it "reports the allowed hosts and the host_authorization option names" do
        expect(result[:host_authorization]).to eq(hosts: [ "example.com", ".example.org" ], options: [ "exclude" ])
      end
    end

    it "returns content_security_policy with :configured key" do
      expect(result[:content_security_policy]).to be_a(Hash)
      expect(result[:content_security_policy][:configured]).to eq(true).or(eq(false))
    end

    it "returns permissions_policy with :configured key" do
      expect(result[:permissions_policy]).to be_a(Hash)
      expect(result[:permissions_policy][:configured]).to eq(true).or(eq(false))
    end

    it "returns csrf settings as Hash" do
      expect(result[:csrf]).to be_a(Hash)
    end

    it "returns cookies config as Hash" do
      expect(result[:cookies]).to be_a(Hash)
    end

    # Rails 8 ships a lambda as the default same_site. Serialized raw it
    # reaches .ai-context.json as "#<Proc:0x...>" - an address that means
    # nothing to the reader and changes on every boot, so the generated file
    # is rewritten on every run.
    it "describes a callable cookie option instead of inspecting it" do
      allow(Rails.application.config).to receive(:session_options)
        .and_return({ key: "_app_session", same_site: ->(_request) { :lax } })

      cookies = described_class.new(Rails.application).call[:cookies]

      expect(cookies[:same_site]).to eq("[UNAVAILABLE: computed at request time]")
      expect(cookies.to_json).not_to include("#<Proc")
    end

    # A nested callable does not reach the file as an address - ActiveSupport's
    # encoder renders it as `{}`, which reads as an empty setting rather than
    # as one the gem could not state. Assert on the data, not on one encoder's
    # rendering of it.
    it "describes a callable nested inside a cookie option too" do
      allow(Rails.application.config).to receive(:session_options)
        .and_return({ key: "_app_session", domain: { hosts: [ ->(_request) { "example.com" } ] } })

      cookies = described_class.new(Rails.application).call[:cookies]

      expect(deep_values(cookies).grep(Proc)).to be_empty
      expect(deep_values(cookies)).to include("[UNAVAILABLE: computed at request time]")
    end

    it "returns allow_browser as array" do
      expect(result[:allow_browser]).to be_an(Array)
    end

    context "when content_security_policy initializer exists" do
      let(:init_path) { File.join(Rails.root, "config/initializers/content_security_policy.rb") }

      before do
        # The file is written after boot, so the policy it sets is stubbed in.
        allow(Rails.application.config).to receive(:content_security_policy).and_return(ActionDispatch::ContentSecurityPolicy.new)
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          Rails.application.config.content_security_policy do |policy|
            policy.default_src :self, :https
            policy.font_src    :self, :https, :data
            policy.img_src     :self, :https, :data
          end
        RUBY
      end

      after { FileUtils.rm_f(init_path) }

      it "flags CSP as configured and extracts directives" do
        expect(result[:content_security_policy][:configured]).to eq(true)
        expect(result[:content_security_policy][:directives]).to include(
          { directive: "default_src", value: ":self, :https" },
          { directive: "font_src", value: ":self, :https, :data" },
          { directive: "img_src", value: ":self, :https, :data" }
        )
      end

      # The file `rails new` writes, with every line commented out, sets no policy.
      it "does not flag the generator's commented-out CSP file as configured" do
        File.write(init_path, <<~RUBY)
          # Rails.application.configure do
          #   config.content_security_policy do |policy|
          #     policy.default_src :self, :https
          #   end
          # end
        RUBY
        allow(Rails.application.config).to receive(:content_security_policy).and_call_original

        expect(result[:content_security_policy]).to eq(configured: false)
      end

      it "does not call a policy configured that the running app does not hold" do
        File.write(init_path, "if ENV[\"CSP\"]\n  Rails.application.config.content_security_policy { |policy| policy.default_src :self }\nend\n")
        allow(Rails.application.config).to receive(:content_security_policy).and_call_original

        expect(result[:content_security_policy]).to eq(configured: false)
      end

      it "reports a policy set elsewhere without reading directives from the commented-out file" do
        File.write(init_path, "# Rails.application.config.content_security_policy do |policy|\n# end\n")

        expect(result[:content_security_policy]).to eq(configured: true, report_only: false)
      end

      it "takes the policy from config/application.rb when the initializer is commented out" do
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          FileUtils.mkdir_p(File.join(root, "config/initializers"))
          File.write(File.join(root, "config/initializers/content_security_policy.rb"), "# Rails.application.config.content_security_policy do |policy|\n# end\n")
          File.write(File.join(root, "config/application.rb"), "module Shop\n  class Application < Rails::Application\n    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n  end\nend\n")
          app = Struct.new(:root, :config).new(Pathname(root), Rails.application.config)

          csp = described_class.new(app).send(:extract_csp)

          expect(csp).to eq(configured: true, file: "config/application.rb", report_only: false, directives: [ { directive: "default_src", value: ":self" } ])
        end
      end
    end

    context "when the policies are set in config/application.rb and the environment files" do
      def policies(files, report_only: false)
        Dir.mktmpdir do |dir|
          root = File.realpath(dir)
          files.each do |relative, source|
            FileUtils.mkdir_p(File.dirname(File.join(root, relative)))
            File.write(File.join(root, relative), source)
          end
          config = Struct.new(:content_security_policy, :content_security_policy_report_only, :permissions_policy)
                         .new(ActionDispatch::ContentSecurityPolicy.new, report_only, ActionDispatch::PermissionsPolicy.new)
          introspector = described_class.new(Struct.new(:root, :config).new(Pathname(root), config))
          [ introspector.send(:extract_csp), introspector.send(:extract_permissions_policy) ]
        end
      end

      def application(body)
        "module Shop\n  class Application < Rails::Application\n#{body}  end\nend\n"
      end

      def environment(body)
        "Rails.application.configure do\n#{body}end\n"
      end

      let(:running) { "config/environments/#{RailsAiContext.environment_name}.rb" }
      let(:other) { RailsAiContext.environment_name == "production" ? "config/environments/staging.rb" : "config/environments/production.rb" }

      it "reads only the running environment's file, the one Rails loads" do
        csp, = policies({ "config/application.rb" => application("    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n"),
                          running => environment(""),
                          other => environment("  config.content_security_policy do |policy|\n    policy.default_src :none\n  end\n") })

        expect(csp).to eq(configured: true, file: "config/application.rb", report_only: false, directives: [ { directive: "default_src", value: ":self" } ])
      end

      it "takes the running environment's policy over the one config/application.rb set" do
        csp, = policies({ "config/application.rb" => application("    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n"),
                          running => environment("  config.content_security_policy do |policy|\n    policy.default_src :none\n  end\n") })

        expect(csp).to eq(configured: true, file: running, report_only: false, directives: [ { directive: "default_src", value: ":none" } ])
      end

      it "reads each policy's directives from its own block" do
        csp, permissions = policies({ "config/application.rb" => application(
          "    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n" \
          "    config.permissions_policy do |policy|\n      policy.camera :none\n    end\n"
        ) })

        expect(csp[:directives]).to eq([ { directive: "default_src", value: ":self" } ])
        expect(permissions[:directives]).to eq([ { feature: "camera", allowlist: ":none" } ])
      end

      it "reads the last block in a file, which replaces the one before it, by the name the block gives the policy" do
        csp, = policies({ "config/application.rb" => application(
          "    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n" \
          "    config.content_security_policy do |p|\n      p.script_src :none\n    end\n"
        ) })

        expect(csp[:directives]).to eq([ { directive: "script_src", value: ":none" } ])
      end

      context "when a block sits under a condition on the environment" do
        let(:env) { RailsAiContext.environment_name }
        let(:skipped) { env == "production" ? "staging" : "production" }
        let(:allow_self) { "    config.content_security_policy do |policy|\n      policy.default_src :self\n    end\n" }
        let(:self_only) { { configured: true, file: "config/application.rb", report_only: false, directives: [ { directive: "default_src", value: ":self" } ] } }

        def csp_of(body)
          policies({ "config/application.rb" => application(body) }).first
        end

        it "passes over a block whose modifier condition does not hold" do
          expect(csp_of("#{allow_self}    config.content_security_policy { |p| p.default_src :none } if Rails.env.#{skipped}?\n")).to eq(self_only)
        end

        it "reads the block whose modifier condition holds" do
          csp = csp_of("#{allow_self}    config.content_security_policy { |p| p.default_src :none } if Rails.env.#{env}?\n")

          expect(csp[:directives]).to eq([ { directive: "default_src", value: ":none" } ])
          expect(csp).not_to include(:condition)
        end

        {
          "an if whose condition holds" => ->(e, s) { "if Rails.env.#{e}?\n  A\nelse\n  B\nend\n" },
          "the else of an if that does not hold" => ->(e, s) { "if Rails.env.#{s}?\n  B\nelse\n  A\nend\n" },
          "an elsif that holds" => ->(e, s) { "if Rails.env.#{s}?\n  B\nelsif Rails.env.#{e}?\n  A\nelse\n  B\nend\n" },
          "an unless that holds" => ->(e, s) { "unless Rails.env.#{s}?\n  A\nelse\n  B\nend\n" },
          "a case arm that names the environment" => ->(e, s) { "case Rails.env\nwhen \"#{s}\"\n  B\nwhen \"#{e}\", \"other\"\n  A\nelse\n  B\nend\n" },
          "the else of a case whose arms do not name it" => ->(e, s) { "case Rails.env\nwhen \"#{s}\"\n  B\nelse\n  A\nend\n" },
          "the else of a case whose arm is a symbol, which a string never matches" => ->(e, s) { "case Rails.env\nwhen :#{e}\n  B\nelse\n  A\nend\n" },
          "a comparison with the name" => ->(e, s) { "if Rails.env == \"#{e}\" && !(Rails.env == \"#{s}\")\n  A\nend\nB if Rails.env != \"#{e}\"\n" },
          "an in? list" => ->(e, s) { "A if Rails.env.in?(%w[#{e} other])\nB if %w[#{s}].include?(Rails.env)\n" },
          "an && guard" => ->(e, s) { "Rails.env.#{e}? && A\nRails.env.#{s}? && B\n" }
        }.each do |shape, source|
          it "reads the block under #{shape}" do
            body = source.call(env, skipped)
                         .gsub("A", "config.content_security_policy { |p| p.default_src :none }")
                         .gsub("B", "config.content_security_policy { |p| p.default_src :data }")
            csp = csp_of("#{allow_self}#{body}")

            expect(csp[:directives]).to eq([ { directive: "default_src", value: ":none" } ])
          end
        end

        it "says a condition it cannot read is unread, and names the block Rails runs otherwise" do
          csp = csp_of("#{allow_self}    config.content_security_policy { |p| p.default_src :none } if ENV[\"STRICT\"]\n")

          expect(csp).to eq(configured: true, file: "config/application.rb", report_only: false,
                            directives: [ { directive: "default_src", value: ":none" } ],
                            condition: "if ENV[\"STRICT\"]", condition_unread: true, otherwise: self_only.except(:configured, :report_only))
        end

        it "reads the permissions policy's condition the same way" do
          _, permissions = policies({ "config/application.rb" => application(
            "    config.permissions_policy { |p| p.camera :self }\n    config.permissions_policy { |p| p.camera :none } if Rails.env.#{skipped}?\n"
          ) })

          expect(permissions[:directives]).to eq([ { feature: "camera", allowlist: ":self" } ])
        end
      end

      it "reads report_only from the config Rails holds, whichever file sets it" do
        files = { "config/application.rb" => application("    config.content_security_policy_report_only = true\n"),
                  "config/initializers/content_security_policy.rb" => "Rails.application.config.content_security_policy do |policy|\n  policy.default_src :self\nend\n" }

        expect(policies(files, report_only: true).first).to include(file: "config/initializers/content_security_policy.rb", report_only: true)
        expect(policies(files, report_only: false).first).to include(report_only: false)
      end
    end

    context "when permissions_policy initializer exists" do
      let(:init_path) { File.join(Rails.root, "config/initializers/permissions_policy.rb") }

      before do
        # The file is written after boot, so the policy it sets is stubbed in.
        allow(Rails.application.config).to receive(:permissions_policy).and_return(ActionDispatch::PermissionsPolicy.new)
        FileUtils.mkdir_p(File.dirname(init_path))
        File.write(init_path, <<~RUBY)
          Rails.application.config.permissions_policy do |policy|
            policy.camera :none
            policy.geolocation :self, "https://example.com"
          end
        RUBY
      end

      after { FileUtils.rm_f(init_path) }

      it "flags the policy as configured and extracts features" do
        expect(result[:permissions_policy][:configured]).to eq(true)
        expect(result[:permissions_policy][:file]).to eq("config/initializers/permissions_policy.rb")
        expect(result[:permissions_policy][:directives]).to include(
          { feature: "camera", allowlist: ":none" },
          { feature: "geolocation", allowlist: ":self, 'https://example.com'" }
        )
      end

      # The file Rails 7.x `rails new` writes, with every line commented out, sets no policy.
      it "does not flag the generator's commented-out permissions policy file as configured" do
        File.write(init_path, <<~RUBY)
          # Rails.application.config.permissions_policy do |policy|
          #   policy.camera      :none
          #   policy.fullscreen  :self
          # end
        RUBY
        allow(Rails.application.config).to receive(:permissions_policy).and_call_original

        expect(result[:permissions_policy]).to eq(configured: false)
      end

      it "reports a policy set elsewhere without reading features from the commented-out file" do
        File.write(init_path, "# Rails.application.config.permissions_policy do |policy|\n# end\n")

        expect(result[:permissions_policy]).to eq(configured: true)
      end
    end

    context "when a controller calls allow_browser" do
      let(:controller_path) { File.join(Rails.root, "app/controllers/modern_controller.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(controller_path))
        File.write(controller_path, <<~RUBY)
          class ModernController < ApplicationController
            allow_browser versions: :modern
          end
        RUBY
      end

      after { FileUtils.rm_f(controller_path) }

      it "captures the allow_browser call" do
        entry = result[:allow_browser].find { |e| e[:file] == "app/controllers/modern_controller.rb" }
        expect(entry).not_to be_nil
        expect(entry[:args]).to include("versions: :modern")
      end
    end
  end

  describe "controllers in a pack" do
    let(:pack_controller) { File.join(Rails.root, "packs", "billing", "app", "controllers", "invoices_controller.rb") }

    before do
      FileUtils.mkdir_p(File.dirname(pack_controller))
      File.write(pack_controller, "class InvoicesController < ApplicationController\n  allow_browser versions: :modern\nend\n")
    end

    after { FileUtils.rm_rf(File.join(Rails.root, "packs")) }

    it "captures allow_browser from a pack controller" do
      entries = described_class.new(Rails.application).call[:allow_browser]
      expect(entries).to include(file: "packs/billing/app/controllers/invoices_controller.rb", args: "versions: :modern")
    end
  end
end
