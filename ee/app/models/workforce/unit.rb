# frozen_string_literal: true

module Workforce
  class Unit < ApplicationRecord
    # Gives `within(traversal_ids)`, the half-open range scan served by
    # index_workforce_units_on_hierarchy_id_and_traversal_ids.
    include Namespaces::Traversal::Traversable
    include Workforce::HierarchyScoped
    include Workforce::SyncWritable

    self.table_name = 'workforce_units'

    belongs_to :hierarchy, class_name: 'Workforce::Hierarchy', foreign_key: :workforce_hierarchy_id,
      inverse_of: :units, optional: false

    has_many :memberships, class_name: 'Workforce::UnitMembership', foreign_key: :workforce_unit_id,
      inverse_of: :unit

    # Memberships hold a copy of the type, which a change here would leave stale.
    attr_readonly :unit_type

    validates :external_xid, :unit_type, :name, presence: true
    validates :external_xid, :parent_external_xid, :manager_external_xid, :unit_type, :name,
      length: { maximum: 255 }

    scope :ordered_by_id, -> { order(:id) }
    scope :with_unit_type, ->(unit_type) { where(unit_type: unit_type) }
    scope :including_hierarchy_group, -> { includes(hierarchy: :group) }
    scope :of_type, ->(hierarchy, unit_type) { in_hierarchy(hierarchy).with_unit_type(unit_type) }
    scope :roots, ->(hierarchy, unit_type) { of_type(hierarchy, unit_type).where(parent_external_xid: nil) }
    # Filtered by type as well as by path: nothing in the database stops a path
    # from running through a unit of another type.
    scope :subtree_of, ->(unit) do
      # A unit is inserted with its parent's path and its own id is appended after, so until then the path
      # would match the parent's subtree.
      next none unless unit.traversal_ids.last == unit.id

      of_type(unit.workforce_hierarchy_id, unit.unit_type).within(unit.traversal_ids)
    end

    scope :for_person, ->(person) do
      in_hierarchy(person.workforce_hierarchy_id)
        .where(id: Workforce::UnitMembership.in_hierarchy(person.workforce_hierarchy_id)
          .where(workforce_person_id: person).select(:workforce_unit_id))
    end

    SYNCED_ATTRIBUTES = %i[name parent_external_xid manager_external_xid traversal_ids].freeze

    # @param hierarchy [Workforce::Hierarchy]
    # @param unit_type [String]
    # @return [Hash{String => Hash}] `external_xid => { id:, name:, parent_external_xid:, manager_external_xid:,
    #   traversal_ids: }`
    def self.sync_state(hierarchy, unit_type)
      columns = [:id, *SYNCED_ATTRIBUTES]

      pluck_in_sync_batches(of_type(hierarchy, unit_type), :external_xid, *columns)
        .to_h { |xid, *values| [xid, columns.zip(values).to_h] }
    end

    # @param hierarchy [Workforce::Hierarchy]
    # @param unit_type [String]
    # @param rows [Array<Hash>] at most SYNC_BATCH_SIZE, each with external_xid and SYNCED_ATTRIBUTES
    # @return [Hash{String => Integer}] `external_xid => id` of the units written
    def self.upsert_changed(hierarchy, unit_type, rows)
      upsert_sync_rows(
        hierarchy, rows,
        unique_by: :index_workforce_units_on_hierarchy_id_type_and_external_xid,
        on_duplicate: <<~SQL,
          name = EXCLUDED.name, parent_external_xid = EXCLUDED.parent_external_xid,
          manager_external_xid = EXCLUDED.manager_external_xid, traversal_ids = EXCLUDED.traversal_ids,
          updated_at = EXCLUDED.updated_at
          WHERE (workforce_units.name, workforce_units.parent_external_xid, workforce_units.manager_external_xid,
            workforce_units.traversal_ids)
            IS DISTINCT FROM (EXCLUDED.name, EXCLUDED.parent_external_xid, EXCLUDED.manager_external_xid,
            EXCLUDED.traversal_ids)
        SQL
        returning: %w[external_xid id],
        unit_type: unit_type
      ).rows.to_h
    end

    # @note A new unit is inserted with its parent's path, and gets its own id here, once the id exists.
    # @param hierarchy [Workforce::Hierarchy]
    # @param ids [Array<Integer>] at most SYNC_BATCH_SIZE
    # @return [void]
    def self.append_own_ids(hierarchy, ids)
      in_hierarchy(hierarchy).id_in(ids).update_all('traversal_ids = array_append(traversal_ids, id)')

      nil
    end
  end
end
