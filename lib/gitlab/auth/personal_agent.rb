# frozen_string_literal: true

module Gitlab
  module Auth
    # A request made with a personal agent's token runs as the agent's owner, limited by the token. The agent is linked
    # to its owner through the composite identity link (agent primary, owner scoped, :authentication).
    #
    # Unlike a Duo composite identity, the owner isn't marked composite_identity_enforced, so Ability runs no second
    # check as the agent, which holds no access of its own.
    module PersonalAgent
      class RefusedError < ::Gitlab::Auth::Identity::IdentityError
        attr_reader :reason

        def initialize(reason)
          @reason = reason
          super("personal agent token refused: #{reason}")
        end
      end

      class << self
        # @param token [PersonalAccessToken]
        # @return [User] the owner when the token belongs to a personal agent, else the token's user
        # @raise [RefusedError] when the token belongs to a personal agent that may not act
        def link_from_personal_access_token!(token)
          agent = token.user
          return agent unless ::Users::PersonalAgents.agent?(agent)

          owner = agent.provisioned_by_user

          refuse!(:personal_agents_disabled) unless enabled_for_owner?(owner)
          refuse!(:legacy_token) unless token.granular?
          refuse!(:agent_inactive) unless agent.active?
          refuse!(:owner_inactive) unless owner.active?

          ::Gitlab::Auth::Identity.new(agent).link!(owner, context: :authentication)
          owner
        end

        # @param error [Gitlab::Auth::Identity::IdentityError] raised by link_from_personal_access_token!
        # @return [String] the auth failure reason logged for the request
        def refusal_reason(error)
          reason = error.is_a?(RefusedError) ? error.reason : :identity_link_failed

          "personal_agent_#{reason}"
        end

        # @param user [User, nil]
        # @return [Boolean] whether a personal agent is acting for `user` in this request
        def acting_for?(user)
          return false unless user.is_a?(::User)

          agent = ::Gitlab::Auth::Identity.find_primary_user_by_scoped_user_id(user.id)
          return false unless ::Users::PersonalAgents.agent?(agent)

          ::Gitlab::Auth::Identity.new(agent).link_context == :authentication
        end

        # @param user [User, nil]
        # @return [User, nil] the user a request made with `user`'s token runs as
        def acting_user(user)
          ::Users::PersonalAgents.agent?(user) ? user.provisioned_by_user : user
        end

        private

        def enabled_for_owner?(owner)
          owner.present? && Feature.enabled?(:personal_agents, owner)
        end

        def refuse!(reason)
          raise RefusedError, reason
        end
      end
    end
  end
end
