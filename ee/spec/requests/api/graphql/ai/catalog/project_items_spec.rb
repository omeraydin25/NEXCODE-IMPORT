# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project.aiCatalogItems', :with_current_organization, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:guest_user) { create(:user) }
  let_it_be(:developer_user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group, developers: developer_user, guests: guest_user) }
  let_it_be(:other_project) { create(:project) }

  let_it_be(:flow) { create(:ai_catalog_flow, project: project) }
  let_it_be(:agent) { create(:ai_catalog_agent, project: project) }

  let_it_be(:private_agent_of_other_project) { create(:ai_catalog_agent, :private, project: other_project) }
  let_it_be(:public_agent_of_other_project) { create(:ai_catalog_agent, :public, project: other_project) }

  let(:current_user) { developer_user }
  let(:args) { {} }

  let(:nodes) { graphql_data_at(:project, :ai_catalog_items, :nodes) }

  let(:query) do
    graphql_query_for(
      :project,
      { full_path: project.full_path },
      query_graphql_field(
        :ai_catalog_items,
        attributes_to_graphql(args).to_s,
        query_graphql_field(:nodes, {}, all_graphql_fields_for('AiCatalogItem'))
      )
    )
  end

  subject(:execute_query) { post_graphql(query, current_user: current_user) }

  shared_examples 'returns success' do
    it 'returns success' do
      execute_query
      expect(response).to have_gitlab_http_status(:success)
    end
  end

  before do
    enable_ai_catalog
  end

  context 'without filters' do
    it_behaves_like 'returns success'

    it 'returns all available items including public ones' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(flow),
        a_graphql_entity_for(agent),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end
  end

  context 'when user is a guest+ of the project' do
    let(:current_user) { guest_user }

    it_behaves_like 'returns success'

    it 'returns only accessible items' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(agent),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end
  end

  context 'when user has no access to the project' do
    let(:current_user) { create(:user) }

    it_behaves_like 'returns success'

    it 'returns no items' do
      execute_query

      expect(nodes).to be_nil
    end
  end

  context 'when filtering by `item_types`' do
    let(:args) { { item_types: [:AGENT] } }

    it 'returns only agents' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(agent),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end
  end

  context 'when filtering by `enabled`' do
    let_it_be(:public_flow_of_other_project) { create(:ai_catalog_flow, :public, project: other_project) }
    let_it_be(:inherited_flow_of_other_project) { create(:ai_catalog_flow, :public, project: other_project) }

    let(:args) { { enabled: true } }

    before_all do
      create(:ai_catalog_item_consumer, item: flow, project: project)
      create(:ai_catalog_item_consumer, item: public_flow_of_other_project, project: project)
      create(:ai_catalog_item_consumer, :inheritance, group: group, item: inherited_flow_of_other_project)
    end

    it 'returns items enabled directly in the project' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(flow),
        a_graphql_entity_for(public_flow_of_other_project)
      )
    end

    context 'when `all_available` is `true`' do
      let(:args) { { enabled: true, all_available: true } }

      it 'returns items enabled directly in the project, including ones from other projects' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(flow),
          a_graphql_entity_for(public_flow_of_other_project)
        )
      end
    end

    context 'when `all_available` is `false`' do
      let(:args) { { enabled: true, all_available: false } }

      it 'returns project items enabled directly in the project' do
        execute_query

        expect(nodes).to contain_exactly(a_graphql_entity_for(flow))
      end
    end

    context 'when `enabled` is `false`' do
      let(:args) { { enabled: false } }

      it 'returns items not enabled directly in the project, including items enabled through group inheritance' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(agent),
          a_graphql_entity_for(public_agent_of_other_project),
          a_graphql_entity_for(inherited_flow_of_other_project)
        )
      end
    end

    context 'when `enabled_by` is also given' do
      let(:args) { { enabled: true, enabled_by: [:DIRECT] } }

      it 'returns an error' do
        execute_query

        expect_graphql_errors_to_include('Only one of [enabled, enabledBy] arguments is allowed at the same time.')
      end
    end
  end

  context 'when filtering by `enabled_by`' do
    let_it_be(:public_flow_of_other_project) { create(:ai_catalog_flow, :public, project: other_project) }

    before_all do
      create(:ai_catalog_item_consumer, item: flow, project: project)
      create(:ai_catalog_item_consumer, :inheritance, group: group, item: public_flow_of_other_project)
    end

    context 'when `enabled_by` is `DIRECT`' do
      let(:args) { { enabled_by: [:DIRECT] } }

      it_behaves_like 'returns success'

      it 'returns items enabled directly in the project' do
        execute_query

        expect(nodes).to contain_exactly(a_graphql_entity_for(flow))
      end
    end

    context 'when `enabled_by` is `GROUP_INHERITANCE`' do
      let(:args) { { enabled_by: [:GROUP_INHERITANCE] } }

      it 'returns items enabled through group inheritance' do
        execute_query

        expect(nodes).to contain_exactly(a_graphql_entity_for(public_flow_of_other_project))
      end

      context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_group_inherited_consumers: false)
        end

        it 'returns no items' do
          execute_query

          expect(nodes).to be_empty
        end
      end
    end

    context 'when `enabled_by` is `DIRECT` and `GROUP_INHERITANCE`' do
      let(:args) { { enabled_by: [:DIRECT, :GROUP_INHERITANCE] } }

      it 'returns items enabled in either way' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(flow),
          a_graphql_entity_for(public_flow_of_other_project)
        )
      end
    end

    context 'when `enabled_by` is `NONE`' do
      let(:args) { { enabled_by: [:NONE] } }

      it 'returns items not enabled in any way' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(agent),
          a_graphql_entity_for(public_agent_of_other_project)
        )
      end
    end
  end

  context 'when filtering by `all_available`' do
    let(:args) { { all_available: true } }

    it 'returns all available items including public ones' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(agent),
        a_graphql_entity_for(flow),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end

    context 'when `all_available` is `false`' do
      let(:args) { { all_available: false } }

      it 'returns project items' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(flow),
          a_graphql_entity_for(agent)
        )
      end
    end

    context 'when `managed` is also given' do
      let(:args) { { all_available: true, managed: false } }

      it 'returns an error' do
        execute_query

        expect_graphql_errors_to_include('Only one of [allAvailable, managed] arguments is allowed at the same time.')
      end
    end
  end

  context 'when filtering by `managed`' do
    context 'when `managed` is `false`' do
      let(:args) { { managed: false } }

      it 'returns all available items including public ones' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(agent),
          a_graphql_entity_for(flow),
          a_graphql_entity_for(public_agent_of_other_project)
        )
      end
    end

    context 'when `managed` is `true`' do
      let(:args) { { managed: true } }

      it 'returns project items' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(flow),
          a_graphql_entity_for(agent)
        )
      end
    end
  end

  context 'when filtering by `search`' do
    let(:args) { { search: 'triage' } }

    let_it_be(:issue_label_agent) do
      create(:ai_catalog_agent, name: 'Autotriager', project: project)
    end

    let_it_be(:mr_review_flow) do
      create(:ai_catalog_flow, project: project, description: 'Flow to triage issues')
    end

    it 'returns items matching name or description' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(issue_label_agent),
        a_graphql_entity_for(mr_review_flow)
      )
    end
  end

  context 'when selecting the project and user permissions of items from other projects' do
    let_it_be(:group) { create(:group, :public) }

    let(:query) do
      <<~GRAPHQL
        {
          project(fullPath: "#{project.full_path}") {
            aiCatalogItems(allAvailable: true) {
              nodes {
                project { id nameWithNamespace }
                userPermissions { adminAiCatalogItem readAiCatalogItem }
              }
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

      expect(nodes.size).to eq(8)
    end
  end

  context 'when authorizing restricted items from other projects in the group hierarchy' do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:subgroup) { create(:group, :private, parent: group, developers: current_user) }
    let_it_be(:project) { create(:project, :private, group: subgroup) }

    let(:query) do
      <<~GRAPHQL
        {
          project(fullPath: "#{project.full_path}") {
            aiCatalogItems(allAvailable: true) {
              nodes { id name }
            }
          }
        }
      GRAPHQL
    end

    before do
      # Run the real stage check so the policy reads each root ancestor's settings.
      allow(Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
    end

    def create_restricted_items_in_new_projects(count)
      Array.new(count) do
        create(:ai_catalog_flow, :restricted, project: create(:project, :private, group: group))
      end
    end

    it 'does not run more queries for more items' do
      items = create_restricted_items_in_new_projects(1)

      post_graphql(query, current_user: current_user) # Warm up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        post_graphql(query, current_user: current_user)
      end

      items += create_restricted_items_in_new_projects(3)

      # Each project still checks whether an ancestor locks `duo_features_enabled`, which has no batch loader.
      expect do
        post_graphql(query, current_user: current_user)
      end.not_to exceed_all_query_limit(control).ignoring(/"lock_duo_features_enabled" = TRUE/)

      expect(nodes).to include(*items.map { |item| a_graphql_entity_for(item) })
    end
  end
end
