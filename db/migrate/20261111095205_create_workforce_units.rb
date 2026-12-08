# frozen_string_literal: true

class CreateWorkforceUnits < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  SHARDING_KEY_CONSTRAINT = 'check_workforce_units_sharding_key'
  EXTERNAL_XID_INDEX = 'index_workforce_units_on_hierarchy_id_type_and_external_xid'
  TYPE_AND_ID_INDEX = 'index_workforce_units_on_hierarchy_id_type_and_id'
  PARENT_INDEX = 'index_workforce_units_on_hierarchy_id_type_and_parent_xid'
  TRAVERSAL_INDEX = 'index_workforce_units_on_hierarchy_id_and_traversal_ids'
  ID_AND_TYPE_INDEX = 'index_workforce_units_on_id_and_unit_type'

  def change
    create_table :workforce_units do |t|
      # The indexes below that lead with workforce_hierarchy_id also serve the foreign key.
      t.references :workforce_hierarchy, null: false, index: false, foreign_key: false
      t.references :group, null: true, index: true, foreign_key: false
      t.references :organization, null: true, index: true, foreign_key: false
      t.timestamps_with_timezone null: false
      t.bigint :traversal_ids, array: true, null: false, default: []
      t.text :external_xid, null: false, limit: 255
      t.text :parent_external_xid, limit: 255
      t.text :manager_external_xid, limit: 255
      t.text :unit_type, null: false, limit: 255
      t.text :name, null: false, limit: 255

      # External ids are unique per unit type. This index also serves reads of one type.
      t.index [:workforce_hierarchy_id, :unit_type, :external_xid], unique: true, name: EXTERNAL_XID_INDEX
      # Serves keyset pages of one type ordered by id.
      t.index [:workforce_hierarchy_id, :unit_type, :id], name: TYPE_AND_ID_INDEX
      # External ids repeat across types, so a read of roots or children filters by type too.
      t.index [:workforce_hierarchy_id, :unit_type, :parent_external_xid], name: PARENT_INDEX
      # Btree, not GIN: the subtree read is a half-open range scan over traversal_ids,
      # the same technique as index_namespaces_on_traversal_ids_for_groups_btree.
      t.index [:workforce_hierarchy_id, :traversal_ids], name: TRAVERSAL_INDEX
      # Target of the foreign key that keeps the type copied onto a membership equal to the unit's.
      t.index [:id, :unit_type], unique: true, name: ID_AND_TYPE_INDEX

      t.check_constraint 'num_nonnulls(group_id, organization_id) = 1', name: SHARDING_KEY_CONSTRAINT
    end
  end
end
