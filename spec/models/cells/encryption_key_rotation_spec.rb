# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Cells::EncryptionKeyRotation, feature_category: :cell do
  describe 'associations' do
    it 'has many tables' do
      expect(described_class.new).to have_many(:tables).class_name('Cells::EncryptionKeyRotationTable')
        .inverse_of(:rotation)
    end
  end

  describe 'validations' do
    subject { build(:encryption_key_rotation) }

    it { is_expected.to define_enum_for(:key_family).with_values(db_key_base: 0) }
    it { is_expected.to validate_presence_of(:key_family) }
    it { is_expected.to validate_presence_of(:rotation_id) }
    it { is_expected.to validate_length_of(:rotation_id).is_at_most(64) }
  end

  describe '.find_or_create!' do
    it 'creates the rotation, first seen now', :freeze_time do
      rotation = described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')

      expect(rotation).to have_attributes(
        key_family: 'db_key_base', rotation_id: 'rotation', created_at: Time.current, completed_at: nil
      )
    end

    it 'finds an existing rotation without changing it' do
      existing = described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')

      travel_to(1.hour.from_now) do
        expect(described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')).to eq(existing)
      end

      expect(described_class.find(existing.id).created_at).to eq(existing.created_at)
    end

    it 'does not insert an existing rotation' do
      described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')

      expect(described_class).not_to receive(:insert_all)

      described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')
    end

    it 'returns the row inserted by a concurrent job' do
      existing = create(:encryption_key_rotation, rotation_id: 'rotation')
      allow(described_class).to receive(:find_rotation).and_return(nil)

      expect(described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'rotation')).to eq(existing)
    end

    it 'raises with an invalid rotation', :aggregate_failures do
      expect { described_class.find_or_create!(key_family: :db_key_base, rotation_id: 'a' * 65) }
        .to raise_error(ActiveRecord::RecordInvalid)
      expect(described_class.count).to eq(0)
    end
  end

  describe '.find_rotation' do
    it 'finds the rotation of the key family without creating it', :aggregate_failures do
      rotation = create(:encryption_key_rotation)

      expect(described_class.find_rotation(key_family: :db_key_base, rotation_id: rotation.rotation_id)).to eq(rotation)
      expect(described_class.find_rotation(key_family: :db_key_base, rotation_id: 'other')).to be_nil
      expect(described_class.count).to eq(1)
    end
  end

  describe '#complete!' do
    let(:rotation) { create(:encryption_key_rotation) }

    it 'completes the rotation once', :aggregate_failures do
      freeze_time do
        expect(rotation.complete!).to be(true)
        expect(rotation.completed_at).to eq(Time.current)
      end

      completed_at = rotation.completed_at
      travel_to(1.hour.from_now) do
        expect(described_class.find(rotation.id).complete!).to be(false)
      end

      expect(rotation.reload.completed_at).to eq(completed_at)
    end
  end
end
