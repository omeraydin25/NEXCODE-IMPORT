# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AggregationEngines::Pipelines, :click_house, time_travel_to: '2026-01-30',
  type: :aggregation_engine,
  feature_category: :pipeline_composition do
  let(:engine) { described_class.new(context: engine_context) }
  let(:engine_context) { { scope: ClickHouse::Client::QueryBuilder.new(described_class.table_name) } }

  let_it_be(:project1) { create(:project) }
  let_it_be(:project2) { create(:project) }

  let(:sources) { ::Enums::Ci::Pipeline.sources }

  before do
    clickhouse_fixture(:siphon_p_ci_pipelines, pipelines_data.map do |pipeline|
      pipeline.reverse_merge(
        partition_id: 100,
        project_id: (pipeline[:project] || project1).id,
        traversal_path: (pipeline[:project] || project1).project_namespace.traversal_path(with_organization: true).to_s,
        source: sources[:push],
        ref: 'main',
        finished_at: pipeline[:started_at] && (pipeline[:started_at] + pipeline.fetch(:duration, 0).seconds),
        _siphon_replicated_at: Time.current,
        _siphon_deleted: false
      ).except(:project)
    end)
  end

  describe '.prepare_base_aggregation_scope' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project_in_group) { create(:project, group: group) }
    let_it_be(:project_in_subgroup) { create(:project, group: subgroup) }
    let_it_be(:other_project) { create(:project) }

    let(:pipelines_data) do
      [
        { id: 1, project: project_in_group,    status: 'success', duration: 60, started_at: 10.days.ago },
        { id: 2, project: project_in_subgroup, status: 'success', duration: 60, started_at: 10.days.ago },
        { id: 3, project: other_project,       status: 'success', duration: 60, started_at: 10.days.ago }
      ]
    end

    subject(:result) do
      scope = described_class.prepare_base_aggregation_scope(send(scope_key))
      ClickHouse::Client.select(scope, :main)
    end

    where(:scope_key, :expected_ids) do
      [
        [:project_in_group,    [1]],
        [:group,               [1, 2]],
        [:subgroup,            [2]],
        [:other_project,       [3]]
      ]
    end

    with_them do
      it 'returns records scoped to the provided context object' do
        expect(result.map { |r| r['id'] }).to match_array(expected_ids)
      end
    end

    context 'with multiple scope objects' do
      it 'combines the scopes with OR' do
        scope = described_class.prepare_base_aggregation_scope([subgroup, other_project])
        result = ClickHouse::Client.select(scope, :main)

        expect(result.map { |r| r['id'] }).to match_array([2, 3])
      end
    end

    context 'with no scope objects' do
      it 'raises an ArgumentError' do
        expect { described_class.prepare_base_aggregation_scope([]) }.to raise_error(ArgumentError)
      end
    end
  end

  describe 'dimensions' do
    describe 'status' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, started_at: 10.days.ago },
          { id: 3, status: 'failed',  duration: 50,  started_at: 10.days.ago }
        ]
      end

      it 'groups pipelines by status' do
        request = {
          dimensions: [{ identifier: :status }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { status: 'success', total_count: 2 },
          { status: 'failed',  total_count: 1 }
        ]))
      end
    end

    describe 'source' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, source: sources[:push],     started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, source: sources[:schedule], started_at: 10.days.ago }
        ]
      end

      it 'groups pipelines by source and returns string names' do
        request = {
          dimensions: [{ identifier: :source }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { source: 'push',     total_count: 1 },
          { source: 'schedule', total_count: 1 }
        ]))
      end
    end

    describe 'ref' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, ref: 'main',    started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, ref: 'develop', started_at: 10.days.ago }
        ]
      end

      it 'groups pipelines by ref' do
        request = {
          dimensions: [{ identifier: :ref }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { ref: 'main',    total_count: 1 },
          { ref: 'develop', total_count: 1 }
        ]))
      end
    end

    describe 'project_id' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, project: project1, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, project: project1, started_at: 10.days.ago },
          { id: 3, status: 'failed',  duration: 50,  project: project2, started_at: 10.days.ago }
        ]
      end

      it 'groups pipelines by project_id' do
        request = {
          dimensions: [{ identifier: :project_id }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { project_id: project1.id, total_count: 2 },
          { project_id: project2.id, total_count: 1 }
        ]))
      end
    end

    describe 'user_id' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, user_id: 1,   started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, user_id: 1,   started_at: 10.days.ago },
          { id: 3, status: 'failed',  duration: 50,  user_id: 2,   started_at: 10.days.ago },
          { id: 4, status: 'success', duration: 30,  user_id: nil, started_at: 10.days.ago }
        ]
      end

      it 'groups pipelines by user_id' do
        request = {
          dimensions: [{ identifier: :user_id }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { user_id: 1,   total_count: 2 },
          { user_id: 2,   total_count: 1 },
          { user_id: nil, total_count: 1 }
        ]))
      end

      it 'groups pipelines by user_id with user request' do
        request = {
          dimensions: [{ identifier: :user }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { user_id: 1,   total_count: 2 },
          { user_id: 2,   total_count: 1 },
          { user_id: nil, total_count: 1 }
        ]))
      end
    end

    describe 'started_at' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, started_at: 10.days.ago },
          { id: 3, status: 'success', duration: 50,  started_at: 100.days.ago }
        ]
      end

      it 'groups pipelines by monthly buckets by default' do
        request = {
          dimensions: [{ identifier: :started_at }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { started_at: 10.days.ago.beginning_of_month,  total_count: 2 },
          { started_at: 100.days.ago.beginning_of_month, total_count: 1 }
        ]))
      end

      it 'groups pipelines by weekly buckets' do
        request = {
          dimensions: [{ identifier: :started_at, parameters: { granularity: 'weekly' } }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { started_at_granularity_weekly: 10.days.ago.beginning_of_week,  total_count: 2 },
          { started_at_granularity_weekly: 100.days.ago.beginning_of_week, total_count: 1 }
        ]))
      end
    end

    describe 'finished_at' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, started_at: 10.days.ago },
          { id: 3, status: 'success', duration: 50,  started_at: 100.days.ago }
        ]
      end

      it 'groups pipelines by monthly buckets by default' do
        request = {
          dimensions: [{ identifier: :finished_at }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { finished_at: 10.days.ago.beginning_of_month,  total_count: 2 },
          { finished_at: 100.days.ago.beginning_of_month, total_count: 1 }
        ]))
      end
    end
  end

  describe 'metrics' do
    describe 'total_count' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success',  duration: 100, source: sources[:push],     started_at: 10.days.ago },
          { id: 2, status: 'failed',   duration: 50,  source: sources[:schedule], started_at: 10.days.ago },
          { id: 3, status: 'canceled', duration: 30,  source: sources[:schedule], started_at: 10.days.ago }
        ]
      end

      it 'counts total pipelines' do
        request = { metrics: [{ identifier: :total_count }] }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 3 }])
      end

      it 'counts pipelines with the given source' do
        request = { metrics: [{ identifier: :total_count, parameters: { source: 'schedule' } }] }

        expect(engine).to execute_aggregation(request).and_return([{ total_count_source_schedule: 2 }])
      end

      it 'treats multiple sources as OR' do
        request = { metrics: [{ identifier: :total_count, parameters: { source: %w[push schedule] } }] }

        expect(engine).to execute_aggregation(request).and_return([{ total_count_source_push_schedule: 3 }])
      end

      it 'counts total and filtered pipelines in a single request' do
        request = {
          metrics: [
            { identifier: :total_count },
            { identifier: :total_count, parameters: { source: 'push' } }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([
          { total_count: 3, total_count_source_push: 1 }
        ])
      end

      it 'returns an error when source is not a known source' do
        request = { metrics: [{ identifier: :total_count, parameters: { source: 'nonexistent' } }] }

        expect(engine).to execute_aggregation(request).with_errors(array_including(
          a_string_matching(/Invalid values for parameter `source` of `total_count`: nonexistent/)
        ))
      end

      it 'returns an error for unknown, which is stored as NULL' do
        request = { metrics: [{ identifier: :total_count, parameters: { source: 'unknown' } }] }

        expect(engine).to execute_aggregation(request).with_errors(array_including(
          a_string_matching(/Invalid values for parameter `source` of `total_count`: unknown/)
        ))
      end

      it 'counts pipelines with the given status' do
        request = { metrics: [{ identifier: :total_count, parameters: { status: 'failed' } }] }

        expect(engine).to execute_aggregation(request).and_return([{ total_count_status_failed: 1 }])
      end

      it 'combines source and status conditions with AND' do
        request = {
          metrics: [
            { identifier: :total_count, parameters: { source: 'schedule', status: 'canceled' } }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count_source_schedule_status_canceled: 1 }])
      end

      it 'returns an error when status is not a known status' do
        request = { metrics: [{ identifier: :total_count, parameters: { status: 'nonexistent' } }] }

        expect(engine).to execute_aggregation(request).with_errors(array_including(
          a_string_matching(/Invalid values for parameter `status` of `total_count`: nonexistent/)
        ))
      end
    end

    describe 'duration_quantile' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, started_at: 10.days.ago },
          { id: 3, status: 'success', duration: 300, started_at: 10.days.ago }
        ]
      end

      it 'calculates duration quantile' do
        request = {
          metrics: [{ identifier: :duration_quantile, parameters: { quantile: 0.5 } }]
        }

        expect(engine).to execute_aggregation(request).and_return([
          { duration_quantile_d2cba: 200.0 }
        ])
      end
    end

    describe 'duration measurement' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success', duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success', duration: 200, started_at: 10.days.ago },
          { id: 3, status: 'success', duration: 300, started_at: 10.days.ago }
        ]
      end

      it 'calculates all measurement aggregates in one request' do
        request = {
          metrics: [
            { identifier: :"duration.min" },
            { identifier: :"duration.max" },
            { identifier: :"duration.mean" },
            { identifier: :"duration.quantile", parameters: { quantile: 0.5 } },
            { identifier: :"duration.sum" }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([
          {
            duration__min: 100,
            duration__max: 300,
            duration__mean: 200.0,
            duration__quantile_d2cba: 200.0,
            duration__sum: 600
          }
        ])
      end
    end

    describe 'outcome_rate' do
      let(:pipelines_data) do
        [
          { id: 1, status: 'success',  duration: 100, started_at: 10.days.ago },
          { id: 2, status: 'success',  duration: 100, started_at: 10.days.ago },
          { id: 3, status: 'failed',   duration: 50,  started_at: 10.days.ago },
          { id: 4, status: 'canceled', duration: 30,  started_at: 10.days.ago }
        ]
      end

      it 'calculates rate for a single status among completed pipelines' do
        request = { metrics: [{ identifier: :outcome_rate, parameters: { status: ['failed'] } }] }

        expect(engine).to execute_aggregation(request).and_return([{ outcome_rate_failed: 0.25 }])
      end

      it 'treats multiple statuses as OR, not AND' do
        request = { metrics: [{ identifier: :outcome_rate, parameters: { status: %w[failed canceled] } }] }

        expect(engine).to execute_aggregation(request).and_return([{ outcome_rate_failed_canceled: 0.5 }])
      end

      it 'excludes non-completed pipelines from the denominator' do
        request = { metrics: [{ identifier: :outcome_rate, parameters: { status: ['success'] } }] }

        expect(engine).to execute_aggregation(request).and_return([{ outcome_rate_success: 0.5 }])
      end

      it 'returns an error when status is not a completed status' do
        request = { metrics: [{ identifier: :outcome_rate, parameters: { status: ['running'] } }] }

        expect(engine).to execute_aggregation(request).with_errors(array_including(
          a_string_matching(/Invalid values for parameter `status` of `outcome_rate`: running/)
        ))
      end

      it 'returns zero rate when no status parameter is provided' do
        request = { metrics: [{ identifier: :outcome_rate }] }

        expect(engine).to execute_aggregation(request).and_return([{ outcome_rate: 0.0 }])
      end
    end
  end

  describe 'filters' do
    let(:pipelines_data) do
      [
        { id: 1, status: 'success',  duration: 100, source: sources[:push],     ref: 'main',    user_id: 1,
          started_at: 10.days.ago },
        { id: 2, status: 'failed',   duration: 50,  source: sources[:schedule], ref: 'develop', user_id: 1,
          started_at: 100.days.ago },
        { id: 3, status: 'canceled', duration: 30,  source: sources[:push],     ref: 'main',    user_id: 2,
          started_at: 10.days.ago }
      ]
    end

    describe 'status' do
      it 'filters by status' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :status, values: 'success' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end
    end

    describe 'source' do
      it 'filters by source name' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source, values: 'push' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'ref' do
      it 'filters by ref' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :ref, values: 'main' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'user_id' do
      it 'filters by single user Global ID' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :user_id, values: 'gid://gitlab/User/1' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end

      it 'filters by multiple user Global IDs' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :user_id, values: %w[gid://gitlab/User/1 gid://gitlab/User/2] }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 3 }])
      end
    end

    describe 'started_at' do
      it 'filters by started_at range' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :started_at, values: (30.days.ago..) }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'finished_at' do
      it 'filters by finished_at range' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :finished_at, values: (30.days.ago..) }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'status_not' do
      it 'excludes the given status' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :status_not, values: 'success' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'source_not' do
      it 'excludes the given source name' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source_not, values: 'push' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end

      context 'with a pipeline that has no source' do
        let(:pipelines_data) do
          [
            { id: 1, status: 'success', duration: 100, source: sources[:push],     ref: 'main',
              user_id: 1, started_at: 10.days.ago },
            { id: 2, status: 'success', duration: 100, source: sources[:schedule], ref: 'main',
              user_id: 1, started_at: 10.days.ago },
            { id: 3, status: 'success', duration: 100, source: nil,                ref: 'main',
              user_id: 1, started_at: 10.days.ago }
          ]
        end

        it 'also excludes rows where the column is NULL' do
          request = {
            metrics: [{ identifier: :total_count }],
            filters: [{ identifier: :source_not, values: 'push' }]
          }

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end
    end

    describe 'ref_not' do
      it 'excludes the given ref' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :ref_not, values: 'main' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end

      context 'with a pipeline that has no ref' do
        let(:pipelines_data) do
          [
            { id: 1, status: 'success', duration: 100, source: sources[:push], ref: 'main',
              user_id: 1, started_at: 10.days.ago },
            { id: 2, status: 'success', duration: 100, source: sources[:push], ref: 'develop',
              user_id: 1, started_at: 10.days.ago },
            { id: 3, status: 'success', duration: 100, source: sources[:push], ref: nil,
              user_id: 1, started_at: 10.days.ago }
          ]
        end

        it 'also excludes rows where the column is NULL' do
          request = {
            metrics: [{ identifier: :total_count }],
            filters: [{ identifier: :ref_not, values: 'main' }]
          }

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end
    end

    describe 'user_id_not' do
      it 'excludes the given user Global ID' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :user_id_not, values: 'gid://gitlab/User/1' }]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end

      context 'with a pipeline that has no user' do
        let(:pipelines_data) do
          [
            { id: 1, status: 'success', duration: 10, user_id: 1,   started_at: 10.days.ago },
            { id: 2, status: 'success', duration: 20, user_id: 2,   started_at: 10.days.ago },
            { id: 3, status: 'success', duration: 30, user_id: nil, started_at: 10.days.ago }
          ]
        end

        it 'also excludes rows where the column is NULL' do
          request = {
            metrics: [{ identifier: :total_count }],
            filters: [{ identifier: :user_id_not, values: 'gid://gitlab/User/1' }]
          }

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end
    end

    describe 'an unrecognized source' do
      it 'is rejected by the source filter' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source, values: %w[push not_a_real_source] }]
        }

        expect(engine).to execute_aggregation(request)
          .with_errors(['Invalid values for filter `source`: not_a_real_source'])
      end

      it 'is rejected by the source_not filter' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source_not, values: 'not_a_real_source' }]
        }

        expect(engine).to execute_aggregation(request)
          .with_errors(['Invalid values for filter `source_not`: not_a_real_source'])
      end

      it 'rejects unknown, which is stored as NULL' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source_not, values: 'unknown' }]
        }

        expect(engine).to execute_aggregation(request)
          .with_errors(['Invalid values for filter `source_not`: unknown'])
      end

      it 'rejects null in the source filter' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source, values: [nil] }]
        }

        expect(engine).to execute_aggregation(request)
          .with_errors(['Invalid values for filter `source`: null'])
      end

      it 'rejects null in the source_not filter' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :source_not, values: [nil] }]
        }

        expect(engine).to execute_aggregation(request)
          .with_errors(['Invalid values for filter `source_not`: null'])
      end
    end

    describe 'combining a positive and a negative filter' do
      it 'applies both conditions' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [
            { identifier: :ref, values: 'main' },
            { identifier: :status_not, values: 'canceled' }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end
    end

    describe 'grouping by a column that is also excluded' do
      it 'omits the excluded values from the groups' do
        request = {
          dimensions: [{ identifier: :status }],
          metrics: [{ identifier: :total_count }],
          filters: [{ identifier: :status_not, values: 'success' }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { status: 'failed',   total_count: 1 },
          { status: 'canceled', total_count: 1 }
        ]))
      end
    end

    describe 'combining two negative filters on different columns' do
      it 'applies both exclusions' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [
            { identifier: :status_not, values: 'success' },
            { identifier: :ref_not, values: 'develop' }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end
    end

    describe 'combining a negative filter with a range filter' do
      it 'applies both conditions' do
        request = {
          metrics: [{ identifier: :total_count }],
          filters: [
            { identifier: :status_not, values: 'success' },
            { identifier: :started_at, values: (30.days.ago..) }
          ]
        }

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end
    end
  end

  describe 'comprehensive test with all metrics, dimensions, and filters combined' do
    let(:pipelines_data) do
      [
        { id: 1, status: 'success',  duration: 100, source: sources[:push],     ref: 'main',
          started_at: 10.days.ago },
        { id: 2, status: 'success',  duration: 200, source: sources[:push],     ref: 'main',
          started_at: 10.days.ago },
        { id: 3, status: 'failed',   duration: 50,  source: sources[:push],     ref: 'main',
          started_at: 10.days.ago },
        { id: 4, status: 'canceled', duration: 30,  source: sources[:push],     ref: 'main',
          started_at: 10.days.ago },
        { id: 5, status: 'success',  duration: 150, source: sources[:schedule], ref: 'main',
          started_at: 50.days.ago },
        { id: 6, status: 'skipped',  duration: 0,   source: sources[:push],     ref: 'develop',
          started_at: 10.days.ago }
      ]
    end

    it 'returns correct aggregated results when dimensions, metrics, and filters are combined' do
      request = {
        dimensions: [
          { identifier: :status },
          { identifier: :started_at }
        ],
        metrics: [
          { identifier: :total_count },
          { identifier: :duration_quantile },
          { identifier: :outcome_rate, parameters: { status: ['success'] } }
        ],
        filters: [
          { identifier: :source,     values: 'push' },
          { identifier: :started_at, values: (60.days.ago..) },
          { identifier: :finished_at, values: (..Time.current) }
        ],
        order: [
          { identifier: :status,     direction: :asc },
          { identifier: :started_at, direction: :asc }
        ]
      }

      expect(engine).to execute_aggregation(request).and_return([
        {
          status: 'canceled',
          started_at: 10.days.ago.beginning_of_month,
          total_count: 1,
          duration_quantile: 30.0,
          outcome_rate_success: 0.0
        },
        {
          status: 'failed',
          started_at: 10.days.ago.beginning_of_month,
          total_count: 1,
          duration_quantile: 50.0,
          outcome_rate_success: 0.0
        },
        {
          status: 'skipped',
          started_at: 10.days.ago.beginning_of_month,
          total_count: 1,
          duration_quantile: 0.0,
          outcome_rate_success: 0.0
        },
        {
          status: 'success',
          started_at: 10.days.ago.beginning_of_month,
          total_count: 2,
          duration_quantile: 150.0,
          outcome_rate_success: 1.0
        }
      ])
    end
  end
end
