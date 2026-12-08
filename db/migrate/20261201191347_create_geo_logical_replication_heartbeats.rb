# frozen_string_literal: true

class CreateGeoLogicalReplicationHeartbeats < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    # A singleton: the id is always 1, so there is no sequence and a second row is rejected.
    create_table :geo_logical_replication_heartbeats, id: false do |t|
      t.bigint :id, primary_key: true, default: 1
      t.datetime_with_timezone :beat_at, null: false

      t.check_constraint 'id = 1', name: 'check_geo_logical_replication_heartbeats_singleton'
    end
  end
end
