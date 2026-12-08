# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group.aiCatalogItems', :with_current_organization, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:reporter_user) { create(:user) }
  let_it_be(:developer_user) { create(:user) }
  let_it_be(:group) { create(:group, developers: developer_user, reporters: reporter_user) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, :in_group, developers: developer_user) }

  let_it_be_with_reload(:public_flow) { create(:ai_catalog_flow, :public, project: project) }
  let_it_be_with_reload(:restricted_agent) { create(:ai_catalog_agent, :restricted, project: project) }
  let_it_be_with_reload(:private_agent) { create(:ai_catalog_agent, :private, project: project) }
  let_it_be(:deleted_private_agent) { create(:ai_catalog_agent, :private, :soft_deleted, project: project) }
  let_it_be(:private_agent_of_other_project) { create(:ai_catalog_agent, :private, project: other_project) }

  let_it_be_with_reload(:public_agent_of_other_project) do
    create(:ai_catalog_agent, :public, project: other_project)
  end

  let_it_be(:restricted_agent_of_other_project) { create(:ai_catalog_agent, :restricted, project: other_project) }

  let(:current_user) { developer_user }
  let(:args) { {} }
  let(:item_fields) { all_graphql_fields_for('AiCatalogItem') }

  let(:nodes) { graphql_data_at(:group, :ai_catalog_items, :nodes) }

  let(:query) do
    graphql_query_for(
      :group,
      { full_path: group.full_path },
      query_graphql_field(
        :ai_catalog_items,
        attributes_to_graphql(args).to_s,
        "#{query_graphql_field(:nodes, {}, item_fields)} count"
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

    it 'returns public, restricted and readable private items, excluding deleted and outside private items' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(public_flow),
        a_graphql_entity_for(restricted_agent),
        a_graphql_entity_for(private_agent),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end
  end

  context 'with private items in subgroups' do
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup) }
    let_it_be(:subgroup_private_agent) { create(:ai_catalog_agent, :private, project: subgroup_project) }
    let_it_be(:sibling_subgroup) { create(:group, parent: group) }
    let_it_be(:sibling_project) { create(:project, group: sibling_subgroup) }
    let_it_be(:sibling_private_agent) { create(:ai_catalog_agent, :private, project: sibling_project) }

    it 'includes private items from descendant projects' do
      execute_query

      expect(nodes).to include(
        a_graphql_entity_for(subgroup_private_agent), a_graphql_entity_for(sibling_private_agent)
      )
    end

    context 'when querying a subgroup' do
      let(:query) do
        graphql_query_for(:group, { full_path: subgroup.full_path },
          'aiCatalogItems { nodes { id } }')
      end

      it 'excludes private items from ancestor projects, sibling subgroups and other top-level groups' do
        execute_query

        expect(nodes).to include(a_graphql_entity_for(subgroup_private_agent))
        expect(nodes).not_to include(
          a_graphql_entity_for(private_agent),
          a_graphql_entity_for(sibling_private_agent),
          a_graphql_entity_for(private_agent_of_other_project)
        )
      end
    end
  end

  context 'when the user cannot read some private items' do
    let_it_be(:current_user) { create(:user, guest_of: project) }
    let_it_be(:hidden_project) { create(:project, group: group) }
    let_it_be(:visible_item) do
      create(:ai_catalog_agent, :private, project: project, name: 'Authorization visible', star_count: 1)
    end

    let_it_be(:hidden_item) do
      create(:ai_catalog_agent, :private, project: hidden_project, name: 'Authorization hidden', star_count: 10)
    end

    let(:args) { { search: 'Authorization', first: 1 } }
    let(:item_fields) { 'id' }

    before do
      # Group developers inherit access to every project, so isolate project visibility from group authorization.
      stub_ability(current_user, group, read_ai_catalog_item: true)
    end

    shared_examples 'filters private items before pagination' do
      it 'returns readable nodes and a count excluding unreadable items' do
        execute_query

        expect(graphql_errors).to be_nil
        expect(nodes).to contain_exactly(a_graphql_entity_for(visible_item))
        expect(graphql_data_at(:group, :ai_catalog_items, :count)).to eq(1)
      end
    end

    it_behaves_like 'filters private items before pagination'

    context 'with an explicit sort' do
      let(:args) { super().merge(sort: :STAR_COUNT_DESC) }

      it_behaves_like 'filters private items before pagination'
    end
  end

  context 'when filtering by `enabled_by`' do
    before_all do
      create(:ai_catalog_item_consumer, :inheritance, group: group, item: public_flow)

      agent_group_consumer = create(:ai_catalog_item_consumer, group: group, item: restricted_agent)
      create(:ai_catalog_item_consumer, project: project, item: restricted_agent,
        parent_item_consumer: agent_group_consumer)

      private_group_consumer = create(:ai_catalog_item_consumer, group: group, item: private_agent)
      create(:ai_catalog_item_consumer, project: project, item: private_agent,
        parent_item_consumer: private_group_consumer)
    end

    context 'when `enabled_by` is `INHERITANCE`' do
      let(:args) { { enabled_by: [:INHERITANCE] } }

      it_behaves_like 'returns success'

      it 'returns items enabled through group inheritance' do
        execute_query

        expect(nodes).to contain_exactly(a_graphql_entity_for(public_flow))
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

    context 'when `enabled_by` is `PROJECT_DIRECT`' do
      let(:args) { { enabled_by: [:PROJECT_DIRECT] } }

      it 'returns items whose group configuration is used by a project in the group' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(restricted_agent),
          a_graphql_entity_for(private_agent)
        )
      end
    end

    context 'when `enabled_by` is `INHERITANCE` and `PROJECT_DIRECT`' do
      let(:args) { { enabled_by: [:INHERITANCE, :PROJECT_DIRECT] } }

      it 'returns items enabled in either way' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(public_flow),
          a_graphql_entity_for(restricted_agent),
          a_graphql_entity_for(private_agent)
        )
      end
    end

    context 'when `enabled_by` is `NONE`' do
      let_it_be(:not_enabled_private_agent) { create(:ai_catalog_agent, :private, project: project) }

      let(:args) { { enabled_by: [:NONE] } }

      it_behaves_like 'returns success'

      it 'returns items that are not enabled in any way' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(not_enabled_private_agent),
          a_graphql_entity_for(public_agent_of_other_project)
        )
      end

      context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_group_inherited_consumers: false)
        end

        it 'returns items that are not enabled in a project' do
          execute_query

          expect(nodes).to contain_exactly(
            a_graphql_entity_for(public_flow),
            a_graphql_entity_for(not_enabled_private_agent),
            a_graphql_entity_for(public_agent_of_other_project)
          )
        end
      end
    end

    context 'when `enabled_by` is `NONE` and `INHERITANCE`' do
      let(:args) { { enabled_by: [:NONE, :INHERITANCE] } }

      it 'returns items that are not enabled, or enabled through group inheritance' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(public_flow),
          a_graphql_entity_for(public_agent_of_other_project)
        )
      end
    end

    context 'when `enabled_by` is `NONE` and `PROJECT_DIRECT`' do
      let(:args) { { enabled_by: [:NONE, :PROJECT_DIRECT] } }

      it 'returns items that are not enabled, or enabled in projects' do
        execute_query

        expect(nodes).to contain_exactly(
          a_graphql_entity_for(restricted_agent),
          a_graphql_entity_for(private_agent),
          a_graphql_entity_for(public_agent_of_other_project)
        )
      end
    end
  end

  context 'when user is a reporter of the group' do
    let(:current_user) { reporter_user }

    it_behaves_like 'returns success'

    it 'returns no items' do
      execute_query

      expect(nodes).to be_empty
    end
  end

  context 'when user is not a member of the group' do
    let(:current_user) { create(:user) }

    it_behaves_like 'returns success'

    it 'returns no items' do
      execute_query

      expect(nodes).to be_empty
    end
  end

  context 'when filtering by `item_types`' do
    let(:args) { super().merge(item_types: [:AGENT]) }

    it 'returns only agents' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(restricted_agent),
        a_graphql_entity_for(private_agent),
        a_graphql_entity_for(public_agent_of_other_project)
      )
    end
  end

  context 'when filtering by `search`' do
    let(:args) { super().merge(search: 'triage') }

    let_it_be(:issue_label_agent) do
      create(:ai_catalog_agent, :public, name: 'Autotriager', project: project)
    end

    let_it_be(:mr_review_flow) do
      create(:ai_catalog_flow, :private, project: project, description: 'Flow to triage issues')
    end

    it 'returns items matching name or description' do
      execute_query

      expect(nodes).to contain_exactly(
        a_graphql_entity_for(issue_label_agent),
        a_graphql_entity_for(mr_review_flow)
      )
    end
  end

  context 'when sorting' do
    let(:args) { super().merge(sort: :STAR_COUNT_DESC) }

    before do
      private_agent.update!(star_count: 30)
      public_flow.update!(star_count: 5)
      restricted_agent.update!(star_count: 20)
      public_agent_of_other_project.update!(star_count: 10)
    end

    it 'returns items in the requested order' do
      execute_query

      expect(nodes).to match([
        a_graphql_entity_for(private_agent),
        a_graphql_entity_for(restricted_agent),
        a_graphql_entity_for(public_agent_of_other_project),
        a_graphql_entity_for(public_flow)
      ])
    end
  end
end
