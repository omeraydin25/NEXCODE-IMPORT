# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryGoPackageDetails'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryGoPackageDetails') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes every Go list-element field, including the versions connection' do
    is_expected.to have_graphql_fields(:id, :path, :last_downloaded_at, :versions)
  end
end
