# frozen_string_literal: true

module Ai
  module DuoAgentPlatform
    module_function

    def configured?(user:, container:, feature: :duo_agent_platform)
      return false unless container.duo_features_enabled

      feature_setting = ::Ai::FeatureSettingSelectionService.new(
        user, feature, container.root_ancestor
      ).execute.payload

      # SaaS customers always have DWS available
      # Self-managed instances without a feature_setting record also default to cloud-connected models
      #
      # Only self-managed instances with self_hosted? == true need further validation
      return true unless feature_setting&.self_hosted?

      ::Gitlab::DuoWorkflow::Client.self_hosted_url.present?
    end

    def available?(user:, container:, feature: :duo_agent_platform)
      configured?(user:, container:, feature:) &&
        ::Ai::UserAuthorizer.for(user).allowed_to_use?(:duo_agent_platform, root_namespace: container.root_ancestor)
    end
  end
end
