# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

# Regression coverage for the glob-sourced file-read hardening added after
# v5.9.0. `get_service_pattern`, `get_job_pattern`, and `get_helper_methods`
# all previously globbed `app/services/`, `app/jobs/`, and `app/helpers/`
# then called `File.size` / `safe_read` on the result with no realpath
# containment check and no `sensitive_file?` recheck. A symlink pre-planted
# inside those directories pointing at `config/master.key` (or any
# sensitive-pattern match) would leak the secret through the tool's output.
#
# Fix: each tool now filters glob results through `BaseTool.safe_glob_realpath`
# which (a) resolves the realpath, (b) enforces separator-aware containment
# under the realpath'd directory root, (c) rejects paths that match the
# configured sensitive_patterns after realpath resolution.
RSpec.describe "glob-sourced file read hardening" do
  # The tools read RailsAiContext.default_app, not Rails.root, so the app is stubbed too. Each tool
  # is given a body it would print (a job queue, a service method...), and a control writes the
  # same body to a plain file under the same name: if the control does not show the token, the
  # setup never reached the tool and the leak example would pass for nothing.
  shared_context "with a sensitive-file symlink" do |tool_dir_rel, body, file_name = "sneaky.rb"|
    let(:tmpdir) { File.realpath(Dir.mktmpdir) }
    let(:tool_dir) { File.join(tmpdir, tool_dir_rel) }
    let(:secret_path) { File.join(tmpdir, "config", "master.key") }
    let(:secret_contents) { "leak#{SecureRandom.hex(4)}" }

    before do
      FileUtils.mkdir_p(tool_dir)
      FileUtils.mkdir_p(File.dirname(secret_path))
      File.write(secret_path, body.call(secret_contents))
      File.symlink(secret_path, File.join(tool_dir, file_name))
      allow(Rails).to receive(:root).and_return(Pathname.new(tmpdir))
      allow(RailsAiContext).to receive(:default_app).and_return(RailsAiContext::StaticApp.new(tmpdir))
    end

    after { FileUtils.remove_entry(tmpdir) }

    # The token is lower case; an env name spells it in capitals. A tool's answer, or the lines one of its steps returns.
    define_method(:answer_holds_token?) do |result|
      text = result.is_a?(Array) ? result.join("\n") : result.content.first[:text]
      text.downcase.include?(secret_contents)
    end

    define_method(:plain_copy_answers?) do |&call|
      File.delete(File.join(tool_dir, file_name))
      File.write(File.join(tool_dir, file_name), body.call(secret_contents))
      answer_holds_token?(call.call)
    end
  end

  describe RailsAiContext::Tools::GetServicePattern do
    include_context "with a sensitive-file symlink", "app/services",
      ->(t) { "class #{t.capitalize}Service\n  def #{t}_run(x)\n    x\n  end\nend\n" }, "sneaky_service.rb"

    it "does not leak master.key content via a symlinked service file" do
      expect(answer_holds_token?(described_class.call(detail: "full"))).to be(false)
    end

    it "shows a service file's content when the file is not linked" do
      expect(plain_copy_answers? { described_class.call(detail: "full") }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetJobPattern do
    include_context "with a sensitive-file symlink", "app/jobs",
      ->(t) { "class #{t.capitalize}Job < ApplicationJob\n  queue_as :#{t}\nend\n" }, "sneaky_job.rb"

    it "does not leak master.key content via a symlinked job file" do
      expect(answer_holds_token?(described_class.call(detail: "full"))).to be(false)
    end

    it "shows a job file's content when the file is not linked" do
      expect(plain_copy_answers? { described_class.call(detail: "full") }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetHelperMethods do
    include_context "with a sensitive-file symlink", "app/helpers",
      ->(t) { "module #{t.capitalize}Helper\n  def #{t}_label; end\nend\n" }, "sneaky_helper.rb"

    it "does not leak master.key content via a symlinked helper file" do
      expect(answer_holds_token?(described_class.call(detail: "full"))).to be(false)
    end

    it "shows a helper file's content when the file is not linked" do
      expect(plain_copy_answers? { described_class.call(detail: "full") }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetTurboMap do
    include_context "with a sensitive-file symlink", "app/models",
      ->(t) { "class #{t.capitalize} < ApplicationRecord\n  broadcasts_to :#{t}\nend\n" }

    it "does not leak master.key content via a symlinked model file" do
      expect(answer_holds_token?(described_class.call)).to be(false)
    end

    it "shows a model file's broadcast when the file is not linked" do
      expect(plain_copy_answers? { described_class.call }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetConventions do
    include_context "with a sensitive-file symlink", "app/controllers",
      ->(t) { "class SneakyController < ApplicationController\n  def show\n    can_#{t}?\n  end\nend\n" }, "sneaky_controller.rb"

    # The rest of the answer comes from the booted app's conventions; the controller scan is the step that reads files.
    it "does not leak master.key content via a symlinked controller file" do
      expect(answer_holds_token?(described_class.send(:detect_app_patterns))).to be(false)
    end

    it "shows a controller file's check when the file is not linked" do
      expect(plain_copy_answers? { described_class.send(:detect_app_patterns) }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetEnv do
    # An ERB body: the scan reads a file that is not Ruby by name, as master.key is, for its tags only.
    include_context "with a sensitive-file symlink", "app/views",
      ->(t) { "<%= ENV.fetch(\"#{t.upcase}_HOST\", \"localhost\") %>\n" }, "sneaky.html.erb"

    it "does not leak master.key content via a symlinked app file" do
      expect(answer_holds_token?(described_class.call)).to be(false)
    end

    it "shows an app file's env read when the file is not linked" do
      expect(plain_copy_answers? { described_class.call }).to be(true)
    end
  end

  describe RailsAiContext::Tools::AnalyzeFeature do
    include_context "with a sensitive-file symlink", "app/services",
      ->(t) { "class SneakyService\n  def #{t}_run; end\nend\n" }, "sneaky_service.rb"

    it "does not leak master.key content via a symlinked service file" do
      result = described_class.call(feature: "sneaky")
      expect(answer_holds_token?(result)).to be(false)
      expect(result.content.first[:text]).not_to include("config/master.key")
    end

    it "shows a service file's content when the file is not linked" do
      expect(plain_copy_answers? { described_class.call(feature: "sneaky") }).to be(true)
    end
  end

  describe RailsAiContext::Tools::SearchCode do
    include_context "with a sensitive-file symlink", "app/models", ->(t) { "# sneaky_marker #{t}\n" }, "decoy.rb"

    before { allow(RailsAiContext::Tools::SearchCode).to receive(:ripgrep_available?).and_return(false) }

    it "does not surface content from a symlink pointing at master.key" do
      expect(answer_holds_token?(described_class.call(pattern: "sneaky_marker"))).to be(false)
    end

    it "finds the content in a file that is not linked" do
      expect(plain_copy_answers? { described_class.call(pattern: "sneaky_marker") }).to be(true)
    end
  end

  describe RailsAiContext::Tools::GetStimulus do
    include_context "with a sensitive-file symlink", "app/javascript/controllers",
      ->(t) { "import { Controller } from \"@hotwired/stimulus\"\nexport default class extends Controller {\n  static targets = [\"#{t}\"]\n}\n" },
      "sneaky_controller.js"

    it "does not surface master.key content via a symlinked controller" do
      expect(answer_holds_token?(described_class.call)).to be(false)
    end

    it "shows a controller's targets when the file is not linked" do
      expect(plain_copy_answers? { described_class.call }).to be(true)
    end
  end

  describe "safe_glob_realpath helper" do
    let(:tmpdir) { Dir.mktmpdir }
    let(:real_root) { File.realpath(tmpdir).to_s }
    let(:tool_dir) { File.join(tmpdir, "app", "services") }
    let(:real_tool_dir) { File.realpath(tool_dir).to_s }

    before { FileUtils.mkdir_p(tool_dir) }
    after  { FileUtils.remove_entry(tmpdir) }

    it "returns realpath for in-tree files" do
      safe = File.join(tool_dir, "ok.rb")
      File.write(safe, "ok")
      result = RailsAiContext::Tools::BaseTool.send(:safe_glob_realpath, safe, real_tool_dir, real_root)
      expect(result).to eq(File.realpath(safe).to_s)
    end

    it "rejects symlinks escaping to sibling directories" do
      outside = File.join(tmpdir, "outside.rb")
      File.write(outside, "escape")
      link = File.join(tool_dir, "escape.rb")
      File.symlink(outside, link)
      result = RailsAiContext::Tools::BaseTool.send(:safe_glob_realpath, link, real_tool_dir, real_root)
      expect(result).to be_nil
    end

    it "rejects symlinks pointing at sensitive files" do
      secret = File.join(tmpdir, "config", "master.key")
      FileUtils.mkdir_p(File.dirname(secret))
      File.write(secret, "secret")
      link = File.join(tool_dir, "evil.rb")
      File.symlink(secret, link)
      result = RailsAiContext::Tools::BaseTool.send(:safe_glob_realpath, link, real_tool_dir, real_root)
      expect(result).to be_nil
    end

    it "rejects broken symlinks without raising" do
      link = File.join(tool_dir, "dangling.rb")
      File.symlink("/nonexistent/path/nowhere.rb", link)
      result = RailsAiContext::Tools::BaseTool.send(:safe_glob_realpath, link, real_tool_dir, real_root)
      expect(result).to be_nil
    end

    it "uses separator-aware containment (blocks sibling-prefix bypass)" do
      sibling = "#{tmpdir}/app/services_evil"
      FileUtils.mkdir_p(sibling)
      sibling_file = File.join(sibling, "evil.rb")
      File.write(sibling_file, "evil")
      result = RailsAiContext::Tools::BaseTool.send(:safe_glob_realpath, sibling_file, real_tool_dir, real_root)
      expect(result).to be_nil
    end
  end
end
