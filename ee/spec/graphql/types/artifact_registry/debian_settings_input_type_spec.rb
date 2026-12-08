# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryDebianSettingsInput'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryDebianSettingsInput') }

  it 'declares the writable key id and no fingerprint' do
    is_expected.to have_graphql_arguments(:signing_key_id)
  end

  describe '#prepare' do
    subject(:prepared) { described_class.coerce_isolated_input(attributes).prepare }

    context 'when no field was supplied' do
      let(:attributes) { {} }

      it 'refuses the empty object rather than forwarding it' do
        expect { prepared }.to raise_error(GraphQL::ExecutionError, 'debianSettings must carry at least one field')
      end
    end

    context 'when the key was supplied' do
      let(:attributes) { { 'signingKeyId' => 'key-a' } }

      it 'carries it under its Artifact Registry name' do
        expect(prepared).to eq({ signing_key_id: 'key-a' })
      end
    end
  end
end
