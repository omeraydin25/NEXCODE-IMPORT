# frozen_string_literal: true

module ArtifactRegistry
  # An organization's top-level groups, capped at two: enough to tell none, exactly one
  # and several apart. The one group bills for Artifact Registry and scopes its audit events.
  # An organization with no top-level group of its own counts the default-organization group it links.
  module TopLevelGroups
    def self.first_two(organization)
      own = organization.groups.top_level.limit(2).to_a
      return own if own.any? || !linked_groups_enabled?(organization)

      # A stale link (group moved under another group or out of the default organization) is ignored.
      group = organization.organization_linked_group&.group
      return [] unless group&.root? && ::Organizations::Organization.default?(group.organization_id)

      [group]
    end

    def self.audit_scope(organization)
      groups = first_two(organization)

      groups.one? ? groups.first : ::Gitlab::Audit::InstanceScope.new
    end

    # @param project [Project]
    # @return [Organizations::Organization, nil] the Organization linking the project's root group
    def self.linked_organization_for(project)
      # rubocop:disable Gitlab/AvoidFeatureGet -- read-only; the actor is known only after the link lookup
      return unless ::Feature.enabled?(:artifact_registry_linked_group, :instance) ||
        !::Feature.get(:artifact_registry_linked_group).off?
      # rubocop:enable Gitlab/AvoidFeatureGet
      return unless ::Organizations::Organization.default?(project.organization_id)

      # The job request loads the root namespace already; `root_group` would load the group again.
      root = project.root_namespace
      return unless root.is_a?(::Group)

      org_id = ::Organizations::LinkedGroup.organization_id_linked_to(root.id)
      return unless org_id && linked_groups_enabled?(::Organizations::Organization.actor_from_id(org_id))
      # A link outlives a transfer of its root group, so it is ignored once the root moves elsewhere.
      return unless ::Organizations::Organization.default?(root.organization_id) || root.organization_id == org_id

      organization = ::Organizations::Organization.find_by_id(org_id)
      # Links are made only on empty organizations, so another top-level group voids the link.
      # The linked root itself does not count: a transfer moves it before its projects.
      organization unless organization.nil? || organization.groups.top_level.id_not_in(root.id).exists?
    end

    # @note A group in the default organization bills for the organization that links it.
    def self.billing_organization_id(namespace_id, organization_id)
      return organization_id unless ::Organizations::Organization.default?(organization_id)

      ::Organizations::LinkedGroup.organization_id_linked_to(namespace_id) || organization_id
    end

    # @param organization [Organizations::Organization, Feature::ActorWrapper]
    # @note Without the member sync of the link, the organization's users miss the linked group's members.
    def self.linked_groups_enabled?(organization)
      ::Feature.enabled?(:artifact_registry_linked_group, organization) &&
        ::Organizations::LinkedGroup.enabled_for?(organization)
    end
    private_class_method :linked_groups_enabled?
  end
end
