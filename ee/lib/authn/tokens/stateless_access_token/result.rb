# frozen_string_literal: true

module Authn
  module Tokens
    class StatelessAccessToken
      # Returned by StatelessAccessToken.issue; duck-types the interface callers
      # already expect from an OauthAccessToken (plaintext_token, scopes,
      # expires_in, expires_at). `id` is the jti, as on StatelessAccessToken.
      Result = Struct.new(:id, :plaintext_token, :scopes, :expires_in, :expires_at, keyword_init: true)
    end
  end
end
