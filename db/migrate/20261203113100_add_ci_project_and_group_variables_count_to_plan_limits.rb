# frozen_string_literal: true

class AddCiProjectAndGroupVariablesCountToPlanLimits < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :plan_limits, :ci_project_variables_count, :integer, default: 0, null: false
    add_column :plan_limits, :ci_group_variables_count, :integer, default: 0, null: false
  end
end
