# frozen_string_literal: true

# Require bigdecimal before trilogy: otherwise trilogy fails to load on Lambda ("cannot load such file -- bigdecimal").
require 'bigdecimal'
require 'trilogy'
require 'superconfig'

EnvConfig = SuperConfig.new do
  mandatory :DB_HOST, :string
  mandatory :DB_PORT, :int
  mandatory :DB_NAME, :string
  mandatory :DB_USERNAME, :string
  mandatory :DB_PASSWORD, :string
end

MAX_PAGE_SIZE = 100
# MySQL stops each SELECT after this. The Lambda timeout in database_query.tf depends on it.
QUERY_TIMEOUT_MS = 30_000

# Called by DatabaseController#run_query with the sqlQuery, page and size sent by the /database-query page.
def lambda_handler(event:, context:)
  sql = event['sqlQuery'].to_s.strip.sub(/[;\s]+\z/, '')
  page = Integer(event.fetch('page', 0), exception: false)
  size = Integer(event.fetch('size', 20), exception: false)
  return { status: 400, body: { error: 'Please provide a query' } } if sql.empty?
  return { status: 400, body: { error: 'Invalid page' } } unless page && page >= 0
  return { status: 400, body: { error: "Page size must be between 1 and #{MAX_PAGE_SIZE}" } } unless size&.between?(1, MAX_PAGE_SIZE)

  client = connect
  # The user's query goes inside parentheses, so a trailing ";" is stripped above.
  # The newline before ")" stops a trailing "-- comment" in the user's query from swallowing the wrapper.
  total = client.query("SELECT COUNT(*) FROM (\n#{sql}\n) alias").rows.dig(0, 0).to_i
  result = client.query("SELECT * FROM (\n#{sql}\n) alias LIMIT #{size} OFFSET #{size * page}")

  export_date = client.query("SELECT MAX(results_posted_at) FROM competitions").rows.dig(0, 0)

  { status: 200, body: { headers: result.fields, content: result.rows, totalElements: total, exportDate: export_date } }
rescue Trilogy::QueryError, Trilogy::DatabaseError => e
  # Errors MySQL reports (syntax, unknown column, timeout) are almost always the user's query, so show them the message,
  # minus the " (trilogy_query_recv)" that trilogy appends.
  # Connection errors are not rescued: the invocation fails and the website answers with a generic error.
  { status: 400, body: { error: e.message.delete_suffix(' (trilogy_query_recv)') } }
ensure
  client&.close
end

def connect
  client = Trilogy.new(
    host: EnvConfig.DB_HOST,
    port: EnvConfig.DB_PORT,
    database: EnvConfig.DB_NAME,
    username: EnvConfig.DB_USERNAME,
    password: EnvConfig.DB_PASSWORD,
  )
  # Raw strings, as MySQL sends them, so dates and decimals look the same as in the mysql command-line client.
  client.query_flags = Trilogy::QUERY_FLAGS_NONE
  client.query("SET SESSION max_execution_time = #{QUERY_TIMEOUT_MS}")
  # The DB user should only have SELECT. A read-only session still blocks writes if that user is ever granted more.
  client.query("SET SESSION TRANSACTION READ ONLY")
  client
end
