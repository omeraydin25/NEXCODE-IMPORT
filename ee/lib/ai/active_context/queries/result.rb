# frozen_string_literal: true

module Ai
  module ActiveContext
    module Queries
      class Result
        include Enumerable

        attr_reader :status_code, :hits, :detail, :extra_details

        # @return [Symbol, nil] why there are no hits, such as `:unindexed`; `nil` when there's no specific reason
        attr_reader :no_hits_reason

        NO_EMBEDDINGS_MESSAGE_TEMPLATE = "%{target_class} '%{target_id}' has no embeddings"
        DEFAULT_RETRY_AFTER = 1.minute

        def self.success(hits)
          new(success: true, status_code: :ok, hits: hits)
        end

        def self.adhoc_indexing_result(success:, status_code:, target_class:, target_id:, message:, extra_details: {})
          detail = format(NO_EMBEDDINGS_MESSAGE_TEMPLATE, target_class: target_class, target_id: target_id)
          detail += " - #{message}"

          new(
            success: success,
            status_code: status_code,
            hits: [],
            no_hits_reason: :unindexed,
            detail: detail,
            extra_details: extra_details
          )
        end

        def initialize(success:, status_code:, hits: [], no_hits_reason: nil, detail: nil, extra_details: {})
          @success = success == true
          @status_code = status_code
          @hits = hits
          @no_hits_reason = no_hits_reason
          @detail = detail
          @extra_details = extra_details
        end

        def success?
          @success
        end

        def unindexed?
          no_hits_reason == :unindexed
        end

        def error_detail
          detail || "Unknown error"
        end

        def rate_limited?
          status_code == :too_many_requests
        end

        def rate_limit_headers
          return {} unless rate_limited?

          rate_limit_name = extra_details[:rate_limit_name]

          {
            'Retry-After' => retry_after_for(rate_limit_name),
            'RateLimit-Name' => rate_limit_name&.to_s
          }.compact
        end

        def each(&block)
          hits.each(&block)
        end

        private

        def retry_after_for(rate_limit_name)
          unless rate_limit_name && ::Gitlab::ApplicationRateLimiter::LabkitAdapter.handled?(rate_limit_name)
            return DEFAULT_RETRY_AFTER.to_i
          end

          period = ::Gitlab::ApplicationRateLimiter.period_for(rate_limit_name).to_i
          period > 0 ? period : DEFAULT_RETRY_AFTER.to_i
        end
      end
    end
  end
end
