# frozen_string_literal: true

module Resolvers
  module Govern
    class PolicyEvaluationsResolver < BaseResolver
      authorize_granular_token permissions: :read_govern_policy,
        boundaries: [
          { boundary: :itself, boundary_type: :group },
          { boundary: :itself, boundary_type: :project },
          { boundary: :instance, boundary_type: :instance }
        ]

      type ::Types::Govern::PolicyEvaluationType.connection_type, null: true

      argument :policy_id, GraphQL::Types::Int,
        required: false,
        experiment: { milestone: '19.4' },
        description: 'Return only the evaluations of the policy with the given ID.'

      argument :mode, ::Types::Govern::PolicyEvaluationModeEnum,
        required: false,
        experiment: { milestone: '19.4' },
        description: 'Return only the evaluations that ran in the given enforcement mode.'

      argument :verdict, ::Types::Govern::PolicyEvaluationVerdictEnum,
        required: false,
        experiment: { milestone: '19.4' },
        description: 'Return only the evaluations that produced the given verdict.'

      argument :evaluated_after, Types::TimeType,
        required: false,
        experiment: { milestone: '19.4' },
        description: 'Return only the evaluations that ran at or after the given timestamp.'

      argument :evaluated_before, Types::TimeType,
        required: false,
        experiment: { milestone: '19.4' },
        description: 'Return only the evaluations that ran at or before the given timestamp.'

      def resolve(**)
        # Decision records move to policy-platform, which has no evaluation service yet. Null, not an
        # empty page, so clients show unknown rather than "never evaluated" while Rails still records
        # evaluations: https://gitlab.com/gitlab-org/primitives/policy-platform/-/issues/26
        nil
      end
    end
  end
end
