# frozen_string_literal: true

module Ai
  module ToolRules
    # The group paying for a user's Duo usage, when it isn't the container's own top-level group.
    # Its tool rules apply too, strictest wins, so it governs its users without loosening the project's rules.
    module PayingGroup
      # @param user [User, nil] the acting user
      # @param container [Project, Namespace, nil]
      # @return [Group, nil] nil unless another group's rules apply
      def self.for(user:, container:)
        return unless user && container
        return unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
        return unless enabled_anywhere?

        paying = ::Ai::UserAuthorizer.for(user).governing_namespace(container)
        return unless paying.is_a?(::Group)
        return if paying.id == container.root_ancestor.id

        paying if Feature.enabled?(:duo_tool_governance_paying_group, paying)
      end

      # @note Skips the governing namespace lookup while no group has the flag.
      def self.enabled_anywhere?
        # rubocop:disable Gitlab/AvoidFeatureGet -- the actor is the group this lookup finds
        Feature.enabled?(:duo_tool_governance_paying_group, :instance) ||
          !Feature.get(:duo_tool_governance_paying_group).off?
        # rubocop:enable Gitlab/AvoidFeatureGet
      end
      private_class_method :enabled_anywhere?
    end
  end
end
