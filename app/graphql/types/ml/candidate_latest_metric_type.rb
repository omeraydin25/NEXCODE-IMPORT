# frozen_string_literal: true

module Types
  module Ml
    # rubocop: disable Graphql/AuthorizeTypes -- authorization in CandidateDetailResolver
    class CandidateLatestMetricType < CandidateMetricType
      graphql_name 'MlCandidateLatestMetric'
      description 'Latest value of a metric of a candidate, with the recent values of the metric'

      MAX_HISTORY_SIZE = 100

      authorize_granular_token permissions: :read_ml_flow_run, boundary: :project, boundary_type: :project

      connection_type_class ::GraphQL::Types::Relay::BaseConnection

      field :history, [::Types::Ml::CandidateMetricType],
        null: false,
        description: "Most recent values of the metric, newest first. Returns at most #{MAX_HISTORY_SIZE} values.",
        directives: granular_scope_directive(permissions: :read_ml_flow_run, boundary: :project,
          boundary_type: :project) do
        argument :first, GraphQL::Types::Int,
          required: false,
          default_value: MAX_HISTORY_SIZE,
          validates: { numericality: { within: 1..MAX_HISTORY_SIZE } },
          description: "Number of values to return. Maximum is #{MAX_HISTORY_SIZE}."
      end

      def history(first:)
        # One query per page for every `first` value: aliases share the largest limit and slice it.
        BatchLoader::GraphQL.for([object.name, first]).batch(key: object.candidate_id) do |items, loader, args|
          recent = ::Ml::CandidateMetric
            .recent_for_names(args[:key], items.map(&:first), limit: items.map(&:last).max)
            .group_by(&:name)

          items.each { |name, limit| loader.call([name, limit], recent.fetch(name, []).first(limit)) }
        end
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
