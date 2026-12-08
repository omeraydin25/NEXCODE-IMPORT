# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # The IP of the user a server-side turn runs for, signed by Rails for the :execute call. That call reaches
    # Rails from this instance's own address, so group IP restrictions would otherwise check that address instead.
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/639778
    module ExecuteClientIp
      HEADER = 'X-Gitlab-Duo-Workflow-Client-Ip'
      PURPOSE = 'duo_workflow_execute_client_ip'
      EXPIRES_IN = 1.minute

      module_function

      # @note Signs nothing without an IP: IP restrictions skip a request that has none, so the turn keeps
      #   the address it reaches Rails from.
      # @param ip [String, nil]
      # @param workflow [Ai::DuoWorkflows::Workflow]
      # @return [String, nil]
      def sign(ip:, workflow:)
        return if ip.blank?

        verifier.generate(
          { 'ip' => ip, 'workflow_id' => workflow.id, 'user_id' => workflow.user_id },
          purpose: PURPOSE, expires_in: EXPIRES_IN
        )
      end

      # @param signed_ip [String]
      # @param workflow_id [Integer, String] the workflow the request executes
      # @param user [User] the user the request authenticated as
      # @return [ServiceResponse] the IP in the payload, or the reason it was refused
      def verify(signed_ip, workflow_id:, user:)
        claims = verifier.verified(signed_ip.to_s, purpose: PURPOSE)
        return error(:invalid) unless claims.is_a?(Hash) && claims['ip'].present?
        return error(:workflow_mismatch) unless claims['workflow_id'].to_s == workflow_id.to_s
        return error(:user_mismatch) unless claims['user_id'] == user.id

        ServiceResponse.success(payload: { ip: claims['ip'] })
      end

      def verifier
        ActiveSupport::MessageVerifier.new(
          Rails.application.key_generator.generate_key(PURPOSE),
          digest: 'SHA256', serializer: JSON
        )
      end

      def error(reason)
        ServiceResponse.error(message: 'Invalid signed client IP', reason: reason)
      end

      private_class_method :verifier, :error
    end
  end
end
