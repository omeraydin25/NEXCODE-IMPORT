# frozen_string_literal: true

module Analytics
  module AggregationEngines
    module Support
      # Incidents per deployment, calculated like `Dora::ChangeFailureRateMetric`. The deployment count
      # is floored at 1, so a bucket with incidents and no deployments still reports its incidents.
      class ChangeFailureRateMetric < ::Gitlab::Analytics::Aggregation::ClickHouse::MetricDefinition
        def initialize(name = :change_failure_rate, type = :float, **kwargs)
          super(name, type, ->(_params) { Arel.sql('incidents_count') },
            if: ->(_params) { Arel.sql('deployment_frequency') }, **kwargs)
        end

        def to_outer_arel(context)
          inner_query = Arel::Table.new(context[:inner_query_name])
          incidents = sum(inner_query[context.fetch(:local_alias)])
          deployments = sum(inner_query[context.fetch(:local_secondary_alias)])

          incidents / func('greatest', [deployments, Arel::Nodes.build_quoted(1)])
        end

        private

        def sum(column)
          func('sum', [column])
        end

        def func(name, args)
          Arel::Nodes::NamedFunction.new(name, args)
        end
      end
    end
  end
end
