# frozen_string_literal: true

module Workforce
  # For models that belong to one Workforce::Hierarchy and copy its tenant keys.
  # The including model declares `belongs_to :hierarchy`.
  module HierarchyScoped
    extend ActiveSupport::Concern

    included do
      belongs_to :group, optional: true
      belongs_to :organization, class_name: 'Organizations::Organization', optional: true

      populate_sharding_key :group_id, source: :hierarchy
      populate_sharding_key :organization_id, source: :hierarchy

      validates_with ExactlyOnePresentValidator, fields: %i[group_id organization_id]
      # Copied from the hierarchy, whose tenant on GitLab.com is the root group.
      validates :group, top_level_group: true

      # Every read is scoped to one hierarchy, which keeps a tenant's rows out of
      # another tenant's results and lets the composite indexes be used.
      scope :in_hierarchy, ->(hierarchy) { where(workforce_hierarchy_id: hierarchy) }
    end
  end
end
