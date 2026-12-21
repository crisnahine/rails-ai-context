# frozen_string_literal: true

require "stringio"

# Runs the block with $stderr on a StringIO and returns what it wrote, putting $stderr back even when the block
# raises. For an exit the code calls, raise_error(SystemExit) goes inside the block.
module CapturedStderr
  def capture_stderr
    previous = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = previous
  end
end

RSpec.configure { |config| config.include CapturedStderr }
