# frozen_string_literal: true

class RemoveDeviceTokenUniqueIndexFromMobileDevicePushSubscriptions < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  TABLE_NAME = :mobile_device_push_subscriptions
  INDEX_NAME = 'idx_mobile_push_subscriptions_on_token_and_environment'

  # @note The ciphertext is non-deterministic since 19.6, so this index neither
  #   enforces uniqueness nor serves a lookup: both run on `device_token_digest`.
  def up
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end

  def down
    add_concurrent_index TABLE_NAME, [:device_token, :apns_environment], unique: true, name: INDEX_NAME
  end
end
