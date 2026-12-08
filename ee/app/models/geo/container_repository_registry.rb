# frozen_string_literal: true

module Geo
  class ContainerRepositoryRegistry < Geo::BaseRegistry
    include ::Delay
    include ::Geo::ReplicableRegistry
    include ::Geo::VerifiableRegistry
    extend ::Gitlab::Utils::Override

    belongs_to :container_repository

    ### Remove it after data migration
    # Issue: https://gitlab.com/gitlab-org/gitlab/-/issues/371667
    #
    def state
      case value = read_attribute('state')
      when '0', 'pending', nil
        0
      when '1', 'started'
        1
      when '2', 'synced'
        2
      when '3', 'failed'
        3
      else
        value
      end
    end
    ### Remove it after data migration

    # Mark the registry as failed using atomic conditions, setting the same
    # fields as failed!. If the state is no longer started, pending! was called
    # during the sync, so the caller needs to reschedule a new sync.
    #
    # @param [String] message error information
    # @param [StandardError] error exception
    # @return [Boolean] whether the update was successful
    def mark_failed_atomically(message:, error: nil)
      failure = message
      failure += ": #{error.message}" if error.respond_to?(:message)
      failed_retry_count = retry_count + 1

      num_rows = self.class
                     .where(self.class.model_foreign_key => model_record_id)
                     .with_state(:started)
                     .update_all(
                       state: Geo::ReplicableRegistry::STATE_VALUES[:failed],
                       last_sync_failure: failure.truncate(255),
                       retry_count: failed_retry_count,
                       retry_at: next_retry_time(failed_retry_count, custom_max_retry_wait_time)
                     )

      return false unless num_rows > 0

      log_warning("Sync state transition", {
        registry_id: id, model_record_id: model_record_id, from: 'started', to: 'failed'
      })

      true
    end

    class << self
      include Delay
      extend ::Gitlab::Utils::Override

      def model_class
        ::ContainerRepository
      end

      def model_foreign_key
        :container_repository_id
      end

      ### Remove it after data migration
      # Issue: https://gitlab.com/gitlab-org/gitlab/-/issues/371667
      #
      def without_state(state)
        value = set_state(state)

        where.not(state: value)
      end

      def with_state(state)
        value = set_state(state)

        where(state: value)
      end

      override :raw_state_values
      def raw_state_values(state)
        set_state(state)
      end

      def set_state(state)
        case state.to_sym
        when :pending
          %w[0 pending]
        when :started
          %w[1 started]
        when :synced
          %w[2 synced]
        when :failed
          %w[3 failed]
        end
      end
      ### Remove it after data migration

      def find_registries_needs_sync_again(batch_size:, except_ids: [])
        super.order(arel_table[:last_synced_at].asc.nulls_first)
      end

      def pluck_container_repository_key
        where(nil).pluck(:container_repository_id)
      end

      def replication_enabled?
        return false unless Gitlab.config.registry.enabled

        Gitlab.config.geo.registry_replication.enabled
      end
    end
  end
end
