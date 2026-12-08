# frozen_string_literal: true

class AddIndexGroupGroupLinksOnSharedWithGroupWithMemberRole < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  INDEX_NAME = 'index_group_group_links_on_shared_with_group_with_member_role'

  def up
    add_concurrent_index :group_group_links, :shared_with_group_id,
      where: 'member_role_id IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :group_group_links, INDEX_NAME
  end
end
