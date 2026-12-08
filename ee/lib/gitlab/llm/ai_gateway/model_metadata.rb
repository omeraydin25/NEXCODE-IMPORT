# frozen_string_literal: true

module Gitlab
  module Llm
    module AiGateway
      class ModelMetadata
        # @param feature_setting [Ai::FeatureSetting, Ai::ModelSelection::FeaturesConfigurable, nil]
        # @param user [User, nil] the user of the request. With a user, a pinned model that the model
        #   definitions no longer list for the feature is sent without identifier. Code Suggestions passes
        #   no user, because it remaps retired pins itself.
        def initialize(feature_setting: nil, user: nil)
          @feature_setting = feature_setting
          @user = user
        end

        def to_params
          model_info = feature_setting&.model_metadata_params

          return without_unlisted_pinned_model(model_info) if model_info

          amazon_q_params if ::Ai::AmazonQ.connected?
        end

        private

        attr_reader :feature_setting, :user

        def without_unlisted_pinned_model(model_info)
          return model_info unless unlisted_pinned_model?

          log_unlisted_pinned_model
          model_info.merge(identifier: nil)
        end

        # A namespace or an instance keeps its pinned model after AI Gateway stops listing it
        # for the feature, for example when the model is removed from the feature. Without an
        # identifier, AI Gateway serves the feature's default model.
        def unlisted_pinned_model?
          # The model definitions differ by user, so only a caller that passes the user gets the check.
          return false unless user
          return false unless feature_setting.is_a?(::Ai::ModelSelection::FeaturesConfigurable)
          return false unless feature_setting.pinned_model?

          parser = ::Ai::ModelSelection::ModelDefinitions.fetch(user).parser
          # Keep the pinned model when the definitions are not available, for example with an
          # offline license, or do not have the feature.
          return false unless parser&.definition_for_feature(feature_setting.feature)

          parser.listed_model_refs_for_feature(feature_setting.feature).exclude?(feature_setting.offered_model_ref)
        end

        # AI Gateway no longer gets the pinned model, so this log is the record of the settings to clean up.
        def log_unlisted_pinned_model
          Gitlab::AppLogger.info(
            message: 'Sending no model identifier for a pinned model that AI Gateway does not list',
            event: 'unlisted_pinned_model',
            feature: feature_setting.feature,
            pinned_model_ref: feature_setting.offered_model_ref,
            Labkit::Fields::GL_NAMESPACE_ID => feature_setting.try(:namespace_id),
            ai_component: 'model_selection'
          )
        end

        def amazon_q_params
          {
            provider: :amazon_q,
            name: :amazon_q,
            role_arn: amazon_q_settings.amazon_q_role_arn
          }
        end

        def amazon_q_settings
          ::Ai::Setting.for_current_or_default_organization
        end
      end
    end
  end
end
