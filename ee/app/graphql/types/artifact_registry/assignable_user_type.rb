# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class AssignableUserType < BaseObject
      graphql_name 'ArtifactRegistryAssignableUser'
      description 'An organization user who can be given a role on an Artifact Registry repository.'

      include ::ArtifactRegistry::ExposesInheritedRole

      authorize :read_organization_user
      authorize_granular_token permissions: :read_organization_user, boundary: :instance, boundary_type: :instance

      inherited_role_field(
        directives: granular_scope_directive(
          permissions: :read_artifact_registry_role_assignment, boundary: :instance, boundary_type: :instance),
        token_note: '`null` for a fine-grained access token without the ' \
          '`read_artifact_registry_role_assignment` permission.')

      field :user, ::Types::UserType,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'User who can be given a role.'

      private

      def inherited_role_user_id
        object.user_id
      end

      def inherited_role_organization
        object.organization
      end
    end
  end
end
