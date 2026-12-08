# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::InFlightSessions, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:other_merge_request) do
    create(:merge_request, source_project: project, target_project: project, source_branch: 'other')
  end

  let(:flow) { ::Ai::Catalog::FoundationalFlow.code_review_v1 }
  let(:concurrency) { { live_statuses: %i[created running] } }
  let(:started_metadata) do
    ::Ai::DuoWorkflows::FlowMetadata.started(
      flow_config_id: 'code_review', flow_config_schema_version: 'v1', flow_version: '^4.0.0'
    )
  end

  subject(:in_flight_sessions) { described_class.new(flow: flow, resource: merge_request) }

  before do
    allow(flow).to receive(:concurrency)
      .and_return(::Ai::Catalog::FoundationalFlow::Concurrency.new(concurrency))
  end

  def create_session(*traits, revision: nil, **attributes)
    create(:duo_workflows_workflow, *traits, project: project, user: user, merge_request_id: merge_request.id,
      workflow_definition: flow.foundational_flow_reference,
      flow_metadata_json: ::Ai::DuoWorkflows::FlowMetadata.with_revision(started_metadata, revision), **attributes)
  end

  describe '#live' do
    it 'returns only live sessions of the flow on the resource' do
      live = [create_session(:created), create_session(:running)]
      create_session(:finished)
      create_session(:running, merge_request_id: other_merge_request.id)
      create_session(:running, workflow_definition: 'developer/v1')
      create_session(:running, execution_mode: :client)
      create_session(:running, messaging_callback_context: { 'adapter' => 'gitlab_duo_note' })

      expect(in_flight_sessions.live).to match_array(live)
    end

    it 'reads from the primary, so it sees a session another request just created' do
      session_map = ::Gitlab::Database::LoadBalancing::SessionMap.current(::Ai::DuoWorkflows::Workflow.load_balancer)
      expect(session_map).to receive(:use_primary).and_call_original

      in_flight_sessions.live
    end
  end

  describe '#live for an issue' do
    let_it_be(:issue) { create(:issue, project: project) }
    let_it_be(:other_issue) { create(:issue, project: project) }

    subject(:in_flight_sessions) { described_class.new(flow: flow, resource: issue) }

    it 'returns only live sessions of the flow on the issue' do
      live = create(:duo_workflows_workflow, :running, project: project, user: user, issue_id: issue.id,
        workflow_definition: flow.foundational_flow_reference)
      create(:duo_workflows_workflow, :running, project: project, user: user, issue_id: other_issue.id,
        workflow_definition: flow.foundational_flow_reference)
      create_session(:running)

      expect(in_flight_sessions.live).to contain_exactly(live)
    end
  end

  describe '#covering' do
    context 'when the flow does not track revisions' do
      it 'returns any live session' do
        session = create_session(:running, revision: 'rev-old')

        expect(in_flight_sessions.covering).to eq(session)
      end
    end

    context 'when the flow tracks revisions' do
      let(:concurrency) do
        { live_statuses: %i[created running], revision_resolver: ->(resource:) { "rev-#{resource.id}" } }
      end

      it 'returns the live session for the current revision' do
        create_session(:running, revision: 'rev-old')
        session = create_session(:running, revision: "rev-#{merge_request.id}")

        expect(in_flight_sessions.covering).to eq(session)
      end

      it 'counts a session without a recorded revision as covering' do
        session = create_session(:running)

        expect(in_flight_sessions.covering).to eq(session)
      end

      it 'is nil when only sessions for other revisions are live' do
        create_session(:running, revision: 'rev-old')

        expect(in_flight_sessions.covering).to be_nil
      end
    end
  end
end
