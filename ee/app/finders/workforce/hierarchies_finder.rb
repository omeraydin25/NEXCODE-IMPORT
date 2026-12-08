# frozen_string_literal: true

module Workforce
  # Hierarchies the user can read, within one organization. The SQL starts from the hierarchy rows, one per
  # tenant, and keeps those whose root group the user is a member of or reaches by group share, or all of
  # them for admins in admin mode and organization owners. The ability then decides by role, license and flag.
  class HierarchiesFinder
    def initialize(current_user, organization:)
      @current_user = current_user
      @organization = organization
    end

    def execute
      return Workforce::Hierarchy.none unless current_user && organization

      candidates = candidate_hierarchies.to_a
      groups = candidates.filter_map(&:group)
      ::Preloaders::GroupPolicyPreloader.new(groups, current_user).execute
      ActiveRecord::Associations::Preloader.new(records: groups, associations: :gitlab_subscription).call
      readable = candidates.select { |hierarchy| Ability.allowed?(current_user, :read_workforce_hierarchy, hierarchy) }

      Workforce::Hierarchy.id_in(readable.map(&:id)).with_group_route
    end

    private

    attr_reader :current_user, :organization

    def candidate_hierarchies
      hierarchies = Workforce::Hierarchy.for_top_level_groups_in(organization)
      return hierarchies if current_user.can_admin_all_resources? || current_user.can_update_organization?(organization)

      hierarchies.with_membership_for(current_user)
    end
  end
end
