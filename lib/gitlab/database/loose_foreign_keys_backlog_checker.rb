# frozen_string_literal: true

module Gitlab
  module Database
    # Reports the Loose Foreign Keys (LFK) cleanup backlog per database connection and parent table.
    #
    # LooseForeignKeys::CleanupWorker drains loose_foreign_keys_deleted_records (and the sibling
    # sharding-key tables) every minute. When it cannot keep up - for example a high-fan-out parent
    # whose cleanup repeatedly hits statement timeouts - the pending backlog grows silently and can
    # eventually break migrations that assume the orphaned child rows were already cleaned up.
    #
    # This checker surfaces the backlog so it can be shown on /admin/database_diagnostics and alerted
    # on via Prometheus. See https://gitlab.com/gitlab-org/gitlab/-/issues/606252
    #
    # For every gitlab_shared connection (main, ci, sec) it returns, per parent table:
    #   - pending_records:           rows still awaiting cleanup (status = pending), capped at PENDING_RECORDS_LIMIT
    #   - capped:                    true when pending_records hit the cap (i.e. the real count is "N+")
    #   - oldest_pending_age_seconds: age of the oldest pending row (the fall-behind signal)
    #   - deferred_records:          rows rescheduled into the future (consume_after > now), clamped like
    #                                pending_records. For a capped table it counts only the rows the capped
    #                                scan read, so it is a lower bound.
    #
    # The table list and the count/deferred aggregate are served entirely by the `status = pending`
    # partial index (partition, fully_qualified_table_name, consume_after, id) - i.e. index-only scans
    # that never touch the heap - so they stay cheap even on a large backlog. The oldest age is read
    # separately as a single-row lookup per table (see #oldest_pending_at).
    class LooseForeignKeysBacklogChecker
      # Parent tables with fewer pending records than this are omitted from the results. A drop of
      # transient rows is expected and healthy; only accumulating tables are worth surfacing, and
      # this keeps both the admin output and the emitted metric cardinality bounded.
      MIN_PENDING_RECORDS = 1

      # Caps the pending rows counted per table in each partition, so every scan stays bounded and one
      # table's backlog cannot hide another's. A table that reaches the cap reports `capped: true` ("N+").
      PENDING_RECORDS_LIMIT = 10_000

      def self.run(logger: Gitlab::AppLogger)
        results = {}

        Gitlab::Database.database_base_models_with_gitlab_shared.each do |database_name, base_model|
          results[database_name] = new(base_model.connection, database_name, logger).run
        end

        results
      end

      attr_reader :connection, :database_name, :logger

      def initialize(connection, database_name, logger)
        @connection = connection
        @database_name = database_name
        @logger = logger
      end

      def run
        logger.info("Checking Loose Foreign Keys cleanup backlog on #{database_name} database...")

        backlog = aggregate_backlog

        logger.info("Found #{backlog.size} parent table(s) with a pending LFK cleanup backlog on #{database_name}.")

        backlog
      end

      private

      # The backlog for a single parent table can live in more than one store at once while the
      # DeletedRecordStore rollout is in progress (the cell-local table plus a sharding-key table), so
      # results are summed per parent table across every model on the connection.
      def aggregate_backlog
        aggregated = {}

        Gitlab::Database::SharedModel.using_connection(connection) do
          models.each { |model| collect_model_backlog(model, aggregated) }
        end

        finalize(aggregated)
      end

      # @note A statement timeout on the bloated partial index skips only the query that timed out
      #   (see #skip_on_timeout) and is tracked, so the check returns a partial result instead of failing.
      def collect_model_backlog(model, aggregated)
        capped_counts(model).each do |table_name, pending, deferred|
          entry = aggregated[table_name] ||= new_entry(table_name)

          entry['pending_records'] += pending.to_i
          entry['deferred_records'] += deferred.to_i

          oldest = oldest_pending_at(model, table_name)
          entry['oldest_pending_at'] = [entry['oldest_pending_at'], oldest].compact.min if oldest
        end
        # Degrade to a partial result instead of failing the whole diagnostic when the partial index is
        # bloated with dead entries; the fix is vacuum/backlog, not a different query.
      rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- see comment above
        track_slow_query(e, model)
      end

      def new_entry(table_name)
        {
          'parent_table' => table_name,
          'pending_records' => 0,
          'capped' => false,
          'oldest_pending_at' => nil,
          'deferred_records' => 0
        }
      end

      # Turns the internal accumulator into the reported shape: clamp the counts to the cap (flagging
      # `capped`), convert the oldest timestamp into an age, drop tables below the reporting threshold,
      # and order oldest-first.
      def finalize(aggregated)
        now = Time.current

        aggregated.each_value do |entry|
          entry['capped'] = entry['pending_records'] > PENDING_RECORDS_LIMIT
          entry['pending_records'] = [entry['pending_records'], PENDING_RECORDS_LIMIT].min
          entry['deferred_records'] = [entry['deferred_records'], PENDING_RECORDS_LIMIT].min

          oldest = entry.delete('oldest_pending_at')
          entry['oldest_pending_age_seconds'] = oldest ? (now - oldest).round : 0
        end

        aggregated
          .values
          .select { |entry| entry['pending_records'] >= MIN_PENDING_RECORDS }
          .sort_by { |entry| -entry['oldest_pending_age_seconds'] }
      end

      # Counts pending rows (and the deferred subset) per parent table, summed over the store's
      # partitions. Each table is counted on its own, so a large backlog on one table cannot crowd
      # another out of the count. Returns [table_name, pending, deferred] rows.
      def capped_counts(model)
        counts = Hash.new { |hash, table_name| hash[table_name] = [0, 0] }

        model.partitioning_strategy.current_partitions.each do |partition|
          table_names = skip_on_timeout(model, partition: partition.value) { pending_tables(model, partition.value) }
          next unless table_names

          table_names.each do |table_name|
            next if counts.fetch(table_name, [0]).first > PENDING_RECORDS_LIMIT

            pending, deferred = skip_on_timeout(model, table_name, partition: partition.value) do
              capped_count(model, partition.value, table_name)
            end
            next unless pending

            counts[table_name][0] += pending
            counts[table_name][1] += deferred
          end
        end

        counts.map { |table_name, (pending, deferred)| [table_name, pending, deferred] }
      end

      # @return [Object, nil] the block's result, or nil when its query times out
      def skip_on_timeout(model, table = nil, partition:)
        yield
      rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- degrade to a partial result instead of failing the diagnostic; see #collect_model_backlog
        track_slow_query(e, model, table, partition: partition)
        nil
      end

      # Distinct parent tables with pending rows in one partition, read with a loose index scan:
      # one index lookup per table rather than a scan of every pending row.
      def pending_tables(model, partition_value)
        model
          .status_pending
          .for_partition(partition_value)
          .loose_index_scan(column: :fully_qualified_table_name)
          .map(&:fully_qualified_table_name)
      end

      # Reads at most PENDING_RECORDS_LIMIT + 1 rows of one table in one partition. Only index columns
      # are read (consume_after), so this is an index-only scan.
      def capped_count(model, partition_value, table_name)
        capped_pending = model
          .status_pending
          .for_partition(partition_value)
          .for_table(table_name)
          .select(:consume_after)
          .order(:consume_after, :id)
          .limit(PENDING_RECORDS_LIMIT + 1)

        model
          .unscoped
          .from(capped_pending, model.table_name)
          .pick(
            Arel.sql('COUNT(*)'),
            Arel.sql('COUNT(*) FILTER (WHERE consume_after > now())')
          )
      end

      # created_at of the record at the head of the cleanup queue for the table - the next one the
      # cleaner will process, and for a stalled queue the oldest. A single-row lookup in the partial
      # index order, so it reads one heap row rather than scanning the whole backlog for MIN(created_at).
      # Returns nil (age reported as unknown) if it times out on a bloated index rather than failing.
      def oldest_pending_at(model, table)
        model
          .status_pending
          .for_table(table)
          .order(:partition, :consume_after, :id)
          .pick(:created_at)
      rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- degrade to unknown age instead of failing; see #collect_model_backlog
        track_slow_query(e, model, table)
        nil
      end

      def track_slow_query(error, model, table = nil, partition: nil)
        Gitlab::ErrorTracking.track_exception(
          error,
          checker: self.class.name,
          database: database_name,
          store: model.table_name,
          parent_table: table,
          partition: partition
        )
      end

      def models
        ::Gitlab::LooseForeignKeys::DeletedRecordStore::MODELS
      end
    end
  end
end
