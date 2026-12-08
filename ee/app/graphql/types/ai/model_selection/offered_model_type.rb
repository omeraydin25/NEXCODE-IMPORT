# frozen_string_literal: true

module Types
  module Ai
    module ModelSelection
      # rubocop: disable Graphql/AuthorizeTypes -- authorization in resolver/mutation
      class OfferedModelType < ::Types::BaseObject
        graphql_name 'AiModelSelectionOfferedModel'
        description 'Model offered for Model Selection'
        include ::Types::Ai::ModelSelection::OfferedModelFields

        field :requires_paid_credits, GraphQL::Types::Boolean, null: true,
          experiment: { milestone: '19.5' },
          description: 'Whether GitLab Credits must be purchased before this model ' \
            'can be used on the current namespace or instance.'

        field :effort_levels, [GraphQL::Types::String], null: true,
          experiment: { milestone: '19.7' },
          description: 'Reasoning effort levels the model accepts, lowest first. ' \
            'The `duo_chat_effort_selection` feature flag controls whether this field returns effort levels. ' \
            'Returns an empty list when the flag is disabled or the model offers no effort choice.'

        def effort_levels
          return [] unless ::Feature.enabled?(:duo_chat_effort_selection, current_user)

          object.fetch(:effort_levels, [])
        end
      end
      # rubocop: enable Graphql/AuthorizeTypes
    end
  end
end
