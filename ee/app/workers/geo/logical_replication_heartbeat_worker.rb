# frozen_string_literal: true

module Geo
  class LogicalReplicationHeartbeatWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- This worker does not perform work scoped to a context

    idempotent!
    deduplicate :until_executed

    data_consistency :sticky

    feature_category :geo_replication

    def perform
      return unless ::Gitlab::Geo.primary?
      return unless ::Gitlab::Geo.postgresql_replication_agnostic_enabled?

      ::Geo::LogicalReplicationHeartbeat.beat!
    end
  end
end
