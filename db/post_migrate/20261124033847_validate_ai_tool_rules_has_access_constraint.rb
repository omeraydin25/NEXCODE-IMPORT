# frozen_string_literal: true

class ValidateAiToolRulesHasAccessConstraint < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def up
    validate_check_constraint :ai_tool_rules, 'chk_ai_tool_rules_has_access'
  end

  def down
    # Validation cannot be undone, and the previous migration's down removes the constraint.
  end
end
