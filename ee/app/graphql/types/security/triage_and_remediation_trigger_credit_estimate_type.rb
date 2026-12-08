# frozen_string_literal: true

module Types
  module Security
    # rubocop:disable Graphql/AuthorizeTypes -- Authorization is done in the resolver
    class TriageAndRemediationTriggerCreditEstimateType < BaseObject
      graphql_name 'TriageAndRemediationTriggerCreditEstimate'
      description 'Estimated monthly runs and credits of a triage and remediation trigger.'

      authorize_granular_token parent_authorizes: :read_security_scan_profiles

      field :trigger_type, ::Types::Security::ScanProfileTriggerTypeEnum,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Type of the trigger.'

      field :runs, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Estimated runs per month. `null` when the trigger has no estimate.'

      field :credits, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Estimated credits per month. `null` when the trigger has no estimate.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
