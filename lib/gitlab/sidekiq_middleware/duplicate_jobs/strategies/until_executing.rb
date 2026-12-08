# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module DuplicateJobs
      module Strategies
        # This strategy takes a lock before scheduling the job in a queue and
        # removes the lock before the job starts allowing a new job to be queued
        # while a job is still executing.
        class UntilExecuting < DeduplicatesWhenScheduling
          override :perform
          def perform(job)
            wal_locations = duplicate_job.read_and_delete_latest_wal_locations!
            job['dedup_wal_locations'] = wal_locations if wal_locations.present?

            yield
          end
        end
      end
    end
  end
end
