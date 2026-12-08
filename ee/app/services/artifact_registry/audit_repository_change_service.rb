# frozen_string_literal: true

module ArtifactRegistry
  # Records a repository change that Artifact Registry has already applied.
  class AuditRepositoryChangeService
    def initialize(organization:, current_user:, event_name:, repository_name:)
      @organization = organization
      @current_user = current_user
      @event_name = event_name
      @repository_name = repository_name
    end

    # @note The change is already applied, so an audit failure is reported, not raised.
    #   The block returns the message and details, so errors building them are caught too.
    def execute
      attributes = yield

      ::Gitlab::Audit::Auditor.audit(
        name: event_name,
        author: current_user,
        scope: TopLevelGroups.audit_scope(organization),
        target: ::Gitlab::Audit::NullTarget.new,
        target_details: repository_name,
        message: attributes[:message],
        additional_details: attributes.fetch(:additional_details, {}).merge(
          repository_name: repository_name,
          artifact_registry_namespace_id: organization.artifact_registry_namespace_mapping.ar_namespace_id
        )
      )
    rescue StandardError => e
      ::Gitlab::ErrorTracking.track_exception(
        e, event_name: event_name, organization_id: organization.id, repository_name: repository_name
      )
    end

    private

    attr_reader :organization, :current_user, :event_name, :repository_name
  end
end
