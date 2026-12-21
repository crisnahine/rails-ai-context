# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe RailsAiContext::BaseMixins do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = File.realpath(dir)
      example.run
    end
  end

  def mixins
    described_class.models(@root).map { |mixin| [ mixin.name, mixin.macro, mixin.path&.delete_prefix("#{@root}/") ] }
  end

  it "finds a module an on_load(:active_record) hook includes into every model" do
    write_file(@root, "config/initializers/auditing.rb", "ActiveSupport.on_load(:active_record) do\n  include Auditable\nend\n")
    write_file(@root, "app/models/concerns/auditable.rb", "module Auditable\nend\n")

    expect(mixins).to eq([ [ "Auditable", :include, "app/models/concerns/auditable.rb" ] ])
  end

  # `watch` and the MCP server run again in one process after an edit.
  it "answers once per run, and a later run reads an initializer added since" do
    write_file(@root, "config/initializers/soft_delete.rb", "ActiveRecord::Base.send(:include, SoftDelete)\n")
    first = RailsAiContext::RunCache.around do
      before = mixins
      write_file(@root, "config/initializers/auditing.rb", "ActiveRecord::Base.include Auditable\n")
      [ before, mixins ]
    end
    later = RailsAiContext::RunCache.around { mixins }

    expect(first).to eq([ [ [ "SoftDelete", :include, nil ] ] ] * 2)
    expect(later).to contain_exactly([ "SoftDelete", :include, nil ], [ "Auditable", :include, nil ])
  end

  it "finds a module sent to ActiveRecord::Base" do
    write_file(@root, "config/initializers/soft_delete.rb", "ActiveRecord::Base.send(:include, SoftDelete)\n")

    expect(mixins).to eq([ [ "SoftDelete", :include, nil ] ])
  end

  it "finds a module written into a reopened ApplicationRecord" do
    write_file(@root, "lib/extensions.rb", "class ApplicationRecord\n  extend Searchable\nend\n")

    expect(mixins).to eq([ [ "Searchable", :extend, nil ] ])
  end

  it "finds a module written into a class_eval block, and reads the class methods that block defines" do
    write_file(@root, "config/initializers/i18n.rb", "ActiveRecord::Base.class_eval do\n  include Localized\n  class << self\n    def validates_locale; end\n  end\nend\n")

    expect(mixins).to eq([ [ "Localized", :include, nil ] ])
    defs = described_class.bodies(@root).flat_map { |body| RailsAiContext::ConcernMacros::SingletonLookup.own_defs(body.statements, 1) }
    expect(defs.map(&:name)).to eq(%w[validates_locale])
  end

  it "credits an on_load block only with what it runs in the base, not a nested class_eval's mixins" do
    write_file(@root, "config/initializers/pg.rb",
          "ActiveSupport.on_load(:active_record) do\n  include Auditable if defined?(Auditable)\n" \
          "  ActiveRecord::ConnectionAdapters::PostgreSQLAdapter.class_eval do\n    include PgPatch\n  end\n" \
          "  module Helpers\n    include Other\n  end\nend\n")

    expect(mixins).to eq([ [ "Auditable", :include, nil ] ])
  end

  it "finds what a base body runs as self: a self or bare class_eval, a rescue modifier, self.include" do
    write_file(@root, "config/initializers/a.rb", "ActiveSupport.on_load(:active_record) do\n  class_eval do\n    include Auditable\n  end\nend\n")
    write_file(@root, "config/initializers/b.rb", "ActiveSupport.on_load(:active_record) do\n  include Rescued rescue nil\nend\n")
    write_file(@root, "config/initializers/c.rb", "ActiveRecord::Base.class_eval do\n  self.instance_eval { self.include Tagged }\nend\n")
    write_file(@root, "config/initializers/d.rb", "ActiveSupport.on_load(:active_record) do\n  Other.class_eval { include Elsewhere }\nend\n")

    expect(mixins.map(&:first)).to eq(%w[Auditable Rescued Tagged])
  end

  it "finds a module a class_eval block includes under a condition" do
    write_file(@root, "config/initializers/i18n.rb", "ActiveRecord::Base.class_eval do\n  include Localized if defined?(Localized)\nend\n")

    expect(mixins).to eq([ [ "Localized", :include, nil ] ])
  end

  it "does not read a model file's own includes" do
    write_file(@root, "app/models/user.rb", "class User < ApplicationRecord\n  include Auditable\nend\n")

    expect(mixins).to eq([])
  end
end
