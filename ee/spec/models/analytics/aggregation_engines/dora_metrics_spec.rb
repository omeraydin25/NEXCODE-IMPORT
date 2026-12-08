# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::AggregationEngines::DoraMetrics, :click_house, time_travel_to: '2026-01-30',
  type: :aggregation_engine,
  feature_category: :dora_metrics do
  let(:engine) { described_class.new(context: engine_context) }
  let(:engine_context) { { scope: ClickHouse::Client::QueryBuilder.new(described_class.table_name) } }

  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project_in_group) { create(:project, group: group) }
  let_it_be(:project_in_subgroup) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project) }

  let(:total_count_request) { { metrics: [{ identifier: :total_count }] } }
  let(:daily_metrics_data) { [{ id: 1 }] }
  let(:environments_data) { [] }

  def traversal_path_for(project)
    project.project_namespace.traversal_path(with_organization: true).to_s
  end

  before do
    clickhouse_fixture(:siphon_dora_daily_metrics, daily_metrics_data.map do |row|
      project = row[:project] || project_in_group

      row.reverse_merge(
        project_id: project.id,
        environment_id: 1,
        date: 10.days.ago.to_date,
        deployment_frequency: 1,
        traversal_path: traversal_path_for(project),
        _siphon_replicated_at: 10.days.ago,
        _siphon_deleted: false
      ).except(:project)
    end)

    next if environments_data.empty?

    clickhouse_fixture(:siphon_environments, environments_data.map do |row|
      project = row[:project] || project_in_group

      row.reverse_merge(
        project_id: project.id,
        name: "environment-#{row[:id]}",
        slug: "environment-#{row[:id]}",
        tier: Environment.tiers[:production],
        traversal_path: traversal_path_for(project),
        _siphon_replicated_at: 10.days.ago,
        _siphon_deleted: false
      ).except(:project)
    end)
  end

  describe '.prepare_base_aggregation_scope' do
    let(:daily_metrics_data) do
      [
        { id: 1, project: project_in_group },
        { id: 2, project: project_in_subgroup },
        { id: 3, project: other_project }
      ]
    end

    subject(:result) do
      scope = described_class.prepare_base_aggregation_scope(send(scope_key))
      ClickHouse::Client.select(scope, :main)
    end

    where(:scope_key, :expected_ids) do
      [
        [:project_in_group, [1]],
        [:group,            [1, 2]],
        [:subgroup,         [2]],
        [:other_project,    [3]]
      ]
    end

    with_them do
      it 'returns records scoped to the provided context object' do
        expect(result.pluck('id')).to match_array(expected_ids)
      end
    end

    context 'with multiple scope objects' do
      it 'combines the scopes with OR' do
        scope = described_class.prepare_base_aggregation_scope([subgroup, other_project])

        expect(ClickHouse::Client.select(scope, :main).pluck('id')).to match_array([2, 3])
      end
    end

    context 'with no scope objects' do
      it 'raises an ArgumentError' do
        expect { described_class.prepare_base_aggregation_scope([]) }.to raise_error(ArgumentError)
      end
    end
  end

  describe 'versioning' do
    it 'deduplicates by the table primary key' do
      expect(described_class.table_primary_key).to eq(%w[traversal_path date environment_id id])
      expect(described_class.versioning_config)
        .to eq(column: '_siphon_replicated_at', deleted_marker: '_siphon_deleted')
    end

    context 'when a row was updated' do
      let(:daily_metrics_data) do
        [
          { id: 1, deployment_frequency: 1, _siphon_replicated_at: 10.days.ago },
          { id: 1, deployment_frequency: 3, _siphon_replicated_at: 9.days.ago },
          { id: 2, environment_id: 2, _siphon_replicated_at: 10.days.ago }
        ]
      end

      it 'counts each row once' do
        expect(engine).to execute_aggregation(total_count_request).and_return([{ total_count: 2 }])
      end
    end

    context 'when the latest version of a row is deleted' do
      let(:daily_metrics_data) do
        [
          { id: 1, _siphon_replicated_at: 10.days.ago },
          { id: 1, _siphon_replicated_at: 9.days.ago, _siphon_deleted: true },
          { id: 2, environment_id: 2, _siphon_replicated_at: 10.days.ago }
        ]
      end

      it 'excludes the deleted row' do
        expect(engine).to execute_aggregation(total_count_request).and_return([{ total_count: 1 }])
      end
    end

    # Siphon reconciles traversal_path changes by marking the row under its old path as deleted.
    context 'when the project moved to another group' do
      let(:old_traversal_path) { other_project.project_namespace.traversal_path(with_organization: true).to_s }

      let(:daily_metrics_data) do
        [
          { id: 1, traversal_path: old_traversal_path, _siphon_replicated_at: 10.days.ago },
          { id: 1, traversal_path: old_traversal_path, _siphon_replicated_at: 9.days.ago, _siphon_deleted: true },
          { id: 1, _siphon_replicated_at: 9.days.ago }
        ]
      end

      it 'counts the row once, under its new path' do
        expect(engine).to execute_aggregation(total_count_request).and_return([{ total_count: 1 }])

        scope = described_class.prepare_base_aggregation_scope(group)
        group_engine = described_class.new(context: { scope: scope })

        expect(group_engine).to execute_aggregation(total_count_request).and_return([{ total_count: 1 }])
      end
    end
  end

  describe 'dimensions' do
    let(:daily_metrics_data) do
      [
        { id: 1, date: 10.days.ago.to_date },
        { id: 2, date: 9.days.ago.to_date },
        { id: 3, environment_id: 2, date: 9.days.ago.to_date },
        { id: 4, environment_id: 3, project: project_in_subgroup, date: 9.days.ago.to_date }
      ]
    end

    describe 'date' do
      it 'groups daily metric rows by date' do
        request = {
          dimensions: [{ identifier: :date, parameters: { granularity: 'daily' } }],
          metrics: [{ identifier: :total_count }]
        }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { date_granularity_daily: 10.days.ago.beginning_of_day, total_count: 1 },
          { date_granularity_daily: 9.days.ago.beginning_of_day, total_count: 3 }
        ]))
      end
    end

    describe 'environment_id' do
      it 'groups daily metric rows by environment' do
        request = { dimensions: [{ identifier: :environment_id }], metrics: [{ identifier: :total_count }] }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { environment_id: 1, total_count: 2 },
          { environment_id: 2, total_count: 1 },
          { environment_id: 3, total_count: 1 }
        ]))
      end
    end

    describe 'project_id' do
      it 'groups daily metric rows by project' do
        request = { dimensions: [{ identifier: :project_id }], metrics: [{ identifier: :total_count }] }

        expect(engine).to execute_aggregation(request).and_return(match_array([
          { project_id: project_in_group.id, total_count: 3 },
          { project_id: project_in_subgroup.id, total_count: 1 }
        ]))
      end

      it 'resolves project IDs to projects through the association finder' do
        association = described_class.dimensions.find { |dimension| dimension.identifier == :project_id }.association

        expect(association[:finder].call([project_in_group.id])).to eq(project_in_group.id => project_in_group)
      end
    end

    describe 'group_id' do
      it 'groups daily metric rows by the group at the requested depth' do
        request = {
          dimensions: [{ identifier: :group_id, parameters: { depth: 2 } }],
          metrics: [{ identifier: :total_count }]
        }

        # A project directly under the top-level group buckets by its project namespace at depth 2.
        expect(engine).to execute_aggregation(request).and_return(match_array([
          { group_id_2: project_in_group.project_namespace_id, total_count: 3 },
          { group_id_2: subgroup.id, total_count: 1 }
        ]))
      end

      it 'resolves group IDs to groups through the association finder' do
        association = described_class.dimensions.find { |dimension| dimension.identifier == :group_id }.association

        expect(association[:finder].call([subgroup.id])).to eq(subgroup.id => subgroup)
      end
    end
  end

  describe 'filters' do
    let(:daily_metrics_data) do
      [
        { id: 1, date: 10.days.ago.to_date },
        { id: 2, date: 9.days.ago.to_date },
        { id: 3, environment_id: 2, date: 9.days.ago.to_date },
        { id: 4, environment_id: 3, project: project_in_subgroup, date: 20.days.ago.to_date }
      ]
    end

    def count_with(*filters)
      { metrics: [{ identifier: :total_count }], filters: filters }
    end

    describe 'environment_id' do
      it 'filters by environment Global IDs' do
        request = count_with({ identifier: :environment_id, values: %w[gid://gitlab/Environment/1] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'environment_id_not' do
      it 'excludes environment Global IDs' do
        request = count_with({ identifier: :environment_id_not, values: %w[gid://gitlab/Environment/1] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
      end
    end

    describe 'project_id' do
      it 'filters by project Global IDs' do
        request = count_with({ identifier: :project_id, values: [project_in_subgroup.to_global_id.to_s] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end
    end

    describe 'project_id_not' do
      it 'excludes project Global IDs' do
        request = count_with({ identifier: :project_id_not, values: [project_in_subgroup.to_global_id.to_s] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 3 }])
      end
    end

    describe 'date' do
      it 'filters by a date range' do
        request = count_with({ identifier: :date, values: (15.days.ago.to_date..9.days.ago.to_date) })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 3 }])
      end
    end

    describe 'environment_tier' do
      let(:engine_context) do
        { scope: described_class.prepare_base_aggregation_scope(group), authorization_resources: [group] }
      end

      let(:environments_data) do
        [
          { id: 1, tier: Environment.tiers[:production] },
          { id: 2, tier: Environment.tiers[:staging] },
          { id: 3, project: project_in_subgroup, tier: Environment.tiers[:production] }
        ]
      end

      it 'filters by one tier' do
        request = count_with({ identifier: :environment_tier, values: %w[staging] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
      end

      it 'filters by many tiers' do
        request = count_with({ identifier: :environment_tier, values: %w[production staging] })

        expect(engine).to execute_aggregation(request).and_return([{ total_count: 4 }])
      end

      it 'rejects an unknown tier' do
        request = count_with({ identifier: :environment_tier, values: %w[live] })

        expect(engine).to execute_aggregation(request).with_errors(
          array_including(a_string_matching(/Invalid values for filter `environment_tier`: live/))
        )
      end

      context 'when the tier of an environment changed' do
        let(:environments_data) do
          [
            { id: 1, tier: Environment.tiers[:production], _siphon_replicated_at: 10.days.ago },
            { id: 1, tier: nil, _siphon_replicated_at: 9.days.ago },
            { id: 2, tier: Environment.tiers[:staging], _siphon_replicated_at: 10.days.ago },
            { id: 2, tier: Environment.tiers[:production], _siphon_replicated_at: 9.days.ago }
          ]
        end

        it 'uses the latest tier, including a NULL one' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end

      context 'when an environment was deleted' do
        let(:environments_data) do
          [
            { id: 1, _siphon_replicated_at: 10.days.ago },
            { id: 1, _siphon_replicated_at: 9.days.ago, _siphon_deleted: true },
            { id: 2 }
          ]
        end

        it 'excludes its rows' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end

      context 'when the environment is outside the requested scope' do
        let(:engine_context) do
          {
            scope: described_class.prepare_base_aggregation_scope(subgroup),
            authorization_resources: [subgroup]
          }
        end

        # Environment 3 is replicated under another project's path, so the scoped subquery can't see it.
        let(:environments_data) { [{ id: 3, project: project_in_group }] }

        it 'only looks up environments under the scope' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 0 }])
        end
      end

      context 'when the source is a project' do
        let(:engine_context) do
          {
            scope: described_class.prepare_base_aggregation_scope(project_in_subgroup),
            authorization_resources: [project_in_subgroup]
          }
        end

        it 'looks up the environments of the project' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 1 }])
        end
      end

      context 'with several sources' do
        let(:sources) { [project_in_group, subgroup] }
        let(:engine_context) do
          { scope: described_class.prepare_base_aggregation_scope(sources), authorization_resources: sources }
        end

        it 'looks up the environments under each source' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 3 }])
        end
      end

      context 'when the source is an organization' do
        let_it_be(:other_organization) { create(:organization) }
        let_it_be(:project_in_other_organization) do
          create(:project, group: create(:group, organization: other_organization))
        end

        let(:engine_context) do
          {
            scope: described_class.prepare_base_aggregation_scope(group.organization),
            authorization_resources: [group.organization]
          }
        end

        let(:daily_metrics_data) do
          [
            { id: 1 },
            { id: 2, environment_id: 3, project: project_in_subgroup },
            { id: 3, environment_id: 4, project: project_in_other_organization }
          ]
        end

        let(:environments_data) do
          [
            { id: 1 },
            { id: 3, project: project_in_subgroup },
            { id: 4, project: project_in_other_organization }
          ]
        end

        it 'filters environments across the organization' do
          request = count_with({ identifier: :environment_tier, values: %w[production] })

          expect(engine).to execute_aggregation(request).and_return([{ total_count: 2 }])
        end
      end

      context 'without authorization resources in the engine context' do
        let(:engine_context) { { scope: described_class.prepare_base_aggregation_scope(group) } }

        it 'raises an ArgumentError' do
          request = Gitlab::Analytics::Aggregation::Request.new(
            **count_with({ identifier: :environment_tier, values: %w[production] })
          )

          expect { engine.execute(request) }.to raise_error(ArgumentError, /authorization_resources/)
        end
      end
    end
  end

  describe 'metrics' do
    describe 'total_count' do
      let(:daily_metrics_data) do
        [
          { id: 1, date: 10.days.ago.to_date },
          { id: 2, date: 9.days.ago.to_date },
          { id: 3, environment_id: 2, date: 9.days.ago.to_date }
        ]
      end

      it 'counts daily metric rows' do
        expect(engine).to execute_aggregation(total_count_request).and_return([{ total_count: 3 }])
      end
    end

    def metric_request(identifier)
      { metrics: [{ identifier: identifier }] }
    end

    def rows_with(*values)
      values.each_with_index.map { |row, index| row.merge(id: index + 1, environment_id: index + 1) }
    end

    describe 'deployment_count_sum' do
      let(:daily_metrics_data) do
        rows_with({ deployment_frequency: 3 }, { deployment_frequency: 2 }, { deployment_frequency: nil })
      end

      it 'sums the daily deployment counts' do
        expect(engine).to execute_aggregation(metric_request(:deployment_count_sum))
          .and_return([{ deployment_count_sum: 5 }])
      end
    end

    describe 'deployment_frequency' do
      def frequency_request(range: nil, granularity: nil)
        {
          dimensions: granularity ? [{ identifier: :date, parameters: { granularity: granularity } }] : [],
          metrics: [{ identifier: :deployment_frequency }],
          filters: range ? [{ identifier: :date, values: range }] : []
        }
      end

      def month(year, month)
        Date.new(year, month, 1).in_time_zone
      end

      context 'without a date bucket' do
        let(:daily_metrics_data) do
          rows_with({ deployment_frequency: 3, date: Date.new(2026, 1, 20) },
            { deployment_frequency: 2, date: Date.new(2026, 1, 25) })
        end

        it 'divides the deployments by the days in the date filter' do
          request = frequency_request(range: Date.new(2026, 1, 16)..Date.new(2026, 1, 25))

          expect(engine).to execute_aggregation(request).and_return([{ deployment_frequency: 0.5 }])
        end

        where(:range) { [[nil], [Date.new(2026, 1, 16)..], [..Date.new(2026, 1, 25)]] }

        with_them do
          it 'returns null without both bounds of the date filter' do
            expect(engine).to execute_aggregation(frequency_request(range: range))
              .and_return([{ deployment_frequency: nil }])
          end
        end
      end

      context 'with monthly buckets' do
        let(:daily_metrics_data) do
          rows_with({ deployment_frequency: 4, date: Date.new(2025, 12, 30) },
            { deployment_frequency: 6, date: Date.new(2026, 1, 2) })
        end

        it 'counts only the days of each bucket within the date filter' do
          request = frequency_request(range: Date.new(2025, 12, 29)..Date.new(2026, 1, 3), granularity: 'monthly')

          expect(engine).to execute_aggregation(request).and_return(match_array([
            { date_granularity_monthly: month(2025, 12), deployment_frequency: 4 / 3.0 },
            { date_granularity_monthly: month(2026, 1), deployment_frequency: 2.0 }
          ]))
        end

        it 'counts the whole bucket without a date filter' do
          expect(engine).to execute_aggregation(frequency_request(granularity: 'monthly')).and_return(match_array([
            { date_granularity_monthly: month(2025, 12), deployment_frequency: 4 / 31.0 },
            { date_granularity_monthly: month(2026, 1), deployment_frequency: 6 / 31.0 }
          ]))
        end
      end

      context 'with weekly buckets' do
        let(:daily_metrics_data) { rows_with({ deployment_frequency: 7, date: Date.new(2026, 1, 6) }) }

        it 'divides by the days in the week' do
          expect(engine).to execute_aggregation(frequency_request(granularity: 'weekly'))
            .and_return([hash_including(deployment_frequency: 1.0)])
        end
      end

      context 'with fixed-day buckets' do
        let(:daily_metrics_data) { rows_with({ deployment_frequency: 4, date: Date.new(2026, 1, 3) }) }

        # The bucket runs from 2025-12-28 to 2026-01-06, so 5 of its days are in range.
        it 'counts only the days of the bucket within the date filter' do
          request = frequency_request(range: Date.new(2026, 1, 2)..Date.new(2026, 1, 20), granularity: '10d')

          expect(engine).to execute_aggregation(request).and_return([hash_including(deployment_frequency: 0.8)])
        end
      end
    end

    describe 'change_failure_rate' do
      where(:values, :expected_rate) do
        [
          [[{ deployment_frequency: 4, incidents_count: 1 }, { deployment_frequency: 1, incidents_count: 2 }], 0.6],
          [[{ deployment_frequency: 0, incidents_count: 2 }], 2.0],
          [[{ deployment_frequency: nil, incidents_count: 2 }], 2.0],
          [[{ deployment_frequency: 3, incidents_count: nil }], nil]
        ]
      end

      with_them do
        let(:daily_metrics_data) { rows_with(*values) }

        it 'divides the incidents by the deployments, counting at least one deployment' do
          expect(engine).to execute_aggregation(metric_request(:change_failure_rate))
            .and_return([{ change_failure_rate: expected_rate }])
        end
      end
    end

    describe 'lead_time_for_changes_quantile and time_to_restore_service_quantile' do
      let(:request) do
        { metrics: %i[lead_time_for_changes_quantile time_to_restore_service_quantile].map { |id| { identifier: id } } }
      end

      let(:daily_metrics_data) do
        rows_with(
          { lead_time_for_changes_in_seconds: 100, time_to_restore_service_in_seconds: 20 },
          { lead_time_for_changes_in_seconds: nil, time_to_restore_service_in_seconds: 10 },
          { lead_time_for_changes_in_seconds: 301, time_to_restore_service_in_seconds: 600 },
          { lead_time_for_changes_in_seconds: 1000, time_to_restore_service_in_seconds: nil }
        )
      end

      # Skewed values, so the median differs from the mean.
      it 'returns the median of the daily values, ignoring NULL' do
        expect(engine).to execute_aggregation(request)
          .and_return([{ lead_time_for_changes_quantile: 301.0, time_to_restore_service_quantile: 20.0 }])
      end

      context 'when every daily value is NULL' do
        let(:daily_metrics_data) { rows_with({}) }

        it 'returns NULL' do
          expect(engine).to execute_aggregation(request)
            .and_return([{ lead_time_for_changes_quantile: nil, time_to_restore_service_quantile: nil }])
        end
      end
    end
  end

  describe 'parity with Analytics::DoraMetricsAggregator' do
    let_it_be(:environment) { create(:environment, :production, project: project_in_group) }
    let_it_be(:subgroup_environment) { create(:environment, :production, project: project_in_subgroup) }
    let_it_be(:other_environment) { create(:environment, :production, project: other_project) }

    let(:date_range) { Date.new(2025, 12, 20)..Date.new(2026, 1, 29) }
    let(:engine_context) { { scope: described_class.prepare_base_aggregation_scope(group) } }

    let(:daily_metrics_data) do
      Dora::DailyMetrics.all.map do |metric|
        metric.attributes.symbolize_keys.slice(:id, :environment_id, :date, :deployment_frequency,
          :lead_time_for_changes_in_seconds, :time_to_restore_service_in_seconds, :incidents_count)
          .merge(project: metric.project)
      end
    end

    def daily_metric(environment, date, **values)
      create(:dora_daily_metrics, environment: environment, project: environment.project, date: Date.parse(date),
        **values)
    end

    before_all do
      # Two lead times on one day, so the median interpolates to x.5.
      daily_metric(environment, '2025-12-20', deployment_frequency: 3, lead_time_for_changes_in_seconds: 100,
        incidents_count: 0)
      daily_metric(subgroup_environment, '2025-12-20', deployment_frequency: 2, lead_time_for_changes_in_seconds: 301,
        time_to_restore_service_in_seconds: 100, incidents_count: 2)
      daily_metric(environment, '2025-12-21', deployment_frequency: 1, lead_time_for_changes_in_seconds: 200,
        time_to_restore_service_in_seconds: 500, incidents_count: 1)
      # Incident-only day: no deployments.
      daily_metric(subgroup_environment, '2025-12-31', deployment_frequency: 0, incidents_count: 1)
      daily_metric(environment, '2026-01-05', deployment_frequency: 2, incidents_count: 0)
      # Both ends of the range are inclusive.
      daily_metric(subgroup_environment, '2026-01-29', deployment_frequency: 4, lead_time_for_changes_in_seconds: 900,
        incidents_count: 0)
      # Outside the group or the date range.
      daily_metric(other_environment, '2025-12-20', deployment_frequency: 7, incidents_count: 3)
      daily_metric(environment, '2025-12-19', deployment_frequency: 9, incidents_count: 4)
    end

    where(:interval, :granularity) do
      [
        [Dora::DailyMetrics::INTERVAL_ALL, nil],
        [Dora::DailyMetrics::INTERVAL_MONTHLY, 'monthly'],
        [Dora::DailyMetrics::INTERVAL_DAILY, 'daily']
      ]
    end

    with_them do
      let(:postgres_rows) do
        Analytics::DoraMetricsAggregator.aggregate_for(
          use_click_house: false,
          projects: group.all_projects,
          environment_tiers: Environment.tiers.keys,
          metrics: Dora::DailyMetrics::AVAILABLE_METRICS,
          interval: interval,
          start_date: date_range.begin,
          end_date: date_range.end
        )
      end

      let(:request) do
        {
          dimensions: granularity ? [{ identifier: :date, parameters: { granularity: granularity } }] : [],
          metrics: %i[deployment_count_sum deployment_frequency change_failure_rate lead_time_for_changes_quantile
            time_to_restore_service_quantile].map { |identifier| { identifier: identifier } },
          filters: [{ identifier: :date, values: date_range }]
        }
      end

      it 'returns the same values' do
        expected_rows = postgres_rows.map do |row|
          {
            # The daily interval keeps the count in `deployment_frequency`, without a `deployment_count`.
            deployment_count_sum: row.fetch('deployment_count', row['deployment_frequency']),
            deployment_frequency: row['deployment_frequency'],
            change_failure_rate: row['change_failure_rate'],
            lead_time_for_changes_quantile: row['lead_time_for_changes'],
            time_to_restore_service_quantile: row['time_to_restore_service']
          }.tap { |values| values[:"date_granularity_#{granularity}"] = row['date'].in_time_zone if granularity }
        end

        expect(postgres_rows).not_to be_empty
        expect(engine).to execute_aggregation(request).and_return(match_array(expected_rows))
      end
    end
  end
end
