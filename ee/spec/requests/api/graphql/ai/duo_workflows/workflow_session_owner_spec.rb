# frozen_string_literal: true

require 'spec_helper'

# The Duo Workflow Service reads the session owner from this query to name them in the system prompt.
RSpec.describe 'Querying the owner of a Duo Workflow', :aggregate_failures, feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, maintainer_of: project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  let(:query) do
    graphql_query_for('duoWorkflowWorkflows', { workflow_id: workflow.to_global_id.to_s },
      'nodes { user { username human } }')
  end

  def returned_owner(token)
    post_graphql(query, token: { oauth_access_token: token })

    expect(graphql_errors).to be_nil
    graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0, 'user')
  end

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end
  end

  it 'returns the owner to an ai_workflows OAuth token' do
    token = create(:oauth_access_token, user: user, scopes: [:ai_workflows])

    expect(returned_owner(token)).to eq('username' => user.username, 'human' => true)
  end

  it "returns the human owner to the flow's service account acting for the user" do
    service_account = create(:user, :service_account, developer_of: project, composite_identity_enforced: true)
    token = create(:oauth_access_token, user: service_account, scopes: ['ai_workflows', "user:#{user.id}"])

    expect(returned_owner(token)).to eq('username' => user.username, 'human' => true)
  end

  context 'when a service account owns the session' do
    let_it_be(:service_account) { create(:user, :service_account, developer_of: project) }
    let_it_be(:workflow) { create(:duo_workflows_workflow, user: service_account, project: project) }

    it 'says the owner is not human' do
      token = create(:oauth_access_token, user: service_account, scopes: [:ai_workflows])

      expect(returned_owner(token)).to eq('username' => service_account.username, 'human' => false)
    end
  end
end
