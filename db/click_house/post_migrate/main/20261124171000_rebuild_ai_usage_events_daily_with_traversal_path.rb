# frozen_string_literal: true

# The migration lock pauses ClickHouse workers, so no event reaches both the backfill and the view.
class RebuildAiUsageEventsDailyWithTraversalPath < ClickHouse::Migration
  TABLE = 'ai_usage_events_daily'
  NEW_TABLE = 'ai_usage_events_daily_new'
  VIEW = 'ai_usage_events_daily_mv'
  # Sentinel rows that still carry a namespace are stale copies of rows bound to an organization.
  SOURCE_FILTER = "NOT (traversal_path = '0/' AND toUInt64OrZero(splitByChar('/', namespace_path)[1]) != 0)"

  def up
    rebuild(with_traversal_path: true) unless traversal_path_in_sorting_key?
    create_view(with_traversal_path: true)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
  end

  def down
    rebuild(with_traversal_path: false) if traversal_path_in_sorting_key?
    create_view(with_traversal_path: false)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
  end

  private

  def rebuild(with_traversal_path:)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
    execute(create_table_sql(with_traversal_path))

    paths = path_columns(with_traversal_path)
    source_partition_ids.each do |partition_id|
      execute(<<~SQL)
        INSERT INTO #{NEW_TABLE} (#{paths}, date, event, user_id, occurrences)
        SELECT #{paths}, toDate(timestamp) AS date, event, user_id, count() AS occurrences
        FROM ai_usage_events
        WHERE _partition_id = '#{partition_id}' AND #{SOURCE_FILTER}
        GROUP BY #{paths}, date, event, user_id
      SQL
    end

    safe_table_swap(TABLE, NEW_TABLE)
  end

  def create_view(with_traversal_path:)
    execute("DROP VIEW IF EXISTS #{VIEW}")
    execute(<<~SQL)
      CREATE MATERIALIZED VIEW IF NOT EXISTS #{VIEW} TO #{TABLE} AS
      SELECT
        #{path_columns(with_traversal_path)},
        toDate(timestamp) AS date,
        event,
        user_id,
        1 AS occurrences
      FROM ai_usage_events
    SQL
  end

  def create_table_sql(with_traversal_path)
    traversal_path_column = "traversal_path String DEFAULT '0/' CODEC(ZSTD(3)),"
    order_by =
      if with_traversal_path
        'traversal_path, date, event, user_id'
      else
        'namespace_path, date, event, user_id'
      end

    <<~SQL
      CREATE TABLE IF NOT EXISTS #{NEW_TABLE}
      (
        #{traversal_path_column if with_traversal_path}
        namespace_path String DEFAULT '0/',
        date Date32 DEFAULT toDate(now64()),
        event UInt16 DEFAULT 0,
        user_id UInt64 DEFAULT 0,
        occurrences UInt64 DEFAULT 0
      )
      ENGINE = SummingMergeTree
      PARTITION BY toYear(date)
      ORDER BY (#{order_by})
    SQL
  end

  def path_columns(with_traversal_path)
    with_traversal_path ? 'traversal_path, namespace_path' : 'namespace_path'
  end

  def source_partition_ids
    connection
      .select('SELECT DISTINCT _partition_id AS partition_id FROM ai_usage_events ORDER BY partition_id')
      .pluck('partition_id')
  end

  def traversal_path_in_sorting_key?
    query = ClickHouse::Client::Query.new(
      raw_query: <<~SQL,
        SELECT startsWith(sorting_key, 'traversal_path') AS leads
        FROM system.tables
        WHERE database = {database:String} AND name = {table:String}
      SQL
      placeholders: { database: connection.database_name, table: TABLE }
    )

    connection.select(query).first&.fetch('leads').to_i == 1
  end
end
