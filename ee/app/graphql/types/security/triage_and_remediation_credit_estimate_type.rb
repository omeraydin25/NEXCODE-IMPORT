# frozen_string_literal: true

module Types
  module Security
    # rubocop:disable Graphql/AuthorizeTypes -- Authorization is done in the resolver
    class TriageAndRemediationCreditEstimateType < BaseObject
      graphql_name 'TriageAndRemediationCreditEstimate'
      description 'Estimated monthly credits of a triage and remediation scan profile.'

      authorize_granular_token parent_authorizes: :read_security_scan_profiles

      field :triggers, [::Types::Security::TriageAndRemediationTriggerCreditEstimateType],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Estimated monthly runs and credits of each trigger in the request.'

      field :window_days, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of past days of activity the estimate is based on.'

      field :sampled, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Whether the estimate was scaled up from a sample of the projects in scope.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
