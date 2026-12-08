# frozen_string_literal: true

class SwapPmPublishedVersionsPrimaryKey < Gitlab::Database::Migration[2.4]
  include Gitlab::Database::PartitioningMigrationHelpers

  milestone '19.7'

  disable_ddl_transaction!

  TABLE_NAME = :pm_published_versions
  PRIMARY_KEY_NAME = :pm_published_versions_pkey
  UNIQUE_INDEX_NAME = :index_pm_published_versions_on_purl_type_name_version
  ID_INDEX_NAME = :index_pm_published_versions_on_id

  def up
    swap_primary_key_to(%w[purl_type name version])

    remove_concurrent_partitioned_index_by_name(TABLE_NAME, UNIQUE_INDEX_NAME)
    add_concurrent_partitioned_index(TABLE_NAME, :id, name: ID_INDEX_NAME)
  end

  # @note A plain CREATE INDEX on the empty parent names the partition indexes as create_table
  #   did. Reversibility tested on the test databases: down, then up, leaves db/structure.sql
  #   identical, with partial runs rerun to completion.
  def down
    with_lock_retries do
      execute(<<~SQL)
        CREATE UNIQUE INDEX IF NOT EXISTS #{quote_column_name(UNIQUE_INDEX_NAME)}
          ON #{quote_table_name(TABLE_NAME)} (purl_type, name, version)
      SQL
    end
    remove_concurrent_partitioned_index_by_name(TABLE_NAME, ID_INDEX_NAME)

    swap_primary_key_to(%w[id purl_type])
  end

  private

  # @param columns [Array<String>] the new primary key columns, in key order
  # @return [void]
  def swap_primary_key_to(columns)
    key_columns = columns.map { |column| quote_column_name(column) }.join(', ')

    with_lock_retries do
      execute(<<~SQL)
        ALTER TABLE #{quote_table_name(TABLE_NAME)}
          DROP CONSTRAINT #{quote_column_name(PRIMARY_KEY_NAME)},
          ADD CONSTRAINT #{quote_column_name(PRIMARY_KEY_NAME)} PRIMARY KEY (#{key_columns})
      SQL
    end

    nil
  end
end
