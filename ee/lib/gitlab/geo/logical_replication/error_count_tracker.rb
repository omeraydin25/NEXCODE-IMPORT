# frozen_string_literal: true

module Gitlab
  module Geo
    class LogicalReplication
      # pg_stat_subscription_stats error counts are cumulative, so only a recent rise means a problem now.
      # Keyed by subscription oid: a recreated subscription starts a fresh baseline.
      class ErrorCountTracker
        WINDOW = 10.minutes
        CACHE_EXPIRY = 1.day

        def initialize(cache: Rails.cache)
          @cache = cache
        end

        def recent_increase?(database:, subid:, count:)
          return false if count.nil?

          key = cache_key(database, subid)
          stored = cache.read(key)

          if stored.nil? || count < stored[:count]
            # No baseline yet, or the statistics were reset
            write(key, count, nil)
            return false
          end

          if count > stored[:count]
            write(key, count, Time.current)
            return true
          end

          # Rewrite on a steady count too, so the baseline doesn't expire while nothing changes
          write(key, count, stored[:increased_at])

          stored[:increased_at].present? && stored[:increased_at] > WINDOW.ago
        end

        private

        attr_reader :cache

        def cache_key(database, subid)
          "geo:logical_replication:subscription_errors:#{database}:#{subid}"
        end

        def write(key, count, increased_at)
          cache.write(key, { count: count, increased_at: increased_at }, expires_in: CACHE_EXPIRY)
        end
      end
    end
  end
end
