# frozen_string_literal: true

module Types
  module Analytics
    module Dora
      class DoraType < BaseObject
        graphql_name 'Dora'
        description 'All information related to DORA metrics.'

        include Gitlab::Graphql::Authorize::AuthorizeResource

        authorizes_object!
        authorize :read_dora4_analytics
        authorize_granular_token permissions: :read_dora_metric,
          boundaries: [
            { boundary: :itself, boundary_type: :project },
            { boundary: :itself, boundary_type: :group }
          ]

        field :metrics, [DoraMetricType],
          null: true,
          resolver: ::Resolvers::Analytics::Dora::DoraMetricsResolver,
          description: 'DORA metrics for the current group or project.'
      end
    end
  end
end
