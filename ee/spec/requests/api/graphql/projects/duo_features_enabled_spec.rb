# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'querying duoFeaturesEnabled', feature_category: :dap_code_review do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project) }

  describe 'duoFeaturesEnabled' do
    before_all do
      project.add_maintainer(current_user)
    end

    it 'is available to query' do
      result = GitlabSchema.execute(%(
          query {
            project(fullPath: "#{project.full_path}") {
              duoFeaturesEnabled
            }
          }
        ), context: { current_user: current_user }).as_json

      expect(result.dig('data', 'project', 'duoFeaturesEnabled')).to eq(project.duo_features_enabled)
    end
  end

  describe 'duoFeaturesEnabled for a list of projects' do
    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user, developer_of: group) }
    let_it_be(:project_in_group) { create(:project, group: group) }

    let(:query) do
      graphql_query_for(:group, { full_path: group.full_path },
        query_graphql_field(:projects, { include_subgroups: true }, 'nodes { id duoFeaturesEnabled }'))
    end

    let(:duo_features_enabled_by_project_id) do
      graphql_data_at(:group, :projects, :nodes).to_h do |node|
        [GlobalID.parse(node['id']).model_id.to_i, node['duoFeaturesEnabled']]
      end
    end

    it 'returns the cascaded value for each project without N+1 queries', :request_store, :use_sql_query_cache do
      post_graphql(query, current_user: user)

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

      locked_subgroup = create(:group, parent: group)
      NamespaceSetting.upsert(
        { namespace_id: locked_subgroup.id, duo_features_enabled: false, lock_duo_features_enabled: true },
        unique_by: :namespace_id
      )
      locked_project = create(:project, group: locked_subgroup)
      ProjectSetting.upsert({ project_id: locked_project.id, duo_features_enabled: true }, unique_by: :project_id)

      disabled_project = create(:project, group: create(:group, parent: group))
      ProjectSetting.upsert({ project_id: disabled_project.id, duo_features_enabled: false }, unique_by: :project_id)

      expect { post_graphql(query, current_user: user) }.to issue_same_number_of_queries_as(control)
      expect(graphql_errors).to be_nil
      expect(duo_features_enabled_by_project_id).to eq(
        project_in_group.id => true,
        locked_project.id => false,
        disabled_project.id => false
      )
    end
  end
end
