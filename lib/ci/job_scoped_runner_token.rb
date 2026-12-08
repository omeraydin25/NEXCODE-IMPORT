# frozen_string_literal: true

module Ci
  # A credential that only the runner manager holds, unlike the job token the job's own code receives.
  # Only Rails signs and verifies it, so it uses HMAC with a key derived from `db_key_base`.
  class JobScopedRunnerToken
    HEADER = 'HTTP_JOB_SCOPED_RUNNER_TOKEN'
    TOKEN_PREFIX = 'gljsrt-'
    AUDIENCE = 'gitlab-runner-job-updates'
    HMAC_KEY = 'gitlab-job-scoped-runner-token'
    MAX_TOKEN_BYTESIZE = ::Gitlab::Auth::AuthFinders::MAX_JOB_TOKEN_SIZE_BYTES
    REQUIRED_KEY = 'ci:job:%{job_id}:job_scoped_runner_token_required'
    REQUIRED_TTL_BUFFER = 1.hour # CI_JOB_TOKEN can outlive this token until Rails drops the timed-out job

    class << self
      # @param job [Ci::Build] a job assigned to a runner
      # @return [String]
      def encode(job)
        token = ::JSONWebToken::HMACToken.new(secrets.first)
        token.issuer = Settings.gitlab.host
        token.audience = AUDIENCE
        token.subject = job.id.to_s
        token.expire_time = ::Ci::JobToken::Jwt.expire_time(job)
        token[:runner_id] = job.runner_id
        token[:runner_manager_id] = job.runner_manager.id
        token[:runner_token_sha] = ::Gitlab::CryptoHelper.sha256(job.runner.token)
        ::Ci::JobToken::Jwt.routable_payload(job).each { |claim, value| token[claim] = value }

        ::Authn::TokenField::PrefixHelper.prepend_instance_prefix(TOKEN_PREFIX) + token.encoded
      end

      # @param token [String]
      # @param verify_expiration [Boolean]
      # @return [Ci::JobScopedRunnerToken, nil] nil unless the token has a valid signature
      def decode(token, verify_expiration: true)
        token = token.to_s
        return if token.bytesize > MAX_TOKEN_BYTESIZE

        prefix = ::Authn::TokenField::PrefixHelper.matched_prefix(token, TOKEN_PREFIX)
        return unless prefix

        payload, _header = JWT.decode(
          token.delete_prefix(prefix), secrets, true,
          algorithm: ::JSONWebToken::HMACToken::JWT_ALGORITHM,
          verify_expiration: verify_expiration,
          aud: AUDIENCE, verify_aud: true,
          iss: Settings.gitlab.host, verify_iss: true
        )

        new(payload)
      rescue JWT::DecodeError
        nil
      end

      # @raise [Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError] when Redis is unavailable
      # @note Call after the job's timeout is set, so the mark outlives the job's CI_JOB_TOKEN.
      def mark_required(job)
        ttl = (::Ci::JobToken::Jwt.expire_time(job) - Time.current).ceil + REQUIRED_TTL_BUFFER.to_i

        with_redis { |redis| redis.set(required_key(job), 1, ex: ttl) }
      end

      private

      def required_key(job)
        format(REQUIRED_KEY, job_id: job.id)
      end

      def with_redis(&)
        ::Gitlab::Redis::SharedState.with(&) # rubocop:disable CodeReuse/ActiveRecord -- not ActiveRecord
      end

      # @return [Array<String>]
      # @note Current key first, so tokens signed before a `db_key_base` rotation still verify.
      def secrets
        ::Gitlab::Encryption::KeyProvider[:db_key_base].decryption_keys_current_first
          .map { |key| OpenSSL::HMAC.digest('sha256', key.secret, HMAC_KEY) }
      end
    end

    # @param payload [Hash] the verified claims
    def initialize(payload)
      @payload = payload
    end

    # @return [Ci::Build, nil]
    def job
      ::Ci::Build.find_by_id(payload['sub'])
    end

    # @return [Integer]
    def runner_id
      payload['runner_id']
    end

    # @return [Boolean]
    def expired?
      Time.zone.at(payload['exp']).past?
    end

    private

    attr_reader :payload
  end
end
