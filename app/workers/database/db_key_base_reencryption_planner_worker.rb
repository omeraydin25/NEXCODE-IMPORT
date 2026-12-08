# frozen_string_literal: true

module Database # rubocop:disable Gitlab/BoundedContexts -- home of the other database maintenance workers
  # Enqueues one {Gitlab::BackgroundOperation::ReencryptDbKeyBase} operation per table with columns
  # encrypted with `db_key_base`, except {SKIPPED_TABLES}, and one
  # {Gitlab::BackgroundOperation::ReencryptDbKeyBaseFiles} operation per table with files encrypted with it:
  # sensitive tables first, then tables with encrypted tokens, the others, the files, and {LAST_TABLES}.
  class DbKeyBaseReencryptionPlannerWorker # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- the operations it enqueues pause on database health signals
    include ApplicationWorker
    include ExclusiveLeaseGuard

    data_consistency :sticky
    feature_category :cell
    urgency :low
    deduplicate :until_executed
    idempotent!

    # The scheduler runs up to `background_operations_max_jobs` (10 by default) per database
    MAX_UNFINISHED_OPERATIONS = 5
    RESCHEDULE_DELAY = 15.minutes
    LEASE_TIMEOUT = 10.minutes

    # Most sensitive first, so that a partial run covers them.
    FIRST_TABLES = %w[
      application_settings
      ci_variables
      ci_group_variables
      ci_instance_variables
      ci_pipeline_schedule_variables
      integrations
      issue_tracker_data
      jira_tracker_data
      zentao_tracker_data
      slack_integrations
      web_hooks
    ].freeze

    # Huge and low value, so they come last.
    LAST_TABLES = %w[ci_job_variables p_ci_pipeline_variables].freeze

    # A job token is only accepted while its build runs, and new builds get the current key, so old
    # tokens age out. Walking billions of builds to find the few that hold one costs far too much.
    SKIPPED_TABLES = %w[p_ci_builds].freeze

    # The groups of tables, in the order they're enqueued. Tokens are credentials, and files are slow.
    GROUP_ORDER = %i[first tokens other_rows files last].freeze

    # @param table_names [Array<String>, nil] the tables to re-encrypt, or nil for every table
    # @return [Array<Gitlab::Encryption::DbKeyBaseRotation::Table, Gitlab::Encryption::DbKeyBaseRotation::FileTable>]
    #   the tables, in the order to enqueue them
    # @raise [ArgumentError] when a table has no column or file encrypted with `db_key_base`, or is skipped
    def self.tables(table_names = nil)
      row_tables = Gitlab::Encryption::DbKeyBaseRotation::Registry.tables
        .reject { |table| SKIPPED_TABLES.include?(table.name) }
      tables = (row_tables + Gitlab::Encryption::DbKeyBaseRotation::FileTable.tables).sort_by { |table| sort_key(table) }
      return tables if table_names.nil?

      skipped_names = table_names & SKIPPED_TABLES
      raise ArgumentError, "#{skipped_names.join(', ')} is not re-encrypted: its tokens age out" if skipped_names.any?

      unknown_names = table_names - tables.map(&:name)
      if unknown_names.any?
        raise ArgumentError, "No column or file encrypted with db_key_base in #{unknown_names.join(', ')}"
      end

      tables.select { |table| table_names.include?(table.name) }
    end

    # @param table_names [Array<String>, nil] the tables to re-encrypt, or nil for every table
    def perform(table_names = nil)
      return if Gitlab::Database.read_only?
      return if Gitlab::Encryption::KeyProvider[:db_key_base].decryption_keys.one?

      # Runs with other tables aren't deduplicated, and would each count the operations before enqueuing
      obtained = false
      try_obtain_lease do
        obtained = true
        plan(table_names)
      end

      self.class.perform_in(RESCHEDULE_DELAY, table_names) unless obtained
    end

    # @return [Array] the table's group, then its place in that group's list, then its name
    def self.sort_key(table)
      table_group = group(table)
      listed = { first: FIRST_TABLES, files: Gitlab::Encryption::DbKeyBaseRotation::FileTable::DEFINITIONS.keys,
                 last: LAST_TABLES }.fetch(table_group, [])

      [GROUP_ORDER.index(table_group), listed.index(table.name) || 0, table.name]
    end
    private_class_method :sort_key

    # @return [Symbol] one of {GROUP_ORDER}
    def self.group(table)
      return :files if table.is_a?(Gitlab::Encryption::DbKeyBaseRotation::FileTable)
      return :first if FIRST_TABLES.include?(table.name)
      return :last if LAST_TABLES.include?(table.name)
      return :tokens if table.encrypted_columns.any?(Gitlab::Encryption::DbKeyBaseRotation::TokenColumn)

      :other_rows
    end
    private_class_method :group

    private

    def plan(table_names)
      rotation_id = Gitlab::BackgroundOperation::ReencryptDbKeyBase.current_rotation_id
      unfinished_counts = {}
      waiting = false

      self.class.tables(table_names).each do |table|
        operations = operations_for(table, rotation_id)
        next unless operations.all?(&:failed?)

        connection = connection_for(table)
        database = Gitlab::Database.db_config_name(connection)
        unfinished_counts[database] ||= unfinished_count(connection, rotation_id)

        if unfinished_counts[database] >= MAX_UNFINISHED_OPERATIONS
          waiting = true
          next
        end

        enqueue(table, rotation_id)
        unfinished_counts[database] += 1
      end

      self.class.perform_in(RESCHEDULE_DELAY, table_names) if waiting
    end

    def lease_timeout
      LEASE_TIMEOUT
    end

    def lease_taken_log_level
      :info
    end

    def enqueue(table, rotation_id)
      worker_class.enqueue(
        job_class_name(table),
        table.name,
        table.key_columns.first,
        job_arguments: [rotation_id],
        enqueued_by: self.class.name
      )
    end

    # @note Operations are stored in the database of their table. There are few per rotation, one per
    #   failed run.
    def operations_for(table, rotation_id)
      Gitlab::Database::SharedModel.using_connection(connection_for(table)) do
        worker_class.with_config(job_class_name(table), table.name, table.key_columns.first, [rotation_id]).to_a
      end
    end

    # @note Counts the rotation's operations of every table, not only the given ones, so that runs for
    #   other tables share the cap.
    def unfinished_count(connection, rotation_id)
      Gitlab::Database::SharedModel.using_connection(connection) do
        worker_class.with_statuses(:queued, :active, :paused)
          .for_job_class(Gitlab::BackgroundOperation::ReencryptDbKeyBase::ALL_JOB_CLASS_NAMES)
          .with_job_arguments([rotation_id])
          .count
      end
    end

    def connection_for(table)
      worker_class.table_connection_info(table.name).last
    end

    def job_class_name(table)
      Gitlab::BackgroundOperation::ReencryptDbKeyBase.job_class_name(table)
    end

    def worker_class
      Gitlab::Database::BackgroundOperation::WorkerCellLocal
    end
  end
end
