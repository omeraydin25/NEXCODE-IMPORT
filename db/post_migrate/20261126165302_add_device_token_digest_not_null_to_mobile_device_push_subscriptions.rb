# frozen_string_literal: true

class AddDeviceTokenDigestNotNullToMobileDevicePushSubscriptions < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  TABLE_NAME = :mobile_device_push_subscriptions

  def up
    add_not_null_constraint TABLE_NAME, :device_token_digest
  end

  def down
    remove_not_null_constraint TABLE_NAME, :device_token_digest
  end
end
