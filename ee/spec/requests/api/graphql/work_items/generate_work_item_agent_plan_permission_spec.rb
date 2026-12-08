# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.workItem.userPermissions.generateWorkItemAgentPlan', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be_with_reload(:project) { create(:project, :private) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:work_item) { create(:work_item, project: project) }

  let(:duo_access) { true }
  let(:query) do
    graphql_query_for(:work_item, { id: work_item.to_global_id.to_s },
      'userPermissions { generateWorkItemAgentPlan }')
  end

  let(:permission) { graphql_data_at(:work_item, :user_permissions, :generate_work_item_agent_plan) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    stub_ee_application_setting(duo_features_enabled: true)
    allow_next_found_instance_of(User) do |user|
      allow(user).to receive(:allowed_to_use?).and_return(duo_access)
    end
  end

  context 'when the user is a developer with GitLab Duo access' do
    it 'returns true' do
      post_graphql(query, current_user: developer)

      expect(permission).to be(true)
    end
  end

  context 'when the user is a developer without GitLab Duo access' do
    let(:duo_access) { false }

    it 'returns false' do
      post_graphql(query, current_user: developer)

      expect(permission).to be(false)
    end
  end

  context 'when the user is a reporter' do
    it 'returns false' do
      post_graphql(query, current_user: reporter)

      expect(permission).to be(false)
    end
  end

  context 'when the project is archived' do
    before do
      project.update!(archived: true)
    end

    it 'returns false' do
      post_graphql(query, current_user: developer)

      expect(permission).to be(false)
    end
  end

  context 'when the work item belongs to a group' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_developer) { create(:user, developer_of: group) }
    let_it_be(:group_work_item) { create(:work_item, :group_level, namespace: group) }

    let(:query) do
      graphql_query_for(:work_item, { id: group_work_item.to_global_id.to_s },
        'userPermissions { generateWorkItemAgentPlan }')
    end

    before do
      stub_licensed_features(epics: true, ai_workflows: true)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
    end

    it 'returns false' do
      post_graphql(query, current_user: group_developer)

      expect(permission).to be(false)
    end
  end
end
