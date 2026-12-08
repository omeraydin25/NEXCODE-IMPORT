# frozen_string_literal: true

class AddMessagingAccessToAiToolRules < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  ENUM_CONSTRAINT = 'chk_ai_tool_rules_messaging_access_enum'
  HAS_ACCESS_CONSTRAINT = 'chk_ai_tool_rules_has_access'
  HAS_ACCESS = 'web_access IS NOT NULL OR local_access IS NOT NULL OR background_access IS NOT NULL ' \
    'OR messaging_access IS NOT NULL'
  OLD_CONSTRAINT = 'chk_ai_tool_rules_has_permission'
  OLD_CONDITION = 'web_access IS NOT NULL OR local_access IS NOT NULL OR background_access IS NOT NULL'

  def up
    with_lock_retries do
      add_column :ai_tool_rules, :messaging_access, :integer, limit: 2, null: true, if_not_exists: true
    end

    # Every row is NULL in the new column, so validating here cannot fail, and the table is small.
    add_check_constraint :ai_tool_rules, 'messaging_access IS NULL OR messaging_access IN (0, 1, 2)',
      ENUM_CONSTRAINT

    # NOT VALID still checks new writes, so dropping the old check now leaves no gap, and new code
    # can save a messaging-only rule as soon as it deploys. Validated in a post-deployment migration.
    add_check_constraint :ai_tool_rules, HAS_ACCESS, HAS_ACCESS_CONSTRAINT, validate: false
    remove_check_constraint :ai_tool_rules, OLD_CONSTRAINT
  end

  # @note Messaging-only rules are deleted first, by RemoveMessagingOnlyAiToolRulesOnRollback#down,
  #   because their column goes away, so the old check is restored validated.
  def down
    add_check_constraint :ai_tool_rules, OLD_CONDITION, OLD_CONSTRAINT
    remove_check_constraint :ai_tool_rules, HAS_ACCESS_CONSTRAINT
    remove_check_constraint :ai_tool_rules, ENUM_CONSTRAINT

    with_lock_retries do
      remove_column :ai_tool_rules, :messaging_access, if_exists: true
    end
  end
end
