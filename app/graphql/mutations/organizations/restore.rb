# frozen_string_literal: true

module Mutations
  module Organizations
    class Restore < BaseMutation
      graphql_name 'OrganizationRestore'

      include Mutations::RateLimitable

      authorize :restore_organization
      authorize_granular_token permissions: :restore_organization, boundary: :instance, boundary_type: :instance,
        assignable_when: [:admin]

      argument :id,
        Types::GlobalIDType[::Organizations::Organization],
        required: true,
        description: 'ID of the organization to restore.'

      field :organization,
        ::Types::Organizations::OrganizationType,
        null: true,
        description: 'Restored organization.'

      def resolve(id:)
        organization = authorized_find!(id: id)

        verify_rate_limit!

        result = ::Organizations::RestoreService.new(
          organization,
          current_user: current_user
        ).execute

        { organization: result.payload[:organization], errors: result.errors }
      end

      private

      def verify_rate_limit!
        raise_if_rate_limited!(:organization_restore, scope: { user: current_user })
      end
    end
  end
end
