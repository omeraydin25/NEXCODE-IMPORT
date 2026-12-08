# frozen_string_literal: true

class CreateOrganizationLinkedGroups < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  def up
    create_table :organization_linked_groups, if_not_exists: true do |t|
      t.timestamps_with_timezone null: false
      t.bigint :organization_id, null: false
      t.bigint :group_id, null: false

      # One linked group per Organization, and one Organization per group.
      t.index :organization_id, unique: true
      t.index :group_id, unique: true
    end

    add_concurrent_foreign_key :organization_linked_groups, :organizations,
      column: :organization_id, on_delete: :cascade
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables -- Groups::DestroyService declares handles_removal_of :organization_linked_groups
    add_concurrent_foreign_key :organization_linked_groups, :namespaces,
      column: :group_id, on_delete: :cascade
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables
  end

  def down
    drop_table :organization_linked_groups
  end
end
