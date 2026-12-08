# frozen_string_literal: true

module EE
  module ServiceDesk
    module ExternalParticipantLimiter
      extend ::Gitlab::Utils::Override

      # Hard-coded while we validate the caps on GitLab.com, then moved to a
      # plan_limits column. Unlisted plans, like the default plan, have no cap.
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/632306
      DAILY_LIMITS = {
        ::GitlabSubscriptions::SystemDefined::Plan::FREE => 20,
        ::GitlabSubscriptions::SystemDefined::Plan::PREMIUM_TRIAL => 20,
        ::GitlabSubscriptions::SystemDefined::Plan::ULTIMATE_TRIAL => 20,
        # Legacy plan without a constant, in the Free tier like Plan.tier_for has it.
        'early_adopter' => 20,
        ::GitlabSubscriptions::SystemDefined::Plan::BRONZE => 50,
        ::GitlabSubscriptions::SystemDefined::Plan::SILVER => 50,
        ::GitlabSubscriptions::SystemDefined::Plan::PREMIUM => 50,
        ::GitlabSubscriptions::SystemDefined::Plan::OPEN_SOURCE => 50,
        ::GitlabSubscriptions::SystemDefined::Plan::GOLD => 150,
        ::GitlabSubscriptions::SystemDefined::Plan::ULTIMATE => 150,
        ::GitlabSubscriptions::SystemDefined::Plan::ULTIMATE_TRIAL_PAID_CUSTOMER => 150
      }.freeze

      private

      override :daily_limit
      def daily_limit
        DAILY_LIMITS.fetch(root_namespace.actual_plan_name) { super }
      end
    end
  end
end
