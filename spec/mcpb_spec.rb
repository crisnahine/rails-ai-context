# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "tmpdir"

# The release packs mcpb/ into the bundle the MCP registry lists, so these hold
# its manifest to the shape an MCPB client reads and run its launcher.
RSpec.describe "the mcpb bundle" do
  folder = File.expand_path("../mcpb", __dir__)
  manifest = JSON.parse(File.read(File.join(folder, "manifest.json")))
  launcher = File.join(folder, manifest.dig("server", "entry_point").to_s)

  it "fills the keys the MCPB manifest schema requires" do
    expect(manifest).to include("manifest_version", "name", "version", "description", "author", "server")
    expect(manifest["author"]).to include("name")
    expect(manifest["server"]).to include("type" => "binary", "entry_point" => "server/rails-ai-context-mcp.sh")
    expect(File.file?(launcher)).to be(true)
  end

  # A client fills ${__dirname} and ${user_config.*} itself; a name it does not
  # know reaches the launcher as literal text.
  it "starts the launcher it ships and passes only settings it declares" do
    config = manifest.dig("server", "mcp_config")
    used = config["args"].join(" ").scan(/\$\{user_config\.(\w+)\}/).flatten

    expect(config["args"].first).to eq("${__dirname}/#{manifest.dig('server', 'entry_point')}")
    expect(used).not_to be_empty
    expect(manifest["user_config"].keys).to include(*used)
  end

  it "carries a version the release replaces, and the gem's own description" do
    expect(manifest["version"]).to eq("0.0.0")
    expect(manifest["description"]).to include("rails-ai-context serve")
  end

  describe "the launcher" do
    before { skip "the launcher is a POSIX shell script; the manifest lists no Windows" if Gem.win_platform? }

    around do |example|
      Dir.mktmpdir("rails-ai-context-mcpb-") do |dir|
        @dir = File.realpath(dir)
        @app = File.join(@dir, "shop")
        @bin = File.join(@dir, "bin")
        @log = File.join(@dir, "log")
        FileUtils.mkdir_p([ @app, @bin ])
        fake = File.join(@bin, "rails-ai-context")
        File.write(fake, "#!/bin/sh\nprintf '%s\\n' \"$(pwd)\" \"${GEM_HOME:-}\" \"$@\" > '#{@log}'\n")
        File.chmod(0o755, fake)
        example.run
      end
    end

    define_method(:launch) do |*args, env|
      Open3.capture3({ "PATH" => "/usr/bin:/bin" }.merge(env), "/bin/sh", launcher, *args)
    end

    it "runs rails-ai-context serve from the app's folder" do
      _out, err, status = launch(@app, "PATH" => "#{@bin}:/usr/bin:/bin", "GEM_HOME" => "/gems/client", "SHELL" => "/bin/false")

      expect(status).to be_success, err
      expect(File.read(@log).lines(chomp: true)).to eq([ @app, "/gems/client", "serve" ])
    end

    # A desktop client starts servers with its own short environment, which
    # misses what a Ruby version manager sets in the login shell.
    it "takes PATH and GEM_HOME from the login shell, past what the profile prints" do
      shell = File.join(@dir, "login-shell")
      File.write(shell, "#!/bin/sh\necho 'PATH=/from/the/profile'\nPATH='#{@bin}':$PATH GEM_HOME=/gems/login; export PATH GEM_HOME\nexec /bin/sh -c \"$2\"\n")
      File.chmod(0o755, shell)

      _out, err, status = launch(@app, "SHELL" => shell, "GEM_HOME" => nil)

      expect(status).to be_success, err
      expect(File.read(@log).lines(chomp: true)).to eq([ @app, "/gems/login", "serve" ])
    end

    # rvm picks a Ruby by the folder the login shell starts in, not by where the server runs.
    it "starts the login shell in the app's folder, so a version manager picks the app's Ruby" do
      shell = File.join(@dir, "login-shell")
      File.write(shell, "#!/bin/sh\nPATH='#{@bin}':$PATH GEM_HOME=\"/gems/$(basename \"$(pwd)\")\"; export PATH GEM_HOME\nexec /bin/sh -c \"$2\"\n")
      File.chmod(0o755, shell)

      _out, err, status = launch(@app, "SHELL" => shell, "GEM_HOME" => nil)

      expect(status).to be_success, err
      expect(File.read(@log).lines(chomp: true)).to eq([ @app, "/gems/shop", "serve" ])
    end

    describe "with the gem already on the client's PATH" do
      before do
        @login_bin = File.join(@dir, "login-bin")
        FileUtils.mkdir_p(@login_bin)
        FileUtils.cp(File.join(@bin, "rails-ai-context"), @login_bin)
        @login_shell = File.join(@dir, "login-shell")
        File.write(@login_shell, "#!/bin/sh\ntouch '#{@dir}/login-ran'\nPATH='#{@login_bin}':$PATH GEM_HOME=/gems/login; export PATH GEM_HOME\nexec /bin/sh -c \"$2\"\n")
        File.chmod(0o755, @login_shell)
      end

      # A ruby that says it is version, and runs anything else it is asked on this Ruby with the gem's lib.
      define_method(:client_ruby) do |version, folder = @bin|
        lib = File.expand_path("../lib", __dir__)
        File.write(File.join(folder, "ruby"), <<~SH)
          #!/bin/sh
          case $1 in
            --disable-gems) printf '%s' '#{version}' ;;
            *) exec '#{RbConfig.ruby}' -I '#{lib}' "$@" ;;
          esac
        SH
        File.chmod(0o755, File.join(folder, "ruby"))
      end

      define_method(:served_by) do
        _out, err, status = launch(@app, "PATH" => "#{@bin}:/usr/bin:/bin", "GEM_HOME" => "/gems/client", "SHELL" => @login_shell)
        expect(status).to be_success, err
        lines = File.read(@log).lines(chomp: true)
        expect([ lines.first, lines.last ]).to eq([ @app, "serve" ])
        [ lines[1], File.exist?(File.join(@dir, "login-ran")) ]
      end

      it "runs it without the login shell where the app names no Ruby" do
        client_ruby("3.4.9")
        expect(served_by).to eq([ "/gems/client", false ])
      end

      it "runs it without the login shell where its Ruby is the one the app names, in each file a version manager reads" do
        client_ruby("3.3.6")
        { ".ruby-version" => "ruby-3.3.6@shop\n", ".tool-versions" => "nodejs 22.1.0\nruby 3.3.6\n",
          "mise.toml" => "[env]\nX = '1'\n[tools]\nruby = \"3.3\"\n" }.each do |file, text|
          FileUtils.rm_f(Dir[File.join(@app, "{.ruby-version,.tool-versions,mise.toml}")])
          File.write(File.join(@app, file), text)
          expect(served_by).to eq([ "/gems/client", false ]), file
        end
      end

      # A desktop session's PATH can hold the default Ruby of a manager that switches by folder only in a shell (rvm, chruby).
      it "takes the login shell's PATH and gem paths where its Ruby is not the one the app names" do
        client_ruby("3.4.9")
        { ".ruby-version" => "3.3.6\n", ".tool-versions" => "ruby 3.3.6\n", "mise.toml" => "[tools]\nruby = { version = \"3.3.6\" }\n",
          ".config/mise/config.toml" => "[tools]\nruby = [\"3.3.6\"]\n" }.each do |file, text|
          FileUtils.rm_rf(Dir[File.join(@app, "{.ruby-version,.tool-versions,mise.toml,.config}")] + [ File.join(@dir, "login-ran") ])
          FileUtils.mkdir_p(File.dirname(File.join(@app, file)))
          File.write(File.join(@app, file), text)
          expect(served_by).to eq([ "/gems/login", true ]), file
        end
      end

      it "reads the Ruby from the nearest folder up that names one, and a mise file naming no Ruby is passed over" do
        client_ruby("3.4.9")
        File.write(File.join(@dir, ".ruby-version"), "3.3.6\n")
        File.write(File.join(@app, "mise.toml"), "[tools]\nnode = \"22\"\n")
        expect(served_by).to eq([ "/gems/login", true ])
      end

      # Each shape the gem's own reader takes, and mise's file order: the last conf.d file wins.
      it "reads the Ruby a mise file names in every shape the gem reads, and a shape it does not read takes the login shell" do
        client_ruby("3.4.9")
        { "mise.toml" => "[tools.ruby]\nversion = \"3.3.6\"\n", ".mise.toml" => "tools.ruby.version = \"3.3.6\"\n",
          "mise.local.toml" => "[tools]\n\"core:ruby\" = \"3.4.9\"\n", "mise/conf.d/b.toml" => "[tools]\nruby = \"3.3.6\"\n" }.each do |file, text|
          FileUtils.rm_rf(Dir[File.join(@app, "{mise.toml,.mise.toml,mise.local.toml,mise}")] + [ File.join(@dir, "login-ran") ])
          FileUtils.mkdir_p(File.dirname(File.join(@app, file)))
          File.write(File.join(@app, "mise/conf.d/a.toml"), "[tools]\nruby = \"3.4.9\"\n") if file == "mise/conf.d/b.toml"
          File.write(File.join(@app, file), text)
          expect(served_by).to eq([ "/gems/login", true ]), file
        end
      end

      it "passes over a mise file whose only ruby key is outside its tools" do
        client_ruby("3.4.9")
        File.write(File.join(@app, "mise.toml"), "[plugins]\nruby = \"https://github.com/example/mise-ruby.git\"\n")
        expect(served_by).to eq([ "/gems/client", false ])
      end

      it "takes the login shell, quietly, for a pin file it can't read, whatever its kind" do
        skip "root reads a file whatever its mode" if Process.uid.zero?
        client_ruby("3.3.6")
        File.write(File.join(@dir, ".ruby-version"), "3.3.6\n")
        %w[.ruby-version .tool-versions mise.toml].each do |file|
          FileUtils.rm_rf(Dir[File.join(@app, "{.ruby-version,.tool-versions,mise.toml}")] + [ File.join(@dir, "login-ran") ])
          path = File.join(@app, file)
          File.write(path, file == "mise.toml" ? "[tools]\nruby = \"3.3.6\"\n" : "ruby 3.3.6\n")
          File.chmod(0o000, path)
          _out, err, status = launch(@app, "PATH" => "#{@bin}:/usr/bin:/bin", "GEM_HOME" => "/gems/client", "SHELL" => @login_shell)
          expect([ status.success?, err, File.read(@log).lines(chomp: true)[1], File.exist?(File.join(@dir, "login-ran")) ]).to eq([ true, "", "/gems/login", true ]), file
        ensure
          File.chmod(0o644, path) if path && File.exist?(path)
        end
      end

      it "asks the Ruby the gem's executable names on its first line" do
        client_ruby("3.3.6")
        own = File.join(@dir, "own-ruby")
        FileUtils.mkdir_p(own)
        client_ruby("3.4.9", own)
        exe = File.join(@bin, "rails-ai-context")
        File.write(exe, "#!#{own}/ruby\n#{File.read(exe).lines.drop(1).join}")
        File.write(File.join(@app, ".ruby-version"), "3.3.6\n")
        expect(served_by).to eq([ "/gems/login", true ])
      end

      it "keeps the client's PATH and gem paths where the login shell's PATH has no gem" do
        client_ruby("3.4.9")
        File.write(@login_shell, "#!/bin/sh\ntouch '#{@dir}/login-ran'\nPATH=/usr/bin:/bin GEM_HOME=/gems/login; export PATH GEM_HOME\nexec /bin/sh -c \"$2\"\n")
        File.write(File.join(@app, ".ruby-version"), "3.3.6\n")
        expect(served_by).to eq([ "/gems/client", true ])
      end
    end

    it "names what is missing when no app is set or the gem is not found" do
      _out, err, status = launch("", {})
      expect(status).not_to be_success
      expect(err).to include("Rails app")

      _out, err, status = launch(@app, "SHELL" => "/bin/false", "GEM_HOME" => nil)
      expect(status).not_to be_success
      expect(err).to include("gem install rails-ai-context")
    end
  end
end
