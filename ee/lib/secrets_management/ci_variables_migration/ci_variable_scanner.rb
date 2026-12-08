# frozen_string_literal: true

module SecretsManagement
  module CiVariablesMigration
    # Runs the Secret Detection scanner that secret push protection uses in-process over CI/CD
    # variable values. Values stay inside this class: callers get rule matches by variable ID.
    class CiVariableScanner
      include Gitlab::Utils::StrongMemoize

      ScanError = Class.new(StandardError)
      DeadlineExceeded = Class.new(ScanError) do
        def initialize(msg = 'Secret detection scan ran past its deadline')
          super
        end
      end
      Finding = Struct.new(:rule_id, :title, keyword_init: true)

      BATCH_SIZE = 100
      SCAN_TIMEOUT_SECONDS = 30
      # Below the call timeout, so one slow value times out alone instead of its whole batch.
      PAYLOAD_TIMEOUT_SECONDS = 5
      FAILED_STATUSES = [
        ::Gitlab::SecretDetection::Core::Status::SCAN_ERROR,
        ::Gitlab::SecretDetection::Core::Status::INPUT_ERROR
      ].freeze
      PAYLOAD_ERROR_STATUSES = [
        ::Gitlab::SecretDetection::Core::Status::SCAN_ERROR,
        ::Gitlab::SecretDetection::Core::Status::PAYLOAD_TIMEOUT
      ].freeze

      # @note Deep-frozen, because every scan in the process shares these rules.
      # @return [Array<Hash>] the push protection rules, parsed once per process
      def self.rules
        @rules ||= Ractor.make_shareable(::Gitlab::SecretDetection::Core::Ruleset.new(logger: logger).rules)
      end

      # @note Warnings and errors only: the scanner logs each scan at info level, and these scans repeat.
      # @return [Gitlab::AppJsonLogger]
      def self.logger
        @logger ||= ::Gitlab::AppJsonLogger.new(::Gitlab::AppJsonLogger.full_log_path, level: ::Logger::WARN)
      end

      # @return [Integer] variables the scanner was given
      attr_reader :variables_count

      # @return [Integer] variables that couldn't be decrypted or scanned, which are left out of the findings.
      #   Values past the gem's findings limit aren't scanned or counted.
      attr_reader :unscanned_count

      # @param runtime_limiter [Gitlab::Metrics::RuntimeLimiter] no scan call starts once it's over time
      def initialize(runtime_limiter:)
        @runtime_limiter = runtime_limiter
        @variables_count = 0
        @unscanned_count = 0
      end

      # @param variables [Enumerable<Ci::Variable>]
      # @return [Hash{Integer => Array<Finding>}] rule matches by variable ID; variables without one are absent
      # @raise [DeadlineExceeded] when the deadline passes
      # @raise [ScanError] when the scanner fails as a whole
      def scan(variables)
        variables.each_slice(BATCH_SIZE).each_with_object({}) do |batch, findings|
          findings.merge!(scan_batch(batch))
        end
      end

      private

      attr_reader :runtime_limiter

      # @param variables [Array<Ci::Variable>] at most BATCH_SIZE
      # @return [Hash{Integer => Array<Finding>}]
      def scan_batch(variables)
        @variables_count += variables.size
        payloads = variables.filter_map { |variable| payload_for(variable) }
        return {} if payloads.empty?

        group_by_variable(scan_payloads(payloads))
      end

      # @param payloads [Array<Gitlab::SecretDetection::GRPC::ScanRequest::Payload>]
      # @return [Array<Gitlab::SecretDetection::Core::Finding>]
      # @raise [ScanError]
      def scan_payloads(payloads)
        remaining = runtime_limiter.max_runtime.to_f - runtime_limiter.elapsed_time
        raise DeadlineExceeded if remaining <= 0

        response = scanner.secrets_scan(payloads,
          timeout: [SCAN_TIMEOUT_SECONDS, remaining].min, payload_timeout: PAYLOAD_TIMEOUT_SECONDS)
        results = response.results.to_a
        timed_out = response.status == ::Gitlab::SecretDetection::Core::Status::SCAN_TIMEOUT
        # A call whose only findings are payload timeouts also reads as SCAN_TIMEOUT.
        # Only a call that timed out returns no results.
        return results if timed_out && results.any?
        raise DeadlineExceeded if timed_out && remaining < SCAN_TIMEOUT_SECONDS
        return skip_batch(payloads) if timed_out

        raise ScanError, "Secret detection scan failed: #{status_name(response.status)}" if failed?(response.status)

        results
      rescue ScanError
        raise
      rescue StandardError => e
        # An error message could quote the value being scanned, so only the class is kept.
        raise ScanError, "Secret detection scan raised #{e.class}", cause: nil
      end

      # @note A batch that runs out of time is left out like a slow value, so the scan goes on.
      # @param payloads [Array<Gitlab::SecretDetection::GRPC::ScanRequest::Payload>]
      # @return [Array] no findings
      def skip_batch(payloads)
        @unscanned_count += payloads.size
        []
      end

      # @param results [Array<Gitlab::SecretDetection::Core::Finding>]
      # @return [Hash{Integer => Array<Finding>}]
      def group_by_variable(results)
        @unscanned_count += results.count { |finding| PAYLOAD_ERROR_STATUSES.include?(finding.status) }

        results
          .select { |finding| finding.status == ::Gitlab::SecretDetection::Core::Status::FOUND }
          .group_by { |finding| finding.payload_id.to_i }
          .transform_values { |matches| matches.map { |m| Finding.new(rule_id: m.type, title: m.description) }.uniq }
      end

      # @note The key gives rules that match an assignment, like `mailgun_api_key=...`, their context. It's
      #   lowercased because the scanner matches keywords case-sensitively, and those rules use lowercase ones.
      # @param variable [Ci::Variable]
      # @return [Gitlab::SecretDetection::GRPC::ScanRequest::Payload, nil] nil, counted as unscanned, when the
      #   value can't be decrypted
      def payload_for(variable)
        ::Gitlab::SecretDetection::GRPC::ScanRequest::Payload.new(
          id: variable.id.to_s,
          data: %(#{variable.key.downcase}="#{variable.value}"),
          offset: 1
        )
      rescue StandardError
        @unscanned_count += 1
        nil
      end

      # @param status [Integer]
      # @return [Boolean]
      def failed?(status)
        FAILED_STATUSES.include?(status)
      end

      # @param status [Integer]
      # @return [String]
      def status_name(status)
        ::Gitlab::SecretDetection::Core::Status.name_by_value(status)
      end

      # @note The rules secret push protection uses. A project's push protection exclusions don't apply.
      # @return [Gitlab::SecretDetection::Core::Scanner]
      def scanner
        ::Gitlab::SecretDetection::Core::Scanner.new(rules: self.class.rules, logger: self.class.logger)
      end
      strong_memoize_attr :scanner
    end
  end
end
