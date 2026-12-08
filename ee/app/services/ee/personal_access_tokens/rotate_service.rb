# frozen_string_literal: true

module EE
  module PersonalAccessTokens
    module RotateService
      extend ::Gitlab::Utils::Override

      override :execute
      def execute
        super.tap do |response|
          audit_rotation(response)
        end
      end

      private

      # @note Rotation bypasses the audited create and revoke services, so it is
      #   audited here. Failures follow the create and revoke convention:
      #   "Attempted to" for PATs, `*_rotation_failed` for group/project tokens.
      def audit_rotation(response)
        audit_resource = rotation_resource
        token_type = rotation_token_type(audit_resource)
        new_token = response.payload[:personal_access_token] if response.success?

        ::Gitlab::Audit::Auditor.audit(
          name: rotation_event_name(token_type, response),
          author: current_user,
          scope: audit_resource || current_user,
          target: audit_resource ? (new_token || token) : target_user,
          target_details: target_user.name,
          message: rotation_message(token_type, response, new_token),
          additional_details: rotation_details(new_token)
        )
      end

      def rotation_event_name(token_type, response)
        return "#{token_type}_rotated" if response.success? || token_type == 'personal_access_token'

        "#{token_type}_rotation_failed"
      end

      def rotation_message(token_type, response, new_token)
        type = token_type.humanize(capitalize: false)

        if new_token
          "Rotated #{type}: revoked token with id #{token.id}, created token with id #{new_token.id}"
        else
          "Attempted to rotate #{type} with id #{token.id} but failed with message: #{response.message}"
        end
      end

      def rotation_details(new_token)
        token_ids = if new_token
                      { revoked_token_id: token.id, created_token_id: new_token.id }
                    else
                      { token_id: token.id }
                    end

        token_ids.merge(
          token_name: token.name,
          scopes: (new_token || token).scopes,
          expires_at: new_token&.expires_at&.iso8601,
          impersonation: (true if token.impersonation)
        ).compact
      end

      # @note Self-rotation of a group or project access token
      #   (`POST /:resource/:id/access_tokens/self/rotate`) uses this service
      #   without a resource, so fall back to the bot user's group or project.
      def rotation_resource
        resource || target_user.resource_bot_resource
      end

      def rotation_token_type(audit_resource)
        case audit_resource
        when ::Group then 'group_access_token'
        when ::Project then 'project_access_token'
        else 'personal_access_token'
        end
      end

      override :enforced_expiration_date
      def enforced_expiration_date
        return unless EE::Gitlab::PersonalAccessTokens::ServiceAccountTokenValidator.new(target_user).expiry_enforced?

        max_pat_lifetime_duration =
          EE::Gitlab::PersonalAccessTokens::ExpiryDateCalculator.new(target_user).max_expiry_date

        min_expiry(default_expiration_date, max_pat_lifetime_duration)
      end

      def min_expiry(expiry, limit)
        return expiry unless expiry && limit

        expiry < limit ? expiry : limit
      end
    end
  end
end
