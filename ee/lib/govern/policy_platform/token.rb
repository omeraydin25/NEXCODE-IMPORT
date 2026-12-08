# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Mints the token-exchange JWTs Rails presents to the Policy Platform, in process, as
    # ADR 002 decides: https://gitlab.com/gitlab-org/primitives/policy-platform/-/blob/5b7b2eb1bf520a1596a8e9dafb535db4c3f7687d/docs/adr/002_caller_authentication.md
    # Callers mint after their own permission checks, and mint a new token for each call, a retry included.
    module Token
      AUDIENCE = 'gitlab-policy-platform'
      # Admits the token on reads only, so the token GLAZ holds cannot change a policy.
      READ_AUDIENCE = 'gitlab-policy-platform-read'

      TTL = 5.minutes.to_i

      Error = Class.new(StandardError)
      Refused = Class.new(Error)
      MintFailed = Class.new(Error)

      CompositeIdentityError = Class.new(Refused)
      NotAMemberError = Class.new(Refused)

      class << self
        # @param user [User]
        # @param organization [Organizations::Organization]
        # @return [String]
        # @raise [Refused] the caller is not a User
        # @raise [CompositeIdentityError] the token would name only one of a composite identity's two users
        # @raise [NotAMemberError] the token would claim the member role in an organization the user is not in
        # @raise [MintFailed] signing failed
        def for_user(user, organization:)
          raise Refused, 'cannot mint a Policy Platform token for a caller that is not a user' unless
            user.is_a?(::User)

          raise CompositeIdentityError, 'cannot mint a Policy Platform token for a composite identity' if
            composite?(user)

          issue([AUDIENCE], user, organization)
        end

        # @param organization [Organizations::Organization]
        # @return [String] the token Rails gives GLAZ to fetch every policy in the organization
        # @raise [NotAMemberError] the admin bot is not in the organization
        # @raise [MintFailed] signing failed
        # @note Signed as the organization's admin bot, because no user may be behind the evaluation.
        def for_fetch(organization:)
          issue([AUDIENCE, READ_AUDIENCE], ::Users::Internal.in_organization(organization).admin_bot, organization)
        end

        private

        # @note True for a service account or personal agent, and for the human one acts for in this request,
        #   which is the case POST /api/v4/token_exchange refuses.
        def composite?(user)
          ::Gitlab::Auth::Identity.new(user).composite? ||
            ::Gitlab::Auth::Identity.resolve_composite_identity_actor(user) != user
        end

        def issue(audiences, user, organization)
          raise NotAMemberError, 'cannot mint a Policy Platform token for an organization the user is not in' unless
            user.member_of_organization?(organization)

          sign(audiences, user, organization)
        end

        def sign(audiences, user, organization)
          ::Authn::TokenExchange::TokenIssuer.new(
            audiences: audiences, user: user, organization: organization, ttl: TTL
          ).token
        rescue StandardError => e
          ::Gitlab::ErrorTracking.track_exception(e, policy_platform_token_mint: true, user_id: user.id)

          raise MintFailed, 'Policy Platform token could not be minted'
        end
      end
    end
  end
end
