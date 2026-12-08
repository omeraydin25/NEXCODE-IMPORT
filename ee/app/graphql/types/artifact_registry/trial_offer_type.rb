# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class TrialOfferType < BaseObject
      graphql_name 'ArtifactRegistryTrialOffer'
      description 'Terms of a new Artifact Registry trial, as offered by CustomersDot.'

      authorize :read_artifact_registry_trial
      authorize_granular_token parent_authorizes: :read_artifact_registry_trial

      field :duration_days, GraphQL::Types::Int,
        null: true,
        method: :offer_duration_days,
        description: 'Number of days a new trial lasts.',
        experiment: { milestone: '19.7' }

      field :initial_credits, GraphQL::Types::Float,
        null: true,
        method: :offer_credits,
        description: 'Number of free credits a new trial starts with.',
        experiment: { milestone: '19.7' }
    end
  end
end
