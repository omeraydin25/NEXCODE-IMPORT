# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'AiCatalogItem.hasDirectProjectConfigurationsInGroup', :with_current_organization,
  feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:maintainer) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:group) { create(:group, maintainers: maintainer, guests: guest) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:item) { create(:ai_catalog_flow, :public) }

  let(:current_user) { maintainer }
  let(:group_gid) { group.to_global_id }
  let(:value) { graphql_data_at(:ai_catalog_item, :has_direct_project_configurations_in_group) }

  let(:query) do
    <<~GRAPHQL
      {
        aiCatalogItem(id: "#{item.to_global_id}") {
          hasDirectProjectConfigurationsInGroup(groupId: "#{group_gid}")
        }
      }
    GRAPHQL
  end

  subject(:execute_query) { post_graphql(query, current_user: current_user) }

  before do
    enable_ai_catalog
  end

  context 'when a project in the group has a configuration of the item' do
    before_all do
      create(:ai_catalog_item_consumer, :child_item_consumer, item: item, project: project)
    end

    it 'returns true' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(value).to be(true)
    end

    context 'when user is a guest of the group' do
      let(:current_user) { guest }

      it 'returns true' do
        execute_query

        expect(value).to be(true)
      end
    end

    context 'when user is not a member of the group' do
      let(:current_user) { create(:user) }

      it 'returns null' do
        execute_query

        expect(value).to be_nil
      end
    end
  end

  context 'when no project in the group has a configuration of the item' do
    it 'returns false' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(value).to be(false)
    end
  end

  context 'when the group is not a top-level group' do
    let_it_be(:subgroup) { create(:group, parent: group) }

    let(:group_gid) { subgroup.to_global_id }

    it 'returns null' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(value).to be_nil
    end
  end

  context 'when the group does not exist' do
    let(:group_gid) { "gid://gitlab/Group/#{non_existing_record_id}" }

    it 'returns null' do
      execute_query

      expect(value).to be_nil
    end
  end

  context 'when the field is requested for more than one item' do
    let_it_be(:other_item) { create(:ai_catalog_flow, :public) }

    let(:query) do
      <<~GRAPHQL
        {
          first: aiCatalogItem(id: "#{item.to_global_id}") {
            hasDirectProjectConfigurationsInGroup(groupId: "#{group_gid}")
          }
          second: aiCatalogItem(id: "#{other_item.to_global_id}") {
            hasDirectProjectConfigurationsInGroup(groupId: "#{group_gid}")
          }
        }
      GRAPHQL
    end

    before_all do
      create(:ai_catalog_item_consumer, :child_item_consumer, item: item, project: project)
    end

    it 'returns the value for each item' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:first, :has_direct_project_configurations_in_group)).to be(true)
      expect(graphql_data_at(:second, :has_direct_project_configurations_in_group)).to be(false)
    end
  end

  context 'when the field is requested for more than one group' do
    let_it_be(:other_group) { create(:group, maintainers: maintainer) }

    let(:query) do
      <<~GRAPHQL
        {
          first: aiCatalogItem(id: "#{item.to_global_id}") {
            hasDirectProjectConfigurationsInGroup(groupId: "#{group_gid}")
          }
          second: aiCatalogItem(id: "#{item.to_global_id}") {
            hasDirectProjectConfigurationsInGroup(groupId: "#{other_group.to_global_id}")
          }
        }
      GRAPHQL
    end

    before_all do
      create(:ai_catalog_item_consumer, :child_item_consumer, item: item, project: project)
    end

    it 'returns the value for each group' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:first, :has_direct_project_configurations_in_group)).to be(true)
      expect(graphql_data_at(:second, :has_direct_project_configurations_in_group)).to be(false)
    end
  end

  context 'when the field is requested for a list of items' do
    let(:query) do
      <<~GRAPHQL
        {
          group(fullPath: "#{group.full_path}") {
            aiCatalogItems {
              nodes {
                id
                hasDirectProjectConfigurationsInGroup(groupId: "#{group_gid}")
              }
            }
          }
        }
      GRAPHQL
    end

    let(:values_by_item_id) do
      graphql_data_at(:group, :ai_catalog_items, :nodes).to_h do |node|
        [GlobalID.parse(node['id']).model_id.to_i, node['hasDirectProjectConfigurationsInGroup']]
      end
    end

    before_all do
      create(:ai_catalog_item_consumer, :child_item_consumer, item: item, project: project)
    end

    it 'returns the value for each item' do
      execute_query

      expect_graphql_errors_to_be_empty
      expect(values_by_item_id).to include(item.id => true)
      expect(values_by_item_id.except(item.id).values).to all(be(false))
    end

    it 'does not run more queries for more items' do
      # Warm up, so one-off queries in the first request don't hide extra queries per item.
      post_graphql(query, current_user: current_user)
      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: current_user) }

      create_list(:ai_catalog_flow, 2, :public).each do |other_item|
        create(:ai_catalog_item_consumer, :child_item_consumer, item: other_item,
          project: create(:project, group: group))
      end

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_all_query_limit(control)
    end
  end
end
