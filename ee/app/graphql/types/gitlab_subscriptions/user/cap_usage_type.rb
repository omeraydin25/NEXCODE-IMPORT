# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module User
      class CapUsageType < BaseObject
        graphql_name 'GitlabSubscriptionUserCreditsUsageCapUsage'
        description 'GitLab Credits cap of the current user and the credits used toward it.'

        authorize_granular_token parent_authorizes: :read_user

        authorize :read_user

        field :limit, GraphQL::Types::Float, null: false,
          description: 'Maximum GitLab Credits the user can use in the cap period.'

        field :credits_used, GraphQL::Types::Float, null: false,
          description: 'GitLab Credits that the user used in the current cap period and that count toward the cap.'
      end
    end
  end
end
