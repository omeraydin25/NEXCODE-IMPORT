# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ResolveWorkspaceAgentsService, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project, :private) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  let(:current_user) { user }
  let(:agent) do
    { 'name' => 'reviewer', 'description' => 'Reviews diffs.', 'toolset' => %w[read_file], 'prompt' => 'Be picky.' }
  end

  subject(:response) { described_class.new(workflow: workflow, current_user: current_user).execute }

  before do
    allow(::Gitlab::DuoWorkflow::WorkspaceAgentsReader).to receive(:new).with(project)
      .and_return(instance_double(::Gitlab::DuoWorkflow::WorkspaceAgentsReader, agents!: [agent]))
  end

  shared_examples 'no workspace agents' do
    it 'returns no sub-items without reading the repository', :aggregate_failures do
      expect(::Gitlab::DuoWorkflow::WorkspaceAgentsReader).not_to receive(:new)

      expect(response).to be_success
      expect(response.payload).to eq(schema_version: 2, item: { sub_items: [] })
    end
  end

  it 'returns each agent of the workflow project as a schema 2 sub-item', :aggregate_failures do
    expect(response).to be_success
    expect(response.payload).to eq(
      schema_version: 2,
      item: {
        sub_items: [
          {
            source: 'workspace',
            item_type: 'agent',
            item_id: 'reviewer',
            name: 'reviewer',
            description: 'Reviews diffs.',
            definition_kind: 'inline',
            definition: { prompt: 'Be picky.', toolset: %w[read_file] }
          }
        ]
      }
    )
  end

  context 'when the workflow has no project' do
    let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: nil, namespace: create(:group)) }

    it_behaves_like 'no workspace agents'
  end

  context 'when the dap_workspace_agents feature flag is disabled' do
    before do
      stub_feature_flags(dap_workspace_agents: false)
    end

    it_behaves_like 'no workspace agents'
  end

  context 'when the user cannot read the code of the private project' do
    let(:current_user) { create(:user) }

    it_behaves_like 'no workspace agents'
  end
end
