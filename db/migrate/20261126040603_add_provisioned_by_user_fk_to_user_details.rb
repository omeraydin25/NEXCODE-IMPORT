# frozen_string_literal: true

class AddProvisionedByUserFkToUserDetails < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  # @note No ON DELETE action: an owner can't be deleted while their agents exist. Cascading would leave
  #   an agent account without its details, and nullifying would turn it into an unowned service account.
  def up
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables -- listed in destroy_service_foreign_keys_todo.yml
    # until https://gitlab.com/gitlab-org/gitlab/-/work_items/642868 deletes agents before their owner
    add_concurrent_foreign_key :user_details, :users, column: :provisioned_by_user_id, on_delete: nil
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :user_details, :users, column: :provisioned_by_user_id
    end
  end
end
