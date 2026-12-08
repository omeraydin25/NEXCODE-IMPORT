# frozen_string_literal: true

class CreateDependencyFirewallEnforcementPeriods < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :dependency_firewall_enforcement_periods do |t|
      t.bigint :namespace_id, null: false
      t.bigint :changed_by_id, index: true
      t.datetime_with_timezone :started_at, null: false
      t.datetime_with_timezone :ended_at
      t.timestamps_with_timezone null: false
      t.integer :state, limit: 2, null: false
      t.integer :reason, limit: 2

      t.index :namespace_id, unique: true, where: 'ended_at IS NULL',
        name: 'unique_dfw_enforcement_periods_open_namespace_id'
      t.index [:namespace_id, :started_at], name: 'index_dfw_enforcement_periods_on_namespace_id_started_at'
      t.check_constraint '(reason IS NULL) = (state = 0)', name: 'check_dfw_enforcement_periods_reason_state'
    end
  end
end
