# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::SafePath do
  around do |example|
    Dir.mktmpdir("safe-path") do |dir|
      @root = File.realpath(dir)
      FileUtils.mkdir_p(File.join(@root, "app/views/posts"))
      FileUtils.mkdir_p(File.join(@root, "app/views_backup"))
      FileUtils.mkdir_p(File.join(@root, "config"))
      File.write(File.join(@root, "app/views/posts/index.html.erb"), "<h1>Posts</h1>\n")
      File.write(File.join(@root, "app/views_backup/secret.html.erb"), "leak\n")
      File.write(File.join(@root, "config/master.key"), "0123456789abcdef\n")
      File.write(File.join(@root, "app/views/leak.key"), "0123456789abcdef\n")
      File.symlink(File.join(@root, "app/views_backup/secret.html.erb"), File.join(@root, "app/views/posts/escape.html.erb"))
      File.symlink(File.join(@root, "app/views/leak.key"), File.join(@root, "app/views/posts/benign.html.erb"))
      example.run
    end
  end

  let(:views) { File.join(@root, "app/views") }
  # The root of the filesystem `views` is on: `/`, or on Windows its drive's,
  # such as `D:/`.
  let(:filesystem_root) { File.expand_path("/", views) }

  def locate(path, **opts)
    described_class.locate(path, under: views, root: @root, **opts)
  end

  describe ".locate" do
    it "answers the realpath and the root-relative path for a file under the directory" do
      result = locate("posts/index.html.erb")

      expect(result.refusal).to be_nil
      expect(result.realpath).to eq(File.join(@root, "app/views/posts/index.html.erb"))
      expect(result.relative).to eq("app/views/posts/index.html.erb")
    end

    # The refusals below are ordered the way the checks run. A test per step
    # is what pins the order: swapping two of them leaves every happy path
    # green and reopens the oracle.
    it "refuses traversal on the caller string before any stat" do
      expect(locate("../config/master.key").refusal).to eq(:traversal)
      expect(locate("/etc/passwd").refusal).to eq(:traversal)
      expect(locate("posts/\0index").refusal).to eq(:traversal)
    end

    it "refuses a sensitive name on the caller string whether or not the file exists" do
      expect(locate("master.key").refusal).to eq(:sensitive)
      expect(locate("posts/.env").refusal).to eq(:sensitive)
      expect(locate("leak.key").refusal).to eq(:sensitive)
    end

    # `config/./database.yml` passed the name check and reached the stat, so
    # the answer was missing without the file and sensitive with it.
    it "refuses a sensitive name spelled with a `.` or doubled separator whether or not the file exists" do
      %w[config/./master.key config//master.key config/./credentials.yml.enc config//credentials.yml.enc ./.env].each do |path|
        expect(described_class.locate(path, under: @root).refusal).to eq(:sensitive), path
      end
    end

    it "answers missing for a file that is not there" do
      expect(locate("posts/nope.html.erb").refusal).to eq(:missing)
    end

    it "answers missing for a directory" do
      expect(locate("posts").refusal).to eq(:missing)
    end

    it "refuses a symlink that resolves outside the directory, including a sibling that shares the prefix" do
      expect(locate("posts/escape.html.erb").refusal).to eq(:outside)
    end

    it "refuses a symlink to a directory outside before deciding it is not a file" do
      Dir.mktmpdir do |outside|
        File.symlink(outside, File.join(@root, "app/views/posts/escape_dir"))

        expect(locate("posts/escape_dir").refusal).to eq(:outside)
      end
    end

    it "refuses a benign name whose realpath is a sensitive file" do
      expect(locate("posts/benign.html.erb").refusal).to eq(:sensitive)
    end

    it "refuses a file over the size cap and still names the file" do
      result = locate("posts/index.html.erb", max_size: 3)

      expect(result.refusal).to eq(:too_large)
      expect(result.realpath).to eq(File.join(@root, "app/views/posts/index.html.erb"))
    end

    it "treats the directory itself as contained" do
      expect(described_class.contained?(views, views)).to be true
      expect(described_class.contained?(File.join(@root, "app/views_backup"), views)).to be false
    end

    it "treats the filesystem root as containing every path under it" do
      expect(described_class.contained?(views, filesystem_root)).to be true
      expect(described_class.contained?(filesystem_root, filesystem_root)).to be true
    end

    it "names a file under a directory outside the root relative to the root, as an engine's view from its test/dummy" do
      dummy = File.join(@root, "test/dummy")
      FileUtils.mkdir_p(dummy)
      result = described_class.locate("posts/index.html.erb", under: views, root: dummy)

      expect(result.relative).to eq("../../app/views/posts/index.html.erb")
    end

    it "names a file relative to a filesystem-root root without a leading separator" do
      result = described_class.locate("posts/index.html.erb", under: views, root: filesystem_root)

      expect(result.relative).to eq(File.join(@root, "app/views/posts/index.html.erb").delete_prefix(filesystem_root))
    end
  end

  describe ".locate through a directory linked in from the app's repository" do
    around do |example|
      Dir.mktmpdir do |repo|
        @repo = File.realpath(repo)
        @app = File.join(@repo, "apps/web")
        FileUtils.mkdir_p([ File.join(@repo, ".git"), File.join(@app, "packs"), File.join(@repo, "packages/billing/app/models"),
                            File.join(@repo, "packages/billing/app/views/invoices"), File.join(@repo, "packages/billing/config") ])
        File.write(File.join(@repo, "packages/billing/app/models/invoice.rb"), "class Invoice; end\n")
        File.write(File.join(@repo, "packages/billing/app/views/invoices/_invoice.html.erb"), "<%= invoice.id %>\n")
        File.write(File.join(@repo, "packages/billing/config/database.yml"), "password: x\n")
        File.symlink("../../../packages/billing", File.join(@app, "packs/billing"))
        example.run
      end
    end

    it "reads a pack's file by the name the app gives it" do
      result = described_class.locate("packs/billing/app/models/invoice.rb", under: @app)

      expect(result.refusal).to be_nil
      expect(result.realpath).to eq(File.join(@repo, "packages/billing/app/models/invoice.rb"))
      expect(result.relative).to eq("packs/billing/app/models/invoice.rb")
    end

    it "names a file under the pack's own views root the way the app spells it" do
      result = described_class.locate("invoices/_invoice.html.erb", under: File.join(@app, "packs/billing/app/views"), root: @app)

      expect(result.relative).to eq("packs/billing/app/views/invoices/_invoice.html.erb")
    end

    it "refuses a file the pack holds under a sensitive name of its own" do
      expect(described_class.locate("packs/billing/config/database.yml", under: @app).refusal).to eq(:sensitive)
    end

    it "refuses the pack outside a repository, and when the caller asks for the root alone" do
      expect(described_class.locate("packs/billing/app/models/invoice.rb", under: @app, links: false).refusal).to eq(:outside)

      FileUtils.rm_rf(File.join(@repo, ".git"))
      expect(described_class.locate("packs/billing/app/models/invoice.rb", under: @app).refusal).to eq(:outside)
    end
  end

  describe ".locate with a listed path" do
    it "resolves a plain file and a linked one as realpath does, and refuses a link to a secret" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "real/config"))
        File.write(File.join(dir, "real/config/api.yml"), "openapi: 3.0.0\n")
        File.write(File.join(dir, "real/config/master.key"), "secret")
        File.symlink("real", File.join(dir, "app"))
        File.symlink("api.yml", File.join(dir, "real/config/linked.yml"))
        File.symlink("master.key", File.join(dir, "real/config/key.yml"))

        plain = described_class.locate("app/config/api.yml", under: dir, listed: true)
        linked = described_class.locate("app/config/linked.yml", under: dir, listed: true)
        expect(plain.realpath).to eq(File.realpath(File.join(dir, "real/config/api.yml")))
        expect(linked.realpath).to eq(plain.realpath)
        expect(described_class.locate("app/config/key.yml", under: dir, listed: true).refusal).to eq(:sensitive)
        expect(described_class.locate("app/config/none.yml", under: dir, listed: true).refusal).to eq(:missing)
      end
    end
  end

  describe ".read" do
    it "returns the content with the resolution for a readable file" do
      content, result = described_class.read("posts/index.html.erb", under: views, root: @root)

      expect(content).to eq("<h1>Posts</h1>\n")
      expect(result.refusal).to be_nil
    end

    it "reads a file over the configured cap when the caller raises the cap" do
      allow(RailsAiContext.configuration).to receive(:max_file_size).and_return(3)

      content, result = described_class.read("posts/index.html.erb", under: views, root: @root, max_size: 1_000)

      expect(result.refusal).to be_nil
      expect(content).to eq("<h1>Posts</h1>\n")
    end

    it "returns nil content with the refusal when the file is refused" do
      content, result = described_class.read("posts/benign.html.erb", under: views, root: @root)

      expect(content).to be_nil
      expect(result.refusal).to eq(:sensitive)
    end
  end

  # Windows names a place from outside the folder it is joined to with a
  # drive or a leading backslash; anywhere else those are file names.
  describe ".absolute?" do
    let(:windows) { !File::ALT_SEPARATOR.nil? }

    it "knows a path that names its place whatever folder it is joined to" do
      expect(described_class.absolute?("/etc/passwd")).to be(true)
      expect(described_class.absolute?("app/models/user.rb")).to be(false)
      expect(described_class.absolute?("")).to be(false)
      [ "C:/Windows/win.ini", "C:\\Windows\\win.ini", "\\\\server\\share\\x", "\\x", "C:x" ].each do |path|
        expect(described_class.absolute?(path)).to be(windows), path
      end
    end

    it "refuses one as a traversal, before any stat, and reads it as missing where Windows refuses the name" do
      expect(described_class.traversal?("/etc/passwd")).to be(true)
      expect(described_class.traversal?("C:/Windows/win.ini")).to be(windows)
      expect(locate("C:/Windows/win.ini").refusal).to eq(windows ? :traversal : :missing)
    end
  end

  describe ".sensitive?" do
    it "matches the configured patterns on the whole path and on the basename, case-insensitively" do
      expect(described_class.sensitive?("config/master.key")).to be true
      expect(described_class.sensitive?("CONFIG/MASTER.KEY")).to be true
      expect(described_class.sensitive?("app/models/user.rb")).to be false
    end

    shared_examples "blocks" do |path|
      it "blocks #{path}" do
        expect(described_class.sensitive?(path)).to be true
      end
    end

    shared_examples "allows" do |path|
      it "allows #{path}" do
        expect(described_class.sensitive?(path)).to be false
      end
    end

    describe "Rails secret files" do
      include_examples "blocks", ".env"
      include_examples "blocks", ".env.production"
      include_examples "blocks", ".env.local"
      include_examples "blocks", "config/master.key"
      include_examples "blocks", "config/credentials.yml.enc"
      include_examples "blocks", "config/credentials/production.yml.enc"
    end

    # Each of these is a secrets file by its own tool's convention, and each
    # is the file that tool tells you to gitignore.
    describe "secret files of the config gems" do
      include_examples "blocks", "config/application.yml"       # figaro
      include_examples "blocks", ".envrc"                       # direnv
      include_examples "blocks", "config/settings.local.yml"    # config gem
      include_examples "blocks", "config/settings/production.local.yml"
      include_examples "blocks", "config/secrets.yml.enc"       # Rails 5.1
      include_examples "blocks", "config/secrets.production.yml"
      include_examples "blocks", "certs/apns.p8"                # Apple auth key
      include_examples "blocks", "docker/secrets.env"           # compose env_file
      include_examples "allows", "features/support/env.rb"
      # The placeholder beside a secrets file exists to be read.
      include_examples "allows", "config/application.example.yml"
      include_examples "allows", ".env.example"
      include_examples "allows", ".env.sample"
      include_examples "allows", "docker/.env.template"
      include_examples "allows", ".env.production.dist"
      include_examples "blocks", ".env.example.local"
      # A path pattern means the whole directory, placeholders included.
      include_examples "blocks", ".ssh/id_rsa.template"
      include_examples "blocks", ".ssh/config.dist"
      # So does a name pattern that names a folder, at the root as below it.
      include_examples "blocks", ".env.d/production.example"
      include_examples "blocks", "x/.env.d/production.example"
    end

    # A `*` crosses `/` in a name pattern, so `secret*.*` reads `secrets/app.example` whole without naming its folder.
    describe "a name pattern whose star reaches into a file below a folder" do
      around do |example|
        patterns = RailsAiContext.configuration.sensitive_patterns
        RailsAiContext.configuration.sensitive_patterns = patterns + %w[secret*.*]
        example.run
      ensure
        RailsAiContext.configuration.sensitive_patterns = patterns
      end

      include_examples "allows", "secrets/app.example"
      include_examples "blocks", "secrets/app.rb"
      include_examples "blocks", "secrets.d/app.example"
    end

    # A caller names the path, so its length is theirs: a folder check that tried each folder of it took minutes.
    it "reads a long path in one pass per pattern", :cpu_timed do
      patterns = RailsAiContext.configuration.sensitive_patterns
      RailsAiContext.configuration.sensitive_patterns = patterns + %w[vault/**/*.yml /anchored/ deep/*/x.yml /vault **/docs/**/private]
      [ "config/credentials/#{'a/' * 32_000}b.yml.enc/x", "vault/#{'a/' * 32_000}b.yml/z", "anchored/#{'a/' * 32_000}z",
        "deep/#{'a/' * 32_000}x.yml/z", "#{'a/' * 32_000}id_rsa/z", "vault/#{'a/' * 500_000}z", "docs/#{'a/' * 500_000}private" ].each do |path|
        seconds = cpu_seconds { expect(described_class.sensitive?(path)).to be(true), path[0, 40] }
        expect(seconds).to be < 2
      end
    ensure
      RailsAiContext.configuration.sensitive_patterns = patterns
    end

    # An engine, a pack or a test/dummy app keeps its secrets under the same names.
    describe "secret files below the root" do
      include_examples "blocks", "engines/admin/config/application.yml"
      include_examples "blocks", "engines/admin/config/database.yml"
      include_examples "blocks", "test/dummy/config/database.yml"
      include_examples "blocks", "packs/billing/config/application.yml"
      include_examples "blocks", "vendor/engines/x/config/credentials/production.yml.enc"
      include_examples "blocks", "deploy/.ssh/config"
      include_examples "blocks", "id_rsa"
      include_examples "blocks", "id_ed25519"
      include_examples "allows", "engines/admin/.env.example"
      include_examples "allows", "engines/admin/config/routes.rb"
      include_examples "allows", "app/myconfig/database.yml"
    end

    # A user writes a pattern the way a .gitignore line reads: `/` anchors it at the root, a trailing `/`
    # names a folder, and `**/` stands for any number of folders, none included.
    describe "a pattern written as a .gitignore line" do
      around do |example|
        patterns = RailsAiContext.configuration.sensitive_patterns
        RailsAiContext.configuration.sensitive_patterns = patterns + %w[/config/private.yml ./config/local.yml secrets/ /root_only/ vault/**/*.yml
                                                                        named_dir /anchored_dir /*.pemx /.envx*]
        example.run
      ensure
        RailsAiContext.configuration.sensitive_patterns = patterns
      end

      include_examples "blocks", "config/private.yml"
      include_examples "allows", "engines/a/config/private.yml"
      include_examples "blocks", "config/local.yml"
      include_examples "blocks", "secrets/a.yml"
      include_examples "blocks", "engines/a/secrets/deep/b.yml"
      include_examples "blocks", "root_only/x.txt"
      include_examples "allows", "engines/a/root_only/x.txt"
      include_examples "blocks", "vault/x.yml"
      include_examples "blocks", "vault/a/b/x.yml"
      include_examples "blocks", "engines/a/vault/x.yml"
      include_examples "allows", "vault/x.rb"
      # A name with no slash names a folder too, and everything in it.
      include_examples "blocks", "named_dir/a.yml"
      include_examples "blocks", "x/named_dir/b/c.yml"
      include_examples "blocks", "named_dir/notes.example"
      include_examples "blocks", "anchored_dir/a/b.yml"
      include_examples "allows", "x/anchored_dir/b.yml"
      # Anchored, a `*` stays in its folder, and a placeholder is kept as the unanchored pattern keeps it.
      include_examples "blocks", "root.pemx"
      include_examples "allows", "keys/ok.pemx"
      include_examples "blocks", ".envx.local"
      include_examples "allows", ".envx.example"
    end

    describe "connection and credential files" do
      include_examples "blocks", "config/database.yml"
      include_examples "blocks", "config/secrets.yml"
      include_examples "blocks", "config/cable.yml"
      include_examples "blocks", "config/storage.yml"
      include_examples "blocks", "config/redis.yml"
      include_examples "blocks", ".pgpass"
      include_examples "blocks", ".netrc"
      include_examples "blocks", ".my.cnf"
      include_examples "blocks", ".aws/credentials"
      include_examples "blocks", ".aws/config"
      # Registry and gem server credentials: npm, yarn 1 and pnpm read .npmrc, Bundler .bundle/config.
      include_examples "blocks", ".npmrc"
      include_examples "blocks", "frontend/.npmrc"
      include_examples "blocks", ".yarnrc"
      include_examples "blocks", ".bundle/config"
    end

    describe "private keys and certificates" do
      include_examples "blocks", "certs/tls.pem"
      include_examples "blocks", "certs/private.key"
      include_examples "blocks", "certs/bundle.p12"
      include_examples "blocks", "certs/keystore.jks"
    end

    describe "common plaintext files" do
      include_examples "allows", "Gemfile"
      include_examples "allows", "Gemfile.lock"
      include_examples "allows", "README.md"
      include_examples "allows", "config/routes.rb"
      include_examples "allows", "config/application.rb"
      include_examples "allows", "app/models/user.rb"
      include_examples "allows", "app/controllers/users_controller.rb"
      include_examples "allows", "spec/models/user_spec.rb"
      include_examples "allows", ".rspec"
      include_examples "allows", ".rubocop.yml"
    end

    describe "case-insensitivity" do
      include_examples "blocks", ".ENV"
      include_examples "blocks", "Config/Master.Key"
    end

    describe "basename-only matching" do
      include_examples "blocks", "deep/nested/dir/.env"
      include_examples "blocks", "some/weird/place/id_rsa"
    end

    describe "with a custom sensitive_patterns list" do
      around do |example|
        original = RailsAiContext.configuration.sensitive_patterns.dup
        RailsAiContext.configuration.sensitive_patterns = %w[forbidden/*.txt]
        example.run
        RailsAiContext.configuration.sensitive_patterns = original
      end

      it "blocks files matching the custom pattern" do
        expect(described_class.sensitive?("forbidden/secret.txt")).to be true
      end

      it "blocks a placeholder a pattern names exactly or a path pattern covers, not one a basename glob matches" do
        RailsAiContext.configuration.sensitive_patterns = %w[.env.example .env.* forbidden/*]
        expect(described_class.sensitive?(".env.example")).to be true
        expect(described_class.sensitive?("forbidden/keys.sample")).to be true
        expect(described_class.sensitive?(".env.sample")).to be false
      end

      it "reads a brace in a pattern as a literal character, as the match does" do
        RailsAiContext.configuration.sensitive_patterns = %w[{app}.env.example]
        expect(described_class.sensitive?("{app}.env.example")).to be true
      end

      it "allows .env when only custom patterns are configured" do
        expect(described_class.sensitive?(".env")).to be false
      end
    end
  end

  describe ".git_root" do
    it "finds the nearest .git above a directory, a worktree's .git file included, and nil outside one" do
      Dir.mktmpdir do |dir|
        nested = File.join(dir, "repo", "test", "dummy")
        FileUtils.mkdir_p(nested)
        expect(described_class.git_root(nested)).to be_nil

        File.write(File.join(dir, "repo", ".git"), "gitdir: /elsewhere\n")
        expect(described_class.git_root(nested)).to eq(File.join(dir, "repo"))
      end
    end
  end

  describe ".inside?" do
    it "compares real paths, so a link into the folder and a path not there yet are inside it" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "app"))
        File.symlink(File.join(dir, "app"), File.join(dir, "link"))

        expect(described_class.inside?(File.join(dir, "link/rules/not/yet"), File.join(dir, "app"))).to be(true)
        expect(described_class.inside?(File.join(dir, "app"), File.join(dir, "app"))).to be(true)
        expect(described_class.inside?(File.join(dir, "apps"), File.join(dir, "app"))).to be(false)
        expect(described_class.inside?(dir, File.join(dir, "app"))).to be(false)
      end
    end
  end

  describe ".canonical" do
    it "spells a place one way whatever links lead to it, there yet or not" do
      Dir.mktmpdir do |dir|
        real = File.realpath(dir)
        FileUtils.mkdir_p(File.join(real, "target/app"))
        File.symlink(File.join(real, "target"), File.join(real, "link"))

        expect(described_class.canonical(File.join(dir, "link/app"))).to eq(File.join(real, "target/app"))
        expect(described_class.canonical(File.join(dir, "link/app/not/yet"))).to eq(File.join(real, "target/app/not/yet"))
        expect(described_class.canonical(File.join(dir, "link/../link/app"))).to eq(File.join(real, "target/app"))
      end
    end

    # Dir.children hands a Latin-1 name back as a broken UTF-8 string and
    # realpath answers it as bytes. Joining those raised, on every Ruby for a
    # UTF-8 name below, and on 3.1 for any path, whose delete_prefix left a
    # broken string whole.
    it "spells a place under a folder whose name is not UTF-8, there yet or not" do
      skip "Windows names files in UTF-16, so no name on disk is bytes that are not UTF-8" if Gem.win_platform?

      Dir.mktmpdir do |dir|
        latin = File.join(File.realpath(dir).b, "caf\xE9".b)
        begin
          Dir.mkdir(latin)
        rescue Errno::EILSEQ
          skip "this filesystem refuses a name that is not UTF-8 (APFS)"
        end
        broken = latin.dup.force_encoding(Encoding::UTF_8)

        expect(described_class.canonical(broken).b).to eq(latin)
        expect(described_class.canonical(File.join(broken, "app")).b).to eq(File.join(latin, "app"))
        expect(described_class.canonical(File.join(broken, "\u0448\u043e\u043f")).b).to eq(File.join(latin, "\u0448\u043e\u043f".b))
      end
    end
  end

  describe ".sensitive? inside a run" do
    it "asks the patterns once per path, and again once the list changes" do
      allow(RailsAiContext.configuration).to receive(:sensitive_patterns).and_return([ "vault/" ])
      asked = 0
      allow(described_class).to receive(:sensitive_path?).and_wrap_original { |original, path| (asked += 1) && original.call(path) }

      # The list changes inside the same run, so only the key can tell the old answer from the new one.
      answers, changed = RailsAiContext::RunCache.around do
        asked_first = 3.times.map { described_class.sensitive?("app/vault/a.rb") }
        allow(RailsAiContext.configuration).to receive(:sensitive_patterns).and_return([ "other/" ])
        [ asked_first, described_class.sensitive?("app/vault/a.rb") ]
      end

      expect([ answers, asked, changed ]).to eq([ [ true, true, true ], 2, false ])
    end
  end
end
