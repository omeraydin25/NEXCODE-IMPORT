# frozen_string_literal: true

class AddFksToWorkforceUnits < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  def up
    add_concurrent_foreign_key :workforce_units, :workforce_hierarchies,
      column: :workforce_hierarchy_id, on_delete: :cascade
    add_concurrent_foreign_key :workforce_units, :namespaces, column: :group_id, on_delete: :cascade
    add_concurrent_foreign_key :workforce_units, :organizations, column: :organization_id, on_delete: :cascade
  end

  def down
    %i[workforce_hierarchy_id group_id organization_id].each do |column|
      with_lock_retries do
        remove_foreign_key_if_exists :workforce_units, column: column
      end
    end
  end
end
