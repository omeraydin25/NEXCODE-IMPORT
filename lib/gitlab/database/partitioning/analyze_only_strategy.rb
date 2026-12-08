# frozen_string_literal: true

module Gitlab
  module Database
    module Partitioning
      # For a partitioned table GitLab does not create or detach partitions for, which still needs
      # the scheduled ANALYZE because autovacuum never analyzes a partitioned table.
      class AnalyzeOnlyStrategy < BaseStrategy
        attr_reader :model, :partitioning_key, :analyze_interval

        delegate :table_name, to: :model

        def initialize(model, partitioning_key, analyze_interval: nil)
          @model = model
          @partitioning_key = partitioning_key
          @analyze_interval = analyze_interval || DEFAULT_ANALYZE_INTERVAL
          @default_analyze_interval = analyze_interval.nil?
        end

        def current_partitions
          ensure_connection_set

          Gitlab::Database::PostgresPartition.for_parent_table(table_name).to_a
        end

        def missing_partitions
          []
        end

        def extra_partitions
          []
        end

        def validate_and_fix
          # No-op, required by the partition manager
        end
      end
    end
  end
end
