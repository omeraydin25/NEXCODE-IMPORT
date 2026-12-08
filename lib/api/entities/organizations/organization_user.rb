# frozen_string_literal: true

module API
  module Entities
    module Organizations
      class OrganizationUser < Grape::Entity
        include ::Gitlab::Allowable

        expose :user_id, documentation: { type: 'Integer', format: 'int64', example: 1, desc: 'ID of the user.' }
        expose :username,
          documentation: { type: 'String', example: 'jane_doe', desc: 'Username of the user.' } do |organization_user|
          organization_user.user.username
        end
        expose :bot, documentation: {
          type: 'Boolean', example: false, desc: 'If `true`, the user is a bot.'
        } do |organization_user|
          organization_user.user.bot?
        end
        expose :access_level,
          documentation: {
            type: 'String',
            example: 'owner',
            desc: 'Access level of the user in the organization, either `default` or `owner`. Users with the ' \
              '`owner` access level are organization administrators. Returned only to instance administrators, ' \
              'auditors, and organization administrators.'
          },
          if: ->(_, options) { can?(options[:current_user], :read_user_access_level, options[:organization]) }
      end
    end
  end
end
