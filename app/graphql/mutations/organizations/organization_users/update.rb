# frozen_string_literal: true

module Mutations
  module Organizations
    module OrganizationUsers
      class Update < Base
        graphql_name 'OrganizationUserUpdate'

        include Mutations::RateLimitable

        authorize :update_organization
        authorize_granular_token permissions: :update_organization_user, boundary: :instance, boundary_type: :instance

        argument :id,
          Types::GlobalIDType[::Organizations::OrganizationUser],
          required: true,
          description: 'ID of the organization user to mutate.'

        def resolve(id:, **args)
          organization_user = authorized_find!(id: id)

          verify_rate_limit!

          result = ::Organizations::OrganizationUsers::UpdateService.new(
            organization_user,
            current_user: current_user,
            params: args
          ).execute

          { organization_user: result.payload[:organization_user], errors: result.errors }
        end

        private

        def verify_rate_limit!
          return unless Feature.enabled?(:organization_rate_limit, current_user)

          # Shared with the REST API, which already enforces this limit.
          raise_if_rate_limited!(:organization_user_update, scope: { user: current_user })
        end
      end
    end
  end
end
