# frozen_string_literal: true

module ArtifactRegistry
  # The start time of the last successful connected usage run. The instance keeps one row, which a check
  # constraint pins to INSTANCE_ROW_ID, so every connected run reads and moves one bound for the whole instance.
  class ConnectedUsageBound < ApplicationRecord
    self.table_name = 'artifact_registry_connected_usage_bounds'

    INSTANCE_ROW_ID = 1

    class << self
      # @return [ActiveSupport::TimeWithZone, nil]
      def last_run_started_at
        find_by(id: INSTANCE_ROW_ID)&.last_run_started_at
      end

      # @param last_run_started_at [Time]
      # @return [void]
      # @note An upsert, so two runs that store at once leave one row instead of failing on the key.
      def store!(last_run_started_at)
        upsert({ id: INSTANCE_ROW_ID, last_run_started_at: last_run_started_at }, unique_by: :id)

        nil
      end
    end
  end
end
