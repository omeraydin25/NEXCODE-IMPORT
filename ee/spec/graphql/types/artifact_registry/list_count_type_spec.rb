# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryListCount'], feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryListCount') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes the capped count and whether more rows match' do
    is_expected.to have_graphql_fields(:count, :has_more)
  end

  describe 'field types' do
    where(:field_name, :type_name) do
      'count'   | 'Int'
      'hasMore' | 'Boolean'
    end

    with_them do
      it 'renders the field as a non-null scalar, experiment since 19.7', :aggregate_failures do
        field = described_class.fields[field_name]

        expect(field.type.unwrap.graphql_name).to eq(type_name)
        expect(field.type.non_null?).to be(true)
        expect(field.deprecation_reason).to include('Status: Experiment.', 'Introduced in GitLab 19.7')
      end
    end
  end
end
