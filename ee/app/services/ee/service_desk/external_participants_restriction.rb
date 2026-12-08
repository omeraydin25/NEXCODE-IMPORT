# frozen_string_literal: true

module EE
  module ServiceDesk
    module ExternalParticipantsRestriction
      extend ::Gitlab::Utils::Override

      private

      override :external_participants_error
      def external_participants_error
        authorizer = ::Users::IdentityVerification::AuthorizeExternalParticipants
          .for_project(user: current_user, project: project)

        authorizer.error_response if authorizer.identity_verification_required?
      end
    end
  end
end
