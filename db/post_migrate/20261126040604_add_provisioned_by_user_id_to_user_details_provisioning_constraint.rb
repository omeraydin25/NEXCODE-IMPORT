# frozen_string_literal: true

class AddProvisionedByUserIdToUserDetailsProvisioningConstraint < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  OLD_CONSTRAINT_NAME = 'check_user_details_provisioned_by_mutually_exclusive'
  NEW_CONSTRAINT_NAME = 'check_user_details_single_provisioning_source'

  def up
    add_check_constraint :user_details,
      'num_nonnulls(provisioned_by_group_id, provisioned_by_project_id, provisioned_by_user_id) <= 1',
      NEW_CONSTRAINT_NAME
    remove_check_constraint :user_details, OLD_CONSTRAINT_NAME
  end

  def down
    add_check_constraint :user_details,
      'num_nonnulls(provisioned_by_group_id, provisioned_by_project_id) <= 1',
      OLD_CONSTRAINT_NAME
    remove_check_constraint :user_details, NEW_CONSTRAINT_NAME
  end
end
