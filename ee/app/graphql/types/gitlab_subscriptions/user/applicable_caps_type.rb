# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module User
      class ApplicableCapsType < BaseObject
        graphql_name 'GitlabSubscriptionUserCreditsUsageApplicableCaps'
        description 'GitLab Credits caps that apply to the current user.'

        authorize_granular_token parent_authorizes: :read_user

        authorize :read_user

        field :daily, CapUsageType,
          null: true,
          description: 'Daily GitLab Credits cap of the current user, and the credits used in the current ' \
            'day (UTC). Null when no daily cap applies.'
      end
    end
  end
end
