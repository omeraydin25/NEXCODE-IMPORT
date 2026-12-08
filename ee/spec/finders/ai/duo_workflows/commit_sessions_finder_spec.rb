# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CommitSessionsFinder, feature_category: :source_code_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: [project, other_project]) }
  let_it_be(:other_member) { create(:user, developer_of: project) }

  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:other_workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:foreign_workflow) { create(:duo_workflows_workflow, project: project, user: other_member) }
  let_it_be(:other_project_workflow) { create(:duo_workflows_workflow, project: other_project, user: user) }
  let_it_be(:group_workflow) { create(:duo_workflows_workflow, :agentic_chat, namespace: group, user: user) }

  let(:current_user) { user }
  let(:plain_commit) { stub_commit('plain', []) }
  let(:single_commit) { stub_commit('single', [workflow.id]) }
  let(:squashed_commit) { stub_commit('squashed', [other_workflow.id, foreign_workflow.id, workflow.id]) }
  let(:commits) { [single_commit] }

  subject(:sessions) { described_class.new(current_user: current_user, commits: commits).execute }

  # @note Only the SHA and parsed ids are needed; trailer parsing is covered by the model spec.
  def stub_commit(sha, ids)
    instance_double(Commit, id: sha, agent_session_ids: ids)
  end

  # @note Each call gets its own request store, as a request would, so one measured
  #   call cannot warm the policy caches for the next.
  def execute_in_request(ids)
    ::Gitlab::SafeRequestStore.ensure_request_store do
      described_class.new(current_user: current_user, commits: [stub_commit('measured', ids)]).execute
    end
  end

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    # Every viewer must pass the Duo availability check, so denials come from the owner rule.
    allow(user).to receive(:allowed_to_use?).and_return(true)
    allow(other_member).to receive(:allowed_to_use?).and_return(true)
  end

  it 'returns the readable sessions keyed by SHA' do
    expect(sessions).to eq('single' => [workflow])
  end

  context 'when a trailer names a session that does not exist' do
    let(:commits) { [stub_commit('missing', [non_existing_record_id, workflow.id])] }

    it 'skips it' do
      expect(sessions).to eq('missing' => [workflow])
    end
  end

  context 'when the commit has no sessions' do
    let(:commits) { [plain_commit] }

    it 'returns an empty list for the commit without querying' do
      recorder = ActiveRecord::QueryRecorder.new { expect(sessions).to eq('plain' => []) }

      expect(recorder.log).not_to include(a_string_matching(/duo_workflows_workflows/))
    end
  end

  context 'when the viewer cannot read some of the sessions' do
    let(:commits) { [squashed_commit] }

    it 'drops them and keeps trailer order' do
      expect(sessions).to eq('squashed' => [other_workflow, workflow])
    end
  end

  context 'when the viewer cannot read any session' do
    let(:current_user) { other_member }

    it 'returns an empty list for the commit' do
      expect(sessions).to eq('single' => [])
    end
  end

  context 'when there is no viewer' do
    let(:current_user) { nil }

    it 'returns an empty list for the commit without querying' do
      recorder = ActiveRecord::QueryRecorder.new { expect(sessions).to eq('single' => []) }

      expect(recorder.log).not_to include(a_string_matching(/duo_workflows_workflows/))
    end
  end

  context 'when a pipeline-run session in the commit project belongs to another member' do
    let_it_be(:pipeline_workflow) do
      create(:duo_workflows_workflow, project: project, user: other_member, environment: :web)
    end

    let(:commits) { [stub_commit('pipeline', [pipeline_workflow.id])] }

    it 'returns it, as `read_duo_workflow` allows for project members' do
      expect(sessions).to eq('pipeline' => [pipeline_workflow])
    end
  end

  context 'when a trailer names a session in a private project the viewer cannot access' do
    let_it_be(:private_project) { create(:project, :private) }
    let_it_be(:private_workflow) do
      create(:duo_workflows_workflow, project: private_project, user: private_project.creator, environment: :web)
    end

    let(:commits) { [stub_commit('private', [private_workflow.id, workflow.id])] }

    it 'drops it' do
      expect(sessions).to eq('private' => [workflow])
    end
  end

  context 'with several commits' do
    let(:commits) { [plain_commit, single_commit, squashed_commit] }

    it 'loads all sessions with one workflow query' do
      recorder = ActiveRecord::QueryRecorder.new { sessions }

      expect(recorder.log.grep(/FROM "duo_workflows_workflows"/).size).to eq(1)
      expect(sessions).to eq(
        'plain' => [],
        'single' => [workflow],
        'squashed' => [other_workflow, workflow]
      )
    end
  end

  context 'when a trailer names a session in another project, as on a fork merge request' do
    let(:commits) { [stub_commit('fork', [other_project_workflow.id, workflow.id])] }

    it 'returns it' do
      expect(sessions).to eq('fork' => [other_project_workflow, workflow])
    end

    it 'does not query per project or root namespace' do
      projects = Array.new(3) { create(:project, group: create(:group), developers: user) }
      workflows = projects.map { |p| create(:duo_workflows_workflow, project: p, user: user) }

      control = ActiveRecord::QueryRecorder.new { execute_in_request([workflows.first.id]) }

      expect { execute_in_request(workflows.map(&:id)) }.not_to exceed_query_limit(control)
    end
  end

  context 'when a trailer names a group session' do
    let(:commits) { [stub_commit('group', [group_workflow.id, workflow.id])] }

    it 'drops it' do
      expect(sessions).to eq('group' => [workflow])
    end

    context 'and nothing else' do
      let(:commits) { [stub_commit('group-only', [group_workflow.id])] }

      it 'returns an empty list without preloading' do
        expect(::Ai::DuoWorkflows::WorkflowPolicyPreloader).not_to receive(:new)

        expect(sessions).to eq('group-only' => [])
      end
    end

    it 'does not query per dropped session' do
      group_workflows = Array.new(3) do
        create(:duo_workflows_workflow, :agentic_chat, namespace: create(:group, developers: user), user: user)
      end

      control = ActiveRecord::QueryRecorder.new { execute_in_request([group_workflows.first.id, workflow.id]) }

      expect { execute_in_request(group_workflows.map(&:id) + [workflow.id]) }.not_to exceed_query_limit(control)
    end
  end

  context 'when the commits name more sessions than the finder allows' do
    let(:commits) { [stub_commit('first', [workflow.id]), stub_commit('second', [other_workflow.id])] }

    before do
      stub_const("#{described_class}::MAX_IDS", 1)
    end

    it 'raises before loading anything' do
      recorder = ActiveRecord::QueryRecorder.new do
        expect { sessions }.to raise_error(described_class::TooManySessionsError)
      end

      expect(recorder.log).not_to include(a_string_matching(/duo_workflows_workflows/))
    end
  end

  context 'when the batch names more ids than one query loads' do
    let(:commits) do
      [
        stub_commit('first', [workflow.id, other_workflow.id]),
        stub_commit('second', [other_project_workflow.id])
      ]
    end

    before do
      stub_const("#{described_class}::IDS_PER_QUERY", 2)
    end

    it 'loads and preloads them in slices and no commit loses its sessions' do
      expect(::Ai::DuoWorkflows::WorkflowPolicyPreloader).to receive(:new).twice.and_call_original

      recorder = ActiveRecord::QueryRecorder.new { sessions }

      expect(recorder.log.grep(/FROM "duo_workflows_workflows"/).size).to eq(2)
      expect(sessions).to eq('first' => [workflow, other_workflow], 'second' => [other_project_workflow])
    end
  end

  context 'when the commit_agent_sessions feature flag is disabled for the viewer' do
    before do
      stub_feature_flags(commit_agent_sessions: false)
    end

    it 'returns an empty list for the commit' do
      expect(sessions).to eq('single' => [])
    end
  end
end
