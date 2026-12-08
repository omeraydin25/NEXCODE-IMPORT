# frozen_string_literal: true

module Authn
  module IamReplication
    class BulkDrainWorker
      include ApplicationWorker

      # IAM's bulk calls take at most 1000 records, and a job sends one call.
      BATCH_SIZE = 1000

      idempotent!
      deduplicate :until_executing, including_scheduled: true
      data_consistency :sticky
      feature_category :system_access
      urgency :low
      worker_has_external_dependencies!
      loggable_arguments 0
      defer_on_database_health_signal :gitlab_main, [:iam_outbox], 1.minute
      concurrency_limit -> { 20 }

      def perform(entity_type, outbox_ids)
        return unless ::Authn::IamReplication.enabled? && ::Authn::IamAuthService.enabled?

        rows = ::Authn::IamOutbox.id_in(outbox_ids).l0_undelivered.to_a
        return if rows.empty?

        deliver(entity_type, rows)
      end

      private

      def deliver(entity_type, rows)
        result = ::Authn::IamReplication.replicator_for(entity_type).new.bulk_deliver(rows)

        now = Time.current
        ::Authn::IamOutbox.id_in(rows.map(&:id)).update_all(l0_delivered_at: now, updated_at: now)
        log(entity_type, rows, result: result)
      rescue StandardError => error
        log(entity_type, rows, result: ::Authn::IamReplication::Results::ERROR,
          error_type: ::Authn::IamService::GrpcClient.error_label(error))
        raise
      end

      def log(entity_type, rows, result:, error_type: nil)
        ::Gitlab::AuthLogger.info(
          build_structured_payload_labkit(
            message: 'IAM outbox batch delivery',
            layer: 3,
            entity_type: entity_type,
            event_type: rows.first.event_type,
            target: ::Authn::IamReplication::DrainWorker::TARGET,
            rows: rows.size,
            result: result,
            **{ error_type: error_type }.compact
          )
        )
      end
    end
  end
end
