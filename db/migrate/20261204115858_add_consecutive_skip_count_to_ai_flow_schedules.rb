# frozen_string_literal: true

class AddConsecutiveSkipCountToAiFlowSchedules < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :ai_flow_schedules, :consecutive_skip_count, :smallint, null: false, default: 0
  end
end
