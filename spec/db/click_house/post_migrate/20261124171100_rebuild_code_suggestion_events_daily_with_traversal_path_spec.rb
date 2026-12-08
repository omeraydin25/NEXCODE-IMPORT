# frozen_string_literal: true

require 'spec_helper'

require Rails.root.join(
  'db/click_house/post_migrate/main/20261124171100_rebuild_code_suggestion_events_daily_with_traversal_path.rb'
)

RSpec.describe RebuildCodeSuggestionEventsDailyWithTraversalPath, :click_house, feature_category: :value_stream_management do
  let(:connection) { ::ClickHouse::Connection.new(:main) }
  let(:migration) { described_class.new(connection) }

  def insert_event(namespace_path:, traversal_path:, event: 2, second: 0)
    connection.execute(<<~SQL)
      INSERT INTO ai_usage_events (user_id, event, timestamp, namespace_path, traversal_path, extras)
      VALUES (1, #{event}, toDateTime64('2026-06-01 10:00:0#{second}', 6, 'UTC'), '#{namespace_path}', '#{traversal_path}',
        '{"ide_name":"vscode","language":"ruby","suggestion_size":3}')
    SQL
  end

  def totals_by_path
    connection.select(<<~SQL).map { |row| row.values_at('traversal_path', 'namespace_path', 'occurrences', 'size') }
      SELECT traversal_path, namespace_path, sum(occurrences) AS occurrences, sum(suggestions_size_sum) AS size
      FROM code_suggestion_events_daily
      GROUP BY traversal_path, namespace_path
      ORDER BY traversal_path, namespace_path
    SQL
  end

  def sorting_key
    connection.select(<<~SQL).first['sorting_key']
      SELECT sorting_key FROM system.tables
      WHERE database = currentDatabase() AND name = 'code_suggestion_events_daily'
    SQL
  end

  before do
    migration.down

    2.times { |second| insert_event(namespace_path: '9/42/', traversal_path: '1/9/42/', second: second) }
    insert_event(namespace_path: '9/42/', traversal_path: '1/9/42/', event: 6)
    insert_event(namespace_path: '7/8/', traversal_path: '0/')
  end

  after do
    migration.up
  end

  it 'rebuilds the table from ai_usage_events with traversal_path leading the sorting key' do
    migration.up

    expect(sorting_key).to eq('traversal_path, date, user_id, event, ide_name, language')
    expect(totals_by_path).to eq([['1/9/42/', '9/42/', 2, 6]])
  end

  it 'writes traversal_path for new events' do
    migration.up
    insert_event(namespace_path: '5/6/', traversal_path: '1/5/6/')

    expect(totals_by_path).to include(['1/5/6/', '5/6/', 1, 3])
  end

  it 'is idempotent' do
    2.times { migration.up }

    expect(totals_by_path).to eq([['1/9/42/', '9/42/', 2, 6]])
  end

  it 'restores the previous layout on down' do
    expect(sorting_key).to eq('namespace_path, date, user_id, event, ide_name, language')
  end
end
