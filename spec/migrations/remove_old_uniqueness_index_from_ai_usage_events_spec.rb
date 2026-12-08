# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe RemoveOldUniquenessIndexFromAiUsageEvents, feature_category: :value_stream_management do
  let(:connection) { ApplicationRecord.connection }
  let(:index_name) { described_class::INDEX_NAME }

  def partition_index_count
    connection.select_value(<<~SQL)
      SELECT count(*) FROM pg_inherits i JOIN pg_class p ON p.oid = i.inhparent
      WHERE p.relname = #{connection.quote(index_name)}
    SQL
  end

  it 'removes the index without organization_id from the parent and every partition' do
    partitions = Gitlab::Database::PostgresPartition.for_parent_table(:ai_usage_events).count

    reversible_migration do |migration|
      migration.before -> {
        expect(connection.index_exists?(:ai_usage_events,
          %i[namespace_id user_id event timestamp], name: index_name, unique: true)).to be(true)
        expect(partition_index_count).to eq(partitions)
      }

      migration.after -> {
        expect(connection.index_name_exists?(:ai_usage_events, index_name)).to be(false)
        expect(partition_index_count).to eq(0)
      }
    end
  end
end
