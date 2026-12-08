# frozen_string_literal: true

module API
  module Entities
    class Application < Grape::Entity
      expose :id, documentation: { type: 'Integer', format: 'int64', example: 1, desc: 'ID of the application.' }
      expose :uid, as: :application_id,
        documentation: { type: 'String',
                         example: '5832fc6e14300a0d962240a8144466eef4ee93ef0d218477e55f11cf12fc3737',
                         desc: 'OAuth client ID of the application. Differs from `id`.' }
      expose :name, as: :application_name,
        documentation: { type: 'String', example: 'MyApplication', desc: 'Name of the application.' }
      expose :redirect_uri, as: :callback_url,
        documentation: { type: 'String', example: 'https://redirect.uri', desc: 'Redirect URI of the application.' }
      expose :confidential, documentation: {
        type: 'Boolean', example: true,
        desc: 'If `true`, the application can securely store client credentials.'
      }
      expose :scopes, documentation: {
        type: 'Array', example: %w[api read_user], desc: 'Scopes available to the application.'
      } do |application|
        application.scopes.to_a
      end
      expose :granular_scopes, using: ::API::Entities::GranularScope,
        if: ->(_, options) { options[:with_granular_scopes] },
        documentation: {
          type: '::API::Entities::GranularScope', is_array: true,
          desc: 'Granular scopes stored on the application, ' \
            'each with `access`, `permissions`, `group_id`, and `project_id`.'
        }
    end
  end
end
