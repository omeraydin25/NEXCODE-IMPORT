# frozen_string_literal: true

module ArtifactRegistry
  # Answers what access the current user keeps on a repository without their
  # direct role there: the role they hold on the organization's Artifact
  # Registry namespace, and organization ownership.
  class CurrentUserAccessService < BaseService
    include RoleLookupGuard

    def initialize(current_user:, organization:)
      @current_user = current_user
      @organization = organization
    end

    def execute
      lookup_error = role_lookup_error
      return lookup_error if lookup_error

      inherited_role = own_namespace_role
      namespace_admin = inherited_role == :artifact_admin
      # IAM admits an organization owner with no stored assignment, from the
      # same ownership check the token's `owner` claim is set from.
      owner = current_user.owns_organization?(organization)

      ServiceResponse.success(payload: {
        retains_access: owner || inherited_role.present?,
        remains_admin: owner || namespace_admin,
        can_read_inherited_roles: owner || namespace_admin
      })
    rescue ::Authn::IamService::LookupRelationshipsClient::RequestError => e
      error(iam_error_message(e.reason), reason: e.reason)
    rescue StandardError => e
      # A token failure raises before the client can report it.
      Gitlab::ErrorTracking.track_exception(e)
      error(iam_error_message(:unavailable), reason: :unavailable)
    end
  end
end
