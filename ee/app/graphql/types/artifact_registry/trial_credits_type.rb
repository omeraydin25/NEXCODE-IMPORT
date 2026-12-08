# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class TrialCreditsType < BaseObject
      graphql_name 'ArtifactRegistryTrialCredits'
      description 'Credits of an Artifact Registry trial.'

      authorize :read_artifact_registry_trial
      authorize_granular_token parent_authorizes: :read_artifact_registry_trial

      field :remaining, GraphQL::Types::Float,
        null: true,
        method: :credits_remaining,
        description: 'Number of trial credits remaining.',
        experiment: { milestone: '19.7' }

      field :total, GraphQL::Types::Float,
        null: true,
        method: :credits_total,
        description: 'Total number of credits granted to the trial.',
        experiment: { milestone: '19.7' }
    end
  end
end
