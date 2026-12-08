# frozen_string_literal: true

class RemoveMessagingOnlyAiToolRulesOnRollback < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org
  disable_ddl_transaction!

  milestone '19.7'

  BATCH_SIZE = 1_000

  def up
    # no-op: this migration exists for its down, which a DDL migration cannot run as DML
  end

  # @note Runs before AddMessagingAccessToAiToolRules#down, which drops messaging_access and
  #   restores a check these rows would fail.
  def down
    define_batchable_model('ai_tool_rules')
      .where(web_access: nil, local_access: nil, background_access: nil)
      .each_batch(of: BATCH_SIZE) { |batch| batch.delete_all }
  end
end
