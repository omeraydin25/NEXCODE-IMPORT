# frozen_string_literal: true

module Workforce
  # Enqueues the daily workforce hierarchy sync of every tenant with an active Workday integration.
  class ScheduleHierarchySyncsWorker # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- writes nothing; the enqueued SyncHierarchiesWorker jobs defer themselves
    include ApplicationWorker
    include CronjobQueue

    BATCH_SIZE = 100
    SPREAD_MINUTES = 240

    data_consistency :sticky
    feature_category :value_stream_management
    urgency :low
    idempotent!

    def perform
      enqueued = 0

      Integrations::Workday.active_for_groups.each_batch(of: BATCH_SIZE) do |batch|
        integrations = batch.including_group_and_plan.select do |integration|
          Integrations::Workday.available_for_group?(integration.group)
        end

        # Round-robin over the minutes of the spread, so tenants start one minute apart.
        integrations.group_by.with_index { |_, index| (enqueued + index) % SPREAD_MINUTES }.each do |minute, bucket|
          enqueue(bucket, minute)
        end

        enqueued += integrations.size
      end
    end

    private

    def enqueue(integrations, minute)
      procs = {
        arguments_proc: ->(integration) { integration.id },
        context_proc: ->(integration) { { namespace: integration.group } }
      }

      if minute == 0
        SyncHierarchiesWorker.bulk_perform_async_with_contexts(integrations, **procs)
      else
        SyncHierarchiesWorker.bulk_perform_in_with_contexts(minute.minutes, integrations, **procs)
      end
    end
  end
end
