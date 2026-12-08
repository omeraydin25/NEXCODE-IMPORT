# frozen_string_literal: true

module API
  module Entities
    class Integration < Entities::IntegrationBasic
      # Expose serialized properties
      expose :properties, documentation: { type: 'Hash', example: { "token" => "secr3t" } } do |integration, _|
        integration.api_field_names.index_with do |name|
          integration.public_send(name) # rubocop:disable GitlabSecurity/PublicSend -- we're exposing the fields that are allowed to be exposed
        end
      end

      expose :filter,
        if: ->(integration, _) {
          integration.is_a?(::Integrations::Base::ChatNotification) &&
            ::Feature.enabled?(:finer_filters_for_integrations, integration.filter_feature_flag_actor)
        },
        documentation: {
          type: 'Hash',
          example: { 'merge_request' => { 'rules' => [{ 'field' => 'user.username', 'operator' => 'eq',
                                                        'value' => 'alice' }] } }
        }
    end
  end
end
