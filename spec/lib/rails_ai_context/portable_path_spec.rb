# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RailsAiContext::PortablePath do
  let(:gem_root) { File.join(Gem.path.first, "gems") }

  describe ".relativize" do
    it "makes an app path app-relative" do
      expect(described_class.relativize("/srv/blog/app/models", "/srv/blog")).to eq("app/models")
    end

    it "keeps the gem and version and drops the install prefix" do
      path = File.join(gem_root, "doorkeeper-5.9.5", "app", "controllers")

      expect(described_class.relativize(path, "/srv/blog")).to eq("doorkeeper-5.9.5/app/controllers")
    end

    it "leaves a path that belongs to neither alone" do
      expect(described_class.relativize("/opt/shared/lib", "/srv/blog")).to eq("/opt/shared/lib")
    end

    it "does not treat a sibling directory as the app root" do
      expect(described_class.relativize("/srv/blog-staging/app", "/srv/blog")).to eq("/srv/blog-staging/app")
    end

    it "makes a file's real path app-relative under a root reached through a link" do
      Dir.mktmpdir("portable-link") do |dir|
        real = File.join(File.realpath(dir), "blog")
        FileUtils.mkdir_p(File.join(real, "app"))
        File.symlink(real, File.join(dir, "linked"))

        expect(described_class.relativize(File.join(real, "app", "x.rb"), File.join(dir, "linked"))).to eq("app/x.rb")
      end
    end

    it "accepts a Pathname" do
      expect(described_class.relativize(Pathname.new("/srv/blog/lib"), Pathname.new("/srv/blog"))).to eq("lib")
    end
  end

  describe ".relativize_marked" do
    it "marks a gem path, which no app root resolves" do
      path = File.join(gem_root, "doorkeeper-5.9.5", "app", "models", "access_grant.rb")

      expect(described_class.relativize_marked(path, "/srv/blog"))
        .to eq("gem:doorkeeper-5.9.5/app/models/access_grant.rb")
    end

    it "leaves an app path unmarked" do
      expect(described_class.relativize_marked("/srv/blog/app/models/user.rb", "/srv/blog"))
        .to eq("app/models/user.rb")
    end

    it "leaves a path that belongs to neither unmarked" do
      expect(described_class.relativize_marked("/opt/shared/lib/thing.rb", "/srv/blog"))
        .to eq("/opt/shared/lib/thing.rb")
    end
  end

  # The marker existed with a writer and no reader, so every consumer joined a
  # gem-owned path to the app root and opened nothing.
  describe "a file of the gem the app sits inside" do
    it "is the app's own source, relative to the root whichever spelling either path uses" do
      Dir.mktmpdir do |dir|
        engine = File.join(File.realpath(dir), "engine")
        FileUtils.mkdir_p([ File.join(engine, "app/models"), File.join(engine, "test/dummy") ])
        File.write(File.join(engine, "app/models/widget.rb"), "")
        link = File.join(File.realpath(dir), "link")
        File.symlink(engine, link)
        spec = double("Gem::Specification", full_gem_path: link, full_name: "engine-0.1.0", default_gem?: false)
        allow(Gem).to receive(:loaded_specs).and_return("engine" => spec)
        root = File.join(link, "test/dummy")

        expect(described_class.relativize_marked(File.join(engine, "app/models/widget.rb"), root)).to eq("../../app/models/widget.rb")
        expect(described_class.relativize_marked(File.join(link, "app/models/widget.rb"), root)).to eq("../../app/models/widget.rb")
        expect(described_class.resolve("../../app/models/widget.rb", root)).to eq(File.join(root, "../../app/models/widget.rb"))
        expect(described_class.relativize("/opt/shared/lib", root)).to eq("/opt/shared/lib")
      end
    end

    it "follows a deploy link that moves to the next release in one long-running process" do
      Dir.mktmpdir do |dir|
        releases = %w[1 2].map { |release| File.join(File.realpath(dir), "releases", release) }
        releases.each { |release| FileUtils.mkdir_p([ File.join(release, "app/models"), File.join(release, "test/dummy") ]) }
        specs = releases.each_with_index.to_h { |release, i| [ "engine#{i}", double("Gem::Specification", full_gem_path: release, full_name: "engine-0.#{i}.0", default_gem?: false) ] }
        allow(Gem).to receive(:loaded_specs).and_return(specs)
        current = File.join(File.realpath(dir), "current")
        root = File.join(current, "test/dummy")

        answers = releases.map do |release|
          FileUtils.rm_f(current)
          File.symlink(release, current)
          [ described_class.relativize(File.join(release, "test/dummy/app/x.rb"), root), described_class.relativize(File.join(release, "app/models/w.rb"), root) ]
        end

        expect(answers).to eq([ [ "app/x.rb", "../../app/models/w.rb" ] ] * 2)
      end
    end
  end

  describe ".resolve" do
    it "sends a marked path back to the gem it names, not to the app root" do
      path = File.join(gem_root, "doorkeeper-5.9.5", "app", "models", "access_grant.rb")
      marked = described_class.relativize_marked(path, "/srv/blog")

      expect(described_class.resolve(marked, "/srv/blog")).to eq(path)
    end

    it "resolves an app path against the app root" do
      expect(described_class.resolve("app/models/user.rb", "/srv/blog"))
        .to eq("/srv/blog/app/models/user.rb")
    end

    it "leaves an absolute path alone" do
      expect(described_class.resolve("/opt/shared/lib/thing.rb", "/srv/blog"))
        .to eq("/opt/shared/lib/thing.rb")
    end

    it "answers nothing for nothing" do
      expect(described_class.resolve(nil, "/srv/blog")).to be_nil
      expect(described_class.resolve("", "/srv/blog")).to be_nil
    end
  end

  describe ".gem_checkouts" do
    # The gem under test is loaded from this checkout rather than unpacked
    # under a gem root, which is the shape a Gemfile `path:` entry produces.
    it "names a gem that lives outside every gem root" do
      own = described_class.gem_checkouts.find { |_dir, name| name.start_with?("rails-ai-context-") }
      skip "rails-ai-context is installed under a gem root here" unless own

      dir, name = own
      expect(dir).to end_with(File::SEPARATOR)
      expect(described_class.relativize(File.join(dir, "app/controllers"), "/srv/blog"))
        .to eq("#{name}/app/controllers")
    end

    # The list was kept from the first call, so one taken while a gem set
    # was stubbed, or before a gem was activated, outlived it and left this
    # checkout's own files spelled as absolute paths.
    it "follows the set of loaded gems rather than the one it first saw" do
      real = Gem.loaded_specs
      spec = double("Gem::Specification", full_gem_path: "/opt/engine", full_name: "engine-0.1.0", default_gem?: false)
      allow(Gem).to receive(:loaded_specs).and_return("engine" => spec)
      expect(described_class.gem_checkouts).to eq([ [ "/opt/engine/", "engine-0.1.0" ] ])

      allow(Gem).to receive(:loaded_specs).and_return(real)
      expect(described_class.gem_checkouts.map(&:last)).not_to include("engine-0.1.0")
    end

    it "lists no checkout that a gem root already covers" do
      dirs = described_class.gem_checkouts.map(&:first)

      expect(dirs.select { |dir| described_class.gem_roots.any? { |root| dir.start_with?(root) } }).to be_empty
    end
  end

  describe ".relativize_text" do
    it "strips the root where a path starts" do
      text = "cannot load /app/app/models/user.rb:3 (from '/app/lib/x.rb')"

      expect(described_class.relativize_text(text, "/app")).to eq("cannot load app/models/user.rb:3 (from 'lib/x.rb')")
    end

    it "leaves a root that appears inside a longer path alone" do
      engine = "/app/engines/billing/app/models/x.rb:3"
      gem = "/usr/local/bundle/gems/devise-4.9/app/models/devise.rb"

      expect(described_class.relativize_text(engine, "/app")).to eq("engines/billing/app/models/x.rb:3")
      expect(described_class.relativize_text(gem, "/app")).to eq(gem)
    end

    it "strips the resolved root before the root it resolves from" do
      allow(File).to receive(:realpath).and_call_original
      allow(File).to receive(:realpath).with("/tmp/rvw_app").and_return("/private/tmp/rvw_app")
      text = "cannot load /private/tmp/rvw_app/app/models/user.rb:3 or /tmp/rvw_app/lib/a.rb"

      expect(described_class.relativize_text(text, "/tmp/rvw_app")).to eq("cannot load app/models/user.rb:3 or lib/a.rb")
    end

    it "strips the root after = and , and names the bare root as ." do
      expect(described_class.relativize_text("path=/app/a.rb", "/app")).to eq("path=a.rb")
      expect(described_class.relativize_text("a,/app/b.rb", "/app")).to eq("a,b.rb")
      expect(described_class.relativize_text("dir /app", "/app")).to eq("dir .")
      expect(described_class.relativize_text("see /application /app.rb", "/app")).to eq("see /application /app.rb")
    end
  end

  describe ".portable_text" do
    it "names an app file from the root, a gem file from its gem and a home file by its base name" do
      allow(Dir).to receive(:home).and_return("/home/dev")
      text = "cannot load /app/lib/a.rb from #{gem_root}/x-1/lib/x.rb:3 or /home/dev/src/y.rb"

      expect(described_class.portable_text(text, "/app")).to eq("cannot load lib/a.rb from x-1/lib/x.rb:3 or y.rb")
    end

    it "names a gem file by its base name when asked for base names" do
      text = "cannot load #{gem_root}/x-1/lib/x.rb:3"

      expect(described_class.portable_text(text, "/app", base_names: true)).to eq("cannot load x.rb:3")
    end

    it "still strips gem and other paths when no home folder can be found" do
      allow(Dir).to receive(:home).and_raise(ArgumentError, "couldn't find home for uid `501'")
      text = "cannot load #{gem_root}/x-1/lib/x.rb:3 or /opt/src/y.rb"

      expect(described_class.portable_text(text, "/app")).to eq("cannot load x-1/lib/x.rb:3 or y.rb")
    end

    {
      "No such file - /Users/Jane Doe/shop/x.rb" => "No such file - x.rb",
      "No such file - /home/Jane Doe/shop/x.rb:3" => "No such file - x.rb:3",
      "No such file - /Volumes/Data HD/Users/Jane Doe/shop/x.rb" => "No such file - x.rb",
      "No such file - C:/Users/Jane Doe/shop/x.rb" => "No such file - x.rb",
      "No such file - C:\\Users\\Jane Doe\\shop\\x.rb (Errno::ENOENT)" => "No such file - x.rb (Errno::ENOENT)",
      "No such file - /mnt/c/Users/Jane Doe/x.rb" => "No such file - x.rb",
      "cannot load D:\\work\\shop\\x.rb" => "cannot load x.rb",
      "cannot write /Users/Jane Doe" => "cannot write ~",
      "cannot write C:\\Users\\jane (Errno::EACCES)" => "cannot write ~ (Errno::EACCES)",
      "cannot write /home/dev" => "cannot write ~",
      "/Users/Jane Doe/a.rb and /home/Jane Doe/b.rb (required by lib/c.rb)" => "a.rb and b.rb (required by lib/c.rb)",
      "see app/views/users/index.html.erb and app/views/home/show.html.erb" => "see app/views/users/index.html.erb and app/views/home/show.html.erb",
      "No such file - /private/home/Jane Doe/shop/x.rb" => "No such file - x.rb",
      "No such file - /System/Volumes/Data/Users/Jane Doe/shop/x.rb" => "No such file - x.rb",
      "cannot write /var/home/jane" => "cannot write ~",
      "cannot write /private/home/Jane Doe (Errno::EACCES)" => "cannot write ~ (Errno::EACCES)",
      "bad file:///Users/Jane Doe/shop/x.rb" => "bad file://x.rb",
      "bad file:///home/jane" => "bad file://~",
      "cannot read '/Users/Sean O'Brien/shop/config/app.yml' (closed)" => "cannot read 'app.yml' (closed)",
      "cannot read \"/home/Jane Doe/x.rb\"" => "cannot read \"x.rb\"",
      "cannot write '/Users/Sean O'Brien'" => "cannot write '~'",
      '{"file":"C:\\\\Users\\\\Jane Doe\\\\shop\\\\x.rb"}' => '{"file":"x.rb"}',
      '{"file":"\\/Users\\/Jane Doe\\/x.rb"}' => '{"file":"x.rb"}',
      '{"dir":"C:\\\\Users\\\\Jane Doe"}' => '{"dir":"~"}',
      "cannot write /Users/José Ñúñez/x.rb" => "cannot write x.rb",
      "cannot write /home/zoë" => "cannot write ~",
      "cannot write /Users/Jane Doe." => "cannot write ~.",
      "cannot write /home/jane: Permission denied" => "cannot write ~: Permission denied",
      "cannot write C:\\Users\\jane." => "cannot write ~.",
      "cannot write /home/jane./x.rb" => "cannot write x.rb",
      "searched /opt/bin:/home/jane/bin" => "searched bin:bin",
      "searched /opt/bin:/home/jane" => "searched bin:~",
      "cannot load such file -- /opt/gems/foo (required by lib/tasks/x.rake)" => "cannot load such file -- foo (required by lib/tasks/x.rake)",
      "undefined method 'home' for nil, see users/home" => "undefined method 'home' for nil, see users/home",
      "x=/home/jane y=/Users/bob" => "x=~ y=~",
      "Permission denied @ dir_s_mkdir - /home/deploy is not writable by the server" =>
        "Permission denied @ dir_s_mkdir - ~ is not writable by the server",
      "could not open /Users/jane while loading the config, check permissions" => "could not open ~ while loading the config, check permissions",
      "cannot write /home/jane doe while loading" => "cannot write ~ while loading",
      "cannot write /home/jane doe" => "cannot write ~",
      "bad file://localhost/Users/jane/x.rb" => "bad file:x.rb",
      "cannot write </home/jane> {/Users/bob}" => "cannot write <~> {~}",
      "cannot open /home/jane/x\0y.rb" => "cannot open x\0y.rb",
      "No such file or directory - /home/jane doe/shop/app/models/order.rb" => "No such file or directory - order.rb",
      "/home/jane doe/shop/app/models/order.rb:3: syntax errors found" => "order.rb:3: syntax errors found",
      "Permission denied - C:\\Users\\Jane Doe\\" => "Permission denied - ~",
      "copy /home/jane doe/a.rb to C:\\Users\\Jane Doe\\b.rb failed" => "copy a.rb to b.rb failed",
      "No such file or directory - /var/home/jane doe/shop/x.rb" => "No such file or directory - x.rb",
      "bad file:///home/jane doe" => "bad file://~",
      "not in /opt/bin:/Users/Jane Doe." => "not in bin:~.",
      "cannot write /home/jane may smith/x.rb" => "cannot write x.rb",
      "cannot write /Users/Mary of the Sea/app/x.rb" => "cannot write x.rb",
      "cannot write C:\\Users\\anna in de bos\\x.rb" => "cannot write x.rb",
      '{"file":"C:\\\\Users\\\\jane may smith\\\\x.rb"}' => '{"file":"x.rb"}',
      '{"file":"\\/Users\\/Mary of the Sea\\/x.rb"}' => '{"file":"x.rb"}',
      '{"PATH":"\\/usr\\/bin:\\/Users\\/Jane Doe\\/bin"}' => '{"PATH":"bin:bin"}',
      "host:\\/home\\/jane\\/x.rb" => "host:x.rb",
      "open vscode://file/Users/jane/app/x.rb:12" => "open vscode:x.rb:12",
      "open zed://file/home/jane/app/x.rb" => "open zed:x.rb",
      "open vscode://file/home/jane" => "open vscode:~",
      "open vscode://file/Users/jane may smith/x.rb" => "open vscode:x.rb",
      "Revision abc does not exist in the repository ssh://host/home/jane/r.git. Maybe you misspelled it?" =>
        "Revision abc does not exist in the repository ssh:r.git. Maybe you misspelled it?",
      "fetch git+ssh://git@host/home/jane/r.git failed" => "fetch git+ssh:r.git failed",
      "fetch ssh://git@host:2222/home/jane/r.git failed" => "fetch ssh:r.git failed",
      "fetch ssh://[::1]:22/Users/jane/r.git failed" => "fetch ssh:r.git failed",
      "cannot read sftp://host/Users/jane/x.rb" => "cannot read sftp:x.rb",
      "cannot mount smb://fs/Users/jane/x" => "cannot mount smb:x",
      '{"url":"vscode:\\/\\/file\\/Users\\/jane\\/x.rb"}' => '{"url":"vscode:x.rb"}',
      '{"url":"file:\\/\\/\\/Users\\/jane\\/x.rb"}' => '{"url":"file:\\/\\/x.rb"}',
      "bad http:/home/jane/x.rb" => "bad http:x.rb",
      "bad https:///home/jane/x.rb" => "bad https://x.rb",
      "see https://example.com/home and /home/jane/x.rb" => "see https://example.com/home and x.rb"
    }.each do |message, expected|
      it "carries no user name for #{message.inspect}" do
        allow(Dir).to receive(:home).and_return("/home/dev")

        expect(described_class.portable_text(message, "/app")).to eq(expected)
        expect(described_class.portable_text(message, "/app", base_names: true)).to eq(expected)
      end
    end

    {
      "GET https://api.example.com/users/someone/repos returned 403" => "a web URL with a users folder",
      "GET HTTPS://API.EXAMPLE.COM/Users/someone returned 403" => "an upper-case web URL",
      "fetch git+https://example.com/home/jane/r.git failed" => "a git URL over https",
      "socket ws://localhost:3000/users/5 and wss://example.com/home/x closed" => "socket URLs",
      '{"next":"https:\\/\\/api.example.com\\/users\\/someone\\/repos"}' => "a JSON-escaped web URL",
      "fetch failed for https://example.com/home/index.html: 404" => "a web URL with a home folder",
      "see http://localhost:3000/users/5 and ftp://files.example.com/home/pub/x.zip" => "URLs with a port or another scheme",
      "target of repeat operator is not specified: /\\d+\\s*\\w+/" => "a regex literal",
      "invalid multibyte escape: /\\xff\\xfe/" => "a regex literal of escapes",
      "premature end of char-class: /[a-z\\/]+\\/users\\/(\\w+)/" => "a regex literal with escaped slashes"
    }.each do |message, shape|
      it "keeps #{shape} whole" do
        allow(Dir).to receive(:home).and_return("/home/dev")

        expect(described_class.portable_text(message, "/app")).to eq(message)
        expect(described_class.portable_text(message, "/app", base_names: true)).to eq(message)
      end
    end

    it "names this machine's home folder by its whole name wherever it appears" do
      allow(Dir).to receive(:home).and_return("/Users/José Ñúñez")
      message = "cannot write /Users/José Ñúñez, nor /Users/José Ñúñez/ab/x.rb, nor file:///Users/José Ñúñez/y.rb"

      expect(described_class.portable_text(message, "/app")).to eq("cannot write ~, nor x.rb, nor file://y.rb")
    end

    it "reads a message with bytes no encoding reads, or in another encoding, without raising" do
      allow(Dir).to receive(:home).and_return("/Users/José")

      expect(described_class.portable_text("cannot open /home/j\xFFne/x.rb and /home/j\xFFne", "/app")).to eq("cannot open x.rb and ~")
      expect(described_class.portable_text("cannot open /Users/José/a.rb and /Users/José".b, "/app")).to eq("cannot open a.rb and ~")
      expect(described_class.portable_text("cannot open /Users/Jos\xE9/a.rb".dup.force_encoding("Windows-1252"), "/app")).to eq("cannot open a.rb")
    end

    it "carries no user name when no home folder can be found" do
      allow(Dir).to receive(:home).and_raise(ArgumentError, "couldn't find home for uid `501'")

      expect(described_class.portable_text("cannot write /Users/Jane Doe/x.rb", "/app")).to eq("cannot write x.rb")
    end

    shapes = {
      "a long line after a home path" => ->(home, size) { "boom in #{home}/x " + ("t.id " * (size / 5)) },
      "spaced folders after a home path" => ->(home, size) { "boom in #{home}/" + ("a.b c/" * (size / 6)) },
      "many home paths on one line" => ->(home, size) { "#{home}/a b/" * (size / (home.size + 5)) },
      "a long spaced name after another user's home" => ->(_home, size) { "boom in /Users/" + ("a " * (size / 2)) + ":" },
      "many volume paths on one line" => ->(_home, size) { "/Volumes/a b/Users/c d " * (size / 23) },
      "a long run of blanks after a home that ends at a colon" => ->(_home, size) { "boom in /Users/a" + (" " * size) + ":" },
      "a long name with apostrophes after a home" => ->(_home, size) { "boom in /Users/" + ("O'a " * (size / 4)) + ":" },
      "a long name of dots after a home" => ->(_home, size) { "boom in /home/a" + ("." * size) + "x" },
      "a deep folder with no home in it" => ->(_home, size) { ("/a-" * (size / 3)) + " end" },
      "a deep folder before a home" => ->(_home, size) { ("/a" * (size / 2)) + "/Users/b c/x.rb" },
      "many homes in a colon list" => ->(_home, size) { "/home/a:" * (size / 8) },
      "many escaped homes on one line" => ->(_home, size) { "C:\\\\Users\\\\a b\\\\ " * (size / 17) },
      "many file URLs on one line" => ->(_home, size) { "file:///Users/a b " * (size / 18) },
      "many web URLs on one line" => ->(_home, size) { "https://a.b/users/c/d " * (size / 22) },
      "many regex escapes on one line" => ->(_home, size) { "/\\d+\\s*" * (size / 8) },
      "a long name of sentence words after a home" => ->(_home, size) { "boom in /home/a " + ("is " * (size / 3)) + ":" },
      "a long name of sentence words in a path" => ->(_home, size) { "boom in /home/a " + ("may " * (size / 4)) + "b/x.rb" },
      "many editor URLs on one line" => ->(_home, size) { "vscode://file/Users/a b/x " * (size / 26) },
      "many URLs with a port on one line" => ->(_home, size) { "ssh://h:1/home/a " * (size / 17) },
      "a long authority of colons" => ->(_home, size) { "ssh://" + ("a:" * (size / 2)) + "/home/b c" },
      "many schemes in a row" => ->(_home, size) { "a://" * (size / 4) },
      "many web schemes with one slash" => ->(_home, size) { "https:/" * (size / 7) },
      "many escaped URLs on one line" => ->(_home, size) { "vscode:\\/\\/f\\/Users\\/a b " * (size / 26) }
    }
    # 32 times the input costs about 32 times the CPU when linear and 1024 times when quadratic, on any machine.
    # The bound sits 4 times above linear and 8 times below quadratic, and the inputs are long enough that a
    # quadratic walk costs far more than the bound however cheap each step is.
    shapes.each do |name, shape|
      it "reads #{name} in linear time", :cpu_timed do
        allow(Dir).to receive(:home).and_return("/home/dev")
        small = shape.call("/home/dev", 8_000)
        line = shape.call("/home/dev", 256_000)
        base = cpu_seconds(gc: false) { described_class.portable_text(small, "/nonexistent/app") }
        limit = 128 * [ base, 0.002 ].max
        # A slow moment on a shared runner is not the scan's cost, so a call over the limit runs again; a quadratic one never gets under.
        tries = [ cpu_seconds(gc: false) { described_class.portable_text(line, "/nonexistent/app") } ]
        tries << cpu_seconds(gc: false) { described_class.portable_text(line, "/nonexistent/app") } while tries.min >= limit && tries.size < 3
        expect(tries.min).to be < limit, "#{base.round(3)}s then #{tries.map { |s| s.round(3) }}"
      end
    end
  end
end
