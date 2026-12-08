# frozen_string_literal: true

module Workforce
  class Person < ApplicationRecord
    include Workforce::HierarchyScoped
    include Workforce::SyncWritable

    self.table_name = 'workforce_people'

    ignore_columns %i[manager_external_xid traversal_ids full_name], remove_with: '19.9', remove_after: '2027-01-21'

    belongs_to :hierarchy, class_name: 'Workforce::Hierarchy', foreign_key: :workforce_hierarchy_id,
      inverse_of: :people, optional: false
    # A person outlives the user they were matched to: the foreign key nullifies on delete,
    # and being unmatched is an expected state, not an error. The row is the tenant's HR
    # record, not account data: the sync removes people who leave
    # (https://gitlab.com/gitlab-org/gitlab/-/work_items/629839), and deleting the integration
    # removes all of the tenant's people (https://gitlab.com/gitlab-org/gitlab/-/work_items/629842).
    belongs_to :user, optional: true

    has_many :unit_memberships, class_name: 'Workforce::UnitMembership', foreign_key: :workforce_person_id,
      inverse_of: :person

    validates :external_xid, presence: true
    validates :external_xid, length: { maximum: 255 }

    scope :matched, ->(hierarchy) { in_hierarchy(hierarchy).where.not(user_id: nil) }
    scope :unmatched, ->(hierarchy) { in_hierarchy(hierarchy).where(user_id: nil) }
    scope :for_user, ->(hierarchy, user) { in_hierarchy(hierarchy).where(user_id: user) }
    scope :in_unit_subtree, ->(unit) do
      in_hierarchy(unit.workforce_hierarchy_id)
        .where(id: Workforce::UnitMembership.in_unit_subtree(unit).select(:workforce_person_id))
    end

    # @return [Hash{Integer => Integer}] number of people by hierarchy ID, without the empty hierarchies
    def self.count_by_hierarchy
      group(:workforce_hierarchy_id).count
    end

    # @param hierarchy [Workforce::Hierarchy]
    # @return [Hash{String => Array(Integer, Integer)}] `external_xid => [id, user_id]`
    def self.sync_state(hierarchy)
      pluck_in_sync_batches(in_hierarchy(hierarchy), :external_xid, :id, :user_id)
        .to_h { |xid, id, user_id| [xid, [id, user_id]] }
    end

    # @param hierarchy [Workforce::Hierarchy]
    # @param ids [Array<Integer>] at most SYNC_BATCH_SIZE
    # @return [void]
    def self.unlink_users(hierarchy, ids)
      in_hierarchy(hierarchy).id_in(ids).update_all(user_id: nil, updated_at: Time.current)

      nil
    end

    # @param hierarchy [Workforce::Hierarchy]
    # @param rows [Array<Hash>] at most SYNC_BATCH_SIZE, each with external_xid and user_id
    # @return [Hash{String => Integer}] `external_xid => id` of the people written
    def self.upsert_changed(hierarchy, rows)
      upsert_sync_rows(
        hierarchy, rows,
        unique_by: :index_workforce_people_on_hierarchy_id_and_external_xid,
        on_duplicate: <<~SQL,
          user_id = EXCLUDED.user_id, updated_at = EXCLUDED.updated_at
          WHERE workforce_people.user_id IS DISTINCT FROM EXCLUDED.user_id
        SQL
        returning: %w[external_xid id]
      ).rows.to_h
    end

    def self.matched_user_ids_in_unit_subtrees(units, limit:)
      hierarchy_ids = units.map(&:workforce_hierarchy_id).uniq
      unit_ids = units.map { |unit| Workforce::Unit.subtree_of(unit) }.reduce(:or).select(:id)
      person_ids = Workforce::UnitMembership.in_hierarchy(hierarchy_ids)
        .where(workforce_unit_id: unit_ids).select(:workforce_person_id)

      in_hierarchy(hierarchy_ids).where(id: person_ids).where.not(user_id: nil)
        .distinct.limit(limit).pluck(:user_id)
    end
  end
end
