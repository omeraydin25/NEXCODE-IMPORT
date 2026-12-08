# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying an AI catalog Software Factory', :with_current_organization,
  feature_category: :dap_triggers do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:current_user, freeze: false) { create(:user) }

  let_it_be(:project, freeze: false) do
    create(:project, :in_group, developers: current_user, organization: current_organization)
  end

  let_it_be(:factory) { create(:ai_catalog_software_factory, :private, project: project) }

  let(:fields) do
    <<~FIELDS
      id
      itemType
      latestVersion {
        ... on AiCatalogSoftwareFactoryVersion {
          definition
        }
      }
    FIELDS
  end

  let(:query) { graphql_query_for('aiCatalogItem', { id: factory.to_global_id.to_s }, fields) }

  before do
    enable_ai_catalog
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_ai_catalog_item do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, current_user: current_user, token: { personal_access_token: pat }) }
  end

  it 'resolves to AiCatalogSoftwareFactory and exposes the version definition' do
    post_graphql(query, current_user: current_user)

    expect(graphql_data_at(:ai_catalog_item)).to include(
      'itemType' => 'SOFTWARE_FACTORY',
      'latestVersion' => { 'definition' => "schema: 2\nname: My factory\n" }
    )
  end

  context 'when the ai_catalog_dap_factories feature flag is disabled' do
    before do
      stub_feature_flags(ai_catalog_dap_factories: false)
    end

    it 'returns null' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:ai_catalog_item)).to be_nil
    end
  end

  describe 'an unfiltered aiCatalogItems query' do
    let_it_be(:agent) { create(:ai_catalog_agent, :public, project: project) }

    let(:query) do
      <<~GRAPHQL
        query {
          aiCatalogItems {
            nodes {
              id
              itemType
            }
          }
        }
      GRAPHQL
    end

    it 'includes the Software Factory without raising' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:ai_catalog_items, :nodes)).to contain_exactly(
        a_graphql_entity_for(agent, 'itemType' => 'AGENT'),
        a_graphql_entity_for(factory, 'itemType' => 'SOFTWARE_FACTORY')
      )
    end

    context 'when the ai_catalog_dap_factories feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: false)
      end

      it 'returns the other items without raising' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:ai_catalog_items, :nodes)).to contain_exactly(
          a_graphql_entity_for(agent, 'itemType' => 'AGENT')
        )
      end
    end
  end
end
