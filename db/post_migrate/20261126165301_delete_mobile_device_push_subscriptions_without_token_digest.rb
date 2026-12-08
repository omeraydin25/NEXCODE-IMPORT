# frozen_string_literal: true

class DeleteMobileDevicePushSubscriptionsWithoutTokenDigest < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  restrict_gitlab_migration gitlab_schema: :gitlab_main_user

  BATCH_SIZE = 1_000

  # @note The 19.6 backfill left the digest NULL on rows whose token did not
  #   decrypt. No push reaches those devices; they register again on launch.
  def up
    define_batchable_model(:mobile_device_push_subscriptions)
      .where(device_token_digest: nil)
      .each_batch(of: BATCH_SIZE) { |batch| batch.delete_all }
  end

  def down
    # no-op: the deleted rows held tokens that cannot be decrypted.
  end
end
