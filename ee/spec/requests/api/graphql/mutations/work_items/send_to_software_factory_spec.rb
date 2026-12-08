# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Sending a work item to the Software Factory', feature_category: :dap_triggers do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) do
    create(:project, :custom_repo, group: group,
      files: { Gitlab::Ai::DapFactory::Configuration::PATH => { 'status' => { 'triage' => 'In progress' } }.to_yaml })
  end

  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

  let(:current_user) { developer }
  let(:mutation_params) { { id: work_item.to_global_id.to_s } }
  let(:mutation) { graphql_mutation(:work_item_send_to_software_factory, mutation_params, mutation_fields) }
  let(:mutation_response) { graphql_mutation_response(:work_item_send_to_software_factory) }
  let(:mutation_fields) do
    <<~FIELDS
      workItem {
        widgets {
          ... on WorkItemWidgetAgentPlan { aiPlanningEnabled }
          ... on WorkItemWidgetStatus { status { name } }
        }
      }
      errors
    FIELDS
  end

  let(:widgets) { mutation_response.dig('workItem', 'widgets').reduce({}, :merge) }

  let_it_be_with_reload(:automation) do
    create(:ai_flow_trigger, project: project, event_types: [Ai::FlowTrigger::EVENT_TYPES[:work_item]],
      filter: {
        'work_item' => {
          'rules' => [
            { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
            { 'field' => 'status.name', 'operator' => 'in', 'value' => ['In progress'] }
          ]
        }
      })
  end

  before do
    stub_licensed_features(ai_workflows: true, work_item_status: true)
    stub_ee_application_setting(duo_features_enabled: true)
    allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
  end

  it 'turns on AI planning and sets the triage status' do
    post_graphql_mutation(mutation, current_user: current_user)

    expect_graphql_errors_to_be_empty
    expect(mutation_response['errors']).to be_empty
    expect(widgets).to include('aiPlanningEnabled' => true, 'status' => { 'name' => 'In progress' })
  end

  context 'when no active automation starts on the triage status' do
    before do
      automation.update!(active: false)
    end

    it 'returns the error and the unchanged work item' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_be_empty
      expect(mutation_response['errors']).to contain_exactly(
        'No active automation starts on the triage status In progress.')
      expect(widgets).to include('aiPlanningEnabled' => false, 'status' => { 'name' => 'To do' })
    end
  end

  context 'when the user reached the rate limit of work item updates' do
    before do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:work_item_update, hash_including(scope: { user: developer })).and_return(true)
    end

    it 'returns 429 and does not turn on AI planning' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:too_many_requests)
      expect(work_item.reload).not_to be_ai_planning_enabled
    end
  end

  context 'when the Software Factory is not available' do
    before do
      stub_feature_flags(dap_software_factory: false)
    end

    it 'returns a resource not available error' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include("The resource that you are attempting to access does not exist")
      expect(work_item.reload).not_to be_ai_planning_enabled
    end
  end

  context 'when the user cannot update the work item' do
    let(:current_user) { guest }

    it 'returns a resource not available error' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include("The resource that you are attempting to access does not exist")
      expect(work_item.reload).not_to be_ai_planning_enabled
    end
  end

  context 'when the user can update the work item but cannot set its status' do
    let_it_be(:work_item) { create(:work_item, :issue, project: project, author: guest) }
    let(:current_user) { guest }

    it 'returns a resource not available error' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include("The resource that you are attempting to access does not exist")
      expect(work_item.reload).not_to be_ai_planning_enabled
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :update_work_item do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:mutation) { graphql_mutation(:work_item_send_to_software_factory, mutation_params, 'errors') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  # The mutation class and the mutation field both check the scope, so this request goes through both.
  context 'with an OAuth token with the ai_workflows scope' do
    let(:oauth_token) { create(:oauth_access_token, user: current_user, scopes: [:ai_workflows]) }

    it 'turns on AI planning and sets the triage status' do
      post_graphql_mutation(mutation, token: { oauth_access_token: oauth_token })

      expect_graphql_errors_to_be_empty
      expect(mutation_response['errors']).to be_empty
      expect(widgets).to include('aiPlanningEnabled' => true, 'status' => { 'name' => 'In progress' })
    end
  end

  context 'with an OAuth token without the ai_workflows scope' do
    let(:oauth_token) { create(:oauth_access_token, user: current_user, scopes: [:read_api]) }

    it 'rejects the request and does not turn on AI planning' do
      post_graphql_mutation(mutation, token: { oauth_access_token: oauth_token })

      expect_graphql_errors_to_include("The resource that you are attempting to access does not exist")
      expect(work_item.reload).not_to be_ai_planning_enabled
    end
  end
end
