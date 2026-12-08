# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the typed tool access policy of a Duo Workflow', :aggregate_failures,
  feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  let(:selection) { 'toolAccessPolicy { allow ask deny ceiling promote firstPartyTools { name permission } }' }
  let(:query) do
    graphql_query_for('duoWorkflowWorkflows', { workflow_id: workflow.to_global_id.to_s }, "nodes { #{selection} }")
  end

  def returned_policy(**params)
    post_graphql(query, **params)

    expect(graphql_errors).to be_nil

    graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0, 'toolAccessPolicy')
  end

  before do
    stub_feature_flags(duo_tool_governance_relaxed_defaults: false)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end

    allow(Ai::ToolRules::GovernanceSurface).to receive_messages(for: :web, ungoverned?: false)
    allow(Ai::ToolRules::ResolutionService).to receive(:new)
      .with(namespace: group, surface: :web, project: project, user: user)
      .and_return(instance_double(Ai::ToolRules::ResolutionService, execute: ServiceResponse.success(payload: {
        pre_approved_tools: %w[get_issue], ask_tools: %w[read_file], denied_tools: %w[run_command],
        first_party_tools: { 'mcp__duo__review' => 'ask' }
      })))
  end

  it 'returns the policy as a typed object' do
    expect(returned_policy(current_user: user)).to eq(
      'allow' => %w[get_issue],
      'ask' => %w[read_file],
      'deny' => %w[run_command],
      'ceiling' => true,
      'promote' => nil,
      'firstPartyTools' => [{ 'name' => 'mcp__duo__review', 'permission' => 'ASK' }]
    )
  end

  it 'returns null for the keys the policy leaves out' do
    stub_feature_flags(duo_workflow_governance_ceiling: false, duo_cli_first_party_tools: false)

    expect(returned_policy(current_user: user)).to include('ceiling' => nil, 'firstPartyTools' => nil)
  end

  it 'returns the promote list on a local surface where auto mode is consented' do
    allow(Ai::ToolRules::GovernanceSurface).to receive_messages(for: :ide, ungoverned?: false)
    allow(Ai::ToolRules::ResolutionService).to receive(:new)
      .with(namespace: group, surface: :ide, project: project, user: user)
      .and_return(instance_double(Ai::ToolRules::ResolutionService, execute: ServiceResponse.success(payload: {
        pre_approved_tools: [], ask_tools: [], denied_tools: [], first_party_tools: {},
        default_ask_tools: %w[edit_file run_command]
      })))
    allow(Ai::DuoSettings::AutoMode).to receive(:consented?).with(container: project).and_return(true)

    expect(returned_policy(current_user: user)).to include('promote' => %w[edit_file run_command])
  end

  it 'returns empty lists and the first-party verdicts when the surface is not governed' do
    allow(Ai::ToolRules::GovernanceSurface).to receive(:ungoverned?).and_return(true)
    allow(Ai::ToolRules::ResolutionService).to receive(:new)
      .with(namespace: group, surface: Ai::ToolRules::GovernanceSurface::LOCAL, project: project)
      .and_return(instance_double(Ai::ToolRules::ResolutionService,
        first_party_verdicts: { 'mcp__duo__review' => 'deny' }))

    expect(returned_policy(current_user: user)).to eq(
      'allow' => [], 'ask' => [], 'deny' => [], 'ceiling' => nil, 'promote' => nil,
      'firstPartyTools' => [{ 'name' => 'mcp__duo__review', 'permission' => 'DENY' }]
    )
  end

  it 'returns the same policy as toolAccessPolicies in one request' do
    query = graphql_query_for('duoWorkflowWorkflows', { workflow_id: workflow.to_global_id.to_s },
      "nodes { toolAccessPolicies #{selection} }")

    post_graphql(query, current_user: user)

    node = graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0)
    typed = node['toolAccessPolicy']
    json = node['toolAccessPolicies']
    keys = %w[allow ask deny ceiling promote]

    expect(graphql_errors).to be_nil
    expect(keys.index_with { |key| typed[key] }).to eq(keys.index_with { |key| json[key] })
    expect(typed['firstPartyTools'].to_h { |tool| [tool['name'], tool['permission'].downcase] })
      .to eq(json['first_party_tools'])
  end

  it 'returns the policy for an ai_workflows OAuth token' do
    token = create(:oauth_access_token, user: user, scopes: [:ai_workflows])

    expect(returned_policy(token: { oauth_access_token: token })).to eq(
      'allow' => %w[get_issue], 'ask' => %w[read_file], 'deny' => %w[run_command], 'ceiling' => true,
      'promote' => nil, 'firstPartyTools' => [{ 'name' => 'mcp__duo__review', 'permission' => 'ASK' }]
    )
  end

  it 'returns nothing to another member who can read a pipeline session' do
    pipeline_workflow = create(:duo_workflows_workflow, user: user, project: project, environment: :web)
    query = graphql_query_for('duoWorkflowWorkflows', { workflow_id: pipeline_workflow.to_global_id.to_s },
      "nodes { #{selection} }")

    post_graphql(query, current_user: create(:user, developer_of: project))

    expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0)).to include('toolAccessPolicy' => nil)
  end

  it 'can be requested for one session at a time' do
    create(:duo_workflows_workflow, user: user, project: project)

    post_graphql(graphql_query_for('duoWorkflowWorkflows', {}, "nodes { #{selection} }"), current_user: user)

    expect(graphql_errors).to include(include('message' => include('can be requested only for 1')))
  end
end
