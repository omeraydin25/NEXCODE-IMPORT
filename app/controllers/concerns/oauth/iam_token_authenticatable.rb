# frozen_string_literal: true

module Oauth
  module IamTokenAuthenticatable
    extend ActiveSupport::Concern
    include Gitlab::Utils::StrongMemoize

    private

    # @note Accepts IAM-issued JWTs before the Doorkeeper lookup. Memoizes nil like the base method:
    #   https://github.com/doorkeeper-gem/doorkeeper/blob/v5.9.1/lib/doorkeeper/rails/helpers.rb#L72-L79
    def doorkeeper_token
      iam_oauth_token || super
    end
    strong_memoize_attr :doorkeeper_token

    def iam_oauth_token
      raw_token = Doorkeeper::OAuth::Token.from_request(
        request, *Doorkeeper.config.access_token_methods
      )

      return unless raw_token

      ::Authn::Tokens::IamOauthToken.from_jwt(raw_token)
    end
  end
end
