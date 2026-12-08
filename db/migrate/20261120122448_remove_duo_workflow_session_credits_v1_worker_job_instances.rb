# frozen_string_literal: true

class RemoveDuoWorkflowSessionCreditsV1WorkerJobInstances < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  DEPRECATED_JOB_CLASSES = %w[
    Ai::DuoWorkflows::FetchSessionCreditsCronWorker
    Ai::DuoWorkflows::FetchNamespaceSessionCreditsWorker
  ]

  def up
    Gitlab::SidekiqSharding::Validator.allow_unrouted_sidekiq_calls do
      # If the job has been scheduled via `sidekiq-cron`, we must also remove
      # it from the scheduled worker set using the key used to define the cron
      # schedule in config/schedule.yml or ee/config/schedule.yml.
      job_to_remove = Sidekiq::Cron::Job.find('ai_duo_workflows_fetch_session_credits_cron_worker')
      job_to_remove.destroy if job_to_remove
    end

    sidekiq_remove_jobs(job_klasses: DEPRECATED_JOB_CLASSES)
  end

  def down
    # This migration removes any instances of deprecated workers and cannot be undone.
  end
end
