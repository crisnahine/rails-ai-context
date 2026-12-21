# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require "open3"

# Each app is written to disk for the walk and loaded into this process, where Rails reflection
# says what the class declares. The walk's answer must agree.
RSpec.describe RailsAiContext::ClassDeclarations do
  around do |example|
    raise "already defined: Tracker" if Object.const_defined?(:Tracker, false)

    Dir.mktmpdir("class-declarations") do |dir|
      @dir = dir
      example.run
    ensure
      Object.send(:remove_const, :Tracker) if Object.const_defined?(:Tracker, false)
    end
  end

  # Writes the files; answers which file declares a constant.
  def written(files)
    @files = {}
    files.each do |relative, source|
      path = File.join(@dir, relative)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, source)
      RailsAiContext::Introspectors::DeclaredConstant.declarations(source, all: true).each { |d| @files[d.name] ||= path }
    end
  end

  # Writes the files and runs them here, in the order given.
  def app(files)
    written(files)
    files.each { |relative, source| TOPLEVEL_BINDING.eval(source, File.join(@dir, relative)) }
  end

  def walk(name, keys: %i[callbacks associations])
    described_class.for(name, lookup: ->(constant) { @files[constant] }, keys: keys, file: @files[name],
                              listeners: RailsAiContext::Introspectors::ModelIntrospector::LISTENERS, root: @dir, prefer: "model")
  end

  def saves(name) = walk(name).declarations[:callbacks].map { |callback| callback[:method].to_s }

  def booted_saves(klass) = klass._save_callbacks.map { |callback| callback.filter.to_s }

  let(:record) do
    { "app/models/concerns/tracker/stamped.rb" => <<~RUBY,
        module Tracker
          module Stamped
            extend ActiveSupport::Concern
            included do
              before_save :stamp
            end
          end
        end
      RUBY
      "app/models/tracker/record.rb" => <<~RUBY }
        module Tracker
          class Record < ActiveRecord::Base
            self.abstract_class = true
            before_save :base_first
            include Stamped
          end
        end
      RUBY
  end

  it "runs a superclass's body and its concern before the class, and a concern the chain already holds not again" do
    app(record.merge("app/models/tracker/item.rb" => <<~RUBY))
      module Tracker
        class Item < Record
          before_save :own_first
          include Stamped
          before_save :own_last
        end
      end
    RUBY

    expect(booted_saves(Tracker::Item)).to eq(%w[base_first stamp own_first own_last])
    expect(saves("Tracker::Item")).to eq(booted_saves(Tracker::Item))
    expect(walk("Tracker::Item").declarations[:callbacks].map { |callback| callback[:declared_in] }).to eq([ "Tracker::Record", "Tracker::Record", nil, nil ])
  end

  it "walks the superclasses it is given with no lookup, and refuses a call that gives neither" do
    app(record.merge("app/models/tracker/item.rb" => <<~RUBY))
      module Tracker
        class Item < Record
          before_save :own_first
        end
      end
    RUBY
    listeners = RailsAiContext::Introspectors::ModelIntrospector::LISTENERS
    given = described_class.for("Tracker::Item", keys: %i[callbacks], file: @files["Tracker::Item"], listeners: listeners, root: @dir,
                                                 prefer: "model", bases: [ [ "Tracker::Record", @files["Tracker::Record"] ] ])

    expect(given.declarations[:callbacks].map { |callback| callback[:method].to_s }).to eq(booted_saves(Tracker::Item))
    expect { described_class.for("Tracker::Item", keys: %i[callbacks], listeners: listeners, root: @dir) }.to raise_error(ArgumentError, /lookup: or bases:/)
  end

  it "reads one class of a file that declares two" do
    app(record.merge("app/models/tracker/item.rb" => <<~RUBY))
      module Tracker
        class Item < Record
          before_save :item
        end

        class Special < Item
          before_save :special
        end
      end
    RUBY

    expect(saves("Tracker::Item")).to eq(booted_saves(Tracker::Item))
    expect(saves("Tracker::Special")).to eq(booted_saves(Tracker::Special))
  end

  it "runs a concern's class method macro at the class's call, with the call's arguments" do
    app(record.merge(
          "app/models/concerns/tracker/watched.rb" => <<~RUBY,
            module Tracker
              module Watched
                extend ActiveSupport::Concern
                class_methods do
                  def watches(name)
                    before_save :"watch_\#{name}"
                  end
                end
              end
            end
          RUBY
          "app/models/tracker/note.rb" => <<~RUBY
            module Tracker
              class Note < Record
                include Watched
                watches :title
              end
            end
          RUBY
        ))

    expect(booted_saves(Tracker::Note)).to eq(%w[base_first stamp watch_title])
    expect(saves("Tracker::Note")).to eq(booted_saves(Tracker::Note))
  end

  it "keeps a parent's skip where the parent declares it" do
    app(record.merge("app/models/tracker/middle.rb" => <<~RUBY, "app/models/tracker/leaf.rb" => <<~RUBY))
      module Tracker
        class Middle < Record
          self.abstract_class = true
          skip_callback :save, :before, :base_first
        end
      end
    RUBY
      module Tracker
        class Leaf < Middle
          before_save :leaf
        end
      end
    RUBY

    declared = walk("Tracker::Leaf").declarations[:callbacks]
    expect(declared.map { |callback| [ callback[:method].to_s, callback[:skip] || false, callback[:declared_in] ] })
      .to eq([ [ "base_first", false, "Tracker::Record" ], [ "stamp", false, "Tracker::Record" ], [ "base_first", true, "Tracker::Middle" ], [ "leaf", false, nil ] ])
    static = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@dir)).static_call
    expect(static["Tracker::Leaf"][:callbacks]).to eq("before_save" => booted_saves(Tracker::Leaf))
  end

  it "keeps a prepended callback's declaration where it is written, for the chain to put first" do
    app(record.merge("app/models/tracker/item.rb" => <<~RUBY))
      module Tracker
        class Item < Record
          before_save :own
          before_save :early, prepend: true
        end
      end
    RUBY

    expect(saves("Tracker::Item")).to eq(%w[base_first stamp own early])
    static = RailsAiContext::Introspectors::ModelIntrospector.new(RailsAiContext::StaticApp.new(@dir)).static_call
    expect(booted_saves(Tracker::Item)).to eq(%w[early base_first stamp own])
    expect(static["Tracker::Item"][:callbacks]).to eq("before_save" => booted_saves(Tracker::Item))
  end

  describe "a model base the app reopens outside app/models" do
    # A base reopened here would stay reopened for every later example, so Ruby loads the files apart.
    def booted_apart(name, paths)
      script = 'require "active_record"; ActiveRecord::Base; ARGV.drop(1).each { |path| load path }; ' \
               'puts Object.const_get(ARGV.first)._save_callbacks.map { |callback| callback.filter }.join(" ")'
      out, status = Open3.capture2e(RbConfig.ruby, "-e", script, name, *paths)
      expect(status).to be_success, out
      out.split
    end

    def configured(files)
      files.map do |relative, source|
        path = File.join(@dir, relative)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, source)
        path
      end
    end

    it "runs a reopened ActiveRecord::Base's and an on_load block's callbacks first, in load order" do
      initializers = configured(
        "config/initializers/active_record.rb" => "class ActiveRecord::Base\n  before_save :everywhere\nend\n",
        "config/initializers/stamps.rb" => "ActiveSupport.on_load(:active_record) do\n  before_save :hooked\nend\n"
      )
      written(record.merge("app/models/tracker/item.rb" => "module Tracker\n  class Item < Record\n    before_save :own\n  end\nend\n"))
      models = %w[app/models/concerns/tracker/stamped.rb app/models/tracker/record.rb app/models/tracker/item.rb].map { |relative| File.join(@dir, relative) }

      booted = booted_apart("Tracker::Item", initializers + models)
      found = walk("Tracker::Item")

      expect(booted).to eq(%w[everywhere hooked base_first stamp own])
      expect(saves("Tracker::Item")).to eq(booted)
      expect(found.declarations[:callbacks].map { |callback| callback[:declared_in] })
        .to eq([ "ActiveRecord::Base", "ActiveRecord::Base", "Tracker::Record", "Tracker::Record", nil ])
    end

    it "runs an ApplicationRecord class_eval after ApplicationRecord's own body, and leaves out what a method body declares" do
      initializers = configured(
        "config/initializers/active_record.rb" => "class ActiveRecord::Base\n  before_save :everywhere\n  def touch_later\n    before_save :never\n  end\nend\n"
      )
      written("app/models/application_record.rb" => "class ApplicationRecord < ActiveRecord::Base\n  self.abstract_class = true\n  before_save :app_first\nend\n",
              "app/models/tracker/item.rb" => "module Tracker\n  class Item < ApplicationRecord\n    before_save :own\n  end\nend\n")
      later = configured("config/initializers/application_record.rb" => "ApplicationRecord.class_eval do\n  before_save :app_later\nend\n")
      models = %w[app/models/application_record.rb app/models/tracker/item.rb].map { |relative| File.join(@dir, relative) }

      booted = booted_apart("Tracker::Item", [ initializers.first, models.first, later.first, models.last ])
      found = walk("Tracker::Item")

      expect(booted).to eq(%w[everywhere app_first app_later own])
      expect(saves("Tracker::Item")).to eq(booted)
      expect(found.declarations[:callbacks].map { |callback| callback[:declared_in] }).to eq([ "ActiveRecord::Base", "ApplicationRecord", "ApplicationRecord", nil ])
    end
  end

  it "says which superclass and which concern it could not read" do
    path = File.join(@dir, "app/models/tracker/item.rb")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "module Tracker\n  class Item < Record\n    include Lost\n  end\nend\n")
    @files = { "Tracker::Item" => path, "Tracker::Record" => File.join(@dir, "app/models/tracker/record.rb") }

    found = walk("Tracker::Item")
    expect(found.unread.map { |entry| [ entry.name, entry.reason ] }).to eq([ [ "Lost", :concern ], [ "Tracker::Record", :base ] ])
  end

  describe "class-body calls it did not read" do
    def unread_calls(source)
      written("app/models/tracker/item.rb" => source)
      walk("Tracker::Item", keys: %i[callbacks associations validations scopes macros]).unread_calls
    end

    it "lists a gem macro the walk does not expand" do
      found = unread_calls("class Tracker::Item < ActiveRecord::Base\n  has_paper_trail\nend\n")

      expect(found.map { |call| call.slice(:name, :line) }).to eq([ { name: "has_paper_trail", line: 2 } ])
    end

    it "leaves out what a reader recorded, what the app defines and calls that declare nothing" do
      written("app/models/concerns/tracker/stamped.rb" => <<~RUBY)
        module Tracker
          module Stamped
            extend ActiveSupport::Concern
            class_methods do
              def stamps(*names) = names
            end
          end
        end
      RUBY
      found = unread_calls(<<~RUBY)
        class Tracker::Item < ActiveRecord::Base
          include Tracker::Stamped
          self.table_name = "items"
          belongs_to :owner
          scope :recent, -> {
            where(created_at: 1.day.ago..)
          }
          with_options presence: true do
            validates :title
          end
          attr_accessor :draft
          stamps :title
          private
          def secret = 1
        end
      RUBY

      expect(found).to eq([])
    end

    it "lists a gem macro, a string eval and an unknown call, with secrets filtered, but no eval block" do
      found = unread_calls(<<~RUBY)
        class Tracker::Item < ActiveRecord::Base
          monetize :price_cents
          class_eval <<~CODE, __FILE__, __LINE__ + 1
            def extra = 1
          CODE
          class_eval do
            def other = 2
          end
          connect_vault api_key: "#{%w[sk_ live_].join}0123456789abcdefghijklmn"
          include ImageUploader::Attachment(:image)
        end
      RUBY

      expect(found.map { |call| call.slice(:name, :line) })
        .to eq([ { name: "monetize", line: 2 }, { name: "class_eval", line: 3 }, { name: "connect_vault", line: 9 }, { name: "include", line: 10 } ])
      expect(found[2][:text]).to start_with("connect_vault api_key:")
      expect(found[2][:text]).not_to include(%w[sk_ live_].join + "0123456789")
    end
  end
end
