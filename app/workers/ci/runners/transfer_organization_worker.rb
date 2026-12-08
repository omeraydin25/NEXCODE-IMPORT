# frozen_string_literal: true

module Ci
  module Runners
    class TransferOrganizationWorker
      include ApplicationWorker

      data_consistency :always # rubocop:disable SidekiqLoadBalancing/WorkerDataConsistency -- CI source rows and the group's organization can both change after enqueue.
      deduplicate :until_executed
      idempotent!
      feature_category :runner_core
      urgency :low
      loggable_arguments 0, 1, 2

      defer_on_database_health_signal :gitlab_ci, [:ci_runners, :ci_runner_machines, :ci_runner_taggings], 1.minute

      def perform(group_id, old_organization_id, _new_organization_id)
        group = ::Group.find_by_id(group_id)

        result = ::Organizations::Transfer::CiRunnersService.new(
          group: group,
          old_organization: ::Organizations::Organization.find_by_id(old_organization_id),
          new_organization: group&.organization
        ).execute

        log_extra_metadata_on_done(:status, result.status)
        log_extra_metadata_on_done(:reason, result.reason) if result.error?
      end
    end
  end
end
