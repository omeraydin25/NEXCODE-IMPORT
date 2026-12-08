# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Database::Partitioning::AnalyzeOnlyStrategy, feature_category: :database do
  let(:connection) { ActiveRecord::Base.connection }
  let(:table_name) { :_test_partitioned_test }
  let(:model) do
    Class.new(ActiveRecord::Base) do
      self.table_name = '_test_partitioned_test'
    end
  end

  let(:partitioning_key) { nil }
  let(:strategy_args) { {} }

  subject(:strategy) { described_class.new(model, partitioning_key) }

  it_behaves_like 'a partitioning strategy with a default analyze_interval'

  it 'keeps the model and the partitioning key', :aggregate_failures do
    strategy = described_class.new(model, :partition_id)

    expect(strategy.model).to eq(model)
    expect(strategy.partitioning_key).to eq(:partition_id)
  end

  describe '#current_partitions' do
    before do
      connection.execute("CREATE TABLE #{table_name} (id bigint NOT NULL) PARTITION BY LIST (id)")
      connection.execute("CREATE TABLE #{table_name}_1 PARTITION OF #{table_name} FOR VALUES IN (1)")
      connection.execute("CREATE TABLE #{table_name}_2 PARTITION OF #{table_name} FOR VALUES IN (2)")
    end

    it 'returns the partitions the table has' do
      expect(strategy.current_partitions.map(&:name))
        .to contain_exactly('_test_partitioned_test_1', '_test_partitioned_test_2')
    end
  end

  describe '#missing_partitions' do
    it 'returns an empty array' do
      expect(strategy.missing_partitions).to eq([])
    end
  end

  describe '#extra_partitions' do
    it 'returns an empty array' do
      expect(strategy.extra_partitions).to eq([])
    end
  end

  describe '#validate_and_fix' do
    it 'is a no-op and does not raise an error' do
      expect { strategy.validate_and_fix }.not_to raise_error
    end
  end
end
