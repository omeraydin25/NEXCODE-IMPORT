# frozen_string_literal: true

module SecretsManagement
  # Provisions a project's secrets manager via a maintenance task. Replaces
  # the legacy `ProvisionProjectSecretsManagerWorker` (which takes
  # `(user_id, sm_id)` directly). Going through a maintenance task gives
  # the worker the same crash-recovery story the deprovision flow has
  # had from day one: if this worker dies, the task is left stale and
  # `ProjectSecretsManagerMaintenanceTasksCronWorker` retries it.
  # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- a user is waiting on provisioning, and it only writes a few rows
  class ProvisionProjectSecretsManagerTaskWorker
    include ApplicationWorker

    data_consistency :sticky

    urgency :low

    worker_has_external_dependencies!

    idempotent!

    feature_category :secrets_management

    # The maintenance task is the single source of truth for retries: it
    # tracks `retry_count` and gets re-enqueued by the cron worker after
    # `STALE_THRESHOLD` up to `MAX_RETRIES`. Sidekiq's own retries would
    # run on a parallel clock and not touch `retry_count`, which would
    # let the cron's cap be silently exceeded.
    sidekiq_options retry: false

    def perform(maintenance_task_id)
      task = ProjectSecretsManagerMaintenanceTask.find_by_id(maintenance_task_id)
      return unless task && task.provision?

      secrets_manager = task.secrets_manager
      return unless secrets_manager

      user = task.user
      return unless user

      result = ProjectSecretsManagers::ProvisionService.new(secrets_manager, user).execute
      task.destroy if result.success?
    end
  end
  # rubocop:enable Sidekiq/EnforceDatabaseHealthSignalDeferral
end
