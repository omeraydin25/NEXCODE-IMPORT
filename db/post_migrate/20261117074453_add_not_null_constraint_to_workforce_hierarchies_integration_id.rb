# frozen_string_literal: true

class AddNotNullConstraintToWorkforceHierarchiesIntegrationId < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  def up
    add_not_null_constraint :workforce_hierarchies, :integration_id
  end

  def down
    remove_not_null_constraint :workforce_hierarchies, :integration_id
  end
end
