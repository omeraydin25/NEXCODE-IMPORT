# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      class BlockedCapTypeEnum < BaseEnum
        graphql_name 'GitlabSubscriptionUsageBlockedCapType'
        description 'Type of budget cap that caused a user to be blocked'

        value 'FLAT_USER_CAP', 'Blocked by the flat per-user cap.', value: 'FLAT_USER_CAP'
        value 'USER_OVERRIDE_CAP', 'Blocked by a per-user override cap.', value: 'USER_OVERRIDE_CAP'
        value 'DAILY_FLAT_USER_CAP', 'Blocked by the flat per-user daily cap.',
          value: 'DAILY_FLAT_USER_CAP', experiment: { milestone: '19.7' }
        value 'DAILY_USER_OVERRIDE_CAP', 'Blocked by a per-user daily override cap.',
          value: 'DAILY_USER_OVERRIDE_CAP', experiment: { milestone: '19.7' }
        value 'SPEND_PROFILE_SHARED_CAP', "Blocked by the shared cap of the user's spend profile.",
          value: 'SPEND_PROFILE_SHARED_CAP', experiment: { milestone: '19.7' }
      end
    end
  end
end
