# frozen_string_literal: true

module Workforce
  module Sync
    # What the integration page shows about a tenant's workforce hierarchy sync.
    class Status
      NO_PEOPLE = { matched: 0, unmatched: 0 }.freeze

      attr_reader :group, :hierarchy

      # @param groups [Array<Group>] the tenants, top-level groups
      # @return [Hash{Integer => Workforce::Sync::Status}] by group ID, only for groups with an active
      #   Workday integration
      def self.for_groups(groups)
        tenants = groups.index_by(&:id).slice(*Integrations::Workday.active_group_ids(groups))
        hierarchies = Workforce::Hierarchy.for_groups(tenants.keys).index_by(&:group_id)

        tenants.to_h { |id, group| [id, new(group, hierarchies[id])] }
      end

      # @param hierarchy_ids [Array<Integer>]
      # @return [Hash{Integer => Hash}] `{ matched:, unmatched: }` by hierarchy ID
      # @note Derived from two index-only counts: no index covers the people without a user.
      def self.people_counts(hierarchy_ids)
        totals = Workforce::Person.in_hierarchy(hierarchy_ids).count_by_hierarchy
        matched = Workforce::Person.matched(hierarchy_ids).count_by_hierarchy

        hierarchy_ids.index_with do |id|
          { matched: matched.fetch(id, 0), unmatched: totals.fetch(id, 0) - matched.fetch(id, 0) }
        end
      end

      # @param group [Group]
      # @param hierarchy [Workforce::Hierarchy, nil] nil until the first sync creates it
      def initialize(group, hierarchy)
        @group = group
        @hierarchy = hierarchy
      end

      def last_sync_status
        hierarchy ? hierarchy.last_sync_status : 'never_run'
      end

      def last_successful_sync_at
        hierarchy&.last_successful_sync_at
      end
    end
  end
end
