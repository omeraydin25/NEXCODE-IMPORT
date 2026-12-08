# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe ArtifactRegistry::ListCount, feature_category: :artifact_registry do
  let(:attributes) { { 'count' => 1000, 'has_more' => true } }

  subject(:list_count) { described_class.new(attributes) }

  it 'exposes the count and whether more rows match', :aggregate_failures do
    expect(list_count.count).to eq(1000)
    expect(list_count.has_more).to be(true)
  end

  context 'when has_more is false' do
    let(:attributes) { { 'count' => 42, 'has_more' => false } }

    it 'reads false rather than nil' do
      expect(list_count.has_more).to be(false)
    end
  end

  context 'when a key the client does not read is present' do
    let(:attributes) { super().merge('newly_added_ar_field' => 'x') }

    it 'exposes no reader for it' do
      expect(list_count).not_to respond_to(:newly_added_ar_field)
    end
  end
end
