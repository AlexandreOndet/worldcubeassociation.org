# frozen_string_literal: true

# Needs a MySQL server and a user that can create databases.
# DB_NAME must be a throwaway database: the test creates and fills it, then drops it at the end.
# Run: bundle exec ruby database_query_test.rb

require 'minitest/autorun'
require_relative 'database_query'

class DatabaseQueryTest < Minitest::Test
  Minitest.after_run { admin { |c| c.query("DROP DATABASE IF EXISTS #{EnvConfig.DB_NAME}") } }

  def self.admin
    client = Trilogy.new(host: EnvConfig.DB_HOST, port: EnvConfig.DB_PORT, username: EnvConfig.DB_USERNAME, password: EnvConfig.DB_PASSWORD)
    yield client
  ensure
    client&.close
  end

  def setup
    self.class.admin do |c|
      c.query("CREATE DATABASE IF NOT EXISTS #{EnvConfig.DB_NAME}")
      c.select_db(EnvConfig.DB_NAME)
      c.query("CREATE TABLE IF NOT EXISTS persons (id INT PRIMARY KEY)")
      c.query("INSERT IGNORE INTO persons VALUES #{(1..25).map { "(#{it})" }.join(',')}")
      c.query("CREATE TABLE IF NOT EXISTS competitions (results_posted_at DATETIME)")
      c.query("TRUNCATE competitions")
      c.query("INSERT INTO competitions VALUES ('2026-12-01 10:00:00'), ('2026-12-09 18:30:00')")
    end
  end

  def run_query(sql, page: 0, size: 20)
    lambda_handler(event: { 'sqlQuery' => sql, 'page' => page, 'size' => size }, context: nil)
  end

  def test_pages_results_and_counts_the_whole_query
    response = run_query("SELECT id FROM persons ORDER BY id ;\n", page: 1, size: 10)

    assert_equal 200, response[:status]
    assert_equal ['id'], response[:body][:headers]
    assert_equal (11..20).map { [it.to_s] }, response[:body][:content]
    assert_equal 25, response[:body][:totalElements]
  end

  def test_trailing_line_comment_does_not_break_the_wrapper
    assert_equal 200, run_query("SELECT id FROM persons -- my note")[:status]
  end

  def test_returns_values_as_mysql_formats_them
    response = run_query("SELECT 1.50 AS d, CAST('2024-01-02' AS DATE) AS day, NULL AS n")

    assert_equal [['1.50', '2024-01-02', nil]], response[:body][:content]
  end

  def test_sql_error_is_shown_to_the_user
    response = run_query("SELECT nope FROM persons")

    assert_equal 400, response[:status]
    assert_equal "1054: Unknown column 'nope' in 'field list'", response[:body][:error]
  end

  def test_second_statement_is_rejected
    response = run_query("SELECT 1; DROP TABLE persons")

    assert_equal 400, response[:status]
    assert_equal 25, run_query("SELECT * FROM persons")[:body][:totalElements]
  end

  def test_session_refuses_writes
    connect.then do |client|
      assert_raises(Trilogy::DatabaseError) { client.query("INSERT INTO persons VALUES (99)") }
    ensure
      client.close
    end
  end

  def test_slow_query_is_stopped_at_the_time_limit
    Object.send(:remove_const, :QUERY_TIMEOUT_MS)
    Object.const_set(:QUERY_TIMEOUT_MS, 500)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    run_query("SELECT SLEEP(5)")

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
  ensure
    Object.send(:remove_const, :QUERY_TIMEOUT_MS)
    Object.const_set(:QUERY_TIMEOUT_MS, 30_000)
  end

  def test_rejects_bad_input
    assert_equal 400, run_query("  ;  ")[:status]
    assert_equal 400, run_query("SELECT 1", size: 101)[:status]
    assert_equal 400, run_query("SELECT 1", page: -1)[:status]
    assert_equal 400, run_query("SELECT 1", page: "x")[:status]
  end

  def test_reports_latest_results_posting_as_export_date
    assert_equal '2026-12-09 18:30:00', run_query("SELECT 1")[:body][:exportDate]
  end
end
