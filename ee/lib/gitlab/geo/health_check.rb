# frozen_string_literal: true

module Gitlab
  module Geo
    class HealthCheck
      include Gitlab::Utils::StrongMemoize

      # The replication API, backed by the transport in use. External callers keep these names.
      delegate :enabled?, :working?, to: :replication, prefix: true
      delegate :lag_seconds, to: :replication, prefix: :db_replication

      def perform_checks
        return '' unless Gitlab::Geo.secondary?
        return 'Geo database configuration file is missing.' unless Gitlab::Geo.geo_database_configured?
        return 'An existing tracking database cannot be reused.' if reusing_existing_tracking_database?

        unless ApplicationRecord.database.recovery? || Gitlab::Geo.postgresql_replication_agnostic_enabled?
          return 'Geo node has a database that is writable which is an indication it is not configured for replication with the primary node.'
        end

        replication_problems = replication.problems
        return replication_problems.join("\n") if replication_problems.any?

        unless database_migration_version_match?
          return "Geo database version (#{database_version}) does not match latest migration (#{migration_version}).\nYou may have to run `gitlab-rake db:migrate:geo` as root on the secondary."
        end

        ''
      rescue StandardError => e
        e.message
      end

      # @return [Logical, Streaming] Logical for a writable secondary database with the flag on. A database in
      #   recovery is a standby, so it gets the streaming checks, flag or not.
      def replication
        logical_replication_mode? ? Logical.new(self) : Streaming.new
      end
      strong_memoize_attr :replication

      def reusing_existing_tracking_database?
        return false unless ::Geo::EventLogState.exists?
        return false if Gitlab::Geo.current_node.created_at.nil?

        Gitlab::Geo.current_node.created_at.utc > ::Geo::EventLogState.last.created_at.utc
      end

      def logical_replication_mode?
        Gitlab::Geo::LogicalReplication.in_use?
      end
      strong_memoize_attr :logical_replication_mode?

      def pending_migration_databases
        @pending_migration_databases ||= Gitlab::Database.database_base_models.keys.map(&:to_sym).reject do |db|
          replicated_database_migration_match?(db)
        end
      end

      def tracking_database_needs_migration?
        ::Geo::TrackingBase.connection.pool.migration_context.needs_migration?
      end

      private

      def replicated_database_migration_match?(database_name)
        connection_pool = Gitlab::Database.database_base_models[database_name]&.connection_pool
        return true unless connection_pool

        !connection_pool.migration_context.needs_migration?
      end

      def db_migrate_path
        # Lazy initialisation so Rails.root will be defined
        @db_migrate_path ||= File.join(Rails.root, 'ee', 'db', 'geo', 'migrate')
      end

      def db_post_migrate_path
        # Lazy initialisation so Rails.root will be defined
        @db_post_migrate_path ||= File.join(Rails.root, 'ee', 'db', 'geo', 'post_migrate')
      end

      def database_version
        strong_memoize(:database_version) do
          if defined?(ActiveRecord)
            connection = ::Geo::BaseRegistry.connection
            schema_migrations_table_name = ApplicationRecord.schema_migrations_table_name

            if connection.table_exists?(schema_migrations_table_name)
              connection.execute("SELECT MAX(version) AS version FROM #{schema_migrations_table_name}")
                        .first
                        .fetch('version')
            end
          end
        end
      end

      def migration_version
        strong_memoize(:migration_version) do
          latest_migration = nil

          Dir[File.join(db_migrate_path, "[0-9]*_*.rb"), File.join(db_post_migrate_path, "[0-9]*_*.rb")].each do |f|
            timestamp = begin
              f.scan(/0*([0-9]+)_[_.a-zA-Z0-9]*.rb/).first.first
            rescue StandardError
              -1
            end

            latest_migration = timestamp if latest_migration.nil? || timestamp.to_i > latest_migration.to_i
          end

          latest_migration
        end
      end

      def database_migration_version_match?
        database_version.to_i == migration_version.to_i
      end
    end
  end
end
