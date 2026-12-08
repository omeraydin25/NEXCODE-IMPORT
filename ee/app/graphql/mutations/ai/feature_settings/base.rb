# frozen_string_literal: true

module Mutations
  module Ai
    module FeatureSettings
      # rubocop: disable GraphQL/GraphqlName -- It's an abstraction not meant to be used in the schema
      class Base < BaseMutation
        field :ai_feature_settings,
          [::Types::Ai::FeatureSettings::FeatureSettingType],
          null: false,
          description: 'List of AI feature settings after mutation.'

        private

        def check_feature_access!
          return if Ability.allowed?(current_user, :update_ai_feature_setting)

          raise_resource_not_available_error!
        end
      end
      # rubocop: enable GraphQL/GraphqlName
    end
  end
end
