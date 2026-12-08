# frozen_string_literal: true

class AddIndexUserDetailsOnProvisionedByUserId < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  INDEX_NAME = 'index_user_details_on_provisioned_by_user_id'

  def up
    add_concurrent_index :user_details, :provisioned_by_user_id,
      where: 'provisioned_by_user_id IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :user_details, INDEX_NAME
  end
end
