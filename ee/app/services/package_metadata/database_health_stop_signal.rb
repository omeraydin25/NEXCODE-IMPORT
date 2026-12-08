# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  class DatabaseHealthStopSignal < StopSignal
    CHECK_INTERVAL = 1.minute
    DatabaseHealthStatusChecker = Struct.new(:id, :job_class_name)

    # @param lease [Gitlab::ExclusiveLease] the lease the sync holds
    # @param max_lease_length [ActiveSupport::Duration] the lease's full length
    # @param max_duration [ActiveSupport::Duration] how long the sync may run
    # @param tables [Array<String>] the tables whose health pauses the sync
    def initialize(lease, max_lease_length, max_duration, tables:)
      super(lease, max_lease_length, max_duration)
      @tables = tables
    end

    # @return [Boolean] whether the time budget is spent, the database writes flag is off, or the database
    #   health says stop
    def stop?
      super || stop_requested?
    end

    private

    # @note Evaluates at most once per CHECK_INTERVAL, because the WAL indicators query Prometheus.
    # @return [Boolean]
    def stop_requested?
      return true if @stop_requested
      return false if @checked_at && Gitlab::Metrics::System.monotonic_time - @checked_at < CHECK_INTERVAL

      @checked_at = Gitlab::Metrics::System.monotonic_time
      @stop_requested = database_writes_disabled? || database_unhealthy?
    end

    # @note Sidekiq memoizes flags for the whole job, so the reset lets a running sync see a flip.
    # @return [Boolean]
    def database_writes_disabled?
      Feature.reset
      return false if Feature.enabled?(:sync_package_versions_database_writes, :instance)

      Gitlab::AppJsonLogger.info(Labkit::Fields::CLASS_NAME => self.class.name, event: 'package_version_sync',
        phase: 'database_writes_disabled', message: 'Stopping: sync_package_versions_database_writes is disabled')
      true
    end

    # @return [Boolean]
    def database_unhealthy?
      context = Gitlab::Database::HealthStatus::Context.new(
        DatabaseHealthStatusChecker.new(nil, self.class.name), ::PackageMetadata::ApplicationRecord.connection, @tables)
      Gitlab::Database::HealthStatus.evaluate(context).any?(&:stop?)
    end
  end
end
