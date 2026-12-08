# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the subagents of a Duo Agent Platform session', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user, developer_of: group) }
  let_it_be(:project) { create(:project, :repository, group: group) }

  let_it_be(:ci_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:local_workflow) { create(:duo_workflows_workflow, :duo_cli, project: project, user: user) }

  let(:agents) do
    [{ 'name' => 'reviewer', 'description' => 'Reviews diffs.', 'toolset' => %w[read_file grep],
       'prompt' => 'Be picky.' }]
  end

  let(:workflow) { ci_workflow }
  let(:query) do
    graphql_query_for(
      'duoWorkflowWorkflows',
      { workflow_id: workflow.to_global_id.to_s },
      'nodes { subagents { name description tools } }'
    )
  end

  subject(:subagents) { graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0, 'subagents') }

  def run_with_variables(workflow, yaml_variables)
    pipeline = create(:ci_pipeline, project: project)
    create(:ci_build, pipeline: pipeline, project: project, yaml_variables: yaml_variables)
    workload = create(:ci_workload, pipeline: pipeline, project: project)
    create(:duo_workflows_workload, workflow: workflow, workload: workload, project: project)
  end

  before do
    # read_duo_workflow needs :duo_workflow on the project, which checks the stage and
    # the user's seat.
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end

    run_with_variables(ci_workflow, [{ key: 'DUO_WORKFLOW_AGENTS', value: ::Gitlab::Json.dump(agents) }])
  end

  it 'lists the subagents the run received, without reading the repository', :aggregate_failures do
    expect(::Gitlab::DuoWorkflow::WorkspaceAgentsReader).not_to receive(:new)

    post_graphql(query, current_user: user)

    expect(graphql_errors).to be_nil
    expect(subagents).to eq(
      [{ 'name' => 'reviewer', 'description' => 'Reviews diffs.', 'tools' => %w[read_file grep] }]
    )
  end

  it 'can be requested for one session at a time' do
    list_query = graphql_query_for('duoWorkflowWorkflows', {}, 'nodes { subagents { name } }')

    post_graphql(list_query, current_user: user)

    expect(graphql_errors).to include(include('message' => include('can be requested only for 1')))
  end

  context 'when the run received no subagents' do
    let(:agents) { [] }

    it 'returns an empty list' do
      post_graphql(query, current_user: user)

      expect(subagents).to eq([])
    end
  end

  context 'when the session runs in a local Duo CLI' do
    let(:workflow) { local_workflow }

    it 'returns null' do
      post_graphql(query, current_user: user)

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0)).to eq('subagents' => nil)
    end
  end

  context 'when GitLab sent the run no DUO_WORKFLOW_AGENTS, for example a flow trigger run without a catalog flow' do
    let_it_be(:flow_trigger_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, source_type: :flow_trigger)
    end

    let(:workflow) { flow_trigger_workflow }

    before do
      run_with_variables(flow_trigger_workflow, [{ key: 'DUO_WORKFLOW_GOAL', value: 'goal' }])
    end

    it 'returns null' do
      post_graphql(query, current_user: user)

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0)).to eq('subagents' => nil)
    end
  end

  context 'when the viewer can read the session but not the code' do
    # A compliance reviewer: a guest with read_agent_artifacts reads the session, but a guest can't read the code
    # of a private project.
    let_it_be(:reviewer) { create(:user) }
    let_it_be(:reviewer_role) { create(:member_role, :guest, :read_agent_artifacts, namespace: group) }

    before_all do
      create(:group_member, :guest, member_role: reviewer_role, user: reviewer, group: group)
    end

    before do
      stub_licensed_features(
        custom_roles: true,
        project_level_compliance_dashboard: true,
        group_level_compliance_dashboard: true
      )
    end

    it 'returns null', :aggregate_failures do
      expect(Ability.allowed?(reviewer, :read_code, project)).to be(false)

      post_graphql(query, current_user: reviewer)

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('duoWorkflowWorkflows', 'nodes', 0)).to eq('subagents' => nil)
    end
  end
end
