# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Analytics::Aggregation::ClickHouse::ExactMatchFilter, :click_house,
  feature_category: :value_stream_management do
  include_context 'with agent_platform_sessions ClickHouse aggregation engine'

  let(:engine_definition) do
    Gitlab::Analytics::Aggregation::ClickHouse::Engine.build do
      self.table_name = 'agent_platform_sessions'

      metrics do
        count
      end

      filters do
        exact_match :session_id, :integer
        exact_match :created_event_at, :integer, -> { sql('anyIfMerge(created_event_at)') }, merge_column: true
        exact_match :finished_event_at, :integer, -> { sql('anyIfMerge(finished_event_at)') }, merge_column: true
      end
    end
  end

  it 'applies single value filter' do
    request = Gitlab::Analytics::Aggregation::Request.new(
      filters: [{ identifier: :session_id, values: [1] }],
      metrics: [{ identifier: :total_count }]
    )

    expect(engine).to execute_aggregation(request).and_return([
      { total_count: 1 }
    ])
  end

  it 'applies single value filter for merge columns' do
    request = Gitlab::Analytics::Aggregation::Request.new(
      filters: [{ identifier: :created_event_at, values: ['2025-03-01 00:00:00'] }],
      metrics: [{ identifier: :total_count }]
    )

    expect(engine).to execute_aggregation(request).and_return([
      { total_count: 1 }
    ])
  end

  it 'applies multiple values filter' do
    request = Gitlab::Analytics::Aggregation::Request.new(
      filters: [{ identifier: :session_id, values: [1, 2] }],
      metrics: [{ identifier: :total_count }]
    )

    expect(engine).to execute_aggregation(request).and_return([
      { total_count: 2 }
    ])
  end

  describe 'validation of nil' do
    def build_filter(definition, values)
      Gitlab::Analytics::Aggregation::QueryPlan::Filter.new(
        definition, { identifier: definition.identifier, values: values }, query_plan: nil
      )
    end

    it 'rejects nil when `in:` does not list it' do
      filter = build_filter(described_class.new(:status, :string, in: %w[finished failed]), ['finished', nil])

      expect(filter).not_to be_valid
      expect(filter.errors.to_a).to contain_exactly('Invalid values for filter `status`: null')
    end

    it 'accepts nil when `in:` lists it' do
      definition = described_class.new(:status, :string, in: ['finished', 'failed', nil])

      expect(build_filter(definition, ['finished', nil])).to be_valid
    end
  end

  context 'with a nil value' do
    # session3 has no finished_event_at.
    it 'keeps only rows where the column is NULL for a nil value' do
      request = Gitlab::Analytics::Aggregation::Request.new(
        filters: [{ identifier: :finished_event_at, values: [nil] }],
        metrics: [{ identifier: :total_count }]
      )

      expect(engine).to execute_aggregation(request).and_return([
        { total_count: 1 }
      ])
    end

    it 'keeps rows matching the values or NULL' do
      request = Gitlab::Analytics::Aggregation::Request.new(
        filters: [{ identifier: :finished_event_at, values: ['2025-03-01 00:10:00', nil] }],
        metrics: [{ identifier: :total_count }]
      )

      expect(engine).to execute_aggregation(request).and_return([
        { total_count: 2 }
      ])
    end

    it 'matches values as before when no nil is given' do
      request = Gitlab::Analytics::Aggregation::Request.new(
        filters: [{ identifier: :finished_event_at, values: ['2025-03-01 00:10:00'] }],
        metrics: [{ identifier: :total_count }]
      )

      expect(engine).to execute_aggregation(request).and_return([
        { total_count: 1 }
      ])
    end
  end
end
