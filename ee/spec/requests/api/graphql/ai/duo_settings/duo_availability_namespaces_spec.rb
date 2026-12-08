# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying admin Duo availability namespaces', feature_category: :ai_abstraction_layer do
  include GraphqlHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:parent) { create(:group, name: 'parent') }
  let_it_be_with_reload(:child) { create(:group, name: 'child', parent: parent) }

  let(:current_user) { admin }

  let(:query) do
    graphql_query_for(
      :adminDuoAvailabilityNamespaces,
      {},
      "nodes { id fullPath duoAvailability inheritedValue adminLocked lockedByAncestor { fullPath } }"
    )
  end

  subject(:request) { post_graphql(query, current_user: current_user) }

  def nodes
    graphql_data.dig('adminDuoAvailabilityNamespaces', 'nodes')
  end

  context 'when the current user is not an admin' do
    let(:current_user) { user }

    it 'returns a null connection' do
      request

      expect(graphql_data['adminDuoAvailabilityNamespaces']).to be_nil
    end
  end

  context 'when the current user is an admin', :enable_admin_mode do
    it 'returns the groups with resolved availability' do
      request

      full_paths = nodes.map { |node| node['fullPath'] }
      expect(full_paths).to include(parent.full_path, child.full_path)
    end

    it 'avoids N+1 queries' do
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

      create(:group, name: 'extra', parent: parent)

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
    end

    context 'with a granular token' do
      let(:user) { admin }
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_namespace_duo_availability

      it 'returns the groups to a token that can read GitLab Duo availability', :aggregate_failures do
        pat = create(:granular_pat, user: admin, boundary: ::Authz::Boundary.for(:instance),
          permissions: :read_namespace_duo_availability)

        post_graphql(query, token: { personal_access_token: pat })

        expect_graphql_errors_to_be_empty
        expect(nodes.pluck('id')).to include(parent.to_global_id.to_s, child.to_global_id.to_s)
      end

      it 'avoids N+1 queries with a granular token' do
        pat = create(:granular_pat, user: admin, boundary: ::Authz::Boundary.for(:instance),
          permissions: :read_namespace_duo_availability)
        control = ActiveRecord::QueryRecorder.new { post_graphql(query, token: { personal_access_token: pat }) }

        create(:group, name: 'extra', parent: parent)

        expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_query_limit(control)
      end
    end
  end
end
