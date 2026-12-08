# frozen_string_literal: true

module Workforce
  class UnitMembership < ApplicationRecord
    include Workforce::HierarchyScoped
    include Workforce::SyncWritable

    self.table_name = 'workforce_unit_memberships'

    belongs_to :hierarchy, class_name: 'Workforce::Hierarchy', foreign_key: :workforce_hierarchy_id,
      inverse_of: :unit_memberships, optional: false
    belongs_to :person, class_name: 'Workforce::Person', foreign_key: :workforce_person_id,
      inverse_of: :unit_memberships, optional: false
    belongs_to :unit, class_name: 'Workforce::Unit', foreign_key: :workforce_unit_id,
      inverse_of: :memberships, optional: false

    # Always taken from the unit, so index_workforce_unit_memberships_on_person_id_and_unit_type
    # enforces one unit per type for each person. For writes that skip this callback, the
    # foreign key on (workforce_unit_id, unit_type) rejects a type that differs from the unit's.
    before_validation -> { self.unit_type = unit&.unit_type }

    validates :unit_type, presence: true, length: { maximum: 255 }
    validates :unit_type, uniqueness: { scope: :workforce_person_id }
    validate :person_and_unit_in_hierarchy

    scope :in_unit_subtree, ->(unit) do
      in_hierarchy(unit.workforce_hierarchy_id)
        .where(workforce_unit_id: Workforce::Unit.subtree_of(unit).select(:id))
    end

    # @note Read by person, so every batch uses the unique (workforce_person_id, unit_type) index.
    #   No index orders a tenant's memberships for each_batch.
    # @param hierarchy [Workforce::Hierarchy]
    # @param unit_type [String]
    # @param person_ids [Array<Integer>] every person of the hierarchy
    # @return [Hash{Integer => Array(Integer, Integer)}] `workforce_person_id => [id, workforce_unit_id]`
    def self.sync_state(hierarchy, unit_type, person_ids)
      person_ids.each_slice(SYNC_BATCH_SIZE).each_with_object({}) do |ids, state|
        # At most one membership per person and type.
        in_hierarchy(hierarchy).where(workforce_person_id: ids, unit_type: unit_type).limit(ids.size)
          .pluck(:workforce_person_id, :id, :workforce_unit_id)
          .each { |person_id, id, unit_id| state[person_id] = [id, unit_id] }
      end
    end

    # @note A person moving unit is one update. upsert_all skips the unit_type callback, so it is set here.
    # @param hierarchy [Workforce::Hierarchy]
    # @param unit_type [String] the type of every unit in rows
    # @param rows [Array<Hash>] at most SYNC_BATCH_SIZE, each with workforce_person_id and workforce_unit_id
    # @return [void]
    def self.upsert_changed(hierarchy, unit_type, rows)
      upsert_sync_rows(
        hierarchy, rows,
        unique_by: :index_workforce_unit_memberships_on_person_id_and_unit_type,
        on_duplicate: <<~SQL,
          workforce_unit_id = EXCLUDED.workforce_unit_id, updated_at = EXCLUDED.updated_at
          WHERE workforce_unit_memberships.workforce_unit_id IS DISTINCT FROM EXCLUDED.workforce_unit_id
        SQL
        unit_type: unit_type
      )

      nil
    end

    private

    # @note The foreign keys do not stop a membership from linking two tenants.
    def person_and_unit_in_hierarchy
      return if [person, unit].compact.all? { |record| record.workforce_hierarchy_id == workforce_hierarchy_id }

      errors.add(:base, _('Person and unit must belong to the hierarchy of the membership'))
    end
  end
end
