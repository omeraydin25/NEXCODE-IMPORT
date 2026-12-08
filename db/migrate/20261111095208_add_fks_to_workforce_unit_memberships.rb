# frozen_string_literal: true

class AddFksToWorkforceUnitMemberships < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  UNIT_FK = 'fk_workforce_unit_memberships_unit_id_and_unit_type'

  def up
    add_concurrent_foreign_key :workforce_unit_memberships, :workforce_hierarchies,
      column: :workforce_hierarchy_id, on_delete: :cascade
    # The sync and Workforce::Hierarchy.delete_for_tenant remove memberships in batches before
    # people and units, so these two cascades are a backstop only.
    add_concurrent_foreign_key :workforce_unit_memberships, :workforce_people,
      column: :workforce_person_id, on_delete: :cascade
    # Includes the type, so the database keeps the type copied onto a membership equal to the unit's.
    add_concurrent_foreign_key :workforce_unit_memberships, :workforce_units,
      column: [:workforce_unit_id, :unit_type], target_column: [:id, :unit_type],
      on_delete: :cascade, name: UNIT_FK
    add_concurrent_foreign_key :workforce_unit_memberships, :namespaces, column: :group_id, on_delete: :cascade
    add_concurrent_foreign_key :workforce_unit_memberships, :organizations,
      column: :organization_id, on_delete: :cascade
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :workforce_unit_memberships, :workforce_units, name: UNIT_FK
    end

    %i[workforce_hierarchy_id workforce_person_id group_id organization_id].each do |column|
      with_lock_retries do
        remove_foreign_key_if_exists :workforce_unit_memberships, column: column
      end
    end
  end
end
