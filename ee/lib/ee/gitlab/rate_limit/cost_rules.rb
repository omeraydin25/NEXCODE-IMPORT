# frozen_string_literal: true

module EE
  module Gitlab
    module RateLimit
      module CostRules
        extend ActiveSupport::Concern

        # Request-seconds a client may use a minute; about the normal ceiling on GitLab.com
        # (gitlab-org/gitlab!267197, note 4193247846). See gitlab-org/gitlab#419654.
        SYSTEM_LOAD_LIMIT = 2000
        SYSTEM_LOAD_PERIOD = 60

        # Per requester (a job token counts as the job's user), else runner, else IP, so a
        # request is charged once. :log until the cost is CPU time: duration rises for every
        # client while the database is slow. Sidekiq costs are to share these names.
        SYSTEM_LOAD_RULES = [
          ::Labkit::RateLimit::Rule.new(
            name: 'system_load_per_requester_log', action: :log,
            match: { system_load_active: true, requester_id: /./ },
            characteristics: [:requester_type, :requester_id],
            limit: SYSTEM_LOAD_LIMIT, period: SYSTEM_LOAD_PERIOD
          ),
          ::Labkit::RateLimit::Rule.new(
            name: 'system_load_per_runner_log', action: :log,
            match: { system_load_active: true, requester_id: nil, runner_id: /./ },
            characteristics: [:runner_id],
            limit: SYSTEM_LOAD_LIMIT, period: SYSTEM_LOAD_PERIOD
          ),
          ::Labkit::RateLimit::Rule.new(
            name: 'system_load_per_ip_log', action: :log,
            match: { system_load_active: true, requester_id: nil, runner_id: nil },
            characteristics: [:ip],
            limit: SYSTEM_LOAD_LIMIT, period: SYSTEM_LOAD_PERIOD
          )
        ].freeze

        class_methods do
          extend ::Gitlab::Utils::Override

          override :for_limiter
          def for_limiter(limiter_name)
            return super unless limiter_name == ::Gitlab::RackAttack::LabkitRateLimit::Limiters::COST_BUDGET
            return super unless ::Gitlab::RateLimit::FlagPolicy.gitlab_com?

            SYSTEM_LOAD_RULES
          end
        end
      end
    end
  end
end
