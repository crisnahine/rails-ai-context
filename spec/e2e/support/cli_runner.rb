# frozen_string_literal: true

module E2E
  # Runs CLI commands against a TestAppBuilder-produced app and returns
  # a structured result (stdout, stderr, exit status). Never raises on
  # non-zero exit - callers assert what they care about.
  class CliRunner
    Result = Struct.new(:command, :stdout, :stderr, :status, keyword_init: true) do
      def success? = status.success?
      def exit_status = status.exitstatus
      def output = "#{stdout}\n#{stderr}"
      # SafeCall answers a tool that raises with "Tool rails_x failed:
      # NoMethodError: ..." and the CLI exits 1, the same status as an
      # ordinary error answer, so a crash shows only in this line.
      def crash = output[/^Tool rails_.* failed: .*$/]
      def to_s
        "[#{command.inspect}] exit=#{exit_status}\nstdout:\n#{stdout}\nstderr:\n#{stderr}"
      end
    end

    def initialize(app_builder)
      @app = app_builder
    end

    # Run `rails ai:tool[name]` via bin/rails (in-Gemfile path). Each param
    # is its own argv word (`table=users detail=full`), as the task reads them.
    def rake_tool(tool_name, params = {})
      run([ "bin/rails", "ai:tool[#{tool_name}]", *params.map { |k, v| "#{k}=#{v}" } ])
    end

    # Run `rails-ai-context tool <name>` via the CLI binary.
    # Honors the isolated GEM_HOME in standalone/zero_config paths.
    # For in-Gemfile path, uses `bundle exec` because Bundler does not
    # auto-generate `bin/rails-ai-context` binstubs.
    def cli_tool(tool_name, args = [], timeout: 60, extra_env: {}, chdir: @app.app_path)
      run(cli_prefix + [ "tool", tool_name, *args ], timeout: timeout, extra_env: extra_env, chdir: chdir)
    end

    # Run `rails-ai-context <subcommand>` (init, doctor, context, version, ...)
    def cli(*args, extra_env: {}, chdir: @app.app_path, stdin_input: nil)
      run(cli_prefix + args, extra_env: extra_env, chdir: chdir, stdin_input: stdin_input)
    end

    private

    def cli_prefix
      @app.cli_command
    end

    public

    # Run a raw command with the merged env, inside the app unless `chdir:`
    # names another directory (a subdirectory of it, the folder above it).
    # A nil in `extra_env` unsets that variable. Pass `stdin_input:` to feed
    # data to the subprocess's stdin. A bin/ script runs through this Ruby
    # (TestAppBuilder.script_command).
    def run(cmd, extra_env: {}, timeout: 60, stdin_input: nil, chdir: @app.app_path)
      env = @app.env.merge(extra_env)
      stdout = ""
      stderr = ""
      status = nil
      Open3.popen3(env, *TestAppBuilder.script_command(cmd), chdir: chdir) do |stdin_io, stdout_io, stderr_io, wait_thr|
        begin
          if stdin_input
            stdin_io.write(stdin_input)
            stdin_io.close
          else
            stdin_io.close
          end
          Timeout.timeout(timeout) do
            t_out = Thread.new { stdout = stdout_io.read }
            t_err = Thread.new { stderr = stderr_io.read }
            t_out.join
            t_err.join
            status = wait_thr.value
          end
        rescue Timeout::Error
          E2E::Platform.kill_tree(wait_thr.pid)
          status = wait_thr.value
          stderr += "\n[E2E: process killed after #{timeout}s timeout]"
        end
      end
      Result.new(command: cmd, stdout: stdout, stderr: stderr, status: status)
    end
  end
end
