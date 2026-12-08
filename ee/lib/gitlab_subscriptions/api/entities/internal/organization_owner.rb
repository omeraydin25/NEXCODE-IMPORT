# frozen_string_literal: true

module GitlabSubscriptions
  module API
    module Entities
      module Internal
        class OrganizationOwner < Grape::Entity
          expose :user, using: ::API::Entities::UserSafe

          expose :notification_email, documentation: { type: 'String', example: 'email@example.com' } do |owner, opts|
            owner.user.notification_email_for(opts[:namespace])
          end
        end
      end
    end
  end
end
