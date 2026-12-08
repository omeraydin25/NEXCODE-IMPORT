# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the cloud license fields with a granular token', feature_category: :plan_provisioning do
  include GraphqlHelpers

  let_it_be(:user) { create(:admin) }
  let_it_be(:license) { create_current_license(cloud_licensing_enabled: true) }

  let(:boundary_object) { :instance }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  shared_examples 'a field a granular token reads with read_license' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_license

    context 'when the token holds read_license' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
          permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_license).name])
      end

      it 'returns the data', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(*data_path)).to eq(expected_data)
      end
    end
  end

  describe 'currentLicense' do
    let(:query) { graphql_query_for(:current_license, {}, 'id') }
    let(:data_path) { %i[current_license id] }
    let(:expected_data) { global_id_of(license, id: license.license_id, model_name: 'License').to_s }

    it_behaves_like 'a field a granular token reads with read_license'
  end

  describe 'licenseHistoryEntries' do
    let(:query) { graphql_query_for(:license_history_entries, {}, 'nodes { id }') }
    let(:data_path) { %i[license_history_entries nodes id] }
    let(:expected_data) do
      License.history.map { |entry| global_id_of(entry, id: entry.license_id, model_name: 'License').to_s }
    end

    it_behaves_like 'a field a granular token reads with read_license'
  end

  describe 'subscriptionFutureEntries' do
    let(:query) { graphql_query_for(:subscription_future_entries, {}, 'nodes { plan }') }
    let(:data_path) { %i[subscription_future_entries nodes plan] }
    let(:expected_data) { %w[ultimate] }

    before do
      allow(::Gitlab::CurrentSettings).to receive(:future_subscriptions).and_return(
        [{ 'cloud_license_enabled' => true, 'offline_cloud_licensing' => false, 'plan' => 'ultimate' }]
      )
    end

    it_behaves_like 'a field a granular token reads with read_license'
  end
end
