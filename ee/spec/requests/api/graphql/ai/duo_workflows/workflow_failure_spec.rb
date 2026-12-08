# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the failure of a Duo Workflow', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:user) { create(:user, developer_of: group) }

  let(:fields) do
    <<~GRAPHQL
      nodes {
        id
        failureCategory
        failureCause
        dropReason
      }
    GRAPHQL
  end

  let(:query) { graphql_query_for('duoWorkflowWorkflows', {}, fields) }
  let(:node) { graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0) }

  before do
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)

    post_graphql(query, current_user: user)
  end

  context 'when the session failed with a drop reason' do
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :failed, project: project, user: user, drop_reason: 'job_failed')
    end

    it 'returns the category, cause and drop reason', :aggregate_failures do
      expect(graphql_errors).to be_nil
      expect(node).to include(
        'failureCategory' => 'UNKNOWN',
        'failureCause' => 'The CI job for the session failed',
        'dropReason' => 'JOB_FAILED'
      )
    end
  end

  context 'when the session failed with no drop reason' do
    let_it_be(:workflow) { create(:duo_workflows_workflow, :failed, project: project, user: user, drop_reason: nil) }

    it 'returns an unknown category and no cause', :aggregate_failures do
      expect(node).to include('failureCategory' => 'UNKNOWN', 'failureCause' => nil, 'dropReason' => nil)
    end
  end

  context 'when the session is running' do
    let_it_be(:workflow) { create(:duo_workflows_workflow, :running, project: project, user: user) }

    it 'returns no failure', :aggregate_failures do
      expect(node).to include('failureCategory' => nil, 'failureCause' => nil, 'dropReason' => nil)
    end
  end

  context 'when a failed session was retried' do
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :failed, project: project, user: user, drop_reason: 'no_activity').tap(&:retry!)
    end

    it 'returns no failure', :aggregate_failures do
      expect(node).to include('failureCategory' => nil, 'failureCause' => nil, 'dropReason' => nil)
    end
  end
end
