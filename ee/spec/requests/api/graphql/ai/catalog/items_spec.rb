# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting AI catalog items', :with_current_organization, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:deleted_catalog_item) { create(:ai_catalog_item, :public, project: project, deleted_at: 1.day.ago) }
  let(:nodes) { graphql_data_at(:ai_catalog_items, :nodes) }
  let(:current_user) { nil }
  let(:args) { {} }

  let(:query) do
    "{ #{query_nodes('AiCatalogItems', max_depth: 3, args: args)} }"
  end

  before do
    enable_ai_catalog
  end

  shared_examples 'a successful query' do
    it 'returns AI not deleted catalog items' do
      post_graphql(query, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(nodes).to match_array(catalog_items.map { |item| a_graphql_entity_for(item) })
    end
  end

  shared_examples 'an unsuccessful query' do
    it 'returns no AI catalog items' do
      post_graphql(query, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(nodes).to be_empty
    end
  end

  context 'with public catalog items' do
    let_it_be(:catalog_items) { create_list(:ai_catalog_item, 2, :public, project: project) }

    it_behaves_like 'a successful query'
  end

  context 'with private catalog items' do
    let_it_be(:catalog_items) { create_list(:ai_catalog_item, 2, project: project) }

    context 'when guest' do
      let(:current_user) do
        create(:user).tap { |user| project.add_guest(user) }
      end

      it_behaves_like 'a successful query'
    end

    context 'when not a member' do
      let(:current_user) { create(:user) }

      it_behaves_like 'an unsuccessful query'
    end

    context 'when anonymous' do
      let(:current_user) { nil }

      it_behaves_like 'an unsuccessful query'
    end
  end

  describe 'default ordering' do
    let_it_be(:foundational_flow) do
      create(:ai_catalog_flow, :public, verification_level: :gitlab_maintained, project: project)
    end

    let_it_be(:newer_public_item) { create(:ai_catalog_item, :public, project: project) }

    context 'when anonymous' do
      it 'sorts foundational items to the top' do
        post_graphql(query, current_user: nil)

        expect(nodes).to match([
          a_graphql_entity_for(foundational_flow),
          a_graphql_entity_for(newer_public_item)
        ])
      end
    end

    context 'when signed in' do
      it 'sorts foundational items to the top' do
        post_graphql(query, current_user: create(:user))

        expect(nodes).to match([
          a_graphql_entity_for(foundational_flow),
          a_graphql_entity_for(newer_public_item)
        ])
      end
    end
  end

  context 'when selecting latest versions and their created by users' do
    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItems {
            nodes {
              latestVersion {
                createdBy { username }
              }
            }
          }
        }
      GRAPHQL
    end

    it 'avoids N+1 database queries' do
      catalog_item_1, catalog_item_2 = create_list(:ai_catalog_item, 2, :public, project: project)
      catalog_item_1.latest_version.update!(created_by: create(:user))

      post_graphql(query, current_user: nil) # Warm up

      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: nil)
      end

      create(:ai_catalog_item_version, item: catalog_item_1, version: '1.0.1', created_by: create(:user))
      create(:ai_catalog_item_version, item: catalog_item_2, version: '1.0.1', created_by: create(:user))

      expect do
        post_graphql(query, current_user: nil)
      end.not_to exceed_query_limit(control_count)

      expect(graphql_data_at(:ai_catalog_items, :nodes, :latest_version).compact.size).to eq(2)
    end
  end

  describe 'versions field' do
    let_it_be(:catalog_items) { create_list(:ai_catalog_item, 3, :public, project: project) }

    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItems {
            nodes {
              versions { nodes { id } }
            }
          }
        }
      GRAPHQL
    end

    it 'resolves versions for one item only, when the versions field call limit is exceeded' do
      post_graphql(query, current_user: nil)

      versions = graphql_data_at(:ai_catalog_items, :nodes).pluck('versions')

      expect(versions.size).to eq(3)
      expect(versions.compact.size).to eq(1)
      expect_graphql_errors_to_include(
        '"versions" field can be requested only for 1 AiCatalogItem(s) at a time.'
      )
    end
  end

  context 'when selecting the project and user permissions of items in different projects' do
    let_it_be(:group) { create(:group, :public) }
    let_it_be(:current_user) { create(:user) }

    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItems {
            nodes {
              project { id nameWithNamespace }
              userPermissions { adminAiCatalogItem readAiCatalogItem }
            }
          }
        }
      GRAPHQL
    end

    let(:project_queries) do
      Regexp.union(
        /FROM "(projects|routes|project_settings|organizations|project_authorizations|saml_providers)"/,
        /find_projects_by_id/
      )
    end

    def create_items_in_new_projects(count)
      Array.new(count) do
        create(:ai_catalog_item, :public, project: create(:project, :public, group: group))
      end
    end

    it 'loads the projects and their policy data once per page' do
      create_items_in_new_projects(2)

      post_graphql(query, current_user: current_user) # Warm up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      create_items_in_new_projects(3)

      expect do
        post_graphql(query, current_user: current_user)
      end.not_to exceed_all_query_limit(control).for_query(project_queries)

      expect(graphql_data_at(:ai_catalog_items, :nodes).size).to eq(5)
      expect(graphql_data_at(:ai_catalog_items, :nodes, :project, :name_with_namespace).compact.size).to eq(5)
    end

    context 'when the items are foundational and render their description' do
      let(:query) do
        <<~GRAPHQL
          {
            aiCatalogItems {
              nodes {
                descriptionHtml
                project { id nameWithNamespace }
                userPermissions { adminAiCatalogItem readAiCatalogItem }
              }
            }
          }
        GRAPHQL
      end

      def create_foundational_items_in_new_groups(count)
        Array.new(count) do
          project = create(:project, :public, group: create(:group, :public))
          create(:ai_catalog_third_party_flow, :public, verification_level: :gitlab_maintained, project: project)
        end
      end

      it 'loads the projects and their policy data once per page' do
        create_foundational_items_in_new_groups(2)

        post_graphql(query, current_user: current_user) # Warm up

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(query, current_user: current_user)
        end

        create_foundational_items_in_new_groups(3)

        expect do
          post_graphql(query, current_user: current_user)
        end.not_to exceed_all_query_limit(control).for_query(project_queries)

        expect(graphql_data_at(:ai_catalog_items, :nodes, :description_html).compact.size).to eq(5)
        expect(graphql_data_at(:ai_catalog_items, :nodes, :project, :name_with_namespace).compact.size).to eq(5)
      end
    end
  end

  context 'when authorizing private items in different top-level groups', :saas_gitlab_com_subscriptions do
    let_it_be(:current_user) { create(:user) }

    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItems(itemTypes: [FLOW]) {
            nodes { id name foundationalFlowReference }
          }
        }
      GRAPHQL
    end

    before do
      stub_saas_features(gitlab_duo_saas_only: true)
      stub_application_setting(check_namespace_plan: true)
      # Run the real stage check so the policy reads each root ancestor's plan and settings.
      allow(Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
    end

    def create_flows_in_new_groups(count)
      Array.new(count) do
        group = create(:group, :private)
        create(:gitlab_subscription, :ultimate, namespace: group)
        project = create(:project, :private, group: group)
        project.add_developer(current_user)
        create(:ai_catalog_flow, :private, project: project)
      end
    end

    it 'does not run more queries for more items' do
      create_flows_in_new_groups(1)

      post_graphql(query, current_user: current_user) # Warm up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      create_flows_in_new_groups(3)

      # Each project still checks whether an ancestor locks `duo_features_enabled`, which has no batch loader.
      expect do
        post_graphql(query, current_user: current_user)
      end.not_to exceed_all_query_limit(control).ignoring(/"lock_duo_features_enabled" = TRUE/)

      expect(graphql_data_at(:ai_catalog_items, :nodes).size).to eq(4)
    end

    it 'loads no project for a page of public items' do
      create_list(:ai_catalog_flow, 3, :public, project: create(:project, :public, group: create(:group, :public)))

      expect { post_graphql(query, current_user: current_user) }
        .not_to make_queries_matching(/FROM "projects" WHERE "projects"\."id"/)
    end
  end

  describe 'item_type argument' do
    let_it_be(:agent_type_item) { create(:ai_catalog_item, :public, item_type: :agent, project: project) }
    let_it_be(:flow_type_item) { create(:ai_catalog_item, :public, item_type: :flow, project: project) }

    context 'when not provided' do
      it 'returns all catalog items' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(a_graphql_entity_for(agent_type_item), a_graphql_entity_for(flow_type_item))
      end
    end

    context 'when agent' do
      let(:args) { { item_type: :AGENT } }

      it 'returns only agents' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(a_graphql_entity_for(agent_type_item))
      end
    end
  end

  describe 'item_types argument' do
    let_it_be(:agent_type_item) { create(:ai_catalog_item, :public, item_type: :agent, project: project) }
    let_it_be(:flow_type_item) { create(:ai_catalog_item, :public, item_type: :flow, project: project) }
    let_it_be(:third_party_flow_type_item) do
      create(:ai_catalog_item, :public, item_type: :third_party_flow, project: project)
    end

    context 'when not provided' do
      it 'returns all catalog items' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(agent_type_item),
          a_graphql_entity_for(flow_type_item),
          a_graphql_entity_for(third_party_flow_type_item)
        )
      end
    end

    context 'when flow AND third_party_flow' do
      let(:args) { { item_types: %i[FLOW THIRD_PARTY_FLOW] } }

      it 'returns only flows and third party flows' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(flow_type_item), a_graphql_entity_for(third_party_flow_type_item)
        )
      end
    end
  end

  it 'returns items in other organizations' do
    item = create(:ai_catalog_item, :public, organization: current_organization)
    other_organization_item = create(:ai_catalog_item, :public, organization: create(:organization))

    post_graphql(query, current_user: nil)

    expect(nodes).to include(a_graphql_entity_for(item), a_graphql_entity_for(other_organization_item))
  end

  describe 'search argument' do
    let_it_be(:issue_label_agent) { create(:ai_catalog_agent, :public, name: 'Autotriager', project: project) }
    let_it_be(:mr_review_flow) { create(:ai_catalog_flow, :public, description: 'MR reviewer', project: project) }

    context 'when matches part of an item name' do
      let(:args) { { search: 'triage' } }

      it 'returns the matching items' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(a_graphql_entity_for(issue_label_agent))
      end
    end

    context 'when matches part of an item description' do
      let(:args) { { search: 'review' } }

      it 'returns the matching items' do
        post_graphql(query, current_user: current_user)

        expect(nodes).to contain_exactly(a_graphql_entity_for(mr_review_flow))
      end
    end
  end

  context 'when isEnabledInManagedByProject field call limit is exceeded' do
    let_it_be(:catalog_items) { create_list(:ai_catalog_item, 2, :public, project: project) }

    let(:query) do
      <<~GRAPHQL
      {
        aiCatalogItems {
          nodes {
            id
            isEnabledInManagedByProject
          }
        }
      }
      GRAPHQL
    end

    it 'returns nil items for all but one, when isEnabledInManagedByProject field call limit is exceeded' do
      post_graphql(query, current_user: nil)
      nodes = graphql_data_at(:ai_catalog_items, :nodes)

      values = nodes.map do |node|
        next if node.nil?

        node['isEnabledInManagedByProject']
      end

      # Expect at least one of the nodes to have the field nulled out once limit: 1 is exceeded
      expect(values.compact.size).to eq(1)
      expect(values).to include(nil)
      expect_graphql_errors_to_include(
        '"isEnabledInManagedByProject" field can be requested only for 1 AiCatalogItem(s) at a time.'
      )
    end
  end

  describe 'starred field' do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:item_1) { create(:ai_catalog_item, :public, organization: current_organization) }

    let(:query) do
      <<~GRAPHQL
        {
          aiCatalogItems {
            nodes {
              starred
            }
          }
        }
      GRAPHQL
    end

    it 'avoids N+1 queries as more items are starred', :request_store, :use_sql_query_cache do
      item_1.star(current_user)

      post_graphql(query, current_user: current_user)

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      create(:ai_catalog_item, :public, organization: current_organization)

      expect do
        post_graphql(query, current_user: current_user)
      end.to issue_same_number_of_queries_as(control)
    end
  end
end
