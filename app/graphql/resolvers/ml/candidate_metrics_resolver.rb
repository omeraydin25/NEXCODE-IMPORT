# frozen_string_literal: true

module Resolvers
  module Ml
    class CandidateMetricsResolver < Resolvers::BaseResolver
      type ::Types::Ml::CandidateMetricType.connection_type, null: false

      argument :name, GraphQL::Types::String,
        required: false,
        experiment: { milestone: '19.7' },
        description: 'Return only the values of the metric with the name. ' \
          'Returns no values if the `ml_candidate_metrics_pagination` feature flag is disabled.'

      def resolve(name: nil)
        return object.metrics unless name
        return object.metrics.none if Feature.disabled?(:ml_candidate_metrics_pagination, object.project)

        object.metrics.with_name(name)
      end
    end
  end
end
