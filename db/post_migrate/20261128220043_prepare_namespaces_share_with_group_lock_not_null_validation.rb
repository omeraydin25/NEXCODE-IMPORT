# frozen_string_literal: true

class PrepareNamespacesShareWithGroupLockNotNullValidation < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  CONSTRAINT_NAME = 'check_d0940a6e6c'

  def up
    prepare_async_check_constraint_validation :namespaces, name: CONSTRAINT_NAME
  end

  def down
    unprepare_async_check_constraint_validation :namespaces, name: CONSTRAINT_NAME
  end
end
