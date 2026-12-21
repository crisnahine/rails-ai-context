# frozen_string_literal: true

module E2E
  # Minimal MCP JSON-RPC 2.0 client over stdio. Spawns `rails-ai-context serve`
  # as a subprocess, sends newline-delimited JSON-RPC messages (see
  # write_message), and parses responses. Used by mcp_stdio_protocol_spec.rb
  # and other e2e specs to verify the full
  # initialize → tools/list → tools/call handshake against a real server.
  class McpStdioClient
    class Error < StandardError; end

    # Lines the server wrote to stdout that were not JSON. An MCP stdio
    # server must write nothing else there; the reader skips them so a
    # stray line does not end the run, and specs about stdout check here.
    attr_reader :stdout_noise

    # `launch:` starts the server the way an AI tool would from its config
    # entry - { env:, command:, chdir: } - instead of the builder's own way.
    def initialize(app_builder, timeout: 20, launch: nil)
      @app     = app_builder
      @timeout = timeout
      @launch  = launch
      @id      = 0
      @stdout_noise = []
    end

    def start!
      env, command, chdir = if @launch
        @launch.values_at(:env, :command, :chdir)
      else
        [ @app.env, [ *@app.cli_command, "serve" ], @app.app_path ]
      end
      @stdin, @stdout, @stderr, @wait_thr = Open3.popen3(env, *command, chdir: chdir)
      # Server may emit a line of banner text before the JSON-RPC stream.
      # we tolerate that because the MCP SDK also does (the first byte of
      # JSON starts the message). But if the process dies early, fail loud.
      sleep 0.25
      unless @wait_thr.alive?
        stderr_output = @stderr.read rescue ""
        raise Error, "server died on startup:\n#{stderr_output}"
      end
      self
    end

    # A client ends a stdio server by closing its stdin, as MCP clients do,
    # and that reaches the server on every platform: on Windows a signal
    # stops only the cmd.exe a batch-file binstub runs in, not the Ruby under
    # it. TERM, then KILL, only for a server that does not stop.
    def stop!
      return unless @wait_thr
      @stdin.close rescue nil
      unless exited_within?(5)
        E2E::Platform.terminate(@wait_thr.pid)
        E2E::Platform.kill_tree(@wait_thr.pid) unless exited_within?(3)
      end
      [ @stdin, @stdout, @stderr ].each { |io| io&.close rescue nil }
    end

    # Send a JSON-RPC request and return the parsed response hash.
    # Raises McpStdioClient::Error on protocol / framing errors or on timeout,
    # and on a JSON-RPC error response unless `raise_on_error: false`, which
    # returns it for the caller to read its code and data.
    def request(method, params = {}, raise_on_error: true)
      @id += 1
      payload = { jsonrpc: "2.0", id: @id, method: method, params: params }
      write_message(payload)
      read_message_matching(@id, raise_on_error: raise_on_error)
    end

    # Send a JSON-RPC notification (no id, no response expected).
    def notify(method, params = {})
      payload = { jsonrpc: "2.0", method: method, params: params }
      write_message(payload)
    end

    # The MCP handshake. Returns the initialize response, for a caller that
    # reads serverInfo or capabilities from it.
    def initialize!
      response = request("initialize", {
        protocolVersion: "2024-11-05",
        capabilities: {},
        clientInfo: { name: "e2e-harness", version: "0.0.0" }
      })
      notify("notifications/initialized")
      response
    end

    def list_tools
      request("tools/list")
    end

    def call_tool(name, arguments = {})
      request("tools/call", { name: name, arguments: arguments })
    end

    # Drain whatever stderr output is currently buffered without blocking
    # for the full `timeout` once data starts arriving. The server writes
    # log lines synchronously while handling a request, so by the time its
    # stdout response has been read, any stderr line for that same request
    # is already flushed and ready to read - this just waits briefly for it.
    def read_stderr_available(timeout: 1.0, quiet_period: 0.05)
      buffer = +""
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        break if remaining <= 0

        wait = buffer.empty? ? remaining : quiet_period
        ready, = IO.select([ @stderr ], nil, nil, wait)
        break if ready.nil?

        chunk = @stderr.read_nonblock(65536)
        buffer << chunk
      rescue IO::WaitReadable
        next
      rescue EOFError
        break
      end
      buffer
    end

    private

    # The MCP stdio transport uses newline-delimited JSON (NDJSON) per the
    # official SDK - each message is one line of JSON, not LSP-style
    # Content-Length framing. Confirmed by reading the SDK's
    # StdioTransport#send_message / receive_message.
    def write_message(payload)
      line = JSON.generate(payload)
      @stdin.write(line + "\n")
      @stdin.flush
    rescue Errno::EPIPE => e
      raise Error, "server closed stdin: #{e.message}"
    end

    def exited_within?(seconds)
      Timeout.timeout(seconds) { @wait_thr.value }
      true
    rescue Timeout::Error
      false
    end

    def read_message_matching(expected_id, raise_on_error: true)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise Error, "timeout waiting for response id=#{expected_id}" if remaining <= 0

        line = read_line_with_timeout(remaining)
        raise Error, "server closed stdout" if line.nil?
        next if line.strip.empty?

        begin
          msg = JSON.parse(line)
        rescue JSON::ParserError
          # Banner line or log output - skip, and keep it for stdout_noise.
          @stdout_noise << line.chomp
          next
        end

        # Skip server-initiated notifications we didn't ask for
        next unless msg.is_a?(Hash) && msg["id"] == expected_id

        if msg["error"] && raise_on_error
          raise Error, "JSON-RPC error for id=#{expected_id}: #{msg['error'].inspect}"
        end
        return msg
      end
    end

    def read_line_with_timeout(seconds)
      ready, = IO.select([ @stdout ], nil, nil, seconds)
      return nil if ready.nil?
      @stdout.gets
    end
  end
end
