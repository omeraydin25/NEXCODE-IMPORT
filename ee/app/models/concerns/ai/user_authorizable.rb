# frozen_string_literal: true

module Ai
  module UserAuthorizable
    extend ActiveSupport::Concern

    UNPAID_ENABLEMENT_TYPES = %w[duo_core tier].freeze

    THROUGH_NAMESPACE_ACCESS_FEATURE_MAP = {
      explain_vulnerability: :duo_classic,
      resolve_vulnerability: :duo_classic,
      summarize_review: :duo_classic,
      generate_description: :duo_classic,
      generate_commit_message: :duo_classic,
      chat: :duo_classic,
      duo_chat: :duo_classic,
      summarize_new_merge_request: :duo_classic,
      categorize_question: :duo_classic,
      review_merge_request: :duo_classic,
      glab_ask_git_command: :duo_classic,
      code_suggestions: :duo_classic,
      troubleshoot_job: :duo_classic,
      ask_build: :duo_classic,
      ask_issue: :duo_classic,
      ask_epic: :duo_classic,
      ask_merge_request: :duo_classic,
      ask_commit: :duo_classic,
      summarize_comments: :duo_classic,
      duo_workflow: :duo_agent_platform,
      duo_agent_platform: :duo_agent_platform,
      agentic_chat: :duo_agent_platform,
      ai_catalog: :duo_agent_platform,
      ai_catalog_flows: :duo_agent_platform
    }.freeze

    Response = Struct.new(
      :allowed?,
      :namespace_ids,
      :namespace_ids_from_all_addons,
      :enablement_type,
      :authorized_by_duo_core,
      keyword_init: true
    ) do
      def initialize(**kwargs)
        kwargs[:namespace_ids_from_all_addons] ||= kwargs[:namespace_ids]
        super
      end

      def unpaid?
        UNPAID_ENABLEMENT_TYPES.include?(enablement_type)
      end

      # A cached response is shared by every caller in the request, so freeze the arrays too.
      def freeze
        namespace_ids.freeze
        namespace_ids_from_all_addons.freeze
        super
      end
    end

    included do
      def allowed_to_use?(...)
        ::Ai::UserAuthorizer.for(self).allowed_to_use?(...)
      end

      def allowed_to_use(ai_feature, root_namespace: nil, **options)
        # Without a root namespace, `Ai::UserAuthorizer#governing_namespace` falls back to the
        # project or group from the application context, and that context can change during a request.
        cache_key = [
          :duo_allowed_to_use, id, ai_feature, root_namespace&.id, options,
          Gitlab::ApplicationContext.current_context_attribute(:project),
          Gitlab::ApplicationContext.current_context_attribute(:root_namespace)
        ]

        Gitlab::SafeRequestStore.fetch(cache_key) do
          auth_user = authorization_user
          next auth_user.allowed_to_use(ai_feature, root_namespace: root_namespace, **options) if auth_user != self

          response = ::Ai::UserAuthorizer.for(self)
            .duo_entitlement(ai_feature, root_namespace: root_namespace, **options)

          apply_identity_verification_gate(response, ai_feature, root_namespace).freeze
        end
      end

      private

      def apply_identity_verification_gate(response, ai_feature, root_namespace)
        return response unless identity_verification_required?(ai_feature, root_namespace, entitlement: response)

        denied_response
      end

      def denied_response
        Response.new(allowed?: false, namespace_ids: [], authorized_by_duo_core: false)
      end

      def identity_verification_required?(ai_feature, root_namespace, entitlement: nil)
        ::Users::IdentityVerification::AuthorizeDuo.new(
          user: self, ai_feature: ai_feature, root_namespace: root_namespace, entitlement: entitlement
        ).identity_verification_required?
      end
    end
  end
end
