# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class TrialStateEnum < BaseEnum
      graphql_name 'ArtifactRegistryTrialState'
      description 'State of the Artifact Registry trial of an organization.'

      value 'ELIGIBLE', value: :eligible, description: 'Organization can start a trial.',
        experiment: { milestone: '19.7' }
      value 'NOT_ELIGIBLE', value: :not_eligible, description: 'Organization cannot start a trial.',
        experiment: { milestone: '19.7' }
      value 'ACTIVE', value: :active, description: 'Trial is active.',
        experiment: { milestone: '19.7' }
      value 'ENDED', value: :ended, description: 'Trial expired or used all its credits.',
        experiment: { milestone: '19.7' }
    end
  end
end
