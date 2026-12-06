# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "A static lookup that misses a name the app declares" do
  gem_note = "a gem may define it"

  around do |example|
    Dir.mktmpdir("declared-miss") do |dir|
      @root = dir
      {
        "app/models/application_record.rb" => "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n",
        "app/models/post.rb" => "class Post < ApplicationRecord\nend\n",
        "app/models/money.rb" => "class Money\n  def initialize(cents) = @cents = cents\nend\n",
        "app/models/formatting.rb" => "module Formatting\n  def self.call; end\nend\n",
        "app/models/concerns/trackable.rb" => "module Trackable\n  extend ActiveSupport::Concern\nend\n",
        "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\nend\n",
        "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  def index; end\nend\n",
        "app/helpers/application_helper.rb" => "module ApplicationHelper\n  def page_title = \"t\"\nend\n",
        "app/mailers/application_mailer.rb" => "class ApplicationMailer < ActionMailer::Base\nend\n",
        "app/mailers/post_mailer.rb" => "class PostMailer < ApplicationMailer\n  def created; end\nend\n",
        "db/schema.rb" => "ActiveRecord::Schema[7.0].define(version: 1) do\n  create_table \"posts\" do |t|\n  end\nend\n"
      }.each do |path, source|
        FileUtils.mkdir_p(File.join(dir, File.dirname(path)))
        File.write(File.join(dir, path), source)
      end
      example.run
    end
  end

  before do
    RailsAiContext::Tools::BaseTool.reset_cache!
    allow(RailsAiContext).to receive(:static_tier?).and_return(true)
    allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(@root))
  end

  after { RailsAiContext::Tools::BaseTool.reset_cache! }

  def answer(tool, **args)
    tool.call(**args).content.first[:text]
  end

  it "says the app declares an abstract ApplicationRecord, and why it is not a listed model" do
    text = answer(RailsAiContext::Tools::GetModelDetails, model: "ApplicationRecord")

    expect(text).to include("Model 'ApplicationRecord' not found.",
                            "_The app declares `ApplicationRecord` in `app/models/application_record.rb`, but it is abstract, so it is not listed as a model._")
    expect(text).not_to include(gem_note)
  end

  it "says a plain Ruby class under app/models is not read as an Active Record model" do
    text = answer(RailsAiContext::Tools::GetModelDetails, model: "Money")

    expect(text).to include("_The app declares `Money` in `app/models/money.rb`, but the static scan does not read it as an Active Record model._")
    expect(text).not_to include(gem_note)
  end

  it "says the same when a test is generated for it" do
    text = answer(RailsAiContext::Tools::GenerateTest, model: "Money")

    expect(text).to include("_The app declares `Money` in `app/models/money.rb`")
    expect(text).not_to include(gem_note)
  end

  it "says an app module that is not a concern is declared, not that a gem may define it" do
    text = answer(RailsAiContext::Tools::GetConcern, name: "Formatting")

    expect(text).to include("Concern 'Formatting' not found.",
                            "_The app declares `Formatting` in `app/models/formatting.rb`, but not as a concern this lists._")
    expect(text).not_to include(gem_note)
  end

  it "says the same for a helper, a mailer and a controller lookup" do
    expect(answer(RailsAiContext::Tools::GetHelperMethods, helper: "Formatting"))
      .to include("_The app declares `Formatting` in `app/models/formatting.rb`, but not as a helper this lists._")
    expect(answer(RailsAiContext::Tools::GetMailers, mailer: "Money"))
      .to include("_The app declares `Money` in `app/models/money.rb`, but not as a mailer this lists._")
    File.write(File.join(@root, "app/controllers/reports_controller.rb"), "class ReportsController\nend\n")
    expect(answer(RailsAiContext::Tools::GetControllers, controller: "ReportsController"))
      .to include("_The app declares `ReportsController` in `app/controllers/reports_controller.rb`, but not as a controller this lists._")
  end

  it "still says a gem may define a name the app declares nowhere" do
    text = answer(RailsAiContext::Tools::GetModelDetails, model: "Nowhere")

    expect(text).to include("Model 'Nowhere' not found.",
                            "_Only the app's own files are read here; a gem may define it, which is read only with the app booted._")
    expect(answer(RailsAiContext::Tools::GetConcern, name: "Nowhere")).to include(gem_note)
  end
end
