# frozen_string_literal:true

module Authn
  module Tokens
    class CiJobToken
      # @note Matches only the bare and the current prefix, because Gitlab::Auth uses it through
      #   {Authn::AgnosticTokenIdentifier.token?} to reject passwords that look like tokens.
      # @param plaintext [String]
      # @return [Boolean]
      def self.prefix?(plaintext)
        prefixes = [::Ci::JobToken::Jwt.token_prefix, ::Ci::Build::TOKEN_PREFIX].uniq
        plaintext.start_with?(*prefixes)
      end

      # @note Also matches JWT job tokens created under an earlier instance prefix.
      #   Use it only where job tokens are authenticated.
      # @param plaintext [String]
      # @return [Boolean]
      def self.prefix_for_authentication?(plaintext)
        ::Authn::TokenField::PrefixHelper.matched_prefix(plaintext, ::Ci::Build::TOKEN_PREFIX).present?
      end

      attr_reader :revocable, :source

      def initialize(plaintext, source)
        @revocable = ::Ci::AuthJobFinder.new(token: plaintext).execute

        @source = source
      end

      def present_with
        ::API::Entities::Ci::JobToken
      end

      def revoke!(_current_user)
        raise ::Authn::AgnosticTokenIdentifier::NotFoundError, 'Not Found' if revocable.blank?

        ServiceResponse.error(message: 'Unsupported token type')
      end
    end
  end
end
