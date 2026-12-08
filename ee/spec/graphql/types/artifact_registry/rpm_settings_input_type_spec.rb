# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryRpmSettingsInput'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryRpmSettingsInput') }

  it 'declares the writable key ids and no fingerprint' do
    is_expected.to have_graphql_arguments(:signing_key_id, :secondary_signing_key_id)
  end

  describe '#prepare' do
    subject(:prepared) { described_class.coerce_isolated_input(attributes).prepare }

    context 'when no field was supplied' do
      let(:attributes) { {} }

      it 'refuses the empty object rather than forwarding a zero patch' do
        expect { prepared }.to raise_error(GraphQL::ExecutionError, 'rpmSettings must carry at least one field')
      end
    end

    context 'when both keys were supplied, as a rotation sends them' do
      let(:attributes) { { 'signingKeyId' => 'key-b', 'secondarySigningKeyId' => 'key-a' } }

      it 'carries each one under its Artifact Registry name' do
        expect(prepared).to eq({ signing_key_id: 'key-b', secondary_signing_key_id: 'key-a' })
      end
    end

    context 'when the secondary key was explicitly null' do
      let(:attributes) { { 'secondarySigningKeyId' => nil } }

      it 'keeps the key with a nil value, so the update clears it' do
        expect(prepared).to eq({ secondary_signing_key_id: nil })
      end
    end
  end
end
