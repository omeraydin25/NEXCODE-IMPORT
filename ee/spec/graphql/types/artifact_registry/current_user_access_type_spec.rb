# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryCurrentUserAccess'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryCurrentUserAccess') }

  it { is_expected.to have_graphql_fields(:retains_access, :remains_admin, :can_read_inherited_roles) }

  it 'renders each verdict as a non-null Boolean', :aggregate_failures do
    %w[retainsAccess remainsAdmin canReadInheritedRoles].each do |field_name|
      field = described_class.fields[field_name]

      expect(field.type).to be_non_null
      expect(field.type.unwrap.graphql_name).to eq('Boolean')
    end
  end
end
