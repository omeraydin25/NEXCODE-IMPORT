# frozen_string_literal: true

class CreatePmPublishedVersions < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  TABLE_NAME = :pm_published_versions
  PURL_TYPE_PARTITIONS = { gem: 3, maven: 5, npm: 6, pypi: 8 }.freeze

  def up
    create_table TABLE_NAME, primary_key: [:id, :purl_type], options: 'PARTITION BY LIST (purl_type)',
      if_not_exists: true do |t|
      t.bigserial :id, null: false
      t.timestamps_with_timezone null: false
      t.datetime_with_timezone :published_at
      t.integer :purl_type, limit: 2, null: false
      t.text :name, null: false, limit: 512
      t.text :version, null: false, limit: 512

      t.index [:purl_type, :name, :version], unique: true, name: 'index_pm_published_versions_on_purl_type_name_version'
      t.index :published_at, where: 'published_at IS NOT NULL',
        name: 'index_pm_published_versions_on_published_at'
    end

    PURL_TYPE_PARTITIONS.each_value do |purl_type|
      execute(<<~SQL)
        CREATE TABLE IF NOT EXISTS #{Gitlab::Database::STATIC_PARTITIONS_SCHEMA}.#{TABLE_NAME}_#{purl_type}
        PARTITION OF #{TABLE_NAME} FOR VALUES IN (#{purl_type});
      SQL
    end
  end

  def down
    drop_table TABLE_NAME, if_exists: true
  end
end
