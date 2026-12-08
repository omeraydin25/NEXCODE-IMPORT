# frozen_string_literal: true

class AddIndexGitlabSubscriptionHistoriesOnNamespaceIdAndId < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE_NAME = :gitlab_subscription_histories
  INDEX_NAME = 'index_gitlab_subscription_histories_on_namespace_id_and_id'

  def up
    add_concurrent_index TABLE_NAME, %i[namespace_id id], name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end
end
