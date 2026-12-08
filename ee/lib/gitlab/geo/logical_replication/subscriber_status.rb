# frozen_string_literal: true

module Gitlab
  module Geo
    class LogicalReplication
      # Reads replication lag and health from the subscriber catalogs on a logical replication secondary.
      # On main, lag is the age of the primary's heartbeat row, refreshed every minute and replicated in commit order.
      # latest_end_time only refreshes every 30-40 seconds, so it under-reports a backlog.
      # A caught-up stream reports 0 only while that heartbeat is recent, or missing.
      # Errors are not rescued: callers decide whether a failed read is a problem or a missing value.
      class SubscriberStatus
        include Gitlab::Utils::StrongMemoize
        include ::Tasks::Gitlab::Geo::LogicalReplication::SubscriberQueries

        STREAM_STALE_SECONDS = 120
        # Two heartbeat intervals, so a late cron run does not report lag. A dropped run can briefly report
        # about 2 minutes, until the next beat is applied.
        HEARTBEAT_FRESH_SECONDS = 120

        PRIMARY_HEARTBEAT_AGE_SQL = <<~SQL
          SELECT GREATEST(EXTRACT(EPOCH FROM now() - beat_at), 0)::integer
          FROM geo_logical_replication_heartbeats
          ORDER BY beat_at DESC
          LIMIT 1
        SQL

        PROBLEMS = {
          disabled: 'Logical replication subscription %{name} (%{db}) is disabled.',
          no_worker: 'Logical replication subscription %{name} (%{db}) has no running apply worker.',
          stale: 'Logical replication subscription %{name} (%{db}) has not received data from the primary ' \
            'in %{seconds} seconds.',
          not_receiving: 'Logical replication subscription %{name} (%{db}) has not received data from the ' \
            'primary yet.',
          relations_not_ready: 'Logical replication subscription %{name} (%{db}) has %{not_ready} of %{total} ' \
            'tables not yet synchronized.',
          new_errors: 'Logical replication subscription %{name} (%{db}) reported new apply or sync errors ' \
            '(%{count} in total). Check the PostgreSQL log on the secondary.'
        }.freeze

        Subscription = Struct.new(
          :database, :subid, :name, :enabled, :worker_running, :caught_up, :latest_end_age_seconds,
          :last_msg_age_seconds, :heartbeat_age_seconds, :errors_count, :relations_count,
          :relations_not_ready_count, :new_errors, keyword_init: true
        ) do
          def down?
            !enabled || !worker_running
          end

          def stale?
            worker_running && last_msg_age_seconds.present? && last_msg_age_seconds > STREAM_STALE_SECONDS
          end

          def not_receiving?
            worker_running && last_msg_age_seconds.nil?
          end

          def caught_up_and_fresh?
            caught_up && last_msg_age_seconds.present? && last_msg_age_seconds <= STREAM_STALE_SECONDS
          end

          def heartbeat_fresh?
            heartbeat_age_seconds.nil? || heartbeat_age_seconds <= HEARTBEAT_FRESH_SECONDS
          end

          def lag_seconds
            return if down?
            return 0 if caught_up_and_fresh? && heartbeat_fresh?

            heartbeat_age_seconds || latest_end_age_seconds || last_msg_age_seconds
          end
        end

        def initialize(connections: nil, error_tracker: ErrorCountTracker.new)
          @connections = connections || database_connections
          @error_tracker = error_tracker
        end

        def subscriptions
          connections.flat_map do |connection, db_name|
            LogicalReplication.on_primary(connection) do
              connection.select_all(SUBSCRIPTIONS_SQL, self.class.name).to_a.map do |row|
                build_subscription(connection, db_name.to_s, row)
              end
            end
          end
        end
        strong_memoize_attr :subscriptions

        def subscribed?(database = 'main')
          subscriptions.any? { |subscription| subscription.database == database.to_s }
        end

        def lag_seconds
          return unless subscribed?('main')

          lags = subscriptions.map(&:lag_seconds)
          return if lags.any?(&:nil?)

          lags.max
        end

        def problems
          subscriptions.flat_map { |subscription| problems_for(subscription) }
        end

        def status_fields
          {
            logical_replication_subscriptions_count: subscriptions.size,
            logical_replication_subscriptions_down_count: down_count,
            logical_replication_subscription_errors_count: subscriptions.sum { |sub| sub.errors_count.to_i },
            logical_replication_relations_not_ready_count: subscriptions.sum(&:relations_not_ready_count)
          }
        end

        private

        attr_reader :connections, :error_tracker

        def down_count
          # Without this, a dropped main subscription would leave every gauge flat.
          missing = subscribed?('main') ? 0 : 1

          missing + subscriptions.count do |subscription|
            subscription.down? || subscription.stale? || subscription.not_receiving?
          end
        end

        def database_connections
          [].tap do |list|
            Gitlab::Database::EachDatabase.each_connection(include_shared: false) do |connection, db_name|
              list << [connection, db_name]
            end
          end
        end

        def build_subscription(connection, db_name, row)
          subid = Integer(row['subid'])
          progress = select_rows(connection, APPLY_WORKER_PROGRESS_SQL, subid).first
          errors_count = to_integer(select_rows(connection, ERROR_COUNT_SQL, subid).first&.dig('error_count'))
          relations = select_rows(connection, SUBSCRIBED_RELATIONS_SQL, subid)
          relation_states = relations.map { |relation| relation.fetch('srsubstate') }

          subscription = Subscription.new(
            database: db_name,
            subid: subid,
            name: row['subname'],
            enabled: Gitlab::Utils.to_boolean(row['subenabled'], default: false),
            worker_running: progress.present?,
            caught_up: Gitlab::Utils.to_boolean(progress&.dig('caught_up'), default: false),
            latest_end_age_seconds: to_integer(progress&.dig('latest_end_age_seconds')),
            last_msg_age_seconds: to_integer(progress&.dig('last_msg_age_seconds')),
            errors_count: errors_count,
            relations_count: relation_states.size,
            relations_not_ready_count: relation_states.count { |state| state != 'r' },
            new_errors: error_tracker.recent_increase?(database: db_name, subid: subid, count: errors_count)
          )

          # Only the main database replicates the heartbeat, and a down subscription has no lag to refine.
          if db_name == 'main' && !subscription.down?
            subscription.heartbeat_age_seconds = primary_heartbeat_age_seconds(connection)
          end

          subscription
        end

        def primary_heartbeat_age_seconds(connection)
          strong_memoize(:primary_heartbeat_age_seconds) do
            to_integer(connection.select_value(PRIMARY_HEARTBEAT_AGE_SQL, self.class.name))
          end
        end

        def select_rows(connection, sql, subid)
          connection.select_all(sql, self.class.name, [subid]).to_a
        end

        def to_integer(value)
          Integer(value) unless value.nil?
        end

        def problems_for(subscription)
          problems = [worker_problem(subscription)]

          if subscription.relations_not_ready_count > 0
            problems << problem(
              :relations_not_ready, subscription,
              not_ready: subscription.relations_not_ready_count, total: subscription.relations_count
            )
          end

          problems << problem(:new_errors, subscription, count: subscription.errors_count) if subscription.new_errors

          problems.compact
        end

        def worker_problem(subscription)
          if !subscription.enabled
            problem(:disabled, subscription)
          elsif !subscription.worker_running
            problem(:no_worker, subscription)
          elsif subscription.stale?
            problem(:stale, subscription, seconds: subscription.last_msg_age_seconds)
          elsif subscription.not_receiving?
            problem(:not_receiving, subscription)
          end
        end

        def problem(key, subscription, **values)
          format(PROBLEMS.fetch(key), name: subscription.name, db: subscription.database, **values)
        end
      end
    end
  end
end
