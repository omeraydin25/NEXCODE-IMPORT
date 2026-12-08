# frozen_string_literal:true

module Authn
  class AgnosticTokenIdentifier
    extend Gitlab::Utils::StrongMemoize

    NotFoundError = Class.new(StandardError)
    TOKEN_TYPES = [
      ::Authn::Tokens::DeployToken,
      ::Authn::Tokens::FeedToken,
      ::Authn::Tokens::PersonalAccessToken,
      ::Authn::Tokens::OauthApplicationSecret,
      ::Authn::Tokens::ClusterAgentToken,
      ::Authn::Tokens::RunnerAuthenticationToken,
      ::Authn::Tokens::RunnerRegistrationToken,
      ::Authn::Tokens::CiTriggerToken,
      ::Authn::Tokens::CiJobToken,
      ::Authn::Tokens::FeatureFlagsClientToken,
      ::Authn::Tokens::GitlabSession,
      ::Authn::Tokens::IncomingEmailToken
    ].freeze

    def self.token_for(plaintext, source)
      token_type(plaintext)&.new(plaintext, source)
    end

    def self.token?(plaintext)
      token_type(plaintext).present?
    end

    def self.token_type(plaintext)
      token_types_in_lookup_order.find { |type| type.prefix?(plaintext) }
    end

    def self.token_types
      TOKEN_TYPES
    end

    def self.token_types_in_lookup_order
      strong_memoize(:token_types_in_lookup_order) do
        token_types
          .excluding(
            ::Authn::Tokens::PersonalAccessToken
          )
          .including(
            # The custom personal_access_token_prefix is free-form and can overlap the instance token prefix
            # (for example `ACME` and `ACME-glrt-`), so it is checked last.
            ::Authn::Tokens::PersonalAccessToken
          )
      end
    end
  end
end

Authn::AgnosticTokenIdentifier.prepend_mod_with('Authn::AgnosticTokenIdentifier')
