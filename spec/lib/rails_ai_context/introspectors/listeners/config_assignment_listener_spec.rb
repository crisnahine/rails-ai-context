# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::Listeners::ConfigAssignmentListener do
  def assignments(source, *roots)
    parse_and_dispatch(source, *roots).select { |r| r[:assignment] }
  end

  it "reads a flat config assignment" do
    results = assignments("config.timeout_in = 30.minutes")

    expect(results.size).to eq(1)
    expect(results.first[:path]).to eq([ :timeout_in ])
    expect(results.first[:source]).to eq("30.minutes")
  end

  it "reads a config_for call off its node: the arguments as written, the file, the env: literal, and a path or env it cannot read" do
    results = assignments(<<~RUBY)
      config.secret_store = config_for(:vault)
      config.api_token_settings = Rails.application.config_for("tokens", env: "production")
      config.x.stripe = config_for(Rails.root.join("config", "stripe.yml"), env: Rails.env)
      config.other = config_for(Rails.root.join(dir, "x.yml"), env: ENV["DEPLOY_ENV"])
      config.rooted = config_for(config.root.join("config", "rooted.yml"))
      config.gem = config_for(Gem.root.join("config", "gem.yml"))
      config.plain = 3
    RUBY

    expect(results.map { |r| r[:config_for] }).to eq([
      { arguments: ":vault", file: "config/vault.yml" },
      { arguments: '"tokens", env: "production"', file: "config/tokens.yml", env: "production" },
      { arguments: 'Rails.root.join("config", "stripe.yml"), env: Rails.env', file: "config/stripe.yml" },
      { arguments: 'Rails.root.join(dir, "x.yml"), env: ENV["DEPLOY_ENV"]', env: :expression },
      { arguments: 'config.root.join("config", "rooted.yml")', file: "config/rooted.yml" },
      { arguments: 'Gem.root.join("config", "gem.yml")' },
      nil
    ])
  end

  it "keeps a heredoc value's body in its source" do
    results = assignments(<<~RUBY)
      config.banner = <<~TXT.squish
        Scheduled maintenance tonight
      TXT
      config.timeout_in = 30.minutes
    RUBY

    expect(results.first[:source]).to eq("<<~TXT.squish\n  Scheduled maintenance tonight\nTXT\n")
  end

  it "reads Klass.name as the class name, and a value constant's .name as unknown" do
    results = assignments("config.job_class = Cron::CleanupJob.name\nconfig.prefix = APP_SETTINGS.name\nconfig.other = Config::APP.name")

    expect(results.map { |r| r[:value] }).to eq([ "Cron::CleanupJob", RailsAiContext::Confidence::INFERRED, RailsAiContext::Confidence::INFERRED ])
  end

  it "reports each element as written, the constant it names or builds, and which are no literal" do
    hit = assignments("config.action_mailer.interceptors = [Admin::Sandbox.new, var, \"audit\"]").first

    expect(hit[:arguments]).to eq([ [ "Admin::Sandbox.new", "var", "audit" ] ])
    expect(hit[:constants]).to eq("Admin::Sandbox.new" => "Admin::Sandbox")
    expect(hit[:computed]).to eq([ "Admin::Sandbox.new", "var" ])
  end

  it "keeps the element facts out of a redacted assignment" do
    hit = assignments("config.secret_key_base = fetch_secret(:key)").first

    expect(hit).not_to include(:arguments, :computed, :constants)
  end

  it "reads self inside an on_load block as that hook's root, and not inside a def" do
    source = <<~RUBY
      ActiveSupport.on_load(:active_record) do
        self.table_name_prefix = "app_"
        def self.helper
          self.ignored = 1
        end
      end
      ActiveSupport.on_load(:action_controller) { self.other = 2 }
      self.outside = 3
    RUBY

    results = assignments(source, "on_load(:active_record)")

    expect(results.map { |r| [ r[:path], r[:value] ] }).to eq([ [ [ :table_name_prefix ], "app_" ] ])
    expect(assignments(source)).to eq([])
  end

  it "reads a rooted ActiveSupport receiver and a block parameter in the on_load hook as its root" do
    source = <<~RUBY
      ::ActiveSupport.on_load(:active_record) { self.table_name_prefix = "x_" }
      ActiveSupport.on_load(:active_record) { |base| base.pluralize_table_names = false }
      ActiveSupport.on_load(:active_record) { _1.primary_key_prefix_type = :table_name }
      ActiveSupport.on_load(:active_record) { it.table_name_suffix = "_y" }
      ActiveSupport.on_load(:active_record) { |(a, b)| a.skipped = 1 }
      ActiveSupport.on_load(:active_record) do |base|
        other = base
        def self.helper(base)
          base.ignored = 1
        end
      end
      base.outside = 3
    RUBY

    results = assignments(source, "on_load(:active_record)")

    expect(results.map { |r| [ r[:path], r[:value] ] }).to eq([ [ [ :table_name_prefix ], "x_" ], [ [ :pluralize_table_names ], false ],
                                                                    [ [ :primary_key_prefix_type ], :table_name ], [ [ :table_name_suffix ], "_y" ] ])
  end

  it "reads neither a class body nor a class_eval block inside the hook as the hook's self" do
    source = <<~RUBY
      ActiveSupport.on_load(:active_record) do
        self.table_name_prefix = "op_"
        Legacy::Record.class_eval do
          self.table_name_suffix = "_bad"
        end
        class Foo
          self.table_name_suffix = "_worse"
        end
        instance_eval { self.pluralize_table_names = false }
      end
    RUBY

    results = assignments(source, "on_load(:active_record)")

    expect(results.map { |r| [ r[:path], r[:value] ] }).to eq([ [ [ :table_name_prefix ], "op_" ], [ [ :pluralize_table_names ], false ] ])
  end

  it "reads a class_eval on the hook's own self, its block param or a root constant as that root" do
    source = <<~RUBY
      ActiveSupport.on_load(:active_record) { self.class_eval { self.table_name_prefix = "ce_" } }
      ActiveSupport.on_load(:active_record) { |base| base.class_eval { self.table_name_suffix = "_ce" } }
      ActiveRecord::Base.class_eval { self.pluralize_table_names = false }
    RUBY

    results = assignments(source, "on_load(:active_record)", "ActiveRecord::Base")

    expect(results.map { |r| [ r[:path], r[:value] ] }).to eq([ [ [ :table_name_prefix ], "ce_" ], [ [ :table_name_suffix ], "_ce" ], [ [ :pluralize_table_names ], false ] ])
  end

  it "binds only the hook's own block param as its root: not a nested block's param of the same name, nor self when the hook yields" do
    source = <<~RUBY
      ::ActiveSupport.on_load(:active_record) do |base|
        base.table_name_prefix = "op_"
        [1].each { |base| base.ignored = 1 }
      end
      ActiveSupport.on_load(:active_record, yield: true) { |base| self.not_base = 1; base.schema_format = :sql }
    RUBY

    results = assignments(source, "on_load(:active_record)")

    expect(results.map { |r| [ r[:path], r[:value] ] }).to eq([ [ [ :table_name_prefix ], "op_" ], [ [ :schema_format ], :sql ] ])
  end

  it "reads the param of a block call it is given as a root, whatever each block names it" do
    source = <<~RUBY
      Apartment.configure do |config|
        config.excluded_models = ["User"]
      end
      ::Apartment.configure { |c| c.tenant_names = ["a"] }
      config.outside = 1
    RUBY

    results = assignments(source, "Apartment.configure")

    expect(results.map { |r| r[:path] }).to eq([ [ :excluded_models ], [ :tenant_names ] ])
  end

  it "names the branch of an assignment under a case arm, an elsif or nested ifs" do
    results = assignments(<<~RUBY)
      case ENV["CACHE"]
      when "redis" then config.cache_store = :redis_cache_store
      else config.cache_store = :null_store
      end
      if Rails.env.local?
        if ENV["X"]
          config.x = 1
        end
      elsif ENV["Y"]
        config.x = 2
      end
    RUBY

    expect(results.map { |r| r[:condition] }).to eq([
      "when ENV[\"CACHE\"] is \"redis\"", "when ENV[\"CACHE\"] is none of \"redis\"",
      "if Rails.env.local? and if ENV[\"X\"]", "unless Rails.env.local? and if ENV[\"Y\"]"
    ])
  end

  it "marks an assignment in the else of an if or unless with the arm it is the else of, and no other" do
    results = assignments(<<~RUBY)
      if a
        unless b
          config.x = 1
        else
          config.x = 2
        end
      end
      if e
        config.w = 1
      elsif f
        config.w = 2
      else
        config.w = 3
      end
      config.y = 1 unless c
      config.y = 2 if c
      case d
      when 1 then config.z = 1
      else config.z = 2
      end
    RUBY

    expect(results.map { |r| [ r[:condition], r[:else_of] ] }).to eq([
      [ "if a and unless b", nil ], [ "if a and if b", nil ],
      [ "if e", nil ], [ "unless e and if f", nil ], [ "unless e and unless f", "unless e and if f" ],
      [ "unless c", nil ], [ "if c", nil ],
      [ "when d is 1", nil ], [ "when d is none of 1", nil ]
    ])
  end

  it "reads a nested config assignment" do
    results = assignments("config.action_mailer.delivery_method = :smtp")

    expect(results.first[:path]).to eq([ :action_mailer, :delivery_method ])
    expect(results.first[:value]).to eq(:smtp)
  end

  it "extracts literal values" do
    results = assignments(<<~RUBY)
      config.maximum_attempts = 5
      config.lock_strategy = :failed_attempts
      config.reconfirmable = true
      config.mailer_sender = "noreply@example.com"
    RUBY

    expect(results.map { |r| [ r[:path].first, r[:value] ] }).to eq([
      [ :maximum_attempts, 5 ],
      [ :lock_strategy, :failed_attempts ],
      [ :reconfirmable, true ],
      [ :mailer_sender, "noreply@example.com" ]
    ])
  end

  # `source` is redacted at emission; `value` sat beside it unredacted, so the
  # property the comment claims - a new reader of this listener is safe
  # without remembering anything - held for one of the two fields.
  it "redacts the evaluated value of a secret-named setting too" do
    results = parse_and_dispatch(<<~RUBY)
      config.secret_key = "s3cr3t"
    RUBY

    expect(results.first[:value]).to eq("[FILTERED]")
    expect(results.first[:source]).to eq('"[FILTERED]"')
  end

  it "filters an encryption key that only its path marks as a secret" do
    results = parse_and_dispatch(<<~RUBY)
      config.active_record.encryption.primary_key = "deadbeef01234567"
    RUBY

    expect(results.first[:value]).to eq("[FILTERED]")
    expect(results.first[:source]).to eq('"[FILTERED]"')
  end

  it "filters a credential nested under an ordinary setting" do
    results = parse_and_dispatch(<<~RUBY)
      config.action_mailer.smtp_settings = { user_name: "app", password: "hunter2" }
    RUBY

    expect(results.first[:value]).to eq(user_name: "app", password: "[FILTERED]")
  end

  it "leaves an ordinary setting's evaluated value alone" do
    results = parse_and_dispatch(<<~RUBY)
      config.eager_load = true
    RUBY

    expect(results.first[:value]).to be(true)
  end

  it "keeps the raw source for values it cannot evaluate" do
    results = assignments("config.password_length = 6..128")

    expect(results.first[:source]).to eq("6..128")
  end

  it "matches a chain rooted deeper than the receiver" do
    results = assignments("Rails.application.config.assets.paths = paths")

    expect(results.first[:path]).to eq([ :assets, :paths ])
  end

  it "matches the app's own config under any name, and no other library's" do
    results = parse_and_dispatch(<<~RUBY)
      MyApp::Application.config.time_zone = "UTC"
      app.config.eager_load = true
      OmniAuth.config.test_mode = true
      OmniAuth.config.mock_auth[:github] = { uid: "1" }
    RUBY

    expect(results.map { |r| r[:path] }).to eq([ [ :time_zone ], [ :eager_load ] ])
  end

  it "records a bare config reference so block sections are visible" do
    results = parse_and_dispatch(<<~RUBY)
      config.jwt do |jwt|
        jwt.secret = "x"
      end
    RUBY

    jwt = results.find { |r| r[:path] == [ :jwt ] }
    expect(jwt[:assignment]).to be false
  end

  it "records a setting written with <<, a call with arguments, an operator or a block" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }.map { |r| [ r[:path], r[:write] ] }
      config.hosts << "x"
      config.action_dispatch.default_headers["X-Frame-Options"] = "DENY"
      config.session_store :cookie_store
      config.filter_parameters += [:pin]
      config.generators do |g|
        g.test_framework :rspec
      end
      config.x == 1
      config.hosts.include?("y")
    RUBY

    expect(writes).to eq([
      [ [ :hosts, :<< ], :call ], [ [ :action_dispatch, :default_headers, :[]= ], :call ], [ [ :session_store ], :call ], [ [ :filter_parameters ], :operator ],
      [ [ :generators ], :block ]
    ])
  end

  it "records a chained << and a write under a rescue modifier" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }.map { |r| r[:path] }
      config.hosts << "a" << "b"
      config.middleware.push("x") rescue nil
    RUBY

    expect(writes).to eq([ [ :hosts, :<< ], [ :middleware, :push ] ])
  end

  it "records a chained << once, with the whole chain as its source and no single value" do
    writes = parse_and_dispatch(%(config.hosts << "a.com" << "b.com"\n)).select { |r| r[:write] }

    expect(writes.map { |r| [ r[:path], r[:value], r[:source] ] }).to eq([ [ %i[hosts <<], nil, %(config.hosts << "a.com" << "b.com") ] ])
  end

  it "reads what a chain takes off config_for by byte offset, after a multibyte name" do
    expect(assignments(%(config.x = config_for("réglages").fetch(:api)\n)).first[:config_for][:read]).to eq(".fetch(:api)")
  end

  it "redacts an element write under a secret-named key" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }
      config.action_mailer.smtp_settings[:password] = "hunter2pass"
      config.x.stripe.store(:secret_key, "plainvalue")
      config.x.stripe.store(:region, "eu")
    RUBY

    expect(writes.map { |r| r[:source] }).to eq([ "[FILTERED]", "[FILTERED]", %(config.x.stripe.store(:region, "eu")) ])
  end

  it "redacts a one-argument write to a secret-named setting" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }
      config.x.mail.password << "hunter2pass"
      config.x.secret_token.concat("plainvalue")
    RUBY

    expect(writes.map { |r| [ r[:value], r[:source] ] }).to eq([ %w[[FILTERED] [FILTERED]], %w[[FILTERED] [FILTERED]] ])
  end

  it "redacts an operator write to a secret-named setting and keeps a policy value" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }
      config.x.api_key ||= "sk_plain"
      config.x.secret_token += "tokplain"
      config.x.region ||= "eu"
      config.x.api_key ||= nil
    RUBY

    expect(writes.map { |r| r[:source] }).to eq(
      [ "[FILTERED]", "[FILTERED]", %(config.x.region ||= "eu"), "config.x.api_key ||= nil" ]
    )
  end

  it "redacts a write through an index read under a secret-named key" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }
      config.x.mail["password"] << "pw2"
      config.x.api_key["primary"] << "sk"
      config.x.mail["smtp"]["password"] << "pw"
      config.x.mail["smtp"].password = "pw"
      config.x.mail["host"] << "smtp"
    RUBY

    expect(writes.map { |r| [ r[:value], r[:source] ] }).to eq(
      [ *Array.new(4) { %w[[FILTERED] [FILTERED]] }, [ "smtp", %(config.x.mail["host"] << "smtp") ] ]
    )
  end

  it "records a write through an index read as a write of the indexed setting" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }.map { |r| r[:path] }
      config.paths["config/routes.rb"] << "config/extra_routes.rb"
      config.paths["app/views"].unshift "custom/views"
    RUBY

    expect(writes).to eq([ [ :paths, :<< ], [ :paths, :unshift ] ])
  end

  it "reads a call whose value is used, not run as a statement, as a read" do
    writes = parse_and_dispatch(<<~RUBY).select { |r| r[:write] }.map { |r| r[:path] }
      local_secret_path = config.root.join("tmp/local_secret.txt")
      config.paths["db/migrate"] << config.root.join("db/native").to_s if ENV["NATIVE"]
      File.read(config.root.join("VERSION"))
    RUBY

    expect(writes).to eq([ [ :paths, :<< ] ])
  end

  it "ignores a method parameter that happens to be named config" do
    results = parse_and_dispatch(<<~RUBY)
      module PostgreSQLEarlyExtensions
        def initialize(config)
          config = config.dup
          config[:prepared_statements] = false
          super
        end
      end
      Devise.setup do |config|
        config.timeout_in = 5
      end
    RUBY

    expect(results.map { |r| r[:path] }).to eq([ [ :timeout_in ] ])
  end

  it "ignores assignments on other receivers" do
    expect(assignments("settings.timeout_in = 5")).to be_empty
  end

  it "accepts a custom root name" do
    results = assignments("setup.timeout_in = 5", :setup)

    expect(results.first[:path]).to eq([ :timeout_in ])
  end

  it "reports line locations" do
    results = assignments("\nconfig.timeout_in = 5")

    expect(results.first[:location]).to eq(2)
  end
end
