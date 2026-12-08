# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryDebianSettings'], feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryDebianSettings') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes the key id and fingerprint only' do
    is_expected.to have_graphql_fields(:signing_key_id, :signing_key_fingerprint)
  end

  describe 'field types' do
    where(:field_name, :type_name) do
      'signingKeyId'          | 'ID'
      'signingKeyFingerprint' | 'String'
    end

    with_them do
      it 'renders the field as the declared type, nullable' do
        field = described_class.fields[field_name]

        expect(field.type.unwrap.graphql_name).to eq(type_name)
        expect(field.type).to be_nullable
      end
    end
  end

  it 'marks every field experiment ahead of general availability' do
    expect(described_class.fields.values)
      .to all(have_attributes(deprecation_reason: a_string_including('Status: Experiment.')))
  end

  it 'reads each field from the Artifact Registry settings key of the same name' do
    settings = { 'signing_key_id' => 'key-a', 'signing_key_fingerprint' => 'A' * 40 }
    ctx = { skip_type_authorization: [:read_artifact_registry] }

    expect(settings.keys.map { |key| resolve_field(key, settings, ctx: ctx) }).to eq(settings.values)
  end
end
