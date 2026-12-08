# frozen_string_literal: true

class CreateArtifactRegistryConnectedUsageBounds < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :artifact_registry_connected_usage_bounds do |t|
      t.timestamps_with_timezone null: false
      t.datetime_with_timezone :last_run_started_at, null: false

      t.check_constraint 'id = 1', name: 'check_artifact_registry_connected_usage_bounds_id_one_row'
    end
  end
end
