# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::EnvReferences do
  around { |example| Dir.mktmpdir { |dir| @root = File.realpath(dir); example.run } }

  def names_in(rel)
    Array(described_class.scan(@root)[File.join(@root, rel)]).map { |ref| ref[:name] }
  end

  it "reads each ENV name a Ruby file reads, with its default and whether it can be nil" do
    write_file(@root, "app/services/billing.rb", <<~RUBY)
      class Billing
        KEY = ENV.fetch("STRIPE_TIMEOUT", "30")
        PORT = ENV["PORT"]
      end
    RUBY

    refs = described_class.scan(@root)[File.join(@root, "app/services/billing.rb")]

    expect(refs).to include(a_hash_including(name: "STRIPE_TIMEOUT", default: "30"))
    expect(refs).to include(a_hash_including(name: "PORT", bracket: true))
  end

  it "reads the ERB in a config YAML file" do
    write_file(@root, "config/database.yml", "production:\n  host: <%= ENV[\"DB_HOST\"] %>\n")

    expect(names_in("config/database.yml")).to eq(%w[DB_HOST])
  end

  it "reads config.ru, db/seeds and the Ruby scripts in bin, and skips a shell script there" do
    write_file(@root, "config.ru", "map \"/health\" do\n  run ->(env) { [200, {}, [ENV.fetch(\"HEALTH_TOKEN\", \"ok\")]] }\nend\n")
    write_file(@root, "db/seeds.rb", "User.create!(email: ENV.fetch(\"ADMIN_EMAIL\"))\n")
    write_file(@root, "db/seeds/admins.rb", "ENV[\"SEED_ADMINS\"]\n")
    write_file(@root, "bin/setup", "#!/usr/bin/env ruby\nputs ENV[\"SETUP_TOKEN\"]\n")
    write_file(@root, "bin/docker-entrypoint", "#!/bin/bash -e\nif [ -z \"${ENV[\"SHELL_ONLY\"]}\" ]; then exit; fi\n")

    expect(names_in("config.ru")).to eq(%w[HEALTH_TOKEN])
    expect(names_in("db/seeds.rb")).to eq(%w[ADMIN_EMAIL])
    expect(names_in("db/seeds/admins.rb")).to eq(%w[SEED_ADMINS])
    expect(names_in("bin/setup")).to eq(%w[SETUP_TOKEN])
    expect(names_in("bin/docker-entrypoint")).to be_empty
  end

  it "does not read a commented-out ENV reference" do
    write_file(@root, "lib/tasks/setup.rake", "# ENV[\"GONE\"]\nENV.fetch(\"KEPT\")\n")

    expect(names_in("lib/tasks/setup.rake")).to eq(%w[KEPT])
  end

  # Rails' generated database.yml shows `url: <%= ENV["MY_APP_DATABASE_URL"] %>`
  # in a comment, and the app was said to read it.
  it "does not read the tag on a YAML comment line, and keeps the lines after it numbered" do
    write_file(@root, "config/database.yml", <<~YAML)
      # As a URL instead:
      #   production:
      #     url: <%= ENV["MY_APP_DATABASE_URL"] %>
      production:
        password: <%= ENV["APP_DATABASE_PASSWORD"] %>
    YAML
    write_file(@root, "config/cable.yml", "production:\n  # <%= ENV[\"OLD_REDIS\"] %>\n  url: <%= ENV.fetch(\"REDIS_URL\") { \"redis://localhost:6379/1\" } %>\n")

    refs = described_class.scan(@root)

    expect(refs[File.join(@root, "config/database.yml")]).to eq([ { name: "APP_DATABASE_PASSWORD", line: 5, bracket: true } ])
    expect(refs[File.join(@root, "config/cable.yml")]).to eq([ { name: "REDIS_URL", line: 3, default_unread: true } ])
  end

  it "skips a file too large to read and still reads the ENV in the files next to it" do
    write_file(@root, "db/seeds.rb", "User.create!(name: ENV.fetch(\"BIG\", \"#{"x" * 200}\"))\n")
    write_file(@root, "config/initializers/keys.rb", "KEY = ENV.fetch(\"API_KEY\")\n")
    allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(100)

    expect(names_in("config/initializers/keys.rb")).to eq(%w[API_KEY])
    expect(names_in("db/seeds.rb")).to be_empty
  end

  it "leaves out a file that reads no ENV" do
    write_file(@root, "app/models/user.rb", "class User; end\n")

    expect(described_class.scan(@root)).to be_empty
  end

  it "reads the ENV names Rails.app.creds and Rails.app.envs look up, nested keys joined by __" do
    write_file(@root, "config/initializers/keys.rb", <<~RUBY)
      STRIPE_KEY = Rails.app.creds.require(:stripe_api_key)
      OTHER = ENV.fetch("OTHER_KEY", nil)
      HOST = Rails.application.creds.option(:database, :host, default: "localhost")
      DEBUG = Rails.app.envs.option(:debug)
      SECRET = Rails.app.credentials.require(:only_encrypted)
      DYN = Rails.app.creds.require(name)
    RUBY

    refs = described_class.scan(@root)[File.join(@root, "config/initializers/keys.rb")]

    expect(refs.map { |ref| ref[:name] }).to eq(%w[STRIPE_API_KEY OTHER_KEY DATABASE__HOST DEBUG])
    expect(refs).to include(a_hash_including(name: "DATABASE__HOST", default: "localhost"))
    expect(refs).to include(a_hash_including(name: "DEBUG", bracket: true))
    expect(refs.find { |ref| ref[:name] == "STRIPE_API_KEY" }).not_to include(:bracket, :default)
  end

  # One app keeps 126MB of locale YAML, half of it spelling "ENV" as text, and
  # the scan read and parsed every file: 11s of a static run for no answer.
  it "reads no locale file and parses no YAML without an ERB tag" do
    write_file(@root, "config/locales/en.yml", "en:\n  env: \"ENV\"\n")
    write_file(@root, "config/plain.yml", "key: ENV_NAME\n")
    write_file(@root, "config/database.yml", "url: <%= ENV[\"DATABASE_URL\"] %>\n")
    read = []
    allow(RailsAiContext::SafeFile).to receive(:read).and_wrap_original do |original, path, *rest|
      read << File.basename(path.to_s)
      original.call(path, *rest)
    end
    allow(RailsAiContext::ErbSource).to receive(:ruby_in_place).and_call_original

    found = described_class.scan(@root)

    expect(found.values.flatten.map { |ref| ref[:name] }).to eq([ "DATABASE_URL" ])
    expect(read).not_to include("en.yml")
    expect(RailsAiContext::ErbSource).to have_received(:ruby_in_place).once
  end
end
