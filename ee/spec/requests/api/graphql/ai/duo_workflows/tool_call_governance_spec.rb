# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying toolCallGovernance on a Duo Workflow', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:session_group) { create(:group) }
  let_it_be(:session_project) { create(:project, group: session_group) }
  let_it_be(:target_group) { create(:group) }
  let_it_be(:target_project) { create(:project, group: target_group) }
  let_it_be(:private_project) { create(:project, :private) }
  let_it_be(:user) { create(:user, developer_of: [session_group, target_group]) }
  let_it_be(:workflow) do
    create(:duo_workflows_workflow, :agentic_chat, environment: :web, project: session_project, user: user)
  end

  let(:current_user) { user }
  let(:tool_name) { 'create_work_item' }
  let(:tool_call_args) { { project_id: target_project.full_path, title: 'A' }.to_json }
  let(:query) do
    <<~GQL
      query {
        duoWorkflowWorkflows(workflowId: "#{workflow.to_global_id}") {
          nodes {
            toolCallGovernance(toolName: "#{tool_name}", toolCallArgs: #{tool_call_args.to_json}) {
              permission
              governingContainerPath
              message
            }
          }
        }
      }
    GQL
  end

  let(:governance) { graphql_data_at(:duo_workflow_workflows, :nodes, 0, :tool_call_governance) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    # rubocop:disable RSpec/AnyInstanceOf -- the request loads its own User instance
    allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
    # rubocop:enable RSpec/AnyInstanceOf
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
    end

    create(:ai_tool_rule, namespace: session_group, tool_name: tool_name, web_access: :allow)
    create(:ai_tool_rule, namespace: target_group, tool_name: tool_name, web_access: :deny)
  end

  it 'denies a write to a project in another top-level group that denies the tool, naming it' do
    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(governance).to eq(
      'permission' => 'DENY',
      'governingContainerPath' => target_project.full_path,
      'message' => "create_work_item is denied by the AI tool rules of #{target_project.full_path}."
    )
  end

  it "returns ALLOW for a target that asks, so the target's rules cannot be probed" do
    Ai::ToolRule.find_by!(namespace: target_group, tool_name: tool_name).update!(web_access: :ask)

    post_graphql(query, current_user: current_user)

    expect(governance).to eq('permission' => 'ALLOW', 'governingContainerPath' => nil, 'message' => nil)
  end

  def governance_for(target_workflow, **params)
    query = <<~GQL
      query {
        duoWorkflowWorkflows(workflowId: "#{target_workflow.to_global_id}") {
          nodes {
            toolCallGovernance(toolName: "#{tool_name}", toolCallArgs: #{tool_call_args.to_json}) { permission }
          }
        }
      }
    GQL

    post_graphql(query, **params)

    graphql_data_at(:duo_workflow_workflows, :nodes, 0)
  end

  it 'returns nothing to a member who can read the session but is not its principal' do
    pipeline_workflow = create(:duo_workflows_workflow, user: user, project: session_project, environment: :web)
    reader = create(:user, developer_of: [session_group, target_group])

    expect(governance_for(pipeline_workflow, current_user: reader)).to include('toolCallGovernance' => nil)
  end

  it "answers the flow's service account acting for the session's user" do
    service_account = create(:user, :service_account, developer_of: [session_group, target_group],
      composite_identity_enforced: true)
    pipeline_workflow = create(:duo_workflows_workflow, user: user, project: session_project, environment: :web)
    token = create(:oauth_access_token, user: service_account, scopes: ['ai_workflows', "user:#{user.id}"])

    expect(governance_for(pipeline_workflow, token: { oauth_access_token: token }))
      .to eq('toolCallGovernance' => { 'permission' => 'DENY' })
  end

  it 'answers a Slack assistant session for its user' do
    slack_workflow = create(:duo_workflows_workflow, user: user, project: session_project, environment: :ambient,
      workflow_definition: Ai::Catalog::FoundationalFlow.slack_assistant_v1.foundational_flow_reference,
      messaging_callback_context: { 'adapter' => 'slack', 'team_id' => 'T1', 'channel_id' => 'C1' })
    token = create(:oauth_access_token, user: user, scopes: [:ai_workflows])

    expect(governance_for(slack_workflow, token: { oauth_access_token: token }))
      .to eq('toolCallGovernance' => { 'permission' => 'DENY' })
  end

  context 'when the target is a project the user cannot read' do
    let(:tool_call_args) { { project_id: private_project.id, title: 'A' }.to_json }

    before do
      create(:ai_tool_rule, namespace: private_project.namespace, tool_name: tool_name, web_access: :allow)
    end

    it 'ignores the project and denies the write as unresolved, without naming it', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(governance['permission']).to eq('DENY')
      expect(governance['governingContainerPath']).to be_nil
      expect(governance['message']).not_to include(private_project.full_path)
    end
  end

  context 'when the target is in the session top-level group' do
    let(:tool_call_args) { { project_id: create(:project, group: session_group).id, title: 'A' }.to_json }

    it 'answers with the session rules, as the session claim does' do
      post_graphql(query, current_user: current_user)

      expect(governance).to eq('permission' => 'ALLOW', 'governingContainerPath' => nil, 'message' => nil)
    end
  end

  context 'when duo_workflow_target_tool_governance is disabled' do
    before do
      stub_feature_flags(duo_workflow_target_tool_governance: false)
    end

    it 'allows without resolving the targets' do
      expect(Ai::DuoWorkflows::ToolCallTargetResolver).not_to receive(:new)

      post_graphql(query, current_user: current_user)

      expect(governance).to eq('permission' => 'ALLOW', 'governingContainerPath' => nil, 'message' => nil)
    end
  end

  it 'refuses to resolve the field for more than one session in a request' do
    other = create(:duo_workflows_workflow, :agentic_chat, environment: :web, project: session_project, user: user)
    query = <<~GQL
      query {
        a: duoWorkflowWorkflows(workflowId: "#{workflow.to_global_id}") {
          nodes { toolCallGovernance(toolName: "#{tool_name}", toolCallArgs: "{}") { permission } }
        }
        b: duoWorkflowWorkflows(workflowId: "#{other.to_global_id}") {
          nodes { toolCallGovernance(toolName: "#{tool_name}", toolCallArgs: "{}") { permission } }
        }
      }
    GQL

    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to include(a_hash_including('message' => a_string_including('toolCallGovernance')))
  end

  describe 'granular personal access token authorization' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_duo_workflow do
      let(:boundary_object) { :user }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_duo_workflow do
      let(:boundary_object) { :user }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { [:duo_workflow_workflows, :nodes, 0, :tool_call_governance] }
    end
  end
end
