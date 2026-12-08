# frozen_string_literal: true

class AddUniqueIndexToApplicationSettingTermsUuid < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  INDEX_NAME = 'index_application_setting_terms_on_uuid'

  def up
    add_concurrent_index :application_setting_terms, :uuid, unique: true, name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :application_setting_terms, INDEX_NAME
  end
end
