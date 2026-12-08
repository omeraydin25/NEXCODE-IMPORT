# frozen_string_literal: true

class CreateWorkforceUnitMemberships < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  SHARDING_KEY_CONSTRAINT = 'check_workforce_unit_memberships_sharding_key'
  PERSON_UNIT_TYPE_INDEX = 'index_workforce_unit_memberships_on_person_id_and_unit_type'
  UNIT_AND_TYPE_INDEX = 'index_workforce_unit_memberships_on_unit_id_and_unit_type'

  def change
    create_table :workforce_unit_memberships do |t|
      t.references :workforce_hierarchy, null: false, index: true, foreign_key: false
      # The unique index below leads with workforce_person_id, so it also serves the foreign key.
      t.references :workforce_person, null: false, index: false, foreign_key: false
      t.references :workforce_unit, null: false, index: false, foreign_key: false
      t.references :group, null: true, index: true, foreign_key: false
      t.references :organization, null: true, index: true, foreign_key: false
      t.timestamps_with_timezone null: false
      # Copied from the workforce unit, so the unique index can enforce one unit per type per person.
      t.text :unit_type, null: false, limit: 255

      t.index [:workforce_person_id, :unit_type], unique: true, name: PERSON_UNIT_TYPE_INDEX
      # Serves the foreign key on both columns, and reads of the members of a unit.
      t.index [:workforce_unit_id, :unit_type], name: UNIT_AND_TYPE_INDEX

      t.check_constraint 'num_nonnulls(group_id, organization_id) = 1', name: SHARDING_KEY_CONSTRAINT
    end
  end
end
