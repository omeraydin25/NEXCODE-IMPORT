# frozen_string_literal: true

module Gitlab
  module Llm
    module AiGateway
      module AgentPlatform
        class ModelMetadata
          HEADER_KEY = 'x-gitlab-agent-platform-model-metadata'

          def initialize(feature_setting:, user: nil, effort: nil)
            @feature_setting = feature_setting
            @user = user
            @effort = effort
          end

          def execute
            @feature_setting = feature_setting.build_with_offered_model_ref(nil) if restricted_and_ineligible?

            model_metadata = ::Gitlab::Llm::AiGateway::ModelMetadata.new(feature_setting: feature_setting, user: user)
              .to_params
            return {} unless model_metadata.present?

            # The user's reasoning effort level; AI Gateway keeps it only when the model lists it.
            model_metadata = model_metadata.merge(effort: effort) if effort.present?

            { HEADER_KEY => model_metadata.to_json }
          end

          private

          attr_reader :feature_setting, :user, :effort

          # A namespace-restricted model (e.g. Mythos) can become ineligible after being selected,
          # so the pinned selection is rechecked here, where every caller resolves its model.
          def restricted_and_ineligible?
            model_ref = feature_setting.try(:offered_model_ref)
            return false if model_ref.blank?

            !::Gitlab::Ai::ModelSelection::RestrictedNamespaceModels.namespace_eligible?(
              feature_setting.try(:namespace), model_ref
            )
          end
        end
      end
    end
  end
end
