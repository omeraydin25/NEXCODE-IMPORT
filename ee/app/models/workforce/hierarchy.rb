# frozen_string_literal: true

module Workforce
  class Hierarchy < ApplicationRecord
    self.table_name = 'workforce_hierarchies'

    belongs_to :integration, class_name: 'Integrations::Workday', optional: false
    belongs_to :group, optional: true
    belongs_to :organization, class_name: 'Organizations::Organization', optional: true

    has_many :people, class_name: 'Workforce::Person', foreign_key: :workforce_hierarchy_id, inverse_of: :hierarchy
    has_many :units, class_name: 'Workforce::Unit', foreign_key: :workforce_hierarchy_id, inverse_of: :hierarchy
    has_many :unit_memberships, class_name: 'Workforce::UnitMembership', foreign_key: :workforce_hierarchy_id,
      inverse_of: :hierarchy

    # Written by the sync in https://gitlab.com/gitlab-org/gitlab/-/work_items/629840.
    enum :last_sync_status, { never_run: 0, success: 1, failed: 2 }, prefix: true
    # An open set: append new reasons, and never change a stored integer.
    enum :last_sync_failure_reason, { source_failed: 0, report_invalid: 1, apply_failed: 2, report_empty: 3 },
      prefix: true

    validates_with ExactlyOnePresentValidator, fields: %i[group_id organization_id]
    validates :last_sync_failure_reason, presence: true, if: :last_sync_status_failed?
    validates :last_sync_failure_reason, absence: true, unless: :last_sync_status_failed?
    # The tenant on GitLab.com is the root group.
    validates :group, top_level_group: true

    scope :with_group_route, -> { preload(group: :route) }
    scope :for_groups, ->(groups) { where(group_id: groups) }

    # Drives from the few hierarchy rows, so admins never list every top-level group.
    scope :for_top_level_groups_in, ->(organization) do
      joins(:group).merge(Group.in_organization(organization).top_level).with_group_route
    end

    # Role grants are left to the ability. This keeps hierarchies whose root group the user is connected to
    # by a membership or a group share, checked with EXISTS instead of expanding the user's memberships.
    scope :with_membership_for, ->(user) do
      memberships = user.group_members
      direct = memberships.where('members.source_id = workforce_hierarchies.group_id')
      shared = GroupGroupLink
        .where('group_group_links.shared_group_id = workforce_hierarchies.group_id')
        .where(memberships.where('members.source_id = group_group_links.shared_with_group_id').arel.exists)

      where(direct.arel.exists.or(shared.arel.exists))
    end

    # @note When two first syncs of a tenant run at once, the one that loses the create raises and its retry finds
    #   the row.
    # @param integration [Integrations::Workday]
    # @return [Workforce::Hierarchy]
    def self.find_or_create_for_integration!(integration)
      find_or_create_by!(integration: integration) { |hierarchy| hierarchy.group = integration.group }
    end

    # Called by the group and organization destroy services, so a tenant with tens of thousands
    # of rows is not deleted by a single foreign key cascade. Memberships go first, so that
    # deleting people and units cascades to nothing.
    def self.delete_for_tenant(group: nil, organization: nil)
      batch_size = BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE
      # A tenant has at most one hierarchy.
      hierarchy = find_by(group: group, organization: organization)
      return unless hierarchy

      Workforce::SyncDefect.delete_for_hierarchy(hierarchy)

      [Workforce::UnitMembership, Workforce::Person, Workforce::Unit].each do |model|
        loop do
          break if model.in_hierarchy(hierarchy).limit(batch_size).delete_all < batch_size
        end
      end

      hierarchy.delete
    end
  end
end
