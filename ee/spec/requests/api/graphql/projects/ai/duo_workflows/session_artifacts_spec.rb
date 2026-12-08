# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying session artifacts for a project', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:sibling_project) { create(:project, group: group) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:non_member) { create(:user) }

  # The duoWorkflowSessionArtifacts field requires :read_agent_artifacts, a
  # custom ability granted via member roles (requires the custom_roles license).
  let_it_be(:owner_role) { create(:member_role, :guest, :read_agent_artifacts, namespace: group) }
  let_it_be(:owner_membership) do
    create(:project_member, :guest, member_role: owner_role, user: owner, project: project)
  end

  let_it_be(:workflow1) { create(:duo_workflows_workflow, project: project, user: owner) }
  let_it_be(:workflow2) { create(:duo_workflows_workflow, project: project, user: owner, agent_type: 'claude-code') }
  let_it_be(:sibling_workflow) { create(:duo_workflows_workflow, project: sibling_project, user: owner) }
  let_it_be(:namespace_workflow) { create(:duo_workflows_workflow, project: nil, namespace: group, user: owner) }

  let_it_be(:artifact1) do
    create(:duo_workflow_session_artifact,
      workflow: workflow1,
      workflow_definition: 'software_development',
      workflow_updated_at: 2.hours.ago)
  end

  let_it_be(:artifact2) do
    create(:duo_workflow_session_artifact,
      workflow: workflow2,
      workflow_definition: 'chat',
      workflow_updated_at: 1.hour.ago)
  end

  let_it_be(:sibling_artifact) do
    create(:duo_workflow_session_artifact,
      workflow: sibling_workflow,
      workflow_definition: 'software_development',
      workflow_updated_at: 30.minutes.ago)
  end

  let_it_be(:namespace_artifact) do
    create(:duo_workflow_session_artifact, :with_namespace,
      workflow: namespace_workflow, namespace: group)
  end

  let_it_be(:current_user) { owner }
  let(:query) do
    <<~GRAPHQL
      query {
        project(fullPath: "#{project.full_path}") {
          duoWorkflowSessionArtifacts(first: 10) {
            count
            nodes {
              id
              workflowDefinition
              agentType
              webPath
              auditEventsCount
              workflowCreatedAt
              project {
                id
                fullPath
              }
            }
            pageInfo {
              hasNextPage
              hasPreviousPage
              startCursor
              endCursor
            }
          }
        }
      }
    GRAPHQL
  end

  subject(:session_artifacts) do
    graphql_data.dig('project', 'duoWorkflowSessionArtifacts')
  end

  before do
    stub_licensed_features(
      custom_roles: true,
      project_level_compliance_dashboard: true,
      group_level_compliance_dashboard: true
    )
    # Force the PostgreSQL finder path so we assert project_namespace scoping on PG.
    allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
  end

  describe 'the workflow created window' do
    let(:current_user) { owner }

    # Methods, not `let`s: the example groups below sit near the memoized helper limit.
    def old_workflow
      @old_workflow ||= create(:duo_workflows_workflow, project: project, user: owner)
    end

    def old_artifact
      @old_artifact ||= create(:duo_workflow_session_artifact, workflow: old_workflow, workflow_definition: 'chat',
        workflow_updated_at: 200.days.ago, workflow_created_at: 200.days.ago)
    end

    def ids_for(arguments)
      post_graphql(<<~GRAPHQL, current_user: current_user)
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(#{arguments}) { nodes { id } }
          }
        }
      GRAPHQL
      expect(graphql_errors).to be_nil
      graphql_data_at(:project, :duo_workflow_session_artifacts, :nodes).pluck('id')
    end

    before do
      old_artifact
    end

    it 'lists only the last 180 days unless a window is given' do
      expect(ids_for('first: 10')).to contain_exactly(workflow1.to_global_id.to_s, workflow2.to_global_id.to_s)
    end

    it 'returns the sessions in an explicit window around an older session' do
      arguments = %(first: 10, workflowCreatedAfter: "#{210.days.ago.iso8601}",
        workflowCreatedBefore: "#{190.days.ago.iso8601}")

      expect(ids_for(arguments)).to eq([old_workflow.to_global_id.to_s])
    end

    it 'moves workflowCreatedAfter up to 180 days before now' do
      expect(ids_for(%(first: 10, workflowCreatedAfter: "#{400.days.ago.iso8601}")))
        .not_to include(old_workflow.to_global_id.to_s)
    end

    it 'finds a session older than 180 days by workflowId' do
      expect(ids_for(%(workflowId: "#{old_workflow.to_global_id}"))).to eq([old_workflow.to_global_id.to_s])
    end
  end

  context 'when the user is an authorized project owner' do
    it 'returns only the project artifacts, excluding siblings and group-namespace artifacts',
      :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(graphql_errors).to be_nil

      ids = session_artifacts['nodes'].pluck('id')
      expect(session_artifacts['count']).to eq(2)
      expect(ids).to contain_exactly(workflow1.to_global_id.to_s, workflow2.to_global_id.to_s)
      expect(ids).not_to include(sibling_workflow.to_global_id.to_s)
      expect(ids).not_to include(namespace_workflow.to_global_id.to_s)
    end

    it 'returns artifacts ordered most recently updated first' do
      post_graphql(query, current_user: current_user)

      ids = session_artifacts['nodes'].pluck('id')
      expect(ids).to eq([workflow2.to_global_id.to_s, workflow1.to_global_id.to_s])
    end

    it 'returns agentType for external sessions and null for internal DAP sessions', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      nodes = session_artifacts['nodes'].index_by { |node| node['id'] }
      expect(nodes.dig(workflow2.to_global_id.to_s, 'agentType')).to eq('claude-code')
      expect(nodes.dig(workflow1.to_global_id.to_s, 'agentType')).to be_nil
    end
  end

  context 'when querying with the group-only projectPath filter argument' do
    let(:query) do
      <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(first: 10, projectPath: "#{project.full_path}") {
              count
            }
          }
        }
      GRAPHQL
    end

    it 'rejects the argument, since the project field is already project-scoped' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_present
      expect(graphql_errors.first['message']).to include("doesn't accept argument 'projectPath'")
    end
  end

  context 'when filtering by triggeredByUserId on the PostgreSQL path' do
    let(:query) do
      <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(first: 10, triggeredByUserId: "#{owner.to_global_id}") {
              count
              nodes { id }
            }
          }
        }
      GRAPHQL
    end

    it 'returns only artifacts triggered by the given user', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(graphql_errors).to be_nil
      ids = session_artifacts['nodes'].pluck('id')
      expect(ids).to contain_exactly(workflow1.to_global_id.to_s, workflow2.to_global_id.to_s)
    end
  end

  context 'when filtering by not: { triggeredByUserId } on the PostgreSQL path' do
    let_it_be(:other_user) { create(:user) }
    let_it_be(:other_workflow) { create(:duo_workflows_workflow, project: project, user: other_user) }
    let_it_be(:other_artifact) do
      create(:duo_workflow_session_artifact, workflow: other_workflow, workflow_updated_at: 30.minutes.ago)
    end

    let(:query) do
      <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(first: 10, not: { triggeredByUserId: "#{owner.to_global_id}" }) {
              count
              nodes { id }
            }
          }
        }
      GRAPHQL
    end

    it 'excludes artifacts triggered by the given user', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(graphql_errors).to be_nil
      ids = session_artifacts['nodes'].pluck('id')
      expect(ids).to contain_exactly(other_workflow.to_global_id.to_s)
    end
  end

  # `workflow1` runs on the Duo Agent Platform (NULL agent_type) and `workflow2`
  # is an externally connected agent (`claude-code`), so the shared fixtures
  # already cover both classes.
  context 'when filtering by agentClass on the PostgreSQL path' do
    let(:query) do
      <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(first: 10, agentClass: #{agent_class}) {
              nodes { id }
            }
          }
        }
      GRAPHQL
    end

    context 'with EXTERNAL' do
      let(:agent_class) { 'EXTERNAL' }

      it 'returns only externally-connected agent sessions', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(session_artifacts['nodes'].pluck('id')).to contain_exactly(workflow2.to_global_id.to_s)
      end
    end

    context 'with INTERNAL_DAP' do
      let(:agent_class) { 'INTERNAL_DAP' }

      it 'returns only DAP sessions', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(session_artifacts['nodes'].pluck('id')).to contain_exactly(workflow1.to_global_id.to_s)
      end
    end

    context 'with ALL' do
      let(:agent_class) { 'ALL' }

      it 'returns every session in the project', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(session_artifacts['nodes'].pluck('id'))
          .to contain_exactly(workflow1.to_global_id.to_s, workflow2.to_global_id.to_s)
      end
    end
  end

  context 'when the user is not a member of the project' do
    let(:current_user) { non_member }

    it 'returns null for the field' do
      post_graphql(query, current_user: current_user)

      expect(session_artifacts).to be_nil
    end
  end

  describe 'workflowId filter and auditEvents field' do
    let_it_be(:chat_author) { create(:user) }
    let_it_be(:chat_workflow) do
      create(:duo_workflows_workflow, :agentic_chat, project: project, user: chat_author)
    end

    let_it_be(:chat_artifact) do
      create(:duo_workflow_session_artifact,
        workflow: chat_workflow,
        workflow_definition: 'chat',
        workflow_updated_at: 10.minutes.ago)
    end

    let_it_be(:chat_event) do
      create(:audit_events_ai_audit_event,
        target_project: project, user: chat_author, workflow_id: chat_workflow.id,
        event_name: 'ai_agent_session_started')
    end

    let(:query) do
      <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            duoWorkflowSessionArtifacts(workflowId: "#{chat_workflow.to_global_id}") {
              nodes {
                id
                auditEvents {
                  nodes { eventName }
                }
              }
            }
          }
        }
      GRAPHQL
    end

    it 'returns only the single filtered session', :aggregate_failures do
      post_graphql(query, current_user: owner)

      nodes = session_artifacts['nodes']
      expect(nodes.length).to eq(1)
      expect(nodes.first['id']).to eq(chat_workflow.to_global_id.to_s)
    end

    context 'when the reviewer is a project Owner but not the chat author' do
      let_it_be(:reviewer) { create(:user) }

      before_all { project.add_owner(reviewer) }

      it 'returns the chat session audit events without a workflow error', :aggregate_failures do
        post_graphql(query, current_user: reviewer)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil

        event_names = session_artifacts.dig('nodes', 0, 'auditEvents', 'nodes').pluck('eventName')
        expect(event_names).to contain_exactly('ai_agent_session_started')
      end
    end

    context 'when ClickHouse is globally enabled' do
      let(:ch_event_rows) do
        [
          {
            'id' => '00000000-0000-0000-0000-000000000001',
            'cloud_event_id' => '00000000-0000-0000-0000-000000000001',
            'event_name' => 'ai_agent_session_started',
            'created_at' => 1.minute.ago.utc.strftime('%Y-%m-%d %H:%M:%S'),
            'workflow_id' => chat_workflow.id.to_s,
            'ip_address' => '203.0.113.7',
            'details' => '{}',
            'author_id' => chat_author.id
          }
        ]
      end

      before do
        allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)

        # The session list is served from the ClickHouse-backed finder when CH is
        # globally enabled. Return the single chat artifact directly to avoid
        # depending on a seeded `siphon_duo_workflows_workflows` table.
        session_ch_finder = instance_double(
          ::Ai::DuoWorkflows::SessionArtifacts::ClickHouseFinder,
          execute: ::Ai::DuoWorkflows::SessionArtifact.id_in(chat_artifact.id)
        )
        allow(::Ai::DuoWorkflows::SessionArtifacts::ClickHouseFinder)
          .to receive(:new).and_return(session_ch_finder)

        events_ch_finder = instance_double(
          ::AuditEvents::AiAuditEvents::ClickHouseFinder, execute: ch_event_rows
        )
        allow(::AuditEvents::AiAuditEvents::ClickHouseFinder)
          .to receive(:new).and_return(events_ch_finder)
      end

      it 'loads chat audit events through the ClickHouse path', :aggregate_failures do
        post_graphql(query, current_user: owner)

        expect(response).to have_gitlab_http_status(:success)
        expect(graphql_errors).to be_nil

        event_names = session_artifacts.dig('nodes', 0, 'auditEvents', 'nodes').pluck('eventName')
        expect(event_names).to eq(%w[ai_agent_session_started])
      end
    end

    context 'when the user lacks read_compliance_dashboard' do
      let_it_be(:developer) { create(:user, developer_of: project) }

      it 'returns no session and no events', :aggregate_failures do
        post_graphql(query, current_user: developer)

        expect(response).to have_gitlab_http_status(:success)
        expect(session_artifacts).to be_nil
      end
    end
  end
end
