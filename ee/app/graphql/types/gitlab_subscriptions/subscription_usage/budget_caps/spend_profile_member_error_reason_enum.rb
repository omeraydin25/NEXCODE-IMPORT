# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      module BudgetCaps
        class SpendProfileMemberErrorReasonEnum < BaseEnum
          graphql_name 'GitlabSubscriptionSpendProfileMemberErrorReason'
          description 'Reason a user could not be added to a spend profile.'

          # Mirrors CustomersDot's SpendProfileMemberErrorReason. A reason not listed here is returned as OTHER.
          OTHER = 'OTHER'

          value 'IN_OTHER_SPEND_PROFILE',
            value: 'IN_OTHER_SPEND_PROFILE',
            description: 'User is in another spend profile. Pass `moveFromOtherProfiles: true` to move them.'

          value 'INVALID_ENTITY_ID',
            value: 'INVALID_ENTITY_ID',
            description: 'User ID is not valid.'

          value 'OTHER',
            value: OTHER,
            description: 'Other reason. See `message` for details.'
        end
      end
    end
  end
end
