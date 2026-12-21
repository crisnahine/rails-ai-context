# frozen_string_literal: true

require "spec_helper"
require "open3"

RSpec.describe RailsAiContext::Redaction do
  # The class body reads SafePath's placeholder list, so the file has to load on its own.
  it "loads with a bare require, outside the gem's autoloader" do
    lib = File.expand_path("../../../lib", __dir__)
    script = 'require "rails_ai_context/redaction"; ' \
             'print RailsAiContext::Redaction.redact_source_line("  encryption_key: #{"3b" * 20}", path: "x.yml.dist")'
    out, err, status = Open3.capture3(RbConfig.ruby, "-I", lib, "-e", script)

    expect([ status.success?, err ]).to eq([ true, "" ])
    expect(out).to eq("  encryption_key: [FILTERED]")
  end

  # What the read tools emit is source an agent will edit, so only a string
  # literal is ever a value here: one under a secret-named key, or one shaped
  # like a credential. Code is never rewritten. Every value below is fake.
  describe ".redact_source_line" do
    def redact(line, path: nil)
      described_class.redact_source_line(line, path: path)
    end

    let(:jwt) { "eyJhbGciOiJub25lIn0.eyJzdWIiOiIxMjM0NTY3ODkwIn0." }
    let(:random) { "q8Zr2LmX0vB7tYp4Wk1Nd6Hs3Jf9Gc5E" }

    it "filters a literal under a secret-named key, in every shape" do
      expect(redact(%(password = "hunter2x"))).to eq(%(password = "[FILTERED]"))
      expect(redact(%(  api_key: 'abc123def'))).to eq(%(  api_key: '[FILTERED]'))
      expect(redact(%("api_key" => 'abc123def'))).to eq(%("api_key" => '[FILTERED]'))
      expect(redact(%(SECRET_TOKEN = "abc12345"))).to eq(%(SECRET_TOKEN = "[FILTERED]"))
      expect(redact(%(secret_key_base: "0f0f0f0f"), path: "config/x.yml")).to eq(%(secret_key_base: "[FILTERED]"))
    end

    # BUNDLE_<HOST> is where Bundler reads a gem server's credentials, as rails_get_env filters it.
    it "filters a gem server credential Bundler reads, in every place one is set" do
      expect(redact("ENV BUNDLE_GEMS__EXAMPLE__COM=abcd1234:efgh5678")).to eq("ENV BUNDLE_GEMS__EXAMPLE__COM=[FILTERED]")
      expect(redact(%(BUNDLE_GEMS__EXAMPLE__COM: "abcd1234:efgh5678"), path: ".bundle/config"))
        .to eq(%(BUNDLE_GEMS__EXAMPLE__COM: "[FILTERED]"))
      expect(redact(%(ENV["BUNDLE_ENTERPRISE__EXAMPLE___GEMS__COM"] = "deploy:t0ken9x"))).to eq(%(ENV["BUNDLE_ENTERPRISE__EXAMPLE___GEMS__COM"] = "[FILTERED]"))
      expect(redact("RUN bundle config set gems.example.com abcd1234:efgh5678")).to eq("RUN bundle config set gems.example.com [FILTERED]")
      expect(redact("bundle config --global enterprise.example-gems.com deploy:t0ken9x")).to eq("bundle config --global enterprise.example-gems.com [FILTERED]")
      expect(redact("BUNDLE_GEM__EXAMPLE__IO=abcd1234:efgh5678")).to eq("BUNDLE_GEM__EXAMPLE__IO=[FILTERED]")
    end

    it "filters a quoted gem server credential whole, whatever characters its password holds" do
      creds = %w[1a2b3c4d 5e6f7a8b].join(":")
      host = %w[BUNDLE_GEMS EXAMPLE COM].join("__")
      [
        [ %(RUN bundle config --global gems.example.com "#{creds}"), "Dockerfile", %(RUN bundle config --global gems.example.com "[FILTERED]") ],
        [ %(RUN bundle config --global gems.example.com '#{creds}'), "Dockerfile", %(RUN bundle config --global gems.example.com '[FILTERED]') ],
        [ %(      run: bundle config set gems.example.com "#{creds}"), ".github/workflows/ci.yml", %(      run: bundle config set gems.example.com "[FILTERED]") ],
        [ %(bundle config set gems.example.com "deploy:pa ss;w0rd"), "bin/setup", %(bundle config set gems.example.com "[FILTERED]") ],
        [ %(#{host}: "deploy:pa,ss9w0rd"), ".bundle/config", %(#{host}: "[FILTERED]") ],
        [ %(ENV["#{host}"] = "deploy:p;ass9w0rd"), "config/boot.rb", %(ENV["#{host}"] = "[FILTERED]") ],
        [ %(ENV["#{host}"] = "deploy:p\\"ass) + %(w0rd"), "config/boot.rb", %(ENV["#{host}"] = "[FILTERED]") ],
        [ %(export #{host}="deploy:pass w0rd"), "bin/setup", %(export #{host}="[FILTERED]") ],
        [ %(export #{host}='deploy:pa}ss w0rd'), "bin/setup", %(export #{host}='[FILTERED]') ],
        [ "#{host}=deploy:pa)ss,w0rd", ".env", "#{host}=[FILTERED]" ],
        [ "#{host}: deploy:pa,ss)w0rd", ".bundle/config", "#{host}: [FILTERED]" ],
        [ "#{host}: 'deploy:it''s9w0rd'", ".bundle/config", "#{host}: '[FILTERED]'" ],
        [ "export #{host}='deploy:a'\\''b9w0rd'", "bin/setup", "export #{host}='[FILTERED]'" ],
        [ "bundle config set gems.example.com 'deploy:a'\\''b9w0rd'", "bin/setup", "bundle config set gems.example.com '[FILTERED]'" ],
        [ %(export #{host}="deploy:a"'b'"c9"), "bin/setup", %(export #{host}="[FILTERED]") ],
        [ %(ENV["#{host}"] = 'deploy:pw9'.freeze), "config/boot.rb", %(ENV["#{host}"] = '[FILTERED]'.freeze) ],
        [ %({"#{host}":"deploy:pw9","other":"x"}), "x.json", %({"#{host}":"[FILTERED]","other":"x"}) ]
      ].each { |line, path, filtered| expect(redact(line, path: path)).to eq(filtered), line }
      [ %(bundle config set gems.example.com "${GEM_SERVER_CREDS}"), %({ "#{host}" => ENV.fetch("CREDS"), x: 1 }),
        %(ENV["#{host}"] = "") ]
        .each { |line| expect(redact(line)).to eq(line), line }
    end

    it "filters a gem.* setting with a value unless it is one bundle gem reads" do
      creds = %w[abcd1234 efgh5678].join(":")
      [ "BUNDLE_GEM__INTERNAL=#{creds}", "BUNDLE_GEM__LOCAL=#{creds}", "BUNDLE_GEM__PUSH_KEY=#{creds}" ]
        .each { |line| expect(redact(line)).to eq(line.sub(creds, "[FILTERED]")), line }
      expect(redact("bundle config set gem.corp #{creds}")).to eq("bundle config set gem.corp [FILTERED]")
      expect(redact("ENV BUNDLE_GEM__LAN #{creds}", path: "Dockerfile")).to eq("ENV BUNDLE_GEM__LAN [FILTERED]")
      expect(described_class.env_value("BUNDLE_GEM__INTERNAL", creds)).to eq("[FILTERED]")
      %w[changelog coc mit bundle ci github_username linter rubocop test].each do |setting|
        expect(redact("bundle config set gem.#{setting} rspec")).to eq("bundle config set gem.#{setting} rspec"), setting
        expect(redact("BUNDLE_GEM__#{setting.upcase}=rspec")).to eq("BUNDLE_GEM__#{setting.upcase}=rspec"), setting
        expect(described_class.env_value("BUNDLE_GEM__#{setting.upcase}", "github")).to eq("github"), setting
      end
    end

    it "reads a lowercase env instruction only in a Docker build file" do
      token = %w[q1w2e3r4 t5y6u7i8o9].join
      %w[Dockerfile Containerfile app/Dockerfile.prod Dockerfile.prod.arm64 Dockerfile-dev Dockerfile_prod docker/web.dockerfile
         Web.Dockerfile Containerfile.ci Containerfile-dev Containerfile_prod Web.Containerfile ci/web.containerfile].each do |path|
        expect(redact("env API_TOKEN #{token}", path: path)).to eq("env API_TOKEN [FILTERED]"), path
      end
      %w[bin/setup.sh lib/tasks/env.rake config/deploy.rb Dockerfiles/README.md MyDockerfile bin/Dockerfilelint
         lib/dockerfile_parser.rb spec/dockerfile_spec.rb lib/containerfile-lint.rb lib/dockerfile.rb docs/Dockerfile.md
         app/javascript/dockerfile_editor.ts lib/templates/Dockerfile.tt].each do |path|
        expect(redact("env API_TOKEN #{token}", path: path)).to eq("env API_TOKEN #{token}"), path
      end
      expect(redact("ENV API_TOKEN #{token}", path: "ci/build.yml")).to eq("ENV API_TOKEN [FILTERED]")
    end

    it "judges a legacy ENV line by its value's first word, in any case, and keeps a variable reference" do
      token = %w[q1w2e3r4 t5y6u7i8o9].join
      expect(redact("  ENV API_TOKEN #{token} # comment", path: "Dockerfile")).to eq("  ENV API_TOKEN [FILTERED]")
      expect(redact("env API_TOKEN #{token}", path: "Dockerfile")).to eq("env API_TOKEN [FILTERED]")
      [ "ENV API_KEY $API_KEY", "ENV API_KEY ${API_KEY}", "env API_KEY $API_KEY # from the build arg" ]
        .each { |line| expect(redact(line, path: "Dockerfile")).to eq(line) }
    end

    it "filters a Dockerfile's legacy ENV form, with no = between the name and the value, as the = form is" do
      expect(redact("ENV BUNDLE_GEMS__EXAMPLE__COM abcd1234:efgh5678", path: "Dockerfile")).to eq("ENV BUNDLE_GEMS__EXAMPLE__COM [FILTERED]")
      expect(redact("ENV API_TOKEN q1w2e3r4t5y6u7i8o9", path: "Dockerfile")).to eq("ENV API_TOKEN [FILTERED]")
      expect(redact(%(ENV DATABASE_PASSWORD "hunter2hunter2"), path: "Dockerfile")).to eq(%(ENV DATABASE_PASSWORD "[FILTERED]"))
      [ "ENV RAILS_ENV production", "ENV PATH /usr/local/bundle/bin:$PATH", "ENV LANG C.UTF-8",
        "ENV BUNDLE_GEMS__EXAMPLE__COM ${GEM_SERVER_CREDS}", "ENV BUNDLE_WITHOUT development:test" ]
        .each { |line| expect(redact(line, path: "Dockerfile")).to eq(line) }
    end

    it "keeps a Bundler setting that holds no credential" do
      expect(redact("BUNDLE_BUILD__NOKOGIRI=--use-system-libraries")).to eq("BUNDLE_BUILD__NOKOGIRI=--use-system-libraries")
      expect(redact("BUNDLE_WITHOUT=development:test")).to eq("BUNDLE_WITHOUT=development:test")
      expect(redact("bundle config set build.nokogiri --use-system-libraries")).to eq("bundle config set build.nokogiri --use-system-libraries")
      expect(redact("bundle config set path vendor/bundle")).to eq("bundle config set path vendor/bundle")
      expect(redact("bundle config gem.coc true")).to eq("bundle config gem.coc true")
      expect(redact("BUNDLE_GEM__TEST=rspec")).to eq("BUNDLE_GEM__TEST=rspec")
      expect(redact("ENV BUNDLE_GEMS__EXAMPLE__COM=${GEM_SERVER_CREDS}")).to eq("ENV BUNDLE_GEMS__EXAMPLE__COM=${GEM_SERVER_CREDS}")
      expect(redact(%(ENV["BUNDLE_GEMS__EXAMPLE__COM"] = ENV.fetch("GEM_SERVER_CREDS")))).to eq(%(ENV["BUNDLE_GEMS__EXAMPLE__COM"] = ENV.fetch("GEM_SERVER_CREDS")))
    end

    it "filters a key written as a URL's user, as Bundler copies a git source into the lock" do
      token = "0123456789abcdef" * 2 + "01234567"
      expect(redact(%(gem "billing", git: "https://#{token}@github.com/shop/billing.git")))
        .to eq(%(gem "billing", git: "https://[FILTERED]@github.com/shop/billing.git"))
      expect(redact("  remote: https://#{token}@github.com/shop/billing.git", path: "Gemfile.lock"))
        .to eq("  remote: https://[FILTERED]@github.com/shop/billing.git")
      expect(redact(%(gem "billing", git: "https://git@github.com/shop/billing.git"))).to eq(%(gem "billing", git: "https://git@github.com/shop/billing.git"))
      expect(redact("ssh://deploy@example.com/repo.git")).to eq("ssh://deploy@example.com/repo.git")
      expect(redact("https://x7Kp2mQ9vL4nR8sT3wY6@github.com/shop/billing.git")).to eq("https://[FILTERED]@github.com/shop/billing.git")
    end

    it "reads a URL user as a name only when it is one case on each side of one group of at most four digits" do
      { "appuser2024production" => true, "DEPLOY2024WORKER" => true, "deploy7worker" => true,
        "GEMFURYTOKEN1234567" => false, "companydeploytoken2024x9" => false, "1234567890abcdefghij" => false,
        "appuser20245production" => false, "deployWORKER2024abcd" => false,
        "deployment2024WORKERS" => true, "DEPLOYMENT2024workers" => true, "deploy_bot" => true }.each do |user, shown|
        expected = shown ? "https://#{user}@gem.example.io/acct/" : "https://[FILTERED]@gem.example.io/acct/"
        expect(redact("https://#{user}@gem.example.io/acct/")).to eq(expected), user
      end
    end

    # Ruby 3.1 has no match cache: two star groups sharing `_` cost the square of the run.
    it "reads a long URL user in linear time", :cpu_timed do
      user = ("_" * 60_000) + %w[abcdefgh 12345678].join
      seconds = cpu_seconds { expect(redact("https://#{user}@gem.example.io/")).to eq("https://[FILTERED]@gem.example.io/") }
      expect(seconds).to be < 0.5
    end

    it "reads a long run of capitals, spaces after a mapping's name or in a key body, a comment word with or without digits, or key markers in linear time", :cpu_timed do
      inputs = [
        -> { described_class.redact_source_line(%(API_KEY = "#{'A' * 60_000}")) },
        -> { described_class.redact_source_lines([ "password: #{' ' * 60_000}!", "  value: x" ], path: "config/app.yml") },
        -> { described_class.redact_source_lines([ "-----BEGIN RSA PRIVATE KEY-----", "#{' ' * 60_000}!" ]) },
        -> { described_class.redact_log_line("SELECT 'x' /* #{'a' * 60_000} */") },
        -> { described_class.redact_log_line("SELECT 'x' /* #{'1a' * 30_000} */") },
        -> { described_class.redact_source_line(%(k = "#{%w[-----BEGIN \ RSA\ PRIVATE\ KEY-----].join * 8_000}")) }
      ]
      inputs.each_with_index { |run, index| expect(cpu_seconds(&run)).to be < 0.5, "input #{index}" }
    end

    it "leaves an ordinary user name in a URL, digits and all" do
      expect(redact(%(url = "postgres://appuser2024production@db.internal/app"))).to eq(%(url = "postgres://appuser2024production@db.internal/app"))
      expect(redact("redis://DEPLOY2024WORKER@cache.internal:6379")).to eq("redis://DEPLOY2024WORKER@cache.internal:6379")
    end

    it "reads a file's kind from its extension in any case" do
      expect(redact("Authorization: Basic dXNlcjpwYXNz", path: "log/test.LOG")).to eq("Authorization: [FILTERED]")
      expect(redact("  password: hunter2hunter2", path: "config/settings.YML")).to eq("  password: [FILTERED]")
      expect(described_class.redact_source_lines([ %(  "API_TOKEN": {), %(    "value": "hunter2hunter2"), "  }" ], path: "config/secrets.JSON"))
        .to eq([ %(  "API_TOKEN": {), %(    "value": "[FILTERED]"), "  }" ])
    end

    it "filters a log file's line as rails_read_logs does, a rotated log's too" do
      expect(redact("Authorization: Basic dXNlcjpwYXNz")).to eq("Authorization: Basic dXNlcjpwYXNz")
      expect(redact("Authorization: Basic dXNlcjpwYXNz", path: "log/development.log")).to eq("Authorization: [FILTERED]")
      expect(redact("Authorization: Bearer abc123def456ghi", path: "log/production.log.1")).to eq("Authorization: [FILTERED]")
      expect(redact("Authorization: Bearer abc123", path: "log/production.log-20261001")).to eq("Authorization: [FILTERED]")
      expect(redact("Authorization: Bearer abc123", path: "log/production.log.old")).to eq("Authorization: [FILTERED]")
      expect(redact("Authorization: Bearer abc123", path: "log/production.log.bak")).to eq("Authorization: [FILTERED]")
      expect(redact("Authorization: Bearer abc123", path: "log/production.log-2026-10-01")).to eq("Authorization: [FILTERED]")
    end

    # A secret need not mix letters and digits; under a secret-named key a
    # plain literal is filtered unless it is clearly something else.
    # A setter on a receiver is the Rails way to set most secrets, and the name
    # after a dot is still the key.
    it "filters a literal assigned through a setter" do
      [
        %(config.secret_key_base = 'a1b2c3d4e5f6a7b8'),
        %(Devise.secret_key = 'a1b2c3d4e5f6a7b8'),
        %(config.pepper = 'a1b2c3d4e5f6a7b8'),
        %(config.api_key = 'a1b2c3d4e5f6a7b8'),
        %(Twilio.auth_token = 'a1b2c3d4e5f6a7b8'),
        %(user.password = 'a1b2c3d4e5f6a7b8'),
        %(Rails.application.credentials.secret_key_base = 'a1b2c3d4e5f6a7b8')
      ].each { |line| expect(redact(line)).to eq(line.sub(/'[^']*'\z/, "'[FILTERED]'")) }
    end

    # `your-api-key` is a placeholder; `enterprise...` only starts with `enter`.
    it "reads a placeholder prefix only as a whole word" do
      expect(redact(%(api_key: "enterprise9f8e7d6c"))).to eq(%(api_key: "[FILTERED]"))
      expect(redact(%(api_key: "changelog2026ab"))).to eq(%(api_key: "[FILTERED]"))
      expect(redact(%(api_key: "your-api-key"))).to eq(%(api_key: "your-api-key"))
      expect(redact(%(api_key: "change_me_later"))).to eq(%(api_key: "change_me_later"))
    end

    # Seed and spec passwords are often six or seven characters, and a PIN is
    # four: under a password-type key four is enough. Other secret keys keep
    # eight, so `credentials: 'include'` stays.
    it "filters a short literal under a password-type key" do
      expect(redact(%(password: 'hunter2'))).to eq(%(password: '[FILTERED]'))
      expect(redact(%(user.passwd = "s3cr3t"))).to eq(%(user.passwd = "[FILTERED]"))
      expect(redact(%(pin: "8392"))).to eq(%(pin: "[FILTERED]"))
      # A passphrase is words, so a space does not make it a message.
      expect(redact(%(passphrase: "open sesame"))).to eq(%(passphrase: "[FILTERED]"))
      expect(redact(%(pass: 'letmein'))).to eq(%(pass: '[FILTERED]'))
      expect(redact(%(password: 'abc'))).to eq(%(password: 'abc'))
      expect(redact(%(credentials: 'include'))).to eq(%(credentials: 'include'))
      expect(redact(%(pinned: 'yes please'))).to eq(%(pinned: 'yes please'))
    end

    # An app password is shown as four groups of four letters, and pasted into smtp_settings that way.
    it "filters an app password written in four groups under a secret key" do
      expect(redact(%(  password: "abcd efgh ijkl mnop",), path: "config/initializers/mail.rb")).to eq(%(  password: "[FILTERED]",))
      expect(described_class.env_value("SMTP_PASSWORD", "abcd efgh ijkl mnop")).to eq("[FILTERED]")
      expect(redact(%(password_hint: "type four words here"))).to eq(%(password_hint: "type four words here"))
      expect(redact(%(password: "must be long enough"))).to eq(%(password: "must be long enough"))
      expect(redact(%(title: "abcd efgh ijkl mnop"))).to eq(%(title: "abcd efgh ijkl mnop"))
    end

    # A licence key, a card-shaped token and an all-capitals secret are not
    # versions or env names, and under a password key a word-joined value is
    # the password a seed file writes.
    it "filters a secret that only resembles a version, an env name or a name" do
      expect(redact(%(api_key: "ABCD-EFGH-IJKL-MNOP"))).to eq(%(api_key: "[FILTERED]"))
      expect(redact(%(token = "1234-5678-9012-3456"))).to eq(%(token = "[FILTERED]"))
      expect(redact("secret: ABCDEFGH_IJKLMNOP", path: "config/x.yml")).to eq("secret: [FILTERED]")
      expect(redact(%(password: "admin_password"))).to eq(%(password: "[FILTERED]"))
      [
        %(token_version: "v2-3"),
        %(api_key_released: "2.4.1"),
        %(API_KEY_ENV = "_FORUM_API"),
        %(sign_in_token: 'sign_in_token')
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    # Shell, Dockerfile, compose and env files write a secret unquoted, as
    # `NAME=value` with no space around the `=`; Ruby never does.
    it "filters an unquoted NAME=value secret" do
      hex = "3b" * 20
      expect(redact("APP_SECRET_TOKEN=#{hex}", path: "docker/secrets.env")).to eq("APP_SECRET_TOKEN=[FILTERED]")
      expect(redact("      - SECRET_KEY_BASE=#{hex}", path: "docker-compose.yml")).to eq("      - SECRET_KEY_BASE=[FILTERED]")
      expect(redact("ENV SECRET_KEY_BASE=#{hex} RAILS_ENV=production", path: "Dockerfile"))
        .to eq("ENV SECRET_KEY_BASE=[FILTERED] RAILS_ENV=production")
      expect(redact("export STRIPE_SECRET_KEY=sk9f8e7d6c5b4a", path: "bin/setup")).to eq("export STRIPE_SECRET_KEY=[FILTERED]")
      expect(redact("DB_PASSWORD=hunter2 \\", path: "Dockerfile")).to eq("DB_PASSWORD=[FILTERED] \\")
      expect(redact("API_KEYS=k1aaaa9,k2bbbb9", path: ".env")).to eq("API_KEYS=[FILTERED]")
    end

    it "replaces only the value of a NAME=value inside a string, URL or comment" do
      jwt = "pk.#{"eyJ1Ijoiam9obiJ9" * 3}.Xk2mQ9pLw7Rt"
      expect(redact(%Q~L.tileLayer('https://api.mapbox.com/tiles/{z}/{x}/{y}?access_token=#{jwt}', {~))
        .to eq(%Q~L.tileLayer('https://api.mapbox.com/tiles/{z}/{x}/{y}?access_token=[FILTERED]', {~)
      expect(redact(%Q(get "/api?token=#{jwt}&page=2", params: {})))
        .to eq(%Q(get "/api?token=[FILTERED]&page=2", params: {}))
      expect(redact(%Q(#     - "ELASTIC_PASSWORD=Xk2mQ9pLw7Rt # the user is elastic"), path: "docker-compose.yml"))
        .to eq(%Q(#     - "ELASTIC_PASSWORD=[FILTERED] # the user is elastic"))
      expect(redact(%Q('Crypto-Key' => 'salt=Xk2mQ9pLw7RtZ4;p256ecdsa=abc',)))
        .to eq(%Q('Crypto-Key' => 'salt=[FILTERED];p256ecdsa=abc',))
    end

    # A flag is the same `NAME=value` after a dash, and so is a name joined to
    # the word before it by one.
    it "filters the value of a secret-named flag" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        "mysql -u root --password=#{v}" => "mysql -u root --password=[FILTERED]",
        %(bin/rails runner "x" -- --token=#{v}) => %(bin/rails runner "x" -- --token=[FILTERED]),
        "redis-server --requirepass=#{v} --port 6380" => "redis-server --requirepass=[FILTERED] --port 6380",
        "export REDIS_MASTERAUTH=#{v}" => "export REDIS_MASTERAUTH=[FILTERED]",
        %(sql = "FAKE-SQLI-LINE-api_key=#{v}") => %(sql = "FAKE-SQLI-LINE-api_key=[FILTERED]"),
        "curl https://api.example.com/v1?x-api-key=#{v}" => "curl https://api.example.com/v1?x-api-key=[FILTERED]"
      }.each { |line, want| expect(redact(line, path: "bin/setup")).to eq(want) }
    end

    # A flag's own placeholder, an attribute and a regex that names the flag
    # (ActiveRecord's own filter_sensitive_args) are not a flag's value.
    it "leaves a flag placeholder, an attribute or a regex that names a flag byte for byte" do
      [
        %(opts.on("--token=TOKEN")),
        %(opts.on("-p", "--password=PASSWORD", "Database password")),
        "bin/deploy --api-key=KEY --password=$DB_PASSWORD --token=<token>",
        %(<div data-token=csrf-token data-pin=<%= pin %>>),
        %(args.map { |arg| arg.to_s.sub(/\\A--password=.+/m, filtered) }),
        %(line.sub(/password=.+/m, "password=[x]").gsub(/token=.*?&/, "")),
        %(cmd = "pg_dump --password=\#{password}")
      ].each { |line| expect(redact(line, path: "bin/setup")).to eq(line) }
    end

    # Redis takes a setting's value as the next word, and so do most CLIs a flag's.
    it "filters a secret flag's value given as the next word" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        "redis: redis-server --requirepass #{v} --port 6380" => "redis: redis-server --requirepass [FILTERED] --port 6380",
        "    command: redis-server --masterauth #{v}" => "    command: redis-server --masterauth [FILTERED]",
        "mongosh --username admin --password #{v}" => "mongosh --username admin --password [FILTERED]",
        "ci-runner register --registration-token #{v}" => "ci-runner register --registration-token [FILTERED]",
        "docker login --username ci --password #{v} registry.example.com" =>
          "docker login --username ci --password [FILTERED] registry.example.com",
        %(system("redis-server --requirepass #{v}")) => %(system("redis-server --requirepass [FILTERED]")),
        "bin/setup --api-key #{'q7Wz9xKp' * 3}" => "bin/setup --api-key [FILTERED]"
      }.each { |line, want| expect(redact(line, path: "bin/setup")).to eq(want) }
    end

    # Prose names a flag the same way, and a help line spells a flag's metavariable after it.
    it "leaves a word, a metavariable, a variable or a flag after a secret flag byte for byte" do
      [
        "Pass the --password option to set it, or --token followed by yours.",
        "the --secret argument is required; --password-length 12 sets the minimum",
        "Run bin/deploy --token TOKEN --password PASS --api-key KEY123",
        "bin/deploy --token <token> --password $DB_PASSWORD --secret %SECRET% --pin #{'{'}pin}",
        %(opts.on("-p", "--password PASS", "Database password")),
        %(system("redis-server", "--requirepass", password)),
        %(cmd = "pg_dump --password \#{password}"),
        %(redis-server --requirepass "$REDIS_PASSWORD" --masterauth '${MASTER_AUTH}'),
        "docker login --username ci --password-stdin < token.txt",
        "bin/rails runner x --token-ttl 3600 --password-min 8 --pin 1",
        "kamal deploy --secret-file /run/secrets/app2 --password --verbose",
        "redis-server --requirepass [FILTERED]"
      ].each { |line| expect(redact(line, path: "bin/setup")).to eq(line) }
    end

    # Postgres reads PGPASSWORD, mysql MYSQL_PWD and redis-cli REDISCLI_AUTH, and a
    # name may be joined to a long password word as Postgres's is.
    it "filters a client's password variable and a password word with a name joined on" do
      v = "Xk2mQ9pLw7Rt"
      {
        "      PGPASSWORD: #{v}" => "      PGPASSWORD: [FILTERED]",
        "      MYSQL_PWD: #{v}" => "      MYSQL_PWD: [FILTERED]",
        "      REDISCLI_AUTH: #{v}" => "      REDISCLI_AUTH: [FILTERED]"
      }.each { |line, want| expect(redact(line, path: "docker-compose.yml")).to eq(want) }
      {
        "worker: PGPASSWORD=#{v} bundle exec sidekiq" => "worker: PGPASSWORD=[FILTERED] bundle exec sidekiq",
        "export MYSQL_PWD=#{v}" => "export MYSQL_PWD=[FILTERED]",
        %(ENV["PGPASSWORD"] = "#{v}") => %(ENV["PGPASSWORD"] = "[FILTERED]"),
        %(config.x.dbpassword = "#{v}") => %(config.x.dbpassword = "[FILTERED]"),
        %(const userPassword = "hunter22") => %(const userPassword = "[FILTERED]"),
        %(  sshPassphrase: "open sesame") => %(  sshPassphrase: "[FILTERED]")
      }.each { |line, want| expect(redact(line, path: "bin/setup")).to eq(want) }
    end

    # Only a long password word takes a name joined on: `bypass` and `spin` are words of their own.
    it "leaves a word that only ends in a short password word, or names a file or a directory, byte for byte" do
      [
        %(bypass = "maintenance_mode_2"),
        %(compass = "north-north-west1"),
        %(spin = "fast12345"),
        %(passwordless = "magiclink2024abc"),
        %(resetPasswordPath: "/users/password/new"),
        %(confirmPassword: ""),
        "PGPASSFILE=/home/app/.pgpass",
        "PWD=/app2",
        "cd \"$(dirname \"$0\")\" && echo $PWD"
      ].each { |line| expect(redact(line, path: "bin/setup")).to eq(line) }
    end

    # As KEYISH_NAME reads `apiKey`.
    it "filters a literal under a camel-cased secret or token name" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        %(const accessToken = "#{v}") => %(const accessToken = "[FILTERED]"),
        %(  clientSecret: "#{v}",) => %(  clientSecret: "[FILTERED]",),
        %({"accessToken":"#{v}","refreshToken":"#{v}","tokenType":"bearer"}) =>
          %({"accessToken":"[FILTERED]","refreshToken":"[FILTERED]","tokenType":"bearer"}),
        "  webhookSecret: #{v}" => "  webhookSecret: [FILTERED]",
        "curl https://api.example.com/cb?accessToken=#{v}" => "curl https://api.example.com/cb?accessToken=[FILTERED]"
      }.each { |line, want| expect(redact(line, path: "config/x.yml")).to eq(want) }
    end

    # The secret's word need not end a camel-cased name, as it need not end a snake-cased one.
    it "filters a literal under a camel-cased name with a secret's word inside it" do
      aws = "wJalr#{'XUtnFEMI/K7MDENG'}/bPxRfiCY#{'EXAMPLEKEY'}"
      expect(redact(%(  secretAccessKey: "#{aws}",))).to eq(%(  secretAccessKey: "[FILTERED]",))
      expect(redact(%(const jwtSecretKey = "my-super-secret-jwt-key-2024"))).to eq(%(const jwtSecretKey = "[FILTERED]"))
    end

    it "filters a secret flag's quoted value as it does a bare one" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        "mongosh --password '#{v}'" => "mongosh --password '[FILTERED]'",
        %(docker login --password "#{v}" ghcr.io) => %(docker login --password "[FILTERED]" ghcr.io),
        %(    command: redis-server --requirepass "#{v}") => %(    command: redis-server --requirepass "[FILTERED]")
      }.each { |line, want| expect(redact(line, path: "bin/setup")).to eq(want) }
    end

    # A switch that takes no value, a path, a file's or an id's name, a list of
    # settings, a switch's value and a key's own name say where a secret is, or
    # nothing about one.
    it "leaves what a flag or a name points at, rather than holds, byte for byte" do
      [
        "psql --no-password app_test2",
        "ssh-add --private-key ~/.ssh/id_ed25519 && deploy --private-key ./keys/deploy2.pem --private-key keys/deploy2.pem",
        "x --token-file tmp/token1.txt --secret-file config/secrets2.env",
        "aws secretsmanager get-secret-value --secret-id arn:aws:secretsmanager:us-east-1:123456789012:secret:prod/db-AbCdEf",
        "docker buildx build --secret id=github_token2,env=GITHUB_TOKEN .",
        %(fetch("/settings?showPassword=false")),
        "ONEPASSWORD_VAULT=Production ONEPASSWORD_ACCOUNT=myteam.1password.com",
        %({ currentPassword: "current_password", newPassword: "new_password" }),
        %(tokenType: "bearer_token_value")
      ].each { |line| expect(redact(line, path: "bin/setup")).to eq(line) }
    end

    it "leaves a camel-cased name that holds no secret, or a word that only ends in one, byte for byte" do
      [
        %(tokenizer = "whitespace_v2"),
        %(isSecret: true),
        %(showToken: "Show the token"),
        %(nextPageToken: "CAoQAA"),
        %(authenticityToken: "authenticity_token"),
        %(csrfToken = document.querySelector("meta[name='csrf-token']").content),
        %(headers: { "X-CSRF-Token": csrfToken }),
        %(SecretToken = Struct.new(:value))
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    # Sidekiq's YAML writes its keys as Ruby symbols.
    it "filters an unquoted scalar under a symbol key in YAML" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      expect(redact(":password: #{v}", path: "config/sidekiq.yml")).to eq(":password: [FILTERED]")
      expect(redact(":concurrency: 5", path: "config/sidekiq.yml")).to eq(":concurrency: 5")
    end

    it "filters a one-line JSON object's value under a secret's name, as Heroku's app.json writes one" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      expect(redact(%(    "STRIPE_SECRET_KEY": { "description": "Stripe", "value": "#{v}" },), path: "app.json"))
        .to eq(%(    "STRIPE_SECRET_KEY": { "description": "Stripe", "value": "[FILTERED]" },))
      [
        %(    "RAILS_ENV": { "value": "production" },),
        %(    "SECRET_KEY_BASE": { "generator": "secret" },),
        %(    "API_TOKEN": { "description": "Your token", "required": true })
      ].each { |line| expect(redact(line, path: "app.json")).to eq(line) }
    end

    it "leaves a query value, setter, lookbehind or interpolation that is not a secret byte for byte" do
      [
        %q~assert_equal "/government/foo?token=123&utm_source=heading", Edition.new.append_url_options("/government/foo", token: "123")~,
        %q~expect(config).to receive(:openai_api_key=).with(nil)~,
        %q~allow(user).to receive(:password=)~,
        %q~encoded_id_token = response.location[/(?<=id_token=)[^&]+/]~,
        %q~token = response.location[/(?<!access_token=)[^&]+/]~,
        %q(get "/health/api-key-tester?api_key=#{app.api_key}"),
        %q(visit "/orders/1?token=#{order.token}&locale=en"),
        %q(# https://slack.com/api/usergroups.list?token=[TOKEN]),
        %q(# https://backend.demo.example.net/orders/2026..?token=S3Q..),
        %q~def password=(value)~,
        %q({"@context":"https://example.org","@type":"x:Offer","id":"a@b"}),
        %q("ostatus":"http://ostatus.org#","toot":"http://example.org/ns#","x":"y@z")
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    it "leaves an env reference, an ERB value and Ruby code alone" do
      [
        "RAILS_MASTER_KEY=${RAILS_MASTER_KEY}",
        "SECRET_KEY_BASE=$SECRET_KEY_BASE",
        "SECRET_KEY_BASE=<%= ENV['SECRET_KEY_BASE'] %>",
        "SECRET_KEY_BASE=",
        "token = params[:token]",
        "user.password=params[:password]",
        # A User#password= definition and an option placeholder.
        "def password=(pw)",
        "'password' => 'your.password',",
        %(url = "https://x.test/?token=\#{token}")
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    # A user_spec can show `password_confirmation: "newpassword123"` beside
    # a filtered `password:`; a confirmation holds the same secret.
    it "filters every key that holds a password" do
      [
        %(password_confirmation: "newpassword123"),
        %(current_password: "oldpassword123"),
        %(new_password: "newpassword123"),
        %(old_password: "oldpassword123"),
        %(password_digest: "$2a$12$abcdefghijklmnopqrstuv")
      ].each { |line| expect(redact(line)).to eq(line.sub(/"[^"]*"\z/, %("[FILTERED]"))) }
    end

    # An example file often holds real values, so only a plain placeholder is kept there.
    it "filters a real-looking value in an example file and keeps a placeholder" do
      random = (("a".."z").to_a + ("A".."Z").to_a + ("0".."9").to_a).cycle.take(86).join
      expect(redact("JWT_HMAC_SECRET: #{random}", path: "config/x.example.yml")).to eq("JWT_HMAC_SECRET: [FILTERED]")
      expect(redact(%(api_key: "a1b2c3d4e5f6a7b8c9"), path: "config/settings.sample.rb")).to eq(%(api_key: "[FILTERED]"))
      expect(redact("DB_PASSWORD=Xk2mQ9pL", path: ".env.template")).to eq("DB_PASSWORD=[FILTERED]")
      [
        "SECRET_KEY: changeme",
        "API_TOKEN: xxx",
        "CLIENT_SECRET: <client-secret>",
        "PASSWORD: your_password_here",
        "SECRET_KEY_BASE: ",
        "SESSION_SECRET: secret"
      ].each { |line| expect(redact(line, path: "config/x.example.yml")).to eq(line) }
      expect(redact("API_KEY=your_api_key_here", path: ".env.example")).to eq("API_KEY=your_api_key_here")
      expect(redact("API_KEY=your_api_key_here", path: ".env.dist")).to eq("API_KEY=your_api_key_here")
    end

    it "filters a cipher key, whose name has no secret word but whose value is key material" do
      key = "#{("A".."Z").to_a.join}#{("a".."p").to_a.join}12="
      expect(redact("LEGACY_CBC_KEY: #{key}", path: "config/x.example.yml")).to eq("LEGACY_CBC_KEY: [FILTERED]")
      expect(redact(%(hmac_key = "#{key}"))).to eq(%(hmac_key = "[FILTERED]"))
      expect(RailsAiContext::Redaction.value("LEGACY_CBC_KEY_NEW", key)).to eq("[FILTERED]")
      expect(redact("GOOGLE_RECAPTCHA_SITE_KEY: 6Lc_fake_site_key_value_for_specs_0000", path: "config/x.example.yml"))
        .to eq("GOOGLE_RECAPTCHA_SITE_KEY: 6Lc_fake_site_key_value_for_specs_0000")
    end

    it "filters a literal assigned through ENV[], an instance variable, a constant or ||=" do
      {
        %(ENV["SECRET_KEY_BASE"] = "Xk2mQ9pLw7Rt5vB1") => %(ENV["SECRET_KEY_BASE"] = "[FILTERED]"),
        %(ENV['API_TOKEN'] ||= 'Xk2mQ9pLw7Rt') => %(ENV['API_TOKEN'] ||= '[FILTERED]'),
        %(@token ||= "Xk2mQ9pLw7Rt5vB") => %(@token ||= "[FILTERED]"),
        %(password ||= "hunter2x") => %(password ||= "[FILTERED]"),
        %(@api_key = "Xk2mQ9pLw7Rt") => %(@api_key = "[FILTERED]"),
        %(API_TOKEN = "Xk2mQ9pLw7Rt".freeze) => %(API_TOKEN = "[FILTERED]".freeze),
        %(secret &&= "Xk2mQ9pLw7Rt") => %(secret &&= "[FILTERED]"),
        %(token += "Xk2mQ9pLw7Rt") => %(token += "[FILTERED]")
      }.each { |line, want| expect(redact(line)).to eq(want) }
      expect(redact(%(params["token"] == "Xk2mQ9pLw7Rt"))).to eq(%(params["token"] == "Xk2mQ9pLw7Rt"))
    end

    it "reads a .yml.example, .yml.sample or .yml.template file as YAML" do
      hex = "3b" * 20
      %w[config/security.yml.example config/database.yml.sample config/x.yaml.template config/x.yml.dist].each do |path|
        expect(redact("  encryption_key: #{hex}", path: path)).to eq("  encryption_key: [FILTERED]")
      end
      expect(redact("  password: changeme", path: "config/database.yml.example")).to eq("  password: changeme")
    end

    it "reads a .yml.erb file as YAML" do
      expect(redact("  password: s3cr3tP4ss", path: "config/database.yml.erb")).to eq("  password: [FILTERED]")
      expect(redact("  password: <%= ENV['DB_PASSWORD'] %>", path: "config/database.yml.erb"))
        .to eq("  password: <%= ENV['DB_PASSWORD'] %>")
    end

    it "filters base64 that starts with a slash and keeps a path" do
      expect(redact(%(api_key: "/aB3dE+fGh9iJkL0mN=="))).to eq(%(api_key: "[FILTERED]"))
      expect(redact(%(api_key: "/aB3dEfGh9iJkL0mN"))).to eq(%(api_key: "[FILTERED]"))
      expect(redact(%(secret_file: "/etc/app/secret.pem"))).to eq(%(secret_file: "/etc/app/secret.pem"))
    end

    # A `_KEY` name is as often a cache or i18n key as a credential, so the value's shape decides.
    it "filters a credential-looking value under a *_KEY name and keeps a plain key" do
      admin = "q7Wz9xKp" * 4
      {
        "ALGOLIA_ADMIN_KEY=#{admin}" => "ALGOLIA_ADMIN_KEY=[FILTERED]",
        %(MAPBOX_KEY = "pk#{admin}") => %(MAPBOX_KEY = "[FILTERED]"),
        %(apiKey: '#{admin}',) => %(apiKey: '[FILTERED]',),
        "  algolia_key: #{admin}" => "  algolia_key: [FILTERED]"
      }.each { |line, want| expect(redact(line, path: "config/x.yml")).to eq(want) }
      [
        "CACHE_KEY=posts_index", "I18N_KEY=users.title", %(cache_key: "views/posts/1"),
        %(key: "users.index.title"), %(foreign_key: "author_id"), %(MONKEY = "q7Wz9xKpq7Wz9xKpq7Wz"),
        %(key: "2024_01_15_add_users"), %(signing_key_header: "X-Signing-Key"),
        %("key": "wp-content/uploads/2024/01/screenshot2024abcdef123456.png")
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    it "filters an Anthropic or OpenAI API key wherever it appears" do
      ant = "sk-ant-api03-#{'Ab3dEf9h' * 6}"
      oai = "sk-proj-#{'Zx8Yw7Vu' * 5}"
      expect(redact(%(data = build("key: #{ant}")))).to eq(%(data = build("[FILTERED]")))
      expect(redact(%(# export OPENAI=#{oai}))).to eq("# export OPENAI=[FILTERED]")
      expect(redact(%(<div class="sk-fading-circle sk-spinner">))).to eq(%(<div class="sk-fading-circle sk-spinner">))
    end

    it "keeps a URL query and a placeholder with `your` inside it" do
      [
        %(email_token += "?safe_mode=no_plugins,no_themes" if safe),
        %(agent.options['api_key'] = 'put-your-key-here'),
        %(token: "paste_your_token")
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    it "filters a dash-joined password that reads like a header name" do
      expect(redact(%(password: "P4ss-W0rd"))).to eq(%(password: "[FILTERED]"))
      expect(redact(%(password: "Admin-Pass1"))).to eq(%(password: "[FILTERED]"))
      expect(redact(%(api_key_header: "X-Api-Key"))).to eq(%(api_key_header: "X-Api-Key"))
    end

    # A header or an attribute joins its words with dashes; the name it spells
    # with underscores says whether its literal is a secret.
    it "filters a literal under a quoted dashed name that spells a secret's" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        %(headers = { "X-Api-Key" => "#{v}" }) => %(headers = { "X-Api-Key" => "[FILTERED]" }),
        %(req["X-Api-Key"] = "#{v}") => %(req["X-Api-Key"] = "[FILTERED]"),
        %(Faraday.new(headers: { "x-api-key": "#{v}" })) => %(Faraday.new(headers: { "x-api-key": "[FILTERED]" })),
        %("api-key" => "#{v}",) => %("api-key" => "[FILTERED]",),
        %({ 'X-Auth-Token' => '#{v}' }) => %({ 'X-Auth-Token' => '[FILTERED]' }),
        %(attributes: { "password-confirmation": "s3cretPass" }) => %(attributes: { "password-confirmation": "[FILTERED]" }),
        # A dashed name that names no secret leaves what its literal holds in reach.
        %(%div{ "data-config" => '{"x-api-key": "#{v}", "apiKey": "#{v}"}' }) =>
          %(%div{ "data-config" => '{"x-api-key": "[FILTERED]", "apiKey": "[FILTERED]"}' })
      }.each { |line, want| expect(redact(line)).to eq(want) }
    end

    it "leaves a dashed name that spells no secret's, a descriptor or a Stimulus attribute byte for byte" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      [
        %(headers = { "Content-Type" => "application/json", "Accept" => "application/json" }),
        %("X-Request-Id" => SecureRandom.uuid, "X-Correlation-Id" => "req-1234567890abcdef"),
        %("X-Key-Id" => "abcd1234efgh5678", "X-Token-Expiry" => "3600"),
        %("Access-Control-Allow-Credentials" => "true", "X-CSRF-Token" => form_authenticity_token),
        %("X-Auth-Token" => "invalid-token", "x-api-key": "", "X-Api-Key" => "\#{api_key}"),
        %(header = admin ? "x-api-key" : "#{v}"),
        %(data: { "password-visibility-target": "input", "password-toggle-action" => "click->password#toggle" }),
        %(data: { password_visibility_target: "input", pin_input_target: "digit" })
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    # "Authorization" is no secret word and its value holds a space, so only the
    # scheme says a credential follows; the credential goes and the scheme stays.
    it "filters the credential after an auth scheme" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      basic = [ "deploy:#{v}" ].pack("m0")
      uuid = "123e4567-e89b-12d3-#{'a456'}-426614174000"
      split = "#{v[0, 10]}+#{v[10, 6]}/#{v[0, 6]}=="
      {
        %(conn.headers["Authorization"] = "Bearer #{v}") => %(conn.headers["Authorization"] = "Bearer [FILTERED]"),
        %({ "Authorization" => "Basic #{basic}" }) => %({ "Authorization" => "Basic [FILTERED]" }),
        %(get "/notes", headers: { "HTTP_AUTHORIZATION" => "Token #{v}" }) =>
          %(get "/notes", headers: { "HTTP_AUTHORIZATION" => "Token [FILTERED]" }),
        %(HTTP.auth("bearer #{uuid}").get(url)) => %(HTTP.auth("bearer [FILTERED]").get(url)),
        %(req["Authorization"] = "Basic #{split}") => %(req["Authorization"] = "Basic [FILTERED]")
      }.each { |line, want| expect(redact(line)).to eq(want) }
      expect(redact(%(curl -H "Authorization: Bearer #{v}" https://api.example.com/v1/me), path: "bin/setup"))
        .to eq(%(curl -H "Authorization: Bearer [FILTERED]" https://api.example.com/v1/me))
      expect(redact("      - Bearer #{v}", path: "spec/fixtures/vcr_cassettes/billing.yml")).to eq("      - Bearer [FILTERED]")
    end

    it "leaves a scheme with no credential after it byte for byte" do
      [
        %(headers["Authorization"] = "Bearer \#{token}"),
        %("Authorization" => "Bearer "),
        %("Authorization" => "Bearer YOUR_TOKEN", "X-Other" => "Bearer xxxxxxxxxxxxxxxxxxxx"),
        %(response.headers["WWW-Authenticate"] = %(Basic realm="Application")),
        %("Authorization" => "Basic realm=Application"),
        %("Authorization" => "Bearer abc123", "X-Test" => "Bearer test-token-123"),
        %(header "Authorization", "Bearer " + token),
        %(token_type: "Bearer", expires_in: 3600),
        "# Use Basic authentication for the API, and send a Bearer token with each call.",
        "    Authorization: Bearer <your-token>"
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    it "filters a secret literal passed through a call or block that names the secret" do
      v = "Xk2mQ9pLw7Rt5vB1"
      {
        %(ENV.fetch("SECRET_KEY_BASE", "#{v}")) => %(ENV.fetch("SECRET_KEY_BASE", "[FILTERED]")),
        %(ENV.fetch('API_TOKEN') { '#{v}' }) => %(ENV.fetch('API_TOKEN') { '[FILTERED]' }),
        %(let(:api_key) { "#{v}" }) => %(let(:api_key) { "[FILTERED]" }),
        %(stub_const("SECRET_TOKEN", "#{v}")) => %(stub_const("SECRET_TOKEN", "[FILTERED]")),
        %(option :client_secret, :string, default: "#{v}") => %(option :client_secret, :string, default: "[FILTERED]"),
        %(Rails.application.credentials.fetch(:stripe, "#{v}")) => %(Rails.application.credentials.fetch(:stripe, "[FILTERED]"))
      }.each { |line, want| expect(redact(line)).to eq(want) }
      [
        %(ENV.fetch("SECRET_KEY_BASE") { raise "missing" }),
        %(ENV.fetch("CACHE_KEY", "posts_index")),
        %(let(:api_key) { create(:api_key) }),
        %(ENV.fetch("API_TOKEN", nil)),
        %(let(:user) { "someone_longer" }),
        # A list of names is not a name and its value.
        %(expect(grants).to include("client_credentials", "authorization_code")),
        %(params.except('password', 'password_confirmation')),
        %(when "pass", "failed_attempt"),
        %(key, user = creds.values_at("api_key", "api_username"))
      ].each { |line| expect(redact(line)).to eq(line) }
      expect(redact(%(allow(Config).to receive(:signing_secret) { "#{v}" })))
        .to eq(%(allow(Config).to receive(:signing_secret) { "[FILTERED]" }))
    end

    it "reads a ternary's branches as values, not as a key and its value" do
      [
        %(grade = passed ? "pass" : "failed_attempt"),
        %(label = ok ? 'token' : 'Anonymous1'),
        %(x = admin ? password : "fallback_value"),
        %(re = /(?:\\salt="Xk2mQ9pLw7")/)
      ].each { |line| expect(redact(line)).to eq(line) }
      expect(redact(%({ "token": "Xk2mQ9pLw7Rt" }))).to eq(%({ "token": "[FILTERED]" }))
      expect(redact(%(opts = { pass: "Xk2mQ9pL" }))).to eq(%(opts = { pass: "[FILTERED]" }))
    end

    it "filters every literal a secret-named value can evaluate to" do
      v = "Xk2mQ9pLw7Rt#{'5mQ9'}"
      {
        %(api_key = live ? "#{v}" : "test") => %(api_key = live ? "[FILTERED]" : "[FILTERED]"),
        %(api_key = ENV["K"] || "#{v}") => %(api_key = ENV["K"] || "[FILTERED]"),
        %(config.api_key = ENV["K"].presence || '#{v}') => %(config.api_key = ENV["K"].presence || '[FILTERED]'),
        %(api_key = live && "#{v}") => %(api_key = live && "[FILTERED]"),
        %(api_key = ("#{v}")) => %(api_key = ("[FILTERED]")),
        %(api_key = ENV.fetch("K", "#{v}")) => %(api_key = ENV.fetch("K", "[FILTERED]")),
        %(api_key = ENV.fetch("K") { "#{v}" }.strip) => %(api_key = ENV.fetch("K") { "[FILTERED]" }.strip),
        %(api_key = Rails.env == "production" ? ENV["K"] : "#{v}") => %(api_key = Rails.env == "production" ? ENV["K"] : "[FILTERED]"),
        %(api_key = fetch_key rescue "#{v}") => %(api_key = fetch_key rescue "[FILTERED]"),
        %({ api_key: live ? "#{v}" : "t", mode: "sandbox_mode" }) => %({ api_key: live ? "[FILTERED]" : "[FILTERED]", mode: "sandbox_mode" }),
        %(:api_key => (live ? "#{v}" : "x")) => %(:api_key => (live ? "[FILTERED]" : "[FILTERED]")),
        %(Client.new(api_key: ENV["A"] || %q(#{v}), url: "https://example.com")) =>
          %(Client.new(api_key: ENV["A"] || %q([FILTERED]), url: "https://example.com")),
        %(credentials = { token: live ? "#{v}" : "x", region: "eu-west-1x" }) =>
          %(credentials = { token: live ? "[FILTERED]" : "[FILTERED]", region: "eu-west-1x" }),
        %(ENV.fetch("API_KEY", live ? "#{v}" : "x")) => %(ENV.fetch("API_KEY", live ? "[FILTERED]" : "[FILTERED]")),
        %(ENV.fetch("API_KEY") { live ? "#{v}" : "x" }) => %(ENV.fetch("API_KEY") { live ? "[FILTERED]" : "[FILTERED]" }),
        %(ENV["API_KEY"] || "#{v}") => %(ENV["API_KEY"] || "[FILTERED]"),
        %(ENV["API_KEY"].presence || "#{v}") => %(ENV["API_KEY"].presence || "[FILTERED]"),
        %(let(:api_key) { live ? "#{v}" : "x" }) => %(let(:api_key) { live ? "[FILTERED]" : "[FILTERED]" }),
        %(password = ENV['DB_PASS'] || 'hunter2x') => %(password = ENV['DB_PASS'] || '[FILTERED]')
      }.each { |line, want| expect(redact(line)).to eq(want), line }
      expect(redact(%(  password: <%= ENV["DB_PASS"] || "#{v}" %>), path: "config/database.yml"))
        .to eq(%(  password: <%= ENV["DB_PASS"] || "[FILTERED]" %>))
    end

    it "keeps what a secret-named value only reads, compares or describes" do
      [
        %(token = request.headers["Authorization"].to_s.split(" ").last),
        %(token = cookies.signed["remember_token"] || params.fetch(:token, nil)),
        %(api_key = Rails.env.production? ? ENV["STRIPE_KEY"] : nil),
        %(token_url = live ? "https://auth.example.com/token" : "https://sandbox.example.com/token"),
        %(cache_key = live ? "views/posts/index" : "views/posts/draft"),
        %(api_key = x if Rails.env == "development"),
        %(password: you can set "something" in the form),
        %(api_key = ENV["K"] || ""),
        %(grade = passed ? "pass" : "failed_attempt"),
        %(api_key = Client.lookup("account_name", region: "eu-west-1")),
        %(token = t("devise.failure.invalid_token") or "fallback_value")
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    it "filters a letters-only or digits-only secret under a secret-named key" do
      expect(redact(%(password: "correcthorsebatterystaple"))).to eq(%(password: "[FILTERED]"))
      expect(redact(%(api_key = "SUPERSECRETKEYVALUE"))).to eq(%(api_key = "[FILTERED]"))
      expect(redact(%(pin_token: "83920174"))).to eq(%(pin_token: "[FILTERED]"))
      expect(redact("DB_PASSWORD: hunterhunter", path: "config/x.yml")).to eq("DB_PASSWORD: [FILTERED]")
    end

    it "keeps what a secret-named key holds that is clearly not a secret" do
      [
        %(api_key_header: "X-Api-Key"),
        %(API_KEY_HEADER = "Api-Key"),
        %(token_version: "2.4.1"),
        %(token_date: "2026-09-28"),
        %(password: 'password'),
        %(ACCESS_TOKEN_ENV = "USER_ACCESS_TOKEN"),
        %(api_key: "your-api-key"),
        %(api_token: "{api_token}"),
        # From an auth provider and a payments controller:
        # env, parameter and cache-key names built from a secret word.
        %(USER_TOKEN_KEY = "_FORUM_USER_TOKEN"),
        %(API_KEY_ENV = "_FORUM_API"),
        %(PARAMETER_USER_API_KEY = "user_api_key"),
        %(LINK_TOKEN_KEY = 'app-bank-link-token'),
        # Zeitwerk inflections map a file name to its constant.
        %("csrf_token_verifier" => "CSRFTokenVerifier",),
        %(#   "access_token": "SOME-ACCESS-KEY",)
      ].each { |line| expect(redact(line)).to eq(line) }
      expect(redact("    password: Passwort", path: "config/locales/de.yml")).to eq("    password: Passwort")
    end

    it "still filters a secret that spells a secret word but carries digits" do
      expect(redact(%(api_key: "super_secret_2026"))).to eq(%(api_key: "[FILTERED]"))
    end

    it "filters JSON values with and without a space after the colon" do
      line = %({"x_refresh_token_expires_in":8726400,"refresh_token":"AB12cd34","access_token":"#{jwt}","token_type":"bearer"})

      redacted = redact(line)

      expect(redacted).to eq(%({"x_refresh_token_expires_in":8726400,"refresh_token":"[FILTERED]","access_token":"[FILTERED]","token_type":"bearer"}))
      expect(redact(%("client_secret": "abc123def"))).to eq(%("client_secret": "[FILTERED]"))
    end

    it "filters a whole PEM key held in one literal, body and all" do
      pem = "-----BEGIN PRIVATE KEY-----\\n#{'MIIEvQ' * 11}\\n-----END PRIVATE KEY-----\\n"
      redacted = redact(%(  "private_key": "#{pem}",))

      expect(redacted).to eq(%(  "private_key": "[FILTERED]",))
      expect(redacted).not_to include("MIIEvQ")
    end

    it "filters a whole key held in one literal when armor headers sit before the body" do
      body = "Zx8Yw7Vu" * 8
      enc = "-----BEGIN RSA PRIVATE KEY-----\\nProc-Type: 4,ENCRYPTED\\nDEK-Info: AES-128-CBC,#{'AB12' * 8}\\n\\n#{body}\\n-----END RSA PRIVATE KEY-----\\n"
      pgp = "-----BEGIN PGP PRIVATE KEY BLOCK-----\\nVersion: GnuPG v2\\n\\n#{body}\\n-----END PGP PRIVATE KEY BLOCK-----"
      expect(redact(%(content "#{enc}"))).to eq(%(content "[FILTERED]"))
      expect(redact(%(key = "#{pgp}"))).to eq(%(key = "[FILTERED]"))
      expect(redact(%(placeholder: "-----BEGIN PRIVATE KEY-----\\nMIIEvQ...\\n-----END PRIVATE KEY-----"))).to include("MIIEvQ...")
    end

    it "filters a literal shaped like a credential under any name" do
      expect(redact(%(STRIPE = "sk_live_#{'b' * 24}"))).to eq(%(STRIPE = "[FILTERED]"))
      expect(redact(%(HEADER = "#{jwt}"))).to eq(%(HEADER = "[FILTERED]"))
      expect(redact("aws_id: AKIA#{'A' * 16}")).to eq("aws_id: [FILTERED]")
    end

    it "filters an unquoted scalar under a secret-named key in YAML" do
      expect(redact("  jwt_hmac_secret: #{'a1' * 43}", path: "config/custom.yml"))
        .to eq("  jwt_hmac_secret: [FILTERED]")
      expect(redact("  password: <%= ENV['DB_PASSWORD'] %>", path: "config/database.yml"))
        .to eq("  password: <%= ENV['DB_PASSWORD'] %>")
    end

    # Code that passes or reads a token, which older rules rewrote.
    it "never rewrites code" do
      [
        "render_data(token: link_token(@order).result)",
        "api_key: KeySerializer.new(user).show(scope),",
        %(client_secret: ENV.fetch("OAUTH_CLIENT_SECRET"),),
        %(vendor_refresh_token: parsed_response_json["refresh_token"],),
        "token: '<%= link_token %>',",
        "Authorization: Bearer <service_access_token>",
        %(password: "\#{prefix}-suffix"),
        %(api_key: "<your-api-key>"),
        %(password: ""),
        %(password_length: "12"),
        %(render "app/views/orders/_order_card_component"),
        # A long random literal is an id as often as a key: file ids and record ids.
        %(TEMPLATE_FILE_ID = "#{random}"),
        %(TOKEN_USE = "report_download"),
        %("access_token": "YOUR_ACCESS_TOKEN"),
        "password: params[:password]",
        "def scheduled_publication; end",
        "  token: SomeService.call(user)"
      ].each { |line| expect(redact(line)).to eq(line) }
    end

    # Config where a secret-named key holds no secret.
    it "never rewrites a route, a message, a URL, a tiny value or an example" do
      expect(redact("post 'api/verify_token' => 'users#verify_token'")).to eq("post 'api/verify_token' => 'users#verify_token'")
      expect(redact("EXPIRING_TOKEN = '0'")).to eq("EXPIRING_TOKEN = '0'")
      # A fetch option, an enum, header names, a locale string.
      expect(redact("  credentials: 'include',")).to eq("  credentials: 'include',")
      expect(redact("enum :method, { password: 'password', sign_in_token: 'sign_in_token' }"))
        .to eq("enum :method, { password: 'password', sign_in_token: 'sign_in_token' }")
      expect(redact(%(API_KEY_ENV = "HTTP_API_KEY"))).to eq(%(API_KEY_ENV = "HTTP_API_KEY"))
      expect(redact("    password: Mot de passe", path: "config/locales/fr.yml")).to eq("    password: Mot de passe")
      expect(redact("    password: Password", path: "config/locales/en.yml")).to eq("    password: Password")
      expect(redact("    password_and_2fa: 密碼kap雙因素驗證(2FA)", path: "config/locales/nan-TW.yml"))
        .to eq("    password_and_2fa: 密碼kap雙因素驗證(2FA)")
      expect(redact(%(  invalid_token: "The token you sent has expired"), path: "config/errors.yml"))
        .to eq(%(  invalid_token: "The token you sent has expired"))
      expect(redact("  reset_password: https://example.com/reset", path: "config/urls.yml"))
        .to eq("  reset_password: https://example.com/reset")
      expect(redact(%(forgot_password: "{frontend}/reset-password?token={token}"), path: "config/urls.yml"))
        .to eq(%(forgot_password: "{frontend}/reset-password?token={token}"))
      expect(redact(%(#   "access_token": "YOUR JWT TOKEN",))).to eq(%(#   "access_token": "YOUR JWT TOKEN",))
      expect(redact("JWT_HMAC_SECRET: replace_me_locally", path: "config/application.example.yml"))
        .to eq("JWT_HMAC_SECRET: replace_me_locally")
    end
  end

  # A tool shows a method body or a template as one string.
  describe ".matching_source_lines" do
    source = <<~'RUBY'.lines.map(&:chomp)
      class Vault
        KEY = <<~PEM
          -----BEGIN RSA PRIVATE KEY-----
          MIIEpAIBAAKCAQEAlegacyXyz0123456789abcdefABCDEF
          -----END RSA PRIVATE KEY-----
        PEM
        ENV["BUNDLE_GEMS__EXAMPLE__COM"] = <<~CRED
          legacy:Zx9kQ2mP7vLrT4wN
        CRED
        configure(
          BUNDLE_GEMS__EXAMPLE__COM, "legacy:Qw8eRt6yUi4oP2aS"
        )
        self.password = "legacy.Zx9kQ2mP7vLrT4wN"
        def legacy = 1
      end
    RUBY

    it "gives each line a pattern matches once filtered, as the whole file filters it" do
      [ /\blegacy\b/, /MIIEpAIBAAKCAQEA/, /Zx9kQ2mP7vLrT4wN/, /Qw8eRt6yUi4oP2aS/, /\bdef\b/ ].each do |pattern|
        whole = described_class.redact_source_lines(source, path: "app/models/vault.rb")
          .each.with_index(1).filter_map { |line, number| [ number, line ] if line.match?(pattern) }
        expect(described_class.matching_source_lines(source, pattern, path: "app/models/vault.rb")).to eq(whole), pattern.source
      end
      expect(described_class.matching_source_lines(source, /\blegacy\b/, path: "app/models/vault.rb")).to eq([ [ 14, "  def legacy = 1" ] ])
    end

    it "carries a gem server credential named with escapes to the value on the next line" do
      lines = [ "config = {}", 'config["\\u0042UNDLE_GEMS__EXAMPLE__COM"] =', '  "legacy:Zx9kQ2mP7vLrT4wN"' ]

      expect(described_class.matching_source_lines(lines, /Zx9kQ2mP7vLrT4wN|FILTERED/, path: "lib/gems.rb"))
        .to eq([ [ 3, '  "[FILTERED]"' ] ])
    end

    it "never matches a literal inside a secret-named value that goes on past its line" do
      lines = [ "api_key = live ?", '  "Xk2mQ9pLw7Rt5mQ9" :', '  "test"', 'signing_secret = <<~PEM', "  Zq81kP0wLm3nB7xV", "PEM",
                "password = (", '  "Zx9kQ2mP7vLrT4wN"', ")", "password = compute rescue", '  "Lm4nB8vC2xZ6qW1e"', "api_secret = ENV",
                '  .fetch("S", "Vb6nM8qW2eR4tY6u")', 'shown = "kept_after_values"' ]
      pattern = /Xk2mQ9|Zq81kP|Zx9kQ2|Lm4nB8|Vb6nM8|\btest\b|kept_after/

      expect(described_class.matching_source_lines(lines, pattern, path: "config/initializers/x.rb"))
        .to eq([ [ 14, 'shown = "kept_after_values"' ] ])
    end

    it "hints at every secret word, so a line that can open a value is never skipped" do
      words = [ described_class::SECRET_WORD, described_class::PASSWORD_WORD ].flat_map { |word| word.source.gsub(/\s/, "").split("|") }

      expect(words.map { |word| word.delete("?") }.reject { |word| word.match?(described_class::CODE_HINT) }).to eq([])
      expect(%w[KEY apiKey clientSecret accessToken RecoveryCode].reject { |word| word.match?(described_class::CODE_HINT) }).to eq([])
    end

    it "filters only the lines that match or that state crosses" do
      lines = Array.new(200) { |i| "  step_#{i} = #{i}" } + [ "  token = \"Zx9kQ2mP7vLrT4wN\" # legacy" ]
      allow(described_class).to receive(:source_line).and_call_original

      expect(described_class.matching_source_lines(lines, /\blegacy\b/, path: "app/models/step.rb")).to eq([ [ 201, "  token = \"[FILTERED]\" # legacy" ] ])
      expect(described_class).to have_received(:source_line).once
    end
  end

  describe ".redact_source" do
    it "filters each line and keeps the text's shape" do
      text = "def charge\n  stripe_api_key = \"sk_live_#{'b' * 24}\"\n  head :ok\nend\n"

      redacted = described_class.redact_source(text)

      expect(redacted).to eq("def charge\n  stripe_api_key = \"[FILTERED]\"\n  head :ok\nend\n")
      expect(described_class.redact_source("<%= link_to \"x\", \"https://admin:s3cret@example.com\" %>"))
        .to eq("<%= link_to \"x\", \"https://[FILTERED]@example.com\" %>")
      expect(described_class.redact_source(nil)).to be_nil
    end

    it "filters the body of a heredoc a secret's name holds, to its closing tag" do
      v = "Xk2mQ9pLw7Rt#{'5mQ9'}"
      text = "api_key = <<~KEY.strip\n  #{v}\nKEY\nsigning_secret = live ? <<~PEM : nil\n  Zq81kP0wLm3nB7xV\nPEM\nother = 1\n"

      expect(described_class.redact_source(text, path: "config/initializers/x.rb"))
        .to eq("api_key = <<~KEY.strip\n  [FILTERED]\nKEY\nsigning_secret = live ? <<~PEM : nil\n  [FILTERED]\nPEM\nother = 1\n")
      expect(described_class.redact_source("cache_key = <<~KEY\n  views/posts\nKEY\n")).to eq("cache_key = <<~KEY\n  views/posts\nKEY\n")
    end
  end

  describe "a secret-named value that goes on past its line" do
    def redact(text)
      described_class.redact_source(text, path: "config/initializers/x.rb")
    end

    it "filters every literal of the value on the lines after it, until the value closes" do
      text = <<~'RUBY'
        api_key = live ?
          "Xk2mQ9pLw7Rt5mQ9" :
          "test"
        secret_token = ENV.fetch("T") {
          "Pq8wErTy6uIo4pAs"
        }
        password = (
          "Zx9kQ2mP7vLrT4wN"
        )
        signing_key = ENV.fetch("S") do # fallback
          "Lm4nB8vC2xZ6qW1e"
        end
        config.stripe = {
          api_key: live ?
            "Rt5yU7iO9pA2sD4f" : nil,
          region: "eu-west-1"
        }
        Client.new(url: "https://example.com", token: ENV["T"] ||
          "Gh3jK5lM7nB9vC1x")
        API_SECRET = \
          "Vb6nM8qW2eR4tY6u"
        shown = "kept_after_values"
      RUBY

      expect(redact(text)).to eq(<<~'RUBY')
        api_key = live ?
          "[FILTERED]" :
          "[FILTERED]"
        secret_token = ENV.fetch("T") {
          "[FILTERED]"
        }
        password = (
          "[FILTERED]"
        )
        signing_key = ENV.fetch("S") do # fallback
          "[FILTERED]"
        end
        config.stripe = {
          api_key: live ?
            "[FILTERED]" : nil,
          region: "eu-west-1"
        }
        Client.new(url: "https://example.com", token: ENV["T"] ||
          "[FILTERED]")
        API_SECRET = \
          "[FILTERED]"
        shown = "kept_after_values"
      RUBY
    end

    it "keeps what a multi-line value only reads or describes, and what a comment names" do
      text = <<~'RUBY'
        token_url = ENV.fetch("T") {
          "https://auth.example.com/token"
        }
        cache_key = [
          "views/posts/index",
        ]
        token = build_token(
          scope: "read_write_scope",
          audience: "internal-audience"
        )
        # Set the password:
        mode = "production_mode"
        password_length = (
          "twelve_chars"
        )
        token_url = "https://auth.example.com/?api_key=" + key
        label = "kept_after_url"
        api_key = settings.key

        label = "kept_after_blank"
        token = range.begin
        label = "kept_after_range"
        password = fetch_it if ready
        label = "kept_after_modifier"
        task api_key: :environment do
          label = "kept_in_task"
        end
      RUBY
      prose = "The password: if you lose it, reset it.\nSee \"kept_in_prose\" below.\n"

      expect(redact(text)).to eq(text)
      expect(described_class.redact_source(prose, path: "README.md")).to eq(prose)
    end

    strings = <<~'RUBY'
      PASSWORD = "first
      Xq9zz7Kp2mWv4Lr8"
      password = %q(first
      Rt5yU7iO9pA2sD4f)
      signing_secret = %Q[a[b
      c]Lm4nB8vC2xZ6qW1e]
      api_secret = "first" \
        "Vb6nM8qW2eR4tY6u"
      api_token = "first" "Gh3jK5lM7nB9vC1x"
      shown = "kept_after_values"
    RUBY
    statements = <<~'RUBY'
      const apiKey = prod
        ? "Xk2mQ9pLw7Rt5mQ9"
        : "test";
      password = ENV
        # fallback
        .fetch("X", "Zx9kQ2mP7vLrT4wN")
      api_key = Rails.application.credentials
        .dig(:shop, :key) || "Rt5yU7iO9pA2sD4f"
      const authToken = process.env.TOKEN
        ?? "Pq8wErTy6uIo4pAs"
      password = if prod then "Lm4nB8vC2xZ6qW1e" else "x" end
      secret_token = if prod
        "Qw8eRt6yUi4oP2aS"
      else
        "y"
      end
      signing_key = case env
      when "production", "staging" then "Zq81kP0wLm3nB7xV"
      end
      api_secret = begin
        "Vb6nM8qW2eR4tY6u"
      rescue KeyError
        "z"
      end
      password = compute rescue
        "Gh3jK5lM7nB9vC1x"
      api_key = case env
      when "p"; "Pq8wErTy6uIo4pAs"
      end
      Client.new(password: if prod then "Zq81kP0wLm3nB7xV" else "x" end)
      connect(secret: case env
      when :prod then "Qw8eRt6yUi4oP2aS"
      end)
      config = {
        password: if prod
          "Rt5yU7iO9pA2sD4f"
        end
      }
      shown = "kept_after_values"
    RUBY
    misreads = <<~'RUBY'
      token = raw.gsub(/"/, "")
      password = settings[:db_pw] || "Xq9zz7Kp2mWv4Lr8"
      token = raw.gsub(/#{'/'}"/, "")
      password = settings[:db_pw] || "Zq81kP0wLm3nB7xV"
      cleaned_token = raw.tr(/'/, "")
      api_secret = ENV.fetch("S") { "Rt5yU7iO9pA2sD4f" }
      token = header.split(/[\/"]/).last
      password = ENV.fetch("X",
        "Lm4nB8vC2xZ6qW1e")
      TOKEN_PATTERN = %r{"[^"]+"}
      GREETING = "Hello there friend"
      TOKEN_QUOTE = %r!'!
      secret = prod ? "Vb6nM8qW2eR4tY6u" : "x"
      api_key = %|first
      Pq8wErTy6uIo4pAs|
      password = primary || # fallback
        "Gh3jK5lM7nB9vC1x"
      shown = "kept_after_values"
    RUBY
    scripts = <<~'JS'
      const token = raw.replace(/"/g, "");
      const apiSecret = prod ? "Xk2mQ9pLw7Rt5mQ9" : "x";
      const apiKey = prod // pick one
        ? "Zx9kQ2mP7vLrT4wN"
        : "test";
      const authToken = `first
      Lm4nB8vC2xZ6qW1e`;
      const label = "kept_after_values";
    JS
    doubts = <<~'RUBY'
      FIREBASE_SECRET = '{
        "tokens": [
          "abc"
        ],
        "value": "Xq9zz7Kp2mWv4Lr8"
      }'
      PASSWORD = "first
      token = [1,
      2]
      Rt5yU7iO9pA2sD4f"
      password = 'first
      auth_token = if
      Lm4nB8vC2xZ6qW1e'
      api_secret = %q(first
      api_key = {
      Vb6nM8qW2eR4tY6u more
      still)
      SECRET_MESSAGE = "first line
      it's the token: here" ; api_key = prod ? "Gh3jK5lM7nB9vC1x" : "y"
      API_SECRET = "first
      token = <<~TEXT
      TEXT
      Qw8eRt6yUi4oP2aS"
      token = "#{ {a: {b: "c"}}[:a] }"
      password = ENV.fetch("X",
        "Pq8wErTy6uIo4pAs")
      token_type = "#{ {a: {b: "c"}}[:a] }" ; password = prod ? "Zq81kP0wLm3nB7xV" : "x"
      token = "#{ {a: {b: "c"}}[:a] }"
      api_key = primary || 'a"Lm4nB8vC2xZ6qW1e'
      shown = "kept_after_values"
    RUBY

    it "filters a string, a percent literal or adjacent literals that run past their line, every part of it" do
      expect(redact(strings)).to eq(<<~'RUBY')
        PASSWORD = "[FILTERED]
        [FILTERED]"
        password = %q([FILTERED]
        [FILTERED])
        signing_secret = %Q[[FILTERED]
        [FILTERED]]
        api_secret = "[FILTERED]" \
          "[FILTERED]"
        api_token = "[FILTERED]" "[FILTERED]"
        shown = "kept_after_values"
      RUBY
      expect(described_class.redact_source("const apiSecret = `first\nXk2mQ9pLw7Rt5mQ9`;\nconst label = `kept`;\n", path: "app/javascript/config.js"))
        .to eq("const apiSecret = `[FILTERED]\n[FILTERED]`;\nconst label = `kept`;\n")
    end

    it "filters a value a line starting with an operator goes on with, and an if, case or begin as the value" do
      expect(redact(statements)).to eq(<<~'RUBY')
        const apiKey = prod
          ? "[FILTERED]"
          : "[FILTERED]";
        password = ENV
          # fallback
          .fetch("X", "[FILTERED]")
        api_key = Rails.application.credentials
          .dig(:shop, :key) || "[FILTERED]"
        const authToken = process.env.TOKEN
          ?? "[FILTERED]"
        password = if prod then "[FILTERED]" else "[FILTERED]" end
        secret_token = if prod
          "[FILTERED]"
        else
          "[FILTERED]"
        end
        signing_key = case env
        when "production", "staging" then "[FILTERED]"
        end
        api_secret = begin
          "[FILTERED]"
        rescue KeyError
          "[FILTERED]"
        end
        password = compute rescue
          "[FILTERED]"
        api_key = case env
        when "p"; "[FILTERED]"
        end
        Client.new(password: if prod then "[FILTERED]" else "[FILTERED]" end)
        connect(secret: case env
        when :prod then "[FILTERED]"
        end)
        config = {
          password: if prod
            "[FILTERED]"
          end
        }
        shown = "kept_after_values"
      RUBY
      expect(described_class.call("password = if prod then \"Lm4nB8vC2xZ6qW1e\" else \"x\" end")).not_to include("Lm4nB8vC2xZ6qW1e")
      expect(described_class.call("password = \"first\nXq9zz7Kp2mWv4Lr8\"\nother = 1")).not_to include("Xq9zz7Kp2mWv4Lr8")
    end

    it "reads a regexp as one token, so a quote in it hides no value after it" do
      expect(redact(misreads)).to eq(<<~'RUBY')
        token = raw.gsub(/"/, "")
        password = settings[:db_pw] || "[FILTERED]"
        token = raw.gsub(/#{'/'}"/, "")
        password = settings[:db_pw] || "[FILTERED]"
        cleaned_token = raw.tr(/'/, "")
        api_secret = ENV.fetch("S") { "[FILTERED]" }
        token = header.split(/[\/"]/).last
        password = ENV.fetch("X",
          "[FILTERED]")
        TOKEN_PATTERN = %r{"[^"]+"}
        GREETING = "Hello there friend"
        TOKEN_QUOTE = %r!'!
        secret = prod ? "[FILTERED]" : "[FILTERED]"
        api_key = %|[FILTERED]
        [FILTERED]|
        password = primary || # fallback
          "[FILTERED]"
        shown = "kept_after_values"
      RUBY
      expect(described_class.redact_source(scripts, path: "app/javascript/config.js")).to eq(<<~'JS')
        const token = raw.replace(/"/g, "");
        const apiSecret = prod ? "[FILTERED]" : "[FILTERED]";
        const apiKey = prod // pick one
          ? "[FILTERED]"
          : "[FILTERED]";
        const authToken = `[FILTERED]
        [FILTERED]`;
        const label = "kept_after_values";
      JS
    end

    it "reads a name on a line read on in a string for its value too, in case the quote was misread" do
      lines = [ 'token = "#{ {a: {b: "c"}}[:a] }"', 'password = settings[:db_pw] || "Xq9zz7Kp2mWv4Lr8"', 'api_secret = prod ? "Rt5yU7iO9pA2sD4f" : "x"',
                'GREETING = "Hello there friend"' ]

      expect(described_class.redact_source_lines(lines, path: "config/initializers/x.rb").join("\n")).not_to include("Xq9zz7Kp2mWv4Lr8", "Rt5yU7iO9pA2sD4f")
      expect(described_class.redact_source_lines(lines, path: "config/initializers/x.rb").last).to eq('GREETING = "Hello there friend"')
    end

    it "filters a string a secret's name opens to its close, whatever a name inside it seems to open" do
      expect(redact(doubts)).to eq(<<~'RUBY')
        FIREBASE_SECRET = '[FILTERED]
          [FILTERED]
            [FILTERED]
          [FILTERED]
          [FILTERED]
        [FILTERED]'
        PASSWORD = "[FILTERED]
        [FILTERED]
        [FILTERED]
        [FILTERED]"
        password = '[FILTERED]
        [FILTERED]
        [FILTERED]'
        api_secret = %q([FILTERED]
        [FILTERED]
        [FILTERED]
        [FILTERED])
        SECRET_MESSAGE = "first line
        it's the token: here" ; api_key = prod ? "[FILTERED]" : "[FILTERED]"
        API_SECRET = "[FILTERED]
        [FILTERED]
        [FILTERED]
        [FILTERED]"
        token = "#{ {a: {b: "c"}}[:a] }"
        [FILTERED]"X",
          "[FILTERED]")
        token_type = "#{ {a: {b: "c"}}[:a] }" ; password = prod ? "[FILTERED]" : "[FILTERED]"
        token = "#{ {a: {b: "c"}}[:a] }"
        [FILTERED]'
        shown = "kept_after_values"
      RUBY
      expect(described_class.redact_source("const apiKey = `first\ntoken = [\nZx9kQ2mP7vLrT4wN`;\nconst label = `kept`;\n", path: "app/javascript/config.js"))
        .to eq("const apiKey = `[FILTERED]\n[FILTERED]\n[FILTERED]`;\nconst label = `kept`;\n")
      lines = [ 'API_SECRET = "first', *%w[A B C D].map { |tag| "token = <<~#{tag}" }, 'Xq9zz7Kp2mWv4Lr8"', *%w[B C D A],
                *Array.new(55) { |i| %(label_#{i} = "kept_#{i}") } ]
      whole = described_class.redact_source_lines(lines, path: "config/initializers/x.rb")
      expect(whole.join("\n")).not_to include("Xq9zz7Kp2mWv4Lr8")
      expect(whole.last).to eq(lines.last)
    end

    it "reads a line from no value when every other reading of it is inside a bracket or a string" do
      text = <<~'RUBY'.chomp
        USAGE = <<~MD
          Stripe.api_keys = {
        MD
        HINT = "Call it like this:
        secret = (
        "
        token = [
          "Xq9zz7Kp2mWv4Lr8"
        ]
      RUBY

      expect(described_class.call(text)).not_to include("Xq9zz7Kp2mWv4Lr8")
      expect(redact(text)).not_to include("Xq9zz7Kp2mWv4Lr8")
      expect(described_class.matching_source_lines(text.lines.map(&:chomp), /Xq9zz7/, path: "config/initializers/x.rb")).to eq([])
    end

    it "keeps a secret heredoc carried from a line before when more readings are open than it carries" do
      lines = [ "token = y /'/", 'password = x.split /"/', "PRIVATE_KEY = <<~PEM", "  password = <<~B", *Array.new(52) { |i| "  line#{i}" },
                "  Xq9zz7Kp2mWv4Lr8", "PEM" ]

      expect(described_class.call(lines.join("\n"))).not_to include("Xq9zz7Kp2mWv4Lr8")
      expect(described_class.redact_source_lines(lines, path: "config/initializers/x.rb").join("\n")).not_to include("Xq9zz7Kp2mWv4Lr8")
      expect(described_class.matching_source_lines(lines, /Xq9zz7/, path: "config/initializers/x.rb")).to eq([])
    end

    it "shows a line pattern matches as the whole file shows it, for each value that goes on past its line" do
      [ [ strings, "config/initializers/x.rb" ], [ statements, "config/initializers/x.rb" ], [ misreads, "config/initializers/x.rb" ],
        [ doubts, "config/initializers/x.rb" ], [ scripts, "app/javascript/config.js" ] ].each do |text, path|
        lines = text.lines.map(&:chomp)
        whole = described_class.redact_source_lines(lines, path: path)
        [ /[A-Z][a-z0-9][A-Za-z0-9]{14}/, /kept_after/, /\b(?:if|rescue|case|begin)\b/, /\A\s*[.?:]/ ].each do |pattern|
          expected = whole.each.with_index(1).filter_map { |line, number| [ number, line ] if line.match?(pattern) }
          expect(described_class.matching_source_lines(lines, pattern, path: path)).to eq(expected), "#{path} #{pattern.source}"
        end
        expect(described_class.matching_source_lines(lines, /[A-Z][a-z0-9][A-Za-z0-9]{14}/, path: path)).to eq([])
      end
    end

    it "finds an opener by its cheap check on every line the reader leaves a value open on, so no such line is skipped" do
      lines = File.readlines(__FILE__, chomp: true) + [ strings, statements, misreads, doubts, scripts ].flat_map { |text| text.lines.map(&:chomp) }
      opening = [ false, true ].flat_map do |templates|
        lines.select do |line|
          _, heredocs, open = described_class.send(:code_values, line, keep_placeholders: true, templates: templates) { |_name, contents| contents.nil? }
          heredocs || (open && !described_class::ValueExpression.trailing?(open[1]))
        end
      end

      expect(opening.size).to be > 100
      expect(opening.reject { |line| line.match?(described_class::MAY_OPEN) }).to eq([])
    end

    it "reads values left open, strings, chains and statements on every line in linear time", :cpu_timed do
      block = %(token = live ?\n  "Xk2mQ9pLw7Rt5mQ9" :\n  "test"\n) + strings + statements + misreads + doubts
      reads = { whole: ->(text) { redact(text) },
                match: ->(text) { described_class.matching_source_lines(text.lines.map(&:chomp), /kept_after/, path: "config/initializers/x.rb") } }
      reads.each do |name, read|
        base = cpu_seconds(gc: false) { read.call(block * 50) }
        limit = 24 * [ base, 0.02 ].max
        # A slow moment on a shared runner is not the read's cost, so a call over the limit runs again; a quadratic one never gets under.
        tries = [ cpu_seconds(gc: false) { read.call(block * 400) } ]
        tries << cpu_seconds(gc: false) { read.call(block * 400) } while tries.min >= limit && tries.size < 3
        expect(tries.min).to be < limit, "#{name}: #{base.round(3)}s then #{tries.map { |seconds| seconds.round(3) }}"
      end
    end

    it "reads a line of many regexps, percent literals or comments that never close in linear time", :cpu_timed do
      [ [ "", "token = /[/ " ], [ "", "key: /[/, " ], [ "", "token = %r{ " ], [ "", "token = %i[ " ], [ "", "token = /\#{\" " ],
        [ "\"", "token = %q( " ] ].each do |lead, head|
        # A name's read looks a fixed span ahead, less for the names near the line's end: long units keep those few.
        unit = "#{head}#{'a' * 52} "
        reads = { whole: ->(count) { described_class.redact_source_lines([ lead + (unit * count) ], path: "config/initializers/x.rb") },
                  match: ->(count) { described_class.matching_source_lines([ lead + (unit * count) ], /kept_after/, path: "config/initializers/x.rb") },
                  call: ->(count) { described_class.call(lead + (unit * count)) } }
        reads.each do |name, read|
          base = cpu_seconds(gc: false) { read.call(500) }
          limit = 32 * [ base, 0.02 ].max
          tries = [ cpu_seconds(gc: false) { read.call(4_000) } ]
          tries << cpu_seconds(gc: false) { read.call(4_000) } while tries.min >= limit && tries.size < 3
          expect(tries.min).to be < limit, "#{head} #{name}: #{base.round(3)}s then #{tries.map { |seconds| seconds.round(3) }}"
        end
      end
    end
  end

  describe "a secret-named value in Ruby source, read from its syntax tree" do
    # A name in a heredoc body or a string the line reader takes for code hides every head after it from that reader.
    let(:hiding) { [ "USAGE = <<~MD", "  Stripe.api_keys = {", "MD", 'HINT = "Call it like this', "and then that", '"' ] }
    let(:secret) { "Xq9zz7Kp2mWv4Lr8" }
    let(:shapes) do
      { array: [ "token = [", %(  "#{secret}"), "]" ], ternary: [ "password = live ?", %(  "#{secret}" :), '  "test"' ],
        heredoc: [ "API_SECRET = <<~KEY", "  #{secret}", "KEY" ], fetch: [ 'api_key = ENV.fetch("API_KEY",', "  \"#{secret}\")" ],
        or: [ 'token = ENV["TOKEN"] ||', %(  "#{secret}") ], joined: [ 'secret = "Xq9zz7" \\', '  "Kp2mWv4Lr8"' ],
        percent: [ "token = %q(", "  #{secret}", ")" ], index: [ %(config[:secret_key] = "#{secret}") ],
        method: [ "def api_token", %(  "#{secret}"), "end" ],
        targets: [ %(user, password = "admin", "#{secret}") ], number: [ "pin = 4111111111111111111" ],
        credentials: [ "x = Rails.application.credentials.fetch(:payments,", %(  "#{secret}") ],
        credentials_block: [ %(x = Rails.application.credentials.fetch(:payments) { "#{secret}" }) ],
        fetch_block: [ 'x = ENV.fetch "API_TOKEN" do', %(  "#{secret}"), "end" ],
        after_splat: [ %(a, *b, token = "x", "y", "#{secret}") ], after_splat_across: [ %(a, *b, token = "x", "y",), %(  "#{secret}") ],
        splat: [ %(a, *tokens = "x", "#{secret}") ], nested: [ %{(a, token), b = ["x", "#{secret}"], "y"} ],
        method_freeze: [ "def api_key", %(  "#{secret}".freeze), "end" ], method_return: [ "def api_key", %(  return "#{secret}"), "end" ],
        method_case: [ "def api_key", "  case env", %(  when :live then "#{secret}"), "  end", "end" ],
        method_heredoc: [ "def api_key", "  <<~KEY.strip", "    #{secret}", "  KEY", "end" ],
        let_last: [ "let(:token) do", '  prefix = "x"', %(  "#{secret}"), "end" ], let_bare: [ "let :api_key do", %(  "#{secret}"), "end" ],
        comment_in_index: [ "h[:api_key # primary", "] = cond ?", %(  "#{secret}" : "y") ],
        comment_in_target: [ "(a, token # primary", %{), b = ["x", "#{secret}"], "y"} ],
        const_set: [ "Object.const_set(:API_KEY,", %(  "#{secret}") ], ivar_set: [ %(instance_variable_set(:@token, "#{secret}")) ],
        cvar_set: [ "class_variable_set(:@@token,", %(  live ? "#{secret}" : "y") ], send: [ %(send(:api_key=, "#{secret}")) ],
        public_send: [ "config.public_send(:api_key=,", %(  "#{secret}") ], dunder_send: [ %(config.__send__("token=", "#{secret}")) ],
        config_accessor: [ "config_accessor :api_key do", %(  "#{secret}"), "end" ], config_accessor_line: [ %(config_accessor :api_key do "#{secret}" end) ],
        mattr_accessor: [ "mattr_accessor :api_token do", %(  "#{secret}"), "end" ], cattr_reader: [ %(cattr_reader :api_token do "#{secret}" end) ],
        cattr_writer: [ "cattr_writer :password do", %(  "#{secret}"), "end" ],
        accessor_option: [ "mattr_accessor :api_token, instance_writer: false do", %(  "#{secret}"), "end" ],
        accessor_paren: [ %(cattr_accessor(:api_token, instance_accessor: false) { "#{secret}" }) ],
        accessor_config: [ "config_accessor :api_key, instance_writer: false do", %(  "#{secret}"), "end" ],
        accessor_names: [ "mattr_accessor :api_token, :other do", %(  "#{secret}"), "end" ],
        hash: [ "API_KEYS = {", %(  stripe: "#{secret}"), "}" ], hash_line: [ %(API_KEYS = { "stripe" => "#{secret}" }.freeze) ],
        hash_nested: [ "config.secrets = {", "  production: {", %(    stripe: "#{secret}",), %(    region: "useast"), "  }", "}" ],
        subject_built: [ "subject(:password) do", %(  pw = "#{secret}"), "  pw", "end" ], let_built: [ "let(:api_token) do", %(  v = "#{secret}"), "  v.freeze", "end" ],
        fetch_next: [ %(x = ENV.fetch("API_TOKEN") { |k| next "#{secret}" if k; nil }) ],
        credentials_built: [ "x = Rails.application.credentials.fetch(:stripe) do", %(  v = "#{secret}"), "  v.strip", "end" ],
        nested_twice: [ %{(a, (b, token)), c = ["x", ["y",}, %(  "#{secret}"]], 1) ],
        nested_comment: [ "(a, (b, token # primary", %{)), c = ["x", ["y", "#{secret}"]], 1} ] }
    end

    def shown?(lines)
      text = lines.join("\n")
      [ "Xq9zz7", "Kp2mWv4Lr8", "4111111111111111111" ].any? { |part| text.include?(part) }
    end

    def numbered(lines, pattern)
      lines.each.with_index(1).filter_map { |line, number| [ number, line ] if line.match?(pattern) }
    end

    it "filters every literal of the value where the line reader no longer sees the name, or never read it" do
      shapes.flat_map { |shape, value| [ [ shape, hiding + value ], [ "#{shape} alone", value ] ] }.each do |shape, lines|
        whole = described_class.redact_source_lines(lines, path: "config/initializers/x.rb")
        match = described_class.matching_source_lines(lines, /\S/, path: "config/initializers/x.rb")

        expect(shown?(whole)).to be(false), shape.to_s
        expect(match).to eq(numbered(whole, /\S/)), shape.to_s
        expect(described_class.redact_source("#{lines.join("\n")}\n", path: "Rakefile")).to eq("#{whole.join("\n")}\n"), shape.to_s
      end
    end

    it "filters a span the line reader kept when a part it kept could sit in more than one place" do
      text = 'b"=a=;;bb;=b'
      shown = 'b"=[FILTERED]b[FILTERED];=b'

      expect(described_class.send(:with_spans, text, shown, [ [ 7, 8 ] ])).to eq('b"=[FILTERED];=b')
      expect(described_class.send(:with_spans, text, shown, [ [ 4, 6 ] ])).to eq(shown)
    end

    it "filters a literal after a regexp longer than the line reader looks ahead" do
      [ %(password = x =~ /#{'a' * 5_000}/ ? "#{secret}" : "y"), %(token = x[%r{#{'a' * 5_000}}] || "#{secret}") ].each do |line|
        expect(described_class.redact_source_lines([ line ], path: "lib/x.rb").first).not_to include(secret)
        expect(described_class.matching_source_lines([ line ], /Xq9zz7/, path: "lib/x.rb")).to eq([])
      end
    end

    it "shows a line that names a secret but holds none as the line reader shows it" do
      lines = <<~'RUBY'.lines.map(&:chomp)
        token = ENV["API_TOKEN"]
        secret = Rails.application.credentials.dig(:stripe, :secret_key)
        password = ENV.fetch("DB_PASSWORD") { nil }
        api_key = ENV.fetch("API_KEY", nil)
        token_url = "https://example.com/oauth/token"
        pin_length = 6
        TOKEN_NAMES = %w[auth_token refresh_token]
        api_key = params[:api_key]
        config.filter_parameters += [:passw, :secret, :token]
        def auth_header
          "Authorization"
        end
        describe "token" do
          it { expect(token).to eq("abc") }
        end
        secret_key = "users.index.title"
        token = "#{prefix}-#{id}"
        let(:api_token) { "test-token-#{SecureRandom.hex(8)}" }
        notify(device_token: "browser-#{i}")
        @api_key = "partner-account-#{user.id}-prod"
        key = "views/posts/1"
        factory :api_key do
          name { 'Integration partner' }
          scope { ['valuation_tool'] }
        end
        trait :with_password do
          first_name { 'Jonathan' }
          last_name { 'Applebaum' }
        end
        context :password do
          let(:first) { 'Jonathan' }
          let(:last) { 'Applebaum' }
        end
        API_KEYS = {
          enabled: true, url: "https://api.example.com/v1", env: "STRIPE_API_KEY", timeout: 30, file: "./secrets/stripe.txt"
        }.freeze
        let(:credentials) { { username: "jane", region: "useast" } }
        let(:credentials) { [ { "username" => "username01", "description" => "description-a" } ] }
        credentials_reminder = { url: "/buyers/tasklist?open=1", category: "payments_purchases" }
        TOKEN_MESSAGES = {
          expired: "Your session token has expired"
        }
        let(:credentials) do
          { username: "testuser01", region: "useast" }
        end
        post login_path, params: { credentials: { login: "janedoe1", remember: "remember" } }
        TOKEN = {
          issuer: "backoffice",
          audience: "mobileclients",
        }.freeze
      RUBY

      expect(described_class.redact_source_lines(hiding + lines, path: "app/models/x.rb")).to eq(hiding + lines)
      expect(described_class.matching_source_lines(hiding + lines, /\S/, path: "app/models/x.rb")).to eq(numbered(hiding + lines, /\S/))
    end

    it "leaves text that is not Ruby to the line reader, and Ruby with no path to it when the text does not parse" do
      allow(described_class::RubyValues).to receive(:each).and_call_original
      lines = hiding + shapes[:array]
      [ "app/javascript/x.js", "config/x.yml", "docs/x.md" ].each { |path| described_class.redact_source_lines(lines, path: path) }
      described_class.matching_source_lines(lines + [ "end" ], /\S/)
      expect(described_class::RubyValues).not_to have_received(:each)

      expect(shown?(described_class.matching_source_lines(lines, /\S/).map(&:last))).to be(false)
    end

    it "falls back to the line reader when the tree cannot be read" do
      lines = hiding + shapes[:array]
      allow(described_class).to receive(:ruby_value_spans).and_return({})
      reader = [ described_class.redact_source_lines(lines, path: "lib/x.rb"), described_class.matching_source_lines(lines, /\S/, path: "lib/x.rb") ]
      allow(described_class).to receive(:ruby_value_spans).and_call_original

      [ StandardError, SystemStackError ].each do |error|
        allow(described_class::RubyValues).to receive(:each).and_raise(error)
        expect([ described_class.redact_source_lines(lines, path: "lib/x.rb"),
                 described_class.matching_source_lines(lines, /\S/, path: "lib/x.rb") ]).to eq(reader)
      end
    end

    it "reads a file of secret-named values, a line of them both readers filter, or a line of names that are no heads, in linear time", :cpu_timed do
      block = (hiding + shapes.values.flatten).join("\n") + "\n"
      unit = %(x = { password: "#{secret}", token: [ "Ab3dEf6hIj9kLm2q" ] }; )
      reads = { whole: ->(count) { described_class.redact_source(block * count, path: "lib/x.rb") },
                match: ->(count) { described_class.matching_source_lines((block * count).lines.map(&:chomp), /kept_after/, path: "lib/x.rb") },
                line: ->(count) { described_class.redact_source_lines([ unit * count * 20 ], path: "lib/x.rb") },
                names: ->(count) { described_class.matching_source_lines([ "x = #{'token.a + ' * count * 40}1" ], /kept_after/, path: "lib/x.rb") } }
      reads.each do |name, read|
        base = cpu_seconds(gc: false) { read.call(50) }
        limit = 24 * [ base, 0.02 ].max
        tries = [ cpu_seconds(gc: false) { read.call(400) } ]
        tries << cpu_seconds(gc: false) { read.call(400) } while tries.min >= limit && tries.size < 3
        expect(tries.min).to be < limit, "#{name}: #{base.round(3)}s then #{tries.map { |seconds| seconds.round(3) }}"
      end
    end
  end

  describe "a secret-named value across lines in YAML, read from Psych's tree" do
    let(:secret) { "Xq9zz7Kp2mWv4Lr8" }
    let(:shapes) do
      { next_line: [ "password:", "  #{secret}" ], folded: [ "api_secret: >", "  #{secret}" ], literal: [ "auth_token: |", "  #{secret}" ],
        plain: [ "secret_key: Xq9zz7", "  Kp2mWv4Lr8" ], symbol: [ ":password:", "  #{secret}" ],
        nested: [ "production:", "  db:", "    password: >-", "      #{secret}" ],
        named: [ "env:", "  - name: API_TOKEN", "    value: |", "      #{secret}" ], named_key: [ "PAYMENTS_SECRET_KEY:", "  value: |", "    #{secret}" ],
        crlf: [ "password: |\r", "  #{secret}\r" ], anchored: [ %(password: &pw !!str "Xq9zz7), %(  Kp2mWv4Lr8") ],
        lone_cr: [ "a: 1 # x\ry: 2", "password: |", "  #{secret}" ], line_separator: [ "# note \u2028 here", "password: |", "  #{secret}" ],
        next_line_char: [ "title: \"a\u0085b\"", "api_token: >", "  #{secret}" ],
        sequence: [ "api_tokens:", "  - #{secret}", "  - abc" ], sequence_alone: [ "secrets:", "  - #{secret}" ],
        flow_sequence: [ "api_tokens: [", "  #{secret},", "  abc ]" ], flow_sequence_line: [ "api_tokens: [#{secret}]" ],
        flow_mapping: [ "redis: { host: localhost, password: #{secret} }" ], flow_mapping_alone: [ "db: { password: #{secret} }" ],
        erb: [ "<% if true %>", "password: |", "  #{secret}", "<% end %>" ],
        erb_across: [ "<%= render 'x',", "  é: 1 %>", "api_token: |", "  #{secret}" ],
        alias: [ "shared: &s", "  #{secret}", "password: *s" ], alias_line: [ "shared: &s #{secret}", "password: *s" ],
        alias_sequence: [ "shared: &s", "  - #{secret}", "api_tokens: *s" ], alias_in_sequence: [ "a: &s #{secret}", "secrets:", "  - *s" ],
        mapping: [ "api_keys:", "  stripe: #{secret}" ], mapping_block: [ "api_keys:", "  stripe: |", "    #{secret}" ],
        mapping_deep: [ "secrets:", "  production:", "    stripe: \"#{secret}\"" ],
        mapping_alias: [ "shared: &s", "  stripe: #{secret}", "api_keys: *s" ],
        name_sibling: [ "api_token:", "  name: primary", "  value: |", "    #{secret}" ],
        erb_first_block: [ "private_key: |", %(  <%= "x" %>), "  #{secret}" ], erb_first_folded: [ "secret_key_base: >", "  <%= x %>", "  #{secret}" ],
        erb_first_comment: [ "password: |", "  <%# note %>", "  #{secret}" ],
        erb_key: [ "<%= Rails.env %>:", "  password: |", "    #{secret}" ],
        erb_key_or: [ "<%= ENV['RAILS_ENV'] || 'development' %>:", "  secret_key_base: |", "    #{secret}" ],
        cr_after_secret: [ "password: |", "  #{secret}", "note: a\rb: c" ], next_line_after_secret: [ "password: |", "  #{secret}", "note: a\u0085b: c" ] }
    end

    def reader(lines, path)
      allow(described_class).to receive(:yaml_value_spans).and_return({})
      described_class.redact_source_lines(lines, path: path)
    ensure
      allow(described_class).to receive(:yaml_value_spans).and_call_original
    end

    it "filters the lines of a secret's value that runs past its key's line" do
      shapes.each do |shape, lines|
        whole = described_class.redact_source_lines(lines, path: "config/settings.yml")

        expect([ "Xq9zz7", "Kp2mWv4Lr8" ].none? { |part| whole.join("\n").include?(part) }).to be(true), shape.to_s
        expect(described_class.matching_source_lines(lines, /\S/, path: "config/settings.yml")).to eq(whole.each.with_index(1).map { |line, number| [ number, line ] }), shape.to_s
        expect(described_class.redact_source("#{lines.join("\n")}\n", path: "config/x.yaml")).to eq("#{whole.map { |line| line.chomp("\r") }.join("\n")}\n"), shape.to_s
      end
    end

    it "shows what the line reader shows when the value is no secret, and filters what it filters" do
      lines = <<~YAML.lines.map(&:chomp)
        token_url: >
          https://example.com/oauth/token
        password_help: |
          Use at least eight characters
          and a digit.
        secret_names:
          - api_key
        api_tokens:
          - STRIPE_API_TOKEN
          - https://example.com/token
        redis: { host: localhost, password: false, token_url: https://example.com/t, api_key: STRIPE_API_KEY }
        timeouts: &timeout 3000
        api_token: *timeout
        api_keys:
          enabled: true
          timeout: 30
          url: https://api.example.com/v1
          env: STRIPE_API_KEY
        auth_token:
          name: production_primary
          value: <%= ENV["AUTH_TOKEN"] %>
        credentials:
          - username: username01
            description: description-a
        credentials_reminder:
          category: payments_purchases
        secrets:
          db_password:
            file: ./secrets/db_password.txt
            external: true
          stripe:
            scope: read_write_all
        env:
          - value: production-primary
          - name: API_TOKEN
            value: <%= ENV["API_TOKEN"] %>
        description: |
          #{secret}
        api_key: #{secret}
        password: >
          <%= ENV["DB_PASSWORD"] %>
        mode: |
          token: #{secret}
        env:
          secret:
            - DATABASE_URL
            - REDIS_URL
            - AWS_REGION
        mailer: { secret: [ RAILS_MASTER_KEY, SENTRY_DSN, MAILER_HOST ] }
        registry:
          password:
            - GHCR_PAT
        services:
          web:
            secrets:
              - stripe_webhook
        token:
          issuer: myapplication
          audience: mobileclients
        passwords:
          complexity: uppercase
          history: remember
      YAML

      expect(described_class.redact_source_lines(lines, path: "config/settings.yml")).to eq(reader(lines, "config/settings.yml"))
      expect(reader(lines, "config/settings.yml")).to include("  #{secret}")
    end

    it "leaves a locale file, and text Psych cannot read, to the line reader" do
      lines = shapes.values.flatten
      expect(described_class.redact_source_lines(lines, path: "config/locales/en.yml")).to eq(reader(lines, "config/locales/en.yml"))

      erb = [ "<% if Rails.env.production? %>", "password:", "  #{secret}", "<% end %>", "\t: [" ]
      expect(described_class.redact_source_lines(erb, path: "config/settings.yml.erb")).to eq(reader(erb, "config/settings.yml.erb"))

      allow(Psych).to receive(:parse_stream).and_raise(Psych::SyntaxError.new("x.yml", 1, 1, 0, "bad", "context"))
      expect(described_class.redact_source_lines(lines, path: "config/settings.yml")).to eq(reader(lines, "config/settings.yml"))
    end

    it "reads anchors given again, ERB tags and mappings under a name secrets go by in linear time", :cpu_timed do
      units = { aliases: ->(i) { [ "a#{i}: &x #{secret}", *%w[password api_token auth_secret api_key].map { |name| "#{name}_#{i}: *x" } ] },
                erb: ->(i) { [ "k#{i}: <%= v %>", "<% if x %>", "token_#{i}: |", "  #{secret}", "<% end %>" ] },
                unclosed: ->(i) { [ "k#{i}: <% v", "token_#{i}: |", "  #{secret}" ] },
                nested: ->(i) { [ "credentials_#{i}:", "  s: &s#{i}", "    region: us-east-1", "    key: *x", "  c: *s#{i}", "x: &x y" ] } }
      units.each do |name, unit|
        read = ->(count) { described_class.redact_source_lines((0...count).flat_map(&unit), path: "config/settings.yml") }
        base = cpu_seconds(gc: false) { read.call(50) }
        limit = 24 * [ base, 0.02 ].max
        tries = [ cpu_seconds(gc: false) { read.call(400) } ]
        tries << cpu_seconds(gc: false) { read.call(400) } while tries.min >= limit && tries.size < 3
        expect(tries.min).to be < limit, "#{name}: #{base.round(3)}s then #{tries.map { |seconds| seconds.round(3) }}"
      end
    end
  end

  describe ".source_slice" do
    it "filters a slice by the rules of the file it was read from" do
      expect(described_class.source_slice(%(<%= turbo_stream_from "room", token: "#{'q1' * 10}" %>), path: "app/views/rooms/show.html.erb"))
        .to eq(%(<%= turbo_stream_from "room", token: "[FILTERED]" %>))
      expect(described_class.source_slice("  password: hunter2hunter2", path: "config/settings.yml")).to eq("  password: [FILTERED]")
      expect(described_class.source_slice(nil, path: nil)).to be_nil
    end
  end

  describe ".payload_tokens" do
    shapes = {
      github: %w[gh p_].join + ("a" * 36), github_oauth: %w[gh o_].join + ("b" * 36),
      github_fine: %w[github _pat_].join + ("c" * 40), stripe: %w[sk_ live_].join + ("d" * 24),
      stripe_restricted: %w[rk_ live_].join + ("e" * 24), aws: %w[AK IA].join + ("F" * 16),
      aws_session: %w[AS IA].join + ("G" * 16), slack: %w[xo xb-].join + ("1" * 12),
      google: %w[AI za].join + ("H" * 35), hugging_face: %w[hf _].join + ("i" * 34),
      slack_webhook: "https://#{%w[hooks.slack .com].join}/services/T0AAAAAAA/B0BBBBBBB/#{'j1' * 12}",
      discord_webhook: "https://#{%w[discord .com].join}/api/webhooks/123456789012345678/#{'k-2' * 20}",
      teams_webhook: "https://shop.#{%w[webhook .office.com].join}/webhookb2/#{'a1b2c3d4-' * 4}@#{'e5f6' * 8}/IncomingWebhook/#{'9f' * 16}/#{'0a1b' * 8}",
      teams_legacy_webhook: "https://#{%w[outlook .office.com].join}/webhook/#{'a1b2c3d4-' * 4}@#{'e5f6' * 8}/IncomingWebhook/#{'9f' * 16}/#{'0a1b' * 8}",
      zapier_webhook: "https://#{%w[hooks.zapier .com].join}/hooks/catch/1234567/abc9xyz/",
      jwt: [ %w[eyJ hbGciOiJIUzI1NiJ9].join, %w[eyJ zdWIiOiIxMjM0NTY3ODkwIn0].join, "abc123def456ghi" ].join("."),
      pem: "#{%w[-----BEGIN \ RSA\ PRIVATE\ KEY-----].join}\n#{'M' * 64}\n-----END RSA PRIVATE KEY-----"
    }

    it "filters each vendor token shape wherever it sits in the payload, a hash key and a route name too" do
      shapes.each do |kind, token|
        payload = { routes: [ { path: "/hook/#{token}", name: "hook_#{token}" } ], jobs: { token => [ "queue #{token}" ] } }
        expect(described_class.payload_tokens(payload))
          .to eq({ routes: [ { path: "/hook/[FILTERED]", name: "hook_[FILTERED]" } ], jobs: { "[FILTERED]" => [ "queue [FILTERED]" ] } }), kind.to_s
      end
    end

    it "leaves ordinary route, queue, table and column names, and what only a key's name marks" do
      payload = {
        routes: [ { path: "/api/v1/users/:id/access_tokens", name: "api_v1_user_access_tokens", verb: "GET" } ],
        jobs: [ { queue: "low_priority" }, { queue: "mailers" }, { queue: "github_sync" } ],
        schema: { "oauth_access_tokens" => { columns: [ "github_access_token", "skip_test_runs", "task_live_status", "AKIAPROXY" ] } },
        models: { "Commit" => { sha: "a1b2c3d4" * 5, password: "hunter2hunter2", hook: "/hooks/#{%w[gh p_].join}short" } },
        counts: [ 1, 2.5, nil, true, :sym ]
      }
      expect(described_class.payload_tokens(payload)).to eq(payload)
    end

    it "keeps a snake_case name holding a Stripe prefix, and filters a key of Stripe's length" do
      %w[use_sk_live_credentials use_rk_live_credentials sk_live_short12345678901].each do |name|
        expect(described_class.redact_source(name)).to eq(name), name
        expect(described_class.payload_tokens([ name ])).to eq([ name ]), name
      end
      expect(described_class.redact_source("use_#{%w[sk_ live_].join}#{'d' * 24}")).to eq("use_[FILTERED]")
      expect(described_class.payload_tokens([ "region_#{%w[AS IA].join}PACIFICNORTHEAST" ])).to eq([ "region_[FILTERED]" ])
    end

    it "walks a Set, a Struct and a Data value, keeping their class, and keeps a Hash's default proc" do
      token = %w[gh p_].join + ("a" * 36)
      pair = Struct.new(:name, :value)
      expect(described_class.payload_tokens(Set[token, "plain"])).to eq(Set["[FILTERED]", "plain"])
      expect(described_class.payload_tokens(pair.new("hook", token))).to eq(pair.new("hook", "[FILTERED]"))
      if defined?(Data)
        point = Data.define(:path, :count)
        expect(described_class.payload_tokens(point.new(path: "/h/#{token}", count: 1))).to eq(point.new(path: "/h/[FILTERED]", count: 1))
      end
      hash = Hash.new { |h, k| h[k] = [] }
      hash[:paths] = [ token ]
      walked = described_class.payload_tokens(hash)
      expect(walked[:paths]).to eq([ "[FILTERED]" ])
      expect(walked[:other]).to eq([])
    end

    it "filters a Google key, a Hugging Face token and a webhook's address in a log line and a source line" do
      line = "post #{shapes[:slack_webhook]} key #{shapes[:google]} with #{shapes[:hugging_face]} to #{shapes[:discord_webhook]} ok"
      expect(described_class.redact_log_line(line)).to eq("post [FILTERED] key [FILTERED] with [FILTERED] to [FILTERED] ok")
      expect(described_class.redact_source_line(%(HOOK = "#{shapes[:slack_webhook]}"))).to eq(%(HOOK = "[FILTERED]"))
      %i[teams_webhook teams_legacy_webhook zapier_webhook].each do |kind|
        expect(described_class.redact_log_line("post #{shapes[kind]} ok")).to eq("post [FILTERED] ok"), kind.to_s
        expect(described_class.redact_source_line(%(HOOK = "#{shapes[kind]}"))).to eq(%(HOOK = "[FILTERED]")), kind.to_s
      end
      expect(described_class.redact_log_line("see https://hooks.slack.com/ and hf_short and AIza in the docs"))
        .to eq("see https://hooks.slack.com/ and hf_short and AIza in the docs")
    end

    it "reads a long hostile value in linear time" do
      [ "#{%w[gh p_].join}a" * 25_000, "-----BEGIN PRIVATE KEY-----" * 4_000, "eyJ." * 25_000, "_sk_live_" * 12_000, "xoxb-" * 20_000,
        "AIza" * 25_000, "hf_" * 30_000, "https://hooks.slack.com/services/" * 3_000, "discord.com/api/webhooks/1/" * 4_000,
        "a-" * 50_000, "a_" * 50_000, "a." * 50_000, "#{"a" * 62}." * 2_000, "https://a.webhook.office.com/webhookb2/" * 3_000, "outlook.office.com/webhook/" * 4_000,
        "hooks.zapier.com/hooks/catch/1/" * 4_000 ].each do |text|
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        described_class.payload_tokens([ text ])
        expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1.0
      end
    end
  end

  # A PEM key written across lines is only a key between its markers, which a
  # single line cannot see.
  describe ".redact_source_lines" do
    it "filters each line of a PEM body and keeps the line count" do
      lines = [ "KEY = <<~PEM", "  -----BEGIN RSA PRIVATE KEY-----", "  #{'MIIEow' * 10}", "  #{'AbCd12' * 10}",
                "  -----END RSA PRIVATE KEY-----", "PEM", "token: build(user)" ]

      redacted = described_class.redact_source_lines(lines)

      expect(redacted.size).to eq(lines.size)
      expect(redacted[2]).to eq("  [FILTERED]")
      expect(redacted[3]).to eq("  [FILTERED]")
      expect(redacted.values_at(0, 1, 4, 5, 6)).to eq(lines.values_at(0, 1, 4, 5, 6))
    end

    it "reads a BEGIN marker that code names as code, and ends a block at its first non-body line" do
      lines = [
        %(  { name: "RSA Private Key", regex: /-----BEGIN RSA PRIVATE KEY-----/ },),
        %(  PATTERN = "-----BEGIN RSA PRIVATE KEY-----".freeze),
        %(  MARKER = "-----BEGIN RSA PRIVATE KEY-----"),
        "end",
        "",
        "  def scrub(data)",
        "    data.gsub(PATTERN, '')",
        "  end",
        %(  fake = "-----BEGIN RSA PRIVATE KEY-----),
        "  def after_an_unclosed_marker; end"
      ]

      expect(described_class.redact_source_lines(lines)).to eq(lines)
    end

    it "filters a key written as joined string lines" do
      lines = [ %(KEY = "-----BEGIN RSA PRIVATE KEY-----\\n" \\), %(  "#{'MIIEow' * 10}\\n" \\),
                %(  "#{'AbCd12' * 10}\\n" \\), %(  "-----END RSA PRIVATE KEY-----\\n"), "def after; end" ]

      redacted = described_class.redact_source_lines(lines)

      expect(redacted.values_at(1, 2)).to all(eq("  [FILTERED]"))
      expect(redacted.values_at(3, 4)).to eq(lines.values_at(3, 4))
    end

    it "filters a PGP private key block like a PEM key" do
      lines = [ "-----BEGIN PGP PRIVATE KEY BLOCK-----", "Version: GnuPG v2", "", "lQOYBF#{'aB3dE9' * 10}",
                "#{'Zx8Yw7' * 10}", "=Qm9x", "-----END PGP PRIVATE KEY BLOCK-----", "done" ]

      redacted = described_class.redact_source_lines(lines)

      expect(redacted.values_at(3, 4, 5)).to all(eq("[FILTERED]"))
      expect(redacted.values_at(0, 6, 7)).to eq(lines.values_at(0, 6, 7))
    end

    # A certificate is public: its body is not a key's.
    it "leaves a certificate body alone" do
      lines = [ "-----BEGIN CERTIFICATE-----", "MIIDdzCCAl+gAwIBAgIEAgAAuTANBgkqhkiG9w0BAQUFADBaMQswCQYDVQQGEwJJ", "-----END CERTIFICATE-----" ]

      expect(described_class.redact_source_lines(lines)).to eq(lines)
    end

    # The secret's name and its value sit on different lines: a mapping named by
    # its key, or a list entry named by a sibling `key:` or `name:`.
    describe "a value a secret's name names from another line" do
      let(:v) { "Xk2mQ9pLw7Rt#{'Z4ab'}" }

      def redact(text, path)
        described_class.redact_source_lines(text.lines.map(&:chomp), path: path)
      end

      it "filters a render.yaml entry's and a Kubernetes manifest's value, and leaves the next entry's" do
        render = "    envVars:\n      - key: CLIENT_SECRET\n        value: #{v}\n      - key: RAILS_ENV\n        value: production\n"
        k8s = "        env:\n          - name: DATABASE_PASSWORD\n            value: \"#{v}\"\n          - name: RAILS_ENV\n            value: production\n"

        expect(redact(render, "render.yaml")).to eq([ "    envVars:", "      - key: CLIENT_SECRET", "        value: [FILTERED]",
                                                      "      - key: RAILS_ENV", "        value: production" ])
        expect(redact(k8s, "k8s/web.yml")).to eq([ "        env:", "          - name: DATABASE_PASSWORD", %(            value: "[FILTERED]"),
                                                   "          - name: RAILS_ENV", "            value: production" ])
      end

      it "filters a multi-line app.json entry's value and leaves its description and the next entry" do
        json = %({\n  "env": {\n    "STRIPE_SECRET_KEY": {\n      "description": "Stripe key",\n      "value": "#{v}"\n    },\n) +
               %(    "RAILS_ENV": {\n      "value": "production"\n    }\n  }\n}\n)

        expect(redact(json, "app.json")).to eq(json.lines.map(&:chomp).map { |line| line.sub(v, "[FILTERED]") })
      end

      it "filters a YAML mapping's value under a secret's key, and leaves a boolean, a number and a sibling" do
        yaml = "production:\n  api_token:\n    value: #{v}\n    enabled: true\n  password:\n    value: true\n  timeout:\n    value: 30\n"

        expect(redact(yaml, "config/settings.yml")).to eq(yaml.lines.map(&:chomp).map { |line| line.sub(v, "[FILTERED]") })
      end

      it "names no entry from a sentence, and reads a locale file or Ruby source as it did" do
        [
          [ "      - name: Set API token\n        value: notasecret12345\n", ".github/workflows/ci.yml" ],
          [ "en:\n  password:\n    value: \"Password value\"\n", "config/locales/en.yml" ],
          [ "x = {\n  api_token:\n    value: 12\n}\n", "app/models/x.rb" ]
        ].each { |text, path| expect(redact(text, path)).to eq(text.lines.map(&:chomp)) }
      end
    end
  end

  describe ".env_value" do
    it "hides a value shaped like a secret" do
      [
        "https://0123456789abcdef0123456789abcdef@o123456.ingest.sentry.io/4504",
        "https://hooks.slack-gov.com/services/TABCDEFGH/BABCDEFGH/abcdefghijklmnopqrstuvwx",
        "https://chat.example.com/hooks/qwertyuiopasdfghjklzxcvbnm",
        "https://example.com/api/v1/abcdef0123456789abcdef",
        "https://bucket.s3.amazonaws.com/f?X-Amz-Signature=abc",
        "https://example.com/feed?api_key=abc",
        "123e4567-e89b-12d3-a456-426614174000",
        "ky0FbQDq30QRLyYGW8+URS3swIiF",
        "https://01234567-89ab-cdef-0123-456789abcdef@uploads.example.com",
        "https://deadbeefdeadbeefdeadbeefdeadbeef@o1.ingest.sentry.io/1",
        "${DATABASE_URL:-postgres://app:hunter2pass@db:5432/app}",
        "smtp://ana@example.com:hunter2pass@smtp.example.com:587",
        "mongodb://app:p@ss@db.example.com/app"
      ].each { |value| expect(described_class.env_value("SETTING", value)).to eq("[FILTERED]"), value }
      # Bundler reads a gem server's user and password from BUNDLE_<HOST>.
      expect(described_class.env_value("BUNDLE_GEMS__CONTRIBSYS__COM", "abcd1234:ef567890")).to eq("[FILTERED]")
      expect(described_class.env_value("SIDEKIQ_CREDS", "abcd1234:ef567890")).to eq("[FILTERED]")
      %w[BUNDLE_WITHOUT BUNDLE_MIRROR__ALL BUNDLE_LOCAL__RACK BUNDLE_GITHUB__HTTPS BUNDLE_BUILD__NOKOGIRI].each do |name|
        expect(described_class.env_value(name, "development:test")).to eq("development:test"), name
      end
    end

    it "keeps a path, a host, a class name and a URL with a plain user part" do
      [
        "/opt/app/releases/20261023120000/public",
        "https://d111111abcdef8.cloudfront.net",
        "https://example.com/search?auth_mode=basic",
        "mysql2://root@localhost/app",
        "ApplicationNotificationsJob",
        "TrueFalseEnabledDisabled",
        "SlackNewUserSignUpNotifier",
        "MyAppWebHookReceiverProcessor",
        "HTTPSConnectionPoolManagerFactory",
        "PRODUCTIONDATABASEHOSTNAME",
        "https://github.com/libvips/libvips/releases/download",
        "/Library/Java/JavaVirtualMachines/jdk17/Contents/Home",
        "https://sqs.us-east-1.amazonaws.com/123456789012/MyQueue2",
        "sqlserver://SA@db:1433",
        "amqp://Guest@mq.example.com",
        "https://example.com/webhooks/stripe-events-handler"
      ].each { |value| expect(described_class.env_value("SETTING", value)).to eq(value) }
    end
  end

  describe ".redact_log_line" do
    # Lines as Active Record 8 writes them: MySQL and MariaDB run no prepared statements, so every value is
    # inline, and insert_all and upsert_all put theirs inline on every adapter.
    it "filters a secret column's inline value in each query shape Active Record logs" do
      {
        %q(User Create (1.1ms)  INSERT INTO `users` (`email`, `encrypted_password`, `api_token`, `notes`) VALUES ('a@b.co', '$2a$12$hashhashhash', 'tok9f8e7d6c5b4a', 'it\'s, (x)')) =>
          %q(User Create (1.1ms)  INSERT INTO `users` (`email`, `encrypted_password`, `api_token`, `notes`) VALUES ('[EMAIL]', '[FILTERED]', '[FILTERED]', 'it\'s, (x)')),
        %q(User Update (2.2ms)  UPDATE `users` SET `users`.`encrypted_password` = '$2a$12$newhash', `users`.`api_token` = 'tok\'quoted\\x' WHERE `users`.`id` = 1) =>
          %q(User Update (2.2ms)  UPDATE `users` SET `users`.`encrypted_password` = '[FILTERED]', `users`.`api_token` = '[FILTERED]' WHERE `users`.`id` = 1),
        %q(User Load (0.4ms)  SELECT `users`.* FROM `users` WHERE `users`.`reset_password_token` = 'rst7b3f9e2a1c4d' LIMIT 1) =>
          %q(User Load (0.4ms)  SELECT `users`.* FROM `users` WHERE `users`.`reset_password_token` = '[FILTERED]' LIMIT 1),
        %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` IN ('tokA1b2c3d4e5f6', 'tokB1b2c3d4e5f6')) =>
          %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` IN ('[FILTERED]', '[FILTERED]')),
        %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` != 'tokC1b2c3d4e5f6') =>
          %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` != '[FILTERED]'),
        %q(User Bulk Insert (3.3ms)  INSERT INTO `users` (`email`,`api_token`) VALUES ('x@y.co', 'tokD1b2c3d4e5f6'), ('z@y.co', 'tokE1b2c3d4e5f6') AS `users_values` ON DUPLICATE KEY UPDATE `email`=`users`.`email`) =>
          %q(User Bulk Insert (3.3ms)  INSERT INTO `users` (`email`,`api_token`) VALUES ('[EMAIL]', '[FILTERED]'), ('[EMAIL]', '[FILTERED]') AS `users_values` ON DUPLICATE KEY UPDATE `email`=`users`.`email`),
        %q(User Create (1.1ms)  INSERT INTO "users" ("email", "encrypted_password", "notes") VALUES ('a@b.co', '$2a$12$hash', 'it''s, (x)') RETURNING "id") =>
          %q(User Create (1.1ms)  INSERT INTO "users" ("email", "encrypted_password", "notes") VALUES ('[EMAIL]', '[FILTERED]', 'it''s, (x)') RETURNING "id"),
        %q(User Bulk Insert (0.8ms)  INSERT INTO "users" ("id","email","api_token") VALUES (1, 'x@y.co', 'tokD1b2c3d4e5f6'), (2, 'z@y.co', 'tokE1b2c3d4e5f6') ON CONFLICT  DO NOTHING RETURNING "id") =>
          %q(User Bulk Insert (0.8ms)  INSERT INTO "users" ("id","email","api_token") VALUES (1, '[EMAIL]', '[FILTERED]'), (2, '[EMAIL]', '[FILTERED]') ON CONFLICT  DO NOTHING RETURNING "id"),
        %q(User Update (1.2ms)  UPDATE "users" SET "api_token" = 'tok''quoted\x' WHERE "users"."id" = 1) =>
          %q(User Update (1.2ms)  UPDATE "users" SET "api_token" = '[FILTERED]' WHERE "users"."id" = 1),
        %q(Key Load  SELECT `keys`.* FROM `keys` WHERE `keys`.`otp_secret` = x'616263' AND `keys`.`api_token` NOT IN (_binary'tokZ1b2c3d4e5f6')) =>
          %q(Key Load  SELECT `keys`.* FROM `keys` WHERE `keys`.`otp_secret` = x'[FILTERED]' AND `keys`.`api_token` NOT IN (_binary'[FILTERED]'))
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # A plural secret word ends a name, and a list of recovery codes is one secret; a count stays shown.
    it "filters a value logged under a plural secret name or a list of codes" do
      {
        %q(User Bulk Insert (0.8ms)  INSERT INTO "users" ("id","api_keys","recovery_codes") VALUES (1, 'k1', 'c1 c2') ON CONFLICT  DO NOTHING RETURNING "id") =>
          %q(User Bulk Insert (0.8ms)  INSERT INTO "users" ("id","api_keys","recovery_codes") VALUES (1, '[FILTERED]', '[FILTERED]') ON CONFLICT  DO NOTHING RETURNING "id"),
        %q(User Update (2.2ms)  UPDATE `users` SET `users`.`tokens` = 'tok1', `users`.`backup_codes` = 'b1 b2' WHERE `users`.`id` = 1) =>
          %q(User Update (2.2ms)  UPDATE `users` SET `users`.`tokens` = '[FILTERED]', `users`.`backup_codes` = '[FILTERED]' WHERE `users`.`id` = 1),
        %q(User Load (0.4ms)  SELECT "users".* FROM "users" WHERE (tokens = $1)  [[nil, "tokWHERE11111111"]]) =>
          %q(User Load (0.4ms)  SELECT "users".* FROM "users" WHERE (tokens = $1)  [[nil, "[FILTERED]"]]),
        %q(User Load (0.4ms)  SELECT "users".* FROM "users" WHERE "users"."recovery_codes" = $1 LIMIT $2  [["recovery_codes", "c1 c2"], ["LIMIT", 1]]) =>
          %q(User Load (0.4ms)  SELECT "users".* FROM "users" WHERE "users"."recovery_codes" = $1 LIMIT $2  [["recovery_codes", "[FILTERED]"], ["LIMIT", 1]]),
        %q(Usage Update (0.5ms)  UPDATE "usages" SET "token_count" = '3', "cache_keys" = 'k1' WHERE "usages"."id" = 1) =>
          %q(Usage Update (0.5ms)  UPDATE "usages" SET "token_count" = '3', "cache_keys" = 'k1' WHERE "usages"."id" = 1),
        %q({"accessTokens":["abc123","def456"],"tokensUsed":"12"}) => %q({"accessTokens":"[FILTERED]","tokensUsed":"12"})
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # Rails filters a query string by the app's filter_parameters only, and writes a bracketed name encoded.
    it "filters a query parameter with a secret word anywhere in its bracketed name" do
      {
        %q(Started GET "/s?user[password]=pw1aaaa&user[email]=a&items[0][title]=hi" for ::1) =>
          %q(Started GET "/s?user[password]=[FILTERED]&user[email]=a&items[0][title]=hi" for ::1),
        %q(Started GET "/s?api_keys[]=ak1aaaa&api_keys[]=ak2bbbb&user[tokens][0]=tk1aaaa&q[password_length]=8" for ::1) =>
          %q(Started GET "/s?api_keys[]=[FILTERED]&api_keys[]=[FILTERED]&user[tokens][0]=[FILTERED]&q[password_length]=8" for ::1),
        %q(Started GET "/s?user%5Bbackup_codes%5D%5B%5D=bc1aaaa&user%5Bname%5D=n" for ::1) =>
          %q(Started GET "/s?user%5Bbackup_codes%5D%5B%5D=[FILTERED]&user%5Bname%5D=n" for ::1),
        %q(user[recovery_codes][]=rc1aaaa&user[recovery_codes][]=rc2bbbb) =>
          %q(user[recovery_codes][]=[FILTERED]&user[recovery_codes][]=[FILTERED]),
        %q(Started GET "/settings?integration[api_key][value]=sk9f8e7d6c5b4a3&user[password][new]=hunter2abc&page=2" for ::1) =>
          %q(Started GET "/settings?integration[api_key][value]=[FILTERED]&user[password][new]=[FILTERED]&page=2" for ::1)
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # An LLM client logs its usage as `*_tokens` counts; a token, or a long number under such a name, stays filtered.
    it "keeps a usage count under a plural tokens name" do
      {
        %q({"usage":{"prompt_tokens":123,"completion_tokens":45,"total_tokens":168},"max_tokens":1000}) =>
          %q({"usage":{"prompt_tokens":123,"completion_tokens":45,"total_tokens":168},"max_tokens":1000}),
        %q(input_tokens=1234 output_tokens=56) => %q(input_tokens=1234 output_tokens=56),
        %q(Parameters: {"usage"=>{"prompt_tokens"=>"12"}}) => %q(Parameters: {"usage"=>{"prompt_tokens"=>"12"}}),
        %q(tokens = "abc123def456" api_tokens=1234567890 token=1234 tokens=55) =>
          %q(tokens = "[FILTERED]" api_tokens=[FILTERED] token=[FILTERED] tokens=[FILTERED]),
        %q({"usage":{"inputTokens":12,"outputTokens":34},"maxTokens":1024}) => %q({"usage":{"inputTokens":12,"outputTokens":34},"maxTokens":1024}),
        %q(promptTokens=12 ACCESS_TOKENS=12 accessTokens="abc123def") => %q(promptTokens=12 ACCESS_TOKENS=12 accessTokens="[FILTERED]")
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # A JSON client or a legacy column writes a code list's name in camel case.
    it "filters a camel-cased list of codes, and keeps its count" do
      {
        %q({"recoveryCodes":["rc1aaaa","rc2bbbb"],"backupCodes":"bc1aaaa","otpBackupCodes":"ob1aaaa","recoveryCodesCount":3}) =>
          %q({"recoveryCodes":"[FILTERED]","backupCodes":"[FILTERED]","otpBackupCodes":"[FILTERED]","recoveryCodesCount":3}),
        %q(User Load  SELECT "users".* FROM "users" WHERE "users"."backupCodes" = $1  [["backupCodes", "bc1aaaa"]]) =>
          %q(User Load  SELECT "users".* FROM "users" WHERE "users"."backupCodes" = $1  [["backupCodes", "[FILTERED]"]]),
        %q(Parameters: {"recoveryCodes"=>"rc1aaaa", "otpBackupCodes"=>["ob1aaaa", "ob2bbbb"], "backupCodesCount"=>"4"}) =>
          %q(Parameters: {"recoveryCodes"=>"[FILTERED]", "otpBackupCodes"=>[FILTERED], "backupCodesCount"=>"4"})
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # Rails' filter_parameters leaves a list of codes in Parameters, and every element of it is the secret.
    it "filters a whole list under a secret name, however the line assigns it" do
      {
        %q(Parameters: {"user"=>{"backup_codes"=>["bc1aaaa", "bc2bbbb", "bc3cccc"], "name"=>"n"}}) =>
          %q(Parameters: {"user"=>{"backup_codes"=>[FILTERED], "name"=>"n"}}),
        %q(Parameters: {"user" => {"recovery_codes" => ["rc1aaaa", "rc2bbbb"], "api_keys" => ["ak1aaaa", "ak2bbbb"]}}) =>
          %q(Parameters: {"user" => {"recovery_codes" => [FILTERED], "api_keys" => [FILTERED]}}),
        %q({"user" => {"password" => ["pw1aaaa", "pw2bbbb"]}, "id" => 1}) => %q({"user" => {"password" => [FILTERED]}, "id" => 1}),
        %q(recovery_codes: ["rc1aaaa", "rc2bbbb"] id: 1) => %q(recovery_codes: [FILTERED] id: 1),
        %q(api_keys = ["ak1aaaa", "ak2bbbb"]; id = 1) => %q(api_keys = [FILTERED]; id = 1),
        %q(password=["pw1aaaa","pw2bbbb"] id=1) => %q(password=[FILTERED] id=1),
        %q("backup_codes" => [["bc1aaaa", "bc2, ]bbbb"], ["bc3cccc"]], "id" => 1) => %q("backup_codes" => [FILTERED], "id" => 1),
        %q("backup_codes" => ["bc1aaaa", "bc2bb) => %q("backup_codes" => [FILTERED]),
        %q(Parameters: {"user"=>{"backup_codes"=>{"0"=>"bc1aaaa", "1"=>"bc2bbbb"}, "name"=>"n"}}) =>
          %q(Parameters: {"user"=>{"backup_codes"=>[FILTERED], "name"=>"n"}}),
        %q(API_KEYS=ak1aaaa,ak2bbbb id=1 token=tk1aaaa,user=bob) => %q(API_KEYS=[FILTERED] id=1 token=[FILTERED],user=bob),
        %q({"backup_codes":["bc1aaaa","bc2bbbb"],"api_keys": ["ak1aaaa", "ak2bbbb"]}) =>
          %q({"backup_codes":"[FILTERED]","api_keys": "[FILTERED]"}),
        %q("backup_codes" => ["bc1[aaaa", "bc2bbbb"], "id" => 1) => %q("backup_codes" => [FILTERED], "id" => 1),
        %q(msg="{\"api_keys\"=>[\"k1\", \"SECRETK2\"]}" level=info) => %q(msg="{\"api_keys\"=>[FILTERED]}" level=info),
        %q(API_KEYS=k1,dGVzdGtleQ== RAILS_ENV=production) => %q(API_KEYS=[FILTERED] RAILS_ENV=production),
        %q(SECRET_TOKENS=sk_live_one,c2stbGl2ZS10d28=) => %q(SECRET_TOKENS=[FILTERED]),
        # Nested past what one match reads, the list runs on, so the line ends at the filtered value.
        %q(Parameters: {"backup_codes"=>[["a",["b",["c",["d"]]]],"bc9tail"], "page"=>"2"}) => %q(Parameters: {"backup_codes"=>[FILTERED]),
        %q(Parameters: {"password"=>{"x"=>{"y"=>{"z"=>{"w"=>"v"}}}, "k"=>"pw9tail"}, "page"=>"2"}) => %q(Parameters: {"password"=>[FILTERED])
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # A JSON logger spreads a list over lines: each element line under a secret name is filtered until the list
    # closes, and a line that starts a new entry ends it.
    it "filters a secret list a logger spreads over lines" do
      lines = [ %q(  "user": {), %q(    "backup_codes": [), %q(      "bc1aaaa9",), %q(      "bc2bbbb9"), %q(    ],), %q(    "name": "n"),
                %q(  }), %q(    "password": [), %q(I, [2026-10-23] Started GET "/" for ::1), %q(   "note": "kept") ]

      expect(described_class.redact_log_lines(lines)).to eq([ %q(  "user": {), %q(    "backup_codes": [FILTERED]), "      [FILTERED]",
                                                               "      [FILTERED]", %q(    ],), %q(    "name": "n"), %q(  }),
                                                               %q(    "password": [FILTERED]), %q(I, [2026-10-23] Started GET "/" for ::1),
                                                               %q(   "note": "kept") ])
    end

    # Rails' query log tags end a statement in a comment: no tag is SQL, and only one whose key names a secret
    # has its value filtered. MySQL runs /*! and /*+ as SQL, so those stay SQL.
    it "reads a trailing comment as query log tags, not as SQL" do
      {
        %q(Account Load (0.3ms)  SELECT "accounts".* FROM "accounts" WHERE "accounts"."api_key" = 'v1' LIMIT 1 /*application='App',controller='accounts'*/) =>
          %q(Account Load (0.3ms)  SELECT "accounts".* FROM "accounts" WHERE "accounts"."api_key" = '[FILTERED]' LIMIT 1 /*application='App',controller='accounts'*/),
        %q(SELECT 1 FROM "a" WHERE "a"."name" = 'x' /*application:App,api_token:tok1b2c3d4e5f6a7*/) =>
          %q(SELECT 1 FROM "a" WHERE "a"."name" = 'x' /*application:App,api_token:[FILTERED]*/),
        %q(SELECT 1 FROM "a" WHERE "a"."name" = 'x' /*application='App',secret='s3cret'*/) =>
          %q(SELECT 1 FROM "a" WHERE "a"."name" = 'x' /*application='App',secret='[FILTERED]'*/),
        %q(SELECT 1 FROM `a` WHERE `a`.`name` = 'x' /*!50000 AND `a`.`token` = 't1' */) =>
          %q(SELECT 1 FROM `a` WHERE `a`.`name` = 'x' /*!50000 AND `a`.`token` = '[FILTERED]' */),
        %q(SELECT 1 FROM "a" WHERE "a"."name" = 'a /* b' AND "a"."token" = 't') =>
          %q(SELECT 1 FROM "a" WHERE "a"."name" = 'a /* b' AND "a"."token" = '[FILTERED]'),
        %q(SELECT 1 FROM "a" WHERE "a"."id" = 1 /*application='Demo',password='ab*/cd'*/) =>
          %q(SELECT 1 FROM "a" WHERE "a"."id" = 1 /*application='Demo',password='[FILTERED]'*/),
        %q(SELECT 1 /* don't */ FROM "a" WHERE LOWER("a"."api_token") = 'tok1b2c3') =>
          %q(SELECT 1 /* don't */ FROM "a" WHERE LOWER("a"."api_token") = '[FILTERED]'),
        %q(SELECT 'x' /* 1secret='abc123def456' */) => %q(SELECT 'x' /* 1secret='[FILTERED]' */),
        %q(SELECT 'x' /* app=web,-api_token:abc123def456 */) => %q(SELECT 'x' /* app=web,-api_token:[FILTERED] */),
        %q(SELECT 1 FROM "a" WHERE "a"."id" = 1 /*application='Demo',2password='ab*/cd'*/) =>
          %q(SELECT 1 FROM "a" WHERE "a"."id" = 1 /*application='Demo',2password='[FILTERED]'*/)
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want), line }
    end

    # A uniqueness validation compares through CAST or LOWER, a range through < and BETWEEN, and a unique
    # index's error repeats the duplicate value: each value still meets a secret column.
    it "filters a secret column's value however the statement or its error wraps it" do
      [
        %q(User Exists? (4.2ms)  SELECT 1 AS one FROM `users` WHERE `users`.`api_token` = CAST('tokCASESENS12345' AS BINARY) LIMIT 1),
        %q(User Exists? (5.9ms)  SELECT 1 AS one FROM `users` WHERE LOWER(`users`.`api_token`) = LOWER('tokCOLLBIN123456') LIMIT 1),
        %q(User Exists? (0.6ms)  SELECT 1 AS one FROM "users" WHERE LOWER("users"."api_token") = LOWER('tokLOWER12345678') LIMIT 1),
        %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` >= 'tokGE11111111111'),
        %q(User Load (0.3ms)  SELECT "users".* FROM "users" WHERE "users"."api_token" < 'tokLT11111111111'),
        %q(User Load (0.3ms)  SELECT `users`.* FROM `users` WHERE `users`.`api_token` BETWEEN 'tokBETA111111111' AND 'tokBETZ111111111'),
        %q(User Load (0.3ms)  SELECT "users".* FROM "users" WHERE ('tokREV1111111111' = api_token)),
        %q(SELECT `users`.* FROM `users` WHERE `users`.`api_token` = BINARY 'tokBINARY1111111'),
        %q(INSERT INTO "users" ("notes","api_token") VALUES (ARRAY['a','b'], 'tokARRAY11111111')),
        %q(UPDATE `users` SET `api_token` = 'tokSPLIT' 'tokSPLIT22222222'),
        %q(UPDATE users SET api_token = CONCAT('tokCC', 'tokCC22222222222')),
        %q(REPLACE INTO `users` (`email`, `api_token`) VALUES ('x', 'tokREPLACE111111')),
        %q(ActiveRecord::RecordNotUnique (Trilogy::ProtocolError: 1062: Duplicate entry 'tokDUPLICATE1234' for key 'users.index_users_on_api_token' (trilogy_query_recv)):),
        %q(DETAIL:  Key (api_token)=(tokDUPLICATE1234) already exists.),
        %q(DETAIL:  Key (user_id, api_token)=(5, tokDUPLICATE1234) already exists.),
        %q(User Load (0.4ms)  SELECT "users".* FROM "users" WHERE (api_token = $1)  [[nil, "tokWHERE11111111"]]),
        %q(SELECT 1 FROM users WHERE api_token = E'tok\'SECRETTAIL' LIMIT 1),
        %q(SELECT 1 FROM users WHERE api_token = _binary'tok\'SECRETTAIL' LIMIT 1),
        %q(SELECT * FROM users WHERE api_token IS NOT DISTINCT FROM 'tokDISTINCT11111'),
        %q(INSERT INTO users (api_token) SELECT 'tokSELECT1111111'),
        %q(INSERT INTO "users" ("name","api_token","bio") VALUES ('c\', 'tokPGBACKSLASH11', 'has `tick`') ON CONFLICT  DO NOTHING),
        %q(ActiveRecord::RecordNotUnique: Trilogy::ProtocolError: 1062: Duplicate entry 'tokCUSTOMINDEX11' for key 'users.users_uniq_rpt'),
        %q(DETAIL:  Key (lower(api_token::text))=(tokLOWERINDEX111) already exists.),
        "DETAIL:  Key (api_token)=(tok(UNBALANCED11) already exists.",
        "DETAIL:  Key (api_token)=(tokCUTOFF1111111",
        "ActiveRecord::RecordNotUnique: Mysql2::Error: Duplicate entry 'tokCUTOFF1111111",
        %q(DETAIL:  Failing row contains (5, null, a b, tokFAILROW111111, 2026-10-23 00:00:00).),
        "DETAIL:  Failing row contains (5, (x), tokFAILCUT111111",
        %q(SELECT * FROM users WHERE "api_token" COLLATE "C" = 'tokCOLLATE111111'),
        %q(SELECT * FROM users WHERE api_token::text = 'tokCAST111111111'),
        %q(SELECT * FROM `users` WHERE JSON_EXTRACT(`settings`, '$.api_token') = 'tokJSON111111111'),
        %q(  WHERE LOWER(api_token) = LOWER('tokCONTINUED1111')),
        %q(SELECT * FROM `users` WHERE `api_token` = "tokDOUBLEQUOTE11"),
        %q(SELECT * FROM `users` WHERE `api_token` = "tok\"ESCAPED111111" LIMIT 1),
        %q(SELECT * FROM `users` WHERE `api_token` IN ("tokDQIN111111111", "x")),
        %q(INSERT INTO users VALUES (1, 'tokNOCOLUMNS1111')),
        %q(REPLACE INTO `users` VALUE (1, "tokVALUE11111111")),
        %q(SELECT TBL.*, 'admin' AS role FROM `TBL` WHERE `TBL`.`name` = 'O\'Brien' AND `TBL`.`api_token` IN ('tokESCAPED111111', 'tokESCAPED222222')),
        %q(SELECT * FROM t WHERE name = 'O\'Brien' AND api_token IN ('tokFINDBYSQL1111','tokFINDBYSQL2222') AND LOWER(api_token) = LOWER('tokFINDBYSQL3333')),
        %q(UPDATE `users` SET `settings` = '{\"api_key\":\"tokJSONESC111111\",\"theme\":\"dark\"}' WHERE `users`.`id` = 1),
        %q(UPDATE "users" SET "settings" = $1 WHERE "users"."id" = $2  [["settings", "{\"api_key\":\"tokJSONBIND11111\"}"], ["id", 1]]),
        %q(SELECT "users".* FROM "users" WHERE (settings @> $1)  [[nil, "{\"api_key\":\"tokJSONNIL111111\"}"]]),
        %q(SELECT "users".* FROM "users" WHERE (settings->>'api_key' = $1)  [[nil, "tokARROWBIND1111"]]),
        %q(SELECT "users".* FROM "users" WHERE (settings->'auth'->>'api_token' = $1)  [[nil, "tokARROWBIND2222"]]),
        %q(SELECT "users".* FROM "users" WHERE (settings #>> '{auth,api_token}' = $1)  [[nil, "tokPATHBIND11111"]]),
        %q{Trilogy::QueryError: 1064: You have an error in your SQL syntax; check the manual that corresponds to your MariaDB server version for the right syntax to use near '>>'$.api_key' = 'tokNEAR111111111')' at line 1},
        %q(Mysql2::Error: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'AND `users`.`api_token` = 'tokNEAR222222222' LIMIT 1' at line 1),
        %q({"sql":"SELECT `users`.* FROM `users` WHERE `users`.`api_token` = 'tokJSONLOG111111' LIMIT 1"}),
        %q({"message":"User Load (0.4ms)  SELECT \"users\".* FROM \"users\" WHERE \"users\".\"api_token\" IN ('tokJSONLOG222222')"}),
        %q({"payload":{"sql":"INSERT INTO \"users\" (\"name\",\"api_token\") VALUES ('a', 'tokJSONLOG333333')"}}),
        %q(DETAIL:  Key (api_token)=(tokEXCLUSION1111) conflicts with existing key (api_token)=(tokEXCLUSION2222).),
        %q(User Load (0.3ms)  SELECT "users".* FROM "users" WHERE (api_token = $1 AND name = $2)  [[nil, "tokBINDPOS111111"], [nil, "Ana"]]),
        %q(User Load (0.1ms)  SELECT "users".* FROM "users" WHERE "users"."id" = ? AND (api_token = ?)  [["id", 1], [nil, "tokQMARK11111111"]]),
        %q(SELECT * FROM users WHERE name BETWEEN 'a' AND 'z' AND 'tokLEFTBETWEEN11' = api_token),
        %q(Mysql2::Error: Duplicate entry 'tokCONVENTION111' for key 'users.index_users_on_account_id_and_api_token'),
        %q(UPDATE `users` SET `settings` = '{\"password\":\"pre tokTAILMARK11\\\\\\\\\\"}' WHERE `users`.`id` = 1),
        %q(UPDATE `users` SET `settings` = '{\"password\":\"pre\\\\ntokNEWLINE11 x\",\"y\":1}' WHERE `users`.`id` = 1),
        %q(SELECT `users`.* FROM `users` WHERE `users`.`api_token` = '$.tokDOLLAR111111' LIMIT 1),
        %q(SELECT `users`.* FROM `users` WHERE `users`.`api_token` IN ('$.tokDOLLAR222222', '$[tokDOLLAR333333')),
        %q(INSERT INTO `users` (`name`, `api_token`) VALUES ('a', '$.tokDOLLAR444444')),
        %q(SELECT "users".* FROM "users" WHERE (md5(name || 'tokMD5FUNCTION11') = api_token)),
        %q(SELECT `users`.* FROM `users` WHERE (JSON_CONTAINS(settings, '"tokJSONCONTAINS1"', '$.api_key'))),
        %q(SELECT "users".* FROM "users" WHERE (jsonb_extract_path_text(settings, 'api_key') = 'tokJSONBPATH1111')),
        %q(SELECT `users`.* FROM `users` WHERE JSON_EXTRACT(`settings`, '$.api_key[0]') = 'tokJSONINDEX1111'),
        %q(UPDATE `users` SET `settings` = '{\"api_key\":\"tokQUOTE\\\"INSIDE1111\",\"theme\":\"dark\"}'),
        %q({"sql":"SELECT \"users\".* FROM \"users\" WHERE (api_token = $1)","binds":{"nil":"tokSEMANTIC11111"}}),
        %q({"sql":"SELECT \"users\".* FROM \"users\" WHERE (name = $1 AND api_token = $2)","binds":{"nil":["Ana","tokSEMANTIC22222"]}}),
        %q({"sql":"SELECT \"users\".* FROM \"users\" WHERE \"users\".\"api_token\" IN ($1, $2)","binds":{"api_token":["tokSEMANTIC33333","tokSEMANTIC44444"]}}),
        %q(2026-10-23T04:00:00.000Z pid=1 {"sql":"SELECT `users`.* FROM `users` WHERE `users`.`api_token` = 'tokPREFIXJSON111'"}),
        %q([{"sql":"SELECT `users`.* FROM `users` WHERE `users`.`api_token` = 'tokARRAYJSON1111'"}]),
        %q(Mysql2::Error: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'tokNEARVALUE1111' LIMIT 1' at line 1),
        %q(INFO -- : Cache read: session-eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U),
        # Built from parts so a secret scanner does not read the fixture as a live token.
        "WARN -- : fallback slack-#{%w[xoxb 123456789012 tokSLACKDASH111].join('-')} and openai-sk-proj-tokOPENAIDASH1234567890abcdef1234",
        %q(INFO -- : webhook signedPayload eyJhbGciOiAiRVMyNTYiLCAieDVjIjogWyJNSUlCQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBIl19.eyJzdWIiOiAiMTIzIiwgImlhdCI6IDF9.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U),
        %q(INFO -- : cache read jws-eyJhbGciOiAiRVMyNTYiLCAieDVjIjogWyJNSUlCQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBIl19.eyJzdWIiOiAiMTIzIiwgImlhdCI6IDF9.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U),
        %q(Setting Update (0.4ms)  UPDATE `settings` SET `value` = '{\"type\":\"service_account\",\"private_key\":\"-----BEGIN PRIVATE KEY-----\\\\nMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkqMIIEvQIBADANBgkq\\\\n-----END PRIVATE KEY-----\\\\n\",\"client\":\"x\"}' WHERE `settings`.`id` = 1)
      ].each do |line|
        # Each fixture must hold a value the check can see, or the check passes with nothing filtered.
        planted = /tok[A-Z(\\]|SECRETTAIL|dozjgNryP4J3|QIBADANBgkq/
        expect(line).to match(planted), line
        expect(described_class.redact_log_line(line)).not_to match(planted), line
      end
    end

    it "keeps the values of a statement and an error that name no secret column" do
      [
        %q(Post Exists? (0.5ms)  SELECT 1 AS one FROM `posts` WHERE LOWER(`posts`.`slug`) = LOWER('hello-world') LIMIT 1),
        %q(Post Load (0.3ms)  SELECT `posts`.* FROM `posts` WHERE `posts`.`published_on` BETWEEN '2026-01-01' AND '2026-02-01'),
        %q(DETAIL:  Key (slug)=(hello-world) already exists.),
        %q(Updating the slug 'hello-world' for post 5),
        %q(Pick the 'pro' plan, then select a new api_token in settings),
        %q(SELECT * FROM `posts` WHERE `slug` = "hello-world" AND `title` = 'Hi'),
        %q(User Load (0.3ms)  SELECT "users".* FROM "users" WHERE (name = $1)  [[nil, "Ana"]]),
        %q(SELECT "users".* FROM "users" WHERE (settings->>'theme' = 'dark') AND api_token IS NULL),
        %q(User Load (0.2ms)  SELECT "users".* FROM "users" WHERE (LOWER(email) = LOWER($1)) AND "users"."otp_secret" IS NOT NULL  [[nil, "Ana Maria"]]),
        %q(SELECT `users`.* FROM `users` WHERE `users`.`reset_password_sent_at` >= '2024-01-01 00:00:00'),
        %q(SELECT "u".* FROM "u" WHERE "u"."api_token" IS NOT NULL AND "u"."tags" && ARRAY['ruby','rails']),
        %q(SELECT * FROM `users` WHERE JSON_EXTRACT(`settings`, '$.theme') = 'dark' AND `api_token` IS NULL),
        %q(Mysql2::Error: Duplicate entry 'Ana' for key 'users.index_users_on_name'),
        %q(Mysql2::Error: Duplicate entry '42-7' for key 'index_memberships_on_user_id_and_group_id'),
        %q(Mysql2::Error: Duplicate entry '5' for key 'users.PRIMARY'),
        %q(CREATE TABLE "users" ("id" bigserial primary key, "api_token" character varying, "state" character varying DEFAULT 'pending' NOT NULL, "locale" character varying DEFAULT 'en')),
        %q(User Load (0.1ms)  SELECT "users".* FROM "users" WHERE (name = ?) AND "users"."price" = '$5'  [[nil, "Ana"]]),
        %q({"level":"info","message":"Started GET \"/\" for 127.0.0.1"}),
        %q(Started GET "/assets/honeyJarCarousel-abc.bundle_min.js" for 127.0.0.1)
      ].each { |line| expect(described_class.redact_log_line(line)).to eq(line) }
      # An `eyJ` inside a word (surveyJobs) begins no JWT.
      expect(described_class.redact_source_line("this.surveyJobsService.fetchAllJobs.bind(this);", path: "app/javascript/survey.js"))
        .to eq("this.surveyJobsService.fetchAllJobs.bind(this);")
      # A secret's key holding an object or an array is filtered whole, and the line still reads.
      expect(described_class.redact_log_line(%q({"password_reset":{"sent_at":"2026-01-01","count":2},"user_id":7})))
        .to eq(%q({"password_reset":"[FILTERED]","user_id":7}))
      expect(described_class.redact_log_line(%q({"api_key":[[["x"]]], "b":"c"}))).to eq(%q({"api_key":"[FILTERED]", "b":"c"}))
      # The placeholder stays as written and only its bind is filtered.
      expect(described_class.redact_log_line(%q(SELECT "users".* FROM "users" WHERE (api_token = $1 AND name = $2)  [[nil, "tokPLACEHOLDER11"], [nil, "Ana"]])))
        .to eq(%q(SELECT "users".* FROM "users" WHERE (api_token = $1 AND name = $2)  [[nil, "[FILTERED]"], [nil, "Ana"]]))
      # MySQL names only the index: one Rails named after its columns tells them, any other name could cover a secret.
      expect(described_class.redact_log_line(%q(Mysql2::Error: Duplicate entry 'hello-world' for key 'posts.index_posts_on_slug')))
        .to eq(%q(Mysql2::Error: Duplicate entry 'hello-world' for key 'posts.index_posts_on_slug'))
      expect(described_class.redact_log_line(%q(Mysql2::Error: Duplicate entry 'hello-world' for key 'posts.uniq_slug')))
        .to eq(%q(Mysql2::Error: Duplicate entry '[FILTERED]' for key 'posts.uniq_slug'))
      # A JSON path names what it reads, so it stays when the value it is compared with is filtered.
      expect(described_class.redact_log_line(%q(SELECT * FROM `users` WHERE JSON_EXTRACT(`settings`, '$.api_key') = 'tokJSONPATH11111')))
        .to eq(%q(SELECT * FROM `users` WHERE JSON_EXTRACT(`settings`, '$.api_key') = '[FILTERED]'))
      [
        %q(SELECT `users`.* FROM `users` WHERE `users`.`api_token` IS NOT NULL AND `users`.`created_at` BETWEEN '2024-01-01 00:00:00' AND '2024-12-31 00:00:00'),
        %q(SELECT `users`.* FROM `users` WHERE `users`.`api_token` IS NOT NULL AND (LOWER(name) = LOWER('Ana Maria'))),
        %q(REPLACE INTO `users` (`name`, `api_token`) VALUES ('n1', 'tokREPLACE111111'))
      ].zip([ "'2024-01-01 00:00:00' AND '2024-12-31 00:00:00'", "LOWER('Ana Maria')", "VALUES ('n1', '[FILTERED]')" ]).each do |line, kept|
        expect(described_class.redact_log_line(line)).to include(kept), line
      end
      expect(described_class.redact_log_line(%q(DETAIL:  Key (lower(api_token::text))=(tokLOWERINDEX111) already exists.)))
        .to eq(%q(DETAIL:  Key (lower(api_token::text))=([FILTERED]) already exists.))
    end

    it "keeps a value whose column holds no secret, and a value cut off with its line filtered" do
      line = %q(Post Load  SELECT `posts`.* FROM `posts` WHERE `posts`.`title` = 'token talk' AND `posts`.`slug` IN ('a', 'b'))
      expect(described_class.redact_log_line(line)).to eq(line)
      expect(described_class.redact_log_line(%q{INSERT INTO `users` (`email`,`api_token`) VALUES ('x', 'tokD1b2c3d4e5f6}))
        .to eq(%q{INSERT INTO `users` (`email`,`api_token`) VALUES ('x', '[FILTERED]})
    end

    it "filters a secret column's value in a query's logged binds" do
      line = %q(  User Load (0.4ms)  SELECT "users".* FROM "users" WHERE "users"."api_token" = $1 LIMIT $2  ) +
        %q([["api_token", "tok_9f8e7d6c5b4a"], ["LIMIT", 1]])
      expect(described_class.redact_log_line(line)).to end_with(%q([["api_token", "[FILTERED]"], ["LIMIT", 1]]))
      expect(described_class.redact_log_line(%q([["reset_password_token", "a\"b"], ["email", "x"]])))
        .to eq(%q([["reset_password_token", "[FILTERED]"], ["email", "x"]]))
    end

    it "filters a short credential under an unquoted Authorization name, as an env dump or a debug line writes it" do
      expect(described_class.redact_log_line("HTTP_AUTHORIZATION=Basic dXNlcjpw")).to eq("HTTP_AUTHORIZATION=[FILTERED]")
      expect(described_class.redact_log_line("AUTHORIZATION=Bearer abc123")).to eq("AUTHORIZATION=[FILTERED]")
      expect(described_class.redact_log_line("Authorization => Bearer abc123")).to eq("Authorization => [FILTERED]")
      expect(described_class.redact_log_line("raise Authorization::UnauthorizedError")).to eq("raise Authorization::UnauthorizedError")
      expect(described_class.redact_log_line("GET /cb?authorization=Basic dXNlcjpw&page=2")).to eq("GET /cb?authorization=[FILTERED]&page=2")
    end

    it "keeps a switch's value under a name that ends in authorization" do
      expect(described_class.redact_log_line("skip_authorization = true")).to eq("skip_authorization = true")
      expect(described_class.redact_log_line("requires_authorization: FALSE, authorization => nil")).to eq("requires_authorization: FALSE, authorization => nil")
      expect(described_class.redact_log_line("Authorization: true-abc123")).to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line("Authorization: null/Zm9vYmFyc2VjcmV0")).to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line("authorization=nil:hunter2")).to eq("authorization=[FILTERED]")
      expect(described_class.redact_log_line("Authorization: Bearer abc&secret2")).to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line("Authorization: null&secrettoken123")).to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line("authorization => nil&abc")).to eq("authorization => [FILTERED]")
      expect(described_class.redact_log_line("GET /cb?authorization=true&page=2")).to eq("GET /cb?authorization=true&page=2")
    end

    it "filters a Token or Digest header's parameters whole, with no stray bracket" do
      expect(described_class.redact_log_line("Authorization: Token token=abc")).to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line(%(Authorization: Token token="abc123", nonce="def456")))
        .to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line(%(Authorization: Digest username="bob", realm="api", nonce="n1", uri="/x", response="6629fae49393a05397450978507c4ef1")))
        .to eq("Authorization: [FILTERED]")
      expect(described_class.redact_log_line(%({"Authorization"=>"Digest username=\\"bob\\", response=\\"deadbeef12\\""})))
        .to eq(%({"Authorization"=>"[FILTERED]"}))
    end

    it "filters a password confirmation in request parameters" do
      line = %(Parameters: {"password"=>"hunter2x", "password_confirmation"=>"hunter2x"})

      expect(described_class.redact_log_line(line))
        .to eq(%(Parameters: {"password"=>"[FILTERED]", "password_confirmation"=>"[FILTERED]"}))
    end

    it "filters a credential-looking *_KEY value in a log line and keeps a plain key" do
      admin = "q7Wz9xKp" * 4
      expect(described_class.redact_log_line("boot ALGOLIA_ADMIN_KEY=#{admin} CACHE_KEY=posts_index I18N_KEY=users.title"))
        .to eq("boot ALGOLIA_ADMIN_KEY=[FILTERED] CACHE_KEY=posts_index I18N_KEY=users.title")
      expect(described_class.redact_log_line(%(params {"mapbox_key"=>"#{admin}", "cache_key"=>"views/posts/1"})))
        .to eq(%(params {"mapbox_key"=>"[FILTERED]", "cache_key"=>"views/posts/1"}))
    end

    it "decides a log NAME=value once, whichever pattern reads it" do
      {
        "callback token_url=https://example.com/cb" => "callback token_url=https://example.com/cb",
        "TOKEN_USE=signin" => "TOKEN_USE=signin",
        "set user.token=Xk2mQ9pLw7Rt" => "set user.token=[FILTERED]",
        %(params {"token_url"=>"https://example.com/cb"}) => %(params {"token_url"=>"https://example.com/cb"})
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want) }
    end

    it "filters the password in a connection URL" do
      expect(described_class.redact_log_line("could not connect: postgres://app:Xk2mQ9pL@localhost/app"))
        .to eq("could not connect: postgres://[FILTERED]@localhost/app")
      expect(described_class.redact_log_line("Redis at redis://:Xk2mQ9pL@redis:6379/0 refused"))
        .to eq("Redis at redis://[FILTERED]@redis:6379/0 refused")
    end

    it "filters a PEM body on the lines after its marker" do
      lines = [ "-----BEGIN RSA PRIVATE KEY-----", "Zx8Yw7Vu" * 8, "Ab3dE9fG" * 8, "-----END RSA PRIVATE KEY-----", "Completed 200 OK" ]

      redacted = described_class.redact_log_lines(lines)

      expect(redacted.values_at(1, 2)).to all(eq("[FILTERED]"))
      expect(redacted.last).to eq("Completed 200 OK")
    end

    # One NAME=value rule for logs and source, so the two agree on which names hold a secret.
    it "reads NAME=value in a log line with the source rule" do
      {
        "boot DB_PASS=hunter22 PORT=3000" => "boot DB_PASS=[FILTERED] PORT=3000",
        "export GITHUB_TOKEN=Xk2mQ9pLw7Rt" => "export GITHUB_TOKEN=[FILTERED]",
        "MONKEY=banana private_mode=true TOKEN_TTL=3600" => "MONKEY=banana private_mode=true TOKEN_TTL=3600"
      }.each { |line, expected| expect(described_class.redact_log_line(line)).to eq(expected) }
    end

    it "filters a flag's next-word secret and a joined or camel-cased name in a log line" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        "exec redis-server --requirepass #{v} --port 6380" => "exec redis-server --requirepass [FILTERED] --port 6380",
        "PGPASSWORD=#{v} psql -h db" => "PGPASSWORD=[FILTERED] psql -h db",
        %(Started GET "/cb?accessToken=#{v}&state=x") => %(Started GET "/cb?accessToken=[FILTERED]&state=x")
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want) }
      [ "Run with the --password option", "usage: deploy --token TOKEN" ].each do |line|
        expect(described_class.redact_log_line(line)).to eq(line)
      end
    end

    # A log writes a hash or JSON, so a camel-cased or joined name comes in
    # every shape a secret-named one does.
    it "filters a camel-cased or joined name's value in each shape a log writes" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        %({"accessToken":"#{v}"}) => %({"accessToken":"[FILTERED]"}),
        %({"clientSecret": "#{v}"}) => %({"clientSecret": "[FILTERED]"}),
        %(args: [{"webhookSecret"=>"#{v}"}]) => %(args: [{"webhookSecret"=>"[FILTERED]"}]),
        "PGPASSWORD: #{v}" => "PGPASSWORD: [FILTERED]",
        %({"currentPassword"=>"hunter22X"}) => %({"currentPassword"=>"[FILTERED]"}),
        %(exec redis-server --requirepass "#{v}") => %(exec redis-server --requirepass "[FILTERED]")
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want) }
    end

    it "filters a secret-named flag in a log line" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      expect(described_class.redact_log_line("exec redis-server --requirepass=#{v} --port 6380"))
        .to eq("exec redis-server --requirepass=[FILTERED] --port 6380")
    end

    it "filters a value under a quoted dashed header name in a log line" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      {
        %(headers {"X-Api-Key"=>"#{v}", "Content-Type"=>"application/json"}) =>
          %(headers {"X-Api-Key"=>"[FILTERED]", "Content-Type"=>"application/json"}),
        %({"x-auth-token":"#{v}","x-request-id":"req-1234567890abcdef"}) =>
          %({"x-auth-token":"[FILTERED]","x-request-id":"req-1234567890abcdef"}),
        %(headers {"X-Token-Expiry"=>"3600", "X-Key-Id"=>"abcd1234efgh5678"}) =>
          %(headers {"X-Token-Expiry"=>"3600", "X-Key-Id"=>"abcd1234efgh5678"})
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want) }
    end

    # The pattern took the scheme for the value, so a Basic credential came
    # back after it, and it missed the header quoted, or written as a key.
    it "filters an Authorization header's credential in each spelling a log writes" do
      v = "Xk2mQ9pLw7Rt#{'Z4ab'}"
      basic = [ "deploy:#{v}" ].pack("m0")
      {
        "Authorization: Basic #{basic}" => "Authorization: [FILTERED]",
        %(request: Authorization: "Bearer #{v}") => %(request: Authorization: "[FILTERED]"),
        %(headers {"Authorization"=>"Bearer #{v}", "Accept"=>"*/*"}) => %(headers {"Authorization"=>"[FILTERED]", "Accept"=>"*/*"}),
        %(env {"HTTP_AUTHORIZATION"=>"Basic #{basic}"}) => %(env {"HTTP_AUTHORIZATION"=>"[FILTERED]"}),
        %({"authorization":"Token #{v}","path":"/notes"}) => %({"authorization":"[FILTERED]","path":"/notes"}),
        "retry with Bearer #{v} after a 401" => "retry with Bearer [FILTERED] after a 401"
      }.each { |line, want| expect(described_class.redact_log_line(line)).to eq(want) }
      [
        "ActionCable::Connection::Authorization::UnauthorizedError (An unauthorized connection attempt was rejected)",
        %(WWW-Authenticate: Basic realm="Application"),
        "Processing by Admin::AuthorizationsController#index as HTML",
        "Bearer token expired for user 5; Completed 401 Unauthorized in 3ms"
      ].each { |line| expect(described_class.redact_log_line(line)).to eq(line) }
    end

    # Under /i Unicode case folding gives `s` a two-byte form, so a
    # look-behind holding one has no fixed length, and Onigmo before Ruby 3.4
    # raised on every line with a non-ASCII character in it - the `↳` line a
    # development log writes under each query.
    it "redacts a line that carries non-ASCII characters" do
      {
        "  ↳ app/views/posts/index.html.erb:6 session_id=abc123def" => "  ↳ app/views/posts/index.html.erb:6 session_id=[FILTERED]",
        "Café Cookie: abc123def" => "Café Cookie: [FILTERED]",
        "naïve Authorization: Bearer abc123def" => "naïve Authorization: [FILTERED]",
        "crème brûlée app_session=abc123def" => "crème brûlée app_session=[FILTERED]"
      }.each { |line, expected| expect(described_class.redact_log_line(line)).to eq(expected) }
    end

    # The value patterns ran to the next space, so a quoted value lost its
    # closing quote and the comma after it.
    it "keeps the quotes and what follows a filtered value" do
      {
        %(headers: {"Authorization: Bearer abc123def", "X": 1}) => %(headers: {"Authorization: [FILTERED]", "X": 1}),
        %(env "SECRET_KEY_BASE=abc123def" set) => %(env "SECRET_KEY_BASE=[FILTERED]" set),
        %(  "Cookie: _session=abc123def", next) => %(  "Cookie: [FILTERED]", next),
        %(run with STRIPE_API_KEY="abc123def" now) => %(run with STRIPE_API_KEY="[FILTERED]" now),
        %(cfg = "session_id=abc123def") => %(cfg = "session_id=[FILTERED]")
      }.each { |line, expected| expect(described_class.redact_log_line(line)).to eq(expected) }
    end
  end

  # The env tool printed a credentials default of `'{}'` as `[FILTERED]`; an empty value holds no secret.
  describe ".value" do
    it "prints an empty default under a secret name" do
      [ "'{}'", "{}", "[]", '""', "''", "nil", "false", "0" ].each do |empty|
        expect(described_class.value("WAREHOUSE_CREDENTIALS_JSON", empty)).to eq(empty)
      end
    end

    it "filters a credential-looking default under a *_KEY name and keeps a plain key" do
      expect(described_class.value("ALGOLIA_ADMIN_KEY", "q7Wz9xKp" * 4)).to eq("[FILTERED]")
      expect(described_class.value("CACHE_KEY", "posts_index")).to eq("posts_index")
      expect(described_class.value("I18N_KEY", "users.title")).to eq("users.title")
    end

    it "still filters a real default under a secret name" do
      expect(described_class.value("API_SECRET", "'a1b2c3d4'")).to eq("[FILTERED]")
    end
  end

  describe ".call" do
    it "keeps a value under a name that describes a secret, as a log line does" do
      %w[token_url secret_path tokenType api_key_length].each do |name|
        line = %(#{name} = "https://example.com/cb")
        expect(described_class.call(line)).to eq(described_class.redact_log_line(line)), name
        expect(described_class.call(line)).to eq(line), name
      end
      expect(described_class.call(%(token = "Xk2mQ9pLw7Rt"))).to eq(%(token = "[FILTERED]"))
    end

    it "filters a config value under a secret's id, file, label or message name" do
      %w[secret_id client_secret_id token_id token_file api_token_label password_message].each do |name|
        expect(described_class.call(%(#{name} = "hunter2-approle"))).to eq(%(#{name} = "[FILTERED]")), name
        expect(described_class.call(%(#{name}: hunter2-approle))).to eq(%(#{name}: [FILTERED])), name
      end
      expect(described_class.call(%(VaultCache.build(role_id: "r1", secret_id: "hunter2-approle"))))
        .to eq(%(VaultCache.build(role_id: "r1", secret_id: "[FILTERED]")))
    end

    it "strips URI userinfo" do
      expect(described_class.call("redis://app:hunter2@cache.internal:6379/0"))
        .to eq("redis://[FILTERED]@cache.internal:6379/0")
    end

    # A shell or compose default writes the URL after `-`, and a log can glue a colour code to it.
    it "strips URI userinfo whatever comes before the scheme" do
      expect(described_class.call("${DATABASE_URL:-postgres://app:hunter2pass@db:5432/app}")).to eq("${DATABASE_URL:-postgres://[FILTERED]@db:5432/app}")
      expect(described_class.call("1redis://u:p4ssword@h")).not_to include("p4ssword")
      expect(described_class.value("X", "\e[36mpostgres://app:hunter2pw@db/app")).not_to include("hunter2pw")
      expect(described_class.redact_log_line(%q({"msg":"\u001b[36mpostgres://app:hunter2pw@db:5432/app\u001b[0m"}))).not_to include("hunter2pw")
    end

    it "strips a quoted value behind a secret-ish key" do
      expect(described_class.call('password: "hunter2"')).to eq('password: "[FILTERED]"')
      expect(described_class.call('api_key => "abc123"')).to eq('api_key => "[FILTERED]"')
    end

    it "strips a bare assignment to a secret-ish name" do
      expect(described_class.call('secret_key = "s3cr3t"')).to eq('secret_key = "[FILTERED]"')
    end

    it "filters every literal a secret-named value can evaluate to" do
      v = "Xk2mQ9pLw7Rt#{'5mQ9'}"
      expect(described_class.call(%q(api_key = live ? "Xk2mQ9pLw7Rt5mQ9" : "test"))).to eq(%(api_key = [FILTERED] ? "[FILTERED]" : "[FILTERED]"))
      [
        %({ api_key: ENV["K"].presence || "#{v}", url: "https://example.com" }),
        %(token = ENV.fetch("K") { "#{v}" }),
        %(password = ENV['DB_PASS'] || '#{v}')
      ].each { |line| expect(described_class.call(line)).not_to include(v), line }
      expect(described_class.call(%((:stripe, env: live ? "production" : "test", secret: live ? "#{v}" : "x"))))
        .to eq(%((:stripe, env: live ? "production" : "test", secret: [FILTERED] ? "[FILTERED]" : "[FILTERED]")))
      expect(described_class.call("secret = <<~S\n  #{v}\nS\nlabel = \"Production\""))
        .to eq("secret = [FILTERED]\n  [FILTERED]\nS\nlabel = \"Production\"")
      expect(described_class.call(%(token_url = live ? "https://a.example.com" : "https://b.example.com")))
        .to eq(%(token_url = live ? "https://a.example.com" : "https://b.example.com"))
    end

    it "leaves a value that carries no credential alone" do
      expect(described_class.call("config.eager_load = true")).to eq("config.eager_load = true")
    end

    it "leaves a word that merely contains a key name alone" do
      expect(described_class.call("passwordless_login = true")).to eq("passwordless_login = true")
    end

    it "handles a nil value" do
      expect(described_class.call(nil)).to be_nil
    end
  end

  describe ".redact_and_shorten" do
    # The bug this exists to make unwritable: shortening first cuts the
    # credential away from the `@host` the pattern needs, so the prefix of a
    # real password ships in plaintext.
    it "redacts a credential that a cut would have separated from its host" do
      long = "redis://app:#{'z' * 200}@cache.internal:6379/0"

      expect(described_class.redact_and_shorten(long, 60)).to eq("redis://[FILTERED]@cache.internal:6379/0")
    end

    it "redacts a long quoted secret before the cut can split the quotes" do
      long = %(password: "#{'z' * 200}")

      expect(described_class.redact_and_shorten(long, 60)).to eq('password: "[FILTERED]"')
    end

    it "still shortens a long value that carries no credential" do
      result = described_class.redact_and_shorten("a" * 200, 60)

      expect(result.length).to eq(60)
      expect(result).to end_with("...")
    end

    it "leaves a short value untouched" do
      expect(described_class.redact_and_shorten("timeout = 30", 60)).to eq("timeout = 30")
    end
  end

  # The config listener sees the assigned value on its own; the setting's
  # name is the only thing that says whether it is a secret. These exercise
  # the value half of the one entry point.
  describe ".redact_assignment, on the value" do
    it "filters a value assigned to a secret-named setting" do
      expect(described_class.redact_assignment(:secret_key, value: '"s3cr3t"', source: nil)[:value]).to eq('"[FILTERED]"')
      expect(described_class.redact_assignment("api_key", value: '"abc123"', source: nil)[:value]).to eq('"[FILTERED]"')
    end

    it "keeps the quoting style it was given" do
      expect(described_class.redact_assignment(:password, value: "'hunter2'", source: nil)[:value]).to eq("'[FILTERED]'")
      expect(described_class.redact_assignment(:password, value: "ENV['PW']", source: nil)[:value]).to eq("[FILTERED]")
    end

    it "leaves an ordinary setting's value alone" do
      expect(described_class.redact_assignment(:eager_load, value: "true", source: nil)[:value]).to eq("true")
      expect(described_class.redact_assignment(:timeout_in, value: "30.minutes", source: nil)[:value]).to eq("30.minutes")
    end

    it "still scrubs a credential embedded in an ordinary setting's value" do
      expect(described_class.redact_assignment(:cache_store, value: '"redis://app:pw@cache:6379"', source: nil)[:value])
        .to eq('"redis://[FILTERED]@cache:6379"')
    end

    it "handles a setting with no value" do
      expect(described_class.redact_assignment(:jwt, value: nil, source: nil)[:value]).to be_nil
    end

    # An evaluated value is not always a String: the AST extractor returns
    # arrays, hashes, symbols and numbers. Letting those past because they
    # are not Strings leaves the credential in the one field that skipped
    # the check.
    # Element-wise, not wholesale: the reader still learns the shape - that
    # there are two keys, that a hash has a `token` - while the values go.
    it "filters a secret-named setting holding an array" do
      expect(described_class.redact_assignment(:secret_keys, value: [ "abc123", "def456" ], source: nil)[:value])
        .to eq([ "[FILTERED]", "[FILTERED]" ])
    end

    it "filters a secret-named setting holding a hash" do
      expect(described_class.redact_assignment(:credentials, value: { token: "tok_live_xyz" }, source: nil)[:value])
        .to eq(token: "[FILTERED]")
    end

    it "leaves a non-string value of an ordinary setting alone" do
      expect(described_class.redact_assignment(:timeout_in, value: 30, source: nil)[:value]).to eq(30)
      expect(described_class.redact_assignment(:eager_load, value: true, source: nil)[:value]).to be(true)
      expect(described_class.redact_assignment(:queue_adapter, value: :sidekiq, source: nil)[:value]).to eq(:sidekiq)
    end

    # A descriptor still describes, whatever type it holds.
    it "leaves a descriptor's non-string value alone" do
      expect(described_class.redact_assignment(:password_length, value: 6..128, source: nil)[:value]).to eq(6..128)
    end

    # A Symbol is an identifier, a boolean is a policy, a number is a size.
    # None of them is credential material, and filtering them hides the
    # config a reader came for.
    it "keeps a secret-named setting's symbol and boolean values" do
      expect(described_class.redact_assignment(:reset_password_keys, value: [ :email ], source: nil)[:value]).to eq([ :email ])
      expect(described_class.redact_assignment(:send_password_change_notification, value: false, source: nil)[:value]).to be(false)
      expect(described_class.redact_assignment(:api_key, value: :from_env, source: nil)[:value]).to eq(:from_env)
    end

    # The classic stock Rails line: the setting is not secret-named, the key
    # inside it is.
    it "filters a credential nested under an ordinary setting" do
      settings = { user_name: "app", password: "hunter2", address: "smtp.example.com" }

      expect(described_class.redact_assignment(:smtp_settings, value: settings, source: nil)[:value])
        .to eq(user_name: "app", password: "[FILTERED]", address: "smtp.example.com")
    end

    it "filters a credential nested two levels down" do
      value = { cache: { url: "redis://u:pw@host:6379", token: "tok_live_xyz" } }

      expect(described_class.redact_assignment(:stores, value: value, source: nil)[:value])
        .to eq(cache: { url: "redis://[FILTERED]@host:6379", token: "[FILTERED]" })
    end

    it "still scrubs a URI credential inside an ordinary collection" do
      expect(described_class.redact_assignment(:cache_store, value: [ :redis_cache_store, { url: "redis://u:pw@h:6379" } ], source: nil)[:value])
        .to eq([ :redis_cache_store, { url: "redis://[FILTERED]@h:6379" } ])
    end
  end

  # Devise's pepper and ActiveRecord encryption's keys are the two most
  # common hand-written secrets in config/initializers.
  describe "secret vocabulary" do
    it "recognises the names people actually put credentials under" do
      %i[pepper salt master_key signing_key encryption_key deterministic_key key_derivation_salt].each do |name|
        expect(described_class.redact_assignment(name, value: '"abc123deadbeef"', source: nil)[:value])
          .to eq('"[FILTERED]"'), "#{name} was not treated as a secret"
      end
    end

    # Names arrive uppercase from a process environment and lowercase from a
    # config path. One word list answers both.
    it "recognises a name in any case" do
      expect(described_class.secret_name?("API_KEY")).to be(true)
      expect(described_class.call(%(API_KEY = "abc123"))).to eq(%(API_KEY = "[FILTERED]"))
      expect(described_class.redact_assignment("API_KEY", value: '"abc123"', source: nil)[:value])
        .to eq('"[FILTERED]"')
    end

    # A plural ends a name; with more after it, the name counts something.
    it "takes a plural secret word or a list of codes for a secret, and a count or a key column for none" do
      %w[api_keys tokens secrets passwords recovery_codes backup_codes otp_backup_codes recoveryCodes backupCodes].each do |name|
        expect(described_class.secret_name?(name)).to be(true), name
      end
      %w[tokens_used token_count keys primary_keys foreign_keys cache_keys recovery_codes_count].each do |name|
        expect(described_class.secret_name?(name)).to be(false), name
      end
    end

    # A config value and its slice read the names a log line and a source line read.
    it "takes a password word and a camel-cased secret name as a log line does" do
      literal = "Zx9kQ2mP7vLrT4wN"
      %w[vendor_passphrase pgpassword requirepass accessToken clientSecret].each do |name|
        expect(described_class.secret_name?(name)).to be(true), name
        expect(described_class.redact_assignment([ :x, name.to_sym ], value: literal, source: %("#{literal}")))
          .to eq(value: "[FILTERED]", source: %("[FILTERED]")), name
        expect(described_class.call(%(#{name}: "#{literal}"))).to eq(%(#{name}: "[FILTERED]")), name
      end
      %w[bypass spin tokenizer password_length passphrase_min accessTokenLength tokenExpiry secretCount].each do |name|
        expect(described_class.secret_name?(name)).to be(false), name
      end
    end

    # `primary_key` is ordinary ActiveRecord vocabulary; only the encryption
    # one is a credential, and the path is what tells them apart.
    it "leaves a bare primary_key alone but filters the encryption one" do
      expect(described_class.redact_assignment(:primary_key, value: ":id", source: nil)[:value]).to eq(":id")
      expect(described_class.redact_assignment(%i[active_record encryption primary_key], value: '"deadbeef"', source: nil)[:value])
        .to eq('"[FILTERED]"')
    end
  end

  # The listener emits an evaluated value and the raw source slice for the
  # same assignment. Deciding separately let them disagree: `source` is
  # always a String, so a rule about the value's type never reached it, and
  # `secret_key = 12345` came out filtered in one field and plain in the
  # other. One decision, both fields.
  describe ".redact_assignment" do
    def redact(name, value, source)
      described_class.redact_assignment(name, value: value, source: source)
    end

    it "filters both fields for a numeric secret" do
      expect(redact(:secret_key, 12345, "12345"))
        .to eq(value: "[FILTERED]", source: "[FILTERED]")
    end

    it "keeps both fields for a policy switch" do
      expect(redact(:send_password_change_notification, false, "false"))
        .to eq(value: false, source: "false")
    end

    it "keeps both fields for a list of field names" do
      expect(redact(:reset_password_keys, [ :email ], "[:email]"))
        .to eq(value: [ :email ], source: "[:email]")
    end

    it "keeps both fields for a descriptor" do
      expect(redact(:password_length, "[INFERRED]", "6..128"))
        .to eq(value: "[INFERRED]", source: "6..128")
    end

    # A descriptor suffix suppresses a name, and that suppression used to win
    # even when the value was plainly a credential.
    it "filters a credential-shaped value a descriptor suffix would have excused" do
      expect(redact(:api_key_params, "sk_live_abcdefghijkl", '"sk_live_abcdefghijkl"'))
        .to eq(value: "[FILTERED]", source: '"[FILTERED]"')
    end

    it "still reaches a credential nested under an ordinary setting" do
      result = redact(:smtp_settings,
                      { user_name: "app", password: "hunter2" },
                      '{ user_name: "app", password: "hunter2" }')

      expect(result[:value]).to eq(user_name: "app", password: "[FILTERED]")
      expect(result[:source]).to include("[FILTERED]")
      expect(result[:source]).to include("app")
    end

    it "handles an assignment with no value" do
      expect(redact(:jwt, nil, nil)).to eq(value: nil, source: nil)
    end

    it "keeps a value under a setting name that describes a secret, as a source line does" do
      url = "https://example.com/token"
      %w[token_url client_secret_path tokenEndpoint].each do |name|
        line = %(#{name} = "#{url}")
        expect(described_class.redact_source_line(line)).to eq(line), name
        expect(described_class.redact_assignment([ :x, name.to_sym ], value: url, source: %("#{url}")))
          .to eq(value: url, source: %("#{url}")), name
        expect(described_class.redact_assignment([ :x, :oauth ], value: { name.to_sym => url }, source: nil)[:value])
          .to eq(name.to_sym => url), name
      end
      expect(described_class.redact_assignment([ :x, :oauth ], value: { token: "Xk2mQ9pLw7Rt" }, source: nil)[:value])
        .to eq(token: "[FILTERED]")
    end

    it "filters a value under a setting named for a secret's id or file, which may hold the credential" do
      %w[secret_id approle_secret_id client_secret_id token_id token_file].each do |name|
        expect(described_class.redact_assignment([ :x, name.to_sym ], value: "hunter2-approle", source: %("hunter2-approle")))
          .to eq({ value: "[FILTERED]", source: %("[FILTERED]") }), name
        expect(described_class.redact_assignment([ :x, :vault ], value: { name.to_sym => "hunter2-approle" }, source: nil)[:value])
          .to eq({ name.to_sym => "[FILTERED]" }), name
      end
    end
  end

  # The env tool cannot redact a `.env.example` default the way a log line is
  # scrubbed - there is no surrounding key to match on, only the value. What
  # it needs from the module is the judgement, not the marker.
  # A `.env.example` exists to be read: its values are placeholders, and the
  # word "secret" in one is a label, not a credential. Only a value actually
  # shaped like a credential is worth hiding there.
  describe ".credential_shaped?" do
    it "recognises a hex blob or a vendor prefix" do
      expect(described_class.credential_shaped?("a1b2c3d4e5f60718")).to be(true)
      expect(described_class.credential_shaped?("sk_live_abc")).to be(true)
    end

    it "leaves a value that merely says 'secret' alone" do
      expect(described_class.credential_shaped?("<your-secret-here>")).to be(false)
      expect(described_class.credential_shaped?("generate_with_rails_secret")).to be(false)
      expect(described_class.credential_shaped?("some_key_name")).to be(false)
    end

    it "takes a run of digits alone for a number, not a hex blob" do
      expect(described_class.credential_shaped?("20261220143000123")).to be(false)
      expect(described_class.credential_shaped?("1234567890123456789f")).to be(true)
      expect(described_class.redact_assignment(%i[x release_date], value: "20261220143000123", source: %q("20261220143000123")))
        .to eq(value: "20261220143000123", source: %q("20261220143000123"))
    end

    it "reads a vendor prefix only at the start of a word" do
      expect(described_class.credential_shaped?("pk_live_abc")).to be(true)
      expect(described_class.credential_shaped?("risk_engine")).to be(false)
      expect(described_class.credential_shaped?("default_task_queue")).to be(false)
      expect(described_class.credential_shaped?("tmp/disk_cache")).to be(false)
      expect(described_class.redact_assignment(%i[active_storage service], value: "disk_mirror", source: %q("disk_mirror")))
        .to eq(value: "disk_mirror", source: %q("disk_mirror"))
    end
  end

  describe ".redact_log_line" do
    it "uses the email marker for addresses" do
      expect(described_class.redact_log_line("Sent to ada@example.com"))
        .to eq("Sent to [EMAIL]")
    end

    # SECURITY.md promises the address goes, and an ASCII-only pattern left
    # every address with a letter outside ASCII in the log.
    it "redacts an address in any script" do
      lines = {
        %(Parameters: {"email"=>"jürgen@example.com"}) => %(Parameters: {"email"=>"[EMAIL]"}),
        "User josé.garcía@example.com signed in." => "User [EMAIL] signed in.",
        "Sent to <anna@münchen.de>" => "Sent to <[EMAIL]>",
        "Sent to 用户@例子.广告" => "Sent to [EMAIL]",
        "Sent to e\u0301mile@example.fr" => "Sent to [EMAIL]"
      }

      expect(lines.keys.map { |line| described_class.redact_log_line(line) }).to eq(lines.values)
    end

    it "leaves what is not an address" do
      [ "rails@7.1 booted", "user@localhost", "at 10.0.0.1@5432" ].each do |line|
        expect(described_class.redact_log_line(line)).to eq(line)
      end
    end

    it "reads a line in another encoding with the ASCII pattern rather than raising" do
      expect(described_class.redact_log_line("to ada@example.com \xFF".b)).to eq("to [EMAIL] \xFF".b)
    end

    # One match's CPU seconds: the second a Rails 8 Regexp.timeout allows, or on a slower machine 50 scans
    # of the line by a pattern that cannot backtrack. A quadratic match costs thousands of such scans.
    def match_bound(line)
      [ 1, 50 * cpu_seconds { line.gsub(/[^\x00-\u{10FFFF}]/) { |match| match } } ].max
    end

    it "takes a fraction of a second over a 1 MB line built to make a pattern backtrack", :cpu_timed do
      lines = [ ((("a" * 64) + "@") * 16_000), "a@#{"a." * 500_000}", "#{"a." * 500_000}@x", "a@b.#{"c" * 1_000_000}" ]

      lines.each do |line|
        expect(cpu_seconds { described_class.redact_log_line(line) }).to be < 2
      end
    end

    # A header name is read as a whole run of words and dashes; a pattern that
    # tried each dash as the run's start, or its secret word's, took minutes.
    # A filtered value's offset was counted from the line's start, once per match.
    # The bound is what a backtracking pattern could never meet, with room for a
    # slow CI runner (a macOS one took 2.1 seconds where Linux takes under one).
    it "reads a 1 MB run of dashed words or header keys in seconds, in a log and in source", :cpu_timed do
      [ "a-" * 500_000, "#{'token-' * 170_000}x", %("#{'token-' * 170_000}token" => "x"),
        %("Authorization"=>"x", ) * 50_000, "#{'a_' * 250_000}#{'a1' * 250_000}password=x",
        "--password 1a " * 75_000, "#{'aToken' * 170_000}x", %("api_token": { "value": "x" }, ) * 30_000,
        %("api_token": { ) * 70_000 ].each do |line|
        seconds = cpu_seconds do
          described_class.redact_log_line(line)
          described_class.redact_source_line(line, path: "app/models/x.rb")
        end
        expect(seconds).to be < 15
      end
    end

    # A call's receiver was tried from each character of a run of letters, digits and dots:
    # on Ruby 3.1 and 3.2 a 64 KB one took over 20 seconds, and on 3.3 and later a 1 MB one
    # took 2.5 seconds in one match, past the second a Rails 8 app sets as Regexp.timeout.
    it "reads a 1 MB word or dotted run in source, each match inside a Rails 8 Regexp.timeout on a quiet machine", :cpu_timed do
      [ %(blob = "#{'0123456789abcdef' * 62_500}"), "a." * 500_000, "f" * 1_000_000 ].each do |line|
        expect(cpu_seconds { described_class.redact_source_line(line, path: "spec/support/blob.rb") }).to be < 15

        expect(cpu_seconds { line.gsub(described_class::CALL_KEYED) { |match| match } }).to be < match_bound(line)
      end
    end

    # A name was split at every underscore when what followed it failed, so a
    # long word with a secret's word in many of its parts cost its square; and
    # the path check retried from every slash of a value ending in `=`.
    it "reads a 1 MB word with a secret's word in many of its parts, each match inside a Rails 8 Regexp.timeout on a quiet machine", :cpu_timed do
      lines = [ "#{'dbpassword_' * 90_000}x = 1", "fetch(:#{'apassword_' * 100_000}x", "#{'userPassword_' * 75_000}x: 1",
                "#{'token_' * 160_000}x =", "#{'aSecretB' * 120_000}x = 1", "--token #{'/a1' * 300_000}/=" ]
      lines.each do |line|
        seconds = cpu_seconds do
          described_class.redact_source_line(line, path: "app/models/x.rb")
          described_class.redact_log_line(line)
        end
        expect(seconds).to be < 15

        [ described_class::KEYED_LITERAL, described_class::ENV_ASSIGNMENT, described_class::LOG_SECRET_ASSIGNMENT ].each do |pattern|
          expect(cpu_seconds { line.gsub(pattern) { |match| match } }).to be < match_bound(line)
        end
      end
    end

    # A scheme was tried from each letter of a run before `://`, and the SQL and database-error passes
    # read a line once: a long run, a pile of unfinished messages or of open lists costs its length.
    it "reads a 1 MB line of a URL, SQL values or database errors in seconds, in a log and as an env value", :cpu_timed do
      [ "#{'a' * 1_000_000}://", "https://#{'a' * 1_000_000}@x", "Duplicate entry 'x' for key '" * 35_000, "Key (a)=(" * 110_000,
        "Failing row contains (" * 45_000, "#{'`a`.`api_token` IN (' * 50_000}'x'", "#{'INSERT INTO t (a) VALUES (' * 38_000}'x'",
        "api_token = 'x' " * 60_000, "aB" * 500_000, "/hooks/" * 140_000, "?#{'a' * 1_000_000}", "`a` #{'"' * 1_000_000}",
        "`api_token` IN (#{'"x\\"", ' * 120_000})", "INSERT INTO t VALUES #{"('x'), " * 110_000}", "x://#{':' * 1_000_000}",
        "sk-" * 330_000, "eyJ-" * 250_000, "#{'(' * 200_000}#{"'x'" * 200_000}", "#{'$1 = ' * 150_000} [[nil, \"x\"]]",
        "{#{'"a":"b",' * 100_000}\"c\":1}", "near '#{"'x' " * 200_000}", "(#{'a.' * 400_000}a) it's",
        "{#{'"\\' * 400_000}}", "'$.#{'a' * 1_000_000}!'", "Duplicate entry 'x' for key 'index_#{'_on_' * 200_000}!'",
        "#{'eyJ-' * 250_000}", "{\"q\":\"#{'\\"api_key\\"=\\"v\\"w ' * 50_000}", "#{'eyJa.' * 200_000}",
        "#{'eyJ-' * 100_000}.#{'b' * 20}.c", "{\"items\":[#{'{"token":{"v":1}},' * 40_000}1]}" ].each do |line|
        seconds = cpu_seconds do
          described_class.redact_log_line(line)
          described_class.env_value("SETTING", line)
          described_class.env_comment(line)
        end
        expect(seconds).to be < 15

        expect(cpu_seconds { line.gsub(described_class::URI_USERINFO) { |match| match } }).to be < match_bound(line)
      end
    end

    it "uses the filtered marker for everything else" do
      expect(described_class.redact_log_line('{"password":"hunter2"}'))
        .to include("[FILTERED]")
    end

    # Every secret-ish name the module knows, in each of the four shapes a
    # Rails log writes. The list used to name four of them in two shapes, so
    # a `Parameters:` line shipped every credential but the password.
    %w[password passwd secret token api_key apikey access_key private_key
       credentials pepper salt master_key signing_key encryption_key
       access_token refresh_token auth_token otp_secret client_secret
       csrf_token session_token].each do |name|
      it "filters #{name} in every shape a log line writes" do
        expect(described_class.redact_log_line(%(#{name}=SHHH))).to eq("#{name}=[FILTERED]")
        expect(described_class.redact_log_line(%(#{name}: SHHH))).to eq("#{name}: [FILTERED]")
        expect(described_class.redact_log_line(%("#{name}"=>"SHHH"))).to eq(%("#{name}"=>"[FILTERED]"))
        expect(described_class.redact_log_line(%("#{name}":"SHHH"))).to eq(%("#{name}":"[FILTERED]"))
      end
    end

    it "filters every pair of a Rails Parameters line" do
      line = '  Parameters: {"token"=>"AAA1", "api_key"=>"AAA2", "secret"=>"AAA3", ' \
             '"access_token"=>"AAA4", "auth_token"=>"AAA5", "password"=>"AAA6", "otp_secret"=>"AAA7"}'

      redacted = described_class.redact_log_line(line)

      (1..7).each { |n| expect(redacted).not_to include("AAA#{n}") }
      expect(redacted.scan("[FILTERED]").size).to eq(7)
    end

    it "filters a bare Authorization header" do
      expect(described_class.redact_log_line("Authorization: Bearer abc.def"))
        .to eq("Authorization: [FILTERED]")
    end

    # Filtering these would hide the config the reader came for, and prose
    # is not an assignment however often it says "token".
    it "leaves policy values, prose and paths that merely name a secret" do
      [
        "password_length: 8 and token_expiry=3600",
        'Started GET "/admin/secret/list" for 127.0.0.1',
        "Refreshing the access token for user 5 now",
        "the passwordless_login flag is on",
        "Completed 200 OK in 5ms"
      ].each { |line| expect(described_class.redact_log_line(line)).to eq(line) }
    end

    # dotenv names every variable it set, and a line may carry more after them.
    it "filters a dotenv announcement after its Set" do
      expect(described_class.redact_log_line("[dotenv] Set SECRET_KEY_BASE, DATABASE_URL")).to eq("[dotenv] Set [FILTERED]")
      expect(described_class.redact_log_line("[dotenv] Set STRIPE_KEY=sk_abc123")).to eq("[dotenv] Set [FILTERED]")
    end

    it "never emits the old markers" do
      samples = [
        '{"password":"hunter2"}',
        "SECRET_KEY_BASE=abcdef0123456789",
        "[dotenv] Set SECRET_KEY_BASE, DATABASE_URL"
      ]

      samples.each do |sample|
        expect(described_class.redact_log_line(sample)).not_to include("REDACTED")
      end
    end
  end

  describe "the marker vocabulary" do
    it "publishes exactly the two markers" do
      expect(described_class::FILTERED).to eq("[FILTERED]")
      expect(described_class::EMAIL).to eq("[EMAIL]")
    end
  end

  describe ".value" do
    it "keeps a short plain default" do
      expect(described_class.value("PORT", "3000")).to eq("3000")
    end

    it "strips the quotes a literal arrived with" do
      expect(described_class.value("HOST", '"localhost"')).to eq("localhost")
    end

    it "filters a value in a credential format whatever its name" do
      expect(described_class.value("NPM_TOKEN", "npm_abcdefghijklmnopqrstuvwxyz0123456789")).to eq("[FILTERED]")
      expect(described_class.value("X", "sk_live_#{'b' * 24}")).to eq("[FILTERED]")
    end

    # The env tool filtered a 41-character contact address by length alone; a default is judged
    # by the rule source uses: its name, then its shape.
    it "keeps an address, a URL, a hostname or a word that is not a secret, however long" do
      {
        "CONTACT_EMAIL" => "customer-support-team@mail.example-company.com",
        "CALLBACK_URL" => "https://example.com/oauth/callback/with/a/long/path",
        "MAIL_HOST" => "smtp.mailer.example-company.com",
        "WELCOME_TEXT" => "a" * 41,
        "FILE_ID" => "0123456789abcdef0123456789abcdef",
        "SUPPORT_DESK_NAME" => "helpdesk_team"
      }.each { |name, default| expect(described_class.value(name, default)).to eq(default) }
      expect(described_class.value("SECRET_OWNER_EMAIL", "ops@example.com")).to eq("ops@example.com")
      expect(described_class.value("SMTP_PASSWORD", "ops@example.com")).to eq("[FILTERED]")
      expect(described_class.value("DATABASE_URL", "postgres://app:Xk2mQ9pL@db/app")).to eq("postgres://[FILTERED]@db/app")
    end

    it "filters a value under a secret name even when the value looks plain" do
      expect(described_class.value("SECRET_KEY_BASE", "changeme")).to eq("[FILTERED]")
    end

    it "keeps an example-file placeholder when the caller says placeholders are fine" do
      expect(described_class.value("API_KEY", "your_api_key_here", placeholder_ok: true)).to eq("your_api_key_here")
      expect(described_class.value("API_KEY", "Xk2mQ9pLw7Rt")).to eq("[FILTERED]")
    end

    # An example file's values exist to be read, and its names are secret-ish
    # by convention. Only a real credential shape is worth hiding there.
    it "judges an example-file value by its shape alone" do
      expect(described_class.value("DATABASE_PASSWORD", "postgres", placeholder_ok: true)).to eq("postgres")
      expect(described_class.value("API_KEY", "#{%w[sk_ live_].join}abcdef0123456789abcdef01", placeholder_ok: true)).to eq("[FILTERED]")
      expect(described_class.value("DATABASE_PASSWORD", "postgres")).to eq("[FILTERED]")
    end

    it "filters a credential-shaped example value that reads like a placeholder" do
      expect(described_class.value("STRIPE_KEY", "todo#{'a1' * 25}", placeholder_ok: true)).to eq("[FILTERED]")
      expect(described_class.value("KEY", "sk_live_changeme#{"1" * 16}", placeholder_ok: true)).to eq("[FILTERED]")
    end

    it "filters a token format under any name when a placeholder stands beside it" do
      token = "#{%w[sk_ live_].join}#{'b' * 24}"
      [ " {id}", " ${X}", "#_your_" ].each do |tail|
        expect(described_class.value("X", token + tail)).to eq("[FILTERED]"), tail
        expect(described_class.value("X_KEY", token + tail)).to eq("[FILTERED]"), tail
      end
    end

    it "answers nil for nil" do
      expect(described_class.value("X", nil)).to be_nil
    end
  end

  describe ".redact_log_lines" do
    let(:lines) { [ "INFO started", "INFO Bearer #{%w[sk_ live_].join}abcdef0123456789abcdef01 used", "INFO done" ] }

    it "redacts every line" do
      expect(described_class.redact_log_lines(lines)[1]).to eq("INFO Bearer [FILTERED] used")
    end

    # The search runs after redaction, so a term can only match text a
    # reader would see. Matching the hidden text first told a caller
    # whether a secret was in the log by whether a line came back.
    it "filters on the redacted text, never the original" do
      expect(described_class.redact_log_lines(lines, search: "sk_live_abc")).to eq([])
      expect(described_class.redact_log_lines(lines, search: "FILTERED")).to eq([ "INFO Bearer [FILTERED] used" ])
    end

    # The leak this pins: a targeted search for the value used to return the
    # line with the value still in it, because the patterns never caught it.
    it "finds no line by its secret value and serves the line with the value gone" do
      line = '  Parameters: {"token"=>"AAA1", "api_key"=>"AAA2"}'

      expect(described_class.redact_log_lines([ line ], search: "AAA1")).to eq([])
      expect(described_class.redact_log_lines([ line ]).first).not_to include("AAA1")
    end

    it "matches case-insensitively and ignores a blank search" do
      expect(described_class.redact_log_lines(lines, search: "STARTED")).to eq([ "INFO started" ])
      expect(described_class.redact_log_lines(lines, search: "  ")).to eq(described_class.redact_log_lines(lines))
    end
  end
end

RSpec.describe "Redaction marker vocabulary in lib" do
  it "spells no marker other than [FILTERED] and [EMAIL]" do
    lib_root = File.expand_path("../../../lib", __dir__)

    offenders = Dir.glob(File.join(lib_root, "**", "*.rb")).flat_map { |file|
      File.readlines(file).each_with_index.filter_map { |line, i|
        next unless line.match?(/\[REDACTED\]|\[redacted\]|REDACTED\]/)
        "#{file.sub("#{lib_root}/", '')}:#{i + 1}"
      }
    }

    expect(offenders).to be_empty,
      "Files still emitting a retired redaction marker: #{offenders.join(', ')}"
  end
end
