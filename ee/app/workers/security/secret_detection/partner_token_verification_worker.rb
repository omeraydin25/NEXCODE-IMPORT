# frozen_string_literal: true

module Security
  module SecretDetection
    class PartnerTokenVerificationWorker
      include ApplicationWorker
      include Gitlab::Utils::StrongMemoize

      data_consistency :sticky
      feature_category :secret_detection
      urgency :low
      idempotent!
      concurrency_limit -> { 250 }
      defer_on_database_health_signal :gitlab_sec,
        [:security_finding_token_statuses, :secret_detection_token_statuses], 1.minute

      MAX_RATE_LIMIT_RETRIES = 5
      BASE_DELAY = 10.seconds

      sidekiq_retries_exhausted do |job, _exception|
        new.track_retries_exhausted(*job['args'])
      end

      # @param finding_id [Integer] the ID of the finding to verify
      # @param finding_type [String] 'security' or 'vulnerability'
      # @param rate_limit_retry_count [Integer, String] the number of rate-limit reschedules so far
      # @return [void]
      def perform(finding_id, finding_type, rate_limit_retry_count = 0)
        @rate_limit_retry_count = rate_limit_retry_count.to_i

        return if @rate_limit_retry_count >= MAX_RATE_LIMIT_RETRIES

        @finding_type = finding_type.to_sym
        @finding_id = finding_id

        verify_finding

        # Counted once the first job of a check ends without raising, so its Sidekiq retries do not recount it.
        track_outcome(:started) if initial_job?

        nil
      end

      # @param finding_id [Integer] the ID of the finding the job verified
      # @param finding_type [String] 'security' or 'vulnerability'
      # @param rate_limit_retry_count [Integer, String] the number of rate-limit reschedules before the job
      # @return [void]
      def track_retries_exhausted(finding_id, finding_type, rate_limit_retry_count = 0)
        @rate_limit_retry_count = rate_limit_retry_count.to_i
        @finding_type = finding_type.to_sym
        @finding_id = finding_id

        track_outcome(:started) if initial_job?
        track_outcome(:abandoned, reason: :error)

        nil
      end

      private

      attr_reader :finding_id, :finding_type, :rate_limit_retry_count

      # @return [void]
      def verify_finding
        return track_outcome(:abandoned, reason: :finding_not_found) unless finding

        client = PartnerTokensClient.new(finding)
        return track_outcome(:abandoned, reason: :invalid_config) unless client.valid_config?
        return reschedule if client.rate_limited?

        result = client.verify_token
        partner_service.save_result(finding, result)
        track_outcome(result.status)
      rescue ::Security::SecretDetection::PartnerTokens::BaseClient::RateLimitError
        reschedule
      end

      def finding
        case finding_type
        when :vulnerability then ::Vulnerabilities::Finding.find_by_id(finding_id)
        when :security then ::Security::Finding.find_by_id(finding_id)
        end
      end
      strong_memoize_attr :finding

      def partner_service
        case finding_type
        when :vulnerability then Vulnerabilities::PartnerTokenService
        when :security then Security::PartnerTokenService
        end
      end

      # @return [Boolean] true for the job enqueued by the pipeline, false for a rate-limit reschedule
      def initial_job?
        rate_limit_retry_count == 0
      end

      # @return [void]
      def reschedule
        next_retry_count = rate_limit_retry_count + 1
        return track_outcome(:abandoned, reason: :rate_limited) if next_retry_count >= MAX_RATE_LIMIT_RETRIES

        self.class.perform_in(BASE_DELAY, finding_id, finding_type.to_s, next_retry_count)

        nil
      end

      # @param outcome [Symbol] :started, :abandoned, or the token status the check concluded
      # @param reason [Symbol] why an :abandoned check gave up
      # @return [void]
      def track_outcome(outcome, reason: :none)
        ::Gitlab::Metrics::SecretDetection::ValidityCheckOutcomes.increment(
          token_type: finding&.token_type,
          verifier: :partner,
          trigger: :pipeline,
          outcome: outcome,
          reason: reason
        )
      end
    end
  end
end
