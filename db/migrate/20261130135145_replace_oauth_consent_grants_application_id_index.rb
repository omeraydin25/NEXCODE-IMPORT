# frozen_string_literal: true

class ReplaceOauthConsentGrantsApplicationIdIndex < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  TABLE_NAME = :oauth_consent_grants
  OLD_INDEX_NAME = 'index_oauth_consent_grants_on_application_id'
  NEW_INDEX_NAME = 'index_oauth_consent_grants_on_application_id_and_id'

  def up
    # The new index also serves the foreign key on application_id, so it replaces the old one.
    add_concurrent_index TABLE_NAME, [:application_id, :id], name: NEW_INDEX_NAME
    remove_concurrent_index_by_name TABLE_NAME, OLD_INDEX_NAME
  end

  def down
    add_concurrent_index TABLE_NAME, :application_id, name: OLD_INDEX_NAME
    remove_concurrent_index_by_name TABLE_NAME, NEW_INDEX_NAME
  end
end
