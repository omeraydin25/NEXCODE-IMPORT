# frozen_string_literal: true

module ArtifactRegistry
  # Reads the role each given user holds on the organization's Artifact
  # Registry namespace. The payload maps user id to role key, and leaves out a
  # user with no role and a user the caller may not read.
  class LookupInheritedRolesService < BaseService
    include RoleLookupGuard

    TokenError = Class.new(StandardError)
    MAX_ASSIGNEES = LookupRoleAssignmentsService::MAX_PAGE_SIZE

    def initialize(current_user:, organization:, assignee_ids:)
      @current_user = current_user
      @organization = organization
      @assignee_ids = assignee_ids.map(&:to_s).uniq
    end

    def execute
      lookup_error = role_lookup_error
      return lookup_error if lookup_error

      return success(own_role) unless access_manager?
      # IAM reads an empty subject list as no filter, so it must not be sent.
      return success({}) if assignee_ids.empty? || artifact_registry_namespace_id.nil?
      # The lookup must fit one page, which is how an ignored filter is told apart.
      return error(iam_error_message(:invalid_request), reason: :invalid_request) if assignee_ids.size > MAX_ASSIGNEES

      response = client.lookup(
        objects: [{ id: artifact_registry_namespace_id }],
        kinds: [LookupRoleAssignmentsService::ASSIGNMENT_KIND],
        role_ids: [],
        page_size: assignee_ids.size,
        page_token: nil,
        token: token,
        subjects: assignee_ids.map { |id| { id: id, organization_uuid: organization.uuid } }
      )

      return error(iam_error_message(:unknown), reason: :unknown) if subject_filter_ignored?(response, assignee_ids)

      success(response.relationships.to_h do |relationship|
        [relationship.subject.identity.local_id, Roles.name_for(relationship.role&.id)]
      end)
    rescue ::Authn::IamService::LookupRelationshipsClient::RequestError => e
      error(iam_error_message(e.reason), reason: e.reason)
    rescue TokenError
      error(iam_error_message(:unavailable), reason: :unavailable)
    end

    private

    attr_reader :assignee_ids

    # @note Not AccessManagerCheckService: it answers false when the read fails,
    #   which would report the roles of other users as none held.
    def access_manager?
      return true if Ability.allowed?(current_user, :create_artifact_registry_role_assignment, organization)
      return false unless ::Authn::IamDataAccessService.configured?
      return false unless artifact_registry_namespace_id

      own_namespace_role == :artifact_admin
    end

    # @note IAM lets any caller read their own assignments, so this needs no grant.
    def own_role
      own_id = current_user.id.to_s
      return {} unless assignee_ids.include?(own_id)

      { own_id => own_namespace_role }
    end

    # @note Narrow on purpose: a rescue around the whole read would report a bug as an outage.
    def token
      super
    rescue StandardError => e
      Gitlab::ErrorTracking.track_exception(e)
      raise TokenError
    end

    def success(inherited_roles)
      ServiceResponse.success(payload: { inherited_roles: inherited_roles })
    end

    def client
      ::Authn::IamService::LookupRelationshipsClient.new(timeout: READ_TIMEOUT_SECONDS)
    end
  end
end
