# frozen_string_literal: true

module Users
  # A personal agent is a service account owned by one user, recorded in its provisioned_by_user_id.
  module PersonalAgents
    MAX_AGENTS_PER_OWNER = 10

    # @param user [User, nil]
    # @return [Boolean]
    def self.agent?(user)
      return false unless user

      user.service_account? && user.provisioned_by_user_id.present?
    end

    # @note The authors whose events count as the user's contributions on their profile. An agent's
    #   events always show on the agent's own profile.
    # @param user [User]
    # @return [Array<Integer>] the user, plus their personal agents when they chose to show them
    def self.contribution_author_ids(user)
      return [user.id] unless Feature.enabled?(:personal_agents, user) && user.include_agent_contributions

      agents = user.personal_agents.without_states(*User::BLOCKED_STATES).with_public_profile

      [user.id, *agents.order(:id).limit(MAX_AGENTS_PER_OWNER).pluck_primary_key]
    end
  end
end
