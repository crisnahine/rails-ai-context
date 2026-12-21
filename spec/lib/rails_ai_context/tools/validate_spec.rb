# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsAiContext::Tools::Validate do
  before { described_class.reset_cache! }

  describe ".call" do
    it "validates a valid Ruby file" do
      result = described_class.call(files: [ "app/models/post.rb" ])
      text = result.content.first[:text]
      expect(text).to include("syntax OK")
      expect(text).to include("1/1 files passed")
      expect(result.error?).to be false
    end

    it "detects bad Ruby syntax" do
      tmp_dir = File.join(Rails.root, "tmp")
      FileUtils.mkdir_p(tmp_dir)
      bad_file = File.join(tmp_dir, "bad_syntax_test.rb")
      File.write(bad_file, "def foo\n  puts(\"hello\"\nend")
      begin
        result = described_class.call(files: [ "tmp/bad_syntax_test.rb" ])
        text = result.content.first[:text]
        expect(text).to include("0/1 files passed")
        expect(result.error?).to be true
      ensure
        File.delete(bad_file) if File.exist?(bad_file)
      end
    end

    it "says a valid file nests deeper than it reads, rather than reporting a syntax error where it stopped" do
      deep = File.join(Rails.root, "tmp", "deep_nesting_test.rb")
      FileUtils.mkdir_p(File.dirname(deep))
      File.write(deep, "x = 1\ny = #{'[' * 300}1#{']' * 300}\n")
      text = described_class.call(files: [ "tmp/deep_nesting_test.rb" ]).content.first[:text]

      expect(text).not_to include("end-of-input")
      expect(text).to include("tmp/deep_nesting_test.rb - skipped (it nests deeper than 250 brackets on line 2, " \
                              "so its syntax was not checked past that line)")
    ensure
      FileUtils.rm_f(deep)
    end

    # Keyword arguments in index assignment became a syntax error in Ruby 3.4.
    context "with Ruby the app's own version accepts and the newest rejects" do
      let(:grid) { File.join(Rails.root, "tmp", "grid_index_kwargs.rb") }

      before do
        FileUtils.mkdir_p(File.dirname(grid))
        File.write(grid, "class Grid\n  def put(cells, v)\n    cells[0, strict: true] = v\n  end\nend\n")
      end

      after { FileUtils.rm_f(grid) }

      def validate_as(ruby, static:, interpreter: ruby, engine: nil)
        allow(RailsAiContext).to receive(:static_tier?).and_return(static)
        allow(described_class).to receive(:rails_app).and_return(Rails.application)
        stub_const("RUBY_VERSION", interpreter) if interpreter
        lock = instance_double(RailsAiContext::GemLock::Spec, ruby_version: ruby, ruby_engine: engine)
        allow(RailsAiContext::GemLock).to receive(:for).and_call_original
        allow(RailsAiContext::GemLock).to receive(:for).with(Rails.root.to_s).and_return(lock)
        described_class.call(files: [ "tmp/grid_index_kwargs.rb" ]).content.first[:text]
      end

      it "passes it statically for an app that declares Ruby 3.1 or 3.3" do
        expect(validate_as("3.1.6", static: true)).to include("1/1 files passed")
        expect(validate_as("3.3.9", static: true)).to include("1/1 files passed")
      end

      it "parses statically with the running Ruby's grammar when the app declares none, as booted does" do
        expect(validate_as(nil, static: true, interpreter: "3.3.9")).to include("1/1 files passed")
        expect(validate_as(nil, static: false, interpreter: "3.3.9")).to include("1/1 files passed")
      end

      it "says which grammar it used when the app declares another engine and no Ruby version" do
        text = validate_as(nil, static: true, interpreter: "3.4.9", engine: "JRuby 9.4.5.0")
        expect(text).to include("checked with Ruby 3.4.9's grammar; the app declares JRuby 9.4.5.0 and no Ruby version")
        expect(validate_as("3.4.9", static: true)).not_to include("grammar")
      end

      it "passes it booted on Ruby 3.3, and fails it for an app on Ruby 3.4" do
        expect(validate_as("3.3.9", static: false)).to include("1/1 files passed")
        expect(validate_as("3.4.9", static: true)).to include("0/1 files passed")
      end
    end

    # Five SQL-injection warnings for listing.rb printed under public.rb's
    # heading, at the indent that says "this file", because they were appended
    # after the loop.
    context "with Brakeman findings for one of several files" do
      before do
        allow(RailsAiContext::Tools::ValidateSemantics).to receive(:check_brakeman_security)
          .and_return("app/models/post.rb" => [ "[Medium] SQL Injection - app/models/post.rb:12: Post.where(params)" ])
      end

      it "prints the finding under the file it belongs to" do
        text = described_class.call(files: [ "app/models/post.rb", "app/models/comment.rb" ], level: "rails")
                              .content.first[:text]
        lines = text.split("\n")
        post_at = lines.index { |l| l.include?("app/models/post.rb - syntax OK") }
        comment_at = lines.index { |l| l.include?("app/models/comment.rb - syntax OK") }

        expect(lines[(post_at + 1)...comment_at].grep(/SQL Injection/).size).to eq(1)
      end

      it "leaves nothing under a file with no finding of its own" do
        text = described_class.call(files: [ "app/models/comment.rb", "app/models/post.rb" ], level: "rails")
                              .content.first[:text]
        lines = text.split("\n")
        comment_at = lines.index { |l| l.include?("app/models/comment.rb - syntax OK") }
        post_at = lines.index { |l| l.include?("app/models/post.rb - syntax OK") }

        expect(lines[(comment_at + 1)...post_at].grep(/SQL Injection/)).to eq([])
      end

      # A file the loop never reaches still has a finding to report, and the
      # message names the file, so it goes out unindented rather than silently.
      it "reports a finding for a file the loop skipped, naming the file" do
        allow(RailsAiContext::Tools::ValidateSemantics).to receive(:check_brakeman_security)
          .and_return("config/database.yml" => [ "[High] SQL Injection - config/database.yml:3: something" ])

        text = described_class.call(files: [ "config/database.yml" ], level: "rails").content.first[:text]

        expect(text).to include("\u26A0 [High] SQL Injection - config/database.yml:3")
        expect(text).not_to include("  \u26A0 [High]")
      end
    end

    it "returns error for non-existent files" do
      result = described_class.call(files: [ "nonexistent/file.rb" ])
      text = result.content.first[:text]
      expect(text).to include("file not found")
    end

    it "rejects path traversal attempts" do
      result = described_class.call(files: [ "../../etc/passwd" ])
      expect(result.error?).to be(true)
      expect(result.content.first[:text]).to include("\u2717 ../../etc/passwd - Path not allowed (it contains '..'")
    end

    # The refusal is about how the path is written: this one lands inside the
    # root, and "outside Rails root" sent the caller after the wrong mistake.
    it "says a path with '..' is refused for the '..', not for where it leads" do
      text = described_class.call(files: [ "app/models/../models/post.rb" ]).content.first[:text]

      expect(text).to include("app/models/../models/post.rb - Path not allowed (it contains '..'")
      expect(text).not_to include("outside Rails root")
    end

    it "says an absolute path is refused as absolute" do
      text = described_class.call(files: [ Rails.root.join("app/models/post.rb").to_s ]).content.first[:text]

      expect(text).to include("Path not allowed (an absolute path")
    end

    # A directory matched itself in the suggestion search and was offered back.
    it "says a directory is a directory, and offers no directory as the file meant" do
      text = described_class.call(files: [ "app/models", "lib/models" ]).content.first[:text]

      expect(text).to include("app/models - a directory, not a file")
      expect(text).to include("lib/models - file not found.")
      expect(text).not_to include("Did you mean")
    end

    it "still suggests the file a bare name was likely meant as" do
      text = described_class.call(files: [ "post.rb" ]).content.first[:text]

      expect(text).to include("post.rb - file not found. Did you mean 'app/models/post.rb'?")
    end

    it "enforces MAX_FILES limit" do
      files = 55.times.map { |i| "app/models/fake#{i}.rb" }
      result = described_class.call(files: files)
      text = result.content.first[:text]
      expect(text).to include("Too many files")
    end

    it "skips unsupported file types" do
      # package.json is neither sensitive nor a validatable language - it
      # should be skipped, not denied. (Previously this test used
      # config/database.yml which is now blocked by the v5.8.1 expanded
      # sensitive_patterns list.)
      result = described_class.call(files: [ "package.json" ])
      text = result.content.first[:text]
      expect(text).to include("skipped")
    end

    it "denies access to sensitive files (v5.8.1)" do
      # config/database.yml, .env, config/master.key - all blocked by the
      # v5.8.1 sensitive_patterns expansion. validate.rb previously had no
      # sensitive_file? check at all, so these would be read + probed via
      # error messages.
      result = described_class.call(files: [ "config/database.yml" ])
      text = result.content.first[:text]
      expect(text).to include("\u2717 config/database.yml - Path not allowed (sensitive file)")
    end

    it "returns empty message for no files" do
      result = described_class.call(files: [])
      text = result.content.first[:text]
      expect(text).to include("No files provided")
    end

    it "validates multiple files at once" do
      result = described_class.call(files: [ "app/models/post.rb", "app/models/user.rb" ])
      text = result.content.first[:text]
      expect(text).to include("2/2 files passed")
    end
  end

  describe "strong params vs schema check" do
    let(:controllers_dir) { File.join(Rails.root, "app", "controllers") }

    after do
      path = File.join(controllers_dir, "posts_bad_params_controller.rb")
      File.delete(path) if File.exist?(path)
    end

    it "flags permitted params that are not columns in the table" do
      File.write(File.join(controllers_dir, "posts_bad_params_controller.rb"), <<~RUBY)
        class PostsBadParamsController < ApplicationController
          def create
            @post = Post.new(post_params)
          end

          private

          def post_params
            params.require(:post).permit(:title, :nonexistent_field, :totally_fake)
          end
        end
      RUBY

      result = described_class.call(
        files: [ "app/controllers/posts_bad_params_controller.rb" ],
        level: "rails"
      )
      text = result.content.first[:text]
      expect(text).to include("permits :nonexistent_field")
      expect(text).to include("permits :totally_fake")
      expect(text).not_to include("permits :title") # title is a valid column
    end
  end

  describe "route helper validation" do
    let(:tmp_dir) { File.join(Rails.root, "tmp") }
    let(:file_path) { File.join(tmp_dir, "local_route_helper_test.rb") }

    before { FileUtils.mkdir_p(tmp_dir) }

    after do
      File.delete(file_path) if File.exist?(file_path)
    end

    it "does not report locally defined _url methods as missing route helpers" do
      File.write(file_path, <<~RUBY)
        class LocalRouteHelperTest
          def call
            provider_metadata_url
          end

          private

          def provider_metadata_url
            "https://example.test/.well-known/openid-configuration"
          end
        end
      RUBY

      result = described_class.call(files: [ "tmp/local_route_helper_test.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).not_to include("provider_metadata_url - route helper not found")
      expect(text).to include("1/1 files passed")
    end

    # An attribute reader has no `def` to find, so a column named like a
    # helper read as a broken route until the column list was consulted.
    it "does not report a model's own *_url column as a missing route helper" do
      result = described_class.call(files: [ "app/models/post.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).not_to include("canonical_url - route helper not found")
      expect(text).to include("1/1 files passed")
    end

    it "still reports route-like calls when the local method is defined in another class" do
      File.write(file_path, <<~RUBY)
        class LocalRouteDefinition
          def provider_metadata_url
            "https://example.test/.well-known/openid-configuration"
          end
        end

        class OtherRouteCaller
          def call
            provider_metadata_url
          end
        end
      RUBY

      result = described_class.call(files: [ "tmp/local_route_helper_test.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).to include("provider_metadata_url - route helper not found")
    end

    it "does not report private inline _url method definitions in regex fallback mode" do
      allow(RailsAiContext::Tools::ValidateSemantics).to receive(:parse_and_visit).and_return(nil)

      File.write(file_path, <<~RUBY)
        class LocalRouteHelperTest
          def call
            provider_metadata_url
          end

          private def provider_metadata_url
            "https://example.test/.well-known/openid-configuration"
          end
        end
      RUBY

      result = described_class.call(files: [ "tmp/local_route_helper_test.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).not_to include("provider_metadata_url - route helper not found")
      expect(text).to include("1/1 files passed")
    end
  end

  # Rails compiles a template with Erubi's trim mode, where `<%-` and `-%>`
  # are tags. Read as plain ERB they were Ruby's unary minus, every template
  # written with them failed, and the installed pre-commit hook blocked it.
  describe "ERB" do
    let(:dir) { File.join(Rails.root, "tmp", "erb_check") }

    before { FileUtils.mkdir_p(dir) }
    after { FileUtils.rm_rf(dir) }

    def validate_erb(name, content)
      File.write(File.join(dir, name), content)
      described_class.call(files: [ "tmp/erb_check/#{name}" ]).content.first[:text]
    end

    it "passes a template written with trim tags" do
      text = validate_erb("list.html.erb", <<~ERB)
        <ul>
        <%- @products.each do |product| -%>
          <li><%= product.name -%></li>
        <%- end -%>
        </ul>
        <%# a comment -%>
        <%= render "products/product", product: @product -%>
      ERB

      expect(text).to include("1/1 files passed")
    end

    it "still fails an if left open and an end with nothing to close, in trim tags" do
      open_if = validate_erb("open_if.html.erb", "<div>\n<%- if @product -%>\n  <%= @product.name -%>\n</div>\n")
      extra_end = validate_erb("extra_end.html.erb", "<div>\n  <%= @product.name -%>\n<%- end -%>\n</div>\n")

      expect(open_if).to include("0/1 files passed")
      expect(extra_end).to include("0/1 files passed")
    end

    it "says a tag nests deeper than it reads, on the template line it is on" do
      text = validate_erb("deep.html.erb", "<h1>T</h1>\n<p>a</p>\n<%= #{'[' * 300}1#{']' * 300} %>\n")

      expect(text).to include("deep.html.erb - skipped (it nests deeper than 250 brackets on line 3,")
    end

    # ERB's source opens with a `#coding:` line the count left out, so an
    # error was reported a line below where it is.
    it "names the template line an error is on" do
      text = validate_erb("paren.html.erb", "<h1>T</h1>\n<p>a</p>\n<p>b</p>\n<%= link_to \"x\", ) %>\n<p>c</p>\n")

      expect(text).to include("paren.html.erb - line 4: unexpected ')'")
      expect(text).not_to include("line 5")
    end

    it "counts the line a frozen_string_literal comment adds to ERB's source" do
      text = validate_erb("magic.html.erb", "<%# frozen_string_literal: true %>\n<p>a</p>\n<p>b</p>\n<%= link_to \"x\", ) %>\n")

      expect(text).to include("magic.html.erb - line 4: unexpected ')'")
    end

    # Prism pairs an unmatched keyword with the wrapper's own `end` and blamed
    # that, a line past the template's last.
    it "names the line of an if left open and of an end with nothing to close" do
      open_if = validate_erb("open_if.html.erb", "<div>\n<%- if @product -%>\n  <%= @product.name -%>\n</div>\n")
      extra_end = validate_erb("extra_end.html.erb", "<div>\n  <%= @product.name -%>\n<%- end -%>\n</div>\n")

      # Prism 1.4 places an `if` left open at the brace that closes the block,
      # past the template, so there the template ends with it open.
      on_its_line = Prism.parse("proc {\nif x\n}\n").errors
                         .find { |e| e.message.include?("conditional clause") }&.location&.start_line == 2
      opened = on_its_line ? "line 2" : "end of template"
      expect(open_if).to include("open_if.html.erb - #{opened}: expected an `end` to close the conditional clause")
      expect(open_if).not_to include("`def`")
      expect(extra_end).to include("extra_end.html.erb - line 3: unexpected 'end'")
      expect(open_if + extra_end).not_to match(/line [5-9]/)
    end

    it "says a bracket left open is open at the end of the template" do
      text = validate_erb("open_paren.html.erb", "<p>a</p>\n<%\n  total = (\n%>\n<p>b</p>\n")

      expect(text).to include("open_paren.html.erb - end of template: expected a matching `)`")
    end
  end

  # Every Stimulus controller is an ES module in a package that declares no
  # type, and `node -c` passed each one of them however broken it was.
  describe "JavaScript" do
    let(:dir) { File.join(Rails.root, "tmp", "js_check") }

    before { FileUtils.mkdir_p(dir) }
    after { FileUtils.rm_rf(dir) }

    def validate_js(name, content)
      File.write(File.join(dir, name), content)
      described_class.call(files: [ "tmp/js_check/#{name}" ]).content.first[:text]
    end

    context "with node installed" do
      before { skip "node is not installed or cannot start" unless system("node", "--version", out: File::NULL, err: File::NULL) }

      it "reports a broken ES module at its own line" do
        text = validate_js("broken_controller.js", <<~JS)
          import { Controller } from "@hotwired/stimulus"

          export default class extends Controller {
            connect() {
              console.log("hi"
            }
          }
        JS

        expect(text).to include("broken_controller.js:5:16: SyntaxError: missing ) after argument list")
        expect(text).to include("0/1 files passed")
      end

      it "passes a valid ES module, a valid CommonJS file and a sloppy-mode script" do
        expect(validate_js("hello_controller.js", "import { Controller } from \"@hotwired/stimulus\"\nexport default class extends Controller {}\n"))
          .to include("1/1 files passed")
        expect(validate_js("config.js", "module.exports = { sep: require(\"path\").sep }\n")).to include("1/1 files passed")
        expect(validate_js("legacy.js", "with (Math) { console.log(PI) }\n")).to include("1/1 files passed")
      end

      it "reports a broken CommonJS file with node's message" do
        text = validate_js("legacy.js", "function a() {\n  console.log(\"hi\"\n}\n")

        expect(text).to include("legacy.js:2:14: SyntaxError: missing ) after argument list")
      end

      it "checks an .mjs file as the module its extension makes it" do
        expect(validate_js("tool.mjs", "export const x = {\n  a: 1\n  b: 2\n}\n")).to include("tool.mjs:3:2: SyntaxError: Unexpected identifier 'b'")
      end

      it "skips JSX, which node does not parse, rather than failing it" do
        text = validate_js("app.js", "import React from \"react\"\nexport default () => <div>hi</div>\n")

        expect(text).to include("skipped (line 2 is JSX, which node does not parse)")
        expect(text).to include("0/0 files passed")
      end

      # The pre-commit hook runs this, and stopped every commit of a MobX store
      # its bundler compiles: "Invalid or unexpected token".
      it "skips a decorator wherever one may start, and fails an @ that starts none" do
        store = validate_js("store.js", <<~JS)
          import { observable, action } from "mobx"

          class Store {
            @observable count = 0

            @action.bound
            inc() { this.count++ }
          }
          export default Store
        JS
        expect(store).to include("skipped (line 4 is a decorator, which node does not parse)", "0/0 files passed")
        expect(validate_js("tag.js", "@customElement(\"x-tag\")\nexport class Tag extends HTMLElement {}\n"))
          .to include("skipped (line 1 is a decorator, which node does not parse)")
        expect(validate_js("panel.js", "export @controller class Panel {}\n")).to include("skipped (line 1 is a decorator")

        expect(validate_js("mail.js", "const to = support@example.com\n"))
          .to include("mail.js:1:18: SyntaxError: Invalid or unexpected token", "0/1 files passed")
        expect(validate_js("member.js", "const name = user.@name\n")).to include("member.js:1:18: SyntaxError")
      end

      # A Flow file is compiled by Babel or flow-remove-types; node's error
      # may be Flow's syntax or the file's own, so it is named, not failed.
      it "skips a file that declares Flow, naming where node stopped" do
        text = validate_js("typed.js", <<~JS)
          /* @flow strict */

          export function add(a: number, b: number): number {
            return a + b
          }
        JS

        expect(text).to include("skipped (it is Flow (@flow), which node does not parse; node stops at " \
                                "typed.js:3:21: SyntaxError: Unexpected token ':')")
        expect(text).to include("0/0 files passed")
      end

      context "in an app that compiles its JavaScript with Babel" do
        let(:annotated) { "export function add(a: number, b: number): number {\n  return a + b\n}\n" }

        it "skips what node cannot parse, naming the config and where node stopped" do
          File.write(File.join(dir, "babel.config.json"), %({ "presets": ["@babel/preset-typescript"] }\n))

          expect(validate_js("add.js", annotated))
            .to include("skipped (Babel compiles it (tmp/js_check/babel.config.json), taking syntax node does not parse; " \
                        "node stops at add.js:1:21: SyntaxError: Unexpected token ':')")
        end

        it "finds a .babelrc or a package.json babel key in a directory above the file" do
          FileUtils.mkdir_p(File.join(dir, "nested"))
          File.write(File.join(dir, ".babelrc"), "{}\n")
          File.write(File.join(dir, "nested/add.js"), annotated)
          expect(described_class.call(files: [ "tmp/js_check/nested/add.js" ]).content.first[:text])
            .to include("skipped (Babel compiles it (tmp/js_check/.babelrc)")

          File.delete(File.join(dir, ".babelrc"))
          File.write(File.join(dir, "package.json"), %({ "babel": { "presets": ["@babel/preset-flow"] } }\n))
          expect(described_class.call(files: [ "tmp/js_check/nested/add.js" ]).content.first[:text])
            .to include('skipped (Babel compiles it ("babel" in tmp/js_check/package.json), taking syntax node does not parse')
        end
      end

      # Nothing compiles these, so node's verdict is the commit's: TypeScript
      # and esbuild refuse annotations in a .js file too.
      it "still fails a real error, and TypeScript's annotations, in a .js file nothing compiles" do
        expect(validate_js("add.js", "export function add(a: number) {\n  return a\n}\n"))
          .to include("add.js:1:21: SyntaxError: Unexpected token ':'", "0/1 files passed")
        expect(validate_js("flowless.js", "// a note about @flowers\nexport function add(a: number) {}\n"))
          .to include("flowless.js:2:21: SyntaxError: Unexpected token ':'")
      end
    end

    context "without node" do
      around do |example|
        previous = described_class.instance_variable_get(:@node_state)
        described_class.instance_variable_set(:@node_state, :missing)
        example.run
      ensure
        described_class.instance_variable_set(:@node_state, previous)
      end

      it "skips a file whose brackets balance instead of calling it valid" do
        text = validate_js("hello_controller.js", "export const x = {\n  a: 1\n  b: 2\n}\n")

        expect(text).to include("skipped (node is not installed, so only bracket balance was checked)")
        expect(text).not_to include("syntax OK")
      end

      it "still fails an unmatched bracket, saying how little was checked" do
        text = validate_js("broken.js", "function a() {\n")

        expect(text).to include("unmatched '{' (node is not installed; this is a bracket check only)")
      end
    end
    context "with a node on PATH that cannot start" do
      around do |example|
        skip "a shell script is no executable on Windows" if Gem.win_platform?

        previous = described_class.instance_variable_get(:@node_state)
        path = ENV.fetch("PATH")
        Dir.mktmpdir do |bin|
          File.write(File.join(bin, "node"), "#!/bin/sh\necho 'Library not loaded: libsimdjson' >&2\nexit 134\n")
          File.chmod(0o755, File.join(bin, "node"))
          described_class.instance_variable_set(:@node_state, nil)
          ENV["PATH"] = "#{bin}#{File::PATH_SEPARATOR}#{path}"
          example.run
        end
      ensure
        ENV["PATH"] = path if path
        described_class.instance_variable_set(:@node_state, previous)
      end

      it "skips each file with one line on why, and no loader error" do
        text = validate_js("hello_controller.js", "export default class {}\n")

        expect(text).to include("- tmp/js_check/hello_controller.js - skipped (node is on PATH but `node --version` fails, " \
                                "so only bracket balance was checked)")
        expect(text).not_to include("Library not loaded")
        expect(validate_js("broken.js", "function a() {\n"))
          .to include("unmatched '{' (node is on PATH but `node --version` fails; this is a bracket check only)")
      end
    end
  end

  describe "JavaScript fallback validator" do
    let(:tmp_dir) { File.join(Rails.root, "tmp") }

    before { FileUtils.mkdir_p(tmp_dir) }

    def validate_js(content)
      path = File.join(tmp_dir, "js_fallback_test.js")
      File.write(path, content)
      described_class.send(:validate_javascript_fallback, Pathname.new(path))
    ensure
      File.delete(path) if File.exist?(path)
    end

    # ── Bracket matching ──────────────────────────────────────────

    it "passes valid JavaScript with matched brackets" do
      ok, = validate_js('function foo() { return [1, 2]; }')
      expect(ok).to be true
    end

    it "detects unmatched opening brace" do
      ok, msg = validate_js('function foo() {')
      expect(ok).to be false
      expect(msg).to include("unmatched")
    end

    it "detects unmatched closing brace" do
      ok, msg = validate_js('var x = 1; }')
      expect(ok).to be false
      expect(msg).to include("unmatched '}'")
    end

    it "detects mismatched bracket types" do
      ok, msg = validate_js('function foo() { return [1, 2); }')
      expect(ok).to be false
      expect(msg).to include("unmatched")
    end

    it "passes nested brackets" do
      ok, = validate_js('var x = { a: [1, (2 + 3)], b: { c: 4 } };')
      expect(ok).to be true
    end

    # ── String handling ───────────────────────────────────────────

    it "ignores brackets inside double-quoted strings" do
      ok, = validate_js('var x = "{ [ ( } ] )";')
      expect(ok).to be true
    end

    it "ignores brackets inside single-quoted strings" do
      ok, = validate_js("var x = '{ [ ( } ] )';")
      expect(ok).to be true
    end

    it "ignores brackets inside template literals" do
      ok, = validate_js('var x = `{ [ ( } ] )`;')
      expect(ok).to be true
    end

    it "handles escaped quotes inside strings" do
      ok, = validate_js('var x = "hello \\"world\\"";')
      expect(ok).to be true
    end

    it "handles escaped backslash before closing quote (the \\\\\" bug)" do
      # In JavaScript: "hello\\" means string contains hello\ and the " closes it.
      # The \\ is an escaped backslash, NOT an escape for the closing quote.
      ok, = validate_js('var x = "hello\\\\"; var y = 1;')
      expect(ok).to be true
    end

    it "handles escaped backslash before closing quote with brackets after" do
      # This is the key regression test: "path\\" followed by { should not
      # treat the { as being inside the string
      ok, = validate_js('var x = "path\\\\"; if (true) { console.log(x); }')
      expect(ok).to be true
    end

    it "handles multiple escaped backslashes before closing quote" do
      # "\\\\" is four backslashes = two escaped backslashes, quote closes
      ok, = validate_js('var x = "test\\\\\\\\"; var y = [];')
      expect(ok).to be true
    end

    it "handles odd backslashes before quote (quote IS escaped)" do
      # "hello\\\"world" = escaped backslash + escaped quote + world + closing quote
      ok, = validate_js('var x = "hello\\\\\\"world";')
      expect(ok).to be true
    end

    it "does not false-positive when bracket char follows escaped-backslash string" do
      # This is the definitive regression test for the escaped backslash bug.
      # JS: var x = "test\\"; var y = ")";
      # "test\\" closes after the escaped backslash. ")" is a separate string.
      # Old code (prev_char check) keeps the first string open, then when it
      # hits the " before ), the string closes, exposing ) as a bare bracket
      # → false positive "unmatched ')'"
      ok, = validate_js('var x = "test\\\\"; var y = ")";')
      expect(ok).to be true
    end

    it "keeps a bracket after an escaped quote inside the string" do
      # JS: var x = "a\"{"; holds the string a"{ and is balanced. Read the
      # \" as a closing quote and the { lands outside the string, unmatched.
      ok, = validate_js('var x = "a\\"{"; var y = 1;')
      expect(ok).to be true
    end

    # ── Comment handling ──────────────────────────────────────────

    it "ignores brackets inside line comments" do
      ok, = validate_js("var x = 1; // { [ (\n")
      expect(ok).to be true
    end

    it "ignores brackets inside block comments" do
      ok, = validate_js("var x = 1; /* { [ ( */ var y = 2;")
      expect(ok).to be true
    end

    it "does not treat // inside a string as a comment" do
      ok, = validate_js('var x = "http://example.com"; var y = {};')
      expect(ok).to be true
    end

    it "does not treat /* inside a string as a block comment" do
      ok, = validate_js('var x = "/* not a comment */"; var y = {};')
      expect(ok).to be true
    end

    # ── Regex literals ────────────────────────────────────────────

    it "ignores a bracket or a quote inside a regex literal" do
      ok, = validate_js("const r = /\\(/;\nconst q = s => s.replace(/'/g, \"\");\nif (/[/)]/.test(x)) { return /}/ }\n")
      expect(ok).to be true
    end

    it "still reads a slash after a value as division" do
      ok, msg = validate_js("var x = (a) / 2 + b / (c;\n")
      expect(ok).to be false
      expect(msg).to include("unmatched '('")
    end

    it "reads a slash after a postfix ++ or -- as division" do
      ok, = validate_js("foo(i++ / 2);\nbar(j-- / 2);\n")
      expect(ok).to be true
    end

    it "opens a regex after a multiplying *" do
      ok, = validate_js("const n = count * /\\(/.source.length;\n")
      expect(ok).to be true
    end

    it "keeps a regex that starts with >" do
      ok, = validate_js("const parts = s.split(/>/); const t = s.replace(/>)/g, \"\");\n")
      expect(ok).to be true
    end

    it "rereads a slash as division when no regex closes on its line" do
      ok, = validate_js("const v = [{ a: 1 } / (2 + (3))].length;\nfoo(/x/, (d));\n")
      expect(ok).to be true
    end

    it "ends a regex at a line break after a backslash, so 4,000 lines of `=/[\\` read in a fraction of a second", :cpu_timed do
      result = nil
      expect(cpu_seconds { result = validate_js("=/[\\\n" * 4_000) }).to be < 1
      expect(result.first(2)).to eq([ false, "unmatched '['" ])
    end

    it "still finds an unmatched bracket on a line a misread slash opens" do
      ok, msg = validate_js("const half = { a: 1 } / (2;\n")
      expect(ok).to be false
      expect(msg).to include("unmatched '('")
    end

    it "reads the slashes of JSX tags as tags" do
      ok, = validate_js(<<~JS)
        export default function List({ items }) {
          return (
            <ul>
              {items.map((i) => <Item key={i} />)}<Footer />
              {items.map((i) => (<li key={i}>{i}</li>))}<li>end</li>
              {items.map((i) => <td>{i}/{items.length}</td>)}
            </ul>
          );
        }
      JS
      expect(ok).to be true
    end

    # ── Empty / whitespace ────────────────────────────────────────

    it "passes an empty file" do
      ok, = validate_js("")
      expect(ok).to be true
    end

    it "passes a file with only comments" do
      ok, = validate_js("// just a comment\n/* block */\n")
      expect(ok).to be true
    end
  end
  # A model file that maps to no model must not collect the whole app's missing indexes.
  describe "missing foreign-key indexes" do
    before do
      findings = [ { table: "orders", column: "customer_id", suggestion: "add_index :orders, :customer_id" } ]
      allow(RailsAiContext::Payload).to receive(:section).and_wrap_original do |original, context, name|
        name == :performance ? { missing_fk_indexes: findings } : original.call(context, name)
      end
    end

    it "does not report another table's missing index against an unmapped model file" do
      result = described_class.call(files: [ "app/models/application_record.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).not_to include("customer_id")
    end
  end

  # CHECK 8, which reports the validated model's own table. It is what carries
  # missing-FK reporting now, and it passed before the CHECK 14 deletion too.
  describe "a mapped model's own missing foreign-key index" do
    it "reports the belongs_to column its table has no index on" do
      result = described_class.call(files: [ "app/models/post.rb" ], level: "rails")
      text = result.content.first[:text]

      expect(text).to include("user_id in posts - foreign key without index (slow queries)")
    end

    it "reports it for the file written from the current folder, however many times" do
      [ "./app/models/post.rb", "././app/models/post.rb" ].each do |file|
        text = described_class.call(files: [ file ], level: "rails").content.first[:text]

        expect(text).to include("user_id in posts - foreign key without index (slow queries)"), file
      end
    end
  end
  # A link that resolves nowhere was offered back as the file to try.
  describe "a file that is a link to nothing" do
    it "is not found, and suggests only a file the tool can read" do
      previous_root = RailsAiContext.configuration.app_root
      allow(RailsAiContext).to receive(:tier).and_return(:static)

      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "archive"))
        File.symlink("missing.rb", File.join(dir, "app", "models", "ghost.rb"))
        RailsAiContext.configuration.app_root = dir

        text = described_class.call(files: [ "app/models/ghost.rb" ]).content.first[:text]
        expect(text).to include("\u2717 app/models/ghost.rb - file not found.\n")

        File.write(File.join(dir, "app", "models", "archive", "ghost.rb"), "class Archive::Ghost; end\n")
        text = described_class.call(files: [ "app/models/ghost.rb" ]).content.first[:text]
        expect(text).to include("file not found. Did you mean 'app/models/archive/ghost.rb'?")
      end
    ensure
      RailsAiContext.configuration.app_root = previous_root
    end
  end

  # An app can declare 40-odd associations inside one `with_options
  # dependent: :destroy` block, and every one of them was reported.
  describe "has_many inside a with_options block" do
    it "warns only about the association the block does not cover" do
      previous_root = RailsAiContext.configuration.app_root
      allow(RailsAiContext).to receive(:tier).and_return(:static)

      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "account.rb"), <<~RUBY)
          class Account < ApplicationRecord
            with_options dependent: :destroy do
              has_many :statuses
              has_many :favourites
            end

            has_many :mentions
          end
        RUBY
        RailsAiContext.configuration.app_root = dir

        text = described_class.call(files: [ "app/models/account.rb" ], level: "rails").content.first[:text]

        expect(text).to include("has_many :mentions - missing :dependent option")
        expect(text).not_to include("has_many :statuses - missing :dependent option")
        expect(text).not_to include("has_many :favourites - missing :dependent option")
      end
    ensure
      RailsAiContext.configuration.app_root = previous_root
    end
  end

  describe "a model class in app/models/concerns" do
    it "gets the model checks" do
      previous_root = RailsAiContext.configuration.app_root
      allow(RailsAiContext).to receive(:tier).and_return(:static)

      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models", "concerns"))
        File.write(File.join(dir, "app", "models", "concerns", "edition_link.rb"), "class EditionLink < ApplicationRecord\n  has_many :invites\nend\n")
        RailsAiContext.configuration.app_root = dir

        text = described_class.call(files: [ "app/models/concerns/edition_link.rb" ], level: "rails").content.first[:text]

        expect(text).to include("has_many :invites - missing :dependent option")
      end
    ensure
      RailsAiContext.configuration.app_root = previous_root
    end
  end

  describe "has_many inside a block the model may not run" do
    it "leaves the association out of the :dependent check" do
      previous_root = RailsAiContext.configuration.app_root
      allow(RailsAiContext).to receive(:tier).and_return(:static)

      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "group.rb"), <<~RUBY)
          class Group < ApplicationRecord
            has_details_table do
              has_many :members
            end

            has_many :invites
          end
        RUBY
        RailsAiContext.configuration.app_root = dir

        text = described_class.call(files: [ "app/models/group.rb" ], level: "rails").content.first[:text]

        expect(text).to include("has_many :invites - missing :dependent option")
        expect(text).not_to include("has_many :members - missing :dependent option")
      end
    ensure
      RailsAiContext.configuration.app_root = previous_root
    end
  end

  # paper_trail adds `has_many :versions` through `has_paper_trail`; reflection
  # lists it, and the fix the warning asked for belongs in no line the app wrote.
  describe "a has_many a gem adds to the model" do
    it "judges only the associations the model's source declares" do
      previous_root = RailsAiContext.configuration.app_root
      allow(RailsAiContext).to receive(:tier).and_return(:static)

      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app", "models"))
        File.write(File.join(dir, "app", "models", "document.rb"), <<~RUBY)
          class Document < ApplicationRecord
            has_paper_trail
            has_many :pages
          end
        RUBY
        RailsAiContext.configuration.app_root = dir
        allow(RailsAiContext::Tools::ValidateSemantics).to receive(:cached_context).and_return(
          models: {
            "Document" => {
              table_name: "documents", file: "app/models/document.rb",
              associations: [ { type: "has_many", name: "versions" }, { type: "has_many", name: "pages" } ]
            }
          }
        )

        text = described_class.call(files: [ "app/models/document.rb" ], level: "rails").content.first[:text]

        expect(text).to include("has_many :pages - missing :dependent option")
        expect(text).not_to include("has_many :versions")
      end
    ensure
      RailsAiContext.configuration.app_root = previous_root
    end
  end
end
