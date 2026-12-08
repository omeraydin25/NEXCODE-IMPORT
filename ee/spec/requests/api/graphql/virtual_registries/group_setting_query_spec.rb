# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the virtual registries setting of a group', feature_category: :virtual_registry do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:user) { create(:user, owner_of: group) }
  let_it_be(:setting) { create(:virtual_registries_setting, :disabled, group: group) }

  let(:query) do
    graphql_query_for(:group, { full_path: group.full_path },
      query_graphql_field(:virtualRegistriesSetting, {}, 'enabled'))
  end

  let(:boundary_object) { group }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    stub_licensed_features(packages_virtual_registry: true)
  end

  it 'returns the setting' do
    post_graphql(query, current_user: user)

    expect(graphql_data_at(:group, :virtualRegistriesSetting)).to eq('enabled' => false)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_group, :read_virtual_registry_setting]

  it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
    let(:parent_data_path) { %i[group] }
    let(:field_data_path) { %i[group virtualRegistriesSetting] }
  end

  context 'when the token can read virtual registries' do
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
        permissions: %w[read_group read_virtual_registry])
    end

    it 'returns the setting', :aggregate_failures do
      request

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:group, :virtualRegistriesSetting)).to eq('enabled' => false)
    end
  end
end
