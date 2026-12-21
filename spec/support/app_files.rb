# frozen_string_literal: true

require "fileutils"

# Writes files into a temp app folder, making the folders on the way.
module AppFiles
  def write_files(root, files)
    files.each { |path, body| write_file(root, path, body) }
    root
  end

  def write_file(root, path, body = "")
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, body)
    root
  end
end

RSpec.configure { |config| config.include AppFiles }
