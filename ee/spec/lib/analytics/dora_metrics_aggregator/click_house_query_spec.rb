# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::DoraMetricsAggregator::ClickHouseQuery, :click_house, feature_category: :dora_metrics do
  let_it_be(:group) { create(:group) }
  let_it_be(:project_a) { create(:project, group: group) }
  let_it_be(:project_b) { create(:project, group: create(:group, parent: group)) }
  let_it_be(:other_project) { create(:project) }

  let_it_be(:production_a) { create(:environment, :production, project: project_a) }
  let_it_be(:staging_a) { create(:environment, :staging, project: project_a) }
  let_it_be(:production_b) { create(:environment, :production, project: project_b) }
  let_it_be(:production_other) { create(:environment, :production, project: other_project) }

  let(:metrics) { Dora::DailyMetrics::AVAILABLE_METRICS }
  let(:start_date) { Date.new(2026, 3, 1) }
  let(:end_date) { Date.new(2026, 4, 30) }

  def traversal_path(project)
    project.project_namespace.traversal_path(with_organization: true)
  end

  def ch_time(time)
    time.utc.strftime('%Y-%m-%d %H:%M:%S.%6N')
  end

  def replica(attributes)
    attributes.merge(_siphon_deleted: false, _siphon_replicated_at: ch_time(Time.current))
  end

  def ch_environment(environment)
    replica(id: environment.id, project_id: environment.project_id, tier: Environment.tiers[environment.tier],
      traversal_path: traversal_path(environment.project))
  end

  def ch_daily_metric(metric, **overrides)
    replica(id: metric.id, environment_id: metric.environment_id, project_id: metric.project_id,
      date: metric.date.iso8601, deployment_frequency: metric.deployment_frequency,
      lead_time_for_changes_in_seconds: metric.lead_time_for_changes_in_seconds,
      time_to_restore_service_in_seconds: metric.time_to_restore_service_in_seconds,
      incidents_count: metric.incidents_count, traversal_path: traversal_path(metric.project)).merge(overrides)
  end

  # Writes the PostgreSQL rows to the Siphon tables the way replication would.
  def replicate_to_click_house
    clickhouse_fixture(:siphon_environments, Environment.all.map { |environment| ch_environment(environment) })
    clickhouse_fixture(:siphon_dora_daily_metrics, Dora::DailyMetrics.all.map { |metric| ch_daily_metric(metric) })
  end

  def daily_metric(environment, date, **values)
    create(:dora_daily_metrics, environment: environment, project: environment.project, date: Date.parse(date),
      **values)
  end

  def aggregate(container: nil, **params)
    ::Analytics::DoraMetricsAggregator.aggregate_for(container: container, metrics: metrics,
      start_date: start_date, end_date: end_date, **params)
  end

  context 'when compared with dora_daily_metrics' do
    before_all do
      # Two lead times on one day, so the median interpolates to x.5.
      daily_metric(production_a, '2026-03-01', deployment_frequency: 3, lead_time_for_changes_in_seconds: 100,
        incidents_count: 0)
      daily_metric(production_b, '2026-03-01', deployment_frequency: 2, lead_time_for_changes_in_seconds: 301,
        time_to_restore_service_in_seconds: 100, incidents_count: 2)
      daily_metric(production_a, '2026-03-02', deployment_frequency: 1, lead_time_for_changes_in_seconds: 200,
        time_to_restore_service_in_seconds: 500, incidents_count: 1)
      # Incident-only day: no deployments, so deployment_frequency is 0.
      daily_metric(production_b, '2026-03-31', deployment_frequency: 0, incidents_count: 1)
      daily_metric(production_a, '2026-04-05', deployment_frequency: 2, incidents_count: 0)
      # Both ends of the range are inclusive.
      daily_metric(production_b, '2026-04-30', deployment_frequency: 4, lead_time_for_changes_in_seconds: 900,
        incidents_count: 0)
      # Non-production rows have no incident columns.
      daily_metric(staging_a, '2026-03-01', deployment_frequency: 5, lead_time_for_changes_in_seconds: 50)
      # Outside the group or the date range.
      daily_metric(production_other, '2026-03-01', deployment_frequency: 7, incidents_count: 3)
      daily_metric(production_a, '2026-02-28', deployment_frequency: 9, incidents_count: 4)
      daily_metric(production_a, '2026-05-01', deployment_frequency: 9, incidents_count: 4)
    end

    before do
      replicate_to_click_house
      allow(::Gitlab::ClickHouse).to receive_messages(enabled_for_analytics?: true, siphon_enabled?: true)
    end

    where(:interval, :environment_tiers) do
      %w[all monthly daily].product([%w[production], %w[production staging], %w[staging]])
    end

    with_them do
      it 'returns the same rows' do
        params = { interval: interval, environment_tiers: environment_tiers }

        expect(aggregate(container: group, project_ids: [], projects: group.all_projects, **params))
          .to eq(aggregate(projects: group.all_projects, **params))
      end
    end

    # project_ids only narrows the environments, before any grouping, so one interval covers it.
    it 'returns the same rows when filtered by project' do
      params = { interval: 'daily', environment_tiers: %w[production staging] }
      projects = Project.id_in(project_b)

      expect(aggregate(container: group, project_ids: [project_b.id], projects: projects, **params))
        .to eq(aggregate(projects: projects, **params))
    end

    it 'returns the same rows for a project container' do
      params = { interval: 'daily', environment_tiers: %w[production staging] }

      expect(aggregate(container: project_a, projects: [project_a], **params))
        .to eq(aggregate(projects: [project_a], **params))
    end
  end

  describe '#execute' do
    subject(:rows) do
      described_class.new(container: group, project_ids: [], metrics: metrics, interval: 'all',
        start_date: start_date, end_date: end_date, environment_tiers: %w[production]).execute
    end

    let_it_be(:metric) do
      create(:dora_daily_metrics, environment: production_a, project: project_a, date: Date.new(2026, 3, 2),
        deployment_frequency: 2, incidents_count: 0)
    end

    def later
      ch_time(1.minute.from_now)
    end

    before do
      clickhouse_fixture(:siphon_environments, [ch_environment(production_a)])
    end

    it 'returns one row of nils when there is no data' do
      expect(rows).to eq([{ 'date' => nil }.merge(metrics.index_with { nil })])
    end

    it 'raises on an unknown interval' do
      query = described_class.new(container: group, project_ids: [], metrics: metrics, interval: 'weekly',
        start_date: start_date, end_date: end_date, environment_tiers: %w[production])

      expect { query.execute }.to raise_error(ArgumentError, 'Unknown interval')
    end

    # One insert per version: optimize_on_insert collapses rows with the same key within one insert.
    it 'uses the latest replicated version of a row' do
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric)])
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric, deployment_frequency: 5,
        _siphon_replicated_at: later)])

      expect(rows.first['deployment_frequency']).to eq(5)
    end

    it 'keeps a NULL latest value' do
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric, lead_time_for_changes_in_seconds: 60)])
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric, _siphon_replicated_at: later)])

      expect(rows.first['lead_time_for_changes']).to be_nil
    end

    it 'ignores a deleted row' do
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric)])
      clickhouse_fixture(:siphon_dora_daily_metrics, [ch_daily_metric(metric, _siphon_deleted: true,
        _siphon_replicated_at: later)])

      expect(rows.first['deployment_frequency']).to be_nil
    end
  end
end
