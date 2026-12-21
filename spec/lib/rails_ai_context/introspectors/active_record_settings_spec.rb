# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::Introspectors::ActiveRecordSettings do
  def settings(files)
    Dir.mktmpdir do |dir|
      write_files(dir, files)
      return [ described_class.for(dir), described_class.unread(dir) ]
    end
  end

  describe ".fk_ignore_pattern?" do
    def set?(files)
      Dir.mktmpdir do |dir|
        write_files(dir, files)
        return described_class.fk_ignore_pattern?(dir)
      end
    end

    it "is true where an initializer assigns ActiveRecord::SchemaDumper.fk_ignore_pattern, and only then" do
      expect(set?("config/initializers/d.rb" => "ActiveRecord::SchemaDumper.fk_ignore_pattern = /\\Atmp_/\n")).to be(true)
      expect(set?("config/application.rb" => "class Application < Rails::Application\n  ActiveRecord::SchemaDumper.fk_ignore_pattern = /x/\nend\n")).to be(true)
      expect(set?("config/initializers/d.rb" => "# ActiveRecord::SchemaDumper.fk_ignore_pattern = /x/\nActiveRecord::SchemaDumper.ignore_tables = [\"x\"]\n")).to be(false)
      expect(set?({})).to be(false)
    end
  end

  # Rails copies config.active_record.schema_format onto ActiveRecord in an after_initialize hook.
  it "lets config.active_record.schema_format win over a later ActiveRecord.schema_format" do
    result = settings("config/application.rb" => "class Application < Rails::Application\n  config.active_record.schema_format = :sql\nend\n",
                      "config/initializers/zz.rb" => "ActiveRecord.schema_format = :ruby\n")

    expect(result.first[:schema_format]).to eq(:sql)
  end

  it "keeps a literal schema_format when a later one is computed, since only the table settings are judged that way" do
    result = settings("config/application.rb" => "class Application < Rails::Application\n  config.active_record.schema_format = :sql\nend\n",
                      "config/initializers/a.rb" => "Rails.application.config.active_record.schema_format = ENV.fetch(\"SF\", \"sql\").to_sym\n")

    expect(result).to eq([ { schema_format: :sql }, [] ])
  end

  it "takes ActiveRecord.schema_format when config sets none" do
    expect(settings("config/initializers/zz.rb" => "ActiveRecord.schema_format = :sql\n").first[:schema_format]).to eq(:sql)
  end

  # The base's load hook copies config first; a direct assignment runs after it.
  it "lets a direct ActiveRecord::Base affix win over config.active_record" do
    result = settings("config/application.rb" => "class Application < Rails::Application\n  config.active_record.table_name_prefix = \"cfg_\"\nend\n",
                      "config/initializers/a.rb" => "ActiveRecord::Base.table_name_prefix = \"base_\"\n")

    expect(result.first[:table_name_prefix]).to eq("base_")
  end

  it "takes what the environment file and the initializers set after config/application.rb" do
    result = settings("config/application.rb" => "class Application < Rails::Application\n  config.active_record.table_name_prefix = \"op_\"\nend\n",
                      "config/environments/#{RailsAiContext.environment_name}.rb" => "Rails.application.configure do\n  config.active_record.table_name_suffix = \"_v1\"\nend\n",
                      "config/initializers/ar.rb" => "ActiveRecord::Base.pluralize_table_names = false\n",
                      "config/initializers/z.rb" => "Rails.application.config.active_record.table_name_suffix = \"_v2\"\n")

    expect(result.first).to eq(table_name_prefix: "op_", table_name_suffix: "_v2", pluralize_table_names: false)
  end

  it "takes what an on_load(:active_record) block sets on the base class" do
    result = settings("config/initializers/ar.rb" => "ActiveSupport.on_load(:active_record) do\n  self.table_name_prefix = \"app_\"\n  self.pluralize_table_names = false\nend\n")

    expect(result.first).to eq(table_name_prefix: "app_", pluralize_table_names: false)
  end

  it "keeps a value only the running app computes out of the settings, and names it as unread", :aggregate_failures do
    computed = "ActiveRecord::Base.table_name_prefix = ENV.fetch(\"P\", \"\")\n"
    literal = "ActiveRecord::Base.table_name_prefix = \"z_\"\n"
    config = "class Application < Rails::Application\n  config.active_record.table_name_prefix = \"cfg_\"\nend\n"

    expect(settings("config/initializers/a.rb" => computed)).to eq([ {}, [ :table_name_prefix ] ])
    # Each runs after the one before it, so the last decides.
    expect(settings("config/initializers/a.rb" => computed, "config/initializers/b.rb" => literal)).to eq([ { table_name_prefix: "z_" }, [] ])
    expect(settings("config/initializers/a.rb" => literal, "config/initializers/b.rb" => computed)).to eq([ {}, [ :table_name_prefix ] ])
    expect(settings("config/application.rb" => config, "config/initializers/a.rb" => computed)).to eq([ {}, [ :table_name_prefix ] ])
    expect(settings("config/application.rb" => config.sub("\"cfg_\"", "ENV[\"P\"]"), "config/initializers/a.rb" => literal))
      .to eq([ { table_name_prefix: "z_" }, [] ])
  end
end
