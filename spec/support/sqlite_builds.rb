# frozen_string_literal: true

# What the SQLite library the specs load was built with.
module SqliteBuilds
  # dbstat is compiled into some SQLite builds alone.
  def dbstat?(conn)
    conn.select_values("SELECT name FROM pragma_module_list").include?("dbstat")
  end
end

RSpec.configure { |config| config.include SqliteBuilds }
