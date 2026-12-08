# frozen_string_literal: true

module Analytics
  module CycleAnalytics
    class StageAggregatorService
      include Validations
      include Gitlab::Utils::StrongMemoize

      delegate :namespace, to: :aggregation

      def initialize(aggregation:, runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new)
        @aggregation = aggregation
        @runtime_limiter = runtime_limiter
        @runtime = 0
        @processed_records = 0
      end

      def execute
        error_response = validate
        if error_response
          aggregation.reset
          aggregation.update!(enabled: false)

          return error_response
        end

        return unless prepare_run

        aggregation_models.each { |model| run_aggregation(model) }

        refresh_aggregation_metadata
      end

      private

      attr_reader :aggregation, :runtime, :processed_records, :runtime_limiter

      # @note The stage is loaded once, before the aggregation is reloaded, and keeps the hash it had then. An edit
      #   in between is caught when saving, and the run never starts from a cursor that an edit has since reset.
      def stage
        aggregation.stage
      end
      strong_memoize_attr :stage

      def prepare_run
        return true unless guard_against_reset?
        return false unless stage

        aggregation.reload # rubocop:disable Cop/ActiveRecordAssociationReload -- re-reads the cursor, not an association

        true
      rescue ActiveRecord::RecordNotFound
        false
      end

      def aggregation_models
        [stage.subject_class]
      end

      def run_aggregation(model)
        response = data_loader_service(model).execute
        return unless response.success?

        update_aggregation_cursor(model, response.payload[:context].cursor)

        @runtime += response.payload[:context].runtime
        @processed_records += response.payload[:context].processed_records

        @aggregation_interrupted = true if response.payload[:reason] != :model_processed
      end

      def data_loader_service(model)
        Analytics::CycleAnalytics::DataLoaderService.new(
          namespace: namespace,
          stages: [stage],
          model: model,
          context: Analytics::CycleAnalytics::AggregationContext.new(cursor: aggregation.cursor_for(model),
            runtime_limiter: runtime_limiter)
        )
      end

      def update_aggregation_cursor(model, cursor)
        aggregation.set_cursor(model, cursor)
      end

      def refresh_aggregation_metadata
        aggregation.refresh_last_run
        aggregation.set_stats(runtime, processed_records)
        aggregation.complete if aggregation_completed?
        save_aggregation
      end

      # @note An edit that changes the stage hash resets the aggregation. The share lock makes that edit wait for
      #   this save, or lets us see its hash, so the reset is never overwritten by the old run's progress.
      def save_aggregation
        return aggregation.save! unless guard_against_reset?

        Analytics::CycleAnalytics::Stage.transaction do
          next unless Analytics::CycleAnalytics::Stage.share_lock_with_hash?(stage.id, stage.stage_event_hash_id)

          aggregation.save!
        end
      end

      # @note Only a reset can be overwritten, so the guard follows the flag that turns the reset on. It is read once
      #   per run, before the reload, so the reload and the save agree.
      def guard_against_reset?
        Feature.enabled?(:vsa_reset_stage_aggregation_on_hash_change, namespace.root_ancestor)
      end
      strong_memoize_attr :guard_against_reset?

      def aggregation_completed?
        !@aggregation_interrupted
      end
    end
  end
end
