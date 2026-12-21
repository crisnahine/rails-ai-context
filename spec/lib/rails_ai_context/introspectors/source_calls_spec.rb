# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Introspectors::SourceCalls do
  let(:source) do
    <<~RUBY
      class ImportJob < ApplicationJob
        # Account.find is named here, in a comment
        LOG = "Report.call"

        def perform(id)
          account = Account.find(id)
          Billing::Charge.call(account)
          ::Audit::Entry.create!(account: account)
          ImportJob.perform_later(id)
          Rails.logger.info(account)
          UserMailer.welcome(account).deliver_later
        end
      end
    RUBY
  end

  # The regex this replaced counted a call written in a comment or a string,
  # and each tool carried its own copy of the verb and ignore lists.
  it "reads the calls off the nodes, not the text" do
    expect(described_class.calls(source, own: "ImportJob"))
      .to eq([ "Account.find", "Audit::Entry.create!", "Billing::Charge.call", "UserMailer.welcome" ])
  end

  it "answers the classes alone for a listing that names collaborators" do
    expect(described_class.classes(source, own: "ImportJob"))
      .to eq([ "Account", "Audit::Entry", "Billing::Charge", "UserMailer" ])
  end

  # The receiver of a delivery is the message an action built, so the mailer
  # and its action are read off the chain, `with` params and all.
  it "names the mailer action behind a delivered mail" do
    source = <<~RUBY
      UserMailer.with(user: user, at: Time.now).reset_password.deliver_now
      Billing::ReceiptMailer.paid(charge).deliver_later(wait: 1.minute)
      message.deliver_later
    RUBY

    expect(described_class.calls(source)).to eq([ "Billing::ReceiptMailer.paid", "UserMailer.reset_password" ])
  end

  it "reads a delivery chain split over lines, and a string in its params, off the nodes" do
    source = <<~RUBY
      UserMailer.with(user: user)
        .welcome
        .deliver_later
      AdminMailer
        .notify(user)
        .deliver_now
      ::Billing::ReceiptMailer.with(note: ").x").paid.deliver_later
      UserMailer.with(user: user).deliver_now
    RUBY

    expect(described_class.calls(source))
      .to eq([ "AdminMailer.notify", "Billing::ReceiptMailer.paid", "UserMailer.welcome" ])
  end

  # Each line but the first is a verb call the listener hits, so only the ignore list and `own:` keep it out.
  it "leaves out the framework and the file's own class" do
    source = "Account.find(1)\nFile.new(path)\nTime.new\nApplicationRecord.where(id: 1)\n::ActiveRecord.create!\nImportJob.perform_later(1)\n"
    expect(described_class.calls(source, own: "ImportJob")).to eq([ "Account.find" ])
  end

  # A bang method says it changes something, which is the work handed off:
  # A badge job can do nothing but `GithubBadges.grant!`.
  it "lists any bang method called on a class" do
    source = <<~RUBY
      module Jobs
        class GrantGithubBadges < ::Jobs::Scheduled
          def execute(args)
            GithubBadges.grant!
            return if !SiteSetting.enabled
          end
        end
      end
    RUBY

    expect(described_class.calls(source, own: "Jobs::GrantGithubBadges")).to eq([ "GithubBadges.grant!" ])
  end

  it "answers nothing for source it cannot read" do
    expect(described_class.calls(nil)).to eq([])
  end

  describe ".enqueue_calls" do
    let(:helpers) { [ { owner: "Jobs", method: "enqueue", job_arg: 0 } ] }

    it "finds every adapter's enqueue call and the app's own helper, off the nodes" do
      source = <<~RUBY
        def run
          # ReportJob.perform_later is named here, in a comment
          RefreshWorker.perform_in(5.minutes, 1)
          ReminderWorker.perform_at(time)
          Jobs.enqueue(:process_post, id: 1)
          NotifyJob.set(wait: 1.hour).perform_later
        end
      RUBY

      found = described_class.enqueue_calls(source, helpers).map { |hit| "#{hit[:receiver]}.#{hit[:name]}" }
      expect(found).to eq([ "RefreshWorker.perform_in", "ReminderWorker.perform_at", "Jobs.enqueue",
                            "NotifyJob.set(wait: 1.hour).perform_later" ])
    end

    it "does not count another receiver's method of a helper's name" do
      expect(described_class.enqueue_calls("Queue.enqueue(:x)", helpers)).to eq([])
    end
  end

  it "lists a scheduled enqueue among the calls" do
    expect(described_class.calls("RefreshWorker.perform_in(5.minutes, 1)")).to eq([ "RefreshWorker.perform_in" ])
  end
end
