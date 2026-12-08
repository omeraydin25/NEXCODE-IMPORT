# frozen_string_literal: true

module Analytics
  module AggregationEngines
    class DoraMetrics < Gitlab::Analytics::Aggregation::ClickHouse::Engine
      self.table_name = 'siphon_dora_daily_metrics'

      include Support::BaseAggregationScope

      def self.filters_mapping
        super.merge(environment_tier: Support::EnvironmentTierFilter)
      end

      def self.metrics_mapping
        super.merge(
          change_failure_rate: Support::ChangeFailureRateMetric,
          deployment_frequency: Support::DeploymentFrequencyMetric
        )
      end

      dimensions do
        date_bucket :date, :date, description: 'Date of the daily DORA metrics'
        column :environment_id, :integer, description: 'Environment ID', association: true
        column :project_id, :integer, description: 'Project ID',
          association: {
            finder: ->(ids) { Project.id_in(ids).with_route.preload(:project_namespace).index_by(&:id) },
            preloader: Preloaders::ProjectPolicyPreloader
          }
        traversal_path :group_id, :integer, -> { sql('traversal_path') },
          association: {
            finder: ->(ids) { Group.id_in(ids).with_route.index_by(&:id) },
            preloader: Preloaders::GroupPolicyPreloader
          },
          description: 'Group at the requested depth of the hierarchy. ' \
            'NULL for projects above that depth. A project at that depth buckets by its project namespace ID, ' \
            'which also resolves to NULL.'
      end

      metrics do
        count description: 'Total number of daily DORA metric rows'

        sum :deployment_count, :integer, ->(_params) { sql('deployment_frequency') },
          description: 'Number of deployments'

        deployment_frequency(
          description: 'Deployments per day, counting the days of each date bucket that fall within the ' \
            'date filter. Without a date bucket, null unless the date filter has both bounds'
        )

        change_failure_rate description: 'Incidents per deployment, with the deployment count floored at 1'

        quantile :lead_time_for_changes, :float, ->(_params) { sql('lead_time_for_changes_in_seconds') },
          description: 'Quantile of the daily median lead times for changes, in seconds. Defaults to the median',
          parameters: { quantile: { type: :float, in: 0.0..1.0 } }

        quantile :time_to_restore_service, :float, ->(_params) { sql('time_to_restore_service_in_seconds') },
          description: 'Quantile of the daily median times to restore service, in seconds. Defaults to the median',
          parameters: { quantile: { type: :float, in: 0.0..1.0 } }
      end

      filters do
        environment_tier :environment_tier, :string,
          description: 'Filter by one or many environment tiers',
          in: ::Environment.tiers.keys,
          formatter: ->(values) { Array.wrap(values).filter_map { |v| ::Environment.tiers[v] } }
        exact_match :environment_id, :string, description: 'Filter by one or many environment Global IDs',
          formatter: gid_formatter
        exact_not_match :environment_id, :string,
          description: 'Exclude one or many environment Global IDs.',
          formatter: gid_formatter, max_size: MAX_EXCLUSION_VALUES
        exact_match :project_id, :string, description: 'Filter by one or many project Global IDs',
          formatter: gid_formatter
        exact_not_match :project_id, :string,
          description: 'Exclude one or many project Global IDs.',
          formatter: gid_formatter, max_size: MAX_EXCLUSION_VALUES
        range :date, :date, description: 'Filter by the date of the daily DORA metrics'
      end
    end
  end
end
