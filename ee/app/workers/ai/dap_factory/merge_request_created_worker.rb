# frozen_string_literal: true

module Ai
  module DapFactory
    class MergeRequestCreatedWorker # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- touches no table
      include Gitlab::EventStore::Subscriber

      data_consistency :delayed
      urgency :low
      idempotent!

      feature_category :dap_triggers

      concurrency_limit -> { 100 }

      def self.dispatch?(event)
        project = Project.find_by_id(event.event_data[:project_id])
        return false unless project && ::Gitlab::Ai::SoftwareFactory.available?(project)

        merge_request = MergeRequest.find_by_id(event.event_data[:merge_request_id])
        return false unless merge_request

        merge_request.target_branch == project.default_branch
      end

      def handle_event(event)
        ValidateMergeRequestWorker.perform_async(event.event_data[:merge_request_id])
      end
    end
  end
end
