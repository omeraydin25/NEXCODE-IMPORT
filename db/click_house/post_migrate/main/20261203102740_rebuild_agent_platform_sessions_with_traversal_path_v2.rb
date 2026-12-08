# frozen_string_literal: true

# Replaces 20261124171300, whose table ClickHouse 26.7+ rejects.
# The migration lock pauses ClickHouse workers, so no event reaches both the backfill and the view.
class RebuildAgentPlatformSessionsWithTraversalPathV2 < ClickHouse::Migration
  TABLE = 'agent_platform_sessions'
  NEW_TABLE = 'agent_platform_sessions_new'
  VIEW = 'agent_platform_sessions_mv'
  # namespace_path follows from traversal_path. An aggregate type keeps it outside the sorting key,
  # so a later migration can drop the column without a rebuild.
  NAMESPACE_PATH_TYPE = 'SimpleAggregateFunction(any, String)'
  # Sentinel rows that still carry a namespace are stale copies of rows bound to an organization.
  SOURCE_FILTER = "NOT (e.traversal_path = '0/' AND toUInt64OrZero(splitByChar('/', e.namespace_path)[1]) != 0)"

  def up
    rebuild(with_traversal_path: true) unless column_type('namespace_path') == NAMESPACE_PATH_TYPE
    create_view(with_traversal_path: true)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
  end

  def down
    rebuild(with_traversal_path: false) if column_type('traversal_path')
    create_view(with_traversal_path: false)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
  end

  private

  def rebuild(with_traversal_path:)
    execute("DROP TABLE IF EXISTS #{NEW_TABLE}")
    execute(create_table_sql(with_traversal_path))

    source_partition_ids.each do |partition_id|
      execute(<<~SQL)
        INSERT INTO #{NEW_TABLE} (#{column_names(with_traversal_path)})
        #{select_sql(with_traversal_path, "e._partition_id = '#{partition_id}' AND #{SOURCE_FILTER}")}
      SQL
    end

    safe_table_swap(TABLE, NEW_TABLE)
  end

  def create_view(with_traversal_path:)
    execute("DROP VIEW IF EXISTS #{VIEW}")
    execute(<<~SQL)
      CREATE MATERIALIZED VIEW IF NOT EXISTS #{VIEW} TO #{TABLE} AS
      #{select_sql(with_traversal_path)}
    SQL
  end

  def select_sql(with_traversal_path, filter = nil)
    paths, group_paths =
      if with_traversal_path
        ['e.traversal_path AS traversal_path, any(e.namespace_path) AS namespace_path', 'e.traversal_path']
      else
        ['e.namespace_path AS namespace_path', 'e.namespace_path']
      end

    <<~SQL
      SELECT
        e.user_id AS user_id,
        #{paths},
        JSONExtractUInt(e.extras, 'project_id') AS project_id,
        JSONExtractUInt(e.extras, 'session_id') AS session_id,
        JSONExtractString(e.extras, 'flow_type') AS flow_type,
        JSONExtractString(e.extras, 'environment') AS environment,
        toYear(e.timestamp) AS session_year,
        anyIfState(toNullable(e.timestamp), e.event = 8) AS created_event_at,
        anyIfState(toNullable(e.timestamp), e.event = 9) AS started_event_at,
        anyIfState(toNullable(e.timestamp), e.event = 19) AS finished_event_at,
        anyIfState(toNullable(e.timestamp), e.event = 20) AS dropped_event_at,
        anyIfState(toNullable(e.timestamp), e.event = 21) AS stopped_event_at,
        anyIfState(toNullable(e.timestamp), e.event = 22) AS resumed_event_at
      FROM ai_usage_events AS e
      WHERE e.event IN (8, 9, 19, 20, 21, 22) AND JSONExtractString(e.extras, 'session_id') != ''
        #{"AND #{filter}" if filter}
      GROUP BY #{group_paths}, e.user_id, session_id, flow_type, project_id, environment, session_year
    SQL
  end

  def column_names(with_traversal_path)
    [
      'user_id', ('traversal_path' if with_traversal_path), 'namespace_path', 'project_id', 'session_id',
      'flow_type', 'environment', 'session_year', 'created_event_at', 'started_event_at', 'finished_event_at',
      'dropped_event_at', 'stopped_event_at', 'resumed_event_at'
    ].compact.join(', ')
  end

  def create_table_sql(with_traversal_path)
    paths, order_by =
      if with_traversal_path
        [
          "traversal_path String DEFAULT '0/' CODEC(ZSTD(3)), namespace_path #{NAMESPACE_PATH_TYPE},",
          'traversal_path, user_id, session_id, flow_type, project_id, environment'
        ]
      else
        # The original key (namespace_path, user_id, session_id, flow_type) is invalid on ClickHouse 26.7+.
        ['namespace_path String,', 'namespace_path, user_id, session_id, flow_type, project_id, environment']
      end

    <<~SQL
      CREATE TABLE IF NOT EXISTS #{NEW_TABLE}
      (
        user_id UInt64,
        #{paths}
        project_id UInt64,
        session_id UInt64,
        flow_type String,
        environment String,
        session_year UInt16,
        created_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8),
        started_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8),
        finished_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8),
        dropped_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8),
        stopped_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8),
        resumed_event_at AggregateFunction(anyIf, Nullable(DateTime64(6, 'UTC')), UInt8)
      )
      ENGINE = AggregatingMergeTree
      PARTITION BY session_year
      ORDER BY (#{order_by})
    SQL
  end

  def source_partition_ids
    connection
      .select('SELECT DISTINCT _partition_id AS partition_id FROM ai_usage_events ORDER BY partition_id')
      .pluck('partition_id')
  end

  def column_type(column)
    query = ClickHouse::Client::Query.new(
      raw_query: <<~SQL,
        SELECT type FROM system.columns
        WHERE database = {database:String} AND table = {table:String} AND name = {column:String}
      SQL
      placeholders: { database: connection.database_name, table: TABLE, column: column }
    )

    connection.select(query).first&.fetch('type')
  end
end
