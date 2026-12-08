# frozen_string_literal: true

module Security
  # Counts and logs the projects that one policy write or event enqueues sync jobs for
  module PolicySyncFanoutTracking
    private

    # @param trigger [String] what started the fan-out, from a fixed set of values
    # @param projects_enqueued [Integer] projects that got at least one sync job
    # @param jobs_enqueued [Integer] sync jobs enqueued across those projects
    # @param policy_count [Integer, nil] policies each project job syncs, when known
    # @param configuration_id [Integer, nil] the policy configuration, when there is one
    # @return [void]
    def track_policy_sync_fanout(trigger:, projects_enqueued:, jobs_enqueued:, policy_count: nil, configuration_id: nil)
      return if projects_enqueued == 0

      policy_sync_fanout_counter.increment({ trigger: trigger }, projects_enqueued)

      Gitlab::AppJsonLogger.info(
        Labkit::Fields::CLASS_NAME => self.class.name,
        Labkit::Fields::LOG_MESSAGE => 'Security policy sync fan-out',
        trigger: trigger,
        configuration_id: configuration_id,
        policy_count: policy_count,
        projects_enqueued: projects_enqueued,
        jobs_enqueued: jobs_enqueued
      )

      nil
    end

    def policy_sync_fanout_counter
      ::Gitlab::Metrics.counter(
        :gitlab_security_policies_sync_fanout_projects_total,
        'Number of projects enqueued for a security policy sync, by trigger'
      )
    end
  end
end
