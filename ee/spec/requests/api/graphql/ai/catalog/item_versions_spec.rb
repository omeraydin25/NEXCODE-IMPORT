# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting AI catalog item versions', :with_current_organization, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:private_item) { create(:ai_catalog_item, :private, project: project).latest_version }
  let_it_be_with_reload(:public_items) do
    create_list(:ai_catalog_item, 2, :public, project: project).map(&:latest_version)
  end

  let(:nodes) { graphql_data_at(:ai_catalog_item_versions, :nodes) }
  let(:args) { {} }

  let(:query) do
    "{ #{query_nodes('AiCatalogItemVersions', max_depth: 3, args: args)} }"
  end

  before do
    enable_ai_catalog
  end

  it 'returns public versions' do
    post_graphql(query)

    expect(response).to have_gitlab_http_status(:success)
    expect(nodes).to match_array(public_items.map { |item| a_graphql_entity_for(item) })
  end

  it 'returns versions of items in other organizations' do
    other_organization_version = create(:ai_catalog_item, :public, organization: create(:organization)).latest_version

    post_graphql(query)

    expect(nodes).to match_array(
      [*public_items, other_organization_version].map { |version| a_graphql_entity_for(version) }
    )
  end

  describe 'created_after argument' do
    let(:args) { { created_after: Date.tomorrow } }

    it 'returns the matching versions' do
      new_version = create(:ai_catalog_item_version, item: public_items.first.item, created_at: Date.tomorrow + 1.hour)

      post_graphql(query)

      expect(nodes).to contain_exactly(a_graphql_entity_for(new_version))
    end
  end

  describe 'granular token authorization' do
    let_it_be(:user) { create(:user) }
    let_it_be(:created_after) { Date.tomorrow }

    let(:query) { "{ #{query_nodes('AiCatalogItemVersions', 'id', args: { created_after: created_after })} }" }

    {
      ai_catalog_agent: :ai_catalog_agent_version,
      ai_catalog_flow: :ai_catalog_flow_version,
      ai_catalog_third_party_flow: :ai_catalog_third_party_flow_version
    }.each do |item_factory, version_factory|
      context "with a version of a public #{item_factory}" do
        let_it_be(:version) do
          create(version_factory, item: create(item_factory, :public, project: project),
            created_at: created_after + 1.hour)
        end

        it 'returns the version to a granular token that reads AI catalog items' do
          pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user),
            permissions: %w[read_ai_catalog_item])

          post_graphql(query, token: { personal_access_token: pat })

          expect(graphql_errors).to be_nil
          expect(nodes).to contain_exactly(a_graphql_entity_for(version))
        end

        it 'does not return the version to a granular token without the permission' do
          pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user))

          post_graphql(query, token: { personal_access_token: pat })

          expect(Array(nodes).compact).to be_empty
        end
      end
    end
  end

  describe 'when selecting items' do
    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItemVersions {
            nodes {
              item {
                id
              }
            }
          }
        }
      GRAPHQL
    end

    it 'avoids N+1 queries' do
      post_graphql(query) # warm up

      control = ActiveRecord::QueryRecorder.new do
        post_graphql(query)
      end

      create(:ai_catalog_item, :public, project: project)

      expect { post_graphql(query) }.to issue_same_number_of_queries_as(control).allow_skip_cache_inconsistency
    end
  end

  describe 'when selecting the versions of each item' do
    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItemVersions {
            nodes {
              item {
                versions { nodes { id } }
              }
            }
          }
        }
      GRAPHQL
    end

    it 'resolves versions for one item only, when the versions field call limit is exceeded' do
      post_graphql(query)

      versions = graphql_data_at(:ai_catalog_item_versions, :nodes, :item).pluck('versions')

      expect(versions.size).to eq(2)
      expect(versions.compact.size).to eq(1)
      expect_graphql_errors_to_include(
        '"versions" field can be requested only for 1 AiCatalogItem(s) at a time.'
      )
    end
  end
end
