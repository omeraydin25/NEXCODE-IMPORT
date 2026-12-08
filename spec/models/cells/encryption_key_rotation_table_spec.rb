# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Cells::EncryptionKeyRotationTable, feature_category: :cell do
  let_it_be(:rotation) { create(:encryption_key_rotation) }

  describe 'associations' do
    it 'belongs to a rotation' do
      expect(described_class.new).to belong_to(:rotation).class_name('Cells::EncryptionKeyRotation')
        .inverse_of(:tables).with_foreign_key(:encryption_key_rotation_id)
    end
  end

  describe 'validations' do
    subject { build(:encryption_key_rotation_table) }

    it { is_expected.to define_enum_for(:status).with_values(done: 1, exhausted: 2) }
    it { is_expected.to validate_presence_of(:table_name) }
    it { is_expected.to validate_length_of(:table_name).is_at_most(63) }
  end

  describe '.find_table' do
    it 'finds the table of the rotation without creating it', :aggregate_failures do
      table = create(:encryption_key_rotation_table, rotation: rotation, table_name: 'web_hooks')

      expect(described_class.find_table(rotation: rotation, table_name: 'web_hooks')).to eq(table)
      expect(described_class.find_table(rotation: rotation, table_name: 'integrations')).to be_nil
      expect(described_class.find_table(rotation: create(:encryption_key_rotation), table_name: 'web_hooks')).to be_nil
      expect(described_class.count).to eq(1)
    end
  end

  describe '.find_or_create!' do
    it 'creates the table once', :aggregate_failures do
      table = described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')

      expect(described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')).to eq(table)
      expect(table).to have_attributes(last_finished_pass: nil, status: nil, passes_with_rows: [])
    end

    it 'does not insert an existing table' do
      described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')

      expect(described_class).not_to receive(:insert_all)

      described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')
    end

    it 'returns the row inserted by a concurrent job' do
      existing = create(:encryption_key_rotation_table, rotation: rotation, table_name: 'web_hooks')
      allow(described_class).to receive(:find_table).and_return(nil)

      expect(described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')).to eq(existing)
    end

    it 'raises with an invalid table', :aggregate_failures do
      expect { described_class.find_or_create!(rotation: rotation, table_name: 'a' * 64) }
        .to raise_error(ActiveRecord::RecordInvalid)
      expect(described_class.count).to eq(0)
    end
  end

  describe '#record_finished_pass!' do
    let(:table) { described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks') }

    it 'records the pass', :aggregate_failures do
      expect(table.record_finished_pass!(0)).to be_nil
      expect(table.reload.last_finished_pass).to eq(0)
    end

    it 'keeps a later pass recorded through another record' do
      stale_table = described_class.find(table.id)

      table.record_finished_pass!(2)
      stale_table.record_finished_pass!(1)

      expect(table.reload.last_finished_pass).to eq(2)
    end
  end

  describe '#finish!' do
    let(:table) { described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks') }

    it 'records the final status' do
      table.finish!(:exhausted)

      expect(table.reload.status).to eq('exhausted')
    end

    it 'keeps the first final status' do
      table.finish!(:done)
      described_class.find(table.id).finish!(:exhausted)

      expect(table.reload.status).to eq('done')
    end

    it 'raises with an unknown status', :aggregate_failures do
      expect { table.finish!(:unknown) }.to raise_error(ArgumentError, 'Unknown status: :unknown')
      expect(table.reload.status).to be_nil
    end
  end

  describe '#add_pass_with_rows!' do
    it 'adds each pass once, without overwriting the passes added through a stale record', :aggregate_failures do
      table = described_class.find_or_create!(rotation: rotation, table_name: 'web_hooks')
      stale_table = described_class.find(table.id)

      expect(table.add_pass_with_rows!(1)).to be_nil
      stale_table.add_pass_with_rows!(2)
      stale_table.add_pass_with_rows!(1)

      expect(table.reload.passes_with_rows).to match_array([1, 2])
    end
  end
end
