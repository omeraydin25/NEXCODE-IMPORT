# frozen_string_literal: true

module Tasks
  module Gitlab
    module Geo
      module LogicalReplication
        # Subscriber catalog queries shared by ReadinessCheck and the Rails-side lag and health reporting.
        # Plain Ruby so the Rails-free subscription:drop can load it, and outside Gitlab::Geo so loading it
        # there never defines that namespace ahead of Zeitwerk.
        module SubscriberQueries
          APPLY_WORKER_FILTER = 'relid IS NULL AND leader_pid IS NULL AND pid IS NOT NULL'

          # Cumulative since the subscription was created, so only an increase during the check counts.
          ERROR_COUNT_SQL = <<~SQL
            SELECT apply_error_count + sync_error_count AS error_count
            FROM pg_catalog.pg_stat_subscription_stats
            WHERE subid = $1
          SQL

          SUBSCRIBED_RELATIONS_SQL = <<~SQL
            SELECT n.nspname, c.relname, sr.srsubstate
            FROM pg_catalog.pg_subscription_rel sr
            JOIN pg_catalog.pg_class c ON c.oid = sr.srrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE sr.srsubid = $1
          SQL

          APPLY_WORKER_SQL = <<~SQL.freeze
            SELECT EXISTS (
              SELECT 1 FROM pg_catalog.pg_stat_subscription
              WHERE subid = $1 AND #{APPLY_WORKER_FILTER}
            ) AS running
          SQL

          SUBSCRIPTIONS_SQL = <<~SQL
            SELECT s.oid AS subid, s.subname, s.subenabled
            FROM pg_catalog.pg_subscription s
            JOIN pg_catalog.pg_database d ON d.oid = s.subdbid
            WHERE d.datname = current_database()
            ORDER BY s.subname
          SQL

          # No rows while the apply worker is down. A just-started worker can report -infinity, so those ages are NULL.
          # latest_end_time comes from the publisher's clock, so skew is clamped to 0, as the heartbeat age is.
          APPLY_WORKER_PROGRESS_SQL = <<~SQL.freeze
            SELECT (received_lsn = latest_end_lsn) AS caught_up,
                   CASE WHEN isfinite(latest_end_time)
                     THEN GREATEST(EXTRACT(EPOCH FROM now() - latest_end_time), 0)::integer
                   END AS latest_end_age_seconds,
                   CASE WHEN isfinite(last_msg_receipt_time)
                     THEN GREATEST(EXTRACT(EPOCH FROM now() - last_msg_receipt_time), 0)::integer
                   END AS last_msg_age_seconds
            FROM pg_catalog.pg_stat_subscription
            WHERE subid = $1 AND #{APPLY_WORKER_FILTER}
          SQL
        end
      end
    end
  end
end
