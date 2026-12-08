# frozen_string_literal: true

class AddReplicaComparisonColumnsToProjectStates < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :project_states, :replica_comparison_state, :smallint, default: 0, null: false
    add_column :project_states, :replica_comparison_incomplete_count, :smallint, default: 0, null: false
    add_column :project_states, :replica_compared_at, :datetime_with_timezone
  end
end
