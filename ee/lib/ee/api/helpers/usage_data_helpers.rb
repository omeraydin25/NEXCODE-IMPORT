# frozen_string_literal: true

module EE
  module API
    module Helpers
      module UsageDataHelpers
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override

        # Rejecting below the cap leaves headroom for internal writes, which cannot be retried by a client.
        AI_USAGE_EVENTS_ADMISSION_RATIO = 0.8
        AI_USAGE_EVENTS_RETRY_AFTER = 180.seconds

        override :reject_when_ai_usage_buffers_full!
        def reject_when_ai_usage_buffers_full!(events)
          return if ::Feature.disabled?(:ai_usage_events_buffer_admission, :instance)
          return if events.none? { |event| ai_usage_event?(event[:event]) }
          return unless ai_usage_buffers_full?

          ai_usage_events_rejected_counter.increment
          too_many_requests!(retry_after: AI_USAGE_EVENTS_RETRY_AFTER)
        end

        private

        def ai_usage_event?(event_name)
          ::Gitlab::Tracking::AiTracking.registered_events.key?(event_name.to_s)
        end

        def ai_usage_buffers_full?
          buffer = ::Ai::UsageEvent.write_buffer
          return true if at_admission_limit?(buffer.class::MAX_PENDING) { buffer.pending }
          return false unless ::Gitlab::ClickHouse.globally_enabled_for_analytics?

          at_admission_limit?(::ClickHouse::WriteBuffer::MAX_PENDING) do
            ::ClickHouse::WriteBuffer.pending(::Ai::UsageEvent.clickhouse_table_name)
          end
        end

        def at_admission_limit?(cap)
          yield >= (cap * AI_USAGE_EVENTS_ADMISSION_RATIO).to_i
        rescue ::Redis::BaseError, ::RedisClient::Error => e
          # Admission is a guard, not a gate: a buffer whose depth cannot be read does not reject the request.
          ::Gitlab::ErrorTracking.track_exception(e)
          false
        end

        def ai_usage_events_rejected_counter
          ::Gitlab::Metrics.counter(
            :gitlab_ai_usage_events_admission_rejected_total,
            'Usage data tracking requests rejected because an AI usage events write buffer is nearly full'
          )
        end
      end
    end
  end
end
