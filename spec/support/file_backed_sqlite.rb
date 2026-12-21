# frozen_string_literal: true

# A SQLite database in a file of its own, for the rails_query specs that need what an in-memory one lacks.
RSpec.shared_context "with a file-backed SQLite database" do
  let(:dir) { Dir.mktmpdir }

  after do
    RacFileBackedSqliteRecord.remove_connection if defined?(RacFileBackedSqliteRecord)
    FileUtils.rm_rf(dir)
  end

  # @return the connection, after it ran each statement
  def file_backed_sqlite(*statements)
    stub_const("RacFileBackedSqliteRecord", Class.new(ActiveRecord::Base) { self.abstract_class = true })
    RacFileBackedSqliteRecord.establish_connection(adapter: "sqlite3", database: File.join(dir, "t.sqlite3"))
    RacFileBackedSqliteRecord.connection.tap { |c| statements.each { |sql| c.execute(sql) } }
  end

  def answer(sql)
    response = RailsAiContext::RunCache.around { described_class.call(sql: sql) }
    [ response.error?, response.content.first[:text] ]
  end
end
