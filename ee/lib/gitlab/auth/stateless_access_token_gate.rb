# frozen_string_literal: true

module Gitlab
  module Auth
    # Shared gating for every entry point that verifies or issues a
    # StatelessAccessToken, so they can't drift apart.
    #
    # Lives here (not under EE::Gitlab::Auth) since it has no CE counterpart
    # to extend; the EE:: namespace is reserved for extensions of an
    # existing CE class.
    module StatelessAccessTokenGate
      POLICY_STORE_SCOPE = 'read_security_policies'
      DUO_WORKFLOW_SCOPES = (::Gitlab::Auth::AI_WORKFLOW_SCOPES + [::Gitlab::Auth::MCP_SCOPE]).map(&:to_s).freeze

      # @note Runs on every request. The rollout flag is checked only at issuance,
      #   so turning it off stops new JWTs without failing runs that hold one. The
      #   ops flag is the emergency switch that rejects every Duo JWT at once.
      def self.enabled?(token)
        scopes = token.raw_scopes

        policy_store_scoped = scopes.include?(POLICY_STORE_SCOPE)
        duo_scoped = (scopes & DUO_WORKFLOW_SCOPES).any?

        # No caller mixes these today; reject rather than pick one rule and
        # silently ignore the other.
        return false unless [policy_store_scoped, duo_scoped].one?
        return stateless_tokens_enabled? if duo_scoped

        gating_user = token.identities.present? ? token.identity_user : token.user
        ::Feature.enabled?(:security_policy_store_stateless_access_token_auth, gating_user)
      end

      # @note Also checks the ops flag, so new runs fall back to OAuth instead of
      #   getting a JWT that enabled? would reject.
      def self.issuance_enabled?(user)
        stateless_tokens_enabled? &&
          ::Feature.enabled?(:duo_workflow_use_token_issuer, user) &&
          ::CloudConnector::Keys.valid.present?
      end

      # @note SaaS-only, since the tokens exist for routing to a cell. Being SaaS
      #   never changes at runtime, so checking it per request can't fail runs in progress.
      def self.stateless_tokens_enabled?
        ::Gitlab::Saas.feature_available?(:duo_stateless_access_tokens) &&
          ::Feature.enabled?(:duo_workflow_stateless_access_tokens, :instance)
      end
      private_class_method :stateless_tokens_enabled?
    end
  end
end
