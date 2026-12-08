# frozen_string_literal: true

module Users
  module IdentityVerification
    class AuthorizeExternalParticipants
      GRANDFATHERED_BEFORE = Time.utc(2026, 12, 10).freeze

      attr_reader :user, :root_namespace

      def self.for_project(user:, project:)
        new(user: user, root_namespace: project.root_namespace)
      end

      def initialize(user:, root_namespace:)
        @user = user
        @root_namespace = root_namespace
      end

      def identity_verification_required?
        return false unless user
        return false unless enforced?
        return false if grandfathered?
        return false if paid_namespace?

        !user.identity_verified?
      end

      def error_response
        log_refusal

        ServiceResponse.error(message: error_message, reason: :identity_verification_required)
      end

      private

      def log_refusal
        ::Gitlab::AppLogger.info(
          ::Labkit::Fields::LOG_MESSAGE => 'Identity verification required to add external email participants',
          ::Labkit::Fields::CLASS_NAME => self.class.name,
          ::Labkit::Fields::GL_USER_ID => user.id,
          ::Labkit::Fields::GL_ROOT_NAMESPACE_ID => root_namespace.id,
          plan: root_namespace.actual_plan_name
        )
      end

      def error_message
        format(
          s_('ServiceDesk|You must verify your identity to add external email participants. ' \
            'Verify your identity at %{url} and try again.'),
          url: ::Gitlab::Routing.url_helpers.identity_verification_url
        )
      end

      def enforced?
        ::Gitlab::Saas.feature_available?(:identity_verification) &&
          ::Feature.enabled?(:service_desk_external_participants_identity_verification, root_namespace)
      end

      def grandfathered?
        user.created_at < GRANDFATHERED_BEFORE
      end

      def paid_namespace?
        root_namespace.actual_plan.paid_excluding_trials?(exclude_oss: true)
      end
    end
  end
end
