# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'querying duoCodeSuggestionsEnabled', feature_category: :code_suggestions do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group, maintainers: current_user) }

  let(:query) { graphql_query_for(:project, { full_path: project.full_path }, 'duoCodeSuggestionsEnabled') }

  subject(:duo_code_suggestions_enabled) do
    post_graphql(query, current_user: current_user)

    graphql_data_at(:project, :duo_code_suggestions_enabled)
  end

  it { is_expected.to be(true) }

  context 'when the project value is off' do
    before do
      project.project_setting.update!(duo_code_suggestions_enabled: false)
    end

    it { is_expected.to be(false) }
  end

  context 'when the group locks the setting off and the project value is still on' do
    before do
      group.namespace_settings.update!(duo_code_suggestions_enabled: false, lock_duo_code_suggestions_enabled: true)
    end

    it { is_expected.to be(false) }
  end

  describe 'a list of projects' do
    let_it_be(:parent_group) { create(:group) }
    let_it_be(:user) { create(:user, developer_of: parent_group) }
    let_it_be(:project_in_group) { create(:project, group: parent_group) }

    let(:query) do
      graphql_query_for(:group, { full_path: parent_group.full_path },
        query_graphql_field(:projects, { include_subgroups: true }, 'nodes { id duoCodeSuggestionsEnabled }'))
    end

    let(:value_by_project_id) do
      graphql_data_at(:group, :projects, :nodes).to_h do |node|
        [GlobalID.parse(node['id']).model_id.to_i, node['duoCodeSuggestionsEnabled']]
      end
    end

    it 'returns the cascaded value for each project without N+1 queries', :request_store, :use_sql_query_cache do
      post_graphql(query, current_user: user)

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

      locked_subgroup = create(:group, parent: parent_group)
      NamespaceSetting.upsert(
        {
          namespace_id: locked_subgroup.id,
          duo_code_suggestions_enabled: false,
          lock_duo_code_suggestions_enabled: true
        },
        unique_by: :namespace_id
      )
      locked_project = create(:project, group: locked_subgroup)
      ProjectSetting.upsert(
        { project_id: locked_project.id, duo_code_suggestions_enabled: true }, unique_by: :project_id
      )

      turned_off_project = create(:project, group: create(:group, parent: parent_group))
      ProjectSetting.upsert(
        { project_id: turned_off_project.id, duo_code_suggestions_enabled: false }, unique_by: :project_id
      )

      expect { post_graphql(query, current_user: user) }.to issue_same_number_of_queries_as(control)
      expect(graphql_errors).to be_nil
      expect(value_by_project_id).to eq(
        project_in_group.id => true,
        locked_project.id => false,
        turned_off_project.id => false
      )
    end
  end
end
