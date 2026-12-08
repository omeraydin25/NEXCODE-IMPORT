# frozen_string_literal: true

module Arkose
  class TokenVerificationService
    attr_reader :session_token, :user, :email, :username, :user_agent, :response

    ARKOSE_LABS_DEFAULT_NAMESPACE = 'client'
    ARKOSE_LABS_DEFAULT_SUBDOMAIN = 'verify-api'

    def initialize(session_token:, user: nil, email: nil, username: nil, user_agent: nil)
      @session_token = session_token
      @user = user
      @email = email
      @username = username
      @user_agent = user_agent
    end

    def execute
      return fallback('Arkose is unavailable') if settings.arkose_fallback_required?(user: user, user_agent: user_agent)
      return ServiceResponse.success unless settings.arkose_challenge_required?(user: user, user_agent: user_agent)

      result = verify_token
      return result if result.success?
      return result unless arkose_down?

      skip_challenge
    end

    private

    def verify_token
      parsed_response = Gitlab::HTTP.perform_request(
        Net::HTTP::Post,
        arkose_verify_url,
        headers: { 'Content-Type': 'application/json' },
        body: body
      ).parsed_response

      @response = ::Arkose::VerifyResponse.new(parsed_response)

      if response.invalid_token?
        logger.log_invalid_token
        AntiAbuse::IdentityVerification::ArkoseFailOpen.track_token_verification_result(success: false)
        return error
      end

      AntiAbuse::IdentityVerification::ArkoseFailOpen.track_token_verification_result(success: true)

      if response.allowlisted? || response.challenge_solved?
        RecordUserDataService.new(response: response, user: user).execute if user
        logger.log_successful_token_verification
        return success
      end

      logger.log_unsolved_challenge
      error
    rescue StandardError => e
      Gitlab::ErrorTracking.track_exception(e)
      logger.log_failed_token_verification
      AntiAbuse::IdentityVerification::ArkoseFailOpen.track_token_verification_result(success: false)

      return fallback('Unrecoverable Arkose error') unless response
      return error if response.invalid_token?
      return success if response.allowlisted? || response.challenge_solved?

      error
    end

    def settings
      ::AntiAbuse::IdentityVerification::Settings
    end

    def body
      data = {
        private_key: settings.arkose_private_api_key,
        session_token: session_token
      }

      if user
        data[:log_data] = user.id.to_s
        data[:email_address] = user.email
      elsif email
        data[:email_address] = email
      end

      Gitlab::Json.generate(data)
    end

    def logger
      @logger ||= ::Arkose::Logger.new(
        session_token: session_token,
        user: user,
        verify_response: response,
        username: username
      )
    end

    def arkose_verify_url
      arkose_labs_namespace = ::Gitlab::CurrentSettings.arkose_labs_namespace
      subdomain = if arkose_labs_namespace == ARKOSE_LABS_DEFAULT_NAMESPACE
                    ARKOSE_LABS_DEFAULT_SUBDOMAIN
                  else
                    "#{arkose_labs_namespace}-verify"
                  end

      "https://#{subdomain}.arkoselabs.com/api/v4/verify/"
    end

    def success
      ServiceResponse.success(payload: { response: response })
    end

    def skip_challenge
      logger.log_challenge_skipped
      fallback('Arkose is down')
    end

    def arkose_down?
      Arkose::StatusService.new.execute.error?
    end

    def fallback(reason)
      fallback_response = AntiAbuse::IdentityVerification::ArkoseFallbackResponse.new(reason)
      RecordUserDataService.new(response: fallback_response, user: user).execute if user

      ServiceResponse.success(payload: { response: fallback_response })
    end

    def error
      ServiceResponse.error(message: 'Captcha was not solved')
    end
  end
end
