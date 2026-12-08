# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe ArtifactRegistry::ComponentRecord, feature_category: :artifact_registry do
  let(:attributes) do
    {
      'event_id' => '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10',
      'event_type' => 'artifact_registry_component',
      'feature_qualified_name' => 'artifact_registry_component/v1',
      'unit_of_measure' => 'components',
      'quantity' => 412,
      'usage_at' => '2026-08-15T00:03:12Z',
      'period_start' => '2026-08-15T00:00:00Z',
      'namespace_id' => '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70',
      'billing_entity_type' => 'top_level_group',
      'billing_entity_id' => 2147483647
    }
  end

  subject(:record) { described_class.new(attributes) }

  describe 'documented readers' do
    it 'exposes every documented field from the parsed response hash', :aggregate_failures do
      expect(record.event_id).to eq('0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10')
      expect(record.event_type).to eq('artifact_registry_component')
      expect(record.feature_qualified_name).to eq('artifact_registry_component/v1')
      expect(record.unit_of_measure).to eq('components')
      expect(record.quantity).to eq(412)
      expect(record.usage_at).to eq(DateTime.iso8601('2026-08-15T00:03:12Z'))
      expect(record.period_start).to eq(DateTime.iso8601('2026-08-15T00:00:00Z'))
      expect(record.namespace_id).to eq('01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70')
      expect(record.billing_entity_type).to eq('top_level_group')
      expect(record.billing_entity_id).to eq(2147483647)
    end
  end

  describe 'unknown-field tolerance' do
    let(:attributes) { super().merge('newly_added_ar_field' => 'ignored', 'nested_future' => { 'x' => 1 }) }

    it 'still exposes every documented field and defines no reader for undocumented keys', :aggregate_failures do
      expect(record.event_id).to eq('0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10')
      expect(record.event_type).to eq('artifact_registry_component')
      expect(record.feature_qualified_name).to eq('artifact_registry_component/v1')
      expect(record.unit_of_measure).to eq('components')
      expect(record.quantity).to eq(412)
      expect(record.usage_at).to eq(DateTime.iso8601('2026-08-15T00:03:12Z'))
      expect(record.period_start).to eq(DateTime.iso8601('2026-08-15T00:00:00Z'))
      expect(record.namespace_id).to eq('01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70')
      expect(record.billing_entity_type).to eq('top_level_group')
      expect(record.billing_entity_id).to eq(2147483647)
      expect(record).not_to respond_to(:newly_added_ar_field)
      expect(record).not_to respond_to(:nested_future)
    end
  end

  describe 'when constructed with nil attributes' do
    let(:attributes) { nil }

    it 'treats it as an empty record without raising', :aggregate_failures do
      expect(record.event_id).to be_nil
      expect(record.quantity).to be_nil
      expect(record.usage_at).to be_nil
      expect(record.period_start).to be_nil
      expect(record.billing_entity_id).to be_nil
    end
  end
end
