# frozen_string_literal: true

class CreatePmSnapshotYears < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  TABLE_NAME = :pm_snapshot_years

  def up
    create_table TABLE_NAME do |t|
      t.bigint :snapshot_until
      t.timestamps_with_timezone null: false
      t.datetime_with_timezone :next_retry_at
      t.datetime_with_timezone :completed_at
      t.integer :purl_type, limit: 2, null: false
      t.integer :data_type, limit: 2, null: false
      t.integer :year, limit: 2, null: false
      t.integer :state, limit: 2, null: false, default: 0
      t.integer :chunk, limit: 2

      t.index [:purl_type, :data_type, :year], unique: true,
        name: 'index_pm_snapshot_years_on_purl_type_data_type_year'

      t.check_constraint 'year BETWEEN 2000 AND 9999', name: 'check_pm_snapshot_years_year'
      t.check_constraint 'chunk >= 0', name: 'check_pm_snapshot_years_chunk'
    end
  end

  def down
    drop_table TABLE_NAME, if_exists: true
  end
end
