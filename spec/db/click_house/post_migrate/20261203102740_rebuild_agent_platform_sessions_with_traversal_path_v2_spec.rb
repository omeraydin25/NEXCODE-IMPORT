# frozen_string_literal: true

require 'spec_helper'

require Rails.root.join(
  'db/click_house/post_migrate/main/20261203102740_rebuild_agent_platform_sessions_with_traversal_path_v2.rb'
)

RSpec.describe RebuildAgentPlatformSessionsWithTraversalPathV2, :click_house,
  feature_category: :value_stream_management do
  let(:connection) { ::ClickHouse::Connection.new(:main) }
  let(:migration) { described_class.new(connection) }

  def insert_event(session_id:, event:, namespace_path:, traversal_path:)
    connection.execute(<<~SQL)
      INSERT INTO ai_usage_events (user_id, event, timestamp, namespace_path, traversal_path, extras)
      VALUES (1, #{event}, toDateTime64('2026-06-01 10:00:00', 6, 'UTC'), '#{namespace_path}', '#{traversal_path}',
        '{"project_id":5,"session_id":#{session_id},"flow_type":"chat","environment":""}')
    SQL
  end

  def sessions
    connection.select(<<~SQL).map { |row| row.values_at('session_id', 'traversal_path', 'namespace_path', 'finished') }
      SELECT session_id, traversal_path, any(namespace_path) AS namespace_path,
        isNotNull(anyIfMerge(finished_event_at)) AS finished
      FROM agent_platform_sessions
      GROUP BY session_id, traversal_path
      ORDER BY session_id
    SQL
  end

  def table_layout
    connection.select(<<~SQL).first.values_at('sorting_key', 'namespace_path_type')
      SELECT t.sorting_key AS sorting_key, c.type AS namespace_path_type
      FROM system.tables AS t
      INNER JOIN system.columns AS c ON c.database = t.database AND c.table = t.name
      WHERE t.database = currentDatabase() AND t.name = 'agent_platform_sessions' AND c.name = 'namespace_path'
    SQL
  end

  before do
    migration.down

    insert_event(session_id: 1, event: 8, namespace_path: '9/42/', traversal_path: '1/9/42/')
    insert_event(session_id: 1, event: 19, namespace_path: '9/42/', traversal_path: '1/9/42/')
    insert_event(session_id: 2, event: 8, namespace_path: '7/8/', traversal_path: '0/')
  end

  after do
    migration.up
  end

  it 'rebuilds the table from ai_usage_events with traversal_path leading the sorting key' do
    migration.up

    expect(table_layout).to eq(
      [
        'traversal_path, user_id, session_id, flow_type, project_id, environment',
        'SimpleAggregateFunction(any, String)'
      ]
    )
    expect(sessions).to eq([[1, '1/9/42/', '9/42/', 1]])
  end

  it 'writes traversal_path for new events' do
    migration.up
    insert_event(session_id: 3, event: 8, namespace_path: '5/6/', traversal_path: '1/5/6/')

    expect(sessions).to include([3, '1/5/6/', '5/6/', 0])
  end

  it 'is idempotent' do
    2.times { migration.up }

    expect(sessions).to eq([[1, '1/9/42/', '9/42/', 1]])
  end

  it 'restores the namespace_path layout on down' do
    expect(table_layout).to eq(
      ['namespace_path, user_id, session_id, flow_type, project_id, environment', 'String']
    )
  end
end
