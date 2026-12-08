# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Govern::PolicyViolationDetailType, feature_category: :security_policy_management do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('GovernPolicyViolationDetail') }
  specify { expect(described_class).to have_graphql_fields(:path, :expected).only }

  it 'resolves the stored detail', :aggregate_failures do
    detail = { path: 'project.settings.visibility', expected: 'private' }

    expect(resolve_field(:path, detail)).to eq('project.settings.visibility')
    expect(resolve_field(:expected, detail)).to eq('private')
  end

  it 'resolves a detail without an expected value to nil' do
    expect(resolve_field(:expected, { path: 'project.archived' })).to be_nil
  end
end
